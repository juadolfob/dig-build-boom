# game/god-mode Specification

## Purpose
Defines god mode and war mode, debugging aids: who may use them, how they are switched on and off, what they change, and how other players can tell.

## Requirements

### Requirement: Who may use god mode
God mode SHALL be available only where the server allows it: always in Roblox Studio playtests, and on live servers only for accounts listed as developers in the game configuration. Other players SHALL NOT see the option, and the server SHALL ignore their requests.

#### Scenario: Studio playtest
- **WHEN** a developer opens the game menu during a Studio playtest
- **THEN** the god mode switch is shown

#### Scenario: Regular player asks anyway
- **WHEN** a player not listed as a developer sends a god mode request on a live server
- **THEN** the server ignores it and the player stays mortal

### Requirement: Switching god mode
Allowed players SHALL be able to turn god mode on and off from the game menu or with the god mode key (G by default, rebindable) at any time while in a match. In Studio playtests they SHALL start in god mode, unless the game configuration turns that off. The server SHALL confirm each change, and the HUD SHALL show "GOD" while it is on.

#### Scenario: Turning it on
- **WHEN** an allowed player turns god mode on
- **THEN** within one second the HUD shows "GOD" and the effects apply

#### Scenario: Toggle key
- **WHEN** an allowed player in god mode presses G
- **THEN** god mode turns off, and pressing G again turns it back on

#### Scenario: Studio playtest starts in god mode
- **WHEN** a developer starts a Studio playtest
- **THEN** they join with god mode on

### Requirement: God mode effects
While a player is in god mode, the server SHALL ignore all damage to them (weapons, spade, grenades, falls) and SHALL keep their magazine, reserve, block stock and grenade count full after every use. Damage they deal to others SHALL be unchanged.

#### Scenario: Shot in god mode
- **WHEN** a player in god mode is hit in the head by a rifle
- **THEN** their health stays at 100

#### Scenario: Endless building
- **WHEN** a player in god mode places 100 blocks of 1 m
- **THEN** their stock still shows 64 blocks

#### Scenario: Endless grenades
- **WHEN** a player in god mode throws 5 grenades
- **THEN** all 5 are thrown and the count still shows 3

### Requirement: Others are told
Players in god mode SHALL be marked with a "GOD" tag above their head for everyone. When a player hits someone in god mode, the attacker SHALL see a message that the target is in god mode, at most once every 2 s per target.

#### Scenario: Shooting a god
- **WHEN** a player shoots an enemy in god mode five times in one second
- **THEN** they see the message "Name is in god mode" once

### Requirement: Switching war mode
Players allowed god mode SHALL be able to turn war mode, a testing aid, on and off with the war mode key (H by default, rebindable) at any time while in a match. The server SHALL ignore requests from other players and confirm each change, and the HUD SHALL show "WAR" while it is on.

#### Scenario: Toggle key
- **WHEN** an allowed player presses H
- **THEN** within one second the HUD shows "WAR", and pressing H again turns it off

#### Scenario: Regular player asks for war mode
- **WHEN** a player not allowed god mode sends a war mode request
- **THEN** the server ignores it and their bullets stay ordinary

### Requirement: War mode effects
While war mode is on, every bullet (each shotgun pellet) that hits a block or a player SHALL also explode just short of where it hit, with a grenade's damage and crater. War mode SHALL come with god mode: turning it on SHALL turn god mode on, and turning god mode off SHALL turn war mode off.

#### Scenario: Explosive shot
- **WHEN** a player in war mode shoots the ground 8 m away
- **THEN** a grenade-sized crater opens there and every player sees the explosion

#### Scenario: God mode off
- **WHEN** a player in war mode turns god mode off
- **THEN** war mode turns off too
