// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

fn main() {
    // Android 15+ can use 16 KiB memory pages. Keep the Rust shared object
    // aligned independently of Cargokit's compiler environment.
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("android") {
        println!("cargo:rustc-link-arg-cdylib=-Wl,-z,max-page-size=16384");
        println!("cargo:rustc-link-arg-cdylib=-Wl,-z,common-page-size=16384");
    }
}
