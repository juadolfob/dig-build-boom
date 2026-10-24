Verification tags: **[lune]** automated Lune tests · **[check]** StyLua + luau-lsp · **[studio]** manual Studio playtest. Builds on `support-large-maps`.

## 1. Shared support check

- [ ] 1.1 `Shared.Collapse`: whole-cell and sub-block nodes, neighbour generation across faces, keys **[lune]**
- [ ] 1.2 Downward-first search with a bucket queue, supported/falling/too-big outcomes, shared supported marks per batch **[lune]**
- [ ] 1.3 Shortcut through uniformly solid chunks; per-tick budget with carried-over seeds **[lune]**
- [ ] 1.4 Tests for every scenario in the spec, plus a timing benchmark (crater on terrain, tall tower, long bridge) **[lune]**

## 2. Match and protocol

- [ ] 2.1 Gather removals per tick (spade, bullets, grenades), run the check after the tick's actions, remove groups with the water rule, clear block damage, no refunds **[lune]**
- [ ] 2.2 `SV_COLLAPSE` (tick, id, nodes with before/after values) instead of per-block messages; region versions still bumped **[lune]**
- [ ] 2.3 `Session` applies collapses (queued for regions still loading) and exposes them for the animation; end-to-end test **[lune]**

## 3. Client

- [ ] 3.1 `FallingBlocks`: greedy box merge with 5-bit colours (2 m fallback above 300 boxes), rigid fall with tumble, drop height, debris, cleanup **[check]**

## 4. Playtest

- [ ] 4.1 Studio: cut a bridge, undermine a tower, grenade a floating platform, half-meter hanging wall **[studio]**
