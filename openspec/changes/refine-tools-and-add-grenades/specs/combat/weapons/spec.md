## ADDED Requirements

### Requirement: No shooting while running
While a player runs (holds sprint while moving, and isn't crouching, sneaking or aiming), their gun SHALL NOT fire or aim, and the first-person gun is shown lowered. Other tools are unaffected.

#### Scenario: Firing while running
- **WHEN** a player holds sprint and forward and presses fire
- **THEN** no shot is fired

#### Scenario: Aiming stops the run
- **WHEN** a running player holds aim and fire
- **THEN** they slow to the aiming speed and the gun fires
