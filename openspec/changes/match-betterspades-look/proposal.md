# Proposal

## Why

Play-testers compared our build with BetterSpades screenshots and found that it didn't look or feel right:
- the rifle's shape, position and animation were off;
- the spade had no animations;
- held tools were simple boxes, and other players were plain boxes.

Without a third-person view, animations and movement (walking, swimming, hanging from ledges) can't be checked on your own player. The game should look as close to BetterSpades as we can make it with our own models.

## What Changes

- **World look:** BetterSpades' face shading (top 100%, sides 87.5/75/62.5%, bottom 50%), corner ambient occlusion and sun shadowing. Flat lighting with no dynamic shadows. The sky is drawn in the fog colour, and the fog follows BetterSpades' exponential curve.
- **Field of view:** 70° vertical by default, 43° when aiming, as in BetterSpades.
- **First-person view models:** our own blocky spade, block, grenade, rifle, SMG and shotgun with AoS proportions, placed and animated like BetterSpades:
  - position in view, walk bob and 45° sprint tilt;
  - the 0.5 s raise after switching;
  - recoil kick per gun;
  - spade swing and carve, grenade cooking;
  - aiming down the sights.
- **Player models:** blocky head, torso, arms and legs in team colours. Head and arms follow the view, legs swing when walking. Poses for crouching, sprinting, swimming, hanging from a ledge (both arms up), climbing and dead.
- **Third-person camera:** a game menu option (and F5) shows your own model from behind, for checking animations and movement.
- The placeholder-model requirement is removed (replaced by the above).

## Capabilities

### New Capabilities
- `client/viewmodel`: first-person tool models, their placement and every first-person animation.
- `client/player-models`: how players look and animate when seen by others or in third person.
- `client/camera`: first-person camera, third-person camera and how to switch.

### Modified Capabilities
- `client/rendering`: fog curve and sky; new requirements for block shading, flat lighting and field of view.
- `client/hud`: "Placeholder models" removed.

## Impact

- Client only: mesher shading, Lighting setup, view model and character model builders (Parts built from box lists), animation code, camera module, game menu entries.
- No AoS `.kv6` files are shipped or loaded. Models are our own box lists. A later `add-asset-pipeline` can replace them with `.vox` art.
- Depends on `pivot-to-roblox` (client), `refine-tools-and-add-grenades` (grenade model, game menu) and `add-swimming-and-ledge-grab` (hang and climb states).
