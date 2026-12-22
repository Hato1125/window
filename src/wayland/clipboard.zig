const std = @import("std");
const linux = std.os.linux;

const protocol = @import("protocol.zig");
const Client = protocol.Client;
const WlArgument = protocol.WlArgument;
const WlDisplay = protocol.WlDisplay;
const WlMessage = protocol.WlMessage;
const WlProxy = protocol.WlProxy;
const types = @import("../types.zig");
const Error = types.Error;

// The kinds of text that other programs offer, the most wanted first.
const text_types = [_][:0]const u8{
    "text/plain;charset=utf-8",
    "UTF8_STRING",
    "text/plain",
    "TEXT",
    "STRING",
};

// Longer than this, a pasted text is cut.
const max_pasted = 16 * 1024 * 1024;
// How long another program may keep a paste or a copy waiting.
const patience_ms = 1000;

// What another program offers to paste, or to drop.
const Offer = struct {
    proxy: *WlProxy,
    // An index into `text_types`.
    text: ?usize = null,
};

// The text that the seat copies and pastes, through the compositor.
pub const Clipboard = struct {
    client: *const Client,
    allocator: std.mem.Allocator,
    failed: *bool,
    manager: ?*WlProxy = null,
    manager_name: u32 = 0,
    device: ?*WlProxy = null,
    // Set while what this program copied is on the clipboard.
    source: ?*WlProxy = null,
    copied: std.ArrayList(u8) = .empty,
    offers: std.ArrayList(*Offer) = .empty,
    selection: ?*Offer = null,
    dragged: ?*Offer = null,
    pasted: std.ArrayList(u8) = .empty,

    pub fn deinit(self: *Clipboard) void {
        self.unbind();
        self.copied.deinit(self.allocator);
        self.pasted.deinit(self.allocator);
        self.offers.deinit(self.allocator);
    }

    pub fn bind(self: *Clipboard, registry: *WlProxy, name: u32, version: u32, seat: ?*WlProxy) Error!void {
        self.manager = try self.client.bindRegistry(
            registry,
            name,
            self.client.tables.core.wl_data_device_manager,
            @min(version, 3),
        );
        self.manager_name = name;
        try self.attach(seat);
    }

    // Once there are both a seat and the manager.
    pub fn attach(self: *Clipboard, seat: ?*WlProxy) Error!void {
        if (self.device != null) return;
        const manager = self.manager orelse return;
        const owner = seat orelse return;

        var args: [2]WlArgument = .{
            .{ .new_id = 0 },
            .{ .object = @ptrCast(owner) },
        };
        const device = try self.client.marshalConstructor(
            manager,
            protocol.data_manager_get_device,
            self.client.tables.core.wl_data_device,
            &args,
        );
        errdefer self.client.proxyDestroy(device);

        try self.client.addDispatcher(device, onDeviceEvent, self);
        self.device = device;
    }

    // When the seat or the manager goes away.
    pub fn detach(self: *Clipboard) void {
        for (self.offers.items) |offer| self.destroy(offer);
        self.offers.clearRetainingCapacity();
        self.selection = null;
        self.dragged = null;

        const device = self.device orelse return;
        self.device = null;
        if (self.client.proxyGetVersion(device) >= 2)
            self.client.marshalDestroy(device, protocol.data_device_release)
        else
            self.client.proxyDestroy(device);
    }

    pub fn unbind(self: *Clipboard) void {
        self.detach();
        self.drop();
        if (self.manager) |manager| self.client.proxyDestroy(manager);
        self.manager = null;
        self.manager_name = 0;
    }

    // `serial` is of the input that asked for the copy.
    pub fn copy(self: *Clipboard, text: []const u8, serial: u32) void {
        const manager = self.manager orelse return;
        const device = self.device orelse return;

        self.copied.clearRetainingCapacity();
        self.copied.appendSlice(self.allocator, text) catch {
            self.failed.* = true;

            return;
        };

        var args: [1]WlArgument = .{.{ .new_id = 0 }};
        const source = self.client.marshalConstructor(
            manager,
            protocol.data_manager_create_source,
            self.client.tables.core.wl_data_source,
            &args,
        ) catch {
            self.failed.* = true;

            return;
        };
        self.client.addDispatcher(source, onSourceEvent, self) catch {
            self.client.marshalDestroy(source, protocol.data_source_destroy);
            self.failed.* = true;

            return;
        };

        for (text_types) |kind| {
            var offered: [1]WlArgument = .{.{ .string = kind }};
            self.client.marshal(source, protocol.data_source_offer, &offered);
        }

        var selected: [2]WlArgument = .{
            .{ .object = @ptrCast(source) },
            .{ .uint = serial },
        };
        self.client.marshal(device, protocol.data_device_set_selection, &selected);

        self.drop();
        self.source = source;
    }

    // The text on the clipboard, good until the next paste. It waits for the
    // program that copied it.
    pub fn paste(self: *Clipboard, display: *WlDisplay) []const u8 {
        if (self.source != null) return self.copied.items;

        self.pasted.clearRetainingCapacity();
        const offer = self.selection orelse return "";
        const kind = offer.text orelse return "";

        var ends: [2]i32 = undefined;
        if (linux.errno(linux.pipe2(&ends, .{ .CLOEXEC = true })) != .SUCCESS) return "";
        defer _ = linux.close(ends[0]);

        var args: [2]WlArgument = .{
            .{ .string = text_types[kind] },
            .{ .fd = ends[1] },
        };
        self.client.marshal(offer.proxy, protocol.data_offer_receive, &args);
        _ = linux.close(ends[1]);
        _ = self.client.displayFlush(display);

        var chunk: [4096]u8 = undefined;
        while (self.pasted.items.len < max_pasted) {
            if (!ready(ends[0], linux.POLL.IN)) break;

            const count = linux.read(ends[0], &chunk, chunk.len);
            if (linux.errno(count) != .SUCCESS or count == 0) break;

            self.pasted.appendSlice(self.allocator, chunk[0..count]) catch {
                self.failed.* = true;
                break;
            };
        }

        return self.pasted.items;
    }

    // Gives up what this program copied.
    fn drop(self: *Clipboard) void {
        const source = self.source orelse return;
        self.source = null;
        self.client.marshalDestroy(source, protocol.data_source_destroy);
    }

    fn destroy(self: *Clipboard, offer: *Offer) void {
        self.client.marshalDestroy(offer.proxy, protocol.data_offer_destroy);
        self.allocator.destroy(offer);
    }

    fn forget(self: *Clipboard, gone: ?*Offer) void {
        const offer = gone orelse return;
        for (self.offers.items, 0..) |known, index| {
            if (known != offer) continue;

            _ = self.offers.swapRemove(index);
            break;
        }
        self.destroy(offer);
    }

    fn offerOf(self: *const Clipboard, object: ?*protocol.WlObject) ?*Offer {
        const proxy: *WlProxy = @ptrCast(object orelse return null);
        for (self.offers.items) |offer|
            if (offer.proxy == proxy) return offer;

        return null;
    }

    fn take(self: *Clipboard, object: ?*protocol.WlObject) void {
        const proxy: *WlProxy = @ptrCast(object orelse return);
        const offer = self.allocator.create(Offer) catch {
            self.failed.* = true;

            return self.client.marshalDestroy(proxy, protocol.data_offer_destroy);
        };
        offer.* = .{ .proxy = proxy };
        self.offers.append(self.allocator, offer) catch {
            self.failed.* = true;

            return self.destroy(offer);
        };
        self.client.addDispatcher(proxy, onOfferEvent, offer) catch {
            self.failed.* = true;
        };
    }
};

// Writes `bytes` for the program that asked for them, and closes `fd`.
pub fn give(fd: i32, bytes: []const u8) void {
    defer _ = linux.close(fd);

    const flags = linux.fcntl(fd, linux.F.GETFL, 0);
    const nonblocking: u32 = @bitCast(linux.O{ .NONBLOCK = true });
    _ = linux.fcntl(fd, linux.F.SETFL, flags | nonblocking);

    var rest = bytes;
    while (rest.len > 0) {
        if (!ready(fd, linux.POLL.OUT)) return;

        const count = linux.write(fd, rest.ptr, rest.len);
        if (linux.errno(count) != .SUCCESS) return;
        rest = rest[count..];
    }
}

fn ready(fd: i32, events: i16) bool {
    var fds: [1]linux.pollfd = .{.{
        .fd = fd,
        .events = events,
        .revents = 0,
    }};
    const count = linux.poll(&fds, 1, patience_ms);

    return linux.errno(count) == .SUCCESS and count > 0;
}

fn clipboardOf(impl: ?*const anyopaque) ?*Clipboard {
    return @ptrCast(@alignCast(@constCast(impl orelse return null)));
}

fn onDeviceEvent(
    impl: ?*const anyopaque,
    _: ?*anyopaque,
    opcode: u32,
    _: *const WlMessage,
    args: [*]const WlArgument,
) callconv(.c) c_int {
    const self = clipboardOf(impl) orelse return 0;

    switch (opcode) {
        protocol.data_device_event_data_offer => self.take(args[0].object),
        protocol.data_device_event_enter => self.dragged = self.offerOf(args[4].object),
        protocol.data_device_event_leave, protocol.data_device_event_drop => {
            self.forget(self.dragged);
            self.dragged = null;
        },
        protocol.data_device_event_selection => {
            const next = self.offerOf(args[0].object);
            if (self.selection != next) self.forget(self.selection);
            self.selection = next;
        },
        else => {},
    }

    return 0;
}

fn onOfferEvent(
    impl: ?*const anyopaque,
    _: ?*anyopaque,
    opcode: u32,
    _: *const WlMessage,
    args: [*]const WlArgument,
) callconv(.c) c_int {
    if (opcode != protocol.data_offer_event_offer) return 0;

    const offer: *Offer = @ptrCast(@alignCast(@constCast(impl orelse return 0)));
    const offered = std.mem.span(args[0].string orelse return 0);
    for (text_types, 0..) |kind, index| {
        if (!std.mem.eql(u8, offered, kind)) continue;
        if (offer.text == null or index < offer.text.?) offer.text = index;
    }

    return 0;
}

fn onSourceEvent(
    impl: ?*const anyopaque,
    target: ?*anyopaque,
    opcode: u32,
    _: *const WlMessage,
    args: [*]const WlArgument,
) callconv(.c) c_int {
    const self = clipboardOf(impl) orelse return 0;
    const source: *WlProxy = @ptrCast(target orelse return 0);

    switch (opcode) {
        protocol.data_source_event_send => {
            if (self.source == source) give(args[1].fd, self.copied.items) else _ = linux.close(args[1].fd);
        },
        protocol.data_source_event_cancelled => {
            if (self.source == source) {
                self.source = null;
                self.copied.clearRetainingCapacity();
            }
            self.client.marshalDestroy(source, protocol.data_source_destroy);
        },
        else => {},
    }

    return 0;
}
