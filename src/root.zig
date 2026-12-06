const builtin = @import("builtin");
const std = @import("std");

const slot_map = @import("slot_map.zig");
pub const types = @import("types.zig");
pub const AutoCapitalization = types.AutoCapitalization;
pub const ButtonState = types.ButtonState;
pub const computePixelSize = types.computePixelSize;
pub const Error = types.Error;
pub const Event = types.Event;
pub const FocusChanged = types.FocusChanged;
pub const KeyEvent = types.KeyEvent;
pub const KeyState = types.KeyState;
pub const LogicalKey = types.LogicalKey;
pub const MacosHandle = types.MacosHandle;
pub const MaximizedChanged = types.MaximizedChanged;
pub const Metrics = types.Metrics;
pub const MetricsChanged = types.MetricsChanged;
pub const Modifiers = types.Modifiers;
pub const NamedKey = types.NamedKey;
pub const NativeHandle = types.NativeHandle;
pub const PhysicalKey = types.PhysicalKey;
pub const PixelSize = types.PixelSize;
pub const Point = types.Point;
pub const PointerButton = types.PointerButton;
pub const PointerButtonEvent = types.PointerButtonEvent;
pub const PointerEvent = types.PointerEvent;
pub const PointerSample = types.PointerSample;
pub const PointerWheelEvent = types.PointerWheelEvent;
pub const PreeditCursor = types.PreeditCursor;
pub const Rect = types.Rect;
pub const RelativeMotion = types.RelativeMotion;
pub const RelativePointer = types.RelativePointer;
pub const ResizeEdge = types.ResizeEdge;
pub const Size = types.Size;
pub const TextCommitEvent = types.TextCommitEvent;
pub const TextInputConfig = types.TextInputConfig;
pub const TextInputPurpose = types.TextInputPurpose;
pub const TextPreeditEvent = types.TextPreeditEvent;
pub const WaylandHandle = types.WaylandHandle;
pub const WheelUnit = types.WheelUnit;
pub const WindowConfig = types.WindowConfig;
pub const WindowId = types.WindowId;
pub const WindowsHandle = types.WindowsHandle;
const waker_mod = @import("waker.zig");
pub const Waker = waker_mod.Waker;
const wayland_backend = @import("wayland/backend.zig");
const wayland_cursor = @import("wayland/cursor.zig");
const wayland_protocol = @import("wayland/protocol.zig");
const wayland_xkb = @import("wayland/xkb.zig");
const wire_test = @import("wayland/wire_test.zig");

const Impl = union(enum) {
    unsupported: void,
    wayland: wayland_backend.Backend,
};

pub const App = struct {
    impl: Impl,

    pub fn init(allocator: std.mem.Allocator) Error!App {
        if (builtin.os.tag == .linux) {
            return .{
                .impl = .{ .wayland = try wayland_backend.Backend.init(allocator) },
            };
        }

        return error.UnsupportedPlatform;
    }

    pub fn initWaylandFd(allocator: std.mem.Allocator, fd: c_int) Error!App {
        if (builtin.os.tag == .linux) {
            return .{
                .impl = .{
                    .wayland = try wayland_backend.Backend.initWithFd(allocator, fd),
                },
            };
        }

        return error.UnsupportedPlatform;
    }

    pub fn deinit(self: *App) void {
        switch (self.impl) {
            .unsupported => {},
            .wayland => |*backend| backend.deinit(),
        }
    }

    pub fn waker(self: *const App) Waker {
        return switch (self.impl) {
            .unsupported => .{ .fd = -1 },
            .wayland => |*backend| backend.waker(),
        };
    }

    pub fn quit(self: *App) void {
        switch (self.impl) {
            .unsupported => {},
            .wayland => |*backend| backend.quit(),
        }
    }

    pub fn createWindow(self: *App, config: WindowConfig) Error!WindowId {
        return switch (self.impl) {
            .unsupported => error.UnsupportedPlatform,
            .wayland => |*backend| backend.createWindow(config),
        };
    }

    pub fn closeWindow(self: *App, id: WindowId) Error!void {
        return switch (self.impl) {
            .unsupported => error.UnsupportedPlatform,
            .wayland => |*backend| backend.closeWindow(id),
        };
    }

    pub fn requestFrame(self: *App, id: WindowId) Error!void {
        return switch (self.impl) {
            .unsupported => error.UnsupportedPlatform,
            .wayland => |*backend| backend.requestFrame(id),
        };
    }

    pub fn metrics(self: *const App, id: WindowId) Error!Metrics {
        return switch (self.impl) {
            .unsupported => error.UnsupportedPlatform,
            .wayland => |*backend| backend.metrics(id),
        };
    }

    pub fn nativeHandle(self: *const App, id: WindowId) Error!NativeHandle {
        return switch (self.impl) {
            .unsupported => error.UnsupportedPlatform,
            .wayland => |*backend| backend.nativeHandle(id),
        };
    }

    pub fn beginTextInput(
        self: *App,
        id: WindowId,
        config: TextInputConfig,
    ) Error!void {
        return switch (self.impl) {
            .unsupported => error.UnsupportedPlatform,
            .wayland => |*backend| backend.beginTextInput(id, config),
        };
    }

    pub fn endTextInput(self: *App, id: WindowId) Error!void {
        return switch (self.impl) {
            .unsupported => error.UnsupportedPlatform,
            .wayland => |*backend| backend.endTextInput(id),
        };
    }

    pub fn setCursorRect(self: *App, id: WindowId, rect: Rect) Error!void {
        return switch (self.impl) {
            .unsupported => error.UnsupportedPlatform,
            .wayland => |*backend| backend.setCursorRect(id, rect),
        };
    }

    /// Makes `pointer_moved` carry every position since its last delivery
    /// in `samples`, for drawing or gesture input. Off by default.
    pub fn setPointerHistory(self: *App, id: WindowId, keep: bool) Error!void {
        return switch (self.impl) {
            .unsupported => error.UnsupportedPlatform,
            .wayland => |*backend| backend.setPointerHistory(id, keep),
        };
    }

    /// Turns `pointer_relative` delivery on or off for a window, optionally
    /// locking the cursor in place, e.g. for a game camera. Fails with
    /// `error.MissingGlobal` when the compositor lacks the needed protocol.
    pub fn setRelativePointer(
        self: *App,
        id: WindowId,
        mode: RelativePointer,
    ) Error!void {
        return switch (self.impl) {
            .unsupported => error.UnsupportedPlatform,
            .wayland => |*backend| backend.setRelativePointer(id, mode),
        };
    }

    pub fn startMove(self: *App, id: WindowId) Error!void {
        return switch (self.impl) {
            .unsupported => error.UnsupportedPlatform,
            .wayland => |*backend| backend.startMove(id),
        };
    }

    pub fn startResize(
        self: *App,
        id: WindowId,
        edge: ResizeEdge,
    ) Error!void {
        return switch (self.impl) {
            .unsupported => error.UnsupportedPlatform,
            .wayland => |*backend| backend.startResize(id, edge),
        };
    }

    pub fn maximize(self: *App, id: WindowId) Error!void {
        return switch (self.impl) {
            .unsupported => error.UnsupportedPlatform,
            .wayland => |*backend| backend.maximize(id),
        };
    }

    pub fn unmaximize(self: *App, id: WindowId) Error!void {
        return switch (self.impl) {
            .unsupported => error.UnsupportedPlatform,
            .wayland => |*backend| backend.unmaximize(id),
        };
    }

    pub fn isMaximized(self: *const App, id: WindowId) Error!bool {
        return switch (self.impl) {
            .unsupported => error.UnsupportedPlatform,
            .wayland => |*backend| backend.isMaximized(id),
        };
    }

    pub fn minimize(self: *App, id: WindowId) Error!void {
        return switch (self.impl) {
            .unsupported => error.UnsupportedPlatform,
            .wayland => |*backend| backend.minimize(id),
        };
    }

    pub fn run(self: *App, handler: anytype) Error!void {
        return switch (self.impl) {
            .unsupported => error.UnsupportedPlatform,
            .wayland => |*backend| backend.run(self, handler),
        };
    }
};

test {
    _ = slot_map;
    _ = types;
    _ = waker_mod;
    _ = wayland_backend;
    _ = wayland_cursor;
    _ = wayland_protocol;
    _ = wayland_xkb;
    _ = wire_test;
    std.testing.refAllDecls(@This());
}
