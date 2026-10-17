# game/teams Specification

## Purpose
Defines the two teams players fight on: how players are assigned and switch, who can hurt whom, and where each team spawns.

## Requirements

### Requirement: Two teams
Every playing player SHALL belong to exactly one of two teams, Blue (team 0) and Green (team 1). Each team SHALL have a fixed colour used for its players and HUD.

#### Scenario: Team colours
- **WHEN** a Blue player and a Green player are on screen
- **THEN** each is drawn in their team's colour

### Requirement: Joining a team
A player who joins SHALL be placed on the team with fewer players, or on Blue when the teams are equal.

#### Scenario: Balancing new players
- **WHEN** a player joins while Blue has 3 players and Green has 2
- **THEN** the new player is placed on Green

### Requirement: Switching teams
A player SHALL be able to request the other team at any time. If alive, the switch SHALL count as a death without a killer, followed by the normal respawn on the new team.

#### Scenario: Switching while alive
- **WHEN** a living Blue player switches to Green
- **THEN** they die, a "changed team" entry appears in the kill feed, and after the respawn timer they spawn as Green

### Requirement: No friendly fire
Weapons and the spade SHALL NOT damage players on the same team.

#### Scenario: Shooting a teammate
- **WHEN** a Blue player shoots another Blue player
- **THEN** the teammate's health is unchanged

### Requirement: Team spawn areas
Players SHALL spawn inside their team's spawn areas from the map metadata. A map without spawn areas SHALL use one point per team: the highest standing spot on the map's centre line in the west quarter (Blue) and the east quarter (Green).

#### Scenario: Map without spawn areas
- **WHEN** a Green player spawns on a 1024 × 1024 map without spawn metadata
- **THEN** they appear standing on the highest ground at x = 384 m, y = 256 m
