#!/usr/bin/env sh
# Runs the touch cube and the virtual touchscreen at the same time, so scripted
# contacts drive the gesture state machine without a real panel.
#
# usage: scripts/cube-test.sh [driver] [seconds] [fingers]
#
# The evdev driver reads /dev/input directly and grabs devices exclusively, so
# keyboard and mouse pause for the duration and SDL draws nothing. The wayland
# driver shows the window, but the compositor has to map the touchscreen, so it
# only lights up with real fingers.

set -eu

driver=${1:-evdev}
seconds=${2:-18}
fingers=${3:-5}

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cube="$root/zig-out/bin/sdl3-cube"
if [ ! -x "$cube" ]; then
    echo "build first: make build" >&2
    exit 1
fi

# The injector creates the device, waits ten seconds (SDL's evdev backend needs
# a few seconds to register a new node), then moves the fingers, so the run has
# to stay open longer than the delay plus the motion phase.
python3 -u "$root/scripts/virtual-touchscreen.py" \
    --fingers "$fingers" --start-delay 10 --moves 24 \
    >/tmp/sdl3-virtual-touch.log 2>&1 &
injector=$!
trap 'kill "$injector" 2>/dev/null || true' EXIT INT TERM

sleep 2
"$cube" --driver "$driver" --exit-after "$seconds" --log | tee /tmp/sdl3-cube-test.log

wait "$injector" || true
echo "cube log: /tmp/sdl3-cube-test.log"
echo "injected touch sequence: /tmp/sdl3-virtual-touch.log"
