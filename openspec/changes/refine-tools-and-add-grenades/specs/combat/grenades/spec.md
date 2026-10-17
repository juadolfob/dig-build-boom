## Purpose

Defines grenades: carrying, cooking and throwing them, how they fly and bounce, the damage they deal, the crater they leave, and what every player sees.

## ADDED Requirements

### Requirement: Pulling the pin and throwing
With grenades held and at least one left, pressing the primary button SHALL pull the pin and start a 3.0 s fuse. Releasing the button SHALL throw the grenade from the eye with a velocity of (view direction × 32 m/s) plus the player's velocity, and use up one grenade. A new pin can be pulled 0.5 s after a throw at the earliest.

#### Scenario: Quick throw
- **WHEN** a player presses and immediately releases the primary button holding grenades
- **THEN** a grenade flies from their eye along the view direction, their count drops by 1, and it explodes 3.0 s after the press

### Requirement: Cooking
The fuse SHALL keep running while the button is held. A grenade held for the full 3.0 s SHALL explode at the player's eye. Switching tools while a pin is pulled SHALL drop the grenade at the player's feet with the fuse still running.

#### Scenario: Cooked too long
- **WHEN** a player holds the primary button with grenades for 3 s
- **THEN** the grenade explodes at their eye and damages them

#### Scenario: Short fuse after cooking
- **WHEN** a player throws 2 s after pulling the pin
- **THEN** the grenade explodes 1 s after leaving their hand

### Requirement: Flight
A thrown grenade SHALL fall with 32 m/s² gravity and no drag. When a step would move it into a solid block, it SHALL stay at its previous position, reverse its velocity along the axis it crossed, and multiply its whole velocity by 0.36. Server and clients SHALL simulate the flight with the same rules.

#### Scenario: Bouncing on the ground
- **WHEN** a grenade hits flat ground falling at 10 m/s
- **THEN** it bounces up at 3.6 m/s

#### Scenario: Range
- **WHEN** a standing player throws a grenade 45° upwards on flat open ground
- **THEN** it first lands between 28 m and 36 m away

### Requirement: Explosion damage
When the fuse ends, each enemy and the thrower SHALL take 4096 / d² damage, where d is the distance in meters from the grenade to the player's eye, capped at 100. A player takes damage only if each axis of that distance is under 16 m and no solid block lies on the straight line between them. Teammates SHALL take no damage. Deaths from grenades SHALL show the cause "grenade".

#### Scenario: Close explosion
- **WHEN** a grenade explodes 3 m from an enemy in the open
- **THEN** the enemy dies (4096 / 9 is more than 100)

#### Scenario: Middle distance
- **WHEN** a grenade explodes 10 m from a full-health enemy in the open
- **THEN** the enemy takes 40 or 41 damage and survives

#### Scenario: Behind a wall
- **WHEN** a solid wall stands between the grenade and an enemy 2 m away
- **THEN** the enemy takes no damage

#### Scenario: Teammate nearby
- **WHEN** a grenade explodes 2 m from the thrower's teammate
- **THEN** the teammate takes no damage

### Requirement: Crater
The explosion SHALL remove every removable block in the 27 one-meter cells (3 × 3 × 3 m, 6 × 6 × 6 blocks) centred on the 1 m cell containing the grenade, using the normal removal rules. Blocks removed by grenades SHALL return no stock.

#### Scenario: Blowing a hole in a wall
- **WHEN** a grenade explodes against a 4 m thick wall
- **THEN** a 3 m × 3 m × 3 m hole aligned to the 1 m grid appears, and the floor layers stay

### Requirement: Everyone sees grenades
Every client SHALL see each thrown grenade fly, bounce and explode at the position the server reports, and the HUD SHALL show the local player's grenade count while they hold grenades.

#### Scenario: Enemy grenade
- **WHEN** an enemy 20 m away throws a grenade
- **THEN** the local player sees it fly and explode where the server says it exploded
