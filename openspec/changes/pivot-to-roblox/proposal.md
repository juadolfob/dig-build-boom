# Proposal

## Why

Running our own game means hosting servers, finding players, taking payments and paying for cloud hardware, all before the game is fun. Roblox provides hosting, matchmaking, a large player base and monetization. We move WebSpades onto Roblox now, while only the foundation and the first weapons exist and switching is cheapest.

## What Changes

- **BREAKING** The game becomes a Roblox experience written in Luau. The Rust browser/native client, the Rust server and our custom protocol are frozen as a prototype (git tag `rust-prototype`) and not developed further.
- Gameplay rules stay as specified: 0.5 m blocks, AoS movement values in meters, server authority with client prediction and lag compensation, teams, weapons, building, block damage. They are re-implemented as shared Luau modules that run on the Roblox server, on the Roblox client, and under Lune for automated tests.
- Scale: 1 stud = 0.5 m = one block. The player is 5.4 studs tall and walks at 16 studs/s, which happen to be Roblox's own defaults.
- **BREAKING** Networking moves to Roblox remote events carrying binary buffers. Our transports, framing, handshake, version negotiation, keep-alive, map caching and chunk streaming are removed; Roblox handles connections, versions and delivering the place.
- Maps ship inside the place as a compressed package built by a new `webspades-tools export-roblox` command from `.vxl` or `.wsmap`. `.wsmap` stays the editable exchange format.
- World memory budget: 1 m cells with optional 0.5 m detail, so an AoS-sized map fits in Roblox client memory.
- Fog of war: enemies beyond the 128 m view distance are not sent to clients.
- Input: crouch is Ctrl everywhere (there are no browser shortcuts to fight). Browser-only requirements are removed. Settings are saved per Roblox account.
- New tooling: Rojo, Lune, StyLua and luau-lsp. Studio playtests replace browser tests.

## Capabilities

### New Capabilities
- `server/hosting`: Roblox servers, server size, which map a server loads, the game configuration module.
- `dev/build`: building the place from the repository, shared-code tests outside Roblox, determinism check, formatting and type checks.

### Modified Capabilities
- `client/platform`: Roblox client instead of browser and native builds; new performance target.
- `client/input`: Ctrl crouch everywhere, Roblox mouse lock, settings saved per account; browser protections and the BetterSpades import removed.
- `net/protocol`: Roblox remotes replace transports, framing, handshake and keep-alive; display names.
- `net/sync`: map delivered with the place plus a change log on join, fog of war, Roblox bandwidth budget; map cache and chunk streaming removed.
- `world/map-format`: adds the Roblox map package.
- `world/voxel-grid`: adds a memory budget.

## Impact

- New: `default.project.json` (Rojo), `src/` (Luau), `tests/` (Lune), `rokit.toml` (tool versions), `stylua.toml`, `.luaurc`, build/test/check scripts.
- `crates/tools` gains `export-roblox`. `crates/{sim,proto,client,server}` are frozen and removed once the Roblox game reaches parity.
- `docs/decisions.md`: new platform decisions; N3, N5, N6, N7 and C2 superseded.
- Developers need Roblox Studio (free) and a Roblox account to playtest and publish. The experience needs "Allow Mesh / Image APIs" turned on, because the world is drawn with editable meshes.
- Not in this change: monetization, private servers, phone/tablet/console controls, a server browser (Roblox provides discovery), moderation tools beyond Roblox's own.
