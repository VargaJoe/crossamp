// skin_engine/src/lib.rs
pub mod assets;
mod fallback;
pub mod parser;

pub use assets::{SkinAsset, SkinBitmap, SkinData};
pub use parser::load_skin;
