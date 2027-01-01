# client/hud Delta

## ADDED Requirements

### Requirement: Touch layout
While touch is the preferred input, the HUD SHALL fit a phone held sideways (360 points high): team choice, weapon choice and the game menu no larger than the screen, with buttons at least 40 points high, and health and ammo not covered by the controls. Block colours SHALL be chosen by tapping a palette. The crosshair SHALL mark the centre of the camera's view, also on screens with a notch.

#### Scenario: Game menu on a phone
- **WHEN** a player on a phone taps the menu button
- **THEN** the whole menu is on the screen, scrolls, and has a button to close it

#### Scenario: Choosing a colour by touch
- **WHEN** a player holding blocks taps the colour next to the tool bar and then a colour of the palette
- **THEN** the next block placed has that colour
