# player/health Specification

## Purpose
Defines a player's health: how much they have, what hurts them, what happens when it runs out, and how they come back.

## Requirements

### Requirement: Health
Each living player SHALL have health from 1 to 100, starting at 100 on every spawn. Only the server SHALL change health; clients only display it.

#### Scenario: Fresh spawn
- **WHEN** a player spawns
- **THEN** their health is 100

### Requirement: Damage sources
Health SHALL be reduced by weapon hits, spade hits and fall damage, by the amount those rules define, never below 0.

#### Scenario: Fall damage is applied
- **WHEN** a player lands from a 15 m drop (the landing reports about 41 fall damage)
- **THEN** their health drops by that amount

### Requirement: Death
A player whose health reaches 0 SHALL die: they stop moving and acting, the kill is announced to everyone with the killer (if any) and the cause (weapon, headshot, spade, fall, or team change), and the respawn timer starts.

#### Scenario: Killed by a rifle headshot
- **WHEN** a full-health player is hit in the head by a rifle
- **THEN** they die and every client's kill feed shows the shooter, the victim and "headshot"

#### Scenario: Dead players can't act
- **WHEN** a dead player sends movement or fire inputs
- **THEN** nothing happens

### Requirement: Respawn
A dead player SHALL respawn 5 s after death at one of their team's spawn areas, carrying the weapon they chose while waiting (or their previous weapon), with full health, ammo and blocks.

#### Scenario: Choosing a weapon while dead
- **WHEN** a dead player picks the shotgun during the respawn countdown
- **THEN** they respawn 5 s after death carrying the shotgun with a full magazine and reserve

### Requirement: Spawn protection
For 2 s after spawning, a player SHALL take no damage. The protection SHALL end early the moment that player fires a weapon or hits with the spade.

#### Scenario: Protected after spawning
- **WHEN** a player is shot 1 s after spawning without having fired
- **THEN** their health is unchanged

#### Scenario: Shooting ends protection
- **WHEN** a player fires 0.5 s after spawning and is shot back 0.2 s later
- **THEN** they take damage
