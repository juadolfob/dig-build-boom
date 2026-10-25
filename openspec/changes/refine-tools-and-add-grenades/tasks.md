Verification tags: **[lune]** automated Lune tests · **[check]** StyLua + luau-lsp · **[studio]** manual Studio playtest. Builds on `pivot-to-roblox`.

## 1. Shared rules

- [x] 1.1 `Shared.Tools`: spade primary/secondary actions (`SpadeCube`, `SpadeCarve`) every 12 ticks, column dig removed, `SPADE_PLAYER_DAMAGE = 100`, stock 512 units, grenade count 3, tool 4 **[lune]**
- [x] 1.2 Grenade sub-state in `ToolState`: pin pulled / released ticks, fuse left, explode-in-hand, drop on switch, 0.5 s rate **[lune]**
- [x] 1.3 `Shared.Grenade`: flight step (gravity, bounce × 0.36 with axis reversal), explosion damage (4096 / d², cap, 16 m per axis, line of sight), crater cells **[lune]**
- [x] 1.4 `Shared.Building`: `alignedCube`, `placementCells`, `canPlace` reasons (overlap, stock, bounds) for the previews **[lune]**

## 2. Server

- [x] 2.1 Spade: cube damage on primary, one-hit carve on secondary (players block it), refunds in units **[check]**
- [x] 2.2 Grenades: throw from tool actions, flight per tick, explosion damage and crater, broadcasts, kill cause **[check]**
- [x] 2.3 God mode: permission (Studio or developer list), request handling, damage immunity, refills, "is in god mode" message throttle, tag broadcast **[check]**
- [x] 2.4 God mode key (G) and Studio playtests starting in god mode (`godModeInStudio`) **[check]**
- [x] 2.6 Craters at 0.5 m resolution: solid core, random lumpy shell to 2.25 m, seeded per grenade; loose bits fall **[lune]**
- [x] 2.5 No shooting while running (sprint while moving, unless crouching, sneaking or aiming); the first-person gun lowers with the same rule **[lune]**
- [x] 2.7 War mode (H): every bullet that hits explodes like a grenade, for players allowed god mode; comes with god mode; HUD "WAR" **[lune]**

## 3. Client

- [x] 3.1 Ghost block preview (translucent, current colour, red when refused) and spade preview (1 m outline + 0.5 m highlight) **[check]**
- [x] 3.2 HUD: stock as 1 m blocks with "+n", grenade count and icon, "GOD" marker, game menu (F1 / ☰) with the god mode switch **[check]**
- [x] 3.3 Grenades in flight and explosions (simple flash and debris) for all players **[check]**

## 4. Docs and playtests

- [x] 4.1 Update `docs/decisions.md` (D14, D15, new D17 grenades, D18 god mode) **[check]**
- [ ] 4.2 Studio playtest: spade left/right timing, previews, stock display, grenade cook/throw/bounce/crater, god mode on and off, war mode (H) **[studio]**
