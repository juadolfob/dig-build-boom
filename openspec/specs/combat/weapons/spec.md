# combat/weapons Specification

## Purpose
Defines the three guns (rifle, SMG, shotgun): how fast they fire, how much they hold, how they reload, how accurate they are, and how much damage they deal to players and blocks.

## Requirements

### Requirement: Fire rate and capacity
The guns SHALL use AoS 0.75 timings and capacities: rifle 0.5 s between shots, 10 / 50 rounds, 2.5 s reload; SMG 0.1 s, 30 / 120, 2.5 s; shotgun 1.0 s, 6 / 48, 0.5 s per shell, 8 pellets per shot.

#### Scenario: SMG fire rate
- **WHEN** a player holds fire with a full SMG for 1 s
- **THEN** 10 shots are fired

### Requirement: Damage values
Each bullet (each pellet for the shotgun) SHALL deal damage by hit zone, head / torso / arms / legs: rifle 100 / 49 / 33 / 33, SMG 75 / 29 / 18 / 18, shotgun 37 / 27 / 16 / 16. Block damage per bullet SHALL be 50 (rifle), 34 (SMG) and 20 (shotgun).

#### Scenario: Rifle headshot kills
- **WHEN** a rifle bullet hits a full-health enemy in the head
- **THEN** they die

#### Scenario: Two rifle body shots don't kill
- **WHEN** a full-health enemy is hit twice in the torso by a rifle
- **THEN** they survive with 2 health

### Requirement: Spread values
Each gun SHALL have a base spread of 0.006 (rifle), 0.012 (SMG) and 0.024 (shotgun).

#### Scenario: Shotgun is widest
- **WHEN** 100 shots of each gun are fired without aiming at the same target
- **THEN** the shotgun's pellets deviate the most and the rifle's the least

### Requirement: Firing
A gun SHALL fire when its use button is held, the gun is ready (switch delay and time between shots have passed), it is not reloading, and the magazine is not empty. Each shot SHALL use one round. Holding the button SHALL keep firing at the gun's rate.

#### Scenario: Empty magazine
- **WHEN** a player fires with an empty magazine
- **THEN** no shot is fired

### Requirement: Reloading
Reloading SHALL start on the reload key (or automatically when firing with an empty magazine and reserve left), and SHALL be impossible with a full magazine or an empty reserve. Rifle and SMG SHALL move the whole missing amount after their reload time. The shotgun SHALL load one shell per 0.5 s until full, and firing SHALL interrupt it.

#### Scenario: Rifle reload
- **WHEN** a rifle with 3 rounds and 50 in reserve is reloaded
- **THEN** after 2.5 s the magazine holds 10 and the reserve 43

#### Scenario: Shotgun reload interrupted
- **WHEN** a shotgun with 2 shells starts reloading and the player fires 1.2 s later
- **THEN** 2 shells were loaded (4 in the magazine), the shot is fired, and the reload stops

### Requirement: Spread
Each bullet's direction SHALL deviate randomly from the view direction by up to the gun's spread on each axis. Aiming SHALL halve the spread; crouching SHALL halve it again for the rifle and SMG.

#### Scenario: Aimed rifle is tighter
- **WHEN** 100 aimed rifle shots and 100 unaimed rifle shots are compared at the same target
- **THEN** the aimed shots' largest deviation is at most half the unaimed shots' largest deviation

### Requirement: Recoil
Each shot SHALL kick the shooter's view upward by 0.05 rad (rifle), 0.0125 rad (SMG) or 0.1 rad (shotgun), with a small random sideways kick.

#### Scenario: Rifle kick
- **WHEN** a player fires one rifle shot without moving the mouse
- **THEN** their view pitch rises by 0.05 rad, within 10%

### Requirement: Range
Bullets SHALL travel instantly up to 128 m (beyond the 110 m view distance) and stop at the first solid block or player they hit.

#### Scenario: Wall stops bullets
- **WHEN** a player shoots at an enemy standing behind a solid wall
- **THEN** the wall takes block damage and the enemy takes none

### Requirement: No shooting while running
While a player runs (holds sprint while moving, and isn't crouching, sneaking or aiming), their gun SHALL NOT fire or aim, and the first-person gun is shown lowered. Other tools are unaffected.

#### Scenario: Firing while running
- **WHEN** a player holds sprint and forward and presses fire
- **THEN** no shot is fired

#### Scenario: Aiming stops the run
- **WHEN** a running player holds aim and fire
- **THEN** they slow to the aiming speed and the gun fires
