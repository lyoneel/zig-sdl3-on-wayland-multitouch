//! Touch driven cube: one finger rotates, two fingers twist and zoom, and every
//! contact gets a ring drawn where it lands. Pure maths and drawing helpers, so
//! the bookkeeping can be unit tested without a window.

const std = @import("std");
const sdl3 = @import("sdl3");

const pixels = sdl3.pixels;
const rect = sdl3.rect;

pub const max_fingers = 16;

pub const Contact = struct {
    id: u64,
    x: f32,
    y: f32,
};

/// Rotation state of the cube plus the zoom factor.
pub const Pose = struct {
    yaw: f32 = 0.35,
    pitch: f32 = -0.30,
    roll: f32 = 0.0,
    zoom: f32 = 1.0,

    pub fn rotate(self: *Pose, delta_x: f32, delta_y: f32, sensitivity: f32) void {
        self.yaw += delta_x * sensitivity;
        self.pitch += delta_y * sensitivity;
    }

    pub fn twist(self: *Pose, delta_angle: f32) void {
        self.roll += delta_angle;
    }

    pub fn scale(self: *Pose, factor: f32) void {
        if (!std.math.isFinite(factor) or factor <= 0) return;
        self.zoom = std.math.clamp(self.zoom * factor, 0.25, 4.0);
    }
};

pub const Pair = struct {
    center_x: f32,
    center_y: f32,
    distance: f32,
    angle: f32,

    pub fn from(a: Contact, b: Contact) Pair {
        const dx = b.x - a.x;
        const dy = b.y - a.y;
        return .{
            .center_x = (a.x + b.x) * 0.5,
            .center_y = (a.y + b.y) * 0.5,
            .distance = @sqrt(dx * dx + dy * dy),
            .angle = std.math.atan2(dy, dx),
        };
    }
};

/// Shortest signed difference between two angles, in radians.
pub fn angleDelta(from: f32, to: f32) f32 {
    var delta = to - from;
    while (delta > std.math.pi) delta -= 2 * std.math.pi;
    while (delta < -std.math.pi) delta += 2 * std.math.pi;
    return delta;
}

/// Fingers currently down, plus the peak concurrency seen so far. Multitouch is
/// proven by the peak, not by how many ids have been seen.
pub const Contacts = struct {
    items: [max_fingers]Contact = undefined,
    len: usize = 0,
    peak: usize = 0,
    total: usize = 0,

    pub fn upsert(self: *Contacts, contact: Contact) void {
        for (self.items[0..self.len]) |*existing| {
            if (existing.id == contact.id) {
                existing.* = contact;
                return;
            }
        }
        if (self.len == max_fingers) return;
        self.items[self.len] = contact;
        self.len += 1;
        self.total += 1;
        if (self.len > self.peak) self.peak = self.len;
    }

    pub fn find(self: *const Contacts, id: u64) ?Contact {
        for (self.items[0..self.len]) |item| {
            if (item.id == id) return item;
        }
        return null;
    }

    pub fn remove(self: *Contacts, id: u64) void {
        for (self.items[0..self.len], 0..) |item, index| {
            if (item.id == id) {
                const last = self.len - 1;
                self.items[index] = self.items[last];
                self.len = last;
                return;
            }
        }
    }

    /// The two contacts used for pinch maths, in a stable order.
    pub fn pair(self: *const Contacts) ?Pair {
        if (self.len < 2) return null;
        return Pair.from(self.items[0], self.items[1]);
    }
};

const vertex_count = 8;
const edge_count = 12;

const vertices = [vertex_count][3]f32{
    .{ -1, -1, -1 },
    .{ 1, -1, -1 },
    .{ 1, 1, -1 },
    .{ -1, 1, -1 },
    .{ -1, -1, 1 },
    .{ 1, -1, 1 },
    .{ 1, 1, 1 },
    .{ -1, 1, 1 },
};

const edges = [edge_count][2]usize{
    .{ 0, 1 }, .{ 1, 2 }, .{ 2, 3 }, .{ 3, 0 },
    .{ 4, 5 }, .{ 5, 6 }, .{ 6, 7 }, .{ 7, 4 },
    .{ 0, 4 }, .{ 1, 5 }, .{ 2, 6 }, .{ 3, 7 },
};

const camera_distance: f32 = 4.0;

pub const Projected = struct {
    x: f32,
    y: f32,
    depth: f32,
};

/// Rotate a vertex by the pose and project it into window pixels. Order matters:
/// roll about Z, then pitch about X, then yaw about Y.
pub fn project(index: usize, pose: Pose, width: f32, height: f32) Projected {
    const source = vertices[index];
    const cx = @cos(pose.yaw);
    const sx = @sin(pose.yaw);
    const cy = @cos(pose.pitch);
    const sy = @sin(pose.pitch);
    const cz = @cos(pose.roll);
    const sz = @sin(pose.roll);

    var vx = source[0];
    var vy = source[1];
    var vz = source[2];

    // Roll about Z.
    const rx = cz * vx - sz * vy;
    const ry = sz * vx + cz * vy;
    vx = rx;
    vy = ry;

    // Pitch about X.
    const py = cy * vy - sy * vz;
    const pz = sy * vy + cy * vz;
    vy = py;
    vz = pz;

    // Yaw about Y.
    const qx = cx * vx + sx * vz;
    const qz = -sx * vx + cx * vz;
    vx = qx;
    vz = qz;

    const depth = vz + camera_distance;
    const focal = @min(width, height) * 0.42 * pose.zoom;
    const scale = focal / depth;
    return .{
        .x = width * 0.5 + vx * scale,
        .y = height * 0.5 + vy * scale,
        .depth = depth,
    };
}

/// Wireframe cube, shaded per edge by how far it sits from the camera.
pub fn drawCube(renderer: sdl3.render.Renderer, pose: Pose, width: f32, height: f32) !void {
    var projected: [vertex_count]Projected = undefined;
    for (0..vertex_count) |index| {
        projected[index] = project(index, pose, width, height);
    }

    for (edges) |edge| {
        const a = projected[edge[0]];
        const b = projected[edge[1]];
        const depth = (a.depth + b.depth) * 0.5;
        const shade: u8 = @intFromFloat(std.math.clamp(255.0 - (depth - camera_distance + 1.0) * 70.0, 70.0, 255.0));
        try renderer.setDrawColor(.{ .r = 120, .g = shade, .b = 255, .a = 255 });
        try renderer.renderLine(.{ .x = a.x, .y = a.y }, .{ .x = b.x, .y = b.y });
    }

    try renderer.setDrawColor(.{ .r = 255, .g = 235, .b = 160, .a = 255 });
    for (projected) |point| {
        try renderer.renderPoint(.{ .x = point.x, .y = point.y });
    }
}

pub const ring_segments = 40;

/// Closed polygon outline for one ring, ready for `renderLines`. SDL has no
/// circle primitive, so a ring is a fixed segment count.
pub fn ringPoints(x: f32, y: f32, radius: f32) [ring_segments + 1]rect.FPoint {
    var points: [ring_segments + 1]rect.FPoint = undefined;
    const turns: f32 = 2 * std.math.pi;
    for (0..ring_segments) |index| {
        const from: f32 = @floatFromInt(index);
        const total: f32 = @floatFromInt(ring_segments);
        const angle = turns * from / total;
        points[index] = .{ .x = x + radius * @cos(angle), .y = y + radius * @sin(angle) };
    }
    points[ring_segments] = points[0];
    return points;
}

fn drawRing(renderer: sdl3.render.Renderer, x: f32, y: f32, radius: f32) !void {
    const points = ringPoints(x, y, radius);
    try renderer.renderLines(&points);
}

/// Contact marker: two concentric rings plus a centre cross. The outer radius is
/// well over a fingertip footprint so the contact point stays readable from a
/// distance, which is the point of the test.
pub fn drawContact(
    renderer: sdl3.render.Renderer,
    contact: Contact,
    radius: f32,
    color: pixels.Color,
) !void {
    try renderer.setDrawColor(color);
    try drawRing(renderer, contact.x, contact.y, radius);
    try drawRing(renderer, contact.x, contact.y, radius * 0.62);

    const arm = radius * 0.35;
    try renderer.renderLine(
        .{ .x = contact.x - arm, .y = contact.y },
        .{ .x = contact.x + arm, .y = contact.y },
    );
    try renderer.renderLine(
        .{ .x = contact.x, .y = contact.y - arm },
        .{ .x = contact.x, .y = contact.y + arm },
    );
}

/// Faint line between the two pinch contacts, so multitouch is visible at a
/// glance and the twist axis is obvious.
pub fn drawPairLine(renderer: sdl3.render.Renderer, a: Contact, b: Contact, color: pixels.Color) !void {
    try renderer.setDrawColor(color);
    try renderer.renderLine(.{ .x = a.x, .y = a.y }, .{ .x = b.x, .y = b.y });
}

pub const Palette = struct {
    pub const count = 6;

    pub fn at(index: usize) pixels.Color {
        return switch (index % count) {
            0 => .{ .r = 90, .g = 200, .b = 255, .a = 255 },
            1 => .{ .r = 255, .g = 170, .b = 80, .a = 255 },
            2 => .{ .r = 120, .g = 240, .b = 140, .a = 255 },
            3 => .{ .r = 240, .g = 120, .b = 200, .a = 255 },
            4 => .{ .r = 250, .g = 230, .b = 90, .a = 255 },
            else => .{ .r = 200, .g = 200, .b = 210, .a = 255 },
        };
    }
};

test "pair maths drives twist and zoom" {
    const a = Contact{ .id = 1, .x = 100, .y = 100 };
    const b = Contact{ .id = 2, .x = 300, .y = 100 };
    const first = Pair.from(a, b);
    try std.testing.expectApproxEqAbs(@as(f32, 200), first.distance, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 0), first.angle, 0.001);

    const moved_b = Contact{ .id = 2, .x = 200, .y = 100 };
    const second = Pair.from(a, moved_b);
    const ratio = second.distance / first.distance;
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), ratio, 0.001);

    const up = Contact{ .id = 2, .x = 100, .y = 300 };
    const turned = Pair.from(a, up);
    try std.testing.expectApproxEqAbs(std.math.pi / 2.0, angleDelta(first.angle, turned.angle), 0.001);
}

test "contacts track concurrency and survive out of order lifts" {
    var contacts: Contacts = .{};
    contacts.upsert(.{ .id = 1, .x = 0, .y = 0 });
    contacts.upsert(.{ .id = 1, .x = 5, .y = 5 });
    try std.testing.expectEqual(@as(usize, 1), contacts.len);

    contacts.upsert(.{ .id = 2, .x = 0, .y = 0 });
    contacts.upsert(.{ .id = 3, .x = 0, .y = 0 });
    try std.testing.expectEqual(@as(usize, 3), contacts.len);
    try std.testing.expectEqual(@as(usize, 3), contacts.peak);

    contacts.remove(2);
    contacts.remove(2);
    contacts.remove(1);
    try std.testing.expectEqual(@as(usize, 1), contacts.len);
    try std.testing.expectEqual(@as(usize, 3), contacts.total);
}

test "projection stays on screen for the default pose" {
    const pose = Pose{};
    for (0..vertex_count) |index| {
        const point = project(index, pose, 1280, 720);
        try std.testing.expect(std.math.isFinite(point.x));
        try std.testing.expect(std.math.isFinite(point.y));
        try std.testing.expect(point.depth > 0);
    }
}

test "yaw by a quarter turn maps the cube onto itself" {
    const pose = Pose{ .yaw = std.math.pi / 2.0, .pitch = 0, .roll = 0 };
    const flat = Pose{ .yaw = 0, .pitch = 0, .roll = 0 };
    for (0..vertex_count) |index| {
        const turned = project(index, pose, 1280, 720);
        const expected = project(yaw_quarter_source[index], flat, 1280, 720);
        try std.testing.expectApproxEqAbs(expected.x, turned.x, 0.001);
        try std.testing.expectApproxEqAbs(expected.y, turned.y, 0.001);
        try std.testing.expectApproxEqAbs(expected.depth, turned.depth, 0.001);
    }
}

// Vertex index after a +90 degree yaw about Y: (x, y, z) becomes (z, y, -x).
const yaw_quarter_source = [vertex_count]usize{ 4, 0, 3, 7, 5, 1, 2, 6 };

test "zoom clamp keeps the cube on screen" {
    var pose = Pose{};
    for (0..20) |_| pose.scale(3);
    try std.testing.expectEqual(@as(f32, 4.0), pose.zoom);
    for (0..20) |_| pose.scale(0.1);
    try std.testing.expectEqual(@as(f32, 0.25), pose.zoom);
    pose.scale(std.math.nan(f32));
    try std.testing.expectEqual(@as(f32, 0.25), pose.zoom);
}

test "ring polygon is closed and the right radius" {
    const points = ringPoints(300, 200, 64);
    try std.testing.expectEqual(ring_segments + 1, points.len);
    try std.testing.expectEqual(points[0].x, points[ring_segments].x);
    try std.testing.expectEqual(points[0].y, points[ring_segments].y);
    for (points) |point| {
        const dx = point.x - 300;
        const dy = point.y - 200;
        try std.testing.expectApproxEqAbs(@as(f32, 64), @sqrt(dx * dx + dy * dy), 0.01);
    }
}
