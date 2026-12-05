# Contributing

Ways to help: correct a finding, extend the probe to another backend, make the
cube demo exercise a gesture the current one does not, or fix a rough edge in the
build.

## What this repository is for

It answers three questions with running code, and keeps the harness that produced
the answer:

1. Does SDL3 reach Wayland on the machine?
2. Does touch input reach the application?
3. Do several fingers arrive at once, and can a gesture be built from them?

A contribution that changes a claim in `README.md` should carry the command and
the measured output that supports it. A claim without a command behind it is a
regression in the only thing this repository is worth.

## Getting set up

Requirements:

- Zig 0.17.0 or newer (`zig version` to check). Zig 0.17.1 is what everything here
  was measured against.
- A Wayland or X11 session for anything that opens a window; headless runs work
  with `--driver offscreen` or `--driver dummy`.
- Linux input groups for the harness: `scripts/virtual-touchscreen.py` writes to
  `/dev/uinput`, which usually means membership of the `input` group.

If your Zig is older than 0.17.0, `make fetch-zig` downloads a pinned toolchain
into `$(ZIG_DIR)` (default `~/.local/zig`, override with `make fetch-zig
ZIG_DIR=/some/path`), then build with
`make build ZIG="$ZIG_DIR/zig-x86_64-linux-0.17.0/zig"`.

SDL is compiled from the vendored zig-sdl3 sources, so no distro SDL package is
needed. To build against the distro library instead, use `make build-system`.

## Commands

| Command | What it does |
|---------|--------------|
| `make build` | vendored SDL3, the probe, and the cube |
| `make build-system` | same, linked against the system `libSDL3` |
| `make test` | unit tests: finger tracking, gesture maths, cube state |
| `make probe` | capability report, no window stays open |
| `make capture` | Wayland window plus 20s of live event logging |
| `make multitouch` | `evdev` backend plus a uinput touchscreen, five fingers |
| `make cube` | the touch cube window with gesture state logged |
| `make cube-test` | scripted five-finger run against the cube |
| `make clean` | remove `zig-out` and the build cache |

Run `make test` and `make build` before sending a change; both are quick once the
cache is warm.

## Code style

- Format with `zig fmt .` before committing.
- Match the existing layout: `src/main.zig` and `src/cube_main.zig` are CLIs and
  event loops; `src/capabilities.zig` and `src/touchcube.zig` hold the testable
  logic. New maths and bookkeeping go in the logic files, where a test can reach
  it.
- Keep the probe additive. It prints what it finds rather than assuming a
  capability exists, so a new section should degrade to "not reported" on a
  session that lacks it.
- No new dependencies without a reason that the vendored SDL and zig-sdl3 cannot
  cover.

## Tests

Unit tests live beside the code they cover and run through
`zig build test`, which reaches them via `src/root.zig`. Anything that depends on
the window, the compositor, or a device is verified through the harness scripts
instead, and the result belongs in the README table.

New logic gets a test in the same change. Where the thing under test needs a real
compositor, say so in the merge request and paste the harness output.

## Reporting a problem

Include:

- the exact command you ran, and its output
- `make probe` output, or at least the driver list and the running driver
- your session type (`wayland`, `x11`), compositor, and SDL version
- for touch problems: whether the device is a real touchscreen, and what
  `--driver evdev` reports for it

The known SDL3 log noise (`Failed to get evdev touchscreen name`) and the evdev
registration delay are documented in `README.md`; check those before filing.

## Workflow

1. Branch from `master`.
2. One change per merge request; keep the subject in the conventional style the
   history already uses (`feat:`, `fix:`, `docs:`, `chore:`, `refactor:`).
3. The body says why the change exists and what it measured, not which files it
   touched.
4. Open the merge request against `master`; describe the command that reproduces
   the before and after.

## Review

Expect review questions of the form "what did this measure, and on which
backend?". Changes to the gesture maths are checked against the unit tests and a
harness run, because the maths is where a wrong sign is invisible until a real
finger moves.

## License

This repository is released under the MIT license; see `LICENSE`.

Every contribution submitted to this repository is offered under that same MIT
license, so the project stays redistributable without relicensing paperwork.
