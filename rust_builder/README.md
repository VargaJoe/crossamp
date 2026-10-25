# Flutter–Rust build integration

This Flutter plugin connects platform builds to the Rust workspace through the
bundled Cargokit build tool. It is required integration source, not generated
runtime output. Application code lives in `lib/` and `native/`.

The bundled Cargokit files originate from the Flutter Rust Bridge integration;
preserve their licence and pinned builder lockfile. See the
[integration documentation](https://fzyzcjy.github.io/flutter_rust_bridge/manual/integrate/builtin)
and the [CrossAmp documentation index](../docs/README.md).
