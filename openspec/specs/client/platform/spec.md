# client/platform Specification

## Purpose
Defines where the WebSpades client runs and how it starts: in the browser as WebAssembly and as a native desktop program, both built from the same source, with shared performance targets.

## Requirements

### Requirement: Browser target
The client SHALL run in current desktop versions of Chrome, Edge, Firefox and Safari as WebAssembly, using WebGPU when available and WebGL2 otherwise, without plugins or installation.

#### Scenario: WebGPU unavailable
- **WHEN** the client starts in a browser without WebGPU but with WebGL2
- **THEN** it renders the world using WebGL2

#### Scenario: No supported graphics API
- **WHEN** the browser supports neither WebGPU nor WebGL2
- **THEN** the page shows a message explaining the browser is unsupported instead of a blank screen

### Requirement: Native target
The same client source SHALL also build as a native program for Windows, Linux and macOS, with the same gameplay behaviour as the browser build.

#### Scenario: Native and browser play together
- **WHEN** a native client and a browser client join the same server
- **THEN** both can play and see each other

### Requirement: Static hosting
The browser client SHALL be deliverable as static files that any web server or CDN can host, with no server-side code required to load it.

#### Scenario: Served from a plain file host
- **WHEN** the built client files are uploaded to a static file host
- **THEN** opening the page loads the client

### Requirement: Server address
The browser client SHALL accept the server address, and optionally a certificate fingerprint, from the page URL (for example `?server=wss://host:port`) as well as from a field in its menu.

#### Scenario: Join link
- **WHEN** a player opens the client page with a `server` URL parameter
- **THEN** the client offers to join that server directly

### Requirement: Performance target
On a mid-range laptop with integrated graphics at 1920 × 1080, the browser client SHALL hold at least 60 fps in a 32-player match on an imported classic map while using less than 512 MiB of memory.

#### Scenario: Reference laptop
- **WHEN** a 32-player match runs on the reference laptop in the browser
- **THEN** the 1% low frame rate over 5 minutes is at least 60 fps and memory stays under 512 MiB

### Requirement: Uncapped frame rate
The client SHALL NOT cap its frame rate below the display refresh rate unless the player turns on a limit or vertical sync.

#### Scenario: 144 Hz display
- **WHEN** a fast PC with a 144 Hz display runs the client with vertical sync on
- **THEN** it renders at 144 fps

### Requirement: Automatic resolution scaling
When the frame rate drops below the target, the client SHALL lower its internal rendering resolution (never below 50%) before dropping frames, and raise it again when there is headroom. Players SHALL be able to turn this off.

#### Scenario: Heavy scene
- **WHEN** a large explosion makes frame times exceed the target
- **THEN** the rendering resolution drops until the target is met again, and recovers afterwards
