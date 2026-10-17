# Spec Delta

## Purpose

Defines the sound file format the game ships, the rules sounds must follow to be played in 3D, and the converter from legacy `.wav` files.

## ADDED Requirements

### Requirement: Sound format
Sounds SHALL be stored as Ogg Vorbis files and SHALL play identically on the browser and native clients, without relying on the browser's own audio decoders.

#### Scenario: Plays in every supported browser
- **WHEN** a footstep sound is played in Chrome, Firefox and Safari
- **THEN** it plays in all three

### Requirement: Positional sounds are mono
Sounds used as positioned 3D sounds SHALL be mono. Music and interface sounds MAY be stereo.

#### Scenario: Stereo positional sound
- **WHEN** a sound marked as positional is stereo
- **THEN** the asset build fails and names the sound

### Requirement: WAV converter
The tools SHALL convert `.wav` files to Ogg Vorbis, keeping the sample rate and channel count, and SHALL optionally mix stereo down to mono.

#### Scenario: Convert with downmix
- **WHEN** a stereo `.wav` is converted with the mono option
- **THEN** the result is a mono `.ogg` with the same sample rate and length within 10 ms
