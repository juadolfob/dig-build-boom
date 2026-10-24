Verification tags: **[lune]** automated Lune tests · **[check]** StyLua + luau-lsp · **[studio]** manual Studio playtest. Builds on `support-large-maps`.

## 1. Scores

- [ ] 1.1 `Match`: kills, deaths, team scores (by the kill rules), pings from the server script, `SV_SCORES` every 60 ticks **[lune]**
- [ ] 1.2 `Session` keeps the scores; end-to-end tests for every `game/scores` scenario **[lune]**

## 2. Map data

- [ ] 2.1 Pure `Shared.TopMap`: top colour per column with uniform-air skipping, region top maps, overview updates for loaded and unloaded areas **[lune]**

## 3. Client

- [ ] 3.1 `MapView`: overview and local EditableImages, re-centring, per-frame top-map budget, block-change updates **[check]**
- [ ] 3.2 Minimap UI (window, grid, arrow, teammate dots) and full map (M, sector labels, markers) **[check]**
- [ ] 3.3 Scoreboard UI (Tab), key bindings **[check]**

## 4. Playtest

- [ ] 4.1 Studio: minimap and full map on the testbed and the 2 km map, live building updates, scoreboard after kills **[studio]**
