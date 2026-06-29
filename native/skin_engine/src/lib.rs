// skin_engine/src/lib.rs
pub mod assets;
pub mod parser;

pub use assets::{SkinAsset, SkinData, SkinBitmap};
pub use parser::load_skin;
