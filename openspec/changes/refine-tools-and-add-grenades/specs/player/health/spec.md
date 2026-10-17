## MODIFIED Requirements

### Requirement: Damage sources
Health SHALL be reduced by weapon hits, spade hits, grenade explosions and fall damage, by the amount those rules define, never below 0.

#### Scenario: Fall damage is applied
- **WHEN** a player lands from a 15 m drop (the landing reports about 41 fall damage)
- **THEN** their health drops by that amount

#### Scenario: Grenade damage is applied
- **WHEN** a grenade explodes 10 m from a full-health enemy in the open
- **THEN** their health drops to 59 or 60

### Requirement: Death
A player whose health reaches 0 SHALL die: they stop moving and acting, the kill is announced to everyone with the killer (if any) and the cause (weapon, headshot, spade, grenade, fall, or team change), and the respawn timer starts.

#### Scenario: Killed by a rifle headshot
- **WHEN** a full-health player is hit in the head by a rifle
- **THEN** they die and every client's kill feed shows the shooter, the victim and "headshot"

#### Scenario: Own grenade
- **WHEN** a player is killed by their own grenade
- **THEN** the kill feed shows them as both killer and victim with "grenade"

#### Scenario: Dead players can't act
- **WHEN** a dead player sends movement or fire inputs
- **THEN** nothing happens
