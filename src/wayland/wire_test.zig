const builtin = @import("builtin");
const std = @import("std");

const root = @import("../root.zig");
const App = root.App;
const Event = root.Event;
const Metrics = root.Metrics;
const Waker = root.Waker;
const WindowId = root.WindowId;

const TestHandler = struct {
    window_id: WindowId,
    waker: Waker,
    metrics_history: [4]Metrics = @splat(.{
        .logical_size = .{
            .width = 0.0,
            .height = 0.0,
        },
        .pixel_size = .{
            .width = 0,
            .height = 0,
        },
        .scale = 0.0,
    }),
    metrics_count: usize = 0,
    frame_count: usize = 0,
    wake_count: usize = 0,
    close_count: usize = 0,
    spawned_waker: bool = false,

    pub fn onEvent(self: *TestHandler, app: *App, event: Event) void {
        switch (event) {
            .close_requested => |win_id| {
                if (!win_id.eql(self.window_id)) return;
                self.close_count += 1;
                app.closeWindow(win_id) catch return;
                app.quit();
            },
            .frame => |win_id| {
                if (!win_id.eql(self.window_id)) return;
                self.frame_count += 1;
                if (!self.spawned_waker) {
                    self.spawned_waker = true;
                    const thread = std.Thread.spawn(
                        .{},
                        Waker.wake,
                        .{self.waker},
                    ) catch return;
                    thread.detach();
                }
            },
            .metrics_changed => |changed| {
                if (!changed.window.eql(self.window_id)) return;
                if (self.metrics_count < self.metrics_history.len) {
                    self.metrics_history[self.metrics_count] = changed.metrics;
                    self.metrics_count += 1;
                }
            },
            .quit_requested => {},
            .wake => {
                self.wake_count += 1;
            },
        }
    }
};

const TrackedIds = struct {
    registry_id: u32 = 0,
    sync_id: u32 = 0,
    wm_base_id: u32 = 0,
    fractional_mgr_id: u32 = 0,
    xdg_surface_id: u32 = 0,
    xdg_toplevel_id: u32 = 0,
    fractional_scale_id: u32 = 0,
    acked_configure: bool = false,
};

fn parseClientStream(bytes: []const u8, tracked: *TrackedIds) void {
    var pos: usize = 0;
    while (pos + 8 <= bytes.len) {
        const sender = std.mem.readInt(u32, bytes[pos..][0..4], .little);
        const word1 = std.mem.readInt(u32, bytes[pos + 4 ..][0..4], .little);
        const msg_len: usize = word1 >> 16;
        const opcode: u16 = @truncate(word1);
        if (msg_len < 8 or pos + msg_len > bytes.len) break;

        const payload = bytes[pos + 8 .. pos + msg_len];
        if (sender == 1 and opcode == 1 and payload.len >= 4) {
            tracked.registry_id = std.mem.readInt(u32, payload[0..4], .little);
        } else if (sender == 1 and opcode == 0 and payload.len >= 4) {
            tracked.sync_id = std.mem.readInt(u32, payload[0..4], .little);
        } else if (sender == tracked.registry_id and opcode == 0 and payload.len >= 12) {
            const global_name = std.mem.readInt(u32, payload[0..4], .little);
            const bound_id = std.mem.readInt(
                u32,
                payload[payload.len - 4 ..][0..4],
                .little,
            );
            if (global_name == 2) tracked.wm_base_id = bound_id;
            if (global_name == 3) tracked.fractional_mgr_id = bound_id;
        } else if (sender == tracked.wm_base_id and opcode == 2 and payload.len >= 4) {
            tracked.xdg_surface_id = std.mem.readInt(
                u32,
                payload[0..4],
                .little,
            );
        } else if (sender == tracked.xdg_surface_id and opcode == 1 and payload.len >= 4) {
            tracked.xdg_toplevel_id = std.mem.readInt(
                u32,
                payload[0..4],
                .little,
            );
        } else if (sender == tracked.xdg_surface_id and opcode == 4) {
            tracked.acked_configure = true;
        } else if (sender == tracked.fractional_mgr_id and opcode == 1 and payload.len >= 4) {
            tracked.fractional_scale_id = std.mem.readInt(
                u32,
                payload[0..4],
                .little,
            );
        }

        pos += msg_len;
    }
}

fn readAndParse(fd: i32, tracked: *TrackedIds) bool {
    var fds: [1]std.posix.pollfd = .{
        .{
            .fd = fd,
            .events = std.posix.POLL.IN,
            .revents = 0,
        },
    };
    const count = std.posix.poll(&fds, 2000) catch return false;
    if (count == 0) return false;

    var scratch: [1024]u8 = @splat(0);
    const n = std.posix.read(fd, &scratch) catch return false;
    if (n == 0) return false;

    parseClientStream(scratch[0..n], tracked);
    return true;
}

fn writeAll(fd: i32, bytes: []const u8) void {
    var offset: usize = 0;
    while (offset < bytes.len) {
        const remaining = bytes[offset..];
        const rc = std.os.linux.write(fd, remaining.ptr, remaining.len);
        if (std.os.linux.errno(rc) != .SUCCESS) return;
        offset += rc;
    }
}

fn appendHeader(
    buf: *std.ArrayList(u8),
    allocator: std.mem.Allocator,
    object_id: u32,
    opcode: u16,
    byte_len: u16,
) !void {
    const word0 = std.mem.nativeToLittle(u32, object_id);
    const header_val: u32 = (@as(u32, byte_len) << 16) | opcode;
    const word1 = std.mem.nativeToLittle(u32, header_val);
    try buf.appendSlice(allocator, std.mem.asBytes(&word0));
    try buf.appendSlice(allocator, std.mem.asBytes(&word1));
}

fn appendU32(
    buf: *std.ArrayList(u8),
    allocator: std.mem.Allocator,
    value: u32,
) !void {
    const little = std.mem.nativeToLittle(u32, value);
    try buf.appendSlice(allocator, std.mem.asBytes(&little));
}

fn appendString(
    buf: *std.ArrayList(u8),
    allocator: std.mem.Allocator,
    text: []const u8,
) !void {
    const len_with_nul: u32 = @intCast(text.len + 1);
    try appendU32(buf, allocator, len_with_nul);
    try buf.appendSlice(allocator, text);
    try buf.append(allocator, 0);
    const pad = (4 - (len_with_nul % 4)) % 4;
    for (0..pad) |_| try buf.append(allocator, 0);
}

fn sendGlobal(
    fd: i32,
    registry_id: u32,
    name: u32,
    iface: []const u8,
    version: u32,
) !void {
    var page_buf: [256]u8 = @splat(0);
    var fba = std.heap.FixedBufferAllocator.init(&page_buf);
    const allocator = fba.allocator();

    var msg: std.ArrayList(u8) = .empty;
    defer msg.deinit(allocator);
    const str_padded = std.mem.alignForward(usize, iface.len + 1, 4);
    const total_len: u16 = @intCast(8 + 4 + 4 + str_padded + 4);
    try appendHeader(&msg, allocator, registry_id, 0, total_len);
    try appendU32(&msg, allocator, name);
    try appendString(&msg, allocator, iface);
    try appendU32(&msg, allocator, version);
    writeAll(fd, msg.items);
}

fn sendSimpleU32Event(
    fd: i32,
    object_id: u32,
    opcode: u16,
    arg: u32,
) void {
    const header_val: u32 = (@as(u32, 12) << 16) | opcode;
    const words: [3]u32 = .{
        std.mem.nativeToLittle(u32, object_id),
        std.mem.nativeToLittle(u32, header_val),
        std.mem.nativeToLittle(u32, arg),
    };
    writeAll(fd, std.mem.asBytes(&words));
}

fn sendToplevelConfigure(
    fd: i32,
    toplevel_id: u32,
    width: i32,
    height: i32,
) void {
    const header_val: u32 = (@as(u32, 20) << 16) | 0;
    const words: [5]u32 = .{
        std.mem.nativeToLittle(u32, toplevel_id),
        std.mem.nativeToLittle(u32, header_val),
        std.mem.nativeToLittle(u32, @bitCast(width)),
        std.mem.nativeToLittle(u32, @bitCast(height)),
        0,
    };
    writeAll(fd, std.mem.asBytes(&words));
}

fn sendEmptyEvent(fd: i32, object_id: u32, opcode: u16) void {
    const header_val: u32 = (@as(u32, 8) << 16) | opcode;
    const words: [2]u32 = .{
        std.mem.nativeToLittle(u32, object_id),
        std.mem.nativeToLittle(u32, header_val),
    };
    writeAll(fd, std.mem.asBytes(&words));
}

fn mockCompositorThread(server_fd: i32) void {
    defer _ = std.os.linux.close(server_fd);
    var tracked: TrackedIds = .{};

    while (tracked.sync_id == 0)
        if (!readAndParse(server_fd, &tracked)) return;

    sendGlobal(server_fd, tracked.registry_id, 1, "wl_compositor", 6) catch return;
    sendGlobal(server_fd, tracked.registry_id, 2, "xdg_wm_base", 5) catch return;
    sendGlobal(
        server_fd,
        tracked.registry_id,
        3,
        "wp_fractional_scale_manager_v1",
        1,
    ) catch return;
    sendGlobal(server_fd, tracked.registry_id, 4, "wp_viewporter", 1) catch return;

    sendSimpleU32Event(server_fd, tracked.sync_id, 0, 0);
    sendSimpleU32Event(server_fd, 1, 1, tracked.sync_id);

    while (tracked.xdg_toplevel_id == 0 or tracked.fractional_scale_id == 0)
        if (!readAndParse(server_fd, &tracked)) return;

    sendSimpleU32Event(server_fd, tracked.fractional_scale_id, 0, 180);
    sendToplevelConfigure(server_fd, tracked.xdg_toplevel_id, 800, 600);
    sendSimpleU32Event(server_fd, tracked.xdg_surface_id, 0, 100);

    while (!tracked.acked_configure)
        if (!readAndParse(server_fd, &tracked)) return;

    sendSimpleU32Event(server_fd, tracked.fractional_scale_id, 0, 240);
    sendToplevelConfigure(server_fd, tracked.xdg_toplevel_id, 1000, 700);
    sendSimpleU32Event(server_fd, tracked.xdg_surface_id, 0, 101);
    sendEmptyEvent(server_fd, tracked.xdg_toplevel_id, 1);

    // Closing before the client disconnects resets its connection mid-read.
    var connected = true;
    while (connected) connected = readAndParse(server_fd, &tracked);
}

test "wayland lifecycle over socketpair" {
    if (builtin.os.tag != .linux) return;

    const probe = std.c.dlopen(
        "libwayland-client.so.0",
        .{ .LAZY = true },
    ) orelse return error.SkipZigTest;
    _ = std.c.dlclose(probe);

    var pair: [2]i32 = .{ -1, -1 };
    const sock_type: u32 = std.os.linux.SOCK.STREAM | std.os.linux.SOCK.CLOEXEC;
    const rc = std.os.linux.socketpair(std.os.linux.AF.UNIX, sock_type, 0, &pair);
    try std.testing.expectEqual(std.os.linux.E.SUCCESS, std.os.linux.errno(rc));

    const server_thread = try std.Thread.spawn(
        .{},
        mockCompositorThread,
        .{pair[0]},
    );
    defer server_thread.join();

    var app = try App.initWaylandFd(std.testing.allocator, pair[1]);
    defer app.deinit();

    const win_id = try app.createWindow(.{
        .title = "kumiki-test",
        .app_id = "dev.kumiki.test",
        .width = 640,
        .height = 480,
    });
    const native = try app.nativeHandle(win_id);
    switch (native) {
        .wayland => |wl| {
            try std.testing.expect(@intFromPtr(wl.display) != 0);
            try std.testing.expect(@intFromPtr(wl.surface) != 0);
        },
        .macos, .windows => unreachable,
    }

    try app.requestFrame(win_id);

    var handler: TestHandler = .{
        .window_id = win_id,
        .waker = app.waker(),
    };
    try app.run(&handler);

    try std.testing.expect(handler.metrics_count >= 2);
    try std.testing.expectEqual(
        @as(u32, 1200),
        handler.metrics_history[0].pixel_size.width,
    );
    try std.testing.expectEqual(
        @as(u32, 900),
        handler.metrics_history[0].pixel_size.height,
    );
    try std.testing.expectEqual(@as(f64, 1.5), handler.metrics_history[0].scale);

    const last = handler.metrics_history[handler.metrics_count - 1];
    try std.testing.expectEqual(@as(u32, 2000), last.pixel_size.width);
    try std.testing.expectEqual(@as(u32, 1400), last.pixel_size.height);
    try std.testing.expectEqual(@as(f64, 2.0), last.scale);

    try std.testing.expectEqual(@as(usize, 1), handler.frame_count);
    try std.testing.expectEqual(@as(usize, 1), handler.close_count);
    try std.testing.expectError(error.InvalidWindow, app.metrics(win_id));
}
