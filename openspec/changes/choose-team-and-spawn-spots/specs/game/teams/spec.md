# game/teams Delta

## MODIFIED Requirements

### Requirement: Joining a team
A player who joins SHALL choose their team, and SHALL NOT spawn before they have. Either team SHALL be open to them, whatever the number of players on it. The first choice SHALL NOT count as switching teams.

#### Scenario: Choosing on joining
- **WHEN** a player joins while Blue has 3 players and Green has 2, and chooses Blue
- **THEN** they spawn as Blue, without a death or a kill feed entry

#### Scenario: Not chosen yet
- **WHEN** a player has joined but not chosen a team
- **THEN** they don't spawn, and the players on each team are counted without them

### Requirement: Team spawn areas
Players SHALL spawn inside one of their team's spawn areas: those of the map metadata or, if it has none, those of the game configuration. Without either, a team's area SHALL be in the middle of the map's west half (Blue) or east half (Green), one eighth of the map wide and one quarter deep, at most 64 m × 128 m.

#### Scenario: Map without spawn areas
- **WHEN** a Green player spawns on a 512 m × 512 m map that has no spawn areas anywhere
- **THEN** they appear between x = 352 m and 416 m, and y = 192 m and 320 m

#### Scenario: Mesa
- **WHEN** players of both teams spawn on Mesa
- **THEN** each appears on their own team's bank of the river

## ADDED Requirements

### Requirement: Spawn spots
Each spawn SHALL be at a random spot of the area, on top of dry ground and never in the sea. As far as the area allows, the spot SHALL be clear of walls, within 4 m of the area's usual ground height, 40 m or more from living enemies and 2 m or more from other players. If the whole area is sea, the player SHALL spawn on the nearest dry ground.

#### Scenario: Spawning again
- **WHEN** a player dies and respawns several times
- **THEN** they come back at different spots of their team's area

#### Scenario: River and roofs in the area
- **WHEN** a player spawns in an area with a river and a tall building
- **THEN** they stand on the ground, neither in the river nor on the roof

#### Scenario: Enemy in the area
- **WHEN** an enemy stands in a corner of a team's area and a player of that team spawns
- **THEN** the player appears at least 40 m from the enemy
