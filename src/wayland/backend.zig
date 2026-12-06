const builtin = @import("builtin");
const std = @import("std");

const cursor_mod = @import("cursor.zig");
const FallbackCursor = cursor_mod.FallbackCursor;
const protocol = @import("protocol.zig");
const Client = protocol.Client;
const WlArgument = protocol.WlArgument;
const WlDisplay = protocol.WlDisplay;
const WlMessage = protocol.WlMessage;
const WlProxy = protocol.WlProxy;
const slot_map = @import("../slot_map.zig");
const SlotMap = slot_map.SlotMap;
const types = @import("../types.zig");
const ButtonState = types.ButtonState;
const Error = types.Error;
const Event = types.Event;
const KeyState = types.KeyState;
const LogicalKey = types.LogicalKey;
const Metrics = types.Metrics;
const Modifiers = types.Modifiers;
const NativeHandle = types.NativeHandle;
const PhysicalKey = types.PhysicalKey;
const Point = types.Point;
const PointerButton = types.PointerButton;
const PointerSample = types.PointerSample;
const PreeditCursor = types.PreeditCursor;
const Rect = types.Rect;
const RelativePointer = types.RelativePointer;
const ResizeEdge = types.ResizeEdge;
const TextInputConfig = types.TextInputConfig;
const WheelUnit = types.WheelUnit;
const WindowConfig = types.WindowConfig;
const WindowId = types.WindowId;
const waker_mod = @import("../waker.zig");
const WakePipe = waker_mod.WakePipe;
const Waker = waker_mod.Waker;
const xkb_mod = @import("xkb.zig");
const Xkb = xkb_mod.Xkb;

const OutputEntry = struct {
    state: *State,
    global_name: u32,
    proxy: *WlProxy,
    scale: u32 = 1,
    refresh_mhz: u32 = 0,
};

// Used until the compositor reports the refresh rate of the window's output.
const default_refresh_mhz: u32 = 60_000;

// Holds pointer moves back to one delivery per display refresh, since only
// the latest position before a frame is ever drawn.
const MoveThrottle = struct {
    position: Point = .{
        .x = 0.0,
        .y = 0.0,
    },
    held: bool = false,
    last_delivery_ns: i128 = std.math.minInt(i64),
    keep_history: bool = false,
    samples: std.ArrayList(PointerSample) = .empty,
};

const WindowEntry = struct {
    state: *State,
    id: WindowId,
    surface: *WlProxy,
    xdg_surface: *WlProxy,
    xdg_toplevel: *WlProxy,
    viewport: ?*WlProxy = null,
    fractional_scale: ?*WlProxy = null,
    decoration: ?*WlProxy = null,
    frame_callback: ?*WlProxy = null,
    entered_outputs: std.ArrayList(*WlProxy) = .empty,
    logical_width: u32,
    logical_height: u32,
    pending_width: u32 = 0,
    pending_height: u32 = 0,
    pending_maximized: bool = false,
    maximized: bool = false,
    scale_120: ?u32 = null,
    preferred_int_scale: ?u32 = null,
    metrics: Metrics,
    configured: bool = false,
    emitted_initial_metrics: bool = false,
    frame_requested: bool = false,
    text_input_enabled: bool = false,
    text_input_config: TextInputConfig = .{},
    cursor_rect: ?Rect = null,
    moves: MoveThrottle = .{},
    relative_mode: RelativePointer = .off,
    locked_pointer: ?*WlProxy = null,
    pointer_locked: bool = false,

    fn refreshIntervalNs(self: *const WindowEntry) i128 {
        var fastest_mhz: u32 = 0;
        for (self.entered_outputs.items) |output_proxy| {
            for (self.state.outputs.items) |output| {
                if (output.proxy == output_proxy)
                    fastest_mhz = @max(fastest_mhz, output.refresh_mhz);
            }
        }
        const refresh_mhz: i128 = if (fastest_mhz > 0)
            fastest_mhz
        else
            default_refresh_mhz;

        return @divTrunc(std.time.ns_per_s * 1000, refresh_mhz);
    }

    fn moveDeadlineNs(self: *const WindowEntry) ?i128 {
        if (!self.moves.held) return null;

        return self.moves.last_delivery_ns + self.refreshIntervalNs();
    }

    // Hands the held move over as an event that owns its samples.
    fn takeMove(self: *WindowEntry, now_ns: i128) ?Event {
        if (!self.moves.held) return null;
        self.moves.held = false;
        self.moves.last_delivery_ns = now_ns;

        const allocator = self.state.allocator;
        var samples: []const PointerSample = &.{};
        if (self.moves.samples.items.len > 0) {
            samples = self.moves.samples.toOwnedSlice(allocator) catch fail: {
                self.moves.samples.clearRetainingCapacity();
                self.state.allocation_failed = true;
                break :fail &.{};
            };
        }

        return .{
            .pointer_moved = .{
                .window = self.id,
                .position = self.moves.position,
                .samples = samples,
            },
        };
    }

    fn maxOutputScale(self: *const WindowEntry) u32 {
        var max_scale: u32 = 1;
        for (self.entered_outputs.items) |output_proxy| {
            for (self.state.outputs.items) |output| {
                if (output.proxy == output_proxy and output.scale > max_scale)
                    max_scale = output.scale;
            }
        }

        return max_scale;
    }

    fn effectiveIntScale(self: *const WindowEntry) u32 {
        return @max(self.preferred_int_scale orelse self.maxOutputScale(), 1);
    }

    fn recalculateMetrics(self: *const WindowEntry) Metrics {
        if (self.scale_120) |numerator| {
            if (self.viewport != null) {
                return Metrics.computeFractional120(
                    self.logical_width,
                    self.logical_height,
                    numerator,
                );
            }
        }

        const factor: f64 = @floatFromInt(self.effectiveIntScale());
        return Metrics.compute(.{
            .width = @floatFromInt(self.logical_width),
            .height = @floatFromInt(self.logical_height),
        }, factor);
    }

    fn applySurfaceScaleState(self: *WindowEntry) void {
        const client = &self.state.client;
        const surface_version = client.proxyGetVersion(self.surface);

        if (self.scale_120 != null and self.viewport != null) {
            // Wayland fractional-scale-v1 requires buffer_scale to remain 1.
            if (surface_version >= 3) {
                var scale_args: [1]WlArgument = .{.{ .int = 1 }};
                client.marshal(
                    self.surface,
                    protocol.wl_surface_set_buffer_scale,
                    &scale_args,
                );
            }
            var dst_args: [2]WlArgument = .{
                .{ .int = @intCast(self.logical_width) },
                .{ .int = @intCast(self.logical_height) },
            };
            client.marshal(
                self.viewport.?,
                protocol.viewport_set_destination,
                &dst_args,
            );
            return;
        }

        if (self.viewport) |viewport| {
            var unset_args: [2]WlArgument = .{
                .{ .int = -1 },
                .{ .int = -1 },
            };
            client.marshal(
                viewport,
                protocol.viewport_set_destination,
                &unset_args,
            );
        }

        if (surface_version >= 3) {
            var scale_args: [1]WlArgument = .{
                .{ .int = @intCast(self.effectiveIntScale()) },
            };
            client.marshal(
                self.surface,
                protocol.wl_surface_set_buffer_scale,
                &scale_args,
            );
        }
    }

    fn notifyScaleMayHaveChanged(self: *WindowEntry) void {
        const next = self.recalculateMetrics();
        const changed = !self.metrics.eql(next);
        self.metrics = next;

        if (!self.configured or !changed) return;

        self.applySurfaceScaleState();
        self.state.enqueueEvent(.{
            .metrics_changed = .{
                .window = self.id,
                .metrics = next,
            },
        });
    }

    fn destroyResources(self: *WindowEntry, allocator: std.mem.Allocator) void {
        const client = &self.state.client;

        if (self.frame_callback) |callback| {
            client.proxyDestroy(callback);
            self.frame_callback = null;
        }
        if (self.locked_pointer) |locked| {
            client.marshalDestroy(locked, protocol.locked_pointer_destroy);
            self.locked_pointer = null;
        }
        // Role and extension objects must be destroyed before wl_surface.
        if (self.decoration) |decoration| {
            client.marshalDestroy(
                decoration,
                protocol.toplevel_decoration_destroy,
            );
        }
        client.marshalDestroy(self.xdg_toplevel, protocol.xdg_toplevel_destroy);
        client.marshalDestroy(self.xdg_surface, protocol.xdg_surface_destroy);
        if (self.fractional_scale) |fractional| {
            client.marshalDestroy(
                fractional,
                protocol.fractional_scale_destroy,
            );
        }
        if (self.viewport) |viewport|
            client.marshalDestroy(viewport, protocol.viewport_destroy);
        client.marshalDestroy(self.surface, protocol.wl_surface_destroy);

        self.entered_outputs.deinit(allocator);
        self.moves.samples.deinit(allocator);
    }
};

const PendingWheel = struct {
    has_pixel: bool = false,
    pixel_dx: f64 = 0.0,
    pixel_dy: f64 = 0.0,
    has_v120: bool = false,
    v120_dx: i32 = 0,
    v120_dy: i32 = 0,
    source: ?u32 = null,

    fn reset(self: *PendingWheel) void {
        self.* = .{};
    }

    fn hasData(self: *const PendingWheel) bool {
        return self.has_pixel or self.has_v120;
    }
};

const PendingTextInput = struct {
    has_preedit: bool = false,
    preedit_text: []u8 = &.{},
    preedit_cursor_begin: i32 = 0,
    preedit_cursor_end: i32 = 0,
    has_commit: bool = false,
    commit_text: []u8 = &.{},

    fn reset(self: *PendingTextInput, allocator: std.mem.Allocator) void {
        if (self.preedit_text.len > 0) allocator.free(self.preedit_text);
        if (self.commit_text.len > 0) allocator.free(self.commit_text);
        self.* = .{};
    }

    fn setPreedit(
        self: *PendingTextInput,
        allocator: std.mem.Allocator,
        text: []const u8,
        cursor_begin: i32,
        cursor_end: i32,
    ) Error!void {
        const copy: []u8 = if (text.len > 0)
            try allocator.dupe(u8, text)
        else
            &.{};
        if (self.preedit_text.len > 0) allocator.free(self.preedit_text);
        self.preedit_text = copy;
        self.preedit_cursor_begin = cursor_begin;
        self.preedit_cursor_end = cursor_end;
        self.has_preedit = true;
    }

    fn setCommit(
        self: *PendingTextInput,
        allocator: std.mem.Allocator,
        text: []const u8,
    ) Error!void {
        const copy: []u8 = if (text.len > 0)
            try allocator.dupe(u8, text)
        else
            &.{};
        if (self.commit_text.len > 0) allocator.free(self.commit_text);
        self.commit_text = copy;
        self.has_commit = true;
    }
};

const RepeatState = struct {
    window: WindowId,
    evdev_code: u32,
    physical: PhysicalKey,
    next_fire_ns: i128,
    interval_ns: i128,
};

fn monotonicNowNs() i128 {
    // libc's clock reads the vDSO; Zig's own falls back to a syscall when
    // libc is linked.
    var ts: std.c.timespec = .{
        .sec = 0,
        .nsec = 0,
    };
    _ = std.c.clock_gettime(.MONOTONIC, &ts);

    return @as(i128, ts.sec) * std.time.ns_per_s + ts.nsec;
}

const State = struct {
    allocator: std.mem.Allocator,
    client: Client,
    display: *WlDisplay,
    wake_pipe: WakePipe,

    registry: *WlProxy,
    compositor: ?*WlProxy = null,
    shm: ?*WlProxy = null,
    wm_base: ?*WlProxy = null,
    fractional_manager: ?*WlProxy = null,
    viewporter: ?*WlProxy = null,
    decoration_manager: ?*WlProxy = null,
    cursor_shape_manager: ?*WlProxy = null,
    cursor_shape_device: ?*WlProxy = null,
    text_input_manager: ?*WlProxy = null,
    text_input_mgr_name: u32 = 0,
    text_input: ?*WlProxy = null,
    relative_pointer_manager: ?*WlProxy = null,
    relative_pointer: ?*WlProxy = null,
    pointer_constraints: ?*WlProxy = null,
    fallback_cursor: ?FallbackCursor = null,
    fallback_cursor_tried: bool = false,
    seat: ?*WlProxy = null,
    seat_global_name: u32 = 0,
    pointer: ?*WlProxy = null,
    keyboard: ?*WlProxy = null,
    xkb: ?Xkb = null,

    pointer_window: ?WindowId = null,
    pointer_enter_serial: ?u32 = null,
    pointer_position: Point = .{
        .x = 0.0,
        .y = 0.0,
    },
    last_input_serial: ?u32 = null,
    last_input_window: ?WindowId = null,
    pending_wheel: PendingWheel = .{},

    keyboard_window: ?WindowId = null,
    modifiers: Modifiers = .{},
    repeat_rate: i32 = 25,
    repeat_delay_ms: i32 = 600,
    active_repeat: ?RepeatState = null,

    text_input_window: ?WindowId = null,
    text_input_has_preedit: bool = false,
    pending_text_input: PendingTextInput = .{},

    outputs: std.ArrayList(*OutputEntry) = .empty,
    windows: SlotMap(*WindowEntry) = .{},
    pending_events: std.ArrayList(Event) = .empty,
    allocation_failed: bool = false,
    should_quit: bool = false,

    fn freeEventMemory(self: *State, event: Event) void {
        switch (event) {
            .pointer_moved => |ev| {
                if (ev.samples.len > 0) self.allocator.free(ev.samples);
            },
            .text_committed => |ev| {
                if (ev.text.len > 0) self.allocator.free(ev.text);
            },
            .text_preedit => |ev| {
                if (ev.text.len > 0) self.allocator.free(ev.text);
            },
            else => {},
        }
    }

    fn clearPendingEvents(self: *State) void {
        for (self.pending_events.items) |event| self.freeEventMemory(event);
        self.pending_events.clearRetainingCapacity();
    }

    fn enqueueEvent(self: *State, event: Event) void {
        self.pending_events.append(self.allocator, event) catch {
            self.freeEventMemory(event);
            self.allocation_failed = true;
        };
    }

    fn clearActivePreedit(self: *State, win_id: WindowId) void {
        if (!self.text_input_has_preedit) return;
        self.text_input_has_preedit = false;
        self.enqueueEvent(.{
            .text_preedit = .{
                .window = win_id,
                .text = "",
                .cursor = null,
            },
        });
    }

    fn enqueueDirectText(self: *State, win_id: WindowId, evdev_code: u32) void {
        const entry_ptr = self.windows.get(win_id) orelse return;
        if (!entry_ptr.*.text_input_enabled) return;
        if (self.text_input_has_preedit) return;
        if (self.modifiers.ctrl or self.modifiers.alt or self.modifiers.super)
            return;

        const xkb = &(self.xkb orelse return);
        var utf8_buf: [64]u8 = @splat(0);
        const text = xkb.translateText(evdev_code, &utf8_buf);
        if (text.len == 0) return;

        const owned = self.allocator.dupe(u8, text) catch {
            self.allocation_failed = true;
            return;
        };
        self.enqueueEvent(.{
            .text_committed = .{
                .window = win_id,
                .text = owned,
            },
        });
    }

    fn nextDeadlineNs(self: *const State) ?i128 {
        var deadline: ?i128 = if (self.active_repeat) |repeat|
            repeat.next_fire_ns
        else
            null;
        for (self.windows.slots.items) |slot| {
            const entry = slot.value orelse continue;
            const due = entry.moveDeadlineNs() orelse continue;
            deadline = if (deadline) |earlier| @min(earlier, due) else due;
        }

        return deadline;
    }

    fn nextTimeoutMs(self: *const State) i32 {
        const deadline = self.nextDeadlineNs() orelse return -1;
        const remaining_ns = deadline - monotonicNowNs();
        if (remaining_ns <= 0) return 0;

        const remaining_ms = @divFloor(
            remaining_ns + std.time.ns_per_ms - 1,
            std.time.ns_per_ms,
        );
        if (remaining_ms > std.math.maxInt(i32)) return std.math.maxInt(i32);

        return @intCast(remaining_ms);
    }

    fn fireDueMoves(self: *State) void {
        const now = monotonicNowNs();
        for (self.windows.slots.items) |slot| {
            const entry = slot.value orelse continue;
            const deadline = entry.moveDeadlineNs() orelse continue;
            if (now < deadline) continue;

            const moved = entry.takeMove(now) orelse continue;
            self.enqueueEvent(moved);
        }
    }

    fn pointerEntry(self: *const State) ?*WindowEntry {
        const win_id = self.pointer_window orelse return null;
        const entry_ptr = self.windows.get(win_id) orelse return null;

        return entry_ptr.*;
    }

    fn notePointerMove(
        self: *State,
        entry: *WindowEntry,
        sample: PointerSample,
    ) void {
        const moves = &entry.moves;
        moves.position = sample.position;
        moves.held = true;
        if (moves.keep_history) {
            moves.samples.append(self.allocator, sample) catch {
                self.allocation_failed = true;
            };
        }

        const now = monotonicNowNs();
        const interval = entry.refreshIntervalNs();
        if (now - moves.last_delivery_ns < interval) return;

        const moved = entry.takeMove(now) orelse return;
        self.enqueueEvent(moved);
    }

    // Puts a held move ahead of the next pointer or key event, so that the
    // handler knows where the pointer was when it happened.
    fn flushPointerMove(self: *State) void {
        const entry = self.pointerEntry() orelse return;
        const moved = entry.takeMove(monotonicNowNs()) orelse return;
        self.enqueueEvent(moved);
    }

    fn fireDueRepeats(self: *State) void {
        const repeat = &(self.active_repeat orelse return);
        const now = monotonicNowNs();
        if (now < repeat.next_fire_ns) return;

        self.flushPointerMove();
        const logical: LogicalKey = if (self.xkb) |*xkb|
            xkb.translateLogical(repeat.evdev_code)
        else
            .{ .named = .unidentified };

        self.enqueueEvent(.{
            .key = .{
                .window = repeat.window,
                .physical = repeat.physical,
                .logical = logical,
                .state = .repeated,
                .modifiers = self.modifiers,
                .raw_scancode = repeat.evdev_code,
            },
        });
        self.enqueueDirectText(repeat.window, repeat.evdev_code);

        repeat.next_fire_ns += repeat.interval_ns;
        if (repeat.next_fire_ns < now)
            repeat.next_fire_ns = now + repeat.interval_ns;
    }

    fn findWindowBySurface(self: *const State, surface: *WlProxy) ?WindowId {
        for (self.windows.slots.items) |slot| {
            if (slot.value) |entry|
                if (entry.surface == surface) return entry.id;
        }

        return null;
    }

    fn flushPendingWheel(self: *State) void {
        if (!self.pending_wheel.hasData()) return;
        defer self.pending_wheel.reset();

        self.flushPointerMove();
        const win_id = self.pointer_window orelse return;
        const use_lines = self.pending_wheel.has_v120 and
            (self.pending_wheel.source == null or
                self.pending_wheel.source == protocol.pointer_axis_source_wheel or
                self.pending_wheel.source == protocol.pointer_axis_source_tilt);

        const unit: WheelUnit = if (use_lines) .lines else .pixels;
        const delta_x: f64 = if (use_lines)
            @as(f64, @floatFromInt(self.pending_wheel.v120_dx)) / 120.0
        else
            self.pending_wheel.pixel_dx;
        const delta_y: f64 = if (use_lines)
            @as(f64, @floatFromInt(self.pending_wheel.v120_dy)) / 120.0
        else
            self.pending_wheel.pixel_dy;

        self.enqueueEvent(.{
            .pointer_wheel = .{
                .window = win_id,
                .position = self.pointer_position,
                .delta_x = delta_x,
                .delta_y = delta_y,
                .unit = unit,
            },
        });
    }
};

pub const Backend = struct {
    state: *State,

    pub fn init(allocator: std.mem.Allocator) Error!Backend {
        if (builtin.os.tag != .linux) return error.UnsupportedPlatform;

        var client = try Client.load(allocator);
        errdefer client.unload(allocator);

        const display = client.displayConnect(null) orelse
            return error.ConnectionFailed;
        errdefer client.displayDisconnect(display);

        return finishInit(allocator, client, display);
    }

    pub fn initWithFd(allocator: std.mem.Allocator, fd: c_int) Error!Backend {
        if (builtin.os.tag != .linux) return error.UnsupportedPlatform;

        var client = try Client.load(allocator);
        errdefer client.unload(allocator);

        const display = client.displayConnectToFd(fd) orelse
            return error.ConnectionFailed;
        errdefer client.displayDisconnect(display);

        return finishInit(allocator, client, display);
    }

    fn finishInit(
        allocator: std.mem.Allocator,
        client: Client,
        display: *WlDisplay,
    ) Error!Backend {
        var wake_pipe = try WakePipe.init();
        errdefer wake_pipe.deinit();

        const display_proxy: *WlProxy = @ptrCast(display);
        var reg_args: [1]WlArgument = .{.{ .new_id = 0 }};
        const registry = try client.marshalConstructor(
            display_proxy,
            protocol.wl_display_get_registry,
            client.tables.core.wl_registry,
            &reg_args,
        );

        const state = allocator.create(State) catch |err| {
            client.proxyDestroy(registry);
            return err;
        };
        errdefer allocator.destroy(state);

        state.* = .{
            .allocator = allocator,
            .client = client,
            .display = display,
            .wake_pipe = wake_pipe,
            .registry = registry,
            .xkb = Xkb.init() catch null,
        };
        errdefer cleanupGlobals(state);

        try state.client.addDispatcher(registry, onRegistryEvent, state);
        if (state.client.displayRoundtrip(display) < 0)
            return error.ProtocolError;

        if (state.allocation_failed) return error.OutOfMemory;
        if (state.compositor == null or state.wm_base == null)
            return error.MissingGlobal;

        if (state.outputs.items.len > 0) {
            if (state.client.displayRoundtrip(display) < 0)
                return error.ProtocolError;
        }

        return .{ .state = state };
    }

    pub fn deinit(self: *Backend) void {
        const state = self.state;
        const allocator = state.allocator;

        for (state.windows.slots.items) |*slot| {
            if (slot.value) |entry| {
                entry.destroyResources(allocator);
                allocator.destroy(entry);
                slot.value = null;
            }
        }

        // Releasing the pointer or text input can still enqueue leave/clear events.
        // Releasing the pointer also walks the now empty window slots.
        cleanupGlobals(state);
        state.windows.deinit(allocator);
        state.clearPendingEvents();
        state.pending_events.deinit(allocator);
        _ = state.client.displayFlush(state.display);
        state.client.displayDisconnect(state.display);
        state.client.unload(allocator);
        state.wake_pipe.deinit();
        allocator.destroy(state);
    }

    pub fn waker(self: *const Backend) Waker {
        return self.state.wake_pipe.waker();
    }

    pub fn quit(self: *Backend) void {
        self.state.should_quit = true;
    }

    pub fn createWindow(
        self: *Backend,
        config: WindowConfig,
    ) Error!WindowId {
        const state = self.state;
        const allocator = state.allocator;
        const client = &state.client;
        const compositor = state.compositor orelse return error.MissingGlobal;
        const wm_base = state.wm_base orelse return error.MissingGlobal;

        const width = @max(config.width, 1);
        const height = @max(config.height, 1);

        var surface_args: [1]WlArgument = .{.{ .new_id = 0 }};
        const surface = try client.marshalConstructor(
            compositor,
            protocol.wl_compositor_create_surface,
            client.tables.core.wl_surface,
            &surface_args,
        );
        errdefer client.marshalDestroy(surface, protocol.wl_surface_destroy);

        var xdg_surface_args: [2]WlArgument = .{
            .{ .new_id = 0 },
            .{ .object = @ptrCast(surface) },
        };
        const xdg_surface = try client.marshalConstructor(
            wm_base,
            protocol.xdg_wm_base_get_xdg_surface,
            &client.tables.xdg_surface,
            &xdg_surface_args,
        );
        errdefer client.marshalDestroy(
            xdg_surface,
            protocol.xdg_surface_destroy,
        );

        var toplevel_args: [1]WlArgument = .{.{ .new_id = 0 }};
        const xdg_toplevel = try client.marshalConstructor(
            xdg_surface,
            protocol.xdg_surface_get_toplevel,
            &client.tables.xdg_toplevel,
            &toplevel_args,
        );
        errdefer client.marshalDestroy(
            xdg_toplevel,
            protocol.xdg_toplevel_destroy,
        );

        const viewport = if (state.viewporter) |vp_mgr| vp: {
            var vp_args: [2]WlArgument = .{
                .{ .new_id = 0 },
                .{ .object = @ptrCast(surface) },
            };
            break :vp try client.marshalConstructor(
                vp_mgr,
                protocol.viewporter_get_viewport,
                &client.tables.viewport,
                &vp_args,
            );
        } else null;
        errdefer if (viewport) |vp|
            client.marshalDestroy(vp, protocol.viewport_destroy);

        const fractional = if (state.fractional_manager) |fs_mgr| fs: {
            var fs_args: [2]WlArgument = .{
                .{ .new_id = 0 },
                .{ .object = @ptrCast(surface) },
            };
            break :fs try client.marshalConstructor(
                fs_mgr,
                protocol.fractional_manager_get_scale,
                &client.tables.fractional_scale,
                &fs_args,
            );
        } else null;
        errdefer if (fractional) |fs|
            client.marshalDestroy(fs, protocol.fractional_scale_destroy);

        const decoration = if (state.decoration_manager) |dec_mgr| dec: {
            var dec_args: [2]WlArgument = .{
                .{ .new_id = 0 },
                .{ .object = @ptrCast(xdg_toplevel) },
            };
            const proxy = try client.marshalConstructor(
                dec_mgr,
                protocol.decoration_mgr_get_toplevel,
                &client.tables.toplevel_decoration,
                &dec_args,
            );
            var mode_args: [1]WlArgument = .{
                .{ .uint = protocol.decoration_mode_server_side },
            };
            client.marshal(
                proxy,
                protocol.toplevel_decoration_set_mode,
                &mode_args,
            );
            break :dec proxy;
        } else null;
        errdefer if (decoration) |dec|
            client.marshalDestroy(dec, protocol.toplevel_decoration_destroy);

        const entry = try allocator.create(WindowEntry);
        errdefer allocator.destroy(entry);

        const initial_metrics = Metrics.compute(.{
            .width = @floatFromInt(width),
            .height = @floatFromInt(height),
        }, 1.0);

        entry.* = .{
            .state = state,
            .id = .{
                .index = 0,
                .generation = 0,
            },
            .surface = surface,
            .xdg_surface = xdg_surface,
            .xdg_toplevel = xdg_toplevel,
            .viewport = viewport,
            .fractional_scale = fractional,
            .decoration = decoration,
            .logical_width = width,
            .logical_height = height,
            .metrics = initial_metrics,
        };

        try client.addDispatcher(surface, onSurfaceEvent, entry);
        try client.addDispatcher(xdg_surface, onXdgSurfaceEvent, entry);
        try client.addDispatcher(xdg_toplevel, onXdgToplevelEvent, entry);
        if (fractional) |fs|
            try client.addDispatcher(fs, onFractionalScaleEvent, entry);

        const id = try state.windows.insert(allocator, entry);
        entry.id = id;

        var title_args: [1]WlArgument = .{.{ .string = config.title.ptr }};
        client.marshal(
            xdg_toplevel,
            protocol.xdg_toplevel_set_title,
            &title_args,
        );

        var app_id_args: [1]WlArgument = .{.{ .string = config.app_id.ptr }};
        client.marshal(
            xdg_toplevel,
            protocol.xdg_toplevel_set_app_id,
            &app_id_args,
        );

        // Initial empty commit triggers the compositor's configure sequence.
        client.marshal(surface, protocol.wl_surface_commit, null);
        _ = client.displayFlush(state.display);

        return id;
    }

    pub fn closeWindow(self: *Backend, id: WindowId) Error!void {
        const state = self.state;
        const entry = (try state.windows.remove(state.allocator, id)) orelse
            return error.InvalidWindow;

        if (state.pointer_window) |focused| {
            if (focused.eql(id)) {
                state.pointer_window = null;
                state.pending_wheel.reset();
            }
        }
        if (state.keyboard_window) |focused| {
            if (focused.eql(id)) {
                state.keyboard_window = null;
                state.active_repeat = null;
            }
        }
        if (state.last_input_window) |src| {
            if (src.eql(id)) {
                state.last_input_window = null;
                state.last_input_serial = null;
            }
        }
        if (state.text_input_window) |focused| {
            if (focused.eql(id)) {
                if (entry.text_input_enabled) sendTextInputDisable(state);
                state.text_input_window = null;
                state.text_input_has_preedit = false;
                state.pending_text_input.reset(state.allocator);
            }
        }

        entry.destroyResources(state.allocator);
        state.allocator.destroy(entry);
        try syncRelativePointer(state);
        _ = state.client.displayFlush(state.display);
    }

    pub fn setPointerHistory(
        self: *Backend,
        id: WindowId,
        keep: bool,
    ) Error!void {
        const entry_ptr = self.state.windows.get(id) orelse
            return error.InvalidWindow;
        const moves = &entry_ptr.*.moves;

        moves.keep_history = keep;
        if (!keep) moves.samples.clearAndFree(self.state.allocator);
    }

    pub fn setRelativePointer(
        self: *Backend,
        id: WindowId,
        mode: RelativePointer,
    ) Error!void {
        const state = self.state;
        const entry_ptr = state.windows.get(id) orelse
            return error.InvalidWindow;
        if (mode != .off and state.relative_pointer_manager == null)
            return error.MissingGlobal;
        if (mode == .locked and state.pointer_constraints == null)
            return error.MissingGlobal;

        entry_ptr.*.relative_mode = mode;
        try syncRelativePointer(state);
        try syncPointerLock(state, entry_ptr.*);
        _ = state.client.displayFlush(state.display);
    }

    pub fn requestFrame(self: *Backend, id: WindowId) Error!void {
        const entry_ptr = self.state.windows.get(id) orelse
            return error.InvalidWindow;
        entry_ptr.*.frame_requested = true;
    }

    pub fn metrics(self: *const Backend, id: WindowId) Error!Metrics {
        const entry_ptr = self.state.windows.get(id) orelse
            return error.InvalidWindow;

        return entry_ptr.*.metrics;
    }

    pub fn nativeHandle(
        self: *const Backend,
        id: WindowId,
    ) Error!NativeHandle {
        const entry_ptr = self.state.windows.get(id) orelse
            return error.InvalidWindow;

        return .{
            .wayland = .{
                .display = @ptrCast(self.state.display),
                .surface = @ptrCast(entry_ptr.*.surface),
            },
        };
    }

    pub fn beginTextInput(
        self: *Backend,
        id: WindowId,
        config: TextInputConfig,
    ) Error!void {
        const state = self.state;
        const entry_ptr = state.windows.get(id) orelse
            return error.InvalidWindow;
        const entry = entry_ptr.*;

        entry.text_input_enabled = true;
        entry.text_input_config = config;

        if (state.text_input_window) |focused| {
            if (focused.eql(id)) {
                // Enabling resets any previous IME composition state on the compositor.
                state.clearActivePreedit(id);
                state.pending_text_input.reset(state.allocator);
                sendTextInputEnable(state, entry);
                _ = state.client.displayFlush(state.display);
            }
        }
    }

    pub fn endTextInput(self: *Backend, id: WindowId) Error!void {
        const state = self.state;
        const entry_ptr = state.windows.get(id) orelse
            return error.InvalidWindow;
        const entry = entry_ptr.*;

        const was_enabled = entry.text_input_enabled;
        entry.text_input_enabled = false;
        entry.cursor_rect = null;

        if (state.text_input_window) |focused| {
            if (focused.eql(id)) {
                state.clearActivePreedit(id);
                state.pending_text_input.reset(state.allocator);
                if (was_enabled) {
                    sendTextInputDisable(state);
                    _ = state.client.displayFlush(state.display);
                }
            }
        }
    }

    pub fn setCursorRect(
        self: *Backend,
        id: WindowId,
        rect: Rect,
    ) Error!void {
        const state = self.state;
        const entry_ptr = state.windows.get(id) orelse
            return error.InvalidWindow;
        const entry = entry_ptr.*;

        entry.cursor_rect = rect;

        if (!entry.text_input_enabled) return;
        if (state.text_input_window) |focused| {
            if (focused.eql(id)) {
                sendTextInputCursorRect(state, rect);
                sendTextInputCommit(state);
                _ = state.client.displayFlush(state.display);
            }
        }
    }

    pub fn startMove(self: *Backend, id: WindowId) Error!void {
        const state = self.state;
        const entry_ptr = state.windows.get(id) orelse
            return error.InvalidWindow;
        const seat = state.seat orelse return error.MissingGlobal;
        const serial = state.last_input_serial orelse
            return error.MissingInputSerial;
        const src = state.last_input_window orelse
            return error.MissingInputSerial;
        if (!src.eql(id)) return error.MissingInputSerial;

        var args: [2]WlArgument = .{
            .{ .object = @ptrCast(seat) },
            .{ .uint = serial },
        };
        state.client.marshal(
            entry_ptr.*.xdg_toplevel,
            protocol.xdg_toplevel_move,
            &args,
        );
        _ = state.client.displayFlush(state.display);
    }

    pub fn startResize(
        self: *Backend,
        id: WindowId,
        edge: ResizeEdge,
    ) Error!void {
        const state = self.state;
        const entry_ptr = state.windows.get(id) orelse
            return error.InvalidWindow;
        const seat = state.seat orelse return error.MissingGlobal;
        const serial = state.last_input_serial orelse
            return error.MissingInputSerial;
        const src = state.last_input_window orelse
            return error.MissingInputSerial;
        if (!src.eql(id)) return error.MissingInputSerial;

        var args: [3]WlArgument = .{
            .{ .object = @ptrCast(seat) },
            .{ .uint = serial },
            .{ .uint = encodeResizeEdge(edge) },
        };
        state.client.marshal(
            entry_ptr.*.xdg_toplevel,
            protocol.xdg_toplevel_resize,
            &args,
        );
        _ = state.client.displayFlush(state.display);
    }

    pub fn maximize(self: *Backend, id: WindowId) Error!void {
        const state = self.state;
        const entry_ptr = state.windows.get(id) orelse
            return error.InvalidWindow;

        state.client.marshal(
            entry_ptr.*.xdg_toplevel,
            protocol.xdg_toplevel_set_maximized,
            null,
        );
        _ = state.client.displayFlush(state.display);
    }

    pub fn unmaximize(self: *Backend, id: WindowId) Error!void {
        const state = self.state;
        const entry_ptr = state.windows.get(id) orelse
            return error.InvalidWindow;

        state.client.marshal(
            entry_ptr.*.xdg_toplevel,
            protocol.xdg_toplevel_unset_maximized,
            null,
        );
        _ = state.client.displayFlush(state.display);
    }

    pub fn isMaximized(self: *const Backend, id: WindowId) Error!bool {
        const entry_ptr = self.state.windows.get(id) orelse
            return error.InvalidWindow;

        return entry_ptr.*.maximized;
    }

    pub fn minimize(self: *Backend, id: WindowId) Error!void {
        const state = self.state;
        const entry_ptr = state.windows.get(id) orelse
            return error.InvalidWindow;

        state.client.marshal(
            entry_ptr.*.xdg_toplevel,
            protocol.xdg_toplevel_set_minimized,
            null,
        );
        _ = state.client.displayFlush(state.display);
    }

    pub fn run(self: *Backend, app_ptr: anytype, handler: anytype) Error!void {
        const state = self.state;
        state.should_quit = false;

        const display_fd = state.client.displayGetFd(state.display);

        while (!state.should_quit) {
            state.fireDueRepeats();
            state.fireDueMoves();
            if (state.client.displayDispatchPending(state.display) < 0)
                return error.ProtocolError;
            try self.drainEvents(app_ptr, handler);
            if (state.should_quit) break;

            try self.deliverReadyFrames(app_ptr, handler);
            if (state.should_quit) break;

            const flush_rc = state.client.displayFlush(state.display);
            if (flush_rc < 0 and std.c._errno().* != @backingInt(std.c.E.AGAIN))
                return error.ProtocolError;

            while (state.client.displayPrepareRead(state.display) != 0) {
                if (state.client.displayDispatchPending(state.display) < 0)
                    return error.ProtocolError;
            }

            const timeout_ms = state.nextTimeoutMs();
            if (state.should_quit or
                self.hasReadyFrame() or
                state.pending_events.items.len > 0 or
                timeout_ms == 0)
            {
                state.client.displayCancelRead(state.display);
                continue;
            }

            var display_events: i16 = std.posix.POLL.IN;
            if (flush_rc < 0) display_events |= std.posix.POLL.OUT;

            var poll_fds: [2]std.posix.pollfd = .{
                .{
                    .fd = display_fd,
                    .events = display_events,
                    .revents = 0,
                },
                .{
                    .fd = state.wake_pipe.fd,
                    .events = std.posix.POLL.IN,
                    .revents = 0,
                },
            };

            _ = std.posix.poll(&poll_fds, timeout_ms) catch {
                state.client.displayCancelRead(state.display);
                return error.SystemResources;
            };

            const wayland_ready = (poll_fds[0].revents &
                (std.posix.POLL.IN | std.posix.POLL.ERR | std.posix.POLL.HUP)) != 0;
            if (wayland_ready) {
                if (state.client.displayReadEvents(state.display) < 0)
                    return error.ProtocolError;
                if (state.client.displayDispatchPending(state.display) < 0)
                    return error.ProtocolError;
            } else {
                state.client.displayCancelRead(state.display);
            }

            if ((poll_fds[1].revents & std.posix.POLL.IN) != 0)
                if (state.wake_pipe.drain()) state.enqueueEvent(.wake);

            state.fireDueRepeats();
            state.fireDueMoves();
            try self.drainEvents(app_ptr, handler);
        }
    }

    fn drainEvents(
        self: *Backend,
        app_ptr: anytype,
        handler: anytype,
    ) Error!void {
        const state = self.state;
        if (state.allocation_failed) return error.OutOfMemory;

        var cursor: usize = 0;
        while (cursor < state.pending_events.items.len) : (cursor += 1) {
            if (state.should_quit) break;

            const event = state.pending_events.items[cursor];
            if (event.windowId()) |win_id|
                if (!state.windows.contains(win_id)) continue;
            handler.onEvent(app_ptr, event);
        }
        state.clearPendingEvents();

        if (state.allocation_failed) return error.OutOfMemory;
    }

    fn hasReadyFrame(self: *const Backend) bool {
        for (self.state.windows.slots.items) |slot| {
            if (slot.value) |entry| {
                if (entry.configured and
                    entry.frame_requested and
                    entry.frame_callback == null)
                    return true;
            }
        }

        return false;
    }

    fn deliverReadyFrames(
        self: *Backend,
        app_ptr: anytype,
        handler: anytype,
    ) Error!void {
        const state = self.state;

        for (0..state.windows.slots.items.len) |slot_index| {
            if (state.should_quit) break;

            const entry = state.windows.slots.items[slot_index].value orelse
                continue;
            if (!entry.configured or
                !entry.frame_requested or
                entry.frame_callback != null)
                continue;

            const win_id = entry.id;
            // The frame is drawn with the latest pointer position.
            if (entry.takeMove(monotonicNowNs())) |moved| {
                handler.onEvent(app_ptr, moved);
                state.freeEventMemory(moved);
                if (state.should_quit) break;
                if (!state.windows.contains(win_id)) continue;
            }
            entry.frame_requested = false;

            var cb_args: [1]WlArgument = .{.{ .new_id = 0 }};
            const callback = try state.client.marshalConstructor(
                entry.surface,
                protocol.wl_surface_frame,
                state.client.tables.core.wl_callback,
                &cb_args,
            );
            errdefer state.client.proxyDestroy(callback);
            try state.client.addDispatcher(callback, onFrameCallbackEvent, entry);
            entry.frame_callback = callback;

            handler.onEvent(app_ptr, .{ .frame = win_id });
        }
    }
};

fn releasePointer(state: *State) void {
    if (state.cursor_shape_device) |device| {
        state.client.marshalDestroy(
            device,
            protocol.cursor_shape_device_destroy,
        );
        state.cursor_shape_device = null;
    }

    const pointer = state.pointer orelse return;

    // Objects made from the wl_pointer go before it.
    destroyRelativePointer(state);
    for (state.windows.slots.items) |slot| {
        const entry = slot.value orelse continue;
        const locked = entry.locked_pointer orelse continue;
        state.client.marshalDestroy(locked, protocol.locked_pointer_destroy);
        entry.locked_pointer = null;
        entry.pointer_locked = false;
    }

    state.pointer = null;
    if (state.client.proxyGetVersion(pointer) >= 3)
        state.client.marshalDestroy(pointer, protocol.wl_pointer_release)
    else
        state.client.proxyDestroy(pointer);

    state.pending_wheel.reset();
    state.pointer_enter_serial = null;
    if (state.pointer_window) |win_id| {
        state.flushPointerMove();
        state.pointer_window = null;
        state.enqueueEvent(.{ .pointer_left = win_id });
    }
}

fn destroyRelativePointer(state: *State) void {
    const relative = state.relative_pointer orelse return;
    state.relative_pointer = null;
    state.client.marshalDestroy(relative, protocol.relative_pointer_destroy);
}

fn wantsRelativeMotion(state: *const State) bool {
    for (state.windows.slots.items) |slot| {
        const entry = slot.value orelse continue;
        if (entry.relative_mode != .off) return true;
    }

    return false;
}

// The relative pointer belongs to the seat, so one serves every window.
fn syncRelativePointer(state: *State) Error!void {
    const pointer = state.pointer orelse return;
    if (!wantsRelativeMotion(state)) {
        destroyRelativePointer(state);
        return;
    }
    if (state.relative_pointer != null) return;
    const manager = state.relative_pointer_manager orelse return;

    var args: [2]WlArgument = .{
        .{ .new_id = 0 },
        .{ .object = @ptrCast(pointer) },
    };
    const relative = try state.client.marshalConstructor(
        manager,
        protocol.relative_pointer_mgr_get,
        &state.client.tables.relative_pointer,
        &args,
    );
    errdefer state.client.marshalDestroy(
        relative,
        protocol.relative_pointer_destroy,
    );

    try state.client.addDispatcher(relative, onRelativePointerEvent, state);
    state.relative_pointer = relative;
}

// A persistent lock comes back by itself whenever the window regains the
// pointer, so it is made once and kept until the mode changes.
fn syncPointerLock(state: *State, entry: *WindowEntry) Error!void {
    if (entry.relative_mode != .locked) {
        unlockPointer(state, entry);
        return;
    }
    if (entry.locked_pointer != null) return;
    const pointer = state.pointer orelse return;
    const constraints = state.pointer_constraints orelse return;

    var args: [5]WlArgument = .{
        .{ .new_id = 0 },
        .{ .object = @ptrCast(entry.surface) },
        .{ .object = @ptrCast(pointer) },
        .{ .object = null },
        .{ .uint = protocol.constraint_lifetime_persistent },
    };
    const locked = try state.client.marshalConstructor(
        constraints,
        protocol.pointer_constraints_lock,
        &state.client.tables.locked_pointer,
        &args,
    );
    errdefer state.client.marshalDestroy(
        locked,
        protocol.locked_pointer_destroy,
    );

    try state.client.addDispatcher(locked, onLockedPointerEvent, entry);
    entry.locked_pointer = locked;
}

fn unlockPointer(state: *State, entry: *WindowEntry) void {
    const locked = entry.locked_pointer orelse return;
    entry.locked_pointer = null;
    state.client.marshalDestroy(locked, protocol.locked_pointer_destroy);

    const was_locked = entry.pointer_locked;
    entry.pointer_locked = false;
    if (was_locked) showCursorOver(state, entry);
}

fn syncPointerConstraints(state: *State) Error!void {
    try syncRelativePointer(state);
    for (state.windows.slots.items) |slot| {
        const entry = slot.value orelse continue;
        try syncPointerLock(state, entry);
    }
}

fn hideCursor(state: *State) void {
    const pointer = state.pointer orelse return;
    const serial = state.pointer_enter_serial orelse return;

    var args: [4]WlArgument = .{
        .{ .uint = serial },
        .{ .object = null },
        .{ .int = 0 },
        .{ .int = 0 },
    };
    state.client.marshal(pointer, protocol.wl_pointer_set_cursor, &args);
}

fn showCursorOver(state: *State, entry: *const WindowEntry) void {
    const win_id = state.pointer_window orelse return;
    if (!win_id.eql(entry.id)) return;
    const serial = state.pointer_enter_serial orelse return;

    applyDefaultCursor(state, serial);
}

fn releaseKeyboard(state: *State) void {
    const keyboard = state.keyboard orelse return;
    state.keyboard = null;
    state.active_repeat = null;

    if (state.client.proxyGetVersion(keyboard) >= 3)
        state.client.marshalDestroy(keyboard, protocol.wl_keyboard_release)
    else
        state.client.proxyDestroy(keyboard);

    if (state.keyboard_window) |win_id| {
        state.keyboard_window = null;
        state.enqueueEvent(.{
            .focus_changed = .{
                .window = win_id,
                .focused = false,
            },
        });
    }
}

fn releaseTextInput(state: *State) void {
    state.pending_text_input.reset(state.allocator);

    if (state.text_input) |text_input| {
        state.text_input = null;
        state.client.marshalDestroy(text_input, protocol.text_input_destroy);
    }

    if (state.text_input_window) |win_id| {
        state.text_input_window = null;
        state.clearActivePreedit(win_id);
    }

    state.text_input_has_preedit = false;
}

fn ensureTextInput(state: *State) Error!void {
    if (state.text_input != null) return;
    const mgr = state.text_input_manager orelse return;
    const seat = state.seat orelse return;

    var args: [2]WlArgument = .{
        .{ .new_id = 0 },
        .{ .object = @ptrCast(seat) },
    };
    const text_input = try state.client.marshalConstructor(
        mgr,
        protocol.text_input_mgr_get,
        &state.client.tables.text_input,
        &args,
    );
    errdefer state.client.marshalDestroy(
        text_input,
        protocol.text_input_destroy,
    );

    try state.client.addDispatcher(text_input, onTextInputEvent, state);
    state.text_input = text_input;
}

fn releaseSeat(state: *State) void {
    releasePointer(state);
    releaseKeyboard(state);
    releaseTextInput(state);
    state.last_input_serial = null;
    state.last_input_window = null;

    const seat = state.seat orelse return;
    state.seat = null;
    state.seat_global_name = 0;

    if (state.client.proxyGetVersion(seat) >= 5)
        state.client.marshalDestroy(seat, protocol.wl_seat_release)
    else
        state.client.proxyDestroy(seat);
}

fn cleanupGlobals(state: *State) void {
    const client = &state.client;

    releaseSeat(state);

    if (state.xkb) |*xkb| {
        xkb.deinit();
        state.xkb = null;
    }

    if (state.fallback_cursor) |*cursor| {
        cursor.deinit(client);
        state.fallback_cursor = null;
    }

    for (state.outputs.items) |output| {
        if (client.proxyGetVersion(output.proxy) >= 3)
            client.marshalDestroy(output.proxy, protocol.wl_output_release)
        else
            client.proxyDestroy(output.proxy);
        state.allocator.destroy(output);
    }
    state.outputs.deinit(state.allocator);

    if (state.text_input_manager) |mgr|
        client.marshalDestroy(mgr, protocol.text_input_mgr_destroy);
    if (state.relative_pointer_manager) |mgr|
        client.marshalDestroy(mgr, protocol.relative_pointer_mgr_destroy);
    if (state.pointer_constraints) |constraints| {
        client.marshalDestroy(
            constraints,
            protocol.pointer_constraints_destroy,
        );
    }
    if (state.cursor_shape_manager) |mgr|
        client.marshalDestroy(mgr, protocol.cursor_shape_mgr_destroy);
    if (state.decoration_manager) |mgr|
        client.marshalDestroy(mgr, protocol.decoration_manager_destroy);
    if (state.fractional_manager) |mgr|
        client.marshalDestroy(mgr, protocol.fractional_manager_destroy);
    if (state.viewporter) |vp|
        client.marshalDestroy(vp, protocol.viewporter_destroy);
    if (state.wm_base) |wm|
        client.marshalDestroy(wm, protocol.xdg_wm_base_destroy);
    if (state.shm) |shm| client.proxyDestroy(shm);
    if (state.compositor) |comp| client.proxyDestroy(comp);
    client.proxyDestroy(state.registry);
}

fn onRegistryEvent(
    impl: ?*const anyopaque,
    _: ?*anyopaque,
    opcode: u32,
    _: *const WlMessage,
    args: [*]const WlArgument,
) callconv(.c) c_int {
    const mutable_raw = @constCast(impl orelse return 0);
    const state: *State = @ptrCast(@alignCast(mutable_raw));

    if (opcode == 0) {
        const name = args[0].uint;
        const iface_ptr = args[1].string orelse return 0;
        const iface_name = std.mem.span(iface_ptr);
        const version = args[2].uint;
        bindGlobal(state, name, iface_name, version) catch {
            state.allocation_failed = true;
        };
    } else if (opcode == 1) {
        removeGlobal(state, args[0].uint);
    }

    return 0;
}

fn bindGlobal(
    state: *State,
    name: u32,
    iface_name: []const u8,
    version: u32,
) Error!void {
    const client = &state.client;
    const tables = client.tables;

    if (std.mem.eql(u8, iface_name, "wl_compositor")) {
        state.compositor = try client.bindRegistry(
            state.registry,
            name,
            tables.core.wl_compositor,
            @min(version, 6),
        );
    } else if (std.mem.eql(u8, iface_name, "xdg_wm_base")) {
        const wm_base = try client.bindRegistry(
            state.registry,
            name,
            &tables.xdg_wm_base,
            @min(version, 5),
        );
        try client.addDispatcher(wm_base, onWmBaseEvent, state);
        state.wm_base = wm_base;
    } else if (std.mem.eql(u8, iface_name, "wp_fractional_scale_manager_v1")) {
        state.fractional_manager = try client.bindRegistry(
            state.registry,
            name,
            &tables.fractional_scale_manager,
            1,
        );
    } else if (std.mem.eql(u8, iface_name, "wp_viewporter")) {
        state.viewporter = try client.bindRegistry(
            state.registry,
            name,
            &tables.viewporter,
            1,
        );
    } else if (std.mem.eql(u8, iface_name, "zxdg_decoration_manager_v1")) {
        state.decoration_manager = try client.bindRegistry(
            state.registry,
            name,
            &tables.decoration_manager,
            @min(version, 2),
        );
    } else if (std.mem.eql(u8, iface_name, "wl_output") and version >= 2) {
        const proxy = try client.bindRegistry(
            state.registry,
            name,
            tables.core.wl_output,
            @min(version, 4),
        );
        errdefer client.proxyDestroy(proxy);

        const output = try state.allocator.create(OutputEntry);
        errdefer state.allocator.destroy(output);

        output.* = .{
            .state = state,
            .global_name = name,
            .proxy = proxy,
        };
        try client.addDispatcher(proxy, onOutputEvent, output);
        try state.outputs.append(state.allocator, output);
    } else if (std.mem.eql(u8, iface_name, "wl_seat") and state.seat == null) {
        const seat = try client.bindRegistry(
            state.registry,
            name,
            tables.core.wl_seat,
            @min(version, 8),
        );
        errdefer client.proxyDestroy(seat);

        try client.addDispatcher(seat, onSeatEvent, state);
        state.seat = seat;
        state.seat_global_name = name;

        ensureTextInput(state) catch |err| {
            state.seat = null;
            state.seat_global_name = 0;
            return err;
        };
    } else if (std.mem.eql(u8, iface_name, "wp_cursor_shape_manager_v1")) {
        state.cursor_shape_manager = try client.bindRegistry(
            state.registry,
            name,
            &tables.cursor_shape_manager,
            1,
        );
    } else if (std.mem.eql(u8, iface_name, "zwp_text_input_manager_v3") and
        state.text_input_manager == null)
    {
        state.text_input_manager = try client.bindRegistry(
            state.registry,
            name,
            &tables.text_input_manager,
            1,
        );
        state.text_input_mgr_name = name;
        try ensureTextInput(state);
    } else if (std.mem.eql(
        u8,
        iface_name,
        "zwp_relative_pointer_manager_v1",
    ) and state.relative_pointer_manager == null) {
        state.relative_pointer_manager = try client.bindRegistry(
            state.registry,
            name,
            &tables.relative_pointer_manager,
            1,
        );
    } else if (std.mem.eql(u8, iface_name, "zwp_pointer_constraints_v1") and
        state.pointer_constraints == null)
    {
        state.pointer_constraints = try client.bindRegistry(
            state.registry,
            name,
            &tables.pointer_constraints,
            1,
        );
    } else if (std.mem.eql(u8, iface_name, "wl_shm") and state.shm == null) {
        state.shm = try client.bindRegistry(
            state.registry,
            name,
            tables.core.wl_shm,
            1,
        );
    }
}

fn removeGlobal(state: *State, name: u32) void {
    if (state.seat != null and state.seat_global_name == name) {
        releaseSeat(state);
        return;
    }

    if (state.text_input_manager != null and state.text_input_mgr_name == name) {
        releaseTextInput(state);
        state.client.marshalDestroy(
            state.text_input_manager.?,
            protocol.text_input_mgr_destroy,
        );
        state.text_input_manager = null;
        state.text_input_mgr_name = 0;
        return;
    }

    var index: usize = 0;
    while (index < state.outputs.items.len) {
        const output = state.outputs.items[index];
        if (output.global_name == name) {
            _ = state.outputs.swapRemove(index);
            if (state.client.proxyGetVersion(output.proxy) >= 3) {
                state.client.marshalDestroy(
                    output.proxy,
                    protocol.wl_output_release,
                );
            } else {
                state.client.proxyDestroy(output.proxy);
            }
            state.allocator.destroy(output);
            return;
        }
        index += 1;
    }
}

fn onWmBaseEvent(
    impl: ?*const anyopaque,
    target: ?*anyopaque,
    opcode: u32,
    _: *const WlMessage,
    args: [*]const WlArgument,
) callconv(.c) c_int {
    if (opcode != protocol.xdg_wm_base_event_ping) return 0;

    const mutable_raw = @constCast(impl orelse return 0);
    const state: *State = @ptrCast(@alignCast(mutable_raw));
    const proxy: *WlProxy = @ptrCast(target orelse return 0);

    var pong_args: [1]WlArgument = .{.{ .uint = args[0].uint }};
    state.client.marshal(proxy, protocol.xdg_wm_base_pong, &pong_args);

    return 0;
}

fn onOutputEvent(
    impl: ?*const anyopaque,
    _: ?*anyopaque,
    opcode: u32,
    _: *const WlMessage,
    args: [*]const WlArgument,
) callconv(.c) c_int {
    const mutable_raw = @constCast(impl orelse return 0);
    const output: *OutputEntry = @ptrCast(@alignCast(mutable_raw));

    if (opcode == protocol.wl_output_event_mode) {
        const is_current = (args[0].uint & protocol.output_mode_current) != 0;
        const refresh_mhz = args[3].int;
        if (is_current and refresh_mhz > 0)
            output.refresh_mhz = @intCast(refresh_mhz);
        return 0;
    }
    if (opcode != protocol.wl_output_event_scale) return 0;

    const factor = args[0].int;
    if (factor <= 0) return 0;

    output.scale = @intCast(factor);
    for (output.state.windows.slots.items) |slot|
        if (slot.value) |entry| entry.notifyScaleMayHaveChanged();

    return 0;
}

fn onSurfaceEvent(
    impl: ?*const anyopaque,
    _: ?*anyopaque,
    opcode: u32,
    _: *const WlMessage,
    args: [*]const WlArgument,
) callconv(.c) c_int {
    const mutable_raw = @constCast(impl orelse return 0);
    const entry: *WindowEntry = @ptrCast(@alignCast(mutable_raw));

    if (opcode == protocol.wl_surface_event_enter) {
        const obj = args[0].object orelse return 0;
        const output_proxy: *WlProxy = @ptrCast(obj);
        entry.entered_outputs.append(
            entry.state.allocator,
            output_proxy,
        ) catch {
            entry.state.allocation_failed = true;
            return 0;
        };
        entry.notifyScaleMayHaveChanged();
    } else if (opcode == protocol.wl_surface_event_leave) {
        const obj = args[0].object orelse return 0;
        const output_proxy: *WlProxy = @ptrCast(obj);
        for (entry.entered_outputs.items, 0..) |item, idx| {
            if (item == output_proxy) {
                _ = entry.entered_outputs.swapRemove(idx);
                break;
            }
        }
        entry.notifyScaleMayHaveChanged();
    } else if (opcode == protocol.surface_event_preferred_scale) {
        const factor = args[0].int;
        if (factor > 0) {
            entry.preferred_int_scale = @intCast(factor);
            entry.notifyScaleMayHaveChanged();
        }
    }

    return 0;
}

fn onXdgSurfaceEvent(
    impl: ?*const anyopaque,
    _: ?*anyopaque,
    opcode: u32,
    _: *const WlMessage,
    args: [*]const WlArgument,
) callconv(.c) c_int {
    if (opcode != protocol.xdg_surface_event_configure) return 0;

    const mutable_raw = @constCast(impl orelse return 0);
    const entry: *WindowEntry = @ptrCast(@alignCast(mutable_raw));

    var ack_args: [1]WlArgument = .{.{ .uint = args[0].uint }};
    entry.state.client.marshal(
        entry.xdg_surface,
        protocol.xdg_surface_ack_configure,
        &ack_args,
    );

    if (entry.pending_width > 0 and entry.pending_height > 0) {
        entry.logical_width = entry.pending_width;
        entry.logical_height = entry.pending_height;
        entry.pending_width = 0;
        entry.pending_height = 0;
    }

    const next = entry.recalculateMetrics();
    const changed = !entry.emitted_initial_metrics or !entry.metrics.eql(next);
    const maximized_changed = entry.maximized != entry.pending_maximized;
    entry.metrics = next;
    entry.maximized = entry.pending_maximized;
    entry.configured = true;
    entry.applySurfaceScaleState();

    if (maximized_changed) {
        entry.state.enqueueEvent(.{
            .maximized_changed = .{
                .window = entry.id,
                .maximized = entry.maximized,
            },
        });
    }

    if (changed) {
        entry.emitted_initial_metrics = true;
        entry.state.enqueueEvent(.{
            .metrics_changed = .{
                .window = entry.id,
                .metrics = next,
            },
        });
    }

    return 0;
}

fn encodeResizeEdge(edge: ResizeEdge) u32 {
    return switch (edge) {
        .top => protocol.xdg_resize_edge_top,
        .bottom => protocol.xdg_resize_edge_bottom,
        .left => protocol.xdg_resize_edge_left,
        .top_left => protocol.xdg_resize_edge_top_left,
        .bottom_left => protocol.xdg_resize_edge_bottom_left,
        .right => protocol.xdg_resize_edge_right,
        .top_right => protocol.xdg_resize_edge_top_right,
        .bottom_right => protocol.xdg_resize_edge_bottom_right,
    };
}

fn hasToplevelState(states_opt: ?*const protocol.WlArray, target: u32) bool {
    const array = states_opt orelse return false;
    const raw = array.data orelse return false;
    const byte_ptr: [*]const u8 = @ptrCast(raw);
    const bytes = byte_ptr[0..array.size];

    var offset: usize = 0;
    while (offset + 4 <= bytes.len) : (offset += 4) {
        const state_val = std.mem.readInt(
            u32,
            bytes[offset..][0..4],
            builtin.cpu.arch.endian(),
        );
        if (state_val == target) return true;
    }

    return false;
}

fn onXdgToplevelEvent(
    impl: ?*const anyopaque,
    _: ?*anyopaque,
    opcode: u32,
    _: *const WlMessage,
    args: [*]const WlArgument,
) callconv(.c) c_int {
    const mutable_raw = @constCast(impl orelse return 0);
    const entry: *WindowEntry = @ptrCast(@alignCast(mutable_raw));

    if (opcode == protocol.xdg_toplevel_event_configure) {
        const width = args[0].int;
        const height = args[1].int;
        entry.pending_width = if (width > 0) @intCast(width) else 0;
        entry.pending_height = if (height > 0) @intCast(height) else 0;
        entry.pending_maximized = hasToplevelState(
            args[2].array,
            protocol.xdg_toplevel_state_maximized,
        );
    } else if (opcode == protocol.xdg_toplevel_event_close) {
        entry.state.enqueueEvent(.{ .close_requested = entry.id });
    }

    return 0;
}

test "encodeResizeEdge and hasToplevelState match xdg-shell values" {
    try std.testing.expectEqual(@as(u32, 1), encodeResizeEdge(.top));
    try std.testing.expectEqual(@as(u32, 2), encodeResizeEdge(.bottom));
    try std.testing.expectEqual(@as(u32, 4), encodeResizeEdge(.left));
    try std.testing.expectEqual(@as(u32, 5), encodeResizeEdge(.top_left));
    try std.testing.expectEqual(@as(u32, 6), encodeResizeEdge(.bottom_left));
    try std.testing.expectEqual(@as(u32, 8), encodeResizeEdge(.right));
    try std.testing.expectEqual(@as(u32, 9), encodeResizeEdge(.top_right));
    try std.testing.expectEqual(@as(u32, 10), encodeResizeEdge(.bottom_right));

    try std.testing.expect(!hasToplevelState(null, 1));

    var raw_states: [2]u32 = .{ 4, 1 };
    const arr: protocol.WlArray = .{
        .size = @sizeOf(@TypeOf(raw_states)),
        .alloc = @sizeOf(@TypeOf(raw_states)),
        .data = @ptrCast(&raw_states),
    };
    try std.testing.expect(hasToplevelState(&arr, 1));
    try std.testing.expect(hasToplevelState(&arr, 4));
    try std.testing.expect(!hasToplevelState(&arr, 2));
}

fn onFractionalScaleEvent(
    impl: ?*const anyopaque,
    _: ?*anyopaque,
    opcode: u32,
    _: *const WlMessage,
    args: [*]const WlArgument,
) callconv(.c) c_int {
    if (opcode != protocol.fractional_event_preferred) return 0;

    const mutable_raw = @constCast(impl orelse return 0);
    const entry: *WindowEntry = @ptrCast(@alignCast(mutable_raw));
    const scale_120 = args[0].uint;
    if (scale_120 == 0) return 0;

    entry.scale_120 = scale_120;
    entry.notifyScaleMayHaveChanged();

    return 0;
}

fn onFrameCallbackEvent(
    impl: ?*const anyopaque,
    target: ?*anyopaque,
    opcode: u32,
    _: *const WlMessage,
    _: [*]const WlArgument,
) callconv(.c) c_int {
    if (opcode != 0) return 0;

    const mutable_raw = @constCast(impl orelse return 0);
    const entry: *WindowEntry = @ptrCast(@alignCast(mutable_raw));
    const callback: *WlProxy = @ptrCast(target orelse return 0);

    if (entry.frame_callback == callback) {
        entry.state.client.proxyDestroy(callback);
        entry.frame_callback = null;
    }

    return 0;
}

fn onSeatEvent(
    impl: ?*const anyopaque,
    target: ?*anyopaque,
    opcode: u32,
    _: *const WlMessage,
    args: [*]const WlArgument,
) callconv(.c) c_int {
    if (opcode != protocol.wl_seat_event_capabilities) return 0;

    const mutable_raw = @constCast(impl orelse return 0);
    const state: *State = @ptrCast(@alignCast(mutable_raw));
    const seat: *WlProxy = @ptrCast(target orelse return 0);
    const caps = args[0].uint;

    if ((caps & protocol.seat_capability_pointer) != 0) {
        if (state.pointer == null) {
            var ptr_args: [1]WlArgument = .{.{ .new_id = 0 }};
            const pointer = state.client.marshalConstructor(
                seat,
                protocol.wl_seat_get_pointer,
                state.client.tables.core.wl_pointer,
                &ptr_args,
            ) catch {
                state.allocation_failed = true;
                return 0;
            };
            state.client.addDispatcher(
                pointer,
                onPointerEvent,
                state,
            ) catch {
                state.client.proxyDestroy(pointer);
                state.allocation_failed = true;
                return 0;
            };
            state.pointer = pointer;
            syncPointerConstraints(state) catch {
                state.allocation_failed = true;
            };
        }
    } else {
        releasePointer(state);
    }

    if ((caps & protocol.seat_capability_keyboard) != 0) {
        if (state.keyboard == null) {
            var kb_args: [1]WlArgument = .{.{ .new_id = 0 }};
            const keyboard = state.client.marshalConstructor(
                seat,
                protocol.wl_seat_get_keyboard,
                state.client.tables.core.wl_keyboard,
                &kb_args,
            ) catch {
                state.allocation_failed = true;
                return 0;
            };
            state.client.addDispatcher(
                keyboard,
                onKeyboardEvent,
                state,
            ) catch {
                state.client.proxyDestroy(keyboard);
                state.allocation_failed = true;
                return 0;
            };
            state.keyboard = keyboard;
        }
    } else {
        releaseKeyboard(state);
    }

    return 0;
}

fn onKeyboardEvent(
    impl: ?*const anyopaque,
    _: ?*anyopaque,
    opcode: u32,
    _: *const WlMessage,
    args: [*]const WlArgument,
) callconv(.c) c_int {
    const mutable_raw = @constCast(impl orelse return 0);
    const state: *State = @ptrCast(@alignCast(mutable_raw));

    if (opcode == protocol.wl_keyboard_event_keymap) {
        const format = args[0].uint;
        const fd = args[1].fd;
        const size = args[2].uint;
        if (format == protocol.keyboard_keymap_xkb_v1) {
            if (state.xkb) |*xkb|
                xkb.loadKeymapFd(fd, size)
            else
                _ = std.os.linux.close(fd);
        } else {
            _ = std.os.linux.close(fd);
        }
    } else if (opcode == protocol.wl_keyboard_event_enter) {
        const surface_obj = args[1].object orelse return 0;
        const surface: *WlProxy = @ptrCast(surface_obj);
        const win_id = state.findWindowBySurface(surface) orelse return 0;
        if (state.keyboard_window) |prev| {
            if (!prev.eql(win_id)) {
                state.enqueueEvent(.{
                    .focus_changed = .{
                        .window = prev,
                        .focused = false,
                    },
                });
            }
        }

        state.keyboard_window = win_id;
        state.active_repeat = null;
        state.enqueueEvent(.{
            .focus_changed = .{
                .window = win_id,
                .focused = true,
            },
        });
    } else if (opcode == protocol.wl_keyboard_event_leave) {
        // Destroyed surfaces arrive as null; closeWindow already cleared their focus.
        const surface_obj = args[1].object orelse return 0;
        const leaving_win = state.findWindowBySurface(@ptrCast(surface_obj)) orelse return 0;

        if (state.keyboard_window) |current| {
            if (current.eql(leaving_win)) {
                state.keyboard_window = null;
                state.active_repeat = null;
                state.enqueueEvent(.{
                    .focus_changed = .{
                        .window = current,
                        .focused = false,
                    },
                });
            }
        }
    } else if (opcode == protocol.wl_keyboard_event_key) {
        const win_id = state.keyboard_window orelse return 0;
        const evdev_code = args[2].uint;
        const raw_state = args[3].uint;
        const key_state: KeyState =
            if (raw_state == protocol.keyboard_key_pressed)
                .pressed
            else
                .released;
        const physical = xkb_mod.mapPhysicalKey(evdev_code);
        const logical: LogicalKey = if (state.xkb) |*xkb|
            xkb.translateLogical(evdev_code)
        else
            .{ .named = .unidentified };

        state.flushPointerMove();
        state.enqueueEvent(.{
            .key = .{
                .window = win_id,
                .physical = physical,
                .logical = logical,
                .state = key_state,
                .modifiers = state.modifiers,
                .raw_scancode = evdev_code,
            },
        });

        if (key_state == .pressed) {
            state.enqueueDirectText(win_id, evdev_code);
            const repeats = if (state.xkb) |*xkb|
                xkb.keyRepeats(evdev_code)
            else
                true;
            if (repeats and state.repeat_rate > 0) {
                const delay_ms: i128 = @max(state.repeat_delay_ms, 0);
                const interval_ns: i128 = @divTrunc(
                    std.time.ns_per_s,
                    state.repeat_rate,
                );
                state.active_repeat = .{
                    .window = win_id,
                    .evdev_code = evdev_code,
                    .physical = physical,
                    .next_fire_ns = monotonicNowNs() + delay_ms * std.time.ns_per_ms,
                    .interval_ns = @max(interval_ns, 1),
                };
            } else {
                state.active_repeat = null;
            }
        } else if (state.active_repeat) |repeat| {
            if (repeat.evdev_code == evdev_code) state.active_repeat = null;
        }
    } else if (opcode == protocol.wl_keyboard_event_modifiers) {
        if (state.xkb) |*xkb| {
            state.modifiers = xkb.updateMask(
                args[1].uint,
                args[2].uint,
                args[3].uint,
                args[4].uint,
            );
        }
    } else if (opcode == protocol.wl_keyboard_event_repeat) {
        state.repeat_rate = args[0].int;
        state.repeat_delay_ms = args[1].int;
        if (state.repeat_rate <= 0) state.active_repeat = null;
    }

    return 0;
}

fn encodeContentHint(config: TextInputConfig) u32 {
    var hint: u32 = 0;
    if (config.completion) hint |= protocol.content_hint_completion;
    if (config.spellcheck) hint |= protocol.content_hint_spellcheck;
    if (config.multiline) hint |= protocol.content_hint_multiline;

    switch (config.auto_capitalization) {
        .none => {},
        .sentences => hint |= protocol.content_hint_auto_cap,
        .words => hint |= protocol.content_hint_titlecase,
        .all => hint |= protocol.content_hint_uppercase,
    }

    if (config.purpose == .password or config.purpose == .pin) {
        hint |= protocol.content_hint_hidden_text;
        hint |= protocol.content_hint_sensitive_data;
    }

    return hint;
}

fn encodeContentPurpose(config: TextInputConfig) u32 {
    return switch (config.purpose) {
        .normal => protocol.content_purpose_normal,
        .number => protocol.content_purpose_number,
        .phone => protocol.content_purpose_phone,
        .url => protocol.content_purpose_url,
        .email => protocol.content_purpose_email,
        .password => protocol.content_purpose_password,
        .pin => protocol.content_purpose_pin,
    };
}

fn f64ToClampedI32(value: f64, min_val: i32, max_val: i32) i32 {
    if (!std.math.isFinite(value)) return 0;

    const min_f: f64 = @floatFromInt(min_val);
    const max_f: f64 = @floatFromInt(max_val);
    const clamped = std.math.clamp(@round(value), min_f, max_f);

    return @intFromFloat(clamped);
}

fn sendTextInputCursorRect(state: *State, rect: Rect) void {
    const text_input = state.text_input orelse return;
    const max_i32 = std.math.maxInt(i32);
    const min_i32 = std.math.minInt(i32);
    var rect_args: [4]WlArgument = .{
        .{ .int = f64ToClampedI32(rect.x, min_i32, max_i32) },
        .{ .int = f64ToClampedI32(rect.y, min_i32, max_i32) },
        .{ .int = f64ToClampedI32(rect.width, 0, max_i32) },
        .{ .int = f64ToClampedI32(rect.height, 0, max_i32) },
    };
    state.client.marshal(
        text_input,
        protocol.text_input_set_cursor_rect,
        &rect_args,
    );
}

fn sendTextInputCommit(state: *State) void {
    const text_input = state.text_input orelse return;
    state.client.marshal(text_input, protocol.text_input_commit, null);
}

fn sendTextInputEnable(state: *State, entry: *const WindowEntry) void {
    const text_input = state.text_input orelse return;
    state.client.marshal(text_input, protocol.text_input_enable, null);

    var type_args: [2]WlArgument = .{
        .{ .uint = encodeContentHint(entry.text_input_config) },
        .{ .uint = encodeContentPurpose(entry.text_input_config) },
    };
    state.client.marshal(
        text_input,
        protocol.text_input_set_content_type,
        &type_args,
    );

    if (entry.cursor_rect) |rect| sendTextInputCursorRect(state, rect);
    sendTextInputCommit(state);
}

fn sendTextInputDisable(state: *State) void {
    const text_input = state.text_input orelse return;
    state.client.marshal(text_input, protocol.text_input_disable, null);
    sendTextInputCommit(state);
}

fn snapToUtf8Boundary(text: []const u8, index: usize) usize {
    var pos = @min(index, text.len);
    while (pos > 0 and pos < text.len and (text[pos] & 0xC0) == 0x80)
        pos -= 1;

    return pos;
}

fn parsePreeditCursor(
    text: []const u8,
    raw_begin: i32,
    raw_end: i32,
) ?PreeditCursor {
    if (text.len == 0) return null;
    if (raw_begin == -1 and raw_end == -1) return null;

    const raw_b: usize = if (raw_begin <= 0) 0 else @intCast(raw_begin);
    const raw_e: usize = if (raw_end <= 0) 0 else @intCast(raw_end);

    return .{
        .begin = snapToUtf8Boundary(text, raw_b),
        .end = snapToUtf8Boundary(text, raw_e),
    };
}

fn onTextInputEvent(
    impl: ?*const anyopaque,
    _: ?*anyopaque,
    opcode: u32,
    _: *const WlMessage,
    args: [*]const WlArgument,
) callconv(.c) c_int {
    const mutable_raw = @constCast(impl orelse return 0);
    const state: *State = @ptrCast(@alignCast(mutable_raw));

    if (opcode == protocol.text_input_event_enter) {
        const surface_obj = args[0].object orelse return 0;
        const win_id = state.findWindowBySurface(@ptrCast(surface_obj)) orelse
            return 0;

        if (state.text_input_window) |prev| state.clearActivePreedit(prev);
        state.pending_text_input.reset(state.allocator);
        state.text_input_has_preedit = false;
        state.text_input_window = win_id;

        if (state.windows.get(win_id)) |entry_ptr| {
            if (entry_ptr.*.text_input_enabled)
                sendTextInputEnable(state, entry_ptr.*);
        }
    } else if (opcode == protocol.text_input_event_leave) {
        const surface_obj = args[0].object orelse return 0;
        const leaving_win = state.findWindowBySurface(@ptrCast(surface_obj)) orelse return 0;

        if (state.text_input_window) |current| {
            if (current.eql(leaving_win)) {
                state.pending_text_input.reset(state.allocator);
                state.text_input_window = null;
                state.clearActivePreedit(current);
            }
        }
    } else if (opcode == protocol.text_input_event_preedit) {
        const raw = if (args[0].string) |ptr| std.mem.span(ptr) else "";
        const text = if (std.unicode.utf8ValidateSlice(raw)) raw else "";
        state.pending_text_input.setPreedit(
            state.allocator,
            text,
            args[1].int,
            args[2].int,
        ) catch {
            state.allocation_failed = true;
            return 0;
        };
    } else if (opcode == protocol.text_input_event_commit) {
        const raw = if (args[0].string) |ptr| std.mem.span(ptr) else "";
        const text = if (std.unicode.utf8ValidateSlice(raw)) raw else "";
        state.pending_text_input.setCommit(state.allocator, text) catch {
            state.allocation_failed = true;
            return 0;
        };
    } else if (opcode == protocol.text_input_event_done) {
        const win_id = state.text_input_window orelse {
            state.pending_text_input.reset(state.allocator);
            return 0;
        };
        const entry_ptr = state.windows.get(win_id) orelse {
            state.pending_text_input.reset(state.allocator);
            return 0;
        };
        if (!entry_ptr.*.text_input_enabled) {
            state.pending_text_input.reset(state.allocator);
            return 0;
        }

        const commit_text = state.pending_text_input.commit_text;
        const has_commit = state.pending_text_input.has_commit and
            commit_text.len > 0;
        state.pending_text_input.commit_text = &.{};
        state.pending_text_input.has_commit = false;

        const preedit_text = state.pending_text_input.preedit_text;
        const preedit_begin = state.pending_text_input.preedit_cursor_begin;
        const preedit_end = state.pending_text_input.preedit_cursor_end;
        const has_new_preedit = state.pending_text_input.has_preedit and
            preedit_text.len > 0;
        state.pending_text_input.preedit_text = &.{};
        state.pending_text_input.has_preedit = false;
        state.pending_text_input.preedit_cursor_begin = 0;
        state.pending_text_input.preedit_cursor_end = 0;

        // Per zwp_text_input_v3.done, clear active preedit before inserting
        // committed text; direct preedit updates without a commit replace in place.
        if (state.text_input_has_preedit and (has_commit or !has_new_preedit))
            state.clearActivePreedit(win_id);

        if (has_commit) {
            state.enqueueEvent(.{
                .text_committed = .{
                    .window = win_id,
                    .text = commit_text,
                },
            });
        } else if (commit_text.len > 0) {
            state.allocator.free(commit_text);
        }

        if (has_new_preedit) {
            state.text_input_has_preedit = true;
            state.enqueueEvent(.{
                .text_preedit = .{
                    .window = win_id,
                    .text = preedit_text,
                    .cursor = parsePreeditCursor(
                        preedit_text,
                        preedit_begin,
                        preedit_end,
                    ),
                },
            });
        } else if (preedit_text.len > 0) {
            state.allocator.free(preedit_text);
        }
    }

    return 0;
}

test "parsePreeditCursor and f64ToClampedI32 handle edge cases" {
    try std.testing.expectEqual(
        @as(?PreeditCursor, null),
        parsePreeditCursor("abc", -1, -1),
    );
    try std.testing.expectEqual(
        @as(?PreeditCursor, null),
        parsePreeditCursor("", 0, 0),
    );
    try std.testing.expectEqual(
        @as(?PreeditCursor, .{
            .begin = 0,
            .end = 3,
        }),
        parsePreeditCursor("あいう", 2, 5),
    );
    try std.testing.expectEqual(
        @as(?PreeditCursor, .{
            .begin = 9,
            .end = 9,
        }),
        parsePreeditCursor("あいう", 99, 99),
    );

    try std.testing.expectEqual(
        @as(i32, 0),
        f64ToClampedI32(std.math.nan(f64), -100, 100),
    );
    try std.testing.expectEqual(
        @as(i32, 0),
        f64ToClampedI32(std.math.inf(f64), -100, 100),
    );
    try std.testing.expectEqual(
        @as(i32, 0),
        f64ToClampedI32(-5.4, 0, 100),
    );
    try std.testing.expectEqual(
        @as(i32, 43),
        f64ToClampedI32(42.6, -100, 100),
    );
}

test "encodeContentHint adds hidden_text and sensitive_data for password and pin" {
    const pw_hint = encodeContentHint(.{
        .purpose = .password,
        .multiline = false,
        .completion = false,
        .spellcheck = false,
        .auto_capitalization = .none,
    });
    const required_secret = protocol.content_hint_hidden_text |
        protocol.content_hint_sensitive_data;
    try std.testing.expectEqual(required_secret, pw_hint & required_secret);
    try std.testing.expectEqual(
        protocol.content_purpose_password,
        encodeContentPurpose(.{ .purpose = .password }),
    );

    const pin_hint = encodeContentHint(.{ .purpose = .pin });
    try std.testing.expectEqual(required_secret, pin_hint & required_secret);
    try std.testing.expectEqual(
        protocol.content_purpose_pin,
        encodeContentPurpose(.{ .purpose = .pin }),
    );

    const rich_hint = encodeContentHint(.{
        .purpose = .email,
        .multiline = true,
        .completion = true,
        .spellcheck = true,
        .auto_capitalization = .words,
    });
    const expected_rich = protocol.content_hint_multiline |
        protocol.content_hint_completion |
        protocol.content_hint_spellcheck |
        protocol.content_hint_titlecase;
    try std.testing.expectEqual(expected_rich, rich_hint);
    try std.testing.expectEqual(
        protocol.content_purpose_email,
        encodeContentPurpose(.{ .purpose = .email }),
    );
}

fn mapPointerButton(raw_button: u32) PointerButton {
    return switch (raw_button) {
        protocol.evdev_btn_left => .left,
        protocol.evdev_btn_right => .right,
        protocol.evdev_btn_middle => .middle,
        protocol.evdev_btn_side => .back,
        protocol.evdev_btn_extra => .forward,
        else => .other,
    };
}

fn applyDefaultCursor(state: *State, serial: u32) void {
    const pointer = state.pointer orelse return;
    if (state.cursor_shape_manager) |mgr| {
        if (state.cursor_shape_device == null) {
            var args: [2]WlArgument = .{
                .{ .new_id = 0 },
                .{ .object = @ptrCast(pointer) },
            };
            state.cursor_shape_device = state.client.marshalConstructor(
                mgr,
                protocol.cursor_shape_mgr_get_pointer,
                &state.client.tables.cursor_shape_device,
                &args,
            ) catch null;
        }
        if (state.cursor_shape_device) |device| {
            var shape_args: [2]WlArgument = .{
                .{ .uint = serial },
                .{ .uint = protocol.cursor_shape_default },
            };
            state.client.marshal(
                device,
                protocol.cursor_shape_device_set_shape,
                &shape_args,
            );
            return;
        }
    }

    if (!state.fallback_cursor_tried) {
        state.fallback_cursor_tried = true;
        if (state.compositor) |compositor| {
            if (state.shm) |shm| {
                state.fallback_cursor = FallbackCursor.init(
                    &state.client,
                    compositor,
                    shm,
                ) catch null;
            }
        }
    }
    if (state.fallback_cursor) |*cursor|
        cursor.applyDefault(&state.client, pointer, serial);
}

fn onPointerEvent(
    impl: ?*const anyopaque,
    target: ?*anyopaque,
    opcode: u32,
    _: *const WlMessage,
    args: [*]const WlArgument,
) callconv(.c) c_int {
    const mutable_raw = @constCast(impl orelse return 0);
    const state: *State = @ptrCast(@alignCast(mutable_raw));
    const pointer: *WlProxy = @ptrCast(target orelse return 0);
    const version = state.client.proxyGetVersion(pointer);

    if (opcode == protocol.wl_pointer_event_enter) {
        const surface_obj = args[1].object orelse return 0;
        const surface: *WlProxy = @ptrCast(surface_obj);
        const win_id = state.findWindowBySurface(surface) orelse return 0;
        const entry_ptr = state.windows.get(win_id) orelse return 0;
        const entry = entry_ptr.*;

        if (state.pointer_window) |prev| {
            if (!prev.eql(win_id)) {
                state.flushPointerMove();
                state.flushPendingWheel();
                state.enqueueEvent(.{ .pointer_left = prev });
            }
        }

        state.pointer_window = win_id;
        state.pointer_enter_serial = args[0].uint;
        state.pointer_position = .{
            .x = protocol.wlFixedToF64(args[2].fixed),
            .y = protocol.wlFixedToF64(args[3].fixed),
        };
        state.pending_wheel.reset();
        // Entering delivers a position, so the next move waits a refresh.
        entry.moves.held = false;
        entry.moves.last_delivery_ns = monotonicNowNs();
        entry.moves.samples.clearRetainingCapacity();
        if (entry.pointer_locked)
            hideCursor(state)
        else
            applyDefaultCursor(state, args[0].uint);
        state.enqueueEvent(.{
            .pointer_entered = .{
                .window = win_id,
                .position = state.pointer_position,
            },
        });
    } else if (opcode == protocol.wl_pointer_event_leave) {
        const surface_obj = args[1].object orelse return 0;
        const leaving_win = state.findWindowBySurface(@ptrCast(surface_obj)) orelse
            return 0;

        if (state.pointer_window) |current| {
            if (current.eql(leaving_win)) {
                state.flushPointerMove();
                state.flushPendingWheel();
                state.pointer_window = null;
                state.enqueueEvent(.{ .pointer_left = current });
            }
        }
    } else if (opcode == protocol.wl_pointer_event_motion) {
        const entry = state.pointerEntry() orelse return 0;
        state.pointer_position = .{
            .x = protocol.wlFixedToF64(args[1].fixed),
            .y = protocol.wlFixedToF64(args[2].fixed),
        };
        state.notePointerMove(entry, .{
            .position = state.pointer_position,
            .time_us = @as(u64, args[0].uint) * std.time.us_per_ms,
        });
    } else if (opcode == protocol.wl_pointer_event_button) {
        const win_id = state.pointer_window orelse return 0;
        state.flushPointerMove();
        const raw_button = args[2].uint;
        const raw_state = args[3].uint;
        const button_state: ButtonState =
            if (raw_state == protocol.pointer_button_pressed)
                .pressed
            else
                .released;

        if (button_state == .pressed) {
            state.last_input_serial = args[0].uint;
            state.last_input_window = win_id;
        }

        state.enqueueEvent(.{
            .pointer_button = .{
                .window = win_id,
                .position = state.pointer_position,
                .button = mapPointerButton(raw_button),
                .state = button_state,
                .raw_button = raw_button,
            },
        });
    } else if (opcode == protocol.wl_pointer_event_axis) {
        if (state.pointer_window == null) return 0;
        const axis = args[1].uint;
        const delta = protocol.wlFixedToF64(args[2].fixed);
        if (axis == protocol.pointer_axis_vertical) {
            state.pending_wheel.pixel_dy += delta;
            state.pending_wheel.has_pixel = true;
        } else if (axis == protocol.pointer_axis_horizontal) {
            state.pending_wheel.pixel_dx += delta;
            state.pending_wheel.has_pixel = true;
        }
        if (version < 5) state.flushPendingWheel();
    } else if (opcode == protocol.wl_pointer_event_axis_source) {
        state.pending_wheel.source = args[0].uint;
    } else if (opcode == protocol.wl_pointer_event_axis_disc) {
        if (state.pointer_window == null) return 0;
        const axis = args[0].uint;
        const discrete = args[1].int;
        if (axis == protocol.pointer_axis_vertical) {
            state.pending_wheel.v120_dy += discrete * 120;
            state.pending_wheel.has_v120 = true;
        } else if (axis == protocol.pointer_axis_horizontal) {
            state.pending_wheel.v120_dx += discrete * 120;
            state.pending_wheel.has_v120 = true;
        }
    } else if (opcode == protocol.wl_pointer_event_axis_v120) {
        if (state.pointer_window == null) return 0;
        const axis = args[0].uint;
        const value120 = args[1].int;
        if (axis == protocol.pointer_axis_vertical) {
            state.pending_wheel.v120_dy += value120;
            state.pending_wheel.has_v120 = true;
        } else if (axis == protocol.pointer_axis_horizontal) {
            state.pending_wheel.v120_dx += value120;
            state.pending_wheel.has_v120 = true;
        }
    } else if (opcode == protocol.wl_pointer_event_frame) {
        state.flushPendingWheel();
    }

    return 0;
}

fn onRelativePointerEvent(
    impl: ?*const anyopaque,
    _: ?*anyopaque,
    opcode: u32,
    _: *const WlMessage,
    args: [*]const WlArgument,
) callconv(.c) c_int {
    if (opcode != protocol.relative_pointer_event_motion) return 0;

    const mutable_raw = @constCast(impl orelse return 0);
    const state: *State = @ptrCast(@alignCast(mutable_raw));
    const entry = state.pointerEntry() orelse return 0;
    if (entry.relative_mode == .off) return 0;

    const time_us = (@as(u64, args[0].uint) << 32) | args[1].uint;
    state.enqueueEvent(.{
        .pointer_relative = .{
            .window = entry.id,
            .delta = .{
                .x = protocol.wlFixedToF64(args[2].fixed),
                .y = protocol.wlFixedToF64(args[3].fixed),
            },
            .unaccelerated = .{
                .x = protocol.wlFixedToF64(args[4].fixed),
                .y = protocol.wlFixedToF64(args[5].fixed),
            },
            .time_us = time_us,
        },
    });

    return 0;
}

fn onLockedPointerEvent(
    impl: ?*const anyopaque,
    _: ?*anyopaque,
    opcode: u32,
    _: *const WlMessage,
    _: [*]const WlArgument,
) callconv(.c) c_int {
    const mutable_raw = @constCast(impl orelse return 0);
    const entry: *WindowEntry = @ptrCast(@alignCast(mutable_raw));

    if (opcode == protocol.locked_pointer_event_locked) {
        entry.pointer_locked = true;
        const win_id = entry.state.pointer_window orelse return 0;
        if (win_id.eql(entry.id)) hideCursor(entry.state);
    } else if (opcode == protocol.locked_pointer_event_unlocked) {
        entry.pointer_locked = false;
        showCursorOver(entry.state, entry);
    }

    return 0;
}
