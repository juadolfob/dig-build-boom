## ADDED Requirements

### Requirement: Minimap
While alive, the HUD SHALL show a minimap in the top-right corner. It shows the map from above, 1 m per pixel, in a 128 m window around the player, with lines every 64 m. The player is a cyan arrow pointing where they look, and teammates are dots in their team colour. Enemies SHALL NOT be shown. Block changes near the player SHALL appear on it within 1 s.

#### Scenario: Building shows on the minimap
- **WHEN** a player builds a red wall 10 m away
- **THEN** the minimap shows a red line there within 1 s

#### Scenario: Teammates but not enemies
- **WHEN** a teammate and an enemy stand 30 m from the player
- **THEN** the minimap shows a dot for the teammate and nothing for the enemy

### Requirement: Full map
Pressing the map key (M by default, rebindable) SHALL toggle a large view of the whole map from its overview image, with 64 m sectors labelled A, B, C… across and 1, 2, 3… down, and the same player and teammate markers as the minimap.

#### Scenario: Opening the map
- **WHEN** a player presses M on the 2 km map
- **THEN** the whole map is shown with sector labels and their own position

### Requirement: Scoreboard
While the scoreboard key (Tab by default, rebindable) is held, the HUD SHALL show both teams side by side with their team scores, and each player's name, kills, deaths and ping, ordered by kills, with the local player's row highlighted.

#### Scenario: Holding Tab
- **WHEN** a player holds Tab during a match with 6 players
- **THEN** a panel shows Blue and Green with their scores and the 6 players' kills, deaths and ping, until Tab is released
