#!/usr/bin/env python3
"""Virtual multitouch touchscreen for the SDL3 probe.

Creates a uinput device that libinput and the Wayland compositor see as a real
direct touchscreen, then drives several fingers at once. Used to prove the
SDL3 Wayland touch path on a machine without touch hardware: the events travel
uinput, libinput, KWin, wl_touch, SDL, and finally the Zig probe.

Needs write access to /dev/uinput (usually the input group).
"""

import argparse
import math
import sys
import time

from evdev import AbsInfo, UInput, ecodes as e


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fingers", type=int, default=5, help="simultaneous fingers (default 5)")
    parser.add_argument("--width", type=int, default=2560, help="surface width in pixels")
    parser.add_argument("--height", type=int, default=1440, help="surface height in pixels")
    parser.add_argument("--hold", type=float, default=0.8, help="seconds to hold all fingers down")
    parser.add_argument("--moves", type=int, default=24, help="motion steps per finger")
    parser.add_argument("--list-only", action="store_true", help="create the device and exit")
    parser.add_argument("--idle", type=float, default=0.0, help="seconds to hold the device open without events")
    parser.add_argument("--start-delay", type=float, default=0.0, help="seconds between creating the device and touching it")
    parser.add_argument("--pattern", choices=("centre", "wide"), default="centre", help="compact centre cluster or spread across the surface")
    return parser.parse_args()


def tool_for(count: int) -> int:
    tools = [
        e.BTN_TOOL_FINGER,
        e.BTN_TOOL_DOUBLETAP,
        e.BTN_TOOL_TRIPLETAP,
        e.BTN_TOOL_QUADTAP,
        e.BTN_TOOL_QUINTTAP,
    ]
    return tools[min(count, len(tools)) - 1]


def main() -> int:
    args = parse_args()
    if args.fingers < 1:
        print("need at least one finger", file=sys.stderr)
        return 2
    if args.fingers < 2:
        print("single contact: proves the touch path, not multitouch", file=sys.stderr, flush=True)

    def abs_info(maximum: int) -> AbsInfo:
        return AbsInfo(value=0, min=0, max=maximum, fuzz=0, flat=0, resolution=0)

    surface_x = abs_info(args.width - 1)
    surface_y = abs_info(args.height - 1)
    capabilities = {
        e.EV_KEY: [
            e.BTN_TOUCH,
            e.BTN_TOOL_FINGER,
            e.BTN_TOOL_DOUBLETAP,
            e.BTN_TOOL_TRIPLETAP,
            e.BTN_TOOL_QUADTAP,
            e.BTN_TOOL_QUINTTAP,
        ],
        e.EV_ABS: [
            (e.ABS_X, surface_x),
            (e.ABS_Y, surface_y),
            (e.ABS_MT_SLOT, abs_info(max(args.fingers - 1, 1))),
            (e.ABS_MT_POSITION_X, surface_x),
            (e.ABS_MT_POSITION_Y, surface_y),
            (e.ABS_MT_TRACKING_ID, AbsInfo(value=0, min=-1, max=65535, fuzz=0, flat=0, resolution=0)),
            (e.ABS_MT_PRESSURE, abs_info(255)),
        ],
    }

    with UInput(
        capabilities,
        name="sdl3-probe-virtual-touch",
        input_props=[e.INPUT_PROP_DIRECT],
    ) as ui:
        print(f"created uinput touchscreen: {args.fingers} slots, {args.width}x{args.height}", flush=True)
        if args.start_delay > 0:
            print(f"waiting {args.start_delay}s before touching", flush=True)
            time.sleep(args.start_delay)
        if args.idle > 0:
            print(f"holding the device for {args.idle}s without sending events")
            time.sleep(args.idle)
            return 0
        if args.list_only:
            print("holding the device for 5s so the compositor can bind it")
            time.sleep(5)
            return 0

        def slot(index: int) -> None:
            ui.write(e.EV_ABS, e.ABS_MT_SLOT, index)

        def positions(index: int, step: int) -> tuple[int, int]:
            if args.pattern == "wide":
                # Cover most of the surface: the compositor may map the device
                # to any output, and the window may sit on any of them.
                base_x = args.width * (index + 1) / (args.fingers + 1)
                base_y = args.height * (0.3 + 0.4 * (index % 3) / 2)
                radius = 120
            else:
                # Keep the pattern compact and centred: compositors place new
                # application windows near the middle of the primary output, so
                # a tight cluster is likely to land on the probe window.
                base_x = args.width / 2 + (index - (args.fingers - 1) / 2) * 90
                base_y = args.height / 2 + (index % 2 - 0.5) * 60
                radius = 40
            x = base_x + radius * math.cos(step * math.pi / 8 + index)
            y = base_y + radius * math.sin(step * math.pi / 8 + index)
            return (
                max(0, min(args.width - 1, int(x))),
                max(0, min(args.height - 1, int(y))),
            )

        # Finger count first, then the contact flag, then the slots themselves.
        ui.write(e.EV_KEY, tool_for(args.fingers), 1)
        ui.write(e.EV_KEY, e.BTN_TOUCH, 1)
        ui.syn()

        for index in range(args.fingers):
            x, y = positions(index, 0)
            slot(index)
            ui.write(e.EV_ABS, e.ABS_MT_TRACKING_ID, index + 1)
            ui.write(e.EV_ABS, e.ABS_MT_POSITION_X, x)
            ui.write(e.EV_ABS, e.ABS_MT_POSITION_Y, y)
            ui.write(e.EV_ABS, e.ABS_MT_PRESSURE, 160)
            print(f"down  finger={index} at {x},{y}", flush=True)
        ui.syn()

        time.sleep(args.hold)

        for step in range(1, args.moves + 1):
            for index in range(args.fingers):
                x, y = positions(index, step)
                slot(index)
                ui.write(e.EV_ABS, e.ABS_MT_POSITION_X, x)
                ui.write(e.EV_ABS, e.ABS_MT_POSITION_Y, y)
            ui.syn()
            time.sleep(0.04)
        print(f"moved {args.fingers} fingers through {args.moves} steps", flush=True)

        for index in range(args.fingers):
            slot(index)
            ui.write(e.EV_ABS, e.ABS_MT_TRACKING_ID, -1)
            ui.write(e.EV_ABS, e.ABS_MT_PRESSURE, 0)
            print(f"up    finger={index}", flush=True)
        ui.syn()

        ui.write(e.EV_KEY, e.BTN_TOUCH, 0)
        ui.write(e.EV_KEY, tool_for(args.fingers), 0)
        ui.syn()

    return 0


if __name__ == "__main__":
    sys.exit(main())
