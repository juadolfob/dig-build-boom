# Networking

Specs: `net/protocol`, `net/sync`, `combat/hit-detection`, `server/hosting`. Decisions: P4, N1–N11. Code: `src/shared/Protocol`, `src/shared/Match`, `src/shared/Session`, `src/server/Main.server`.

## Authority

The server decides positions, hits and the world (decisions N1, N2). Clients send inputs, never positions; a modified client can't move faster or shoot through walls, because the server runs the same rules on those inputs.

The match itself (`Match`) is pure Luau with no Roblox calls: the server script feeds it decoded messages and ticks it, and gives it functions that send buffers to players. That's what lets the Lune harness run whole matches (spawn, shoot, dig, grenades, streaming, collapse) with simulated clients, latency and packet loss.

## Remotes and messages

Three remotes, created by `src/server/Main.server`:

| Remote | Kind | Carries |
|---|---|---|
| input | `UnreliableRemoteEvent`, client → server | input frames, sent every second tick with the newest 8 frames |
| state | `UnreliableRemoteEvent`, server → client | the own player's acknowledged state and other players' snapshots, 30 Hz |
| event | `RemoteEvent` (reliable, ordered), both ways | everything else: welcome, spawns, deaths, block changes, regions, collapses, shots, grenades, explosions, god and war mode, messages, settings |

**Why unreliable for inputs and states:** they're sent continuously and superseded by the next message, so a lost one shouldn't stall the others. Each input message repeats the last 8 frames, so a lost message is covered by the next one (decision N3).

**Encoding:** every message is a `buffer` starting with a type byte (`CL_*` from the client, `SV_*` from the server), written and read by `Protocol` on both sides, so they can't disagree. Unreliable messages stay under 900 bytes, which Roblox drops above. Malformed messages count as strikes: 20 within 10 s gets the player removed (`GameConfig.maxMalformed`).

## Inputs and prediction

- **Frames:** the client samples input at a fixed 60 Hz: movement keys, view yaw and pitch (quantized, so client and server simulate the exact same angles) and tool buttons. Each frame gets a sequence number.
- **Prediction:** `Session.fixedTick` applies each frame to the own player immediately with `PlayerSim` (movement, then tools), the same code the server runs, and keeps it in a pending list.
- **Server side:** `Match` queues each player's frames (at most 64 waiting) and applies them in sequence order, at most 3 per tick, with a short burst allowance for frames arriving in clumps. A gap of missing frames is filled by repeating the last one, up to 30 ticks.
- **Reconciliation:** with every state the server says which frame it applied last. The client resets its player to that state, drops the acknowledged frames, and replays the rest. Any visible difference is blended away over 0.1 s instead of snapping (`Session.SMOOTHING`).
- **Drawing between steps:** the camera is drawn part of the way from the position before the newest step to the one after it, by the time since that step. This keeps motion smooth above 60 fps for at most one step (17 ms) of delay; turning isn't delayed (`support-high-frame-rates`).
- **Why it's right almost every time:** both sides run identical deterministic code on identical inputs. A Lune test checks that a recorded input sequence gives bit-identical positions, and another that walking around produces no corrections at all.

## Other players

- The server sends each client a snapshot of every other player it may see every second tick (30 Hz), 20 bytes each: position (3 × u16), view yaw and pitch, velocity, state flags (crouched, sprinting, hanging, god mode…) and the held tool.
- **Precision:** positions are 16-bit, scaled to the map: 1/64 m up to 1024 m across, 1/32 m up to 2048 m (`Protocol.positionScale`, sent with each message).
- **Interpolation:** clients draw others 6 ticks (100 ms) behind the newest snapshot, on a clock that drifts back into line smoothly when snapshots arrive early or late. Motion stays continuous at any frame rate.

## Lag compensation

The server records every living player's box for the last 16 ticks. When a shot arrives, it rewinds the targets to the tick the shooter saw, at most 15 ticks (250 ms) back, and tests the ray against those boxes with head, torso and leg zones (`combat/hit-detection`, decision N2). Blocks aren't rewound: a shot hits the world as it is now.

## Streaming the map

(`support-large-maps`, decision N6, spec `net/sync` Map delivery, Region streaming, Waiting for nearby regions.)

- **Requests:** a client asks for the 64 m regions within 200 m of its player, nearest first, at most 4 at a time and 8 per second; while waiting to spawn, around its team's spawn areas. It drops regions beyond 264 m (the gap stops regions flickering in and out at the boundary). Requests time out after 10 s and are asked again.
- **Snapshots:** the server answers with the region exactly as its world has it now, edits included, in the package encoding, zstd-compressed. It caches each encoded region and re-encodes only after the region changed.
- **Ordering:** block changes (`SV_BLOCKS`) and collapses (`SV_COLLAPSE`) carry the tick they happened at. A change for a region still in flight waits until it arrives, then applies only if it's newer than the snapshot. So a client never misses an edit and never applies one twice.
- **Readiness gate:** the client doesn't simulate or send movement while any region within 32 m of its player is missing. Otherwise it would predict on missing ground and disagree with the server. The server doesn't move a player whose inputs don't arrive, so both wait together.
- **Spawning:** a player spawns once their client reports the world (header and overview) is ready (`CL_WORLD_READY`) and they have chosen a team (`CL_CHOOSE_TEAM`). Until they choose, `SV_JOINED` carries the smaller team as a suggestion, used only to load that area first.
- **Why streaming:** players hold only the map around them, which bounds memory on 2 km maps. Joining needs no full download and no replay of changes.

## Block changes and collapses

- Every accepted change is collected during the tick and sent to everyone at the end of it, in the order applied, tagged with the tick.
- When something loses support, the server sends the fallen groups (`SV_COLLAPSE`, 15 bytes per entry, up to 4000 entries per message). Clients remove those blocks and draw the falling piece (see [gameplay.md](gameplay.md)).

## Fog of war

The server doesn't send a client the state of an enemy more than 136 m away; teammates are always sent (decision N11). That's beyond the 110 m view, with a margin for players running into view. Wallhacks can't show what never arrives.

## Server and hosting

- **Players and bandwidth:** Roblox runs the servers. Server size is an experience setting (default 32, at most 64), aiming at 50 KB/s or less per client (decision N4).
- **Settings storage:** settings are saved per account through the server in a DataStore (`CL_SAVE_SETTINGS`, `SV_SETTINGS`). In Studio this needs "Enable Studio Access to API Services". Without it the game warns and uses defaults.
- **Configuration:** `src/server/GameConfig` sets the map, spawn areas for maps without their own, the fog colour, the developer accounts allowed god mode on live servers, god mode at the start of Studio playtests, and the malformed-message limits.
