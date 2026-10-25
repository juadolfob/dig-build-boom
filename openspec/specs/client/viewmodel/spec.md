# client/viewmodel Specification

## Purpose
Defines the tool drawn in first person: the models, where they sit in view, and every first-person animation, matching BetterSpades.

## Requirements

### Requirement: First-person tool models
The held tool SHALL be drawn in first person as a blocky model of our own making with AoS proportions:
- **spade:** 0.3 × 0.1 × 1.3 m, grey blade on a brown handle;
- **block:** a 0.5 m cube in the current colour;
- **grenade:** about 0.3 × 0.35 × 0.55 m, in the team colour;
- **guns:** rifle, SMG and shotgun as long guns with grey metal on top (barrel, receiver, sights) and brown wood below (stock, fore-end), each with a distinct silhouette.

AoS model files SHALL NOT be used.

#### Scenario: Rifle in view
- **WHEN** a player holds the rifle and looks straight ahead
- **THEN** the rifle reaches from the lower right corner toward the centre of the screen, metal on top and wood below

#### Scenario: Each gun looks different
- **WHEN** a player switches between the rifle, SMG and shotgun on the respawn screen and spawns with each
- **THEN** each one is drawn with its own shape

### Requirement: Position in view
Each tool SHALL be held 0.2 m below and 0.2 m behind the eye, then 1.0 m forward and 0.34 m to the right along the view, turning with the view's yaw and pitch.

#### Scenario: Looking down
- **WHEN** a player looks 60° down
- **THEN** the tool stays in the same place on screen

### Requirement: Walk bob
While the player moves on the ground, the tool SHALL move forward and back by up to 0.1 m × (horizontal speed / 8 m/s) in a 1 s cycle.

#### Scenario: Standing still
- **WHEN** a player stands still
- **THEN** the tool does not bob

### Requirement: Sprint pose
While sprinting and not crouched, the tool SHALL be pitched 45° down.

#### Scenario: Start sprinting
- **WHEN** a player starts sprinting
- **THEN** the tool tilts 45° down until they stop sprinting

### Requirement: Raising a tool
After switching tools, placing a block or throwing a grenade, the tool SHALL swing up from 45° below its normal angle to its normal angle over 0.5 s.

#### Scenario: Switch to the SMG
- **WHEN** a player switches to the SMG
- **THEN** it rises into place over 0.5 s

### Requirement: Recoil kick
After each shot, the gun SHALL jump back along the view by its kick distance (rifle 0.3 m, SMG 0.125 m, shotgun 0.75 m) and return linearly over the time between shots. No kick SHALL be shown when the magazine is empty.

#### Scenario: Rifle shot
- **WHEN** a player fires the rifle
- **THEN** the rifle jumps back 0.3 m and returns over 0.5 s

### Requirement: Spade animations
Each primary spade hit SHALL tip the spade forward 90° and bring it back over 0.2 s. Each secondary carve SHALL push it 0.3 m forward, tilted 30°, and back over 0.2 s.

#### Scenario: Holding primary
- **WHEN** a player holds the primary button with the spade for 1 s
- **THEN** the spade swings 5 times

### Requirement: Grenade cooking
While a grenade's pin is pulled, the grenade SHALL move up and to the left by 1.3 m per second held, as in BetterSpades.

#### Scenario: Cooking for half a second
- **WHEN** a player has held a grenade for 0.5 s
- **THEN** it has moved 0.65 m up and 0.65 m left from its normal position

### Requirement: Aiming down the sights
While aiming a gun (and not sprinting), the gun SHALL move to the centre of the view within 0.1 s, with its sights lined up on the crosshair: rear sight posts either side and the front sight in the middle.

#### Scenario: Aiming the rifle
- **WHEN** a player holds the right mouse button with the rifle
- **THEN** the rifle is centred at the bottom of the view and the front sight sits on the crosshair

### Requirement: Hidden when not first person
View models SHALL NOT be drawn in third person or while dead.

#### Scenario: Third person
- **WHEN** a player switches to the third-person camera
- **THEN** no first-person tool is drawn
