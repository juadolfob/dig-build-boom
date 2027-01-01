# dev/build Delta

## ADDED Requirements

### Requirement: Phone test build
A separate project file SHALL build a test version of the game that always shows a panel with the frame rate and worst frame time, the detailed distance, baked and editable meshes, distant boxes, refused meshes, memory and screen size. The normal build SHALL NOT contain that panel.

#### Scenario: Judging a phone
- **WHEN** a tester plays the test build on a phone and sends one screenshot
- **THEN** it shows whether the frame rate holds and whether any part of the world was refused

#### Scenario: Normal build
- **WHEN** the place is built from the default project file
- **THEN** it contains no stats panel
