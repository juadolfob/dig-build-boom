# client/input Delta

## ADDED Requirements

### Requirement: Touch controls
While touch is the preferred input, the client SHALL show a movement stick on the left, buttons for firing, aiming, jumping, crouching, reloading and climbing on the right, and a tool bar. With a keyboard and mouse preferred it SHALL show none of them. Every finger SHALL keep the role it had where it landed until it is lifted.

#### Scenario: Three fingers
- **WHEN** a player moves with the left thumb, holds fire and drags a third finger to look
- **THEN** they walk, shoot and turn at once, and lifting one finger leaves the other two working

#### Scenario: Connecting a mouse
- **WHEN** a tablet player connects a keyboard and mouse
- **THEN** the touch controls disappear and keys and mouse work as on a computer

### Requirement: Touch looking
Dragging a finger on the free part of the screen SHALL turn the view, and so SHALL dragging the finger that holds the fire, aim or jump button. While aiming, the same drag SHALL turn the view less.

#### Scenario: Tracking a target while firing
- **WHEN** a player holds the fire button and drags that thumb to the left
- **THEN** the gun keeps firing and the view turns left

### Requirement: Touch sprint
Pushing the movement stick out to its ring SHALL sprint. Firing, aiming or crouching SHALL suspend the sprint, so they work with the stick at the ring.

#### Scenario: Shooting from a run
- **WHEN** a player runs with the stick at its ring and presses fire
- **THEN** they drop to walking and the gun fires

### Requirement: Touch settings
The look speed for touch SHALL be a setting of its own, apart from the mouse sensitivity, and SHALL be saved like the others.

#### Scenario: Two devices
- **WHEN** a player raises the look speed on a phone and later joins from a computer
- **THEN** their mouse sensitivity is what it was
