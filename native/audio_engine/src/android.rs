//! The application owns the JVM/context for the lifetime of the one Rust owner.
use jni::{
    objects::{GlobalRef, JClass, JObject},
    JNIEnv,
};
use std::sync::OnceLock;

static CONTEXT: OnceLock<GlobalRef> = OnceLock::new();

#[no_mangle]
pub extern "system" fn Java_com_example_cross_1amp_NativeAudio_initialize(
    mut env: JNIEnv,
    _class: JClass,
    context: JObject,
) {
    let result = (|| -> jni::errors::Result<()> {
        let vm = env.get_java_vm()?;
        let global = env.new_global_ref(context)?;
        if let Ok(()) = CONTEXT.set(global) {
            // The GlobalRef and application JVM outlive all CPAL worker threads.
            unsafe {
                ndk_context::initialize_android_context(
                    vm.get_java_vm_pointer().cast(),
                    CONTEXT.get().unwrap().as_obj().as_raw().cast(),
                );
            }
        }
        Ok(())
    })();
    if let Err(error) = result {
        let _ = env.throw_new("java/lang/IllegalStateException", error.to_string());
    }
}

/// Focus/noisy-route loss pauses the same owner before the Dart UI can react.
#[no_mangle]
pub extern "system" fn Java_com_example_cross_1amp_NativeAudio_pause(
    mut env: JNIEnv,
    _class: JClass,
) {
    if let Err(error) = crate::player::request(crate::player::Command::Pause) {
        let _ = env.throw_new("java/lang/IllegalStateException", error.to_string());
    }
}
