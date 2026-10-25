Verification tags: **[lune]** automated Lune tests · **[check]** StyLua + luau-lsp · **[studio]** manual Studio playtest. Builds on `pivot-to-roblox`.

## 1. Shared movement

- [x] 1.1 ~~Water surface lookup and floating~~ (dropped: `aos-water`) **[lune]**
- [x] 1.2 ~~Narrow wading~~ (dropped: `aos-water` redefines wading) **[lune]**
- [x] 1.3 Climb state (`from`, `to`, 30 ticks, end stance) for the ledge climb **[lune]**
- [x] 1.4 ~~Water exit~~ (dropped: `aos-water`) **[lune]**
- [x] 1.5 Ledge detection (axis-snapped facing, 0.5 m beyond the box, reach 1.0 m above feet to 0.3 m above head, headroom, clear path) and hang state **[lune]**
- [x] 1.6 Hang: freeze, ignore movement and tools, jump → climb, crouch or grab press → let go with a 12-tick regrab delay, release when the ledge block disappears **[lune]**
- [x] 1.7 Tests for every scenario in the spec, plus updating the golden determinism value **[lune]**

## 2. Game and client

- [x] 2.1 `Grab` action (default C) in the input frame and bindings **[check]**
- [x] 2.2 Server: ignore tool inputs while hanging or climbing **[check]**
- [x] 2.4 Climbing needs W held: pauses when released, crouch or C mid-climb drops back and lets go **[lune]**
- [ ] 2.3 Studio playtest: grab a 4 m wall from a jump, grab the testbed quay from the sea, climb, let go, ledge dug away **[studio]**
