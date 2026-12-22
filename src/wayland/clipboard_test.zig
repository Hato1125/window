const std = @import("std");
const linux = std.os.linux;

const root = @import("../root.zig");
const App = root.App;
const Event = root.Event;
const Window = root.Window;

pub const compositor_name = 1;
pub const wm_base_name = 2;
pub const seat_name = 3;
pub const manager_name = 4;
const offer_id: u32 = 0xff000000;

pub const Ids = struct {
    registry: u32 = 0,
    sync: u32 = 0,
    compositor: u32 = 0,
    surface: u32 = 0,
    wm_base: u32 = 0,
    xdg_surface: u32 = 0,
    toplevel: u32 = 0,
    seat: u32 = 0,
    keyboard: u32 = 0,
    pointer: u32 = 0,
    manager: u32 = 0,
    device: u32 = 0,
    source: u32 = 0,
    acked: bool = false,
    maximized: bool = false,
    offered: u32 = 0,
    selected: u32 = 0,
    serial: u32 = 0,
    dragged: u32 = 0,
    drag_origin: u32 = 0,
    drag_serial: u32 = 0,
    drag_actions: u32 = 0,
    source_destroyed: bool = false,
    // What the client wants the offer to write to.
    receiver: ?i32 = null,
    wanted: [64]u8 = undefined,
    wanted_len: usize = 0,
};

const Result = struct {
    copied: [64]u8 = undefined,
    copied_len: usize = 0,
    wanted: [64]u8 = undefined,
    wanted_len: usize = 0,
    offered: u32 = 0,
    serial: u32 = 0,
    selected_source: bool = false,
};

const Handler = struct {
    window: Window,
    pasted: [64]u8 = undefined,
    pasted_len: usize = 0,
    keys: usize = 0,

    pub fn onEvent(self: *Handler, app: *App, event: Event) void {
        switch (event) {
            .close_requested => |win| {
                win.close();
                app.quit();
            },
            .key => |pressed| {
                if (pressed.state != .pressed) return;

                self.keys += 1;
                const text = app.clipboard();
                @memcpy(self.pasted[0..text.len], text);
                self.pasted_len = text.len;
                app.setClipboard("from the app");
            },
            else => {},
        }
    }
};

fn word(bytes: []const u8, at: usize) u32 {
    return std.mem.readInt(u32, bytes[at..][0..4], .little);
}

fn stringAt(bytes: []const u8, at: usize) []const u8 {
    const length = word(bytes, at);

    return bytes[at + 4 ..][0 .. length - 1];
}

fn parse(bytes: []const u8, fd: ?i32, ids: *Ids) void {
    var at: usize = 0;
    while (at + 8 <= bytes.len) {
        const sender = word(bytes, at);
        const header = word(bytes, at + 4);
        const length: usize = header >> 16;
        const opcode = header & 0xffff;
        if (length < 8 or at + length > bytes.len) return;

        const body = bytes[at + 8 .. at + length];
        if (sender == 1 and opcode == 1) {
            ids.registry = word(body, 0);
        } else if (sender == 1 and opcode == 0) {
            ids.sync = word(body, 0);
        } else if (sender == ids.registry and opcode == 0) {
            const bound = word(body, body.len - 4);
            switch (word(body, 0)) {
                compositor_name => ids.compositor = bound,
                wm_base_name => ids.wm_base = bound,
                seat_name => ids.seat = bound,
                manager_name => ids.manager = bound,
                else => {},
            }
        } else if (sender == ids.compositor and opcode == 0) {
            ids.surface = word(body, 0);
        } else if (sender == ids.wm_base and opcode == 2) {
            ids.xdg_surface = word(body, 0);
        } else if (sender == ids.xdg_surface and opcode == 1) {
            ids.toplevel = word(body, 0);
        } else if (sender == ids.xdg_surface and opcode == 4) {
            ids.acked = true;
        } else if (sender == ids.toplevel and opcode == 9) {
            ids.maximized = true;
        } else if (sender == ids.seat and opcode == 0) {
            ids.pointer = word(body, 0);
        } else if (sender == ids.seat and opcode == 1) {
            ids.keyboard = word(body, 0);
        } else if (sender == ids.manager and opcode == 0) {
            ids.source = word(body, 0);
        } else if (sender == ids.manager and opcode == 1) {
            ids.device = word(body, 0);
        } else if (sender == ids.source and opcode == 0) {
            ids.offered += 1;
        } else if (sender == ids.source and opcode == 1) {
            ids.source_destroyed = true;
        } else if (sender == ids.source and opcode == 2) {
            ids.drag_actions = word(body, 0);
        } else if (sender == ids.device and opcode == 0) {
            ids.dragged = word(body, 0);
            ids.drag_origin = word(body, 4);
            ids.drag_serial = word(body, 12);
        } else if (sender == ids.device and opcode == 1) {
            ids.selected = word(body, 0);
            ids.serial = word(body, 4);
        } else if (sender == offer_id and opcode == 1) {
            const wanted = stringAt(body, 0);
            @memcpy(ids.wanted[0..wanted.len], wanted);
            ids.wanted_len = wanted.len;
            ids.receiver = fd;
        }

        at += length;
    }
}

// Reads what the client sent, with the file it may have passed along.
pub fn receive(server: i32, ids: *Ids) bool {
    var fds: [1]linux.pollfd = .{.{
        .fd = server,
        .events = linux.POLL.IN,
        .revents = 0,
    }};
    const ready = linux.poll(&fds, 1, 2000);
    if (linux.errno(ready) != .SUCCESS or ready == 0) return false;

    var bytes: [4096]u8 = undefined;
    var vector: [1]std.posix.iovec = .{.{
        .base = &bytes,
        .len = bytes.len,
    }};
    var control: [64]u8 align(@alignOf(linux.cmsghdr)) = undefined;
    var message: linux.msghdr = .{
        .name = null,
        .namelen = 0,
        .iov = &vector,
        .iovlen = 1,
        .control = &control,
        .controllen = control.len,
        .flags = 0,
    };
    const count = linux.recvmsg(server, &message, 0);
    if (linux.errno(count) != .SUCCESS or count == 0) return false;

    var fd: ?i32 = null;
    if (message.controllen >= @sizeOf(linux.cmsghdr)) {
        const header: *const linux.cmsghdr = @ptrCast(&control);
        if (header.level == linux.SOL.SOCKET and header.type == linux.SCM.RIGHTS)
            fd = std.mem.readInt(i32, control[@sizeOf(linux.cmsghdr)..][0..4], .little);
    }

    parse(bytes[0..count], fd, ids);

    return true;
}

pub fn Message(comptime capacity: usize) type {
    return struct {
        bytes: [capacity]u8 = undefined,
        len: usize = 8,

        const Self = @This();

        pub fn of(object: u32, opcode: u16) Self {
            var message: Self = .{};
            std.mem.writeInt(u32, message.bytes[0..4], object, .little);
            std.mem.writeInt(u32, message.bytes[4..8], opcode, .little);

            return message;
        }

        pub fn add(self: *Self, value: u32) void {
            std.mem.writeInt(u32, self.bytes[self.len..][0..4], value, .little);
            self.len += 4;
        }

        pub fn addString(self: *Self, text: []const u8) void {
            self.add(@intCast(text.len + 1));
            @memcpy(self.bytes[self.len..][0..text.len], text);
            const padded = std.mem.alignForward(usize, text.len + 1, 4);
            @memset(self.bytes[self.len + text.len ..][0 .. padded - text.len], 0);
            self.len += padded;
        }

        pub fn finished(self: *Self) []const u8 {
            const header = std.mem.readInt(u32, self.bytes[4..8], .little);
            std.mem.writeInt(u32, self.bytes[4..8], header | @as(u32, @intCast(self.len)) << 16, .little);

            return self.bytes[0..self.len];
        }
    };
}

pub fn send(server: i32, bytes: []const u8) void {
    _ = linux.write(server, bytes.ptr, bytes.len);
}

pub fn sendWords(server: i32, object: u32, opcode: u16, words: []const u32) void {
    var message: Message(64) = .of(object, opcode);
    for (words) |value| message.add(value);
    send(server, message.finished());
}

pub fn sendString(server: i32, object: u32, opcode: u16, text: []const u8) void {
    var message: Message(128) = .of(object, opcode);
    message.addString(text);
    send(server, message.finished());
}

pub fn sendGlobal(server: i32, ids: *const Ids, name: u32, interface: []const u8, version: u32) void {
    var message: Message(128) = .of(ids.registry, 0);
    message.add(name);
    message.addString(interface);
    message.add(version);
    send(server, message.finished());
}

// Asks the source of the client for its text, through a pipe it passes along.
pub fn sendWithFile(server: i32, bytes: []const u8, fd: i32) void {
    var vector: [1]std.posix.iovec_const = .{.{
        .base = bytes.ptr,
        .len = bytes.len,
    }};
    var control: [@sizeOf(linux.cmsghdr) + 8]u8 align(@alignOf(linux.cmsghdr)) = @splat(0);
    const header: *linux.cmsghdr = @ptrCast(&control);
    header.* = .{
        .len = @sizeOf(linux.cmsghdr) + 4,
        .level = linux.SOL.SOCKET,
        .type = linux.SCM.RIGHTS,
    };
    std.mem.writeInt(i32, control[@sizeOf(linux.cmsghdr)..][0..4], fd, .little);
    const message: linux.msghdr_const = .{
        .name = null,
        .namelen = 0,
        .iov = &vector,
        .iovlen = 1,
        .control = &control,
        .controllen = control.len,
        .flags = 0,
    };
    _ = linux.sendmsg(server, &message, 0);
}

pub fn readAll(fd: i32, into: []u8) usize {
    var filled: usize = 0;
    while (filled < into.len) {
        const count = linux.read(fd, into[filled..].ptr, into.len - filled);
        if (linux.errno(count) != .SUCCESS or count == 0) break;
        filled += count;
    }

    return filled;
}

fn compositor(server: i32, result: *Result) void {
    defer _ = linux.close(server);
    var ids: Ids = .{};

    while (ids.sync == 0)
        if (!receive(server, &ids)) return;

    sendGlobal(server, &ids, compositor_name, "wl_compositor", 6);
    sendGlobal(server, &ids, wm_base_name, "xdg_wm_base", 5);
    sendGlobal(server, &ids, seat_name, "wl_seat", 8);
    sendGlobal(server, &ids, manager_name, "wl_data_device_manager", 3);
    sendWords(server, ids.sync, 0, &.{0});
    sendWords(server, 1, 1, &.{ids.sync});

    while (ids.device == 0)
        if (!receive(server, &ids)) return;
    sendWords(server, ids.seat, 0, &.{2});

    while (ids.keyboard == 0 or ids.toplevel == 0)
        if (!receive(server, &ids)) return;
    var configure: Message(64) = .of(ids.toplevel, 0);
    configure.add(640);
    configure.add(480);
    configure.add(0);
    send(server, configure.finished());
    sendWords(server, ids.xdg_surface, 0, &.{100});

    while (!ids.acked)
        if (!receive(server, &ids)) return;

    sendWords(server, ids.keyboard, 1, &.{
        30,
        ids.surface,
        0,
    });
    sendWords(server, ids.device, 0, &.{offer_id});
    sendString(server, offer_id, 0, "text/html");
    sendString(server, offer_id, 0, "text/plain;charset=utf-8");
    sendString(server, offer_id, 0, "text/plain");
    sendWords(server, ids.device, 5, &.{offer_id});
    sendWords(server, ids.keyboard, 3, &.{
        31,
        0,
        30,
        1,
    });

    while (ids.receiver == null)
        if (!receive(server, &ids)) return;
    const text = "from the compositor";
    _ = linux.write(ids.receiver.?, text, text.len);
    _ = linux.close(ids.receiver.?);
    @memcpy(result.wanted[0..ids.wanted_len], ids.wanted[0..ids.wanted_len]);
    result.wanted_len = ids.wanted_len;

    while (ids.selected == 0)
        if (!receive(server, &ids)) return;
    result.offered = ids.offered;
    result.serial = ids.serial;
    result.selected_source = ids.selected == ids.source;

    var ends: [2]i32 = undefined;
    if (linux.errno(linux.pipe2(&ends, .{ .CLOEXEC = true })) != .SUCCESS) return;
    var ask: Message(64) = .of(ids.source, 1);
    ask.addString("UTF8_STRING");
    sendWithFile(server, ask.finished(), ends[1]);
    _ = linux.close(ends[1]);
    result.copied_len = readAll(ends[0], &result.copied);
    _ = linux.close(ends[0]);

    sendWords(server, ids.toplevel, 1, &.{});
    while (receive(server, &ids)) {}
}

test "the clipboard pastes what another program offers and offers what was copied" {
    const probe = std.c.dlopen("libwayland-client.so.0", .{ .LAZY = true }) orelse return error.SkipZigTest;
    _ = std.c.dlclose(probe);

    var pair: [2]i32 = .{
        -1,
        -1,
    };
    const kind: u32 = linux.SOCK.STREAM | linux.SOCK.CLOEXEC;
    try std.testing.expectEqual(linux.E.SUCCESS, linux.errno(linux.socketpair(linux.AF.UNIX, kind, 0, &pair)));

    var result: Result = .{};
    const server = try std.Thread.spawn(.{}, compositor, .{
        pair[0],
        &result,
    });
    defer server.join();

    var app = try App.initWithFd(std.testing.allocator, pair[1]);
    defer app.deinit();

    var handler: Handler = .{
        .window = try app.createWindow(.{
            .title = "clipboard",
            .width = 640,
            .height = 480,
        }),
    };
    try app.run(&handler);

    try std.testing.expectEqual(1, handler.keys);
    try std.testing.expectEqualStrings("from the compositor", handler.pasted[0..handler.pasted_len]);
    try std.testing.expectEqualStrings("text/plain;charset=utf-8", result.wanted[0..result.wanted_len]);
    try std.testing.expect(result.selected_source);
    try std.testing.expectEqual(31, result.serial);
    try std.testing.expectEqual(5, result.offered);
    try std.testing.expectEqualStrings("from the app", result.copied[0..result.copied_len]);
}
