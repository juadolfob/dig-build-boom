# Networking and synchronisation

- **Use WebTransport datagrams for inputs and player updates.** Today everything goes over one reliable stream, so one lost packet holds up everything behind it. Each input message already repeats the last 3 frames, which was designed for unreliable datagrams.
- **A client that stops sending freezes in place on the server.** The server only moves a player when their inputs arrive, so a stalled client hangs in mid-air for everyone else. One option: after N ticks without input, simulate the player with no keys pressed so gravity applies, and drop or replay that client's late inputs. This needs a spec decision.
- **The input limit is fixed**: one per tick, a burst of 6, and at most 3 per tick. Tune it with real latency and jitter data. Consider refilling the burst more slowly.
- **Lag compensation** (rewinding targets up to 250 ms to check hits) comes with the weapons change. The server will need a short history of each player's positions; add it then.
- **Only send nearby players**: send other players' states within some distance, plus team members. This matters above about 32 players.
- **Send player updates as differences** from the last update instead of full states (see [performance.md](performance.md)).
- **Reconnecting**: a dropped connection currently means joining from scratch. The map cache makes that cheap, but a short window to resume could keep the player's slot.
- **Map loading order with team spawns**: chunks are sent in order of distance from a single spawn point. Once teams have their own spawns, order the chunks for each player by their own spawn.
- **Server list and certificate fingerprints**: the server list is decision N7 in `docs/decisions.md`. Today a WebTransport server's certificate fingerprint is only shared through join links. The server list should publish it, and update it whenever the certificate renews (every 7 days).
- **Timing for other players**: other players are always drawn a fixed 6 ticks (100 ms) behind the newest update. Adapt that delay to the measured jitter.
