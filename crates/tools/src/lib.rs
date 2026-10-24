//! WebSpades command-line tools: map import, inspection, the Roblox map package and the test map.

pub mod bigmap;
pub mod pqtxt;
pub mod roblox;
pub mod testbed;
pub mod vxl;

use std::path::{Path, PathBuf};

use webspades_sim::World;
use webspades_sim::map::{self, MapMetadata};

/// Result of importing a `.vxl` (and optional `.txt`) into `.wsmap` bytes.
#[derive(Debug)]
pub struct ImportReport {
    pub bytes: Vec<u8>,
    pub hash: map::ContentHash,
    pub metadata: MapMetadata,
    /// Lines of the `.txt` file that were not read.
    pub skipped_txt_lines: Option<usize>,
}

/// Import a `.vxl` map, reading metadata from the `.txt` next to it when there is one.
pub fn import_vxl(
    vxl_path: &Path,
    options: vxl::ImportOptions,
) -> Result<ImportReport, Box<dyn std::error::Error>> {
    let bytes = std::fs::read(vxl_path)?;
    let source = vxl::VxlMap::parse(&bytes)?;
    let mut world = vxl::import(&source, options)?;
    world.compact();

    let mut metadata = MapMetadata {
        name: vxl_path
            .file_stem()
            .map(|s| s.to_string_lossy().into_owned())
            .unwrap_or_default(),
        ..MapMetadata::default()
    };
    let txt_path = vxl_path.with_extension("txt");
    let mut skipped_txt_lines = None;
    if txt_path.is_file() {
        let txt = pqtxt::parse(&std::fs::read_to_string(&txt_path)?);
        metadata.name = txt.name.unwrap_or(metadata.name);
        metadata.author = txt.author.unwrap_or_default();
        metadata.description = txt.description.unwrap_or_default();
        skipped_txt_lines = Some(txt.skipped_lines);
    }

    let file = map::MapFile::from_world(&world, metadata.clone());
    Ok(ImportReport {
        bytes: file.to_bytes(),
        hash: file.header.content_hash,
        metadata,
        skipped_txt_lines,
    })
}

/// Default output path: the input with a `.wsmap` extension.
pub fn default_output(input: &Path) -> PathBuf {
    input.with_extension("wsmap")
}

/// Load a world from a `.wsmap`, or import it from a `.vxl` (with its `.txt` metadata).
pub fn load_world(
    path: &Path,
    options: vxl::ImportOptions,
) -> Result<(World, MapMetadata), Box<dyn std::error::Error>> {
    let is_vxl = path
        .extension()
        .is_some_and(|e| e.eq_ignore_ascii_case("vxl"));
    let bytes = if is_vxl {
        import_vxl(path, options)?.bytes
    } else {
        std::fs::read(path)?
    };
    let (world, metadata, _) = map::load(&bytes)?;
    Ok((world, metadata))
}
