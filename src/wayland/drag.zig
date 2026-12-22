const std = @import("std");
const linux = std.os.linux;

const Clipboard = @import("clipboard.zig").Clipboard;
const give = @import("clipboard.zig").give;
const protocol = @import("protocol.zig");
const Client = protocol.Client;
const WlArgument = protocol.WlArgument;
const WlMessage = protocol.WlMessage;
const WlProxy = protocol.WlProxy;
const types = @import("../types.zig");
const DragData = types.DragData;

const file_type = "text/uri-list";

// What the user drags out of a window of this program.
pub const Drag = struct {
    client: *const Client,
    allocator: std.mem.Allocator,
    failed: *bool,
    // Set until the other program has what was dropped, or the drag is given
    // up.
    source: ?*WlProxy = null,
    uris: std.ArrayList(u8) = .empty,

    pub fn deinit(self: *Drag) void {
        self.stop();
        self.uris.deinit(self.allocator);
    }

    // `serial` is of the press that still holds the pointer on `origin`.
    pub fn start(
        self: *Drag,
        clipboard: *const Clipboard,
        origin: *WlProxy,
        serial: u32,
        data: DragData,
    ) bool {
        const manager = clipboard.manager orelse return false;
        const device = clipboard.device orelse return false;
        if (data.files.len == 0) return false;

        self.stop();
        const source = self.offer(manager, data) catch {
            self.failed.* = true;

            return false;
        };

        var args: [4]WlArgument = .{
            .{ .object = @ptrCast(source) },
            .{ .object = @ptrCast(origin) },
            .{ .object = null },
            .{ .uint = serial },
        };
        self.client.marshal(device, protocol.data_device_start_drag, &args);
        self.source = source;

        return true;
    }

    pub fn stop(self: *Drag) void {
        const source = self.source orelse return;
        self.source = null;
        self.client.marshalDestroy(source, protocol.data_source_destroy);
    }

    fn offer(self: *Drag, manager: *WlProxy, data: DragData) types.Error!*WlProxy {
        self.uris.clearRetainingCapacity();
        for (data.files) |path| try writeUri(self.allocator, &self.uris, path);

        var made: [1]WlArgument = .{.{ .new_id = 0 }};
        const source = try self.client.marshalConstructor(
            manager,
            protocol.data_manager_create_source,
            self.client.tables.core.wl_data_source,
            &made,
        );
        errdefer self.client.marshalDestroy(source, protocol.data_source_destroy);
        try self.client.addDispatcher(source, onSourceEvent, self);

        var offered: [1]WlArgument = .{.{ .string = file_type }};
        self.client.marshal(source, protocol.data_source_offer, &offered);
        if (self.client.proxyGetVersion(source) >= 3) {
            var actions: [1]WlArgument = .{.{ .uint = protocol.dnd_action_copy }};
            self.client.marshal(source, protocol.data_source_set_actions, &actions);
        }

        return source;
    }
};

fn writeUri(
    allocator: std.mem.Allocator,
    into: *std.ArrayList(u8),
    path: []const u8,
) std.mem.Allocator.Error!void {
    std.debug.assert(std.Io.Dir.path.isAbsolute(path));

    try into.appendSlice(allocator, "file://");
    for (path) |byte| {
        switch (byte) {
            'a'...'z', 'A'...'Z', '0'...'9', '/', '-', '.', '_', '~' => try into.append(allocator, byte),
            else => try into.print(allocator, "%{X:0>2}", .{byte}),
        }
    }
    try into.appendSlice(allocator, "\r\n");
}

fn onSourceEvent(
    impl: ?*const anyopaque,
    target: ?*anyopaque,
    opcode: u32,
    _: *const WlMessage,
    args: [*]const WlArgument,
) callconv(.c) c_int {
    const self: *Drag = @ptrCast(@alignCast(@constCast(impl orelse return 0)));
    const source: *WlProxy = @ptrCast(target orelse return 0);

    switch (opcode) {
        protocol.data_source_event_send => {
            if (self.source == source) give(args[1].fd, self.uris.items) else _ = linux.close(args[1].fd);
        },
        protocol.data_source_event_cancelled, protocol.data_source_event_dnd_finished => {
            if (self.source == source) self.stop();
        },
        else => {},
    }

    return 0;
}

test "a path becomes a line of a URI list" {
    const gpa = std.testing.allocator;
    var uris: std.ArrayList(u8) = .empty;
    defer uris.deinit(gpa);

    try writeUri(gpa, &uris, "/home/me/a-b_c.txt");
    try writeUri(gpa, &uris, "/tmp/100% 写真#1");

    try std.testing.expectEqualStrings(
        "file:///home/me/a-b_c.txt\r\n" ++
            "file:///tmp/100%25%20%E5%86%99%E7%9C%9F%231\r\n",
        uris.items,
    );
}
