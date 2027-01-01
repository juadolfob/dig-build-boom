# Proposal

## Why

Most Roblox sessions are played on phones, and the public game is desktop only: it reads just keys and the mouse, its HUD has fixed pixel sizes (the game menu is 600 points tall, a phone held sideways about 360–400), and how the world draws on a phone has never been measured.

## What Changes

Done in this order, so a phone that can't draw the world shows up before the rest is built:
- **Touch controls:** a movement stick under the left thumb (pushed out to its ring it sprints), dragging to look on the right, buttons for fire, aim, jump, crouch, reload and climb, a tool bar, and a palette to tap. They drive the same actions as keys, so the server, the protocol and the simulation don't change.
- **A HUD that fits a phone:** menus no larger than the screen with rows big enough to tap, and health and ammo above the tool bar. The keyboard-and-mouse layout stays as it is.
- **A phone test build** (`test.project.json`): the normal game plus a panel with the figures that tell how the graphics hold up, read from one screenshot.
- **Graphics for phones,** tuned to what the test shows.
- **Release:** mobile and tablet switched on for the public game.

## Capabilities

### New Capabilities
_None._

### Modified Capabilities
- `client/input`: new requirements Touch controls, Touch looking, Touch sprint and Touch settings.
- `client/hud`: new requirement Touch layout.
- `client/platform`: Roblox experience includes phones and tablets; new requirement Phone performance.
- `dev/build`: new requirement Phone test build.

## Impact

- New: `Shared.TouchPad` (which finger does what; tested with Lune), `client/TouchControls` (drawing and Roblox input), `src/testbuild/StatsPanel`, `test.project.json`.
- Changed: `client/Controls`, `client/Hud`, `client/Main.client`, `client/Settings` (look speed for touch), `client/Renderer` (part counts for the panel).
- Phone players aim with a thumb against players with a mouse. Aim help is left for later, once we see how it plays.
