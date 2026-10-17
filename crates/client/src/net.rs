//! Connections to a server: WebSocket or WebTransport, natively (background thread + tokio) or in
//! the browser (browser APIs). Both give the same interface: send messages, poll events.

use webspades_proto::{self as proto, ClientMsg, ServerMsg};

/// A parsed server address.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Address {
    /// `ws://` or `wss://` URL.
    WebSocket(String),
    /// `https://host:port` plus the SHA-256 certificate fingerprint (hex) for self-signed servers.
    WebTransport {
        url: String,
        cert_hash: Option<String>,
    },
}

impl Address {
    /// Accepts `ws://…`, `wss://…`, `https://…` (WebTransport) or a bare `host:port` (WebSocket).
    pub fn parse(server: &str, cert_hash: Option<&str>) -> Result<Self, String> {
        let server = server.trim();
        if server.is_empty() {
            return Err("enter a server address".into());
        }
        let hash = cert_hash
            .map(|h| h.trim().replace(':', "").to_ascii_lowercase())
            .filter(|h| !h.is_empty());
        if let Some(h) = &hash {
            if h.len() != 64 || !h.chars().all(|c| c.is_ascii_hexdigit()) {
                return Err("the certificate fingerprint must be 64 hex characters".into());
            }
        }
        if server.starts_with("ws://") || server.starts_with("wss://") {
            Ok(Address::WebSocket(server.to_owned()))
        } else if server.starts_with("https://") {
            Ok(Address::WebTransport {
                url: server.to_owned(),
                cert_hash: hash,
            })
        } else if server.contains("://") {
            Err("use ws://, wss:// or https:// (WebTransport)".into())
        } else {
            Ok(Address::WebSocket(format!("ws://{server}")))
        }
    }
}

#[derive(Debug, Clone, PartialEq)]
pub enum NetEvent {
    Message(ServerMsg),
    Closed(String),
}

fn decode_event(bytes: &[u8]) -> NetEvent {
    match proto::decode::<ServerMsg>(bytes) {
        Ok(m) => NetEvent::Message(m),
        Err(e) => NetEvent::Closed(format!("bad message from server: {e}")),
    }
}

#[cfg(not(target_arch = "wasm32"))]
pub use native::Connection;
#[cfg(target_arch = "wasm32")]
pub use web::Connection;

#[cfg(not(target_arch = "wasm32"))]
mod native {
    use std::sync::mpsc;

    use futures_util::{SinkExt, StreamExt};
    use tokio::sync::mpsc::{UnboundedSender, unbounded_channel};
    use tokio_tungstenite::tungstenite::Message;

    use super::*;

    /// A connection running on its own thread.
    #[derive(Debug)]
    pub struct Connection {
        out: UnboundedSender<Vec<u8>>,
        events: mpsc::Receiver<NetEvent>,
    }

    impl Connection {
        pub fn open(address: Address) -> Self {
            let (out, mut out_rx) = unbounded_channel::<Vec<u8>>();
            let (events_tx, events) = mpsc::channel();
            std::thread::spawn(move || {
                let rt = tokio::runtime::Builder::new_current_thread()
                    .enable_all()
                    .build()
                    .expect("tokio runtime");
                let tx = events_tx.clone();
                let result: Result<(), String> = rt.block_on(async move {
                    match address {
                        Address::WebSocket(url) => {
                            let (ws, _) = tokio_tungstenite::connect_async(url.as_str())
                                .await
                                .map_err(|e| e.to_string())?;
                            let (mut sink, mut stream) = ws.split();
                            loop {
                                tokio::select! {
                                    m = stream.next() => match m {
                                        Some(Ok(Message::Binary(b))) => { let _ = tx.send(decode_event(&b)); }
                                        Some(Ok(Message::Close(frame))) => {
                                            return Err(frame.map(|f| f.reason.to_string()).unwrap_or_else(|| "closed".into()));
                                        }
                                        Some(Ok(_)) => {}
                                        Some(Err(e)) => return Err(e.to_string()),
                                        None => return Err("connection closed".into()),
                                    },
                                    o = out_rx.recv() => match o {
                                        Some(bytes) => sink.send(Message::Binary(bytes.into())).await.map_err(|e| e.to_string())?,
                                        None => return Ok(()),
                                    },
                                }
                            }
                        }
                        Address::WebTransport { url, cert_hash } => {
                            let builder = wtransport::ClientConfig::builder().with_bind_default();
                            let config = match cert_hash {
                                Some(hex) => {
                                    let bytes: Vec<u8> = (0..32)
                                        .map(|i| u8::from_str_radix(&hex[i * 2..i * 2 + 2], 16).unwrap_or(0))
                                        .collect();
                                    let digest: [u8; 32] = bytes.try_into().expect("32 bytes");
                                    builder
                                        .with_server_certificate_hashes([wtransport::tls::Sha256Digest::new(digest)])
                                        .build()
                                }
                                None => builder.with_native_certs().build(),
                            };
                            let endpoint = wtransport::Endpoint::client(config).map_err(|e| e.to_string())?;
                            let conn = endpoint.connect(url.as_str()).await.map_err(|e| e.to_string())?;
                            let (mut send, mut recv) = conn
                                .open_bi()
                                .await
                                .map_err(|e| e.to_string())?
                                .await
                                .map_err(|e| e.to_string())?;
                            let reader = async {
                                let mut len = [0u8; 4];
                                loop {
                                    recv.read_exact(&mut len).await.map_err(|e| e.to_string())?;
                                    let mut buf = vec![0u8; u32::from_le_bytes(len) as usize];
                                    recv.read_exact(&mut buf).await.map_err(|e| e.to_string())?;
                                    let _ = tx.send(decode_event(&buf));
                                }
                                #[allow(unreachable_code)]
                                Ok::<(), String>(())
                            };
                            let writer = async {
                                while let Some(bytes) = out_rx.recv().await {
                                    send.write_all(&(bytes.len() as u32).to_le_bytes()).await.map_err(|e| e.to_string())?;
                                    send.write_all(&bytes).await.map_err(|e| e.to_string())?;
                                }
                                Ok::<(), String>(())
                            };
                            tokio::select! { r = reader => r, r = writer => r }
                        }
                    }
                });
                let _ = events_tx.send(NetEvent::Closed(match result {
                    Ok(()) => "disconnected".into(),
                    Err(e) => e,
                }));
            });
            Self { out, events }
        }

        pub fn send(&self, msg: &ClientMsg) {
            let _ = self.out.send(proto::encode(msg));
        }

        pub fn poll(&self) -> Vec<NetEvent> {
            self.events.try_iter().collect()
        }
    }
}

#[cfg(target_arch = "wasm32")]
mod web {
    use std::cell::RefCell;
    use std::rc::Rc;

    use wasm_bindgen::JsCast;
    use wasm_bindgen::prelude::*;

    use super::*;
    use crate::web::glue;

    enum Inner {
        WebSocket(web_sys::WebSocket),
        WebTransport(glue::WtHandle),
    }

    /// A connection using the browser's WebSocket or WebTransport.
    pub struct Connection {
        inner: Option<Inner>,
        events: Rc<RefCell<Vec<NetEvent>>>,
        _closures: Vec<Box<dyn std::any::Any>>,
    }

    impl std::fmt::Debug for Connection {
        fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
            f.write_str("Connection")
        }
    }

    impl Connection {
        pub fn open(address: Address) -> Self {
            let events = Rc::new(RefCell::new(Vec::new()));
            let on_message = {
                let events = events.clone();
                Closure::<dyn FnMut(js_sys::Uint8Array)>::new(move |bytes: js_sys::Uint8Array| {
                    events.borrow_mut().push(decode_event(&bytes.to_vec()));
                })
            };
            let on_close = {
                let events = events.clone();
                Closure::<dyn FnMut(String)>::new(move |reason: String| {
                    events.borrow_mut().push(NetEvent::Closed(reason));
                })
            };
            let inner = match address {
                Address::WebSocket(url) => match web_sys::WebSocket::new(&url) {
                    Ok(ws) => {
                        ws.set_binary_type(web_sys::BinaryType::Arraybuffer);
                        glue::ws_attach(
                            &ws,
                            on_message.as_ref().unchecked_ref(),
                            on_close.as_ref().unchecked_ref(),
                        );
                        Some(Inner::WebSocket(ws))
                    }
                    Err(e) => {
                        events.borrow_mut().push(NetEvent::Closed(format!("{e:?}")));
                        None
                    }
                },
                Address::WebTransport { url, cert_hash } => {
                    Some(Inner::WebTransport(glue::wt_connect(
                        &url,
                        cert_hash.as_deref().unwrap_or(""),
                        on_message.as_ref().unchecked_ref(),
                        on_close.as_ref().unchecked_ref(),
                    )))
                }
            };
            Self {
                inner,
                events,
                _closures: vec![Box::new(on_message), Box::new(on_close)],
            }
        }

        pub fn send(&self, msg: &ClientMsg) {
            let bytes = proto::encode(msg);
            match &self.inner {
                Some(Inner::WebSocket(ws)) => {
                    if ws.ready_state() == web_sys::WebSocket::OPEN {
                        let _ = ws.send_with_u8_array(&bytes);
                    } else {
                        glue::ws_queue(ws, &bytes);
                    }
                }
                Some(Inner::WebTransport(h)) => h.send(&bytes),
                None => {}
            }
        }

        pub fn poll(&self) -> Vec<NetEvent> {
            std::mem::take(&mut self.events.borrow_mut())
        }
    }

    impl Drop for Connection {
        fn drop(&mut self) {
            match &self.inner {
                Some(Inner::WebSocket(ws)) => {
                    let _ = ws.close();
                }
                Some(Inner::WebTransport(h)) => h.close(),
                None => {}
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_addresses() {
        assert_eq!(
            Address::parse("localhost:32887", None),
            Ok(Address::WebSocket("ws://localhost:32887".into()))
        );
        assert_eq!(
            Address::parse("wss://game.example:443", None),
            Ok(Address::WebSocket("wss://game.example:443".into()))
        );
        let hash = "AB".repeat(32);
        assert_eq!(
            Address::parse("https://1.2.3.4:32888", Some(&hash)),
            Ok(Address::WebTransport {
                url: "https://1.2.3.4:32888".into(),
                cert_hash: Some("ab".repeat(32)),
            })
        );
        assert!(Address::parse("https://x:1", Some("abc")).is_err());
        assert!(Address::parse("ftp://x", None).is_err());
        assert!(Address::parse("  ", None).is_err());
    }
}
