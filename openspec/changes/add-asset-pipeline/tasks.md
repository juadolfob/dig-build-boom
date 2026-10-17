## 1. Asset layout and manifest

- [ ] 1.1 Create `assets/` with `models/`, `sounds/`, `images/`, `LICENSES.toml` and `allowed-licences.toml`
- [ ] 1.2 Implement manifest parsing and the "every asset has an allowed licence" check in `webspades-tools assets build`
- [ ] 1.3 Generate the credits data from the manifest

## 2. Models

- [ ] 2.1 Load `.vox` (via `dot_vox`) + sidecar, validate size ≤ 256 and sidecar presence
- [ ] 2.2 Convert models into Luau box-list modules (merged same-colour runs, team-colour flags) and build them as Parts in the game
- [ ] 2.3 Implement `webspades-tools convert kv6 <in.kv6>` → `.vox` + `.toml` (palette merge report)
- [ ] 2.4 Tests covering every `assets/models` scenario (round trip kv6 → vox → wsmodel against the source voxels)

## 3. Audio

- [ ] 3.1 Asset manifest records each sound's Roblox asset id; the build fails when one is missing
- [ ] 3.2 Validate mono for positional sounds in the asset build
- [ ] 3.3 Implement `webspades-tools convert wav <in.wav> [--mono]`
- [ ] 3.4 Tests covering every `assets/audio` scenario

## 4. Images

- [ ] 4.1 Validate PNG-only assets and their Roblox asset ids in the asset build
- [ ] 4.2 Implement `webspades-tools convert image <in>` → PNG
- [ ] 4.3 Tests covering every `assets/images` scenario
