const std = @import("std");

const root = @import("root.zig");
const Window = root.Window;

pub const Error = error{
    ConnectionFailed,
    LibraryNotFound,
    MissingGlobal,
    OutOfMemory,
    ProtocolError,
    SymbolNotFound,
    SystemResources,
};

/// What the user drags to another program.
pub const DragData = union(enum) {
    /// Absolute paths.
    files: []const []const u8,
};

/// A display that windows can be shown on.
pub const Monitor = enum(u32) { _ };

pub const WindowId = packed struct(u64) {
    index: u32,
    generation: u32,

    pub fn eql(self: WindowId, other: WindowId) bool {
        return self == other;
    }
};

pub const Point = struct {
    x: f64,
    y: f64,

    pub fn eql(self: Point, other: Point) bool {
        return self.x == other.x and self.y == other.y;
    }
};

pub const Size = struct {
    width: f64,
    height: f64,

    pub fn eql(self: Size, other: Size) bool {
        return self.width == other.width and self.height == other.height;
    }
};

pub const Rect = struct {
    x: f64,
    y: f64,
    width: f64,
    height: f64,

    pub fn eql(self: Rect, other: Rect) bool {
        return self.x == other.x and
            self.y == other.y and
            self.width == other.width and
            self.height == other.height;
    }
};

pub const PixelSize = struct {
    width: u32,
    height: u32,

    pub fn eql(self: PixelSize, other: PixelSize) bool {
        return self.width == other.width and self.height == other.height;
    }
};

pub const Metrics = struct {
    logical_size: Size,
    pixel_size: PixelSize,
    scale: f64,

    pub fn compute(logical_size: Size, scale: f64) Metrics {
        const safe_scale = if (scale > 0.0) scale else 1.0;
        const clamped_logical: Size = .{
            .width = @max(logical_size.width, 1.0),
            .height = @max(logical_size.height, 1.0),
        };

        return .{
            .logical_size = clamped_logical,
            .pixel_size = computePixelSize(clamped_logical, safe_scale),
            .scale = safe_scale,
        };
    }

    pub fn computeFractional120(
        logical_width: u32,
        logical_height: u32,
        scale_120: u32,
    ) Metrics {
        const width = @max(logical_width, 1);
        const height = @max(logical_height, 1);
        const numerator = @max(scale_120, 1);

        // Wayland fractional-scale-v1 specifies rounding halfway away from zero.
        const pixel_width: u32 = @intCast(
            (@as(u64, width) * numerator + 60) / 120,
        );
        const pixel_height: u32 = @intCast(
            (@as(u64, height) * numerator + 60) / 120,
        );

        return .{
            .logical_size = .{
                .width = @floatFromInt(width),
                .height = @floatFromInt(height),
            },
            .pixel_size = .{
                .width = @max(pixel_width, 1),
                .height = @max(pixel_height, 1),
            },
            .scale = @as(f64, @floatFromInt(numerator)) / 120.0,
        };
    }

    pub fn eql(self: Metrics, other: Metrics) bool {
        return self.logical_size.eql(other.logical_size) and
            self.pixel_size.eql(other.pixel_size) and
            self.scale == other.scale;
    }
};

pub fn computePixelSize(logical_size: Size, scale: f64) PixelSize {
    const safe_scale = if (scale > 0.0) scale else 1.0;
    const raw_width = @round(@max(logical_size.width, 1.0) * safe_scale);
    const raw_height = @round(@max(logical_size.height, 1.0) * safe_scale);

    return .{
        .width = @intFromFloat(@max(raw_width, 1.0)),
        .height = @intFromFloat(@max(raw_height, 1.0)),
    };
}

pub const WindowConfig = struct {
    title: [:0]const u8 = "kumiki",
    app_id: [:0]const u8 = "kumiki",
    width: u32 = 800,
    height: u32 = 600,
};

pub const WaylandHandle = struct {
    display: *anyopaque,
    surface: *anyopaque,
};

pub const WindowsHandle = struct {
    hwnd: *anyopaque,
    instance: *anyopaque,
};

pub const MacosHandle = struct {
    metal_layer: *anyopaque,
};

pub const NativeHandle = union(enum) {
    macos: MacosHandle,
    wayland: WaylandHandle,
    windows: WindowsHandle,
};

pub const MaximizedChanged = struct {
    window: Window,
    maximized: bool,
};

pub const MetricsChanged = struct {
    window: Window,
    metrics: Metrics,
};

pub const PointerButton = enum {
    back,
    forward,
    left,
    middle,
    other,
    right,
};

pub const ButtonState = enum {
    pressed,
    released,
};

pub const WheelUnit = enum {
    lines,
    pixels,
};

pub const ResizeEdge = enum {
    bottom,
    bottom_left,
    bottom_right,
    left,
    right,
    top,
    top_left,
    top_right,
};

pub const Modifiers = packed struct(u8) {
    shift: bool = false,
    ctrl: bool = false,
    alt: bool = false,
    super: bool = false,
    caps_lock: bool = false,
    num_lock: bool = false,
    _pad: u2 = 0,
};

pub const PhysicalKey = enum {
    alt_left,
    alt_right,
    arrow_down,
    arrow_left,
    arrow_right,
    arrow_up,
    backquote,
    backslash,
    backspace,
    bracket_left,
    bracket_right,
    caps_lock,
    comma,
    control_left,
    control_right,
    delete,
    digit_0,
    digit_1,
    digit_2,
    digit_3,
    digit_4,
    digit_5,
    digit_6,
    digit_7,
    digit_8,
    digit_9,
    end,
    enter,
    equal,
    escape,
    f1,
    f10,
    f11,
    f12,
    f2,
    f3,
    f4,
    f5,
    f6,
    f7,
    f8,
    f9,
    home,
    insert,
    key_a,
    key_b,
    key_c,
    key_d,
    key_e,
    key_f,
    key_g,
    key_h,
    key_i,
    key_j,
    key_k,
    key_l,
    key_m,
    key_n,
    key_o,
    key_p,
    key_q,
    key_r,
    key_s,
    key_t,
    key_u,
    key_v,
    key_w,
    key_x,
    key_y,
    key_z,
    meta_left,
    meta_right,
    minus,
    page_down,
    page_up,
    period,
    quote,
    semicolon,
    shift_left,
    shift_right,
    slash,
    space,
    tab,
    unidentified,
};

pub const NamedKey = enum {
    alt,
    arrow_down,
    arrow_left,
    arrow_right,
    arrow_up,
    backspace,
    caps_lock,
    control,
    delete,
    end,
    enter,
    escape,
    f1,
    f10,
    f11,
    f12,
    f2,
    f3,
    f4,
    f5,
    f6,
    f7,
    f8,
    f9,
    home,
    insert,
    meta,
    page_down,
    page_up,
    shift,
    space,
    tab,
    unidentified,
};

pub const LogicalKey = union(enum) {
    character: u21,
    named: NamedKey,
};

pub const KeyState = enum {
    pressed,
    released,
    repeated,
};

pub const KeyEvent = struct {
    window: Window,
    physical: PhysicalKey,
    logical: LogicalKey,
    state: KeyState,
    modifiers: Modifiers,
    raw_scancode: u32 = 0,
};

pub const FocusChanged = struct {
    window: Window,
    focused: bool,
};

pub const TextInputPurpose = enum {
    email,
    normal,
    number,
    password,
    phone,
    pin,
    url,
};

pub const AutoCapitalization = enum {
    all,
    none,
    sentences,
    words,
};

pub const TextInputConfig = struct {
    purpose: TextInputPurpose = .normal,
    multiline: bool = false,
    completion: bool = false,
    spellcheck: bool = false,
    auto_capitalization: AutoCapitalization = .none,
};

pub const PreeditCursor = struct {
    begin: usize,
    end: usize,

    pub fn eql(self: PreeditCursor, other: PreeditCursor) bool {
        return self.begin == other.begin and self.end == other.end;
    }
};

pub const TextCommitEvent = struct {
    window: Window,
    text: []const u8,
};

pub const TextPreeditEvent = struct {
    window: Window,
    text: []const u8,
    cursor: ?PreeditCursor = null,
};

pub const PointerSample = struct {
    position: Point,
    /// Compositor time; only the differences between samples are meaningful.
    time_us: u64,
};

pub const PointerEvent = struct {
    window: Window,
    position: Point,
    /// Every position since the last delivery, oldest first and ending at
    /// `position`. Empty unless the window keeps pointer history. Valid only
    /// during the handler call.
    samples: []const PointerSample = &.{},
};

pub const RelativeMotion = struct {
    window: Window,
    /// Movement with the compositor's pointer acceleration applied.
    delta: Point,
    /// Movement as the device reported it.
    unaccelerated: Point,
    time_us: u64,
};

pub const RelativePointer = enum {
    /// Delivers `pointer_relative` and holds the cursor still and hidden
    /// while the window has the pointer.
    locked,
    off,
    /// Delivers `pointer_relative` while the cursor keeps moving.
    on,
};

pub const PointerButtonEvent = struct {
    window: Window,
    position: Point,
    button: PointerButton,
    state: ButtonState,
    modifiers: Modifiers = .{},
    raw_button: u32 = 0,
};

pub const PointerWheelEvent = struct {
    window: Window,
    position: Point,
    delta_x: f64,
    delta_y: f64,
    unit: WheelUnit,
    modifiers: Modifiers = .{},
};

pub const Event = union(enum) {
    close_requested: Window,
    focus_changed: FocusChanged,
    frame: Window,
    key: KeyEvent,
    maximized_changed: MaximizedChanged,
    metrics_changed: MetricsChanged,
    /// Arrives once the compositor has told all about the monitor, also for
    /// each monitor there is when the app starts.
    monitor_added: Monitor,
    monitor_removed: Monitor,
    pointer_button: PointerButtonEvent,
    pointer_entered: PointerEvent,
    pointer_left: Window,
    /// Arrives at most about once per display refresh with the latest
    /// position. A held move is delivered before the window's next frame and
    /// before its next pointer or key event.
    pointer_moved: PointerEvent,
    /// Arrives for every movement while the window turns relative motion on.
    pointer_relative: RelativeMotion,
    pointer_wheel: PointerWheelEvent,
    quit_requested: void,
    text_committed: TextCommitEvent,
    text_preedit: TextPreeditEvent,
    wake: void,

    pub fn window(self: Event) ?Window {
        return switch (self) {
            .close_requested => |win| win,
            .focus_changed => |changed| changed.window,
            .frame => |win| win,
            .key => |ev| ev.window,
            .maximized_changed => |changed| changed.window,
            .metrics_changed => |changed| changed.window,
            .pointer_button => |ev| ev.window,
            .pointer_entered => |ev| ev.window,
            .pointer_left => |win| win,
            .pointer_moved => |ev| ev.window,
            .pointer_relative => |ev| ev.window,
            .pointer_wheel => |ev| ev.window,
            .text_committed => |ev| ev.window,
            .text_preedit => |ev| ev.window,
            .monitor_added,
            .monitor_removed,
            .quit_requested,
            .wake,
            => null,
        };
    }
};

test "fractional 120 pixel calculation rounds halfway away from zero" {
    const at_150 = Metrics.computeFractional120(101, 50, 180);
    try std.testing.expectEqual(@as(u32, 152), at_150.pixel_size.width);
    try std.testing.expectEqual(@as(u32, 75), at_150.pixel_size.height);
    try std.testing.expectEqual(@as(f64, 1.5), at_150.scale);

    const at_125 = Metrics.computeFractional120(800, 600, 150);
    try std.testing.expectEqual(@as(u32, 1000), at_125.pixel_size.width);
    try std.testing.expectEqual(@as(u32, 750), at_125.pixel_size.height);
    try std.testing.expectEqual(@as(f64, 1.25), at_125.scale);
}

test "integer scale pixel calculation" {
    const metrics = Metrics.compute(.{
        .width = 640.0,
        .height = 480.0,
    }, 2.0);
    try std.testing.expectEqual(@as(u32, 1280), metrics.pixel_size.width);
    try std.testing.expectEqual(@as(u32, 960), metrics.pixel_size.height);
    try std.testing.expectEqual(@as(f64, 2.0), metrics.scale);
}
