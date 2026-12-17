// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

//! The application owns the JVM/context for the lifetime of the one Rust owner.
use jni::{
    objects::{GlobalRef, JClass, JObject, JValue},
    JNIEnv, JavaVM,
};
use std::sync::OnceLock;

static CONTEXT: OnceLock<GlobalRef> = OnceLock::new();
static VM: OnceLock<JavaVM> = OnceLock::new();
static REMOTE_CLASS: OnceLock<GlobalRef> = OnceLock::new();

#[no_mangle]
pub extern "system" fn Java_app_crossamp_player_NativeAudio_initialize(
    mut env: JNIEnv,
    _class: JClass,
    context: JObject,
) {
    let result = (|| -> jni::errors::Result<()> {
        let vm = env.get_java_vm()?;
        // Resolve on the application class loader, never from a Rust worker.
        let remote_class = env.find_class("app/crossamp/player/AndroidRemoteDecoder")?;
        let _ = REMOTE_CLASS.set(env.new_global_ref(remote_class)?);
        let global = env.new_global_ref(context)?;
        if let Ok(()) = CONTEXT.set(global) {
            // The GlobalRef and application JVM outlive all CPAL worker threads.
            unsafe {
                ndk_context::initialize_android_context(
                    vm.get_java_vm_pointer().cast(),
                    CONTEXT.get().unwrap().as_obj().as_raw().cast(),
                );
            }
            let _ = VM.set(vm);
        }
        Ok(())
    })();
    if let Err(error) = result {
        let _ = env.throw_new("java/lang/IllegalStateException", error.to_string());
    }
}

pub(crate) fn with_env<T>(
    action: impl FnOnce(&mut JNIEnv) -> anyhow::Result<T>,
) -> anyhow::Result<T> {
    let vm = VM
        .get()
        .ok_or_else(|| anyhow::anyhow!("Android audio is not initialized"))?;
    let mut env = vm.attach_current_thread()?;
    let result = action(&mut env);
    // A platform exception must not poison subsequent JNI calls. Never log its
    // message: transport/codec exceptions can contain the private source URL.
    if env.exception_check()? {
        env.exception_clear()?;
        anyhow::bail!("The Android stream decoder failed. Retry Play or choose Next.");
    }
    result
}

pub(crate) fn start_remote(url: &str, position_ms: u64, live: bool) -> anyhow::Result<GlobalRef> {
    with_env(|env| {
        let class = REMOTE_CLASS
            .get()
            .ok_or_else(|| anyhow::anyhow!("Android decoder is unavailable"))?;
        let url = env.new_string(url)?;
        let context = CONTEXT.get().unwrap().as_obj();
        let instance = env.call_static_method(
            <&JClass>::from(class.as_obj()), "start",
            "(Landroid/content/Context;Ljava/lang/String;JZ)Lapp/crossamp/player/AndroidRemoteDecoder;",
            &[JValue::Object(context), JValue::Object(&url), JValue::Long(position_ms.min(i64::MAX as u64) as i64), JValue::Bool(live.into())],
        )?.l()?;
        Ok(env.new_global_ref(instance)?)
    })
}

/// Focus/noisy-route loss pauses the same owner before the Dart UI can react.
#[no_mangle]
pub extern "system" fn Java_app_crossamp_player_NativeAudio_pause(mut env: JNIEnv, _class: JClass) {
    if let Err(error) = crate::player::request(crate::player::Command::Pause) {
        let _ = env.throw_new("java/lang/IllegalStateException", error.to_string());
    }
}
