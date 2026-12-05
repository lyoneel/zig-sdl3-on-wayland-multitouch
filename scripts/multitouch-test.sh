#!/usr/bin/env sh
# Runs the probe and the virtual touchscreen at the same time, so the touch
# events land while the probe is listening.
#
# usage: scripts/multitouch-test.sh [driver] [capture-seconds] [fingers]
#
# The evdev driver reads /dev/input directly and grabs devices exclusively, so
# keyboard and mouse pause for the duration. The wayland driver needs the
# compositor to map the touchscreen, so it only lights up with real fingers.

set -eu

driver=${1:-evdev}
seconds=${2:-20}
fingers=${3:-5}

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
probe="$root/zig-out/bin/sdl3-probe"
if [ ! -x "$probe" ]; then
    echo "build first: make build" >&2
    exit 1
fi

# The injector creates the device, waits ten seconds (SDL's evdev backend needs
# a few seconds to register a new node), then moves five fingers for about two
# seconds, so the capture window has to stay open longer than that.
python3 -u "$root/scripts/virtual-touchscreen.py" \
    --fingers "$fingers" --start-delay 10 --moves 24 \
    >/tmp/sdl3-virtual-touch.log 2>&1 &
injector=$!
trap 'kill "$injector" 2>/dev/null || true' EXIT INT TERM

sleep 2
"$probe" --driver "$driver" --capture "$seconds"

wait "$injector" || true
echo "injected touch sequence: /tmp/sdl3-virtual-touch.log"
