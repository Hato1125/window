const std = @import("std");

const root = @import("../root.zig");
const App = root.App;
const ButtonState = root.ButtonState;
const Event = root.Event;
const KeyEvent = root.KeyEvent;
const KeyState = root.KeyState;
const LogicalKey = root.LogicalKey;
const Metrics = root.Metrics;
const Monitor = root.Monitor;
const PhysicalKey = root.PhysicalKey;
const Point = root.Point;
const PointerButton = root.PointerButton;
const PointerButtonEvent = root.PointerButtonEvent;
const PointerWheelEvent = root.PointerWheelEvent;
const PreeditCursor = root.PreeditCursor;
const Waker = root.Waker;
const WheelUnit = root.WheelUnit;
const Window = root.Window;
const protocol = @import("protocol.zig");

const TestHandler = struct {
    window: Window,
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
    enter_count: usize = 0,
    enter_pos: Point = .{
        .x = 0.0,
        .y = 0.0,
    },
    move_count: usize = 0,
    last_move_pos: Point = .{
        .x = 0.0,
        .y = 0.0,
    },
    button_events: [4]PointerButtonEvent = undefined,
    button_count: usize = 0,
    wheel_events: [4]PointerWheelEvent = undefined,
    wheel_count: usize = 0,
    leave_count: usize = 0,
    focus_gained: usize = 0,
    focus_lost: usize = 0,
    key_events: [8]KeyEvent = undefined,
    key_count: usize = 0,
    repeat_count: usize = 0,
    preedit_buf: [64]u8 = @splat(0),
    preedit_len: usize = 0,
    preedit_cursor: ?PreeditCursor = null,
    preedit_count: usize = 0,
    preedit_cleared: bool = false,
    cleared_before_ime_commit: bool = false,
    commit_buf: [64]u8 = @splat(0),
    commit_len: usize = 0,
    commit_count: usize = 0,
    direct_commit_seen: bool = false,
    ime_commit_seen: bool = false,
    seen_maximized: bool = false,
    maximized_change_count: usize = 0,
    maximized_at_close: bool = true,
    spawned_waker: bool = false,

    pub fn onEvent(self: *TestHandler, app: *App, event: Event) void {
        switch (event) {
            .close_requested => |win| {
                if (!win.eql(self.window)) return;
                self.close_count += 1;
                self.maximized_at_close = win.isMaximized();
                win.close();
                app.quit();
            },
            .focus_changed => |changed| {
                if (!changed.window.eql(self.window)) return;
                if (changed.focused)
                    self.focus_gained += 1
                else
                    self.focus_lost += 1;
            },
            .frame => |win| {
                if (!win.eql(self.window)) return;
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
            .key => |ev| {
                if (!ev.window.eql(self.window)) return;
                if (ev.state == .repeated) self.repeat_count += 1;
                if (self.key_count < self.key_events.len) {
                    self.key_events[self.key_count] = ev;
                    self.key_count += 1;
                }
            },
            .metrics_changed => |changed| {
                if (!changed.window.eql(self.window)) return;
                if (self.metrics_count < self.metrics_history.len) {
                    self.metrics_history[self.metrics_count] = changed.metrics;
                    self.metrics_count += 1;
                }
            },
            .maximized_changed => |changed| {
                if (!changed.window.eql(self.window)) return;
                self.maximized_change_count += 1;
                if (!changed.maximized or self.seen_maximized) return;

                self.seen_maximized = true;
                self.window.unmaximize();
                self.window.minimize();
            },
            .pointer_button => |ev| {
                if (!ev.window.eql(self.window)) return;
                if (self.button_count < self.button_events.len) {
                    self.button_events[self.button_count] = ev;
                    self.button_count += 1;
                }
                if (ev.state == .pressed and self.button_count == 1) {
                    self.window.startMove();
                    self.window.startResize(.bottom_right);
                    self.window.maximize();
                }
            },
            .pointer_entered => |ev| {
                if (!ev.window.eql(self.window)) return;
                self.enter_count += 1;
                self.enter_pos = ev.position;
            },
            .pointer_left => |win| {
                if (!win.eql(self.window)) return;
                self.leave_count += 1;
            },
            .pointer_moved => |ev| {
                if (!ev.window.eql(self.window)) return;
                self.move_count += 1;
                self.last_move_pos = ev.position;
            },
            .pointer_wheel => |ev| {
                if (!ev.window.eql(self.window)) return;
                if (self.wheel_count < self.wheel_events.len) {
                    self.wheel_events[self.wheel_count] = ev;
                    self.wheel_count += 1;
                }
            },
            .monitor_added,
            .monitor_removed,
            .pointer_relative,
            .quit_requested,
            => {},
            .text_committed => |ev| {
                if (!ev.window.eql(self.window)) return;
                self.commit_count += 1;
                if (std.mem.eql(u8, ev.text, "A"))
                    self.direct_commit_seen = true;
                if (std.mem.eql(u8, ev.text, "日本語")) {
                    self.ime_commit_seen = true;
                    self.cleared_before_ime_commit = self.preedit_cleared;
                    @memcpy(self.commit_buf[0..ev.text.len], ev.text);
                    self.commit_len = ev.text.len;
                    self.window.setCursorRect(.{
                        .x = 120.0,
                        .y = 90.0,
                        .width = 2.0,
                        .height = 20.0,
                    });
                    self.window.endTextInput();
                }
            },
            .text_preedit => |ev| {
                if (!ev.window.eql(self.window)) return;
                self.preedit_count += 1;
                if (ev.text.len > 0 and ev.text.len <= self.preedit_buf.len) {
                    @memcpy(self.preedit_buf[0..ev.text.len], ev.text);
                    self.preedit_len = ev.text.len;
                    self.preedit_cursor = ev.cursor;
                } else if (ev.text.len == 0) {
                    self.preedit_cleared = true;
                }
            },
            .wake => {
                self.wake_count += 1;
            },
        }
    }
};

const TrackedIds = struct {
    registry_id: u32 = 0,
    sync_id: u32 = 0,
    compositor_id: u32 = 0,
    surface_id: u32 = 0,
    wm_base_id: u32 = 0,
    fractional_mgr_id: u32 = 0,
    seat_id: u32 = 0,
    pointer_id: u32 = 0,
    keyboard_id: u32 = 0,
    cursor_shape_mgr_id: u32 = 0,
    cursor_shape_device_id: u32 = 0,
    cursor_shape_serial: u32 = 0,
    cursor_shape_value: u32 = 0,
    text_input_mgr_id: u32 = 0,
    text_input_id: u32 = 0,
    text_input_enabled: bool = false,
    text_input_disabled: bool = false,
    text_input_hint: u32 = 0,
    text_input_purpose: u32 = 0,
    text_input_rect_x: i32 = 0,
    text_input_rect_y: i32 = 0,
    text_input_rect_w: i32 = 0,
    text_input_rect_h: i32 = 0,
    text_input_commits: u32 = 0,
    xdg_surface_id: u32 = 0,
    xdg_toplevel_id: u32 = 0,
    move_seat: u32 = 0,
    move_serial: u32 = 0,
    resize_seat: u32 = 0,
    resize_serial: u32 = 0,
    resize_edge: u32 = 0,
    maximize_count: u32 = 0,
    unmaximize_count: u32 = 0,
    minimize_count: u32 = 0,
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
            if (global_name == 1) tracked.compositor_id = bound_id;
            if (global_name == 2) tracked.wm_base_id = bound_id;
            if (global_name == 3) tracked.fractional_mgr_id = bound_id;
            if (global_name == 5) tracked.seat_id = bound_id;
            if (global_name == 6) tracked.cursor_shape_mgr_id = bound_id;
            if (global_name == 7) tracked.text_input_mgr_id = bound_id;
        } else if (sender == tracked.compositor_id and opcode == 0 and payload.len >= 4) {
            tracked.surface_id = std.mem.readInt(u32, payload[0..4], .little);
        } else if (sender == tracked.seat_id and opcode == 0 and payload.len >= 4) {
            tracked.pointer_id = std.mem.readInt(u32, payload[0..4], .little);
        } else if (sender == tracked.seat_id and opcode == 1 and payload.len >= 4) {
            tracked.keyboard_id = std.mem.readInt(u32, payload[0..4], .little);
        } else if (sender == tracked.text_input_mgr_id and opcode == 1 and payload.len >= 4) {
            tracked.text_input_id = std.mem.readInt(u32, payload[0..4], .little);
        } else if (sender == tracked.text_input_id and opcode == 1) {
            tracked.text_input_enabled = true;
        } else if (sender == tracked.text_input_id and opcode == 2) {
            tracked.text_input_disabled = true;
        } else if (sender == tracked.text_input_id and opcode == 5 and payload.len >= 8) {
            tracked.text_input_hint = std.mem.readInt(u32, payload[0..4], .little);
            tracked.text_input_purpose = std.mem.readInt(u32, payload[4..8], .little);
        } else if (sender == tracked.text_input_id and opcode == 6 and payload.len >= 16) {
            tracked.text_input_rect_x = std.mem.readInt(i32, payload[0..4], .little);
            tracked.text_input_rect_y = std.mem.readInt(i32, payload[4..8], .little);
            tracked.text_input_rect_w = std.mem.readInt(i32, payload[8..12], .little);
            tracked.text_input_rect_h = std.mem.readInt(i32, payload[12..16], .little);
        } else if (sender == tracked.text_input_id and opcode == 7) {
            tracked.text_input_commits += 1;
        } else if (sender == tracked.cursor_shape_mgr_id and opcode == 1 and payload.len >= 4) {
            tracked.cursor_shape_device_id = std.mem.readInt(
                u32,
                payload[0..4],
                .little,
            );
        } else if (sender == tracked.cursor_shape_device_id and opcode == 1 and payload.len >= 8) {
            tracked.cursor_shape_serial = std.mem.readInt(
                u32,
                payload[0..4],
                .little,
            );
            tracked.cursor_shape_value = std.mem.readInt(
                u32,
                payload[4..8],
                .little,
            );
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
        } else if (sender == tracked.xdg_toplevel_id and opcode == 5 and payload.len >= 8) {
            tracked.move_seat = std.mem.readInt(u32, payload[0..4], .little);
            tracked.move_serial = std.mem.readInt(u32, payload[4..8], .little);
        } else if (sender == tracked.xdg_toplevel_id and opcode == 6 and payload.len >= 12) {
            tracked.resize_seat = std.mem.readInt(u32, payload[0..4], .little);
            tracked.resize_serial = std.mem.readInt(u32, payload[4..8], .little);
            tracked.resize_edge = std.mem.readInt(u32, payload[8..12], .little);
        } else if (sender == tracked.xdg_toplevel_id and opcode == 9) {
            tracked.maximize_count += 1;
        } else if (sender == tracked.xdg_toplevel_id and opcode == 10) {
            tracked.unmaximize_count += 1;
        } else if (sender == tracked.xdg_toplevel_id and opcode == 13) {
            tracked.minimize_count += 1;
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

fn sendStringEvent(
    fd: i32,
    object_id: u32,
    opcode: u16,
    text: []const u8,
) !void {
    var page_buf: [256]u8 = @splat(0);
    var fba = std.heap.FixedBufferAllocator.init(&page_buf);
    const allocator = fba.allocator();

    var msg: std.ArrayList(u8) = .empty;
    defer msg.deinit(allocator);
    const str_padded = std.mem.alignForward(usize, text.len + 1, 4);
    const total_len: u16 = @intCast(8 + 4 + str_padded);
    try appendHeader(&msg, allocator, object_id, opcode, total_len);
    try appendString(&msg, allocator, text);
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
    states: []const u32,
) void {
    var words: [8]u32 = @splat(0);
    const array_bytes: u32 = @intCast(states.len * 4);
    const total_bytes: u16 = @intCast(20 + array_bytes);
    const header_val: u32 = (@as(u32, total_bytes) << 16) | 0;
    words[0] = std.mem.nativeToLittle(u32, toplevel_id);
    words[1] = std.mem.nativeToLittle(u32, header_val);
    words[2] = std.mem.nativeToLittle(u32, @bitCast(width));
    words[3] = std.mem.nativeToLittle(u32, @bitCast(height));
    words[4] = std.mem.nativeToLittle(u32, array_bytes);
    for (states, 0..) |state_val, idx|
        words[5 + idx] = std.mem.nativeToLittle(u32, state_val);
    writeAll(fd, std.mem.sliceAsBytes(words[0 .. 5 + states.len]));
}

fn sendEmptyEvent(fd: i32, object_id: u32, opcode: u16) void {
    const header_val: u32 = (@as(u32, 8) << 16) | opcode;
    const words: [2]u32 = .{
        std.mem.nativeToLittle(u32, object_id),
        std.mem.nativeToLittle(u32, header_val),
    };
    writeAll(fd, std.mem.asBytes(&words));
}

fn sendWordsEvent(
    fd: i32,
    object_id: u32,
    opcode: u16,
    args: []const u32,
) void {
    var words: [8]u32 = @splat(0);
    const total_bytes: u16 = @intCast(8 + args.len * 4);
    const header_val: u32 = (@as(u32, total_bytes) << 16) | opcode;
    words[0] = std.mem.nativeToLittle(u32, object_id);
    words[1] = std.mem.nativeToLittle(u32, header_val);
    for (args, 0..) |arg, idx|
        words[2 + idx] = std.mem.nativeToLittle(u32, arg);
    writeAll(fd, std.mem.sliceAsBytes(words[0 .. 2 + args.len]));
}

fn f64ToWlFixed(value: f64) u32 {
    const fixed: i32 = @intFromFloat(@round(value * 256.0));
    return @bitCast(fixed);
}

const ServerResult = struct {
    cursor_serial: std.atomic.Value(u32) = std.atomic.Value(u32).init(0),
    cursor_shape: std.atomic.Value(u32) = std.atomic.Value(u32).init(0),
    ime_hint: std.atomic.Value(u32) = std.atomic.Value(u32).init(0),
    ime_purpose: std.atomic.Value(u32) = std.atomic.Value(u32).init(0),
    ime_rect_x: std.atomic.Value(i32) = std.atomic.Value(i32).init(0),
    ime_rect_y: std.atomic.Value(i32) = std.atomic.Value(i32).init(0),
    ime_rect_w: std.atomic.Value(i32) = std.atomic.Value(i32).init(0),
    ime_rect_h: std.atomic.Value(i32) = std.atomic.Value(i32).init(0),
    ime_updated_x: std.atomic.Value(i32) = std.atomic.Value(i32).init(0),
    ime_disable_count: std.atomic.Value(u32) = std.atomic.Value(u32).init(0),
    move_seat_ok: std.atomic.Value(u32) = std.atomic.Value(u32).init(0),
    move_serial: std.atomic.Value(u32) = std.atomic.Value(u32).init(0),
    resize_seat_ok: std.atomic.Value(u32) = std.atomic.Value(u32).init(0),
    resize_serial: std.atomic.Value(u32) = std.atomic.Value(u32).init(0),
    resize_edge: std.atomic.Value(u32) = std.atomic.Value(u32).init(0),
    maximize_count: std.atomic.Value(u32) = std.atomic.Value(u32).init(0),
    unmaximize_count: std.atomic.Value(u32) = std.atomic.Value(u32).init(0),
    minimize_count: std.atomic.Value(u32) = std.atomic.Value(u32).init(0),
};

fn sendPreeditEvent(
    fd: i32,
    text_input_id: u32,
    text: []const u8,
    cursor_begin: i32,
    cursor_end: i32,
) !void {
    var page_buf: [256]u8 = @splat(0);
    var fba = std.heap.FixedBufferAllocator.init(&page_buf);
    const allocator = fba.allocator();

    var msg: std.ArrayList(u8) = .empty;
    defer msg.deinit(allocator);
    const str_padded = std.mem.alignForward(usize, text.len + 1, 4);
    const total_len: u16 = @intCast(8 + 4 + str_padded + 8);
    try appendHeader(&msg, allocator, text_input_id, 2, total_len);
    try appendString(&msg, allocator, text);
    try appendU32(&msg, allocator, @bitCast(cursor_begin));
    try appendU32(&msg, allocator, @bitCast(cursor_end));
    writeAll(fd, msg.items);
}

fn sendCommitStringEvent(
    fd: i32,
    text_input_id: u32,
    text: []const u8,
) !void {
    var page_buf: [256]u8 = @splat(0);
    var fba = std.heap.FixedBufferAllocator.init(&page_buf);
    const allocator = fba.allocator();

    var msg: std.ArrayList(u8) = .empty;
    defer msg.deinit(allocator);
    const str_padded = std.mem.alignForward(usize, text.len + 1, 4);
    const total_len: u16 = @intCast(8 + 4 + str_padded);
    try appendHeader(&msg, allocator, text_input_id, 3, total_len);
    try appendString(&msg, allocator, text);
    writeAll(fd, msg.items);
}

fn mockCompositorThread(server_fd: i32, result: *ServerResult) void {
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
    sendGlobal(server_fd, tracked.registry_id, 5, "wl_seat", 8) catch return;
    sendGlobal(
        server_fd,
        tracked.registry_id,
        6,
        "wp_cursor_shape_manager_v1",
        1,
    ) catch return;
    sendGlobal(
        server_fd,
        tracked.registry_id,
        7,
        "zwp_text_input_manager_v3",
        1,
    ) catch return;

    sendSimpleU32Event(server_fd, tracked.sync_id, 0, 0);
    sendSimpleU32Event(server_fd, 1, 1, tracked.sync_id);

    while (tracked.seat_id == 0 or
        tracked.cursor_shape_mgr_id == 0 or
        tracked.text_input_id == 0)
        if (!readAndParse(server_fd, &tracked)) return;

    // Advertise pointer + keyboard capabilities on wl_seat.
    sendSimpleU32Event(server_fd, tracked.seat_id, 0, 3);

    while (tracked.xdg_toplevel_id == 0 or
        tracked.fractional_scale_id == 0 or
        tracked.pointer_id == 0 or
        tracked.keyboard_id == 0)
        if (!readAndParse(server_fd, &tracked)) return;

    sendSimpleU32Event(server_fd, tracked.fractional_scale_id, 0, 180);
    sendToplevelConfigure(server_fd, tracked.xdg_toplevel_id, 800, 600, &.{});
    sendSimpleU32Event(server_fd, tracked.xdg_surface_id, 0, 100);

    while (!tracked.acked_configure)
        if (!readAndParse(server_fd, &tracked)) return;

    // Pointer enter -> fractional motion -> left press/release -> wheel -> leave.
    sendWordsEvent(server_fd, tracked.pointer_id, 0, &.{
        10,
        tracked.surface_id,
        f64ToWlFixed(12.5),
        f64ToWlFixed(34.25),
    });
    sendEmptyEvent(server_fd, tracked.pointer_id, 5);

    while (tracked.cursor_shape_serial == 0)
        if (!readAndParse(server_fd, &tracked)) return;
    result.cursor_serial.store(tracked.cursor_shape_serial, .release);
    result.cursor_shape.store(tracked.cursor_shape_value, .release);

    sendWordsEvent(server_fd, tracked.pointer_id, 2, &.{
        1,
        f64ToWlFixed(100.75),
        f64ToWlFixed(200.5),
    });
    sendEmptyEvent(server_fd, tracked.pointer_id, 5);

    sendWordsEvent(server_fd, tracked.pointer_id, 3, &.{ 11, 2, 0x110, 1 });
    sendEmptyEvent(server_fd, tracked.pointer_id, 5);

    sendWordsEvent(server_fd, tracked.pointer_id, 3, &.{ 12, 3, 0x110, 0 });
    sendEmptyEvent(server_fd, tracked.pointer_id, 5);

    // Discrete wheel notch (120 = 1.0 line down).
    sendSimpleU32Event(server_fd, tracked.pointer_id, 6, 0);
    sendWordsEvent(server_fd, tracked.pointer_id, 9, &.{ 0, 120 });
    sendWordsEvent(server_fd, tracked.pointer_id, 4, &.{
        4,
        0,
        f64ToWlFixed(15.0),
    });
    sendEmptyEvent(server_fd, tracked.pointer_id, 5);

    // Touchpad 2D pixel scroll coalesced in one frame.
    sendSimpleU32Event(server_fd, tracked.pointer_id, 6, 1);
    sendWordsEvent(server_fd, tracked.pointer_id, 4, &.{
        5,
        0,
        f64ToWlFixed(-8.5),
    });
    sendWordsEvent(server_fd, tracked.pointer_id, 4, &.{
        5,
        1,
        f64ToWlFixed(3.25),
    });
    sendEmptyEvent(server_fd, tracked.pointer_id, 5);

    sendWordsEvent(server_fd, tracked.pointer_id, 1, &.{
        13,
        tracked.surface_id,
    });
    sendEmptyEvent(server_fd, tracked.pointer_id, 5);

    while (tracked.move_serial == 0 or
        tracked.resize_serial == 0 or
        tracked.maximize_count == 0)
        if (!readAndParse(server_fd, &tracked)) return;

    result.move_seat_ok.store(
        if (tracked.move_seat == tracked.seat_id) 1 else 0,
        .release,
    );
    result.move_serial.store(tracked.move_serial, .release);
    result.resize_seat_ok.store(
        if (tracked.resize_seat == tracked.seat_id) 1 else 0,
        .release,
    );
    result.resize_serial.store(tracked.resize_serial, .release);
    result.resize_edge.store(tracked.resize_edge, .release);
    result.maximize_count.store(tracked.maximize_count, .release);

    // Keyboard repeat_info -> enter -> Shift mod -> KEY_A press -> repeat -> release -> leave.
    sendWordsEvent(server_fd, tracked.keyboard_id, 5, &.{ 100, 15 });
    sendWordsEvent(server_fd, tracked.keyboard_id, 1, &.{
        20,
        tracked.surface_id,
        0,
    });
    sendWordsEvent(server_fd, tracked.keyboard_id, 4, &.{ 21, 1, 0, 0, 0 });
    sendWordsEvent(server_fd, tracked.keyboard_id, 3, &.{ 22, 10, 30, 1 });

    var wait_ts: std.os.linux.timespec = .{
        .sec = 0,
        .nsec = 45 * std.time.ns_per_ms,
    };
    _ = std.os.linux.nanosleep(&wait_ts, null);

    sendWordsEvent(server_fd, tracked.keyboard_id, 3, &.{ 23, 55, 30, 0 });
    sendWordsEvent(server_fd, tracked.keyboard_id, 2, &.{
        24,
        tracked.surface_id,
    });

    // IME enter -> wait for enable/content_type/cursor_rect/commit -> preedit -> commit.
    sendSimpleU32Event(server_fd, tracked.text_input_id, 0, tracked.surface_id);
    while (!tracked.text_input_enabled or tracked.text_input_commits == 0)
        if (!readAndParse(server_fd, &tracked)) return;

    result.ime_hint.store(tracked.text_input_hint, .release);
    result.ime_purpose.store(tracked.text_input_purpose, .release);
    result.ime_rect_x.store(tracked.text_input_rect_x, .release);
    result.ime_rect_y.store(tracked.text_input_rect_y, .release);
    result.ime_rect_w.store(tracked.text_input_rect_w, .release);
    result.ime_rect_h.store(tracked.text_input_rect_h, .release);

    sendPreeditEvent(server_fd, tracked.text_input_id, "にほんご", 0, 12) catch return;
    sendSimpleU32Event(server_fd, tracked.text_input_id, 5, tracked.text_input_commits);

    sendCommitStringEvent(server_fd, tracked.text_input_id, "日本語") catch return;
    sendSimpleU32Event(server_fd, tracked.text_input_id, 5, tracked.text_input_commits);

    while (!tracked.text_input_disabled or tracked.text_input_commits < 3)
        if (!readAndParse(server_fd, &tracked)) return;

    result.ime_updated_x.store(tracked.text_input_rect_x, .release);
    result.ime_disable_count.store(
        if (tracked.text_input_disabled) 1 else 0,
        .release,
    );

    sendSimpleU32Event(server_fd, tracked.text_input_id, 1, tracked.surface_id);

    sendSimpleU32Event(server_fd, tracked.fractional_scale_id, 0, 240);
    sendToplevelConfigure(
        server_fd,
        tracked.xdg_toplevel_id,
        1000,
        700,
        &.{1},
    );
    sendSimpleU32Event(server_fd, tracked.xdg_surface_id, 0, 101);

    while (tracked.unmaximize_count == 0 or tracked.minimize_count == 0)
        if (!readAndParse(server_fd, &tracked)) return;

    result.unmaximize_count.store(tracked.unmaximize_count, .release);
    result.minimize_count.store(tracked.minimize_count, .release);

    sendToplevelConfigure(server_fd, tracked.xdg_toplevel_id, 1000, 700, &.{});
    sendSimpleU32Event(server_fd, tracked.xdg_surface_id, 0, 102);
    sendEmptyEvent(server_fd, tracked.xdg_toplevel_id, 1);

    // Closing before the client disconnects resets its connection mid-read.
    var connected = true;
    while (connected) connected = readAndParse(server_fd, &tracked);
}

test "wayland lifecycle over socketpair" {
    const probe = std.c.dlopen(
        "libwayland-client.so.0",
        .{ .LAZY = true },
    ) orelse return error.SkipZigTest;
    _ = std.c.dlclose(probe);

    var pair: [2]i32 = .{ -1, -1 };
    const sock_type: u32 = std.os.linux.SOCK.STREAM | std.os.linux.SOCK.CLOEXEC;
    const rc = std.os.linux.socketpair(std.os.linux.AF.UNIX, sock_type, 0, &pair);
    try std.testing.expectEqual(std.os.linux.E.SUCCESS, std.os.linux.errno(rc));

    var server_result: ServerResult = .{};
    const server_thread = try std.Thread.spawn(
        .{},
        mockCompositorThread,
        .{ pair[0], &server_result },
    );
    defer server_thread.join();

    var app = try App.initWithFd(std.testing.allocator, pair[1]);
    defer app.deinit();

    const win = try app.createWindow(.{
        .title = "kumiki-test",
        .app_id = "dev.kumiki.test",
        .width = 640,
        .height = 480,
    });
    win.beginTextInput(.{
        .purpose = .normal,
        .multiline = true,
        .completion = true,
        .auto_capitalization = .sentences,
    });
    win.setCursorRect(.{
        .x = 42.4,
        .y = 88.6,
        .width = 2.0,
        .height = 18.0,
    });
    const native = win.nativeHandle();
    switch (native) {
        .wayland => |wl| {
            try std.testing.expect(@intFromPtr(wl.display) != 0);
            try std.testing.expect(@intFromPtr(wl.surface) != 0);
        },
        .macos, .windows => unreachable,
    }

    win.requestFrame();

    var handler: TestHandler = .{
        .window = win,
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

    try std.testing.expectEqual(@as(usize, 1), handler.enter_count);
    try std.testing.expectEqual(@as(f64, 12.5), handler.enter_pos.x);
    try std.testing.expectEqual(@as(f64, 34.25), handler.enter_pos.y);

    try std.testing.expectEqual(@as(usize, 1), handler.move_count);
    try std.testing.expectEqual(@as(f64, 100.75), handler.last_move_pos.x);
    try std.testing.expectEqual(@as(f64, 200.5), handler.last_move_pos.y);

    try std.testing.expectEqual(@as(usize, 2), handler.button_count);
    try std.testing.expectEqual(
        PointerButton.left,
        handler.button_events[0].button,
    );
    try std.testing.expectEqual(
        ButtonState.pressed,
        handler.button_events[0].state,
    );
    try std.testing.expectEqual(
        ButtonState.released,
        handler.button_events[1].state,
    );

    try std.testing.expectEqual(@as(usize, 2), handler.wheel_count);
    try std.testing.expectEqual(WheelUnit.lines, handler.wheel_events[0].unit);
    try std.testing.expectEqual(@as(f64, 0.0), handler.wheel_events[0].delta_x);
    try std.testing.expectEqual(@as(f64, 1.0), handler.wheel_events[0].delta_y);
    try std.testing.expectEqual(WheelUnit.pixels, handler.wheel_events[1].unit);
    try std.testing.expectEqual(
        @as(f64, 3.25),
        handler.wheel_events[1].delta_x,
    );
    try std.testing.expectEqual(
        @as(f64, -8.5),
        handler.wheel_events[1].delta_y,
    );

    try std.testing.expectEqual(
        @as(u32, 10),
        server_result.cursor_serial.load(.acquire),
    );
    try std.testing.expectEqual(
        @as(u32, 1),
        server_result.cursor_shape.load(.acquire),
    );
    try std.testing.expectEqual(
        @as(u32, 0x205),
        server_result.ime_hint.load(.acquire),
    );
    try std.testing.expectEqual(
        @as(u32, 0),
        server_result.ime_purpose.load(.acquire),
    );
    try std.testing.expectEqual(
        @as(i32, 42),
        server_result.ime_rect_x.load(.acquire),
    );
    try std.testing.expectEqual(
        @as(i32, 89),
        server_result.ime_rect_y.load(.acquire),
    );
    try std.testing.expectEqual(
        @as(i32, 2),
        server_result.ime_rect_w.load(.acquire),
    );
    try std.testing.expectEqual(
        @as(i32, 18),
        server_result.ime_rect_h.load(.acquire),
    );
    try std.testing.expectEqual(
        @as(i32, 120),
        server_result.ime_updated_x.load(.acquire),
    );
    try std.testing.expectEqual(
        @as(u32, 1),
        server_result.ime_disable_count.load(.acquire),
    );

    try std.testing.expectEqual(@as(usize, 1), handler.leave_count);
    try std.testing.expectEqual(@as(usize, 1), handler.focus_gained);
    try std.testing.expectEqual(@as(usize, 1), handler.focus_lost);
    try std.testing.expect(handler.key_count >= 3);
    try std.testing.expect(handler.repeat_count >= 1);
    try std.testing.expectEqual(
        PhysicalKey.key_a,
        handler.key_events[0].physical,
    );
    try std.testing.expectEqual(
        KeyState.pressed,
        handler.key_events[0].state,
    );
    if (std.c.dlopen("libxkbcommon.so.0", .{ .LAZY = true })) |xkb_probe| {
        _ = std.c.dlclose(xkb_probe);
        try std.testing.expect(handler.key_events[0].modifiers.shift);
        try std.testing.expectEqual(
            LogicalKey{ .character = 'a' },
            handler.key_events[0].logical,
        );
        try std.testing.expect(handler.direct_commit_seen);
    }
    try std.testing.expect(handler.preedit_count >= 2);
    try std.testing.expectEqualStrings(
        "にほんご",
        handler.preedit_buf[0..handler.preedit_len],
    );
    try std.testing.expectEqual(
        @as(?PreeditCursor, .{
            .begin = 0,
            .end = 12,
        }),
        handler.preedit_cursor,
    );
    try std.testing.expect(handler.preedit_cleared);
    try std.testing.expect(handler.cleared_before_ime_commit);
    try std.testing.expect(handler.ime_commit_seen);
    try std.testing.expectEqualStrings(
        "日本語",
        handler.commit_buf[0..handler.commit_len],
    );
    try std.testing.expectEqual(@as(usize, 1), handler.frame_count);
    try std.testing.expectEqual(@as(usize, 1), handler.close_count);
    try std.testing.expect(handler.seen_maximized);
    try std.testing.expectEqual(@as(usize, 2), handler.maximized_change_count);
    try std.testing.expect(!handler.maximized_at_close);
    try std.testing.expectEqual(
        @as(u32, 1),
        server_result.move_seat_ok.load(.acquire),
    );
    try std.testing.expectEqual(
        @as(u32, 11),
        server_result.move_serial.load(.acquire),
    );
    try std.testing.expectEqual(
        @as(u32, 1),
        server_result.resize_seat_ok.load(.acquire),
    );
    try std.testing.expectEqual(
        @as(u32, 11),
        server_result.resize_serial.load(.acquire),
    );
    try std.testing.expectEqual(
        @as(u32, 10),
        server_result.resize_edge.load(.acquire),
    );
    try std.testing.expectEqual(
        @as(u32, 1),
        server_result.maximize_count.load(.acquire),
    );
    try std.testing.expectEqual(
        @as(u32, 1),
        server_result.unmaximize_count.load(.acquire),
    );
    try std.testing.expectEqual(
        @as(u32, 1),
        server_result.minimize_count.load(.acquire),
    );
    try std.testing.expect(!app.state.windows.contains(win.id));
}

const MultiTracked = struct {
    registry_id: u32 = 0,
    sync_id: u32 = 0,
    compositor_id: u32 = 0,
    wm_base_id: u32 = 0,
    fractional_mgr_id: u32 = 0,
    seat_id: u32 = 0,
    pointer_id: u32 = 0,
    keyboard_id: u32 = 0,
    text_input_mgr_id: u32 = 0,
    text_input_id: u32 = 0,
    surfaces: [2]u32 = .{ 0, 0 },
    surface_count: usize = 0,
    xdg_surfaces: [2]u32 = .{ 0, 0 },
    xdg_surface_count: usize = 0,
    xdg_toplevels: [2]u32 = .{ 0, 0 },
    xdg_toplevel_count: usize = 0,
    fractional_scales: [2]u32 = .{ 0, 0 },
    fractional_scale_count: usize = 0,
    acked_count: u32 = 0,
    text_input_enables: u32 = 0,
    destroyed_surfaces: u32 = 0,
};

fn parseMultiClientStream(bytes: []const u8, tracked: *MultiTracked) void {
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
            if (global_name == 1) tracked.compositor_id = bound_id;
            if (global_name == 2) tracked.wm_base_id = bound_id;
            if (global_name == 3) tracked.fractional_mgr_id = bound_id;
            if (global_name == 5) tracked.seat_id = bound_id;
            if (global_name == 7) tracked.text_input_mgr_id = bound_id;
        } else if (sender == tracked.compositor_id and opcode == 0 and payload.len >= 4) {
            if (tracked.surface_count < 2) {
                tracked.surfaces[tracked.surface_count] = std.mem.readInt(
                    u32,
                    payload[0..4],
                    .little,
                );
                tracked.surface_count += 1;
            }
        } else if (sender == tracked.seat_id and opcode == 0 and payload.len >= 4) {
            tracked.pointer_id = std.mem.readInt(u32, payload[0..4], .little);
        } else if (sender == tracked.seat_id and opcode == 1 and payload.len >= 4) {
            tracked.keyboard_id = std.mem.readInt(u32, payload[0..4], .little);
        } else if (sender == tracked.text_input_mgr_id and opcode == 1 and payload.len >= 4) {
            tracked.text_input_id = std.mem.readInt(u32, payload[0..4], .little);
        } else if (sender == tracked.text_input_id and opcode == 1) {
            tracked.text_input_enables += 1;
        } else if (sender == tracked.wm_base_id and opcode == 2 and payload.len >= 4) {
            if (tracked.xdg_surface_count < 2) {
                tracked.xdg_surfaces[tracked.xdg_surface_count] = std.mem.readInt(
                    u32,
                    payload[0..4],
                    .little,
                );
                tracked.xdg_surface_count += 1;
            }
        } else if (sender == tracked.fractional_mgr_id and opcode == 1 and payload.len >= 4) {
            if (tracked.fractional_scale_count < 2) {
                tracked.fractional_scales[tracked.fractional_scale_count] = std.mem.readInt(
                    u32,
                    payload[0..4],
                    .little,
                );
                tracked.fractional_scale_count += 1;
            }
        } else if (opcode == 1 and payload.len >= 4 and
            ((tracked.xdg_surfaces[0] != 0 and sender == tracked.xdg_surfaces[0]) or
                (tracked.xdg_surfaces[1] != 0 and sender == tracked.xdg_surfaces[1])))
        {
            if (tracked.xdg_toplevel_count < 2) {
                tracked.xdg_toplevels[tracked.xdg_toplevel_count] = std.mem.readInt(
                    u32,
                    payload[0..4],
                    .little,
                );
                tracked.xdg_toplevel_count += 1;
            }
        } else if (opcode == 4 and
            ((tracked.xdg_surfaces[0] != 0 and sender == tracked.xdg_surfaces[0]) or
                (tracked.xdg_surfaces[1] != 0 and sender == tracked.xdg_surfaces[1])))
        {
            tracked.acked_count += 1;
        } else if (opcode == 0 and
            ((tracked.surfaces[0] != 0 and sender == tracked.surfaces[0]) or
                (tracked.surfaces[1] != 0 and sender == tracked.surfaces[1])))
        {
            tracked.destroyed_surfaces += 1;
        }

        pos += msg_len;
    }
}

fn readAndParseMulti(fd: i32, tracked: *MultiTracked) bool {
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

    parseMultiClientStream(scratch[0..n], tracked);
    return true;
}

const MultiServerResult = struct {
    text_input_enables: std.atomic.Value(u32) = std.atomic.Value(u32).init(0),
    destroyed_surfaces: std.atomic.Value(u32) = std.atomic.Value(u32).init(0),
};

fn mockMultiWindowThread(server_fd: i32, result: *MultiServerResult) void {
    defer _ = std.os.linux.close(server_fd);
    var tracked: MultiTracked = .{};

    while (tracked.sync_id == 0)
        if (!readAndParseMulti(server_fd, &tracked)) return;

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
    sendGlobal(server_fd, tracked.registry_id, 5, "wl_seat", 8) catch return;
    sendGlobal(
        server_fd,
        tracked.registry_id,
        7,
        "zwp_text_input_manager_v3",
        1,
    ) catch return;

    sendSimpleU32Event(server_fd, tracked.sync_id, 0, 0);
    sendSimpleU32Event(server_fd, 1, 1, tracked.sync_id);

    while (tracked.seat_id == 0 or tracked.text_input_id == 0)
        if (!readAndParseMulti(server_fd, &tracked)) return;

    sendSimpleU32Event(server_fd, tracked.seat_id, 0, 3);

    while (tracked.xdg_toplevel_count < 1 or
        tracked.fractional_scale_count < 1 or
        tracked.pointer_id == 0 or
        tracked.keyboard_id == 0)
        if (!readAndParseMulti(server_fd, &tracked)) return;

    // Configure window 1 at 640x480 @ 1.0x.
    sendSimpleU32Event(server_fd, tracked.fractional_scales[0], 0, 120);
    sendToplevelConfigure(server_fd, tracked.xdg_toplevels[0], 640, 480, &.{});
    sendSimpleU32Event(server_fd, tracked.xdg_surfaces[0], 0, 200);

    // Wait for handler to create window 2 dynamically inside onEvent.
    while (tracked.xdg_toplevel_count < 2 or
        tracked.fractional_scale_count < 2 or
        tracked.acked_count < 1)
        if (!readAndParseMulti(server_fd, &tracked)) return;

    // Configure window 2 at 400x300 @ 2.0x.
    sendSimpleU32Event(server_fd, tracked.fractional_scales[1], 0, 240);
    sendToplevelConfigure(server_fd, tracked.xdg_toplevels[1], 400, 300, &.{});
    sendSimpleU32Event(server_fd, tracked.xdg_surfaces[1], 0, 201);

    while (tracked.acked_count < 2)
        if (!readAndParseMulti(server_fd, &tracked)) return;

    // Pointer switches directly from window 1 to window 2 without an explicit leave.
    sendWordsEvent(server_fd, tracked.pointer_id, 0, &.{
        10,
        tracked.surfaces[0],
        f64ToWlFixed(10.0),
        f64ToWlFixed(20.0),
    });
    sendEmptyEvent(server_fd, tracked.pointer_id, 5);
    sendWordsEvent(server_fd, tracked.pointer_id, 0, &.{
        12,
        tracked.surfaces[1],
        f64ToWlFixed(30.0),
        f64ToWlFixed(40.0),
    });
    sendEmptyEvent(server_fd, tracked.pointer_id, 5);

    // Keyboard enters window 1 (KEY_A), then switches directly to window 2 (KEY_B).
    sendWordsEvent(server_fd, tracked.keyboard_id, 5, &.{ 0, 0 });
    sendWordsEvent(server_fd, tracked.keyboard_id, 1, &.{
        20,
        tracked.surfaces[0],
        0,
    });
    sendWordsEvent(server_fd, tracked.keyboard_id, 3, &.{ 21, 1, 30, 1 });
    sendWordsEvent(server_fd, tracked.keyboard_id, 3, &.{ 22, 2, 30, 0 });
    sendWordsEvent(server_fd, tracked.keyboard_id, 1, &.{
        24,
        tracked.surfaces[1],
        0,
    });
    sendWordsEvent(server_fd, tracked.keyboard_id, 3, &.{ 25, 3, 48, 1 });
    sendWordsEvent(server_fd, tracked.keyboard_id, 3, &.{ 26, 4, 48, 0 });

    // IME enters window 1 (enabled), sends preedit, leaves, enters window 2 (disabled).
    sendSimpleU32Event(server_fd, tracked.text_input_id, 0, tracked.surfaces[0]);
    while (tracked.text_input_enables < 1)
        if (!readAndParseMulti(server_fd, &tracked)) return;

    sendPreeditEvent(server_fd, tracked.text_input_id, "あい", 0, 6) catch return;
    sendSimpleU32Event(server_fd, tracked.text_input_id, 5, 1);
    sendSimpleU32Event(server_fd, tracked.text_input_id, 1, tracked.surfaces[0]);
    sendSimpleU32Event(server_fd, tracked.text_input_id, 0, tracked.surfaces[1]);

    // Close window 1 while window 2 holds pointer & keyboard focus.
    sendEmptyEvent(server_fd, tracked.xdg_toplevels[0], 1);
    while (tracked.destroyed_surfaces < 1)
        if (!readAndParseMulti(server_fd, &tracked)) return;

    // Stale leaves for destroyed window 1 must not drop window 2's live focus.
    sendWordsEvent(server_fd, tracked.pointer_id, 1, &.{
        27,
        tracked.surfaces[0],
    });
    sendEmptyEvent(server_fd, tracked.pointer_id, 5);
    sendWordsEvent(server_fd, tracked.keyboard_id, 2, &.{
        28,
        tracked.surfaces[0],
    });
    sendWordsEvent(server_fd, tracked.keyboard_id, 3, &.{ 29, 5, 46, 1 });
    sendWordsEvent(server_fd, tracked.keyboard_id, 3, &.{ 30, 6, 46, 0 });

    // Close window 2 so zero windows remain open.
    sendEmptyEvent(server_fd, tracked.xdg_toplevels[1], 1);
    while (tracked.destroyed_surfaces < 2)
        if (!readAndParseMulti(server_fd, &tracked)) return;

    result.text_input_enables.store(tracked.text_input_enables, .release);
    result.destroyed_surfaces.store(tracked.destroyed_surfaces, .release);

    var connected = true;
    while (connected) connected = readAndParseMulti(server_fd, &tracked);
}

fn delayedWake(waker: Waker) void {
    var ts: std.os.linux.timespec = .{
        .sec = 0,
        .nsec = 15 * std.time.ns_per_ms,
    };
    _ = std.os.linux.nanosleep(&ts, null);
    waker.wake();
}

const MultiHandler = struct {
    win1: Window,
    win2: ?Window = null,
    waker: Waker,
    win1_closed: bool = false,
    win2_closed: bool = false,
    win1_events_after_close: usize = 0,
    win1_metrics: ?Metrics = null,
    win2_metrics: ?Metrics = null,
    win1_frames: usize = 0,
    win2_frames: usize = 0,
    win1_pointer_pos: Point = .{
        .x = 0.0,
        .y = 0.0,
    },
    win2_pointer_pos: Point = .{
        .x = 0.0,
        .y = 0.0,
    },
    win1_pointer_left: usize = 0,
    win2_pointer_left: usize = 0,
    win1_focus_gained: usize = 0,
    win1_focus_lost: usize = 0,
    win2_focus_gained: usize = 0,
    win2_focus_lost: usize = 0,
    win1_key_a: bool = false,
    win2_key_b: bool = false,
    win2_key_c_after_w1_close: bool = false,
    win1_commits: usize = 0,
    win2_commits: usize = 0,
    win1_preedits: usize = 0,
    win2_preedits: usize = 0,
    distinct_surfaces: bool = false,
    wake_with_zero_windows: bool = false,

    fn isWin2(self: *const MultiHandler, win: Window) bool {
        return if (self.win2) |w2| win.eql(w2) else false;
    }

    pub fn onEvent(self: *MultiHandler, app: *App, event: Event) void {
        if (event.window()) |win| {
            if (self.win1_closed and win.eql(self.win1)) {
                self.win1_events_after_close += 1;
                return;
            }
        }

        switch (event) {
            .metrics_changed => |changed| {
                if (changed.window.eql(self.win1)) {
                    self.win1_metrics = changed.metrics;
                    if (self.win2 == null) {
                        const second = app.createWindow(.{
                            .title = "win-2",
                            .app_id = "dev.kumiki.test",
                            .width = 400,
                            .height = 300,
                        }) catch return;
                        self.win2 = second;
                        second.requestFrame();

                        const h1 = self.win1.nativeHandle();
                        const h2 = second.nativeHandle();
                        self.distinct_surfaces = switch (h1) {
                            .wayland => |w1| switch (h2) {
                                .wayland => |w2| w1.surface != w2.surface,
                                .macos, .windows => false,
                            },
                            .macos, .windows => false,
                        };
                    }
                } else if (self.isWin2(changed.window)) {
                    self.win2_metrics = changed.metrics;
                }
            },
            .frame => |win| {
                if (win.eql(self.win1))
                    self.win1_frames += 1
                else if (self.isWin2(win))
                    self.win2_frames += 1;
            },
            .pointer_entered => |ev| {
                if (ev.window.eql(self.win1))
                    self.win1_pointer_pos = ev.position
                else if (self.isWin2(ev.window))
                    self.win2_pointer_pos = ev.position;
            },
            .pointer_left => |win| {
                if (win.eql(self.win1))
                    self.win1_pointer_left += 1
                else if (self.isWin2(win))
                    self.win2_pointer_left += 1;
            },
            .focus_changed => |changed| {
                if (changed.window.eql(self.win1)) {
                    if (changed.focused)
                        self.win1_focus_gained += 1
                    else
                        self.win1_focus_lost += 1;
                } else if (self.isWin2(changed.window)) {
                    if (changed.focused)
                        self.win2_focus_gained += 1
                    else
                        self.win2_focus_lost += 1;
                }
            },
            .key => |ev| {
                if (ev.state != .pressed) return;
                if (ev.window.eql(self.win1) and ev.physical == .key_a)
                    self.win1_key_a = true
                else if (self.isWin2(ev.window) and ev.physical == .key_b)
                    self.win2_key_b = true
                else if (self.isWin2(ev.window) and
                    ev.physical == .key_c and
                    self.win1_closed)
                    self.win2_key_c_after_w1_close = true;
            },
            .text_committed => |ev| {
                if (ev.window.eql(self.win1))
                    self.win1_commits += 1
                else if (self.isWin2(ev.window))
                    self.win2_commits += 1;
            },
            .text_preedit => |ev| {
                if (ev.window.eql(self.win1))
                    self.win1_preedits += 1
                else if (self.isWin2(ev.window))
                    self.win2_preedits += 1;
            },
            .close_requested => |win| {
                if (win.eql(self.win1)) {
                    self.win1_closed = true;
                    win.close();
                } else if (self.isWin2(win)) {
                    self.win2_closed = true;
                    win.close();
                    const thread = std.Thread.spawn(
                        .{},
                        delayedWake,
                        .{self.waker},
                    ) catch return;
                    thread.detach();
                }
            },
            .wake => {
                if (self.win1_closed and self.win2_closed) {
                    self.wake_with_zero_windows = true;
                    app.quit();
                }
            },
            .maximized_changed,
            .monitor_added,
            .monitor_removed,
            .pointer_button,
            .pointer_moved,
            .pointer_relative,
            .pointer_wheel,
            .quit_requested,
            => {},
        }
    }
};

test "multi-window routing, dynamic creation/closing, and zero-window run" {
    const probe = std.c.dlopen(
        "libwayland-client.so.0",
        .{ .LAZY = true },
    ) orelse return error.SkipZigTest;
    _ = std.c.dlclose(probe);

    var pair: [2]i32 = .{ -1, -1 };
    const sock_type: u32 = std.os.linux.SOCK.STREAM | std.os.linux.SOCK.CLOEXEC;
    const rc = std.os.linux.socketpair(std.os.linux.AF.UNIX, sock_type, 0, &pair);
    try std.testing.expectEqual(std.os.linux.E.SUCCESS, std.os.linux.errno(rc));

    var server_result: MultiServerResult = .{};
    const server_thread = try std.Thread.spawn(
        .{},
        mockMultiWindowThread,
        .{ pair[0], &server_result },
    );
    defer server_thread.join();

    var app = try App.initWithFd(std.testing.allocator, pair[1]);
    defer app.deinit();

    const win1 = try app.createWindow(.{
        .title = "win-1",
        .app_id = "dev.kumiki.test",
        .width = 640,
        .height = 480,
    });
    win1.beginTextInput(.{ .purpose = .normal });
    win1.requestFrame();

    var handler: MultiHandler = .{
        .win1 = win1,
        .waker = app.waker(),
    };
    try app.run(&handler);

    const win2 = handler.win2 orelse return error.TestUnexpectedResult;
    try std.testing.expect(!win1.eql(win2));
    try std.testing.expect(handler.distinct_surfaces);

    const m1 = handler.win1_metrics orelse return error.TestUnexpectedResult;
    const m2 = handler.win2_metrics orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(u32, 640), m1.pixel_size.width);
    try std.testing.expectEqual(@as(f64, 1.0), m1.scale);
    try std.testing.expectEqual(@as(u32, 800), m2.pixel_size.width);
    try std.testing.expectEqual(@as(f64, 2.0), m2.scale);

    try std.testing.expectEqual(@as(usize, 1), handler.win1_frames);
    try std.testing.expectEqual(@as(usize, 1), handler.win2_frames);
    try std.testing.expectEqual(@as(f64, 10.0), handler.win1_pointer_pos.x);
    try std.testing.expectEqual(@as(f64, 30.0), handler.win2_pointer_pos.x);
    try std.testing.expectEqual(@as(usize, 1), handler.win1_pointer_left);
    try std.testing.expectEqual(@as(usize, 0), handler.win2_pointer_left);

    try std.testing.expectEqual(@as(usize, 1), handler.win1_focus_gained);
    try std.testing.expectEqual(@as(usize, 1), handler.win1_focus_lost);
    try std.testing.expectEqual(@as(usize, 1), handler.win2_focus_gained);
    try std.testing.expectEqual(@as(usize, 0), handler.win2_focus_lost);
    try std.testing.expect(handler.win1_key_a);
    try std.testing.expect(handler.win2_key_b);
    try std.testing.expect(handler.win2_key_c_after_w1_close);

    if (std.c.dlopen("libxkbcommon.so.0", .{ .LAZY = true })) |xkb_probe| {
        _ = std.c.dlclose(xkb_probe);
        try std.testing.expect(handler.win1_commits >= 1);
    }
    try std.testing.expectEqual(@as(usize, 0), handler.win2_commits);
    try std.testing.expect(handler.win1_preedits >= 2);
    try std.testing.expectEqual(@as(usize, 0), handler.win2_preedits);
    try std.testing.expectEqual(
        @as(u32, 1),
        server_result.text_input_enables.load(.acquire),
    );
    try std.testing.expectEqual(
        @as(u32, 2),
        server_result.destroyed_surfaces.load(.acquire),
    );

    try std.testing.expectEqual(@as(usize, 0), handler.win1_events_after_close);
    try std.testing.expect(handler.wake_with_zero_windows);
    try std.testing.expect(!app.state.windows.contains(win1.id));
    try std.testing.expect(!app.state.windows.contains(win2.id));
}

// Global names the pointer mocks advertise.
const global_compositor: u32 = 1;
const global_wm_base: u32 = 2;
const global_seat: u32 = 5;
const global_cursor_shape: u32 = 6;
const global_output: u32 = 8;
const global_relative_pointer: u32 = 9;
const global_pointer_constraints: u32 = 10;
const global_panel: u32 = 90;

// Follows what a client asks of the mock compositor; keeps a partial
// message until the rest of it arrives.
const PointerMock = struct {
    fd: i32,
    buffer: [8192]u8 = undefined,
    len: usize = 0,
    registry_id: u32 = 0,
    sync_id: u32 = 0,
    sync_count: u32 = 0,
    compositor_id: u32 = 0,
    wm_base_id: u32 = 0,
    seat_id: u32 = 0,
    output_id: u32 = 0,
    cursor_shape_mgr_id: u32 = 0,
    cursor_shape_device_id: u32 = 0,
    cursor_shape_sets: u32 = 0,
    relative_mgr_id: u32 = 0,
    constraints_id: u32 = 0,
    surface_id: u32 = 0,
    surface_destroyed: bool = false,
    xdg_surface_id: u32 = 0,
    toplevel_id: u32 = 0,
    pointer_id: u32 = 0,
    acked_configure: bool = false,
    frame_callback_id: u32 = 0,
    frame_requests: u32 = 0,
    relative_id: u32 = 0,
    relative_destroyed: bool = false,
    locked_id: u32 = 0,
    lock_args: [4]u32 = @splat(0),
    locked_destroyed: bool = false,
    hidden_cursor_serial: u32 = 0,
    panel_mgr_id: u32 = 0,
    panel_id: u32 = 0,
    panel_surface: u32 = 0,
    panel_destroyed_first: bool = false,

    // Reads what the client sent; false once it is gone or silent too long.
    fn pump(self: *PointerMock) bool {
        var fds: [1]std.posix.pollfd = .{
            .{
                .fd = self.fd,
                .events = std.posix.POLL.IN,
                .revents = 0,
            },
        };
        const count = std.posix.poll(&fds, 2000) catch return false;
        if (count == 0) return false;

        const free_space = self.buffer[self.len..];
        const n = std.posix.read(self.fd, free_space) catch return false;
        if (n == 0) return false;
        self.len += n;

        const bytes = self.buffer[0..self.len];
        var pos: usize = 0;
        while (pos + 8 <= bytes.len) {
            const sender = word(bytes[pos..], 0);
            const header = word(bytes[pos..], 1);
            const msg_len: usize = header >> 16;
            const opcode: u16 = @truncate(header);
            if (msg_len < 8 or pos + msg_len > bytes.len) break;

            self.parse(sender, opcode, bytes[pos + 8 .. pos + msg_len]);
            pos += msg_len;
        }
        std.mem.copyForwards(u8, bytes[0 .. bytes.len - pos], bytes[pos..]);
        self.len -= pos;

        return true;
    }

    fn word(payload: []const u8, index: usize) u32 {
        return std.mem.readInt(u32, payload[index * 4 ..][0..4], .little);
    }

    fn parse(
        self: *PointerMock,
        sender: u32,
        opcode: u16,
        payload: []const u8,
    ) void {
        if (sender == 1 and opcode == 1) {
            self.registry_id = word(payload, 0);
        } else if (sender == 1 and opcode == 0) {
            self.sync_id = word(payload, 0);
            self.sync_count += 1;
        } else if (sender == self.registry_id and opcode == 0) {
            self.bound(word(payload, 0), word(payload, payload.len / 4 - 1));
        } else if (sender == self.compositor_id and opcode == 0) {
            self.surface_id = word(payload, 0);
        } else if (sender == self.wm_base_id and opcode == 2) {
            self.xdg_surface_id = word(payload, 0);
        } else if (sender == self.xdg_surface_id and opcode == 1) {
            self.toplevel_id = word(payload, 0);
        } else if (sender == self.xdg_surface_id and opcode == 4) {
            self.acked_configure = true;
        } else if (sender == self.seat_id and opcode == 0) {
            self.pointer_id = word(payload, 0);
        } else if (sender == self.surface_id and opcode == 0) {
            self.surface_destroyed = true;
        } else if (sender == self.surface_id and opcode == 3) {
            self.frame_callback_id = word(payload, 0);
            self.frame_requests += 1;
        } else if (sender == self.cursor_shape_mgr_id and opcode == 1) {
            self.cursor_shape_device_id = word(payload, 0);
        } else if (sender == self.cursor_shape_device_id and opcode == 1) {
            self.cursor_shape_sets += 1;
        } else if (sender == self.pointer_id and opcode == 0) {
            const hides = word(payload, 1) == 0;
            if (hides) self.hidden_cursor_serial = word(payload, 0);
        } else if (sender == self.relative_mgr_id and opcode == 1) {
            self.relative_id = word(payload, 0);
        } else if (sender == self.constraints_id and opcode == 1) {
            self.locked_id = word(payload, 0);
            for (&self.lock_args, 1..) |*arg, index|
                arg.* = word(payload, index);
        } else if (sender != 0 and sender == self.panel_mgr_id and opcode == 0) {
            self.panel_id = word(payload, 0);
            self.panel_surface = word(payload, 1);
        } else if (sender != 0 and sender == self.panel_id and opcode == 0) {
            self.panel_destroyed_first = !self.surface_destroyed;
        } else if (sender != 0 and sender == self.relative_id and opcode == 0) {
            self.relative_destroyed = true;
        } else if (sender != 0 and sender == self.locked_id and opcode == 0) {
            self.locked_destroyed = true;
        }
    }

    fn bound(self: *PointerMock, global_name: u32, id: u32) void {
        switch (global_name) {
            global_compositor => self.compositor_id = id,
            global_wm_base => self.wm_base_id = id,
            global_seat => self.seat_id = id,
            global_cursor_shape => self.cursor_shape_mgr_id = id,
            global_output => self.output_id = id,
            global_relative_pointer => self.relative_mgr_id = id,
            global_pointer_constraints => self.constraints_id = id,
            global_panel => self.panel_mgr_id = id,
            else => {},
        }
    }

    fn waitFor(
        self: *PointerMock,
        comptime done: fn (*const PointerMock) bool,
    ) bool {
        while (!done(self)) if (!self.pump()) return false;

        return true;
    }

    fn advertise(
        self: *const PointerMock,
        name: u32,
        interface: []const u8,
        version: u32,
    ) !void {
        try sendGlobal(self.fd, self.registry_id, name, interface, version);
    }

    fn answerSync(self: *const PointerMock) void {
        sendSimpleU32Event(self.fd, self.sync_id, 0, 0);
        sendSimpleU32Event(self.fd, 1, 1, self.sync_id);
    }

    fn answerFrame(self: *const PointerMock) void {
        sendSimpleU32Event(self.fd, self.frame_callback_id, 0, 0);
        sendSimpleU32Event(self.fd, 1, 1, self.frame_callback_id);
    }

    fn move(self: *const PointerMock, time_ms: u32, x: f64, y: f64) void {
        sendWordsEvent(self.fd, self.pointer_id, 2, &.{
            time_ms,
            f64ToWlFixed(x),
            f64ToWlFixed(y),
        });
        sendEmptyEvent(self.fd, self.pointer_id, 5);
    }

    // Configures the toplevel and waits until the client acknowledges it.
    fn showWindow(self: *PointerMock) bool {
        if (!self.waitFor(hasSeat)) return false;
        sendSimpleU32Event(self.fd, self.seat_id, 0, seat_pointer_capability);
        if (!self.waitFor(hasWindowAndPointer)) return false;

        sendToplevelConfigure(self.fd, self.toplevel_id, 800, 600, &.{});
        sendSimpleU32Event(self.fd, self.xdg_surface_id, 0, 100);

        return self.waitFor(hasAcked);
    }
};

const seat_pointer_capability: u32 = 1;

fn hasRegistryAndSync(mock: *const PointerMock) bool {
    return mock.registry_id != 0 and mock.sync_count >= 1;
}

fn hasSecondSync(mock: *const PointerMock) bool {
    return mock.sync_count >= 2;
}

fn hasSeat(mock: *const PointerMock) bool {
    return mock.seat_id != 0;
}

fn hasWindowAndPointer(mock: *const PointerMock) bool {
    return mock.toplevel_id != 0 and mock.pointer_id != 0;
}

fn hasAcked(mock: *const PointerMock) bool {
    return mock.acked_configure;
}

fn hasFrameRequest(mock: *const PointerMock) bool {
    return mock.frame_requests >= 1;
}

fn hasRelativeAndLock(mock: *const PointerMock) bool {
    return mock.relative_id != 0 and mock.locked_id != 0;
}

fn hasHiddenCursor(mock: *const PointerMock) bool {
    return mock.hidden_cursor_serial != 0;
}

fn hasReleasedRelative(mock: *const PointerMock) bool {
    return mock.relative_destroyed and mock.locked_destroyed;
}

fn hasDestroyedSurface(mock: *const PointerMock) bool {
    return mock.surface_destroyed;
}

fn sleepMs(ms: u64) void {
    var ts: std.os.linux.timespec = .{
        .sec = 0,
        .nsec = @intCast(ms * std.time.ns_per_ms),
    };
    _ = std.os.linux.nanosleep(&ts, null);
}

// Refresh of the mock output, slow enough that a test can tell a wait for
// it from the 60 Hz fallback.
const mock_refresh_mhz: u32 = 20_000;

fn mockThrottleThread(server_fd: i32) void {
    defer _ = std.os.linux.close(server_fd);
    var mock: PointerMock = .{ .fd = server_fd };

    if (!mock.waitFor(hasRegistryAndSync)) return;
    mock.advertise(global_compositor, "wl_compositor", 6) catch return;
    mock.advertise(global_wm_base, "xdg_wm_base", 5) catch return;
    mock.advertise(global_seat, "wl_seat", 8) catch return;
    mock.advertise(global_output, "wl_output", 4) catch return;
    mock.answerSync();

    // A bound output makes the client wait one more round trip for its modes.
    if (!mock.waitFor(hasSecondSync)) return;
    sendWordsEvent(server_fd, mock.output_id, 1, &.{
        1,
        800,
        600,
        mock_refresh_mhz,
    });
    mock.answerSync();

    if (!mock.showWindow()) return;
    sendSimpleU32Event(server_fd, mock.surface_id, 0, mock.output_id);
    if (!mock.waitFor(hasFrameRequest)) return;

    // 20 moves right after entering: all held until one refresh has passed.
    sendWordsEvent(server_fd, mock.pointer_id, 0, &.{
        10,
        mock.surface_id,
        f64ToWlFixed(1.0),
        f64ToWlFixed(1.0),
    });
    sendEmptyEvent(server_fd, mock.pointer_id, 5);
    for (1..21) |x| mock.move(@intCast(1000 + x), @floatFromInt(x), 50.0);
    sleepMs(120);

    // After a quiet refresh the first move goes at once; the rest wait for
    // the button, which must not overtake them.
    for (101..106) |x| mock.move(@intCast(2000 + x), @floatFromInt(x), 60.0);
    sendWordsEvent(server_fd, mock.pointer_id, 3, &.{
        11,
        2200,
        protocol.evdev_btn_left,
        1,
    });
    sendEmptyEvent(server_fd, mock.pointer_id, 5);
    sleepMs(20);

    // Within the refresh, moves wait for the frame the handler asked for
    // and arrive just before it.
    for (201..204) |x| mock.move(@intCast(3000 + x), @floatFromInt(x), 70.0);
    mock.answerFrame();
    sleepMs(20);

    sendEmptyEvent(server_fd, mock.toplevel_id, 1);
    while (mock.pump()) {}
}

const Delivery = struct {
    kind: enum {
        button,
        entered,
        frame,
        moved,
    },
    x: f64 = 0.0,
    sample_count: usize = 0,
    at_ns: i128,
};

fn testNowNs() i128 {
    var ts: std.c.timespec = .{
        .sec = 0,
        .nsec = 0,
    };
    _ = std.c.clock_gettime(.MONOTONIC, &ts);

    return @as(i128, ts.sec) * std.time.ns_per_s + ts.nsec;
}

const ThrottleHandler = struct {
    window: Window,
    deliveries: [16]Delivery = undefined,
    count: usize = 0,
    frames: usize = 0,
    samples_end_at_position: bool = true,
    samples_in_order: bool = true,

    fn record(self: *ThrottleHandler, delivery: Delivery) void {
        if (self.count == self.deliveries.len) return;
        self.deliveries[self.count] = delivery;
        self.count += 1;
    }

    fn check(self: *ThrottleHandler, moved: root.PointerEvent) void {
        const samples = moved.samples;
        if (samples.len == 0) return;
        if (!samples[samples.len - 1].position.eql(moved.position))
            self.samples_end_at_position = false;
        for (samples[1..], samples[0 .. samples.len - 1]) |later, earlier| {
            if (later.time_us <= earlier.time_us) self.samples_in_order = false;
        }
    }

    pub fn onEvent(self: *ThrottleHandler, app: *App, event: Event) void {
        switch (event) {
            .frame => {
                self.frames += 1;
                self.record(.{
                    .kind = .frame,
                    .at_ns = testNowNs(),
                });
                if (self.frames > 1) return;
                self.window.requestFrame();
            },
            .pointer_entered => |entered| self.record(.{
                .kind = .entered,
                .x = entered.position.x,
                .at_ns = testNowNs(),
            }),
            .pointer_moved => |moved| {
                self.check(moved);
                self.record(.{
                    .kind = .moved,
                    .x = moved.position.x,
                    .sample_count = moved.samples.len,
                    .at_ns = testNowNs(),
                });
            },
            .pointer_button => |pressed| self.record(.{
                .kind = .button,
                .x = pressed.position.x,
                .at_ns = testNowNs(),
            }),
            .close_requested => |win| {
                win.close();
                app.quit();
            },
            else => {},
        }
    }
};

fn expectDelivery(
    actual: Delivery,
    kind: @FieldType(Delivery, "kind"),
    x: f64,
    sample_count: usize,
) !void {
    try std.testing.expectEqual(kind, actual.kind);
    try std.testing.expectEqual(x, actual.x);
    try std.testing.expectEqual(sample_count, actual.sample_count);
}

test "pointer moves are held to the output refresh and flushed in order" {
    const probe = std.c.dlopen(
        "libwayland-client.so.0",
        .{ .LAZY = true },
    ) orelse return error.SkipZigTest;
    _ = std.c.dlclose(probe);

    var pair: [2]i32 = .{ -1, -1 };
    const sock_type: u32 = std.os.linux.SOCK.STREAM | std.os.linux.SOCK.CLOEXEC;
    const rc = std.os.linux.socketpair(
        std.os.linux.AF.UNIX,
        sock_type,
        0,
        &pair,
    );
    try std.testing.expectEqual(std.os.linux.E.SUCCESS, std.os.linux.errno(rc));

    const server_thread = try std.Thread.spawn(
        .{},
        mockThrottleThread,
        .{pair[0]},
    );
    defer server_thread.join();

    var app = try App.initWithFd(std.testing.allocator, pair[1]);
    defer app.deinit();

    const win = try app.createWindow(.{
        .title = "throttle",
        .app_id = "dev.kumiki.test",
        .width = 800,
        .height = 600,
    });
    win.setPointerHistory(true);
    win.setRelativePointer(.on);
    try std.testing.expect(app.state.relative_pointer == null);
    win.setRelativePointer(.off);
    win.requestFrame();

    var handler: ThrottleHandler = .{ .window = win };
    try app.run(&handler);

    const got = handler.deliveries[0..handler.count];
    try std.testing.expectEqual(@as(usize, 8), got.len);
    try expectDelivery(got[0], .frame, 0.0, 0);
    try expectDelivery(got[1], .entered, 1.0, 0);
    try expectDelivery(got[2], .moved, 20.0, 20);
    try expectDelivery(got[3], .moved, 101.0, 1);
    try expectDelivery(got[4], .moved, 105.0, 4);
    try expectDelivery(got[5], .button, 105.0, 0);
    try expectDelivery(got[6], .moved, 203.0, 3);
    try expectDelivery(got[7], .frame, 0.0, 0);

    // Held for the 20 Hz output's 50 ms, not the 60 Hz fallback's 17 ms.
    const held_ns = got[2].at_ns - got[1].at_ns;
    try std.testing.expect(held_ns >= 45 * std.time.ns_per_ms);
    try std.testing.expect(handler.samples_end_at_position);
    try std.testing.expect(handler.samples_in_order);
}

fn mockRelativeThread(server_fd: i32, result: *PointerMock) void {
    defer _ = std.os.linux.close(server_fd);
    var mock: PointerMock = .{ .fd = server_fd };
    defer result.* = mock;

    if (!mock.waitFor(hasRegistryAndSync)) return;
    mock.advertise(global_compositor, "wl_compositor", 6) catch return;
    mock.advertise(global_wm_base, "xdg_wm_base", 5) catch return;
    mock.advertise(global_seat, "wl_seat", 8) catch return;
    mock.advertise(
        global_cursor_shape,
        "wp_cursor_shape_manager_v1",
        1,
    ) catch return;
    mock.advertise(
        global_relative_pointer,
        "zwp_relative_pointer_manager_v1",
        1,
    ) catch return;
    mock.advertise(
        global_pointer_constraints,
        "zwp_pointer_constraints_v1",
        1,
    ) catch return;
    mock.answerSync();

    if (!mock.showWindow()) return;
    if (!mock.waitFor(hasFrameRequest)) return;

    sendWordsEvent(server_fd, mock.pointer_id, 0, &.{
        30,
        mock.surface_id,
        f64ToWlFixed(5.0),
        f64ToWlFixed(5.0),
    });
    sendEmptyEvent(server_fd, mock.pointer_id, 5);

    // Entering makes the handler lock the pointer.
    if (!mock.waitFor(hasRelativeAndLock)) return;
    sendEmptyEvent(server_fd, mock.locked_id, 0);
    if (!mock.waitFor(hasHiddenCursor)) return;

    sendWordsEvent(server_fd, mock.relative_id, 0, &.{
        1,
        5,
        f64ToWlFixed(1.5),
        f64ToWlFixed(-2.25),
        f64ToWlFixed(3.0),
        f64ToWlFixed(-4.5),
    });

    // The first relative motion makes the handler turn it off again.
    if (!mock.waitFor(hasReleasedRelative)) return;
    sendEmptyEvent(server_fd, mock.toplevel_id, 1);
    _ = mock.waitFor(hasDestroyedSurface);
}

const RelativeHandler = struct {
    window: Window,
    motions: usize = 0,
    motion: ?root.RelativeMotion = null,

    pub fn onEvent(self: *RelativeHandler, app: *App, event: Event) void {
        switch (event) {
            .pointer_entered => self.window.setRelativePointer(.locked),
            .pointer_relative => |motion| {
                self.motions += 1;
                self.motion = motion;
                self.window.setRelativePointer(.off);
            },
            .close_requested => |win| {
                win.close();
                app.quit();
            },
            else => {},
        }
    }
};

test "relative pointer locks, reports motion, and releases" {
    const probe = std.c.dlopen(
        "libwayland-client.so.0",
        .{ .LAZY = true },
    ) orelse return error.SkipZigTest;
    _ = std.c.dlclose(probe);

    var pair: [2]i32 = .{ -1, -1 };
    const sock_type: u32 = std.os.linux.SOCK.STREAM | std.os.linux.SOCK.CLOEXEC;
    const rc = std.os.linux.socketpair(
        std.os.linux.AF.UNIX,
        sock_type,
        0,
        &pair,
    );
    try std.testing.expectEqual(std.os.linux.E.SUCCESS, std.os.linux.errno(rc));

    var server: PointerMock = .{ .fd = -1 };
    const server_thread = try std.Thread.spawn(.{}, mockRelativeThread, .{
        pair[0],
        &server,
    });

    var app = try App.initWithFd(std.testing.allocator, pair[1]);
    defer app.deinit();

    const win = try app.createWindow(.{
        .title = "relative",
        .app_id = "dev.kumiki.test",
        .width = 800,
        .height = 600,
    });
    win.requestFrame();

    var handler: RelativeHandler = .{ .window = win };
    try app.run(&handler);
    server_thread.join();

    try std.testing.expectEqual(@as(usize, 1), handler.motions);
    const motion = handler.motion orelse return error.TestUnexpectedResult;
    try std.testing.expect(motion.window.eql(win));
    try std.testing.expectEqual(@as(f64, 1.5), motion.delta.x);
    try std.testing.expectEqual(@as(f64, -2.25), motion.delta.y);
    try std.testing.expectEqual(@as(f64, 3.0), motion.unaccelerated.x);
    try std.testing.expectEqual(@as(f64, -4.5), motion.unaccelerated.y);
    try std.testing.expectEqual((@as(u64, 1) << 32) | 5, motion.time_us);

    // lock_pointer(surface, pointer, no region, persistent lifetime).
    try std.testing.expectEqual(server.surface_id, server.lock_args[0]);
    try std.testing.expectEqual(server.pointer_id, server.lock_args[1]);
    try std.testing.expectEqual(@as(u32, 0), server.lock_args[2]);
    try std.testing.expectEqual(@as(u32, 2), server.lock_args[3]);

    // Hidden with the enter serial while locked, shown again on release.
    try std.testing.expectEqual(@as(u32, 30), server.hidden_cursor_serial);
    try std.testing.expectEqual(@as(u32, 2), server.cursor_shape_sets);
    try std.testing.expect(server.relative_destroyed);
    try std.testing.expect(server.locked_destroyed);
}

const panel_requests = [_]protocol.WlMessage{
    protocol.msg("get_panel", "no", &.{ null, null }),
};
const panel_shell: protocol.WlInterface = protocol.iface(
    "test_panel_shell",
    1,
    &panel_requests,
    &.{},
);
const panel_object_requests = [_]protocol.WlMessage{
    protocol.msg("destroy", "", &.{}),
};
const panel_object_events = [_]protocol.WlMessage{
    protocol.msg("configure", "uu", &.{ null, null }),
    protocol.msg("closed", "", &.{}),
};
const panel_object: protocol.WlInterface = protocol.iface(
    "test_panel",
    1,
    &panel_object_requests,
    &panel_object_events,
);

// A kind of window that only this test knows.
const Panel = struct {
    app: *App,
    surface: root.wayland.Surface = undefined,
    shell: ?*protocol.WlProxy = null,
    object: ?*protocol.WlProxy = null,
    destroyed: usize = 0,

    fn role(self: *Panel) root.wayland.Role {
        return .{
            .context = self,
            .attach = attach,
            .destroy = destroy,
        };
    }

    fn attach(context: *anyopaque, surface: root.wayland.Surface) root.Error!void {
        const self: *Panel = @ptrCast(@alignCast(context));
        const connection = self.app.connection();
        self.surface = surface;
        self.shell = try self.app.bindGlobal(&panel_shell, 1);

        var args: [2]protocol.WlArgument = .{
            .{ .new_id = 0 },
            .{ .object = @ptrCast(surface.proxy()) },
        };
        self.object = try connection.marshalConstructor(
            self.shell.?,
            0,
            &panel_object,
            &args,
        );
        try connection.addDispatcher(self.object.?, onPanelEvent, self);
    }

    fn destroy(context: *anyopaque) void {
        const self: *Panel = @ptrCast(@alignCast(context));
        const connection = self.app.connection();
        if (self.object) |object| connection.marshalDestroy(object, 0);
        if (self.shell) |shell| connection.proxyDestroy(shell);
        self.destroyed += 1;
    }
};

fn onPanelEvent(
    impl: ?*const anyopaque,
    _: ?*anyopaque,
    opcode: u32,
    _: *const protocol.WlMessage,
    args: [*]const protocol.WlArgument,
) callconv(.c) c_int {
    const self: *Panel = @ptrCast(@alignCast(@constCast(impl.?)));
    if (opcode == 0)
        self.surface.configure(args[0].uint, args[1].uint)
    else
        self.surface.requestClose();

    return 0;
}

fn hasPanel(mock: *const PointerMock) bool {
    return mock.panel_id != 0;
}

fn mockPanelThread(server_fd: i32, result: *PointerMock) void {
    defer _ = std.os.linux.close(server_fd);
    var mock: PointerMock = .{ .fd = server_fd };
    defer result.* = mock;

    if (!mock.waitFor(hasRegistryAndSync)) return;
    mock.advertise(global_compositor, "wl_compositor", 6) catch return;
    mock.advertise(global_wm_base, "xdg_wm_base", 5) catch return;
    mock.advertise(global_panel, "test_panel_shell", 3) catch return;
    mock.answerSync();

    if (!mock.waitFor(hasPanel)) return;
    sendWordsEvent(server_fd, mock.panel_id, 0, &.{ 1200, 0 });
    if (!mock.waitFor(hasFrameRequest)) return;

    sendEmptyEvent(server_fd, mock.panel_id, 1);
    _ = mock.waitFor(hasDestroyedSurface);
}

const PanelHandler = struct {
    metrics: ?Metrics = null,
    frames: usize = 0,

    pub fn onEvent(self: *PanelHandler, app: *App, event: Event) void {
        switch (event) {
            .metrics_changed => |changed| self.metrics = changed.metrics,
            .frame => |win| {
                self.frames += 1;
                // None of these applies to a window of another kind.
                win.maximize();
                win.minimize();
            },
            .close_requested => |win| {
                win.close();
                app.quit();
            },
            else => {},
        }
    }
};

test "a role from outside gets a size, frames, and the close request" {
    const probe = std.c.dlopen(
        "libwayland-client.so.0",
        .{ .LAZY = true },
    ) orelse return error.SkipZigTest;
    _ = std.c.dlclose(probe);

    var pair: [2]i32 = .{ -1, -1 };
    const sock_type: u32 = std.os.linux.SOCK.STREAM | std.os.linux.SOCK.CLOEXEC;
    const rc = std.os.linux.socketpair(
        std.os.linux.AF.UNIX,
        sock_type,
        0,
        &pair,
    );
    try std.testing.expectEqual(std.os.linux.E.SUCCESS, std.os.linux.errno(rc));

    var server: PointerMock = .{ .fd = -1 };
    const server_thread = try std.Thread.spawn(.{}, mockPanelThread, .{
        pair[0],
        &server,
    });

    var app = try App.initWithFd(std.testing.allocator, pair[1]);
    defer app.deinit();

    var panel: Panel = .{ .app = &app };
    const win = try app.createSurface(0, 40, panel.role());
    win.requestFrame();

    var handler: PanelHandler = .{};
    try app.run(&handler);
    server_thread.join();

    const metrics = handler.metrics orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(f64, 1200.0), metrics.logical_size.width);
    try std.testing.expectEqual(@as(f64, 40.0), metrics.logical_size.height);
    try std.testing.expectEqual(@as(usize, 1), handler.frames);
    try std.testing.expectEqual(@as(usize, 1), panel.destroyed);
    try std.testing.expectEqual(server.surface_id, server.panel_surface);
    try std.testing.expectEqual(@as(u32, 0), server.toplevel_id);
    try std.testing.expect(server.panel_destroyed_first);
}

test "a role whose global is missing is destroyed once" {
    const probe = std.c.dlopen(
        "libwayland-client.so.0",
        .{ .LAZY = true },
    ) orelse return error.SkipZigTest;
    _ = std.c.dlclose(probe);

    var pair: [2]i32 = .{ -1, -1 };
    const sock_type: u32 = std.os.linux.SOCK.STREAM | std.os.linux.SOCK.CLOEXEC;
    const rc = std.os.linux.socketpair(
        std.os.linux.AF.UNIX,
        sock_type,
        0,
        &pair,
    );
    try std.testing.expectEqual(std.os.linux.E.SUCCESS, std.os.linux.errno(rc));

    const server_thread = try std.Thread.spawn(.{}, mockBareThread, .{pair[0]});

    var app = try App.initWithFd(std.testing.allocator, pair[1]);
    defer server_thread.join();
    defer app.deinit();

    var panel: Panel = .{ .app = &app };
    try std.testing.expectError(
        error.MissingGlobal,
        app.createSurface(0, 40, panel.role()),
    );
    try std.testing.expectEqual(@as(usize, 1), panel.destroyed);
}

fn mockBareThread(server_fd: i32) void {
    defer _ = std.os.linux.close(server_fd);
    var mock: PointerMock = .{ .fd = server_fd };

    if (!mock.waitFor(hasRegistryAndSync)) return;
    mock.advertise(global_compositor, "wl_compositor", 6) catch return;
    mock.advertise(global_wm_base, "xdg_wm_base", 5) catch return;
    mock.answerSync();
    _ = mock.waitFor(hasDestroyedSurface);
}

test "monitors are reported as they come and go" {
    const probe = std.c.dlopen(
        "libwayland-client.so.0",
        .{ .LAZY = true },
    ) orelse return error.SkipZigTest;
    _ = std.c.dlclose(probe);

    var pair: [2]i32 = .{ -1, -1 };
    const sock_type: u32 = std.os.linux.SOCK.STREAM | std.os.linux.SOCK.CLOEXEC;
    const rc = std.os.linux.socketpair(
        std.os.linux.AF.UNIX,
        sock_type,
        0,
        &pair,
    );
    try std.testing.expectEqual(std.os.linux.E.SUCCESS, std.os.linux.errno(rc));

    const server_thread = try std.Thread.spawn(.{}, mockMonitorThread, .{pair[0]});

    var app = try App.initWithFd(std.testing.allocator, pair[1]);
    defer server_thread.join();
    defer app.deinit();

    const monitor: Monitor = @fromBackingInt(global_output);
    try std.testing.expect(app.output(monitor) != null);
    try std.testing.expectEqualStrings("DP-1", app.monitorName(monitor).?);

    _ = try app.createWindow(.{
        .title = "kumiki-test",
        .app_id = "dev.kumiki.test",
        .width = 640,
        .height = 480,
    });
    var handler: MonitorHandler = .{};
    try app.run(&handler);

    try std.testing.expectEqual(monitor, handler.added);
    try std.testing.expectEqual(monitor, handler.removed);
    try std.testing.expectEqual(null, app.output(monitor));
    try std.testing.expectEqual(null, app.monitorName(monitor));
}

const MonitorHandler = struct {
    added: ?Monitor = null,
    removed: ?Monitor = null,

    pub fn onEvent(self: *MonitorHandler, app: *App, event: Event) void {
        switch (event) {
            .monitor_added => |monitor| self.added = monitor,
            .monitor_removed => |monitor| {
                self.removed = monitor;
                app.quit();
            },
            else => {},
        }
    }
};

fn hasToplevel(mock: *const PointerMock) bool {
    return mock.toplevel_id != 0;
}

fn mockMonitorThread(server_fd: i32) void {
    defer _ = std.os.linux.close(server_fd);
    var mock: PointerMock = .{ .fd = server_fd };

    if (!mock.waitFor(hasRegistryAndSync)) return;
    mock.advertise(global_compositor, "wl_compositor", 6) catch return;
    mock.advertise(global_wm_base, "xdg_wm_base", 5) catch return;
    mock.advertise(global_output, "wl_output", 4) catch return;
    mock.answerSync();

    if (!mock.waitFor(hasSecondSync)) return;
    sendStringEvent(server_fd, mock.output_id, 4, "DP-1") catch return;
    sendEmptyEvent(server_fd, mock.output_id, 2);
    mock.answerSync();

    // The window shows that the app has started and holds the monitor.
    if (!mock.waitFor(hasToplevel)) return;
    sendSimpleU32Event(server_fd, mock.registry_id, 1, global_output);
    _ = mock.waitFor(hasDestroyedSurface);
}
