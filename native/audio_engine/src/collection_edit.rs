// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

//! Explicit file edits. Work happens on a sibling; only verified results replace the source.
use std::fs::{self, File};
use std::io::{Read, Seek, SeekFrom};
use std::path::Path;

use anyhow::{ensure, Context, Result};
use lofty::config::{ParseOptions, ParsingMode, WriteOptions};
use lofty::file::{FileType, TaggedFileExt};
use lofty::picture::{MimeType, Picture, PictureType};
use lofty::prelude::*;
use lofty::probe::Probe;
use lofty::tag::{ItemKey, Tag, TagType};
use sha2::{Digest, Sha256};
use symphonia::core::errors::Error as AudioError;
use symphonia::core::formats::FormatOptions;
use symphonia::core::io::MediaSourceStream;
use symphonia::core::meta::MetadataOptions;
use symphonia::core::probe::Hint;

const MAX_AUDIO: u64 = 2 * 1024 * 1024 * 1024;
const MAX_ART: u64 = 8 * 1024 * 1024;
static EDIT_LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());

fn digest(path: &Path) -> Result<Vec<u8>> {
    let mut file = File::open(path)?;
    let mut hash = Sha256::new();
    let mut buffer = [0; 65536];
    loop {
        let n = file.read(&mut buffer)?;
        if n == 0 {
            break;
        }
        hash.update(&buffer[..n]);
    }
    Ok(hash.finalize().to_vec())
}

/// Hash encoded audio packets, excluding container metadata. This verifies that
/// even container rewrites (FLAC and Ogg) retain every encoded packet byte.
fn audio_digest(path: &Path) -> Result<Vec<u8>> {
    let stream = MediaSourceStream::new(Box::new(File::open(path)?), Default::default());
    let mut hint = Hint::new();
    if let Some(extension) = path.extension().and_then(|v| v.to_str()) {
        hint.with_extension(extension);
    }
    let mut format = symphonia::default::get_probe()
        .format(
            &hint,
            stream,
            &FormatOptions::default(),
            &MetadataOptions::default(),
        )?
        .format;
    let mut hash = Sha256::new();
    let mut packets = 0u64;
    loop {
        match format.next_packet() {
            Ok(packet) => {
                hash.update((packet.data.len() as u64).to_le_bytes());
                hash.update(&packet.data);
                packets += 1;
            }
            Err(AudioError::IoError(e)) if e.kind() == std::io::ErrorKind::UnexpectedEof => break,
            Err(e) => return Err(e.into()),
        }
    }
    ensure!(packets > 0, "The source contains no readable audio packets");
    Ok(hash.finalize().to_vec())
}

#[cfg(windows)]
fn commit(staged: tempfile::NamedTempFile, path: &Path, original_hash: &[u8]) -> Result<()> {
    use std::os::windows::ffi::OsStrExt;
    use windows_sys::Win32::Storage::FileSystem::ReplaceFileW;
    // ReplaceFile preserves original DACLs, alternate data streams, creation
    // time, compression and encryption. Never ignore metadata merge failures.
    // A backup name also prevents ERROR_UNABLE_TO_MOVE_REPLACEMENT from losing
    // the original name without a recoverable original file.
    let backup_directory = tempfile::Builder::new()
        .prefix(".crossamp-rollback-")
        .tempdir_in(path.parent().context("Source has no parent")?)?;
    let backup = backup_directory.path().join("original.audio");
    let temporary = staged.into_temp_path(); // Close before ReplaceFile opens exclusively.
    let wide = |p: &Path| -> Result<Vec<u16>> {
        // canonicalize the existing parent for verbatim, long-path-safe names;
        // the backup itself does not exist before ReplaceFile.
        let absolute = fs::canonicalize(p.parent().context("Commit path has no parent")?)?
            .join(p.file_name().context("Commit path has no filename")?);
        Ok(absolute.as_os_str().encode_wide().chain(Some(0)).collect())
    };
    let target_name = wide(path)?;
    let staged_name = wide(&temporary)?;
    let backup_name = wide(&backup)?;
    let success = unsafe {
        ReplaceFileW(
            target_name.as_ptr(),
            staged_name.as_ptr(),
            backup_name.as_ptr(),
            0,
            std::ptr::null(),
            std::ptr::null(),
        )
    };
    if success != 0 {
        return Ok(());
    }
    let failure = std::io::Error::last_os_error();
    // Windows can move the original to its backup name before a later rename
    // fails. Restore that same original file, including its security/streams.
    if backup.is_file() && !path.exists() {
        let _ = fs::rename(&backup, path);
    }
    if digest(path).is_ok_and(|hash| hash == original_hash) {
        anyhow::bail!("Cannot replace source file; original preserved: {failure}");
    }
    // Never delete either recoverable file on an unexpected partial OS failure.
    let recovery = backup_directory.keep();
    let edited = temporary.keep().map_err(|e| {
        anyhow::anyhow!(
            "Commit failed: {failure}; recovery: {}; {}",
            recovery.display(),
            e.error
        )
    })?;
    anyhow::bail!("Windows could not complete or restore the edit. Keep recovery files at {} and {}: {failure}", recovery.display(), edited.display());
}

#[cfg(not(windows))]
fn commit(staged: tempfile::NamedTempFile, path: &Path, _original_hash: &[u8]) -> Result<()> {
    staged
        .persist(path)
        .map_err(|e| anyhow::anyhow!("Cannot replace source file: {}", e.error))?;
    Ok(())
}

#[allow(clippy::too_many_arguments)]
pub(crate) fn write_tags(
    path: &str,
    title: &str,
    artist: &str,
    album: &str,
    genre: &str,
    year: Option<u32>,
    artwork_path: Option<&str>,
    remove_artwork: bool,
) -> Result<()> {
    let _edit = EDIT_LOCK.lock().map_err(|_| {
        anyhow::anyhow!("The file editor must be restarted after an interrupted native edit")
    })?;
    ensure!(
        !(remove_artwork && artwork_path.is_some()),
        "Choose replacement artwork or remove artwork"
    );
    ensure!(
        year.is_none_or(|v| (1..=9999).contains(&v)),
        "Year must be between 1 and 9999"
    );
    for value in [title, artist, album, genre] {
        ensure!(
            value.len() <= 65536 && !value.contains('\0'),
            "A tag is too long or contains a null character"
        );
    }
    let path = Path::new(path);
    let metadata = fs::symlink_metadata(path).context("Cannot inspect source file")?;
    ensure!(
        metadata.is_file() && !metadata.file_type().is_symlink(),
        "Choose a regular audio source file"
    );
    ensure!(
        !metadata.permissions().readonly(),
        "The source file is read-only"
    );
    ensure!(
        metadata.len() <= MAX_AUDIO,
        "Audio file exceeds the 2 GiB editing limit"
    );
    let picture = if let Some(art) = artwork_path {
        let file = File::open(art).context("Cannot read replacement artwork")?;
        ensure!(file.metadata()?.len() <= MAX_ART, "Artwork exceeds 8 MiB");
        let mut bytes = Vec::new();
        file.take(MAX_ART + 1).read_to_end(&mut bytes)?;
        ensure!(bytes.len() as u64 <= MAX_ART, "Artwork exceeds 8 MiB");
        let picture = Picture::from_reader(&mut std::io::Cursor::new(bytes))?;
        ensure!(
            matches!(picture.mime_type(), Some(MimeType::Jpeg | MimeType::Png)),
            "Artwork must be JPEG or PNG"
        );
        Some(picture)
    } else {
        None
    };
    // Probe content, not a trusted extension. Lofty's generic tags retain their
    // format-specific companion so unrelated frames/comments survive the edit.
    let original_hash = digest(path)?;
    let parse_options = ParseOptions::new().parsing_mode(ParsingMode::Strict);
    let mut tagged = Probe::open(path)?
        .options(parse_options)
        .guess_file_type()?
        .read()?;
    let kind = tagged.file_type();
    ensure!(
        matches!(
            kind,
            FileType::Mpeg | FileType::Flac | FileType::Wav | FileType::Vorbis
        ),
        "Tag writing supports MP3, FLAC, WAV and Ogg/Vorbis only"
    );
    let audio_hash = audio_digest(path).context("Cannot verify source audio")?;
    let primary = kind.primary_tag_type();
    ensure!(
        !(kind == FileType::Flac && tagged.tag(TagType::Id3v2).is_some()),
        "FLAC with nonstandard ID3v2 tags cannot be safely edited; source was preserved"
    );
    let original_tags = tagged.tags().to_vec();
    if tagged.tag(primary).is_none() {
        tagged.insert_tag(Tag::new(primary));
    }
    // Update every existing writable tag representation; stale ID3v1/RIFF INFO
    // values must not reappear when a different player chooses secondary tags.
    let types: Vec<TagType> = tagged.tags().iter().map(|t| t.tag_type()).collect();
    for tag_type in types {
        let tag = tagged.tag_mut(tag_type).unwrap();
        for (key, value) in [
            (ItemKey::TrackTitle, title),
            (ItemKey::TrackArtist, artist),
            (ItemKey::AlbumTitle, album),
            (ItemKey::Genre, genre),
        ] {
            tag.remove_key(key.clone());
            if !value.is_empty() {
                tag.insert_text(key, value.to_owned());
            }
        }
        tag.remove_key(ItemKey::Year);
        tag.remove_key(ItemKey::RecordingDate);
        if let Some(year) = year {
            tag.insert_text(ItemKey::RecordingDate, year.to_string());
        }
        if remove_artwork || picture.is_some() {
            tag.remove_picture_type(PictureType::CoverFront);
            // Some taggers use Other for their default cover.
            tag.remove_picture_type(PictureType::Other);
            if tag_type == primary {
                if let Some(mut picture) = picture.clone() {
                    picture.set_pic_type(PictureType::CoverFront);
                    tag.push_picture(picture);
                }
            }
        }
    }
    let parent = path.parent().context("Source has no parent directory")?;
    let mut staged = tempfile::Builder::new()
        .prefix(".crossamp-edit-")
        // The library watcher must never index an incomplete staged audio file.
        .suffix(".tmp")
        .tempfile_in(parent)
        .context("Cannot stage an edit beside the source")?;
    std::io::copy(&mut File::open(path)?, staged.as_file_mut())?;
    ensure!(
        digest(staged.path())? == original_hash,
        "Source changed while staging; refresh and retry"
    );
    staged.as_file_mut().seek(SeekFrom::Start(0))?;
    tagged
        .save_to(
            staged.as_file_mut(),
            WriteOptions::default().parse_options(parse_options),
        )
        .context("Cannot write these media tags")?;
    staged.as_file().sync_all()?;
    ensure!(
        audio_digest(staged.path())? == audio_hash,
        "Audio verification failed; source was preserved"
    );
    let verified = Probe::open(staged.path())?
        .options(parse_options)
        .guess_file_type()?
        .read()?;
    // Reject any writer normalization that loses unrelated public metadata.
    // Opaque format-specific frames additionally use Lofty's preserved companion.
    for original in &original_tags {
        let actual = verified.tag(original.tag_type());
        for item in original.items().filter(|item| {
            !matches!(
                item.key(),
                ItemKey::TrackTitle
                    | ItemKey::TrackArtist
                    | ItemKey::AlbumTitle
                    | ItemKey::Genre
                    | ItemKey::Year
                    | ItemKey::RecordingDate
            )
        }) {
            ensure!(
                actual.is_some_and(|tag| tag.items().filter(|i| *i == item).count()
                    >= original.items().filter(|i| *i == item).count()),
                "Unrelated tag preservation failed; source was preserved"
            );
        }
        for picture in original.pictures().iter().filter(|p| {
            !((remove_artwork || picture.is_some())
                && matches!(p.pic_type(), PictureType::CoverFront | PictureType::Other))
        }) {
            ensure!(
                actual.is_some_and(|tag| tag.pictures().iter().any(|p| p == picture)),
                "Unrelated artwork preservation failed; source was preserved"
            );
        }
    }
    let tag = verified
        .tag(primary)
        .context("Written tags could not be read back")?;
    for (key, value) in [
        (ItemKey::TrackTitle, title),
        (ItemKey::TrackArtist, artist),
        (ItemKey::AlbumTitle, album),
        (ItemKey::Genre, genre),
    ] {
        ensure!(
            tag.get_string(key).unwrap_or("") == value,
            "Written tags did not match; source was preserved"
        );
    }
    ensure!(
        tag.get_string(ItemKey::RecordingDate)
            .and_then(|v| v.parse::<u32>().ok())
            == year,
        "Written year did not match; source was preserved"
    );
    if let Some(picture) = picture {
        ensure!(
            tag.pictures()
                .iter()
                .any(|p| p.pic_type() == PictureType::CoverFront && p.data() == picture.data()),
            "Written artwork did not match; source was preserved"
        );
    } else if remove_artwork {
        ensure!(
            !tag.pictures()
                .iter()
                .any(|p| matches!(p.pic_type(), PictureType::CoverFront | PictureType::Other)),
            "Artwork removal could not be verified; source was preserved"
        );
    }
    fs::set_permissions(staged.path(), metadata.permissions())?;
    ensure!(
        digest(path)? == original_hash,
        "Source changed during the edit; refresh and retry"
    );
    commit(staged, path, &original_hash)
}

#[cfg(test)]
mod tests {
    use super::*;
    fn fixture(directory: &Path, extension: &str) -> std::path::PathBuf {
        let path = directory.join(format!("tone.{extension}"));
        let bytes: &[u8] = match extension {
            "mp3" => include_bytes!("../tests/fixtures/collection-edit.mp3"),
            "flac" => include_bytes!("../tests/fixtures/collection-edit.flac"),
            "ogg" => include_bytes!("../tests/fixtures/collection-edit.ogg"),
            _ => include_bytes!("../tests/fixtures/collection-edit.wav"),
        };
        fs::write(&path, bytes).unwrap();
        path
    }
    #[test]
    fn edits_real_formats_and_preserves_audio_and_unrelated_tags() {
        for extension in ["mp3", "flac", "wav", "ogg"] {
            let directory = tempfile::tempdir().unwrap();
            let path = fixture(directory.path(), extension);
            let mut source_tags = lofty::read_from_path(&path).unwrap();
            let primary = source_tags.file_type().primary_tag_type();
            if source_tags.tag(primary).is_none() {
                source_tags.insert_tag(Tag::new(primary));
            }
            source_tags
                .tag_mut(primary)
                .unwrap()
                .set_comment("Unrelated comment".to_owned());
            source_tags.tag_mut(primary).unwrap().set_track(7);
            source_tags
                .save_to_path(&path, WriteOptions::default())
                .unwrap();
            let before = audio_digest(&path).unwrap();
            write_tags(
                path.to_str().unwrap(),
                "Árvíz",
                "Artist",
                "Album",
                "Rock",
                Some(2026),
                None,
                false,
            )
            .unwrap();
            assert_eq!(before, audio_digest(&path).unwrap());
            let tagged = lofty::read_from_path(&path).unwrap();
            let tag = tagged.primary_tag().unwrap();
            assert_eq!(tag.title().as_deref(), Some("Árvíz"));
            assert!(
                tagged
                    .tags()
                    .iter()
                    .any(|tag| tag.comment().as_deref() == Some("Unrelated comment")),
                "Unrelated comment lost in {extension}"
            );
            assert_eq!(tag.track(), Some(7));
            write_tags(path.to_str().unwrap(), "", "", "", "", None, None, true).unwrap();
            assert_eq!(before, audio_digest(&path).unwrap());
        }
    }
    #[test]
    fn invalid_input_leaves_source_byte_exact() {
        let directory = tempfile::tempdir().unwrap();
        let path = fixture(directory.path(), "wav");
        let before = fs::read(&path).unwrap();
        assert!(write_tags(
            path.to_str().unwrap(),
            "New",
            "",
            "",
            "",
            Some(10000),
            None,
            false
        )
        .is_err());
        let artwork = directory.path().join("bad.png");
        fs::write(&artwork, b"not a picture").unwrap();
        assert!(write_tags(
            path.to_str().unwrap(),
            "New",
            "",
            "",
            "",
            None,
            artwork.to_str(),
            false
        )
        .is_err());
        assert_eq!(before, fs::read(&path).unwrap());
        fs::write(&path, b"unsupported and corrupt").unwrap();
        assert!(write_tags(path.to_str().unwrap(), "New", "", "", "", None, None, false).is_err());
        assert_eq!(fs::read(&path).unwrap(), b"unsupported and corrupt");
    }

    #[test]
    fn artwork_replacement_and_removal_round_trip_every_supported_format() {
        use base64::Engine;
        let image = base64::engine::general_purpose::STANDARD.decode(
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Zgd8AAAAASUVORK5CYII=").unwrap();
        for extension in ["mp3", "flac", "wav", "ogg"] {
            let directory = tempfile::tempdir().unwrap();
            let path = fixture(directory.path(), extension);
            let art = directory.path().join("cover.png");
            fs::write(&art, &image).unwrap();
            let before = audio_digest(&path).unwrap();
            write_tags(
                path.to_str().unwrap(),
                "Cover",
                "",
                "",
                "",
                None,
                art.to_str(),
                false,
            )
            .unwrap();
            let tagged = lofty::read_from_path(&path).unwrap();
            assert!(tagged
                .primary_tag()
                .unwrap()
                .pictures()
                .iter()
                .any(|p| p.data() == image));
            write_tags(
                path.to_str().unwrap(),
                "Cover",
                "",
                "",
                "",
                None,
                None,
                true,
            )
            .unwrap();
            assert!(lofty::read_from_path(&path)
                .unwrap()
                .primary_tag()
                .unwrap()
                .pictures()
                .is_empty());
            assert_eq!(before, audio_digest(&path).unwrap());
        }
    }

    #[cfg(windows)]
    fn file_dacl(path: &Path, protect: bool) -> (Vec<u8>, u16) {
        use std::os::windows::ffi::OsStrExt;
        use windows_sys::Win32::Foundation::LocalFree;
        use windows_sys::Win32::Security::Authorization::{
            GetNamedSecurityInfoW, SetNamedSecurityInfoW, SE_FILE_OBJECT,
        };
        use windows_sys::Win32::Security::{
            GetSecurityDescriptorControl, DACL_SECURITY_INFORMATION,
            PROTECTED_DACL_SECURITY_INFORMATION,
        };
        let name: Vec<u16> = path.as_os_str().encode_wide().chain(Some(0)).collect();
        let mut acl = std::ptr::null_mut();
        let mut descriptor = std::ptr::null_mut();
        unsafe {
            assert_eq!(
                GetNamedSecurityInfoW(
                    name.as_ptr(),
                    SE_FILE_OBJECT,
                    DACL_SECURITY_INFORMATION,
                    std::ptr::null_mut(),
                    std::ptr::null_mut(),
                    &mut acl,
                    std::ptr::null_mut(),
                    &mut descriptor
                ),
                0
            );
            assert!(!acl.is_null());
            if protect {
                assert_eq!(
                    SetNamedSecurityInfoW(
                        name.as_ptr(),
                        SE_FILE_OBJECT,
                        DACL_SECURITY_INFORMATION | PROTECTED_DACL_SECURITY_INFORMATION,
                        std::ptr::null_mut(),
                        std::ptr::null_mut(),
                        acl,
                        std::ptr::null_mut()
                    ),
                    0
                );
                LocalFree(descriptor);
                return file_dacl(path, false);
            }
            let mut control = 0u16;
            let mut revision = 0u32;
            assert_ne!(
                GetSecurityDescriptorControl(descriptor, &mut control, &mut revision),
                0
            );
            let bytes =
                std::slice::from_raw_parts(acl.cast::<u8>(), (*acl).AclSize as usize).to_vec();
            LocalFree(descriptor);
            (bytes, control)
        }
    }

    #[cfg(windows)]
    #[test]
    fn windows_commit_preserves_named_streams_and_file_specific_dacl() {
        let directory = tempfile::tempdir().unwrap();
        let path = fixture(directory.path(), "mp3");
        let stream = std::path::PathBuf::from(format!("{}:crossamp-proof", path.display()));
        fs::write(&stream, b"unrelated NTFS stream").unwrap();
        let before = file_dacl(&path, true);
        assert_ne!(
            before.1 & windows_sys::Win32::Security::SE_DACL_PROTECTED,
            0
        );
        write_tags(
            path.to_str().unwrap(),
            "Edited",
            "",
            "",
            "",
            None,
            None,
            false,
        )
        .unwrap();
        assert_eq!(fs::read(&stream).unwrap(), b"unrelated NTFS stream");
        assert_eq!(
            before,
            file_dacl(&path, false),
            "Original file-specific DACL changed"
        );
    }
}
