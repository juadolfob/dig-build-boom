# client/hud Delta

## MODIFIED Requirements

### Requirement: Team choice
The team-choice screen SHALL show both teams with their player counts and let the player pick one. It SHALL open by itself when a player joins, over a view of the map, and stay until they pick.

#### Scenario: Joining
- **WHEN** a player joins and the map header has loaded
- **THEN** the screen shows Blue and Green with their player counts, and the mouse is free

#### Scenario: Opening team choice
- **WHEN** a player presses the team-choice key
- **THEN** a screen shows Blue and Green with their player counts
