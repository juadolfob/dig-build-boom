# Security and robustness

- **Connection flooding.** There's no limit on connections per IP, or on how long a connection can sit without sending its hello. Add both.
- **Player names.** Only length, control characters and uniqueness are checked. Consider a configurable name filter, and normalising names so look-alike Unicode characters can't impersonate other players.
- **Limits when reading maps.** Decompressing a chunk is capped at the largest possible chunk size, but the `.wsmap` header and chunk-table sizes are only limited by the file size. Add explicit caps before reading untrusted files, such as maps from the internet or the browser cache.
- **piqueserver `.txt` import** never runs the file's code. Keep it that way: any future spawn-area importer must also only read the file, never run it.
- **WebTransport certificates** renew every 7 days. Make sure the new fingerprint reaches players (through the server list) before the old certificate expires at 14 days.
- **`wss://` certificates** are loaded once, at server start. Reload them when the files change; Let's Encrypt renews every 60 days or so.
- **Unlimited outgoing queues.** Each connection's outgoing queue has no size limit, so a client that never reads can grow the server's memory. Switch to bounded queues and drop clients that fall too far behind.
- **Admin commands have no login.** Block edits and fog changes (`Event::EditBlock`, `Event::SetFog`) exist for tests and future admin tools. Nothing exposes them over the network yet, so there's no authentication. The moderation change (decision N10 in `docs/decisions.md`) must add it.
