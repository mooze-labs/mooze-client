//! Plain data types that cross the host boundary.
//!
//! Every type derives serde. With the `codegen` feature it also derives
//! `ts_rs::TS`; `cargo run --features codegen --bin codegen` writes
//! `crates/mooze-app/generated/types.ts` and `client.ts` from them.

pub mod config;
pub mod desktop_wallet;
pub use desktop_wallet::*;
pub mod history;
pub mod ops;
pub mod pix;
pub mod runtime;
pub mod sideshift;
pub mod swap;
pub mod wallet;

pub use config::*;
pub use history::*;
pub use ops::*;
pub use pix::*;
pub use runtime::*;
pub use sideshift::*;
pub use swap::*;
pub use wallet::*;
