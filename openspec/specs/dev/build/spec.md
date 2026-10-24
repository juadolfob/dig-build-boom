# dev/build Specification

## Purpose
Defines how the game is built from the repository and checked: the place build, tests for shared code outside Roblox, the determinism check, and formatting and type checks.

## Requirements

### Requirement: Place built from the repository
One command SHALL build the place file from the repository, including all scripts, configuration and bundled map packages. Live sync from the repository into an open Studio session SHALL also be possible.

#### Scenario: Fresh checkout
- **WHEN** a developer runs the build command on a fresh checkout with the tools installed
- **THEN** a place file is produced that opens in Studio and plays

### Requirement: Shared code runs outside Roblox
The shared modules (world, map package, movement, raycasts, building, tools, grenades, protocol) SHALL NOT use Roblox-only APIs except through functions passed in by the caller, and SHALL have automated tests that run with Lune, without Roblox Studio.

#### Scenario: Running the tests
- **WHEN** a developer runs the test command
- **THEN** every shared-module test runs without Studio and reports pass or fail

### Requirement: Determinism check
A golden test SHALL replay a fixed input sequence through the movement rules from a fixed start and compare a hash of every tick's state with a recorded value.

#### Scenario: Movement rules change
- **WHEN** a change alters how a player moves
- **THEN** the golden test fails until the recorded value is deliberately updated

### Requirement: Static checks
All Luau code SHALL pass a formatting check and a type check against the Roblox API definitions before it is committed.

#### Scenario: Misspelled Roblox API
- **WHEN** a script calls a Roblox method that does not exist
- **THEN** the check command reports an error with the file and line
