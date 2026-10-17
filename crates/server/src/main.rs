use std::net::SocketAddr;
use std::path::PathBuf;
use std::process::ExitCode;

use clap::Parser;
use webspades_server::game::{Game, GameConfig};
use webspades_server::net::{NetConfig, start};
use webspades_sim::map::MapFile;

#[derive(Parser)]
#[command(name = "webspades-server", version, about = "WebSpades game server")]
struct Args {
    /// Map to play (.wsmap). Convert AoS maps with `webspades-tools import`.
    #[arg(long)]
    map: PathBuf,
    /// WebSocket listen address.
    #[arg(long, default_value = "0.0.0.0:32887")]
    listen: SocketAddr,
    /// WebTransport (UDP) port; 0 disables WebTransport.
    #[arg(long, default_value_t = 32888)]
    webtransport_port: u16,
    /// PEM certificate chain for wss:// (needs --tls-key).
    #[arg(long, requires = "tls_key")]
    tls_cert: Option<PathBuf>,
    /// PEM private key for wss://.
    #[arg(long, requires = "tls_cert")]
    tls_key: Option<PathBuf>,
    /// Host name or IP shown in join links.
    #[arg(long, default_value = "localhost")]
    public_host: String,
    #[arg(long, default_value_t = 32)]
    max_players: usize,
}

#[tokio::main]
async fn main() -> ExitCode {
    tracing_subscriber::fmt()
        .with_env_filter(
            tracing_subscriber::EnvFilter::try_from_default_env().unwrap_or_else(|_| "info".into()),
        )
        .init();
    match run(Args::parse()).await {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("error: {e}");
            ExitCode::FAILURE
        }
    }
}

async fn run(args: Args) -> Result<(), Box<dyn std::error::Error>> {
    if !(1..=255).contains(&args.max_players) {
        return Err("--max-players must be between 1 and 255".into());
    }
    let bytes = std::fs::read(&args.map)?;
    let map = MapFile::parse(&bytes)?;
    tracing::info!(
        "map {:?} by {:?} ({})",
        map.header.metadata.name,
        map.header.metadata.author,
        map.header.content_hash.to_hex()
    );
    let game = Game::new(
        map,
        GameConfig {
            max_players: args.max_players,
            ..Default::default()
        },
    )?;
    let _handle = start(
        game,
        NetConfig {
            ws_addr: args.listen,
            tls: args.tls_cert.zip(args.tls_key),
            webtransport_port: (args.webtransport_port != 0).then_some(args.webtransport_port),
            public_host: args.public_host,
        },
    )
    .await?;
    tokio::signal::ctrl_c().await?;
    tracing::info!("shutting down");
    Ok(())
}
