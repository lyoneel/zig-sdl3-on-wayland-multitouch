//! Touch cube demo: one finger rotates the cube, two fingers twist and zoom it,
//! and every contact gets a ring far wider than a fingertip. `--log` prints one
//! state line per contact change so a scripted multitouch harness can read it.

const std = @import("std");
const sdl3 = @import("sdl3");

const touchcube = @import("touchcube.zig");

const Writer = *std.Io.Writer;

/// Radians of cube rotation per pixel dragged by a single finger.
const sensitivity: f32 = 0.010;

/// Outer radius of the contact ring, in device pixels: wider than any fingertip
/// footprint so the contact point is readable from across the desk.
const ring_radius: f32 = 64;

const Options = struct {
    video_driver: ?[:0]const u8 = null,
    exit_after: f64 = 0,
    log_state: bool = false,
    simulate: usize = 0,
};

const App = struct {
    pose: touchcube.Pose = .{},
    contacts: touchcube.Contacts = .{},
    previous_pair: ?touchcube.Pair = null,
    counts: Counts = .{},

    const Counts = struct {
        finger_down: usize = 0,
        finger_motion: usize = 0,
        finger_up: usize = 0,
        finger_canceled: usize = 0,
        key: usize = 0,
        other: usize = 0,
    };

    /// Returns true when the demo should stop.
    fn handle(self: *App, out: Writer, event: sdl3.events.Event, width: f32, height: f32, log_state: bool) !bool {
        switch (event) {
            .quit, .terminating, .window_close_requested => return true,
            .finger_down => |finger| {
                self.counts.finger_down += 1;
                self.contacts.upsert(pixel(finger, width, height));
                self.previous_pair = self.contacts.pair();
                if (log_state) try self.logState(out);
            },
            .finger_motion => |finger| {
                self.counts.finger_motion += 1;
                const now = pixel(finger, width, height);
                if (self.contacts.find(finger.finger_id.value)) |before| {
                    if (self.contacts.len == 1) {
                        self.pose.rotate(now.x - before.x, now.y - before.y, sensitivity);
                    }
                }
                self.contacts.upsert(now);
                if (self.contacts.pair()) |pair| {
                    if (self.previous_pair) |previous| {
                        self.pose.twist(touchcube.angleDelta(previous.angle, pair.angle));
                        self.pose.scale(pair.distance / previous.distance);
                    }
                    self.previous_pair = pair;
                } else {
                    self.previous_pair = null;
                }
            },
            .finger_up, .finger_canceled => |finger| {
                if (event == .finger_up) {
                    self.counts.finger_up += 1;
                } else {
                    self.counts.finger_canceled += 1;
                }
                self.contacts.remove(finger.finger_id.value);
                self.previous_pair = self.contacts.pair();
                if (log_state) try self.logState(out);
            },
            .key_down => |key| {
                self.counts.key += 1;
                if (key.key) |code| {
                    if (code == .escape or code == .q) return true;
                }
            },
            else => {
                self.counts.other += 1;
            },
        }
        return false;
    }

    fn logState(self: *const App, out: Writer) !void {
        try out.print("state fingers={d} peak={d} total={d} yaw={d:.2} pitch={d:.2} roll={d:.2} zoom={d:.2}\n", .{
            self.contacts.len, self.contacts.peak, self.contacts.total,
            self.pose.yaw, self.pose.pitch, self.pose.roll, self.pose.zoom,
        });
        try out.flush();
    }
};

fn pixel(finger: sdl3.events.TouchFinger, width: f32, height: f32) touchcube.Contact {
    return .{
        .id = finger.finger_id.value,
        .x = finger.x * width,
        .y = finger.y * height,
    };
}

pub fn main(init: std.process.Init) !void {
    var buffer: [16384]u8 = undefined;
    var file_writer = std.Io.File.stdout().writer(init.io, &buffer);
    const out = &file_writer.interface;

    var options = Options{};
    var args = std.process.Args.iterate(init.minimal.args);
    _ = args.next();
    while (args.next()) |argument| {
        if (std.mem.eql(u8, argument, "--driver")) {
            options.video_driver = args.next() orelse return error.MissingValue;
        } else if (std.mem.eql(u8, argument, "--exit-after")) {
            const raw = args.next() orelse return error.MissingValue;
            options.exit_after = std.fmt.parseFloat(f64, raw) catch return error.BadValue;
        } else if (std.mem.eql(u8, argument, "--log")) {
            options.log_state = true;
        } else if (std.mem.eql(u8, argument, "--simulate")) {
            const raw = args.next() orelse return error.MissingValue;
            options.simulate = std.fmt.parseInt(usize, raw, 10) catch return error.BadValue;
            if (options.simulate == 0 or options.simulate > touchcube.max_fingers) return error.BadValue;
        } else if (std.mem.eql(u8, argument, "--help") or std.mem.eql(u8, argument, "-h")) {
            try usage(out);
            try out.flush();
            return;
        } else {
            try out.print("unknown argument: {s}\n", .{argument});
            try usage(out);
            try out.flush();
            return error.BadUsage;
        }
    }

    if (options.video_driver) |driver| {
        sdl3.hints.set(.video_driver, driver) catch |err| {
            try out.print("could not set the video_driver hint: {s}\n", .{@errorName(err)});
        };
    }

    const init_flags = sdl3.InitFlags{ .video = true };
    sdl3.init(init_flags) catch |err| {
        const message = sdl3.errors.get() orelse @errorName(err);
        try out.print("video init failed: {s}\n", .{message});
        try out.print("hint: a window needs a desktop session; the scripted path is --driver evdev\n", .{});
        try out.flush();
        return;
    };
    defer sdl3.quit(init_flags);
    defer sdl3.shutdown();

    // The evdev backend has no windowing, so window and renderer are optional:
    // the gesture state machine keeps running headless for scripted runs.
    const window: ?sdl3.video.Window = sdl3.video.Window.init("SDL3 touch cube: 1 finger rotates, 2 fingers twist and zoom", 1280, 720, .{
        .resizable = true,
        .high_pixel_density = true,
    }) catch |err| blk: {
        const message = sdl3.errors.get() orelse @errorName(err);
        try out.print("window creation failed: {s}\n", .{message});
        try out.print("hint: with --driver evdev SDL reads /dev/input and draws nothing; the counters still run\n", .{});
        break :blk null;
    };
    defer if (window) |w| w.deinit();

    const renderer: ?sdl3.render.Renderer = if (window) |w|
        sdl3.render.Renderer.init(w, null) catch |err| inner: {
            const message = sdl3.errors.get() orelse @errorName(err);
            try out.print("renderer creation failed: {s}\n", .{message});
            break :inner null;
        }
    else
        null;
    defer if (renderer) |r| r.deinit();

    if (options.log_state) {
        if (renderer) |r| {
            const name = r.getName() catch "(unnamed)";
            const size = r.getOutputSize() catch .{ 0, 0 };
            try out.print("renderer backend={s} output={d}x{d}\n", .{ name, size.@"0", size.@"1" });
        } else {
            try out.print("renderer: none, running headless\n", .{});
        }
        if (window) |w| {
            if (w.getPosition()) |position| {
                const logical = w.getSize() catch .{ 0, 0 };
                try out.print("window at {d},{d} logical {d}x{d}\n", .{
                    position.@"0", position.@"1", logical.@"0", logical.@"1",
                });
            } else |_| {}
        }
        try reportTouchDevices(out);
    }

    var app = App{};
    const frequency: f64 = @floatFromInt(sdl3.timer.getPerformanceFrequency());
    const start = sdl3.timer.getPerformanceCounter();

    var frame: usize = 0;
    var quit = false;
    while (!quit) {
        var width: f32 = 1280;
        var height: f32 = 720;
        if (renderer) |r| {
            const size = r.getOutputSize() catch .{ 0, 0 };
            width = @floatFromInt(size.@"0");
            height = @floatFromInt(size.@"1");
            if (width == 0 or height == 0) {
                width = 1280;
                height = 720;
            }
        }

        if (options.simulate > 0) pushSyntheticContacts(options.simulate, frame);

        while (sdl3.events.poll()) |event| {
            if (try app.handle(out, event, width, height, options.log_state)) {
                quit = true;
                break;
            }
        }

        if (renderer) |r| {
            try draw(&app, r, width, height);
            try r.present();
        }

        frame += 1;
        if (options.exit_after > 0) {
            const now = sdl3.timer.getPerformanceCounter();
            const elapsed: f64 = @as(f64, @floatFromInt(now - start)) / frequency;
            if (elapsed >= options.exit_after) break;
        }
        sdl3.timer.delayMilliseconds(16);
    }

    if (options.log_state) {
        try out.print("summary down={d} motion={d} up={d} canceled={d} keys={d} other={d} peak={d} total={d} yaw={d:.2} pitch={d:.2} roll={d:.2} zoom={d:.2} frames={d} simulated={d}\n", .{
            app.counts.finger_down, app.counts.finger_motion, app.counts.finger_up,
            app.counts.finger_canceled, app.counts.key, app.counts.other,
            app.contacts.peak, app.contacts.total,
            app.pose.yaw, app.pose.pitch, app.pose.roll, app.pose.zoom,
            frame, options.simulate,
        });
        try out.flush();
    }
}

fn draw(app: *const App, renderer: sdl3.render.Renderer, width: f32, height: f32) !void {
    try renderer.setDrawColor(.{ .r = 18, .g = 18, .b = 26, .a = 255 });
    try renderer.clear();

    try touchcube.drawCube(renderer, app.pose, width, height);

    if (app.contacts.len >= 2) {
        try touchcube.drawPairLine(
            renderer,
            app.contacts.items[0],
            app.contacts.items[1],
            .{ .r = 120, .g = 140, .b = 170, .a = 255 },
        );
    }

    for (app.contacts.items[0..app.contacts.len], 0..) |contact, index| {
        try touchcube.drawContact(renderer, contact, ring_radius, touchcube.Palette.at(index));
    }

    try renderer.setDrawColor(.{ .r = 235, .g = 235, .b = 240, .a = 255 });
    try debugText(renderer, 16, 16, "fingers={d} peak={d} total={d}", .{
        app.contacts.len, app.contacts.peak, app.contacts.total,
    });
    try debugText(renderer, 16, 34, "yaw={d:.2} pitch={d:.2} roll={d:.2} zoom={d:.2}", .{
        app.pose.yaw, app.pose.pitch, app.pose.roll, app.pose.zoom,
    });
    try debugText(renderer, 16, 52, "1 finger: rotate   2 fingers: twist + zoom   Esc: quit", .{});
}

// zig-sdl3 v0.2.5 builds `renderDebugTextFormat` on std.heap.BufferFirstAllocator
// .get(), which Zig 0.17 renamed to .allocator(), so that one binding never
// compiles. Formatting into a sentinel buffer and calling renderDebugText keeps
// the HUD without patching the vendored dependency.
fn debugText(renderer: sdl3.render.Renderer, x: f32, y: f32, comptime fmt: []const u8, args: anytype) !void {
    var buffer: [256:0]u8 = undefined;
    const text = std.mem.printSentinel(&buffer, fmt, args, 0) catch return error.HudTextTooLong;
    try renderer.renderDebugText(.{ .x = x, .y = y }, text);
}

fn reportTouchDevices(out: Writer) !void {
    const devices = sdl3.touch.getDevices() catch |err| {
        try out.print("touch devices: unavailable ({s})\n", .{@errorName(err)});
        return;
    };
    defer sdl3.free(devices);

    if (devices.len == 0) {
        try out.print("touch devices: none registered yet (SDL may only list a device once it has been used)\n", .{});
        return;
    }

    for (devices) |device| {
        const name = device.getName() catch "(unnamed)";
        const kind = if (device.getType()) |device_type| @tagName(device_type) else "unknown";
        try out.print("touch device name={s} type={s}\n", .{ name, kind });
    }
    try out.flush();
}

fn usage(out: Writer) !void {
    try out.print(
        \\usage: sdl3-cube [options]
        \\
        \\  --driver NAME     force a video driver (wayland, x11, offscreen, evdev)
        \\  --exit-after SEC  close the window after this many seconds
        \\  --simulate COUNT  push COUNT synthetic contacts in a spinning pattern
        \\  --log             print one state line per contact change, plus a summary
        \\  -h, --help        show this help
        \\
        \\one finger drags the cube, two fingers twist and zoom it, and each contact
        \\gets a ring wider than a fingertip.
        \\
    , .{});
}

// Synthetic contacts, pushed through SDL's own event queue. This exercises the
// whole path (event, gesture maths, drawing) on a machine with no mapped
// touchscreen, which is what makes the visuals checkable by screenshot.
fn pushSyntheticContacts(count: usize, frame: usize) void {
    const device_id = sdl3.touch.Id{ .value = 0x7379_6e74_6865 };
    const turn: f32 = 2 * std.math.pi * @as(f32, @floatFromInt(frame)) / 240.0;
    const spread: f32 = 0.20 + 0.08 * @sin(turn * 3);

    for (0..count) |index| {
        const from: f32 = @floatFromInt(index);
        const total: f32 = @floatFromInt(count);
        const angle = turn + (2 * std.math.pi * from / total);
        const finger = sdl3.events.TouchFinger{
            .common = .{ .timestamp = 0 },
            .id = device_id,
            .finger_id = .{ .value = 900 + @as(u64, @intCast(index)) },
            .x = 0.5 + spread * @cos(angle),
            .y = 0.5 + spread * @sin(angle),
            .dx = 0,
            .dy = 0,
            .pressure = 1,
            .window_id = null,
        };
        const event: sdl3.events.Event = if (frame == 0)
            .{ .finger_down = finger }
        else
            .{ .finger_motion = finger };
        sdl3.events.push(event) catch {};
    }
}

// The gesture mapping is the part worth locking down: it is what a touchscreen
// without a test harness would otherwise have to prove by hand.
fn touchFinger(id: u64, x: f32, y: f32) sdl3.events.TouchFinger {
    return .{
        .common = .{ .timestamp = 0 },
        .id = .{ .value = 1 },
        .finger_id = .{ .value = id },
        .x = x,
        .y = y,
        .dx = 0,
        .dy = 0,
        .pressure = 1,
        .window_id = null,
    };
}
// A fixed in-memory writer keeps the gesture tests free of any file handle.
const log_buffer_size = 512;

test "one finger drag rotates the cube" {
    var log_buffer: [log_buffer_size]u8 = undefined;
    var writer = std.Io.Writer.fixed(&log_buffer);
    const out = &writer;
    var app: App = .{};

    _ = try app.handle(out, .{ .finger_down = touchFinger(1, 0.5, 0.5) }, 1280, 720, false);
    _ = try app.handle(out, .{ .finger_motion = touchFinger(1, 0.6, 0.5) }, 1280, 720, false);

    // 128 px dragged at 0.010 rad/px on top of the starting yaw.
    try std.testing.expectApproxEqAbs(@as(f32, 0.35 + 1.28), app.pose.yaw, 0.001);
    try std.testing.expectEqual(@as(f32, 0), app.pose.roll);

    _ = try app.handle(out, .{ .finger_up = touchFinger(1, 0.6, 0.5) }, 1280, 720, false);
    try std.testing.expectEqual(@as(usize, 0), app.contacts.len);
    try std.testing.expectEqual(@as(usize, 1), app.contacts.peak);
}

test "two fingers twist and zoom the cube" {
    var log_buffer: [log_buffer_size]u8 = undefined;
    var writer = std.Io.Writer.fixed(&log_buffer);
    const out = &writer;
    var app: App = .{};

    _ = try app.handle(out, .{ .finger_down = touchFinger(1, 0.25, 0.5) }, 1280, 720, false);
    _ = try app.handle(out, .{ .finger_down = touchFinger(2, 0.75, 0.5) }, 1280, 720, false);
    _ = try app.handle(out, .{ .finger_motion = touchFinger(2, 0.75, 0.9) }, 1280, 720, false);

    try std.testing.expectApproxEqAbs(@as(f32, 0.42285), app.pose.roll, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 1.09659), app.pose.zoom, 0.001);
    // A pinch must not also spin the cube through the rotate path.
    try std.testing.expectEqual(@as(f32, 0.35), app.pose.yaw);
    try std.testing.expectEqual(@as(usize, 2), app.contacts.peak);
}

test "a canceled contact is dropped like a lift" {
    var log_buffer: [log_buffer_size]u8 = undefined;
    var writer = std.Io.Writer.fixed(&log_buffer);
    const out = &writer;
    var app: App = .{};

    _ = try app.handle(out, .{ .finger_down = touchFinger(1, 0.3, 0.3) }, 1280, 720, false);
    _ = try app.handle(out, .{ .finger_down = touchFinger(2, 0.6, 0.3) }, 1280, 720, false);
    _ = try app.handle(out, .{ .finger_canceled = touchFinger(2, 0.6, 0.3) }, 1280, 720, false);

    try std.testing.expectEqual(@as(usize, 1), app.contacts.len);
    try std.testing.expectEqual(@as(usize, 1), app.counts.finger_canceled);
}

test "escape quits" {
    var log_buffer: [log_buffer_size]u8 = undefined;
    var writer = std.Io.Writer.fixed(&log_buffer);
    const out = &writer;
    var app: App = .{};

    const quit = try app.handle(out, .{ .key_down = .{
        .common = .{ .timestamp = 0 },
        .window_id = null,
        .id = null,
        .scancode = .escape,
        .key = .escape,
        .mod = .{},
        .raw = 0,
        .down = true,
        .repeat = false,
    } }, 1280, 720, false);
    try std.testing.expect(quit);
}
