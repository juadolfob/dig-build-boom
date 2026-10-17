//! Shared WebSpades simulation: world, chunks, water rules and player movement.
//!
//! No I/O and no rendering, so it builds for `wasm32-unknown-unknown` and native alike.

pub mod block;
pub mod building;
pub mod chunk;
pub mod coords;
pub mod map;
pub mod movement;
pub mod ray;
pub mod tools;
pub mod world;

pub use block::{Block, Cell, Rgb};
pub use chunk::Chunk;
pub use coords::{BLOCK_SIZE, BlockPos, CHUNK_SIZE, ChunkPos};
pub use world::{EditError, World, WorldError, WorldSize};
