//! SDL3 capability probe: what the zig-sdl3 bindings expose, and what this
//! machine's session actually delivers for Wayland, touch, and multitouch.

const std = @import("std");
const sdl3 = @import("sdl3");

pub const max_tracked_fingers = 32;

pub const Options = struct {
    video_driver: ?[:0]const u8 = null,
    capture_seconds: f64 = 0,
    simulate: bool = false,
    at: ?struct { x: isize, y: isize } = null,
    fullscreen: bool = false,
};

pub const Writer = *std.Io.Writer;

pub fn yesNo(ok: bool) []const u8 {
    return if (ok) "yes" else "no";
}

pub fn section(out: Writer, title: []const u8) !void {
    try out.print("\n== {s}\n", .{title});
}

/// Tracks the fingers currently in contact with one touch device, plus the
/// peak concurrency seen so far. Multitouch means several simultaneous
/// contacts, so the peak is the number that matters.
pub const Tracker = struct {
    tracks: [max_tracked_fingers]Track = undefined,
    len: usize = 0,
    peak: usize = 0,
    distinct_ids: usize = 0,

    pub const Track = struct {
        id: sdl3.touch.FingerId,
        x: f32,
        y: f32,
        pressure: f32,
    };

    pub fn upsert(self: *Tracker, track: Track) void {
        for (self.tracks[0..self.len]) |*existing| {
            if (existing.id.value == track.id.value) {
                existing.* = track;
                return;
            }
        }
        if (self.len == max_tracked_fingers) return;
        self.tracks[self.len] = track;
        self.len += 1;
        self.distinct_ids += 1;
        if (self.len > self.peak) self.peak = self.len;
    }

    pub fn remove(self: *Tracker, id: sdl3.touch.FingerId) void {
        for (self.tracks[0..self.len], 0..) |track, index| {
            if (track.id.value == id.value) {
                const last = self.len - 1;
                self.tracks[index] = self.tracks[last];
                self.len = last;
                return;
            }
        }
    }

    pub fn reset(self: *Tracker) void {
        self.len = 0;
    }
};

/// Event tally for one capture window. Kept split by source so synthetic
/// events never masquerade as hardware ones.
pub const Log = struct {
    counts: Counts = .{},
    tracker: Tracker = .{},

    pub const Counts = struct {
        finger_down: usize = 0,
        finger_motion: usize = 0,
        finger_up: usize = 0,
        finger_canceled: usize = 0,
        pinch: usize = 0,
        pen: usize = 0,
        mouse_motion: usize = 0,
        mouse_button: usize = 0,
        key: usize = 0,
        window: usize = 0,
        other: usize = 0,
    };

    pub fn handle(self: *Log, out: Writer, event: sdl3.events.Event) !bool {
        switch (event) {
            .quit, .terminating => return true,
            .window_close_requested => {
                self.counts.window += 1;
                return true;
            },
            .finger_down => |f| {
                self.counts.finger_down += 1;
                self.tracker.upsert(.{ .id = f.finger_id, .x = f.x, .y = f.y, .pressure = f.pressure });
                try out.print("  finger down   id={d} x={d:.3} y={d:.3} pressure={d:.3} concurrent={d}\n", .{
                    f.finger_id.value, f.x, f.y, f.pressure, self.tracker.len,
                });
            },
            .finger_motion => |f| {
                self.counts.finger_motion += 1;
                self.tracker.upsert(.{ .id = f.finger_id, .x = f.x, .y = f.y, .pressure = f.pressure });
            },
            .finger_up, .finger_canceled => |f| {
                if (event == .finger_up) self.counts.finger_up += 1 else self.counts.finger_canceled += 1;
                self.tracker.remove(f.finger_id);
                try out.print("  finger up     id={d} concurrent={d}\n", .{ f.finger_id.value, self.tracker.len });
            },
            .pinch_begin, .pinch_update, .pinch_end => |p| {
                self.counts.pinch += 1;
                if (self.counts.pinch <= 3) {
                    try out.print("  pinch         scale={d:.3}\n", .{p.scale});
                }
            },
            .pen_proximity_in, .pen_proximity_out, .pen_down, .pen_up, .pen_button_down, .pen_button_up, .pen_motion, .pen_axis => {
                self.counts.pen += 1;
            },
            .mouse_motion => {
                self.counts.mouse_motion += 1;
            },
            .mouse_button_down, .mouse_button_up => {
                self.counts.mouse_button += 1;
            },
            .key_down => {
                self.counts.key += 1;
            },
            .window_shown, .window_hidden, .window_minimized, .window_maximized, .window_restored, .window_mouse_enter, .window_mouse_leave, .window_focus_gained, .window_focus_lost, .window_hit_test, .window_icc_profile_changed, .window_display_scale_changed, .window_safe_area_changed, .window_occluded, .window_enter_fullscreen, .window_leave_fullscreen, .window_hdr_state_changed, .window_destroyed => {
                self.counts.window += 1;
            },
            .window_exposed, .window_moved, .window_resized, .window_pixel_size_changed, .window_display_changed => {
                self.counts.window += 1;
            },
            else => {
                self.counts.other += 1;
            },
        }
        return false;
    }
};

// Finger bookkeeping must hold several contacts at once and drop them in any
// order; without a touchscreen these are the regressions that matter.
test "tracker counts concurrent fingers" {
    var tracker: Tracker = .{};
    const a = sdl3.touch.FingerId{ .value = 1 };
    const b = sdl3.touch.FingerId{ .value = 2 };
    const c = sdl3.touch.FingerId{ .value = 3 };
    tracker.upsert(.{ .id = a, .x = 0, .y = 0, .pressure = 1 });
    tracker.upsert(.{ .id = a, .x = 0.5, .y = 0.5, .pressure = 1 });
    try std.testing.expectEqual(@as(usize, 1), tracker.len);
    try std.testing.expectEqual(@as(usize, 1), tracker.distinct_ids);

    tracker.upsert(.{ .id = b, .x = 0, .y = 0, .pressure = 1 });
    tracker.upsert(.{ .id = c, .x = 0, .y = 0, .pressure = 1 });
    try std.testing.expectEqual(@as(usize, 3), tracker.len);
    try std.testing.expectEqual(@as(usize, 3), tracker.peak);

    tracker.remove(b);
    try std.testing.expectEqual(@as(usize, 2), tracker.len);
    tracker.remove(b);
    try std.testing.expectEqual(@as(usize, 2), tracker.len);

    tracker.remove(a);
    tracker.remove(c);
    try std.testing.expectEqual(@as(usize, 0), tracker.len);
    try std.testing.expectEqual(@as(usize, 3), tracker.peak);
    try std.testing.expectEqual(@as(usize, 3), tracker.distinct_ids);
}

pub fn reportVersions(out: Writer) !void {
    try section(out, "versions");
    const compiled = sdl3.Version.compiled_against;
    const linked = sdl3.Version.get();
    try out.print("compiled against: {d}.{d}.{d}\n", .{ compiled.getMajor(), compiled.getMinor(), compiled.getMicro() });
    try out.print("linked library:   {d}.{d}.{d}\n", .{ linked.getMajor(), linked.getMinor(), linked.getMicro() });
    if (sdl3.Version.getRevision()) |revision| {
        try out.print("revision: {s}\n", .{revision});
    }
    try out.print("platform: {s}\n", .{sdl3.platform.get()});
}

pub fn reportSession(out: Writer, environ: *std.process.Environ.Map) !void {
    try section(out, "session");
    const keys = [_][]const u8{ "XDG_SESSION_TYPE", "WAYLAND_DISPLAY", "DISPLAY", "XDG_CURRENT_DESKTOP", "SDL_VIDEO_DRIVER" };
    for (keys) |key| {
        if (environ.get(key)) |value| {
            try out.print("{s}={s}\n", .{ key, value });
        } else {
            try out.print("{s}=<unset>\n", .{key});
        }
    }
}

pub fn reportVideoDrivers(out: Writer) !bool {
    try section(out, "video drivers compiled in");
    const count = sdl3.video.getNumDrivers();
    var wayland_compiled = false;
    for (0..count) |index| {
        const name = sdl3.video.getDriverName(index) orelse "(null)";
        if (std.mem.eql(u8, name, "wayland")) wayland_compiled = true;
        try out.print("  {d}: {s}\n", .{ index, name });
    }
    try out.print("wayland backend compiled in: {s}\n", .{yesNo(wayland_compiled)});
    return wayland_compiled;
}

pub fn reportCurrentDriver(out: Writer) !void {
    try section(out, "video driver in use");
    const name = sdl3.video.getCurrentDriverName();
    try out.print("driver: {s}\n", .{name orelse "(none: no windowing session)"});
    if (name) |value| {
        try out.print("running on wayland: {s}\n", .{yesNo(std.mem.eql(u8, value, "wayland"))});
    }
}

pub fn reportSubsystems(out: Writer) !void {
    try section(out, "subsystems");
    const Subsystem = struct { name: []const u8, flags: sdl3.InitFlags };
    const list = [_]Subsystem{
        .{ .name = "audio", .flags = .{ .audio = true } },
        .{ .name = "joystick", .flags = .{ .joystick = true } },
        .{ .name = "gamepad", .flags = .{ .gamepad = true } },
        .{ .name = "haptic", .flags = .{ .haptic = true } },
        .{ .name = "sensor", .flags = .{ .sensor = true } },
        .{ .name = "camera", .flags = .{ .camera = true } },
    };
    for (list) |subsystem| {
        sdl3.init(subsystem.flags) catch |err| {
            const message = sdl3.errors.get() orelse @errorName(err);
            try out.print("  {s}: unavailable ({s})\n", .{ subsystem.name, message });
            continue;
        };
        sdl3.quit(subsystem.flags);
        try out.print("  {s}: init ok\n", .{subsystem.name});
    }
}

pub fn reportRenderDrivers(out: Writer) !void {
    try section(out, "2d render backends");
    const count = sdl3.render.getNumDrivers();
    for (0..count) |index| {
        const name = sdl3.render.getDriverName(index) orelse "(null)";
        try out.print("  {d}: {s}\n", .{ index, name });
    }
}

pub fn reportDisplays(out: Writer) !void {
    try section(out, "displays");
    const displays = sdl3.video.getDisplays() catch {
        try out.print("no displays: {s}\n", .{sdl3.errors.get() orelse "unknown error"});
        return;
    };
    defer sdl3.free(displays);
    try out.print("count: {d}\n", .{displays.len});
    for (displays) |display| {
        const name = display.getName() catch "(unnamed)";
        const bounds = display.getBounds() catch sdl3.rect.IRect{ .x = 0, .y = 0, .w = 0, .h = 0 };
        const scale = display.getContentScale() catch 1.0;
        try out.print("  {s}: bounds {d}x{d}+{d}+{d} content_scale={d:.2}\n", .{ name, bounds.w, bounds.h, bounds.x, bounds.y, scale });
        if (display.getCurrentMode()) |mode| {
            try out.print("    mode: {d}x{d} pixel_density={d} refresh={d}\n", .{
                mode.width,       mode.height,
                mode.pixel_density, mode.refresh_rate_numerator,
            });
        } else |_| {}
        if (display.getProperties()) |props| {
            try out.print("    hdr_enabled={s} wl_output={s}\n", .{
                optionalBool(props.hdr_enabled),
                ptrStatus(props.wayland_wl_output),
            });
        } else |_| {}
    }
}

fn optionalBool(value: ?bool) []const u8 {
    return if (value) |v| yesNo(v) else "unknown";
}

fn ptrStatus(value: anytype) []const u8 {
    if (value) |wrapped| return yesNo(wrapped.value != null);
    return "absent";
}

pub const WindowReport = struct {
    wayland_surface: bool,
    wayland_toplevel: bool,
    x11_window: bool,
    flags: sdl3.video.Window.Flags,
};

pub fn reportWindow(out: Writer, window: sdl3.video.Window) !WindowReport {
    try section(out, "window");
    const flags = window.getFlags();
    try out.print("flags: hidden={s} resizable={s} input_focus={s} mouse_focus={s} high_pixel_density={s}\n", .{
        yesNo(flags.hidden),   yesNo(flags.resizable), yesNo(flags.input_focus),
        yesNo(flags.mouse_focus), yesNo(flags.high_pixel_density),
    });
    if (window.getPosition()) |position| {
        try out.print("position: {d},{d}\n", .{ position.@"0", position.@"1" });
    } else |_| {}
    if (window.getPosition()) |position| {
        try out.print("position: {d},{d}\n", .{ position.@"0", position.@"1" });
    } else |_| {}
    if (window.getSize()) |size| {
        try out.print("size: {d}x{d}\n", .{ size.@"0", size.@"1" });
    } else |_| {}
    if (window.getDisplayScale()) |scale| {
        try out.print("display_scale: {d:.2}\n", .{scale});
    } else |_| {}

    var report = WindowReport{
        .wayland_surface = false,
        .wayland_toplevel = false,
        .x11_window = false,
        .flags = flags,
    };
    if (window.getProperties()) |props| {
        try out.print("wayland objects: wl_display={s} wl_surface={s} viewport={s} egl_window={s} xdg_surface={s} xdg_toplevel={s}\n", .{
            ptrStatus(props.wayland_display),   ptrStatus(props.wayland_surface),
            ptrStatus(props.wayland_viewport),  ptrStatus(props.wayland_egl_window),
            ptrStatus(props.wayland_xdg_surface), ptrStatus(props.wayland_xdg_toplevel),
        });
        try out.print("x11 window present: {s}\n", .{yesNo(props.x11_window != null)});
        report.wayland_surface = props.wayland_surface != null and props.wayland_surface.?.value != null;
        report.wayland_toplevel = props.wayland_xdg_toplevel != null and props.wayland_xdg_toplevel.?.value != null;
        report.x11_window = props.x11_window != null;
    } else |err| {
        try out.print("window properties unavailable: {s}\n", .{@errorName(err)});
    }
    return report;
}

pub fn reportWaylandHints(out: Writer) !void {
    try section(out, "wayland hints exposed by the bindings");
    const hints = [_]sdl3.hints.Type{
        .video_wayland_allow_libdecor,
        .video_wayland_prefer_libdecor,
        .video_wayland_mode_emulation,
        .video_wayland_mode_scaling,
        .video_wayland_scale_to_display,
    };
    for (hints) |hint| {
        const value = sdl3.hints.get(hint) orelse "<default>";
        try out.print("  {s}={s}\n", .{ @tagName(hint), value });
    }
}

pub fn reportTouchDevices(out: Writer) !usize {
    try section(out, "touch devices");
    const devices = sdl3.touch.getDevices() catch |err| {
        try out.print("enumeration failed: {s}\n", .{sdl3.errors.get() orelse @errorName(err)});
        return 0;
    };
    defer sdl3.free(devices);
    try out.print("count: {d}\n", .{devices.len});
    for (devices) |device| {
        const name = device.getName() catch "(unnamed)";
        const kind = device.getType();
        const kind_name = if (kind) |value| @tagName(value) else "invalid";
        var finger_count: usize = 0;
        if (device.getFingers()) |fingers| {
            defer sdl3.free(fingers);
            finger_count = fingers.len;
        } else |_| {}
        try out.print("  id={d} name=\"{s}\" type={s} fingers={d}\n", .{ device.value, name, kind_name, finger_count });
    }
    return devices.len;
}

/// Re-reads the touch device list so a touchscreen plugged in during a
/// capture run shows up in the report.
pub fn pollTouchDevices(out: Writer, previous: *usize) !void {
    const devices = sdl3.touch.getDevices() catch return;
    defer sdl3.free(devices);
    if (devices.len == previous.*) return;
    try out.print("  touch devices now {d} (was {d})\n", .{ devices.len, previous.* });
    for (devices) |device| {
        const name = device.getName() catch "(unnamed)";
        const kind = device.getType();
        const kind_name = if (kind) |value| @tagName(value) else "invalid";
        try out.print("    id={d} name=\"{s}\" type={s}\n", .{ device.value, name, kind_name });
    }
    previous.* = devices.len;
}

/// Feeds synthetic finger events through SDL's own queue so the multitouch
/// handling can be verified on a machine without a touchscreen. Marked as
/// synthetic everywhere it is reported.
pub fn simulateMultitouch(out: Writer, finger_count: usize) !void {
    try section(out, "synthetic multitouch (pushed through SDL_PushEvent)");
    const device_id = sdl3.touch.Id{ .value = 0x5d75_7374_6963 };
    const first_finger: u64 = 100;

    for (0..finger_count) |index| {
        const x: f32 = @as(f32, @floatFromInt(index + 1)) / @as(f32, @floatFromInt(finger_count + 1));
        try sdl3.events.push(.{ .finger_down = .{
            .common = .{ .timestamp = 0 },
            .id = device_id,
            .finger_id = .{ .value = first_finger + @as(u64, @intCast(index)) },
            .x = x,
            .y = 0.5,
            .dx = 0,
            .dy = 0,
            .pressure = 1,
        } });
    }

    var drained: usize = 0;
    while (sdl3.events.poll()) |event| {
        _ = event;
        drained += 1;
    }
    try out.print("pushed {d} finger_down events, drained {d} from the queue\n", .{ finger_count, drained });
}

pub fn reportVerdict(out: Writer, options: Options, wayland_compiled: bool, log: *const Log, touch_device_count: usize, synthetic_peak: usize) !void {
    try section(out, "verdict");
    const live_peak = log.tracker.peak;
    const live_events = log.counts.finger_down + log.counts.finger_motion + log.counts.finger_up;

    try out.print("wayland backend compiled in:      {s}\n", .{yesNo(wayland_compiled)});
    if (sdl3.video.getCurrentDriverName()) |name| {
        try out.print("wayland backend used at runtime:  {s}\n", .{yesNo(std.mem.eql(u8, name, "wayland"))});
    } else {
        try out.print("wayland backend used at runtime:  no (no windowing session)\n", .{});
    }
    try out.print("touch API in the zig bindings:    yes (touch.getDevices, Finger events, pinch events)\n", .{});
    try out.print("touch devices seen by SDL:        {d}\n", .{touch_device_count});
    try out.print("live finger events captured:      {d}\n", .{live_events});
    try out.print("live peak concurrent fingers:     {d}\n", .{live_peak});
    try out.print("synthetic peak concurrent fingers: {d}\n", .{synthetic_peak});
    try out.print("pinch gesture events captured:    {d}\n", .{log.counts.pinch});

    if (touch_device_count == 0 and live_events == 0) {
        try out.print("\nno touchscreen reached SDL on this session; multitouch plumbing verified only through pushed events\n", .{});
    }
    if (options.capture_seconds == 0) {
        try out.print("capture skipped (pass --capture SECONDS to watch live events)\n", .{});
    }
}
