//! Narrow in-process bridge over harper-core. `engine` is pure Rust; `capi` is the hand-written C ABI
//! (header: include/harper_bridge.h) that HarperKit calls from Swift.
pub mod engine;
pub mod utf16;

#[cfg(feature = "capi")]
pub mod capi;

pub use engine::{Checker, CheckerConfig, Dialect, Finding, Suggestion, SuggestionKind};
