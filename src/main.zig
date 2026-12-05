//! Command line driver for the SDL3 capability probe.

const std = @import("std");
const sdl3 = @import("sdl3");

const capabilities = @import("capabilities.zig");

const Writer = capabilities.Writer;

pub fn main(init: std.process.Init) !void {
    var buffer: [16384]u8 = undefined;
    var file_writer = std.Io.File.stdout().writer(init.io, &buffer);
    const out = &file_writer.interface;

    var options = capabilities.Options{};
    var args = std.process.Args.iterate(init.minimal.args);
    _ = args.next();
    while (args.next()) |argument| {
        if (std.mem.eql(u8, argument, "--driver")) {
            options.video_driver = args.next() orelse return error.MissingValue;
        } else if (std.mem.eql(u8, argument, "--capture")) {
            const raw = args.next() orelse return error.MissingValue;
            options.capture_seconds = std.fmt.parseFloat(f64, raw) catch return error.BadValue;
        } else if (std.mem.eql(u8, argument, "--at")) {
            const raw_x = args.next() orelse return error.MissingValue;
            const raw_y = args.next() orelse return error.MissingValue;
            const x = std.fmt.parseInt(isize, raw_x, 10) catch return error.BadValue;
            const y = std.fmt.parseInt(isize, raw_y, 10) catch return error.BadValue;
            options.at = .{ .x = x, .y = y };
        } else if (std.mem.eql(u8, argument, "--fullscreen")) {
            options.fullscreen = true;
        } else if (std.mem.eql(u8, argument, "--simulate")) {
            options.simulate = true;
        } else if (std.mem.eql(u8, argument, "--help") or std.mem.eql(u8, argument, "-h")) {
            try usage(out);
            try out.flush();
            return;
        } else {
            try out.print("unknown argument: {s}\n", .{argument});
            try usage(out);
            return error.BadUsage;
        }
    }

    try capabilities.reportVersions(out);
    try capabilities.reportSession(out, init.environ_map);
    const wayland_compiled = try capabilities.reportVideoDrivers(out);

    if (options.video_driver) |driver| {
        try sdl3.hints.set(.video_driver, driver);
        try out.print("\nforcing video driver through the video_driver hint: {s}\n", .{driver});
    }

    const init_flags = sdl3.InitFlags{ .video = true };
    sdl3.init(init_flags) catch |err| {
        const message = sdl3.errors.get() orelse @errorName(err);
        try section(out, "video init");
        try out.print("failed: {s}\n", .{message});
        try out.print("hint: this build needs a running desktop session; for a headless run use --driver offscreen\n", .{});
        try out.flush();
        return;
    };
    defer sdl3.quit(init_flags);
    defer sdl3.shutdown();

    try capabilities.reportCurrentDriver(out);
    try capabilities.reportSubsystems(out);
    try capabilities.reportRenderDrivers(out);
    try capabilities.reportDisplays(out);
    try capabilities.reportWaylandHints(out);
    try out.flush();

    var log = capabilities.Log{};
    var synthetic_peak: usize = 0;

    var touch_devices = try capabilities.reportTouchDevices(out);

    const window = sdl3.video.Window.init("SDL3 probe: Wayland, touch, multitouch", 960, 540, .{
        .resizable = !options.fullscreen,
        .fullscreen = options.fullscreen,
        .high_pixel_density = true,
    }) catch |err| {
        const message = sdl3.errors.get() orelse @errorName(err);
        try section(out, "window");
        try out.print("window creation failed: {s}\n", .{message});
        try capabilities.reportVerdict(out, options, wayland_compiled, &log, touch_devices, synthetic_peak);
        try out.flush();
        return;
    };
    defer window.deinit();

    if (options.at) |at| {
        window.setPosition(.{ .absolute = at.x }, .{ .absolute = at.y }) catch |err| {
            try out.print("could not move the window: {s}\n", .{@errorName(err)});
        };
    }

    _ = try capabilities.reportWindow(out, window);
    touch_devices = try capabilities.reportTouchDevices(out);
    try probeRenderer(out, window);

    if (options.capture_seconds > 0) {
        try section(out, "live capture");
        try out.print("put fingers on the touchscreen or touchpad for {d:.1}s, or close the window to stop early\n", .{options.capture_seconds});
        try capture(out, window, &log, options.capture_seconds);
    }

    if (options.simulate) {
        try capabilities.simulateMultitouch(out, 4);
        synthetic_peak = 4;
    }

    try capabilities.reportVerdict(out, options, wayland_compiled, &log, touch_devices, synthetic_peak);
    try out.flush();
}

fn probeRenderer(out: Writer, window: sdl3.video.Window) !void {
    try section(out, "renderer on this window");
    const renderer = sdl3.render.Renderer.init(window, null) catch |err| {
        const message = sdl3.errors.get() orelse @errorName(err);
        try out.print("renderer creation failed: {s}\n", .{message});
        return;
    };
    defer renderer.deinit();

    const name = renderer.getName() catch "(unnamed)";
    const size = renderer.getOutputSize() catch .{ 0, 0 };
    try out.print("backend: {s} output: {d}x{d}\n", .{ name, size.@"0", size.@"1" });
}

fn capture(out: Writer, window: sdl3.video.Window, log: *capabilities.Log, seconds: f64) !void {
    const frequency: f64 = @floatFromInt(sdl3.timer.getPerformanceFrequency());
    const start = sdl3.timer.getPerformanceCounter();
    const poll_interval: u64 = @intFromFloat(frequency * 0.5);

    var device_count: usize = 0;
    var last_poll: u64 = 0;
    var quit = false;
    while (!quit) {
        while (sdl3.events.poll()) |event| {
            if (try log.handle(out, event)) {
                quit = true;
                break;
            }
        }
        try drawFingers(window, log);
        try out.flush();

        const now = sdl3.timer.getPerformanceCounter();
        if (now - last_poll >= poll_interval) {
            last_poll = now;
            try capabilities.pollTouchDevices(out, &device_count);
            try out.flush();
        }

        const elapsed: f64 = @as(f64, @floatFromInt(now - start)) / frequency;
        if (elapsed >= seconds) break;
        sdl3.timer.delayMilliseconds(16);
    }
    try capabilities.pollTouchDevices(out, &device_count);

    try out.print("capture summary: finger down={d} motion={d} up={d} canceled={d} pinch={d} pen={d}\n", .{
        log.counts.finger_down, log.counts.finger_motion, log.counts.finger_up,
        log.counts.finger_canceled, log.counts.pinch, log.counts.pen,
    });
    try out.print("capture summary: mouse motion={d} mouse buttons={d} keys={d} window={d} other={d}\n", .{
        log.counts.mouse_motion, log.counts.mouse_button, log.counts.key, log.counts.window, log.counts.other,
    });
}

fn drawFingers(window: sdl3.video.Window, log: *const capabilities.Log) !void {
    const surface = try window.getSurface();
    try surface.fillRect(null, surface.mapRgb(28, 28, 38));

    const width: f32 = @floatFromInt(surface.getWidth());
    const height: f32 = @floatFromInt(surface.getHeight());
    const radius: f32 = 32;

    for (log.tracker.tracks[0..log.tracker.len], 0..) |track, index| {
        const color = switch (index % 4) {
            0 => surface.mapRgb(90, 200, 255),
            1 => surface.mapRgb(255, 170, 80),
            2 => surface.mapRgb(120, 240, 140),
            else => surface.mapRgb(240, 120, 200),
        };
        const center_x: i64 = @intFromFloat(width * track.x);
        const center_y: i64 = @intFromFloat(height * track.y);
        const size: i64 = @intFromFloat(radius * 2);
        const area = sdl3.rect.IRect{
            .x = @intCast(center_x - size / 2),
            .y = @intCast(center_y - size / 2),
            .w = @intCast(size),
            .h = @intCast(size),
        };
        try surface.fillRect(area, color);
    }

    try window.updateSurface();
}

fn section(out: Writer, title: []const u8) !void {
    try out.print("\n== {s}\n", .{title});
}

fn usage(out: Writer) !void {
    try out.print(
        \\usage: sdl3-probe [options]
        \\
        \\  --driver NAME     force a video driver (wayland, x11, offscreen)
        \\  --capture SECONDS open a window and log live touch and pen events
        \\  --at X Y          place the probe window at this desktop position
        \\  --fullscreen      cover the whole display so any touch lands on it
        \\  --simulate        push synthetic multitouch events through SDL
        \\  -h, --help        show this help
        \\
    , .{});
}
