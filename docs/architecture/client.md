# Client

Specs: `client/input`, `client/camera`, `client/viewmodel`, `client/player-models`, `client/hud`, `client/platform`. Decisions: C2–C11. Code: `src/client`.

The world itself is drawn by the renderer ([rendering.md](rendering.md)). This page covers everything around it.

## The frame

`src/client/Main.client` does all its work in one function bound with `BindToRenderStep`, right after Roblox's camera step (see [README.md](README.md) for the order). Input is sampled into 60 Hz frames for the predicted session; everything else runs once per rendered frame and scales with the frame's `dt`.

**Before the frame loop starts,** the client waits for the published map header, creates an empty world, and tells the server it's ready (`Session.setMap`). Regions then stream in around the player, or around the team's spawn while waiting to spawn. Meanwhile the camera circles the spawn area and the team screen waits for a choice; the player spawns after it.

## Controls and settings

`src/client/Controls`, `src/client/Settings`:
- **Bindings** map keys and mouse buttons to actions. Defaults follow AoS (see the README's key table), and every action can be rebound from the game menu, which warns when one key does two things (decision C2: crouch is Ctrl everywhere).
- **Mouse capture:** the mouse is locked for mouse look in first person, and freed while the game menu, a choice screen or Roblox's menu is open. Keys held when the window loses focus are released, so none stick.
- **The input frame:** each 60 Hz tick, `Controls.frame` builds the frame: movement keys, the view angles, the tool buttons, the selected tool.
- **Saved settings** (sensitivity, field of view, third person, debug overlay, bindings) are per Roblox account, saved through the server (decision C6). They're decoded leniently: unknown or missing values fall back to defaults, so new actions such as war mode (H) get their default key in old saves.

## Camera

`src/client/CameraRig` (`client/camera`, decision C9):
- **First person:** at the eye, which is drawn between simulation steps.
- **Third person (F5 or the menu):** 3.5 m behind and 0.5 m above, pulled in when blocks are in the way. It's for checking your own model and animations.
- **Field of view:** 70° by default (setting 70–100°), easing to 43° while aiming a gun when not sprinting.
- **Overview:** while loading or waiting to spawn, the camera slowly circles the team's spawn area.

## First-person tools

`src/client/ViewModel`, `src/client/Models`, `src/client/ModelParts` (`client/viewmodel`, decision C8):
- **Models:** our own blocky box lists with AoS proportions (no `.kv6` files), drawn as Parts and moved in bulk each frame. They're shaped to match the BetterSpades screenshots in `docs/reference/screenshots/`.
- **Placement,** as BetterSpades does it: the tool sits 0.34 m right, 0.2 m down and 0.8 m forward of the eye.
- **Motion:** walk bob, a 45° downward tilt while running (the gun can't fire then), a 0.5 s raise after switching, per-gun recoil kick, spade swing and carve, grenade cooking, and aiming down the sights.
- **Tuning:** the numbers are at the top of the file, to compare against the screenshots.

## Player models

`src/client/Characters` (`client/player-models`):
- **Look:** blocky figures in team colours, with the head and arms following the view.
- **Legs** swing with speed (one step per 0.5 s, 0.385 s sprinting).
- **Poses:** crouched, sprinting, spade swing, hanging from a ledge (arms up), climbing, dead.
- **Tags:** the name shows over teammates, "GOD" over players in god mode.
- **Who uses them:** other players, and yourself in third person.

## Effects

`src/client/Effects`:
- **Tracers:** 0.12 s, from the muzzle.
- **Block debris** when blocks break.
- **Grenades:** in flight, plus explosions (flash and debris).
- **Previews:** the ghost block and the spade previews.
- **Fog and sky:** the fog, plus sky slabs in the fog colour 300 m out, so looking up shows only the fog colour, as in BetterSpades.

Falling blocks have their own module (`src/client/FallingBlocks`, see [gameplay.md](gameplay.md)).

## HUD and menus

`src/client/Hud` (`client/hud`, decision C10), laid out like BetterSpades:
- **Status:** health at the bottom centre with "GOD" and "WAR" above it when those are on; ammo, blocks (+ leftover units) and grenades in yellow at the bottom right.
- **Feeds and choices:**
  - the kill feed and server messages at the top left;
  - the colour palette while holding blocks (arrow keys move, E picks a colour from the world);
  - respawn, team (`,`) and weapon (`.`) screens;
  - a damage flash.
- **Game menu (F1 or the ☰ button):** god mode (when allowed), third person, mouse sensitivity, field of view, the debug overlay, where to raise Roblox's frame rate, and key rebinding. Escape stays Roblox's own menu.
- **Debug overlay (F3):** frame rate, ping, renderer and streaming numbers (see [rendering.md](rendering.md)).

## High frame rates

(`support-high-frame-rates`, decision C11) Roblox caps the frame rate at 60 by default. Players on Windows can raise it to 120, 144 or 240 in Roblox's own menu (Esc → Settings → Maximum Frame Rate). Games can't change that setting, and 240 is Roblox's maximum.

So the game makes high frame rates pay off:
- **Smooth movement:** the own player is drawn between the last two 60 Hz steps, so movement is smooth, not just turning.
- **Short frames while loading:** per-frame build budgets shrink with the frame.
- **Smooth animation:** other players are interpolated on a fractional clock, and animations and effects scale with `dt`.
