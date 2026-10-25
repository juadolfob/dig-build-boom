# Improvements backlog

Things to improve later, collected while building `define-core-foundation` (Rust prototype) and the Roblox version (`roblox.md`). These aren't bugs in the specs. They are known shortcuts, measured weak spots, and changes to make once a dependency or browser catches up.

| File | What's in it |
|---|---|
| [when-dependencies-update.md](when-dependencies-update.md) | Upgrades unlocked by newer crates, browsers or web APIs |
| [performance.md](performance.md) | Measured or obvious speed, memory and size wins |
| [netcode.md](netcode.md) | Networking and synchronisation improvements |
| [gameplay-and-feel.md](gameplay-and-feel.md) | Movement, water and tuning items to revisit |
| [security-and-robustness.md](security-and-robustness.md) | Abuse resistance and failure handling |
| [tooling.md](tooling.md) | Build, CI, testing and developer-experience items |
| [roblox.md](roblox.md) | Follow-ups for the Roblox version (measure in Studio, memory, missing gameplay, netcode, tooling) |
| [view-distance-options.md](view-distance-options.md) | Ways to draw more of the world on Roblox, compared: what each gains, costs and changes for players |

Each entry says **why** it matters, **when** to do it, and, where useful, which **files** are involved. When an item is done, delete it here and mention it in the commit or OpenSpec change that does it. An item that changes behaviour needs an OpenSpec change, not just a code edit.
