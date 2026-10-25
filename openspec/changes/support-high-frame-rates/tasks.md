Verification tags: **[lune]** automated Lune tests · **[check]** StyLua + luau-lsp · **[studio]** manual Studio playtest.

## 1. Drawing

- [x] 1.1 `Shared.Session`: position before the newest step (kept continuous through corrections and respawns), `drawPosition(α)`; test **[lune]**
- [x] 1.2 Client draws the own player at the step accumulator's fraction **[check]**

## 2. Budgets

- [x] 2.1 Renderer and distant boxes: per-frame budget as a share of the measured frame time, capped at the old budgets **[check]**

## 3. Players and docs

- [x] 3.1 Game menu line and README: where Roblox's maximum frame rate is set; decision log C11 **[check]**

## 4. Playtest

- [ ] 4.1 Studio with the maximum frame rate at 144 or 240: walking and strafing look smooth, the frame rate stays high while the world loads, no visible lag after corrections **[studio]**
