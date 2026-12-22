const std = @import("std");
const linux = std.os.linux;

const root = @import("../root.zig");
const App = root.App;
const Event = root.Event;
const Window = root.Window;
const wire = @import("clipboard_test.zig");

const left_button = 0x110;
const press_serial = 41;
const paths = [_][]const u8{
    "/tmp/a b",
    "/tmp/c",
};

const Result = struct {
    received: [128]u8 = undefined,
    received_len: usize = 0,
    dragged_source: bool = false,
    from_window: bool = false,
    serial: u32 = 0,
    actions: u32 = 0,
    source_destroyed: bool = false,
};

const Handler = struct {
    window: Window,
    before_press: ?bool = null,
    outside: ?bool = null,
    again: ?bool = null,

    pub fn onEvent(self: *Handler, app: *App, event: Event) void {
        switch (event) {
            .close_requested => |win| {
                win.close();
                app.quit();
            },
            .pointer_entered => |entered| {
                self.before_press = entered.window.startDrag(.{ .files = &paths });
                // Tells the compositor that the button may go down now.
                entered.window.maximize();
            },
            .pointer_moved => |moved| {
                if (moved.position.x >= 0) return;

                self.outside = moved.window.startDrag(.{ .files = &paths });
                self.again = moved.window.startDrag(.{ .files = &paths });
            },
            else => {},
        }
    }
};

fn fixed(value: i32) u32 {
    return @bitCast(value * 256);
}

fn compositor(server: i32, result: *Result) void {
    defer _ = linux.close(server);
    var ids: wire.Ids = .{};

    while (ids.sync == 0)
        if (!wire.receive(server, &ids)) return;

    wire.sendGlobal(server, &ids, wire.compositor_name, "wl_compositor", 6);
    wire.sendGlobal(server, &ids, wire.wm_base_name, "xdg_wm_base", 5);
    wire.sendGlobal(server, &ids, wire.seat_name, "wl_seat", 8);
    wire.sendGlobal(server, &ids, wire.manager_name, "wl_data_device_manager", 3);
    wire.sendWords(server, ids.sync, 0, &.{0});
    wire.sendWords(server, 1, 1, &.{ids.sync});

    while (ids.device == 0)
        if (!wire.receive(server, &ids)) return;
    wire.sendWords(server, ids.seat, 0, &.{1});

    while (ids.pointer == 0 or ids.toplevel == 0)
        if (!wire.receive(server, &ids)) return;
    wire.sendWords(server, ids.toplevel, 0, &.{
        640,
        480,
        0,
    });
    wire.sendWords(server, ids.xdg_surface, 0, &.{100});

    while (!ids.acked)
        if (!wire.receive(server, &ids)) return;

    wire.sendWords(server, ids.pointer, 0, &.{
        40,
        ids.surface,
        fixed(10),
        fixed(10),
    });
    while (!ids.maximized)
        if (!wire.receive(server, &ids)) return;

    wire.sendWords(server, ids.pointer, 3, &.{
        press_serial,
        0,
        left_button,
        1,
    });
    wire.sendWords(server, ids.pointer, 2, &.{
        1,
        fixed(-5),
        fixed(10),
    });

    while (ids.dragged == 0)
        if (!wire.receive(server, &ids)) return;
    result.dragged_source = ids.dragged == ids.source;
    result.from_window = ids.drag_origin == ids.surface;
    result.serial = ids.drag_serial;
    result.actions = ids.drag_actions;

    var ends: [2]i32 = undefined;
    if (linux.errno(linux.pipe2(&ends, .{ .CLOEXEC = true })) != .SUCCESS) return;
    var ask: wire.Message(64) = .of(ids.source, 1);
    ask.addString("text/uri-list");
    wire.sendWithFile(server, ask.finished(), ends[1]);
    _ = linux.close(ends[1]);
    result.received_len = wire.readAll(ends[0], &result.received);
    _ = linux.close(ends[0]);

    wire.sendWords(server, ids.source, 4, &.{});
    while (!ids.source_destroyed)
        if (!wire.receive(server, &ids)) return;
    result.source_destroyed = true;

    wire.sendWords(server, ids.toplevel, 1, &.{});
    while (wire.receive(server, &ids)) {}
}

test "files are dragged to another program while a button is held" {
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
            .title = "drag",
            .width = 640,
            .height = 480,
        }),
    };
    try app.run(&handler);

    try std.testing.expectEqual(false, handler.before_press);
    try std.testing.expectEqual(true, handler.outside);
    try std.testing.expectEqual(false, handler.again);
    try std.testing.expect(result.dragged_source);
    try std.testing.expect(result.from_window);
    try std.testing.expectEqual(press_serial, result.serial);
    try std.testing.expectEqual(1, result.actions);
    try std.testing.expectEqualStrings(
        "file:///tmp/a%20b\r\nfile:///tmp/c\r\n",
        result.received[0..result.received_len],
    );
    try std.testing.expect(result.source_destroyed);
}
