// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

//! Verified HTTP ingress for FFmpeg. The decoder only sees tokenized loopback
//! routes; redirects and playlist resources remain inside the verified client.
use anyhow::{bail, Context, Result};
use base64::{engine::general_purpose::URL_SAFE_NO_PAD, Engine};
use reqwest::{header::HeaderMap, Client, Response};
use std::{
    future::Future,
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc,
    },
    thread::JoinHandle,
    time::Duration,
};
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::{TcpListener, TcpStream},
    task::JoinSet,
};
use url::Url;

const INACTIVITY: Duration = Duration::from_secs(8);
const MANIFEST_LIMIT: usize = 1_048_576;
const HEADER_LIMIT: usize = 16_384;

pub(crate) struct Transport {
    url: String,
    stop: Arc<AtomicBool>,
    worker: Option<JoinHandle<()>>,
}
impl Transport {
    pub fn start(url: &str, cancel: Arc<AtomicBool>) -> Result<Self> {
        let target = checked_url(url)?;
        let listener = std::net::TcpListener::bind((std::net::Ipv4Addr::LOCALHOST, 0))
            .context("Cannot start verified remote audio transport")?;
        listener.set_nonblocking(true)?;
        let mut random = [0u8; 24];
        getrandom::getrandom(&mut random)
            .map_err(|_| anyhow::anyhow!("Cannot secure remote audio transport"))?;
        let base = format!(
            "http://127.0.0.1:{}/{}/",
            listener.local_addr()?.port(),
            URL_SAFE_NO_PAD.encode(random)
        );
        let url = route(&base, &target);
        let stop = Arc::new(AtomicBool::new(false));
        let stopping = stop.clone();
        let worker = std::thread::Builder::new().name("crossamp-http".into()).spawn(move || {
            let Ok(runtime) = tokio::runtime::Builder::new_current_thread().enable_all().build() else { return };
            runtime.block_on(async move {
                let Ok(listener) = TcpListener::from_std(listener) else { return };
                // Trust initialization and optional fixture CA reads also stay off
                // the player owner thread. No total timeout limits live streams.
                let mut builder = Client::builder().no_proxy().pool_max_idle_per_host(0).connect_timeout(INACTIVITY)
                    .read_timeout(INACTIVITY).redirect(reqwest::redirect::Policy::none())
                    .http09_responses();
                if let Ok(path) = std::env::var("CROSSAMP_CA_FILE") {
                    let Ok(pem) = std::fs::read(path) else { return };
                    let Ok(cert) = reqwest::Certificate::from_pem(&pem) else { return };
                    builder = builder.add_root_certificate(cert);
                }
                let Ok(client) = builder.build() else { return };
                let mut requests = JoinSet::new();
                while !stopping.load(Ordering::Acquire) && !cancel.load(Ordering::Acquire) {
                    while requests.try_join_next().is_some() {}
                    match tokio::time::timeout(Duration::from_millis(100), listener.accept()).await {
                        Err(_) => continue,
                        Ok(accepted) => {
                            let Ok((socket, _)) = accepted else { break };
                            if requests.len() >= 4 {
                                let _ = socket.try_write(b"HTTP/1.1 503 Busy\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                                continue;
                            }
                            let client = client.clone();
                            let base = base.clone();
                            requests.spawn(async move {
                                let mut socket = socket;
                                let mut committed = false;
                                if serve(&mut socket, &client, &base, &mut committed).await.is_err() && !committed {
                                    let _ = tokio::time::timeout(Duration::from_millis(100), socket.write_all(b"HTTP/1.1 502 Remote audio unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")).await;
                                }
                            });
                        }
                    }
                }
                requests.abort_all();
                while requests.join_next().await.is_some() {}
            });
        }).context("Cannot start verified remote audio worker")?;
        Ok(Self {
            url,
            stop,
            worker: Some(worker),
        })
    }
    pub fn url(&self) -> &str {
        &self.url
    }
}
impl Drop for Transport {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Release);
        if let Some(worker) = self.worker.take() {
            let _ = worker.join();
        }
    }
}

fn checked_url(value: &str) -> Result<Url> {
    if value.len() > 4096
        || value.contains('\\')
        || value.chars().any(|c| c.is_control() || c.is_whitespace())
        || value.as_bytes().windows(3).any(|s| {
            s[0] == b'%'
                && (s[1] == b'0'
                    || s[1] == b'1'
                    || s[1] == b'7' && s[2].eq_ignore_ascii_case(&b'f'))
        })
    {
        bail!("Invalid remote resource URL");
    }
    let url = Url::parse(value).context("Invalid remote resource URL")?;
    if !matches!(url.scheme(), "http" | "https")
        || url.host_str().is_none()
        || !url.username().is_empty()
        || url.password().is_some()
        || url.fragment().is_some()
    {
        bail!("Unsupported remote resource URL");
    }
    Ok(url)
}
fn resolve_url(base: &Url, reference: &str) -> Result<Url> {
    if reference.contains('\\')
        || reference
            .chars()
            .any(|c| c.is_control() || c.is_whitespace())
    {
        bail!("Invalid remote resource reference");
    }
    checked_url(base.join(reference)?.as_str())
}
fn route(base: &str, url: &Url) -> String {
    let extension = url
        .path()
        .rsplit('.')
        .next()
        .filter(|part| {
            !part.is_empty() && part.len() <= 10 && part.bytes().all(|b| b.is_ascii_alphanumeric())
        })
        .unwrap_or("audio");
    format!(
        "{}{}/resource.{}",
        base,
        URL_SAFE_NO_PAD.encode(url.as_str()),
        extension
    )
}
fn target_from_route(base: &str, path: &str) -> Result<Url> {
    let prefix = Url::parse(base)?.path().to_owned();
    let encoded = path
        .strip_prefix(&prefix)
        .context("Unknown transport route")?;
    let bytes = URL_SAFE_NO_PAD
        .decode(encoded.split('/').next().unwrap_or_default())
        .context("Invalid transport route")?;
    checked_url(std::str::from_utf8(&bytes)?)
}
async fn timed<T>(future: impl Future<Output = Result<T>>) -> Result<T> {
    tokio::time::timeout(INACTIVITY, future)
        .await
        .context("Remote audio timed out")?
}
async fn body_chunk(response: &mut Response) -> Result<Option<Vec<u8>>> {
    timed(async { Ok(response.chunk().await?.map(|chunk| chunk.to_vec())) }).await
}
async fn write(socket: &mut TcpStream, bytes: &[u8]) -> Result<()> {
    timed(async {
        socket.write_all(bytes).await?;
        Ok(())
    })
    .await
}
async fn chunk(socket: &mut TcpStream, bytes: &[u8]) -> Result<()> {
    if !bytes.is_empty() {
        write(socket, format!("{:x}\r\n", bytes.len()).as_bytes()).await?;
        write(socket, bytes).await?;
        write(socket, b"\r\n").await?;
    }
    Ok(())
}
async fn serve(
    socket: &mut TcpStream,
    client: &Client,
    base: &str,
    committed: &mut bool,
) -> Result<()> {
    let mut request = Vec::with_capacity(1024);
    let mut buffer = [0u8; 1024];
    while !request.windows(4).any(|w| w == b"\r\n\r\n") {
        let count = timed(async { Ok(socket.read(&mut buffer).await?) }).await?;
        if count == 0 || request.len() + count > HEADER_LIMIT {
            bail!("Invalid local request");
        }
        request.extend_from_slice(&buffer[..count]);
    }
    let text = std::str::from_utf8(&request)?;
    let mut lines = text.split("\r\n");
    let mut start = lines.next().unwrap_or_default().split_whitespace();
    if start.next() != Some("GET") {
        bail!("Unsupported local request");
    }
    let mut target = target_from_route(base, start.next().context("Missing local route")?)?;
    let mut headers = HeaderMap::new();
    for line in lines {
        if let Some((name, value)) = line.split_once(':') {
            if name.eq_ignore_ascii_case("range") || name.eq_ignore_ascii_case("icy-metadata") {
                headers.insert(
                    reqwest::header::HeaderName::from_bytes(name.as_bytes())?,
                    value.trim().parse()?,
                );
            }
        }
    }
    let mut response = None;
    for redirects in 0..=8 {
        let current = timed(async {
            Ok(client
                .get(target.clone())
                .headers(headers.clone())
                .send()
                .await?)
        })
        .await?;
        if current.status().is_redirection() {
            if redirects == 8 {
                bail!("Remote redirect limit exceeded");
            }
            let location = current
                .headers()
                .get(reqwest::header::LOCATION)
                .context("Missing redirect destination")?
                .to_str()?;
            target = resolve_url(&target, location)?;
        } else {
            response = Some(current);
            break;
        }
    }
    let mut response = response.context("Remote response unavailable")?;
    let status = response.status().as_u16();
    let mut outgoing = response.headers().clone();
    let mut first = Vec::new();
    while first.len() < 8 {
        match body_chunk(&mut response).await? {
            Some(bytes) => first.extend(bytes),
            None => break,
        }
    }
    // Hyper's explicit HTTP/0.9 compatibility returns legacy ICY status and
    // headers as body bytes. Strip that envelope without stripping metadata.
    if first.starts_with(b"ICY ") {
        loop {
            if let Some(end) = first.windows(4).position(|w| w == b"\r\n\r\n") {
                if end > HEADER_LIMIT {
                    bail!("Oversized ICY envelope");
                }
                let legacy = std::str::from_utf8(&first[..end])?;
                if legacy
                    .lines()
                    .next()
                    .and_then(|line| line.split_whitespace().nth(1))
                    != Some("200")
                {
                    bail!("ICY stream rejected playback");
                }
                for line in legacy.split("\r\n").skip(1) {
                    if let Some((name, value)) = line.split_once(':') {
                        if name.eq_ignore_ascii_case("content-type")
                            || name.to_ascii_lowercase().starts_with("icy-")
                        {
                            outgoing.insert(
                                reqwest::header::HeaderName::from_bytes(name.as_bytes())?,
                                value.trim().parse()?,
                            );
                        }
                    }
                }
                first.drain(..end + 4);
                break;
            }
            if first.len() > HEADER_LIMIT {
                bail!("Oversized ICY envelope");
            }
            first.extend(
                body_chunk(&mut response)
                    .await?
                    .context("Incomplete ICY envelope")?,
            );
        }
    }
    let mime = outgoing
        .get(reqwest::header::CONTENT_TYPE)
        .and_then(|v| v.to_str().ok())
        .unwrap_or_default()
        .to_ascii_lowercase();
    let manifest = mime.contains("mpegurl")
        || first
            .strip_prefix(&[0xef, 0xbb, 0xbf])
            .unwrap_or(&first)
            .starts_with(b"#EXTM3U");
    if manifest {
        if first.len() > MANIFEST_LIMIT {
            bail!("Oversized HLS manifest");
        }
        while let Some(bytes) = body_chunk(&mut response).await? {
            if first.len() + bytes.len() > MANIFEST_LIMIT {
                bail!("Oversized HLS manifest");
            }
            first.extend(bytes);
        }
        first = rewrite_manifest(std::str::from_utf8(&first)?, &target, base)?.into_bytes();
        outgoing.insert(
            reqwest::header::CONTENT_TYPE,
            "application/vnd.apple.mpegurl".parse()?,
        );
    }
    let length = (!manifest)
        .then(|| {
            outgoing
                .get(reqwest::header::CONTENT_LENGTH)
                .and_then(|v| v.to_str().ok())
                .and_then(|v| v.parse::<u64>().ok())
        })
        .flatten();
    let mut head = format!("HTTP/1.1 {status} Remote audio\r\nConnection: close\r\n");
    if let Some(length) = length {
        head.push_str(&format!("Content-Length: {length}\r\n"));
    } else {
        head.push_str("Transfer-Encoding: chunked\r\n");
    }
    for (name, value) in &outgoing {
        if matches!(
            name.as_str(),
            "content-type" | "content-range" | "accept-ranges"
        ) || name.as_str().starts_with("icy-")
        {
            if let Ok(value) = value.to_str() {
                head.push_str(&format!("{name}: {value}\r\n"));
            }
        }
    }
    head.push_str("\r\n");
    *committed = true;
    write(socket, head.as_bytes()).await?;
    if length.is_some() {
        write(socket, &first).await?;
    } else {
        chunk(socket, &first).await?;
    }
    if !manifest {
        while let Some(bytes) = body_chunk(&mut response).await? {
            if length.is_some() {
                write(socket, &bytes).await?;
            } else {
                chunk(socket, &bytes).await?;
            }
        }
    }
    if length.is_none() {
        write(socket, b"0\r\n\r\n").await?;
    }
    Ok(())
}

fn rewrite_manifest(text: &str, target: &Url, base: &str) -> Result<String> {
    let mut output = String::with_capacity(text.len());
    for line in text.lines() {
        let trimmed = line.trim().trim_start_matches('\u{feff}');
        if !trimmed.is_empty() && !trimmed.starts_with('#') {
            output.push_str(&route(base, &resolve_url(target, trimmed)?));
        } else {
            let mut remaining = line;
            while let Some(start) = remaining.find("URI=\"") {
                output.push_str(&remaining[..start + 5]);
                remaining = &remaining[start + 5..];
                let end = remaining
                    .find('"')
                    .context("Invalid HLS resource attribute")?;
                output.push_str(&route(base, &resolve_url(target, &remaining[..end])?));
                if output.len() > MANIFEST_LIMIT * 8 {
                    bail!("Oversized rewritten HLS manifest");
                }
                remaining = &remaining[end..];
            }
            output.push_str(remaining);
        }
        output.push('\n');
        if output.len() > MANIFEST_LIMIT * 8 {
            bail!("Oversized rewritten HLS manifest");
        }
    }
    if output.len() > MANIFEST_LIMIT * 8 {
        bail!("Oversized rewritten HLS manifest");
    }
    Ok(output)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn rewrites_hls_resources_and_rejects_forbidden_nested_protocols() {
        let target = Url::parse("https://example.test/folder/index.m3u8").unwrap();
        let base = "http://127.0.0.1:1/token/";
        let result = rewrite_manifest(
            "#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"../key\"\nsegment.ts\n",
            &target,
            base,
        )
        .unwrap();
        assert!(result.contains(&route(
            base,
            &Url::parse("https://example.test/key").unwrap()
        )));
        assert!(result.contains(&route(
            base,
            &Url::parse("https://example.test/folder/segment.ts").unwrap()
        )));
        assert!(rewrite_manifest("#EXTM3U\nfile:///secret\n", &target, base).is_err());
        assert!(rewrite_manifest(
            "#EXTM3U\n#EXT-X-KEY:URI=\"https://user:pass@example.test/key\"\n",
            &target,
            base
        )
        .is_err());
    }
    #[test]
    fn routes_require_token_and_valid_http_identity() {
        let base = "http://127.0.0.1:1/token/";
        let target = checked_url("https://example.test/audio?q=value").unwrap();
        let routed = route(base, &target);
        assert_eq!(
            target_from_route(base, Url::parse(&routed).unwrap().path()).unwrap(),
            target
        );
        assert!(target_from_route(base, "/wrong/token").is_err());
        assert!(checked_url("https://example.test/audio#fragment").is_err());
        assert!(checked_url("https://example.test/audio%0a").is_err());
    }
    #[test]
    #[ignore = "requires CROSSAMP_FIXTURE_URL loopback fixture"]
    fn transport_fixture_legacy_icy_envelope_and_metadata() {
        use std::io::Read;
        let source = format!("{}/icy", std::env::var("CROSSAMP_FIXTURE_URL").unwrap());
        let mut upstream = reqwest::blocking::Client::builder().http09_responses();
        if let Ok(path) = std::env::var("CROSSAMP_CA_FILE") {
            upstream = upstream.add_root_certificate(
                reqwest::Certificate::from_pem(&std::fs::read(path).unwrap()).unwrap(),
            );
        }
        upstream
            .build()
            .unwrap()
            .get(&source)
            .send()
            .map_err(|e| e.without_url())
            .expect("fixture must pass TLS verification");
        let transport = Transport::start(&source, Arc::new(AtomicBool::new(false))).unwrap();
        let mut response = reqwest::blocking::Client::builder()
            .timeout(Duration::from_secs(12))
            .build()
            .unwrap()
            .get(transport.url())
            .header("Icy-Metadata", "1")
            .send()
            .unwrap();
        assert_eq!(response.status().as_u16(), 200);
        assert_eq!(response.headers().get("icy-metaint").unwrap(), "1024");
        let mut bytes = [0u8; 1057];
        response.read_exact(&mut bytes).unwrap();
        assert!(!bytes.starts_with(b"ICY "));
        assert_eq!(bytes[1024], 2);
        assert!(std::str::from_utf8(&bytes[1025..])
            .unwrap()
            .contains("Fixture Radio"));
    }
}
