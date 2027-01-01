# Design

## Context

- `Controls` already turns input into named actions (`held`, `pressed`, yaw and pitch) and a 60 Hz input frame. Movement in that frame is four booleans.
- Roblox gives every finger its own `InputObject`, the same one from touch to lift, and `UserInputService.PreferredInput` says whether touch, keys or a gamepad is the main input right now.
- The gun can't fire while running (`combat/weapons`), and Shift both sprints and places 0.5 m blocks (`tools/building`).

## Decisions

### Fingers keep a role (`Shared.TouchPad`)
A finger gets its role where it lands: a button, the stick (left 42 % of the screen, below its top quarter) or looking. It keeps it until lifted, wherever it slides, so several fingers can't mix up. A second finger for the stick or for looking does nothing. The module has no Roblox calls, so Lune tests it.

- **Alternative: Roblox's Input Action System,** which its docs recommend for new games. It would replace our saved key bindings and the input frame, for both kinds of players. Not worth it for this change.
- **Alternative: Roblox's own thumbstick and jump button.** They move a Roblox character, which we don't have. They are switched off with `GuiService.TouchControlsEnabled`. (`Player.DevTouchMovementMode` can't be set by scripts, and isn't needed.)

### The stick
- The stick is put down where the thumb lands, so there is no spot to find by feel. At rest it is drawn at its usual place.
- **Eight directions,** because the input frame has four booleans. Analog walking would need a protocol change.
- **Sprint at the ring,** kept until the thumb is back inside 85 % of it. Firing, aiming and crouching suspend it: otherwise a thumb resting at the ring would block the trigger.
- The stick's sprint doesn't make blocks small, as Shift does. Blocks have a HALF button instead.

### Buttons
- **Fire, jump and aim also turn the view** when dragged, so the right thumb can shoot and aim at once.
- **Aim and crouch are toggles:** there aren't enough thumbs to hold them. Changing tools ends aiming.
- The button next to fire follows the tool: AIM (gun), CARVE (spade), HALF (blocks).
- **A tap shorter than a frame** still counts for one tick, which matters at phone frame rates.
- While dead, the tool bar chooses the next weapon.

### Looking
0.006 radians per point, so dragging across half a phone turns about 130°. While aiming it is 0.6 of that, as the view is zoomed by about as much. The speed is its own setting, apart from the mouse's.

### Layout
Sizes are made for a screen 390 points high and scale from 0.85 to 1.4. Everything to tap stays in the device's safe area. The camera, however, looks through the middle of the whole screen: on a phone with a notch and a home bar that is about 10 points below the safe area's middle, so the crosshair moves to a layer over the whole screen.

### Test build
`test.project.json` starts from `default.project.json` and adds `src/testbuild` under `ReplicatedFirst`. The client looks for it there. The normal build doesn't contain the folder, so the panel can't show up in it. (Adding it to `ReplicatedStorage` instead would make Rojo build a second `ReplicatedStorage`.)

In Studio the panel module also listens to a `Finger` event, through which a script can play several fingers; Studio's own tools have one.

### Building the world on slow devices
The first phone run drew easily (CPU 6 ms, GPU 2 ms) but ran at 12 fps while 234 chunks were still to build: the time was in our own code. One chunk used to be meshed and turned into a part in one go. That is quick on a computer, but a phone has no native code for Luau and every mesh takes thousands of engine calls.

- **Loading chunks rest** every few cells or quads once the frame's build time is used up, and go on in the next frame. One is meshed at a time.
- **Chunks changed lately don't rest:** a shot must show in the same frame.
- **A resting chunk that changes is dropped** and started again, so no mesh mixes old and new blocks.
- **The build time per frame** is still a quarter of the frame, now up to 10 ms instead of 4 ms. That only matters below 60 fps, where 4 ms would make loading take minutes.

## Open questions

- **What a phone can draw.** The editable-mesh budget depends on the device, and Roblox doesn't publish it. If chunks are refused or the frame rate is low, the knobs are the detailed distance (`Renderer.VIEW_DISTANCE`), `MAX_DRAWN` and the number of hot chunks.
- **`math.sin` and `math.cos` on ARM** may differ from the server in the last bit (`docs/improvements/roblox.md`). Corrections would show in the debug overlay.
