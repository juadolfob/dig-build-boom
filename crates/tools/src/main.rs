use std::path::PathBuf;
use std::process::ExitCode;
use std::time::Instant;

use clap::{Parser, Subcommand};
use webspades_sim::map::MapFile;
use webspades_tools::{default_output, import_vxl, vxl::ImportOptions};

#[derive(Parser)]
#[command(name = "webspades-tools", version, about = "WebSpades map tools")]
struct Cli {
    #[command(subcommand)]
    command: Command,
}

#[derive(Subcommand)]
enum Command {
    /// Convert an Ace of Spades .vxl map (and its piqueserver .txt, if present) to .wsmap.
    Import {
        input: PathBuf,
        /// Output file (default: the input with a .wsmap extension).
        #[arg(short, long)]
        output: Option<PathBuf>,
        /// Total water depth in meters (at least 1.0, multiple of 0.5).
        #[arg(long, default_value_t = 3.0)]
        water_depth: f32,
    },
    /// Show information about a .wsmap file and verify its integrity.
    Info { map: PathBuf },
}

fn main() -> ExitCode {
    match run(Cli::parse()) {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("error: {e}");
            ExitCode::FAILURE
        }
    }
}

fn run(cli: Cli) -> Result<(), Box<dyn std::error::Error>> {
    match cli.command {
        Command::Import {
            input,
            output,
            water_depth,
        } => {
            let started = Instant::now();
            let report = import_vxl(
                &input,
                ImportOptions {
                    water_depth_m: water_depth,
                },
            )?;
            let output = output.unwrap_or_else(|| default_output(&input));
            std::fs::write(&output, &report.bytes)?;
            println!(
                "wrote {} ({} bytes) in {:.2?}",
                output.display(),
                report.bytes.len(),
                started.elapsed()
            );
            println!("name: {}", report.metadata.name);
            if !report.metadata.author.is_empty() {
                println!("author: {}", report.metadata.author);
            }
            if let Some(n) = report.skipped_txt_lines.filter(|n| *n > 0) {
                println!(
                    "note: skipped {n} lines of the .txt file (only name, author and description are read; scripts are never run)"
                );
            }
            println!("content hash: {}", report.hash.to_hex());
        }
        Command::Info { map } => {
            let bytes = std::fs::read(&map)?;
            let started = Instant::now();
            let file = MapFile::parse(&bytes)?;
            let header = file.header.clone();
            let chunks = file.chunks.len();
            let (world, metadata, hash) = file.into_world()?;
            let [x, y, z] = header.size;
            println!("file: {} ({} bytes)", map.display(), bytes.len());
            println!("name: {}", metadata.name);
            println!("author: {}", metadata.author);
            if !metadata.description.is_empty() {
                println!("description: {}", metadata.description);
            }
            println!(
                "size: {x} × {y} × {z} blocks ({} × {} × {} m)",
                x / 2,
                y / 2,
                z / 2
            );
            println!("water level: {:?}", world.water_level());
            println!("fog colour: #{:06X}", metadata.fog_colour);
            println!("stored chunks: {chunks} of {}", world.size().chunk_count());
            let dense = world
                .chunks()
                .filter(|(_, c)| matches!(c, webspades_sim::Chunk::Dense(_)))
                .count();
            let heap: usize = world.chunks().map(|(_, c)| c.heap_bytes()).sum();
            println!(
                "dense chunks: {dense}, world memory ≈ {:.1} MiB",
                heap as f64 / (1024.0 * 1024.0)
            );
            println!("content hash: {} (verified)", hash.to_hex());
            println!("loaded in {:.2?}", started.elapsed());
        }
    }
    Ok(())
}
