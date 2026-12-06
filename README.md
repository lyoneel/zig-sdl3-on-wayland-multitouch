# zig-sdl3-on-wayland-multitouch

Zig plus SDL3 on Wayland, with the multitouch path measured rather than assumed.
The live repository is <https://gitlab.com/lyoneel/zig-sdl3-on-wayland-multitouch>.

## Why this exists

To test Zig plus SDL3 on Linux under Wayland using multitouch, and settle it by
running the code instead of reading documentation:

1. Does SDL3 actually reach Wayland on this machine?
2. Does touch input reach the application?
3. Do several fingers arrive at once, and can a gesture be built from them?

Nothing here is a framework or a starting point for a game. It is the shortest
thing that answers those three questions, and a demo you can put your fingers
on.

The follow-up is [zig-sdl-ecs](https://gitlab.com/lyoneel/zig-sdl-ecs), which
takes these measurements as settled and rebuilds the touch cube so that an
`mr_ecs` world is the only place simulation state lives.

## What is in here

Two programs over the [zig-sdl3](https://codeberg.org/7Games/zig-sdl3) bindings:
`sdl3-probe`, which reports what SDL3 exposes and what the session delivers for
Wayland, touch, and multitouch; and `sdl3-cube`, the hands-on test, where one
finger rotates a cube, two fingers twist and zoom it, and every contact gets a
ring drawn where it lands. A uinput harness fakes a touchscreen for the cases
where the compositor refuses to map one.

## Stack

| Part | Version |
|------|---------|
| Zig | 0.17.1 (system), `minimum_zig_version` 0.17.0 |
| zig-sdl3 | v0.2.5, pinned in `build.zig.zon` |
| SDL3, vendored build (default) | 3.4.18, compiled from source and statically linked |
| SDL3, system build (`-fsys=sdl`) | 3.4.20 (`libSDL3.so`) |

Both link modes build and run. The vendored build needs no distro SDL packages;
`zig build -fsys=sdl` finishes in seconds and tests the distro library instead.

## Commands

| Command | What it does |
|---------|--------------|
| `make build` | build the vendored SDL3, the probe, and the cube |
| `make build-system` | same, linked against the system libSDL3 |
| `make probe` | full capability report, no window stays open |
| `make capture` | Wayland window plus 20s of live touch, pen, and gesture logging |
| `make multitouch` | SDL `evdev` backend plus the uinput touchscreen: five fingers at once |
| `make multitouch-wayland` | the same harness through the Wayland backend |
| `make cube` | the touch cube window, with the gesture state logged |
| `make cube-test` | scripted five-finger run against the cube through `evdev` |
| `make test` | unit tests for finger tracking, gesture maths, and the cube state machine |

Probe options: `--driver wayland|x11|offscreen|evdev|dummy`, `--capture SECONDS`,
`--fullscreen`, `--simulate` (push synthetic finger events through SDL's queue).

Cube options: `--driver NAME`, `--exit-after SECONDS`, `--log` (one state line per
contact change), `--simulate COUNT` (synthetic contacts in a spinning pattern).

## Touch cube demo

`make cube` opens a 1280x720 Wayland window with a wireframe cube.

| Input | Effect | What is drawn |
|-------|--------|---------------|
| one finger, dragged | yaw and pitch follow the drag | ring at the contact, cube spins |
| two fingers, twist | roll follows the pair angle | faint line between the two contacts |
| two fingers, pinch | zoom, clamped to 0.25x to 4x | rings track both contacts |
| three or more fingers | counted, not mapped to a gesture | one ring per contact, in its own colour |
| Esc or `q` | quits | HUD shows `fingers`, `peak`, `total`, and the pose |

Every contact gets two concentric rings plus a centre cross, the outer one 64
pixels wide, which is far larger than a fingertip footprint so the contact point
stays readable from across the desk. SDL's own pinch events are ignored: the
twist and zoom maths is computed from the two contacts, because SDL generated no
`pinch_*` events on either backend here.

Evidence, from `make cube-test` (five contacts through `evdev`) and
`./zig-out/bin/sdl3-cube --simulate 5 --log` (five contacts pushed through SDL's
own queue):

| Check | Result |
|-------|--------|
| concurrent contacts | `peak=5`, `down=5`, `up=5`, 120 motion events |
| two-finger gesture | `roll` reached -0.68 rad and `zoom` 0.95 in the scripted pinch; `roll=22.16` after 848 simulated frames of spinning contact |
| one-finger rotate | `make cube-test evdev 16 1` moved `yaw` from 0.35 to -0.05 with 24 motion events |
| touch device seen | `Virtual core touch (seat0)` on Wayland, two attached touchscreens plus `sdl3-probe-virtual-touch` under `evdev` |

What has not been verified by machine: the pixels. KWin does not expose the
screen capture protocol (`grim` refuses) and the `spectacle` CLI hangs on the
portal, so the visual check is `make cube` with a finger on the screen. KWin also
ignores SDL's window placement, so a new window lands on the primary output,
which here has no touch layer; move it onto the touchscreen output with the
compositor's window-move shortcut before touching, since rings only appear for
contacts that land inside the window. The cube maths itself is unit tested:
ring geometry, projection, and a quarter-turn yaw that maps the cube onto itself.

## Findings on this host

The test host: a Linux desktop running KDE Plasma on Wayland (`wayland-1`), a
discrete GPU, several displays, no seat-mapped touchscreen of its own.

| Question | Answer | Evidence |
|----------|--------|----------|
| Wayland support | yes, and it is the default backend here | driver list `wayland, x11, kmsdrm, offscreen, dummy, evdev`; running driver `wayland`; window backed by `wl_display`, `wl_surface`, `wp_viewport`, `xdg_surface`, `xdg_toplevel`; every display exposes `wl_output`; HDR and fractional scaling reported; OpenGL renderer created on the Wayland window |
| Touch support | yes | Wayland seat exposes one direct touch device (`Virtual core touch (seat0)`), because SDL binds `wl_seat` touch per seat; the bindings expose `touch.getDevices`, device name and type, `getFingers`, and `finger_down`, `finger_motion`, `finger_up`, `finger_canceled` events; pen events (`pen_down`, `pen_motion`, `pen_axis`) and pinch events (`pinch_begin`, `pinch_update`, `pinch_end`) are in the same event union |
| Multitouch | yes, measured at five simultaneous fingers | `make multitouch` drives a uinput touchscreen and the probe reported five `finger_down` events with distinct ids, `concurrent=1..5`, 120 motion events, and correct releases; device hotplug also showed live (device count 0 to 3 to 2 while running) |
| Wayland live finger events on this host | not reachable from the harness | KWin never bound the hotplugged uinput touchscreen to a seat the probe could see, so the Wayland capture run saw 0 finger events; SDL's own Wayland touch implementation is complete in source (`touch_handler_down`, `_up`, `_motion`, `_frame`, `_cancel`, `_shape`, `_orientation` in `SDL_waylandevents.c`), so the gap is the compositor mapping the device, not SDL |

Two real touchscreens are attached to the box, each tagged
`ID_INPUT_TOUCHSCREEN=1` by `udevadm`. SDL's `evdev` backend enumerates them as
direct touch devices. Touching one of them while
`make capture` runs is the remaining end-to-end Wayland check, since KWin owns
those devices and a harness cannot inject through them.

## Touch backends worth knowing

| Backend | Touch path | Notes |
|---------|-----------|-------|
| `wayland` | `wl_seat` touch, one direct device per seat | named after the seat, not the hardware; needs the compositor to map the screen |
| `x11` | XInput2 through XWayland | touch device named `Virtual core pointer`; usable as a fallback |
| `evdev` (dummy video plus evdev) | reads `/dev/input` directly, one device per node | real device names, live hotplug, no compositor needed; grabs devices, so the desktop keyboard and mouse pause while it runs |
| `offscreen`, `dummy` | none | headless rendering checks only |

## Layout

| Path | Role |
|------|------|
| `src/main.zig` | probe CLI, window, capture loop, finger rendering |
| `src/capabilities.zig` | report sections, finger `Tracker`, event tally, unit tests |
| `src/cube_main.zig` | cube CLI, event to gesture state machine, HUD, `--simulate` |
| `src/touchcube.zig` | pose, contact bookkeeping, pinch maths, projection, cube and ring drawing, unit tests |
| `src/root.zig` | package root re-export, so `zig build test` reaches the tests |
| `scripts/virtual-touchscreen.py` | uinput touchscreen driver (needs write access to `/dev/uinput`, usually the `input` group) |
| `scripts/multitouch-test.sh` | runs the probe and the injector together |
| `scripts/cube-test.sh` | runs the cube and the injector together |

## Known SDL3 log noise

With `--driver evdev` SDL prints `Failed to get evdev touchscreen name` for
devices it cannot name. It is harmless; filter it out when reading a capture.

## Follow-up work

[zig-sdl-ecs](https://gitlab.com/lyoneel/zig-sdl-ecs) is the iteration of the
cube demo in this repository. It drops the probe, keeps the gesture rules that
this experiment settled (one finger rotates, the two lowest ids twist and zoom,
a third contact is drawn and counted only, SDL's own pinch events are ignored in
favour of maths over two contacts), and moves every piece of simulation state
into an [`mr_ecs`](https://codeberg.org/Games-by-Mason/mr_ecs) world, which is
what the cube state machine in `src/touchcube.zig` stops short of being. The
probe, the uinput harness, and the measured Wayland findings stay here.

## Timing note for the evdev harness

SDL's evdev backend picks up a new `/dev/input` node seconds after the kernel
creates it, and it only routes events from nodes it has already registered. The
harness therefore waits ten seconds between creating the uinput touchscreen and
driving the fingers, and keeps the capture window open past that. A shorter gap
means the probe lists the device but logs no finger events, which looks like a
multitouch failure but is a registration race.
