# Changelog

All notable changes to this project are documented here. The format groups
changes by conventional commit type; the project follows semantic versioning, and
`0.x` releases make no stability promise yet.

## Unreleased

### Documentation

- Name the follow-up project in the README and link it in both directions:
  [zig-sdl-ecs](https://gitlab.com/lyoneel/zig-sdl-ecs) is the ECS rebuild of the
  cube demo in this repository, and its own README now credits this experiment as
  the measurement that came first

## 0.1.0 - 2026-12-05

First public release: the probe, the cube demo, the harness, and the measured
findings.

### Added

- SDL3 capability probe: versions, drivers, displays, Wayland objects, touch
  devices, pen and gesture events, with `--driver`, `--capture`, `--fullscreen`,
  and `--simulate` options (`src/main.zig`, `src/capabilities.zig`)
- Touch cube demo: one finger rotates, two fingers twist and zoom, every contact
  drawn as an oversized ring, gesture state logged (`src/cube_main.zig`,
  `src/touchcube.zig`)
- uinput virtual touchscreen harness and the scripts that drive the probe and the
  cube against it (`scripts/virtual-touchscreen.py`,
  `scripts/multitouch-test.sh`, `scripts/cube-test.sh`)
- Unit tests for finger tracking, gesture maths, and the cube state machine,
  reached through `zig build test` via `src/root.zig`
- `zig-sdl3` v0.2.5 as the single dependency, pinned in `build.zig.zon`; Zig
  0.17.0 set as the minimum toolchain, with `make fetch-zig` to install it
- Makefile targets for both link modes (vendored SDL3 and system `libSDL3`), the
  probe, the capture runs, the cube, and the tests
- README report of the measured answers: Wayland reachable, touch reachable,
  multitouch measured at five simultaneous fingers, and the Wayland live-event gap
  traced to the compositor rather than to SDL

### Changed

- The empty project template was removed after the first probe landed, leaving
  `src/main.zig` as the only entry point until the demo needed its own
- The package was renamed from the original playground name to match what the
  project had become, with the Zig package fingerprint regenerated as the
  toolchain requires

### Housekeeping

- `.gitignore` extended to cover caches, IDE state, OS junk, agent tooling, local
  environment files, and scratch output
- MIT license, contributing guide, and this changelog added for the public release

### Known limitations

- SDL emits no `pinch_*` events on the tested session, so the cube computes twist
  and zoom from the two contacts itself
- The compositor does not map the hotplugged uinput touchscreen to a visible seat,
  so the Wayland live-finger path stays a manual check with real hardware
- Desktop capture is unavailable on the test session, so the visual result has no
  machine check; the cube maths is unit tested instead
