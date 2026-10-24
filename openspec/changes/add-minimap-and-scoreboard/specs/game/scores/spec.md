## Purpose

Defines the match scores: kills and deaths per player, team scores, and how they reach every player.

## ADDED Requirements

### Requirement: Kills and deaths
Each player SHALL have a kill and a death count for the match. Killing a player of the other team SHALL give the killer one kill. Every death SHALL add one death to the victim, except dying by changing team.

#### Scenario: Headshot kill
- **WHEN** Alice (Blue) kills Bob (Green) with a headshot
- **THEN** Alice has 1 kill and Bob has 1 death

#### Scenario: Own grenade
- **WHEN** a player is killed by their own grenade
- **THEN** their death count grows by 1 and their kill count stays the same

#### Scenario: Changing team
- **WHEN** a player changes team
- **THEN** their death count stays the same

### Requirement: Team score
Each team's score SHALL be the number of kills its players made against the other team during the match, including kills by players who have since left or changed team.

#### Scenario: Team score after a kill
- **WHEN** a Blue player kills a Green player
- **THEN** Blue's score grows by 1

### Requirement: Scores reach everyone
The server SHALL send both team scores and every player's kills, deaths and ping (in milliseconds) to all players at least once per second.

#### Scenario: Scoreboard is current
- **WHEN** a player makes a kill
- **THEN** within 1 s every player's scoreboard shows the new kill and team score
