Verification tags: **[lune]** automated Lune tests · **[check]** StyLua + luau-lsp · **[studio]** Studio playtest with the device simulator · **[phone]** a real phone.

## 1. Touch input

- [x] 1.1 `Shared.TouchPad`: layout per tool and screen size, finger roles, stick, toggles, taps; tests **[lune]**
- [x] 1.2 `client/TouchControls`: draws the controls and follows Roblox's touches while touch is the preferred input; Roblox's own touch controls off **[check]**
- [x] 1.3 `client/Controls`: touches become the same actions as keys; look speed setting **[check]**
- [x] 1.4 Stick, looking, firing while looking, every button, tool bar, palette and placing a block **[studio]**

## 2. HUD on a phone

- [x] 2.1 Touch layout: health and ammo above the tool bar, team and weapon choice and the game menu fit the screen, crosshair in the camera's centre **[studio]**
- [x] 2.2 Keyboard and mouse: same layout and controls as before **[studio]**
- [ ] 2.3 Polish after the phone test: button sizes and places, kill feed, the first-person tool behind the buttons **[phone]**

## 3. Phone test build

- [x] 3.1 `test.project.json` and the stats panel; the normal build doesn't contain it **[check]**
- [x] 3.2 First run on the owner's phone, in the browser version (2026-12-31): it plays by touch, 12 fps while loading, 0 meshes refused, 407 MB **[phone]**
- [ ] 3.3 The same in the Roblox app, after loading has finished **[phone]**
- [x] 3.4 Panel: our own code's time per frame, by part **[studio]**

## 4. Graphics

- [x] 4.0 Loading chunks rest when the frame's build time is used up, so one chunk no longer takes a whole frame on a slow device; the same meshes come out **[lune]** **[studio]**
- [x] 4.0b Sky within 500 studs, the least Roblox draws on weak devices (the phone showed Roblox's clouds instead) **[studio]**; seen on the phone **[phone]** is open
- [ ] 4.1 Detailed distance and budgets for phones from the results of 3.2 **[phone]**
- [ ] 4.2 Second run on the phone meets the performance requirement **[phone]**

## 5. Release

- [ ] 5.1 README, `docs/architecture` and the store description mention touch **[check]**
- [x] 5.2 Mobile and tablet on in the Creator Dashboard, and the public game updated (owner's go-ahead, 2026-12-31)
