Verification tags: **[lune]** automated Lune tests · **[check]** StyLua + luau-lsp · **[studio]** manual Studio playtest. Builds on `pivot-to-roblox`, `refine-tools-and-add-grenades`, `add-swimming-and-ledge-grab`.

## 1. World look

- [x] 1.1 Shading in the mesher: face shades, corner AO, sun shadow, as a pure function with tests on known neighbourhoods **[lune]**
- [x] 1.2 Lighting setup (flat), linear fog 0–110 m in the fog colour, fog-coloured sky slabs, no default sky **[check]**
- [x] 1.3 Field of view 70° (setting 70–100°), 43° when aiming **[check]**

## 2. First-person view models

- [x] 2.1 Box-list models: spade, block, grenade, rifle, SMG, shotgun (own designs with AoS proportions) **[check]**
- [x] 2.2 Placement, walk bob, sprint tilt, raise after switch/place/throw **[check]**
- [x] 2.3 Recoil kick, spade primary and secondary animations, grenade cooking **[check]**
- [x] 2.4 Aiming down the sights (centre the gun, sights on the crosshair, 0.1 s blend) **[check]**

## 3. Player models

- [x] 3.1 Box-list body models (standing and crouched), team colours, held tool **[check]**
- [x] 3.2 Head/torso/arms orientation, leg swing, poses (crouch, sprint, spade, swim, hang, climb, dead), GOD tag **[check]**

## 4. Camera

- [x] 4.1 Camera module: first person, third person with voxel collision, F5 and game menu toggle, saved setting, crosshair at the eye ray's hit **[check]**

## 5. Playtests

- [ ] 5.1 Side-by-side with the BetterSpades screenshots in `docs/reference/screenshots/`: rifle, SMG, shotgun, spade, aiming; adjust box lists and offsets **[studio]**
- [ ] 5.2 Third person: walk, sprint, crouch, wade, hang, climb, die **[studio]**
