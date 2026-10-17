# Spec Delta

## Purpose

Makes sure every asset WebSpades ships has a known licence and attribution, so the game never distributes material it has no right to.

## ADDED Requirements

### Requirement: Licence manifest
Every shipped asset SHALL have an entry in the asset licence manifest giving its licence, author and source. The asset build SHALL fail for any asset without an entry.

#### Scenario: Asset without licence
- **WHEN** a new sound is added without a manifest entry
- **THEN** the asset build fails and names the sound

### Requirement: Allowed licences
Shipped assets SHALL be original work of the project or licensed CC0, CC-BY 4.0 or another licence on the project's allow list. Original Ace of Spades assets SHALL NOT be shipped.

#### Scenario: Disallowed licence
- **WHEN** an asset's manifest entry gives a licence not on the allow list
- **THEN** the asset build fails and names the asset and licence

### Requirement: Attribution screen
The client SHALL show the attribution for every asset whose licence requires it.

#### Scenario: CC-BY sound
- **WHEN** the game ships a CC-BY 4.0 sound
- **THEN** its author and licence appear on the client's credits screen
