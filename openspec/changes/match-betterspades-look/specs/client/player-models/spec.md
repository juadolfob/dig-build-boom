## Purpose

Defines how players look to others (and to themselves in third person): blocky team-coloured models, where they look, and their animations and poses.

## ADDED Requirements

### Requirement: Player model
Other players, and the local player in third person, SHALL be drawn as blocky figures in their team colour, using our own models with AoS proportions:
- head 0.6 × 0.8 × 0.6 m;
- torso 0.8 × 0.7 × 0.9 m (crouched 0.8 × 1.0 × 0.7 m);
- arms reaching forward to hold the tool;
- legs 0.3 × 0.5 × 1.2 m each (crouched 0.3 × 0.7 × 0.8 m);
- the tool they hold, including the block colour.

The figure SHALL fill their collision box.

#### Scenario: Enemy with the shotgun
- **WHEN** an enemy holding the shotgun is in view
- **THEN** they are drawn as a blocky figure in their team colour holding a shotgun

### Requirement: Looking around
The head SHALL turn with the player's yaw and pitch. The torso and legs SHALL turn with yaw only. The arms and held tool SHALL follow yaw and pitch.

#### Scenario: Looking up
- **WHEN** another player looks 45° up
- **THEN** their head and arms tilt up while their torso and legs stay upright

### Requirement: Walking animation
Legs SHALL swing in opposite directions along the direction of movement, by up to 45° × (horizontal speed / 8 m/s), taking one step every 0.5 s (every 0.385 s when sprinting). Standing still SHALL show no swing.

#### Scenario: Running past
- **WHEN** another player runs across the view
- **THEN** their legs swing back and forth in step with their movement

### Requirement: Poses
The model SHALL show the player's state:
- **crouched:** shorter torso and legs;
- **sprinting:** arms and tool tilted 45° down;
- **using the spade:** arms swinging;
- **floating or swimming:** legs trailing behind and arms forward;
- **hanging from a ledge:** both arms raised straight up;
- **climbing up:** arms moving from raised to pushing down;
- **dead:** lying flat on the ground.

#### Scenario: Hanging from a ledge
- **WHEN** a player grabs a ledge
- **THEN** everyone who can see them sees both arms raised above the head, hands at the ledge

#### Scenario: Dead player
- **WHEN** a player dies
- **THEN** their model lies flat on the ground until they respawn

### Requirement: God mode tag
A player in god mode SHALL show a "GOD" tag above the head.

#### Scenario: Developer testing
- **WHEN** a developer turns god mode on
- **THEN** other players see "GOD" above their head
