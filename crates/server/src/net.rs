//! Transports and the 60 Hz loop that drives [`Game`].

use std::net::SocketAddr;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use futures_util::{SinkExt, StreamExt};
use tokio::io::{AsyncRead, AsyncWrite};
use tokio::net::TcpListener;
use tokio::sync::mpsc::{UnboundedReceiver, UnboundedSender, unbounded_channel};
use tokio_tungstenite::tungstenite::Message;
use tokio_tungstenite::tungstenite::protocol::frame::coding::CloseCode;
use tokio_tungstenite::tungstenite::protocol::{CloseFrame, WebSocketConfig};
use tracing::{info, warn};
use webspades_proto::MAX_MESSAGE_SIZE;
use webspades_sim::{BlockPos, Rgb};

use crate::game::{CloseReason, ConnId, Frame, Game, Outgoing, TICK_RATE};

/// Events from transports (and admin commands) to the game loop.
#[derive(Debug)]
pub enum Event {
    Connect(ConnId, UnboundedSender<Outgoing>),
    Frame(ConnId, Frame),
    Disconnect(ConnId),
    EditBlock(BlockPos, Option<Rgb>),
    SetFog(u32),
}

/// A self-signed WebTransport certificate is created this often…
pub const CERT_RENEW: Duration = Duration::from_secs(7 * 24 * 3600);
/// …and is valid this many days (browsers allow at most 14).
pub const CERT_VALID_DAYS: u32 = 14;

#[derive(Debug, Clone)]
pub struct NetConfig {
    pub ws_addr: SocketAddr,
    /// PEM certificate chain and private key for `wss://`. Without them the server speaks `ws://`.
    pub tls: Option<(PathBuf, PathBuf)>,
    /// WebTransport UDP port, if enabled.
    pub webtransport_port: Option<u16>,
    /// Host name or IP used in printed join links.
    pub public_host: String,
}

/// A running server.
#[derive(Debug, Clone)]
pub struct ServerHandle {
    pub events: UnboundedSender<Event>,
    pub ws_addr: SocketAddr,
    pub webtransport_port: Option<u16>,
    /// Current WebTransport certificate SHA-256 fingerprint (hex), if enabled.
    pub cert_hash: Arc<Mutex<Option<String>>>,
}

static NEXT_CONN: AtomicU64 = AtomicU64::new(1);

/// Start the game loop and listeners. Returns once everything is listening.
pub async fn start(game: Game, net: NetConfig) -> std::io::Result<ServerHandle> {
    let _ = tokio_rustls::rustls::crypto::ring::default_provider().install_default();
    let (events, rx) = unbounded_channel();
    tokio::spawn(game_loop(game, rx));

    let listener = TcpListener::bind(net.ws_addr).await?;
    let ws_addr = listener.local_addr()?;
    let tls = match &net.tls {
        Some((cert, key)) => Some(load_tls(cert, key)?),
        None => None,
    };
    let scheme = if tls.is_some() { "wss" } else { "ws" };
    info!(
        "WebSocket listening on {ws_addr}; join link: ?server={scheme}://{}:{}",
        net.public_host,
        ws_addr.port()
    );
    tokio::spawn(accept_websockets(listener, tls, events.clone()));

    let cert_hash = Arc::new(Mutex::new(None));
    if let Some(port) = net.webtransport_port {
        start_webtransport(
            port,
            net.public_host.clone(),
            events.clone(),
            cert_hash.clone(),
        )
        .await?;
    }
    Ok(ServerHandle {
        events,
        ws_addr,
        webtransport_port: net.webtransport_port,
        cert_hash,
    })
}

async fn game_loop(mut game: Game, mut rx: UnboundedReceiver<Event>) {
    let mut interval = tokio::time::interval(Duration::from_secs(1) / TICK_RATE);
    interval.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Burst);
    loop {
        tokio::select! {
            event = rx.recv() => match event {
                Some(Event::Connect(id, out)) => game.connect(id, out),
                Some(Event::Frame(id, frame)) => game.receive(id, frame),
                Some(Event::Disconnect(id)) => game.disconnect(id),
                Some(Event::EditBlock(pos, colour)) => {
                    if let Err(e) = game.edit_block(pos, colour) {
                        warn!("block edit at {pos:?} refused: {e}");
                    }
                }
                Some(Event::SetFog(rgb)) => game.set_fog(rgb),
                None => return,
            },
            _ = interval.tick() => game.tick(),
        }
    }
}

fn load_tls(
    cert: &std::path::Path,
    key: &std::path::Path,
) -> std::io::Result<tokio_rustls::TlsAcceptor> {
    use std::io::{BufReader, Error};
    let certs = rustls_pemfile::certs(&mut BufReader::new(std::fs::File::open(cert)?))
        .collect::<Result<Vec<_>, _>>()?;
    let key = rustls_pemfile::private_key(&mut BufReader::new(std::fs::File::open(key)?))?
        .ok_or_else(|| Error::other("no private key found in the key file"))?;
    let config = tokio_rustls::rustls::ServerConfig::builder()
        .with_no_client_auth()
        .with_single_cert(certs, key)
        .map_err(Error::other)?;
    Ok(tokio_rustls::TlsAcceptor::from(Arc::new(config)))
}

async fn accept_websockets(
    listener: TcpListener,
    tls: Option<tokio_rustls::TlsAcceptor>,
    events: UnboundedSender<Event>,
) {
    loop {
        let Ok((tcp, peer)) = listener.accept().await else {
            continue;
        };
        let _ = tcp.set_nodelay(true);
        let events = events.clone();
        let tls = tls.clone();
        tokio::spawn(async move {
            let result = match tls {
                Some(acceptor) => match acceptor.accept(tcp).await {
                    Ok(stream) => serve_websocket(stream, events).await,
                    Err(e) => Err(e.to_string()),
                },
                None => serve_websocket(tcp, events).await,
            };
            if let Err(e) = result {
                info!("websocket {peer}: {e}");
            }
        });
    }
}

async fn serve_websocket<S>(stream: S, events: UnboundedSender<Event>) -> Result<(), String>
where
    S: AsyncRead + AsyncWrite + Unpin,
{
    let config = WebSocketConfig::default()
        .max_message_size(Some(MAX_MESSAGE_SIZE * 2))
        .max_frame_size(Some(MAX_MESSAGE_SIZE * 2));
    let ws = tokio_tungstenite::accept_async_with_config(stream, Some(config))
        .await
        .map_err(|e| e.to_string())?;
    let (mut sink, mut source) = ws.split();
    let id = NEXT_CONN.fetch_add(1, Ordering::Relaxed);
    let (out_tx, mut out_rx) = unbounded_channel();
    let _ = events.send(Event::Connect(id, out_tx));

    let result = loop {
        tokio::select! {
            incoming = source.next() => match incoming {
                Some(Ok(Message::Binary(bytes))) => {
                    let _ = events.send(Event::Frame(id, Frame::Binary(bytes.into())));
                }
                Some(Ok(Message::Text(_))) => {
                    let _ = events.send(Event::Frame(id, Frame::Text));
                }
                Some(Ok(Message::Close(_))) | None => break Ok(()),
                Some(Ok(_)) => {}
                Some(Err(e)) => break Err(e.to_string()),
            },
            outgoing = out_rx.recv() => match outgoing {
                Some(Outgoing::Frame(bytes)) => {
                    if let Err(e) = sink.send(Message::Binary(bytes.into())).await {
                        break Err(e.to_string());
                    }
                }
                Some(Outgoing::Close(reason)) => {
                    let code = match reason {
                        CloseReason::ProtocolError(_) => CloseCode::Protocol,
                        CloseReason::Timeout => CloseCode::Away,
                        CloseReason::Rejected => CloseCode::Policy,
                    };
                    let mut text = reason.describe();
                    text.truncate(120);
                    let _ = sink.send(Message::Close(Some(CloseFrame { code, reason: text.into() }))).await;
                    break Ok(());
                }
                None => break Ok(()),
            },
        }
    };
    let _ = events.send(Event::Disconnect(id));
    result
}

fn self_signed_identity(host: &str) -> Result<wtransport::Identity, String> {
    let mut names = vec![
        "localhost".to_string(),
        "127.0.0.1".to_string(),
        "::1".to_string(),
    ];
    if !names.iter().any(|n| n == host) {
        names.push(host.to_string());
    }
    wtransport::Identity::self_signed_builder()
        .subject_alt_names(names)
        .from_now_utc()
        .validity_days(CERT_VALID_DAYS)
        .build()
        .map_err(|e| e.to_string())
}

fn fingerprint(identity: &wtransport::Identity) -> String {
    identity.certificate_chain().as_slice()[0]
        .hash()
        .fmt(wtransport::tls::Sha256DigestFmt::DottedHex)
        .replace(':', "")
}

fn wt_config(port: u16, identity: wtransport::Identity) -> wtransport::ServerConfig {
    wtransport::ServerConfig::builder()
        .with_bind_default(port)
        .with_identity(identity)
        .keep_alive_interval(Some(Duration::from_secs(3)))
        .build()
}

async fn start_webtransport(
    port: u16,
    host: String,
    events: UnboundedSender<Event>,
    cert_hash: Arc<Mutex<Option<String>>>,
) -> std::io::Result<()> {
    let identity = self_signed_identity(&host).map_err(std::io::Error::other)?;
    let renew_host = host.clone();
    let publish = move |hash: &str, cert_hash: &Arc<Mutex<Option<String>>>| {
        *cert_hash.lock().expect("not poisoned") = Some(hash.to_owned());
        info!("WebTransport join link: ?server=https://{host}:{port}&certhash={hash}");
    };
    publish(&fingerprint(&identity), &cert_hash);
    let endpoint = Arc::new(wtransport::Endpoint::server(wt_config(port, identity))?);

    // Renew the self-signed certificate well before it expires.
    let renew = endpoint.clone();
    let renew_hash = cert_hash.clone();
    tokio::spawn(async move {
        let mut interval = tokio::time::interval(CERT_RENEW);
        interval.tick().await;
        loop {
            interval.tick().await;
            match self_signed_identity(&renew_host) {
                Ok(identity) => {
                    let hash = fingerprint(&identity);
                    match renew.reload_config(wt_config(port, identity), false) {
                        Ok(()) => publish(&hash, &renew_hash),
                        Err(e) => warn!("WebTransport certificate renewal failed: {e}"),
                    }
                }
                Err(e) => warn!("WebTransport certificate renewal failed: {e}"),
            }
        }
    });

    tokio::spawn(async move {
        loop {
            let incoming = endpoint.accept().await;
            let events = events.clone();
            tokio::spawn(async move {
                if let Err(e) = serve_webtransport(incoming, events).await {
                    info!("webtransport: {e}");
                }
            });
        }
    });
    Ok(())
}

async fn serve_webtransport(
    incoming: wtransport::endpoint::IncomingSession,
    events: UnboundedSender<Event>,
) -> Result<(), String> {
    let request = incoming.await.map_err(|e| e.to_string())?;
    let connection = request.accept().await.map_err(|e| e.to_string())?;
    let (mut send, mut recv) = connection.accept_bi().await.map_err(|e| e.to_string())?;
    let id = NEXT_CONN.fetch_add(1, Ordering::Relaxed);
    let (out_tx, mut out_rx) = unbounded_channel();
    let _ = events.send(Event::Connect(id, out_tx));

    // Frames on the stream are a u32 LE length followed by the message.
    let reader_events = events.clone();
    let reader = async move {
        let mut len = [0u8; 4];
        loop {
            recv.read_exact(&mut len).await.map_err(|e| e.to_string())?;
            let n = u32::from_le_bytes(len) as usize;
            if n > MAX_MESSAGE_SIZE {
                // Let the game produce the protocol error and close.
                let _ = reader_events.send(Event::Frame(
                    id,
                    Frame::Binary(vec![0; MAX_MESSAGE_SIZE + 1]),
                ));
                return Ok::<(), String>(());
            }
            let mut buf = vec![0u8; n];
            recv.read_exact(&mut buf).await.map_err(|e| e.to_string())?;
            let _ = reader_events.send(Event::Frame(id, Frame::Binary(buf)));
        }
    };
    let writer = async {
        while let Some(out) = out_rx.recv().await {
            match out {
                Outgoing::Frame(bytes) => {
                    send.write_all(&(bytes.len() as u32).to_le_bytes())
                        .await
                        .map_err(|e| e.to_string())?;
                    send.write_all(&bytes).await.map_err(|e| e.to_string())?;
                }
                Outgoing::Close(reason) => {
                    let code = match reason {
                        CloseReason::ProtocolError(_) => 1u32,
                        CloseReason::Timeout => 2,
                        CloseReason::Rejected => 3,
                    };
                    connection.close(code.into(), reason.describe().as_bytes());
                    break;
                }
            }
        }
        Ok::<(), String>(())
    };
    let result = tokio::select! {
        r = reader => r,
        r = writer => r,
    };
    let _ = events.send(Event::Disconnect(id));
    result
}
