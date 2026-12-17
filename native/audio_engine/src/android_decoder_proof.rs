// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

//! Test-APK-only entry point proving the actual Rust -> JNI -> MediaCodec ->
//! bounded Rust source path. No output device or application data is opened.
use jni::{
    objects::{JClass, JString},
    sys::{jboolean, jfloatArray, jint, jlong},
    JNIEnv,
};
use rodio::Source;
use std::time::Duration;

#[no_mangle]
pub extern "system" fn Java_app_crossamp_streamproof_NativeProof_decode(
    mut env: JNIEnv,
    _class: JClass,
    url: JString,
    live: jboolean,
    position_ms: jlong,
    samples: jint,
) -> jfloatArray {
    let result = (|| -> anyhow::Result<_> {
        anyhow::ensure!(
            (1..=192_000).contains(&samples) && position_ms >= 0,
            "Invalid proof size"
        );
        let url: String = env.get_string(&url)?.into();
        let key = format!("crossamp-{}:{url}", if live != 0 { "live" } else { "http" });
        let mut decoder = crate::player::open_decoder(&key)?;
        if position_ms > 0 {
            decoder.try_seek(Duration::from_millis(position_ms as u64))?;
        }
        let pcm = decoder.by_ref().take(samples as usize).collect::<Vec<_>>();
        anyhow::ensure!(pcm.len() == samples as usize, "Incomplete proof PCM");
        let output = env.new_float_array(samples)?;
        env.set_float_array_region(&output, 0, &pcm)?;
        Ok(output.into_raw())
    })();
    match result {
        Ok(array) => array,
        Err(_) => {
            let _ = env.throw_new(
                "java/lang/IllegalStateException",
                "Rust/JNI stream proof failed",
            );
            std::ptr::null_mut()
        }
    }
}
