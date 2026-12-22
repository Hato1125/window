const builtin = @import("builtin");
const std = @import("std");

const slot_map = @import("slot_map.zig");
pub const types = @import("types.zig");
pub const AutoCapitalization = types.AutoCapitalization;
pub const ButtonState = types.ButtonState;
pub const computePixelSize = types.computePixelSize;
pub const DragData = types.DragData;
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
pub const Monitor = types.Monitor;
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
const wayland_clipboard = @import("wayland/clipboard.zig");
const wayland_clipboard_test = @import("wayland/clipboard_test.zig");
const wayland_cursor = @import("wayland/cursor.zig");
const wayland_drag = @import("wayland/drag.zig");
const wayland_drag_test = @import("wayland/drag_test.zig");
const wayland_extension = @import("wayland/extension.zig");
const wayland_protocol = @import("wayland/protocol.zig");
const wayland_xkb = @import("wayland/xkb.zig");
const wire_test = @import("wayland/wire_test.zig");

pub const App = platform.App;
pub const Window = platform.Window;
// To add a kind of window that Wayland knows but this package does not.
pub const wayland = switch (builtin.os.tag) {
    .linux => wayland_extension,
    else => struct {},
};
const platform = switch (builtin.os.tag) {
    .linux => wayland_backend,
    else => @compileError("window supports only Linux for now"),
};

test {
    _ = slot_map;
    _ = types;
    _ = waker_mod;
    if (builtin.os.tag == .linux) {
        _ = wayland_backend;
        _ = wayland_clipboard;
        _ = wayland_clipboard_test;
        _ = wayland_cursor;
        _ = wayland_drag;
        _ = wayland_drag_test;
        _ = wayland_protocol;
        _ = wayland_xkb;
        _ = wire_test;
    }
    std.testing.refAllDecls(@This());
}
