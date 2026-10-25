# client/camera Specification

## Purpose
Defines the cameras a player can use: first person by default and an optional third-person view for seeing your own model and animations.

## Requirements

### Requirement: First-person camera
By default the camera SHALL sit at the player's eye and look along their view direction, with the first-person tool in view.

#### Scenario: Spawning
- **WHEN** a player spawns with default settings
- **THEN** they see the world from their eye with their gun in view

### Requirement: Third-person camera
The game menu SHALL offer a third-person camera, also toggled with F5, that shows the player's own model from 3.5 m behind and 0.5 m above the eye, looking where the player looks. When a block is in the way, the camera SHALL move closer, keeping 0.2 m from the block. All of the player's animations SHALL play on their own model. The choice SHALL be saved with the settings.

#### Scenario: Seeing yourself hang
- **WHEN** a player in third person grabs a ledge
- **THEN** they see their own model hanging with both arms raised

#### Scenario: Back against a wall
- **WHEN** a player in third person stands with their back 1 m from a wall
- **THEN** the camera sits between the player and the wall instead of inside the wall

### Requirement: Aiming in third person
In third person, shooting, digging and building SHALL still use the ray from the eye, and the crosshair SHALL be drawn where that ray first hits.

#### Scenario: Shooting in third person
- **WHEN** a player in third person shoots at a wall
- **THEN** the bullet hits where the crosshair points, as it would in first person
