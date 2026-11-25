const builtin = @import("builtin");
const std = @import("std");

const types = @import("../types.zig");
const LogicalKey = types.LogicalKey;
const Modifiers = types.Modifiers;
const NamedKey = types.NamedKey;
const PhysicalKey = types.PhysicalKey;

const XkbContext = opaque {};
const XkbKeymap = opaque {};
const XkbState = opaque {};

const xkb_keymap_format_text_v1: u32 = 1;
const xkb_state_mods_effective: u32 = 1 << 3;

pub const InitError = error{
    ContextCreationFailed,
    LibraryNotFound,
    SymbolNotFound,
    UnsupportedPlatform,
};

// zlinter-disable max_positional_args - libxkbcommon C ABI signature.
const UpdateMaskFn = *const fn (
    *XkbState,
    u32,
    u32,
    u32,
    u32,
    u32,
    u32,
) callconv(.c) u32;
// zlinter-enable max_positional_args

pub const Xkb = struct {
    handle: *anyopaque,
    context: *XkbContext,
    keymap: ?*XkbKeymap = null,
    state: ?*XkbState = null,

    contextUnref: *const fn (*XkbContext) callconv(.c) void,
    keymapNewFromString: *const fn (
        *XkbContext,
        [*:0]const u8,
        u32,
        u32,
    ) callconv(.c) ?*XkbKeymap,
    keymapUnref: *const fn (*XkbKeymap) callconv(.c) void,
    keymapKeyRepeats: *const fn (*XkbKeymap, u32) callconv(.c) c_int,
    keymapGetSymsByLevel: *const fn (
        *XkbKeymap,
        u32,
        u32,
        u32,
        *?[*]const u32,
    ) callconv(.c) c_int,
    stateNew: *const fn (*XkbKeymap) callconv(.c) ?*XkbState,
    stateUnref: *const fn (*XkbState) callconv(.c) void,
    stateUpdateMask: UpdateMaskFn,
    stateKeyGetLayout: *const fn (*XkbState, u32) callconv(.c) u32,
    stateModNameActive: *const fn (
        *XkbState,
        [*:0]const u8,
        u32,
    ) callconv(.c) c_int,
    stateKeyGetUtf8: *const fn (
        *XkbState,
        u32,
        [*]u8,
        usize,
    ) callconv(.c) c_int,
    keysymToUtf32: *const fn (u32) callconv(.c) u32,

    pub fn init() InitError!Xkb {
        if (builtin.os.tag != .linux) return error.UnsupportedPlatform;

        const handle = std.c.dlopen(
            "libxkbcommon.so.0",
            .{ .LAZY = true },
        ) orelse return error.LibraryNotFound;
        errdefer _ = std.c.dlclose(handle);

        const context_new = try loadSymbol(
            *const fn (u32) callconv(.c) ?*XkbContext,
            handle,
            "xkb_context_new",
        );
        const context_unref = try loadSymbol(
            *const fn (*XkbContext) callconv(.c) void,
            handle,
            "xkb_context_unref",
        );
        const keymap_from_names = try loadSymbol(
            *const fn (*XkbContext, ?*const anyopaque, u32) callconv(.c) ?*XkbKeymap,
            handle,
            "xkb_keymap_new_from_names",
        );
        const keymap_from_string = try loadSymbol(
            *const fn (*XkbContext, [*:0]const u8, u32, u32) callconv(.c) ?*XkbKeymap,
            handle,
            "xkb_keymap_new_from_string",
        );
        const keymap_unref = try loadSymbol(
            *const fn (*XkbKeymap) callconv(.c) void,
            handle,
            "xkb_keymap_unref",
        );
        const keymap_repeats = try loadSymbol(
            *const fn (*XkbKeymap, u32) callconv(.c) c_int,
            handle,
            "xkb_keymap_key_repeats",
        );
        const keymap_syms = try loadSymbol(
            *const fn (*XkbKeymap, u32, u32, u32, *?[*]const u32) callconv(.c) c_int,
            handle,
            "xkb_keymap_key_get_syms_by_level",
        );
        const state_new = try loadSymbol(
            *const fn (*XkbKeymap) callconv(.c) ?*XkbState,
            handle,
            "xkb_state_new",
        );
        const state_unref = try loadSymbol(
            *const fn (*XkbState) callconv(.c) void,
            handle,
            "xkb_state_unref",
        );
        const state_update = try loadSymbol(
            UpdateMaskFn,
            handle,
            "xkb_state_update_mask",
        );
        const state_layout = try loadSymbol(
            *const fn (*XkbState, u32) callconv(.c) u32,
            handle,
            "xkb_state_key_get_layout",
        );
        const state_mod_active = try loadSymbol(
            *const fn (*XkbState, [*:0]const u8, u32) callconv(.c) c_int,
            handle,
            "xkb_state_mod_name_is_active",
        );
        const state_key_utf8 = try loadSymbol(
            *const fn (*XkbState, u32, [*]u8, usize) callconv(.c) c_int,
            handle,
            "xkb_state_key_get_utf8",
        );
        const keysym_utf32 = try loadSymbol(
            *const fn (u32) callconv(.c) u32,
            handle,
            "xkb_keysym_to_utf32",
        );

        const context = context_new(0) orelse
            return error.ContextCreationFailed;
        errdefer context_unref(context);

        var xkb: Xkb = .{
            .handle = handle,
            .context = context,
            .contextUnref = context_unref,
            .keymapNewFromString = keymap_from_string,
            .keymapUnref = keymap_unref,
            .keymapKeyRepeats = keymap_repeats,
            .keymapGetSymsByLevel = keymap_syms,
            .stateNew = state_new,
            .stateUnref = state_unref,
            .stateUpdateMask = state_update,
            .stateKeyGetLayout = state_layout,
            .stateModNameActive = state_mod_active,
            .stateKeyGetUtf8 = state_key_utf8,
            .keysymToUtf32 = keysym_utf32,
        };

        if (keymap_from_names(context, null, 0)) |default_keymap| {
            if (state_new(default_keymap)) |default_state| {
                xkb.keymap = default_keymap;
                xkb.state = default_state;
            } else {
                keymap_unref(default_keymap);
            }
        }

        return xkb;
    }

    pub fn deinit(self: *Xkb) void {
        if (self.state) |state| self.stateUnref(state);
        if (self.keymap) |keymap| self.keymapUnref(keymap);
        self.contextUnref(self.context);
        if (builtin.os.tag == .linux) _ = std.c.dlclose(self.handle);
    }

    pub fn loadKeymapFd(self: *Xkb, fd: i32, size: u32) void {
        defer _ = std.os.linux.close(fd);
        if (size == 0) return;

        const mapped_rc = std.os.linux.mmap(
            null,
            size,
            .{ .READ = true },
            .{ .TYPE = .PRIVATE },
            fd,
            0,
        );
        if (std.os.linux.errno(mapped_rc) != .SUCCESS) return;
        const ptr: [*:0]const u8 = @ptrFromInt(mapped_rc);
        defer _ = std.os.linux.munmap(@ptrFromInt(mapped_rc), size);

        const next_keymap = self.keymapNewFromString(
            self.context,
            ptr,
            xkb_keymap_format_text_v1,
            0,
        ) orelse return;
        const next_state = self.stateNew(next_keymap) orelse {
            self.keymapUnref(next_keymap);
            return;
        };

        if (self.state) |old_state| self.stateUnref(old_state);
        if (self.keymap) |old_keymap| self.keymapUnref(old_keymap);
        self.keymap = next_keymap;
        self.state = next_state;
    }

    pub fn updateMask(
        self: *Xkb,
        depressed: u32,
        latched: u32,
        locked: u32,
        group: u32,
    ) Modifiers {
        const state = self.state orelse return .{};
        _ = self.stateUpdateMask(
            state,
            depressed,
            latched,
            locked,
            0,
            0,
            group,
        );

        return self.currentModifiers();
    }

    pub fn currentModifiers(self: *const Xkb) Modifiers {
        const state = self.state orelse return .{};

        return .{
            .shift = self.isModActive(state, "Shift"),
            .ctrl = self.isModActive(state, "Control"),
            .alt = self.isModActive(state, "Mod1"),
            .super = self.isModActive(state, "Mod4"),
            .caps_lock = self.isModActive(state, "Lock"),
            .num_lock = self.isModActive(state, "Mod2"),
        };
    }

    // Logical key is resolved at base level 0 (before Shift or other modifiers).
    pub fn translateLogical(self: *const Xkb, evdev_code: u32) LogicalKey {
        const keymap = self.keymap orelse return .{ .named = .unidentified };
        const state = self.state orelse return .{ .named = .unidentified };
        const xkb_code = evdev_code + 8;
        const layout = self.stateKeyGetLayout(state, xkb_code);

        var syms_ptr: ?[*]const u32 = null;
        const count = self.keymapGetSymsByLevel(
            keymap,
            xkb_code,
            layout,
            0,
            &syms_ptr,
        );
        if (count <= 0) return .{ .named = .unidentified };
        const syms = syms_ptr orelse return .{ .named = .unidentified };
        const sym = syms[0];

        if (mapNamedKeysym(sym)) |named| return .{ .named = named };

        const codepoint = self.keysymToUtf32(sym);
        if (codepoint >= 0x20 and
            codepoint != 0x7F and
            codepoint <= 0x10_FFFF)
            return .{ .character = @intCast(codepoint) };

        return .{ .named = .unidentified };
    }

    pub fn keyRepeats(self: *const Xkb, evdev_code: u32) bool {
        const keymap = self.keymap orelse return true;

        return self.keymapKeyRepeats(keymap, evdev_code + 8) != 0;
    }

    pub fn translateText(
        self: *const Xkb,
        evdev_code: u32,
        buffer: []u8,
    ) []const u8 {
        const state = self.state orelse return "";
        if (buffer.len == 0) return "";

        const written = self.stateKeyGetUtf8(
            state,
            evdev_code + 8,
            buffer.ptr,
            buffer.len,
        );
        if (written <= 0) return "";

        const len: usize = @intCast(written);
        if (len >= buffer.len) return "";

        const text = buffer[0..len];
        if (!std.unicode.utf8ValidateSlice(text)) return "";
        if (len == 1 and (text[0] < 0x20 or text[0] == 0x7F)) return "";

        return text;
    }

    fn isModActive(
        self: *const Xkb,
        state: *XkbState,
        name: [*:0]const u8,
    ) bool {
        return self.stateModNameActive(
            state,
            name,
            xkb_state_mods_effective,
        ) == 1;
    }
};

pub fn mapPhysicalKey(evdev_code: u32) PhysicalKey {
    return switch (evdev_code) {
        1 => .escape,
        2 => .digit_1,
        3 => .digit_2,
        4 => .digit_3,
        5 => .digit_4,
        6 => .digit_5,
        7 => .digit_6,
        8 => .digit_7,
        9 => .digit_8,
        10 => .digit_9,
        11 => .digit_0,
        12 => .minus,
        13 => .equal,
        14 => .backspace,
        15 => .tab,
        16 => .key_q,
        17 => .key_w,
        18 => .key_e,
        19 => .key_r,
        20 => .key_t,
        21 => .key_y,
        22 => .key_u,
        23 => .key_i,
        24 => .key_o,
        25 => .key_p,
        26 => .bracket_left,
        27 => .bracket_right,
        28 => .enter,
        29 => .control_left,
        30 => .key_a,
        31 => .key_s,
        32 => .key_d,
        33 => .key_f,
        34 => .key_g,
        35 => .key_h,
        36 => .key_j,
        37 => .key_k,
        38 => .key_l,
        39 => .semicolon,
        40 => .quote,
        41 => .backquote,
        42 => .shift_left,
        43 => .backslash,
        44 => .key_z,
        45 => .key_x,
        46 => .key_c,
        47 => .key_v,
        48 => .key_b,
        49 => .key_n,
        50 => .key_m,
        51 => .comma,
        52 => .period,
        53 => .slash,
        54 => .shift_right,
        56 => .alt_left,
        57 => .space,
        58 => .caps_lock,
        59 => .f1,
        60 => .f2,
        61 => .f3,
        62 => .f4,
        63 => .f5,
        64 => .f6,
        65 => .f7,
        66 => .f8,
        67 => .f9,
        68 => .f10,
        87 => .f11,
        88 => .f12,
        97 => .control_right,
        100 => .alt_right,
        102 => .home,
        103 => .arrow_up,
        104 => .page_up,
        105 => .arrow_left,
        106 => .arrow_right,
        107 => .end,
        108 => .arrow_down,
        109 => .page_down,
        110 => .insert,
        111 => .delete,
        125 => .meta_left,
        126 => .meta_right,
        else => .unidentified,
    };
}

fn mapNamedKeysym(keysym: u32) ?NamedKey {
    return switch (keysym) {
        0x0020 => .space,
        0xFF08 => .backspace,
        0xFF09 => .tab,
        0xFF0D => .enter,
        0xFF1B => .escape,
        0xFF50 => .home,
        0xFF51 => .arrow_left,
        0xFF52 => .arrow_up,
        0xFF53 => .arrow_right,
        0xFF54 => .arrow_down,
        0xFF55 => .page_up,
        0xFF56 => .page_down,
        0xFF57 => .end,
        0xFF63 => .insert,
        0xFFFF => .delete,
        0xFFBE => .f1,
        0xFFBF => .f2,
        0xFFC0 => .f3,
        0xFFC1 => .f4,
        0xFFC2 => .f5,
        0xFFC3 => .f6,
        0xFFC4 => .f7,
        0xFFC5 => .f8,
        0xFFC6 => .f9,
        0xFFC7 => .f10,
        0xFFC8 => .f11,
        0xFFC9 => .f12,
        0xFFE1, 0xFFE2 => .shift,
        0xFFE3, 0xFFE4 => .control,
        0xFFE5 => .caps_lock,
        0xFFE9, 0xFFEA => .alt,
        0xFFEB, 0xFFEC => .meta,
        else => null,
    };
}

fn loadSymbol(
    Symbol: type,
    handle: *anyopaque,
    name: [*:0]const u8,
) InitError!Symbol {
    const raw = std.c.dlsym(handle, name) orelse return error.SymbolNotFound;

    return @ptrCast(@alignCast(raw));
}

test "mapPhysicalKey translates standard evdev scancodes" {
    try std.testing.expectEqual(PhysicalKey.key_a, mapPhysicalKey(30));
    try std.testing.expectEqual(PhysicalKey.enter, mapPhysicalKey(28));
    try std.testing.expectEqual(PhysicalKey.shift_left, mapPhysicalKey(42));
    try std.testing.expectEqual(PhysicalKey.unidentified, mapPhysicalKey(9999));
}

test "Xkb resolves unmodified logical keys and repeat flags" {
    if (builtin.os.tag != .linux) return;

    var xkb = Xkb.init() catch return error.SkipZigTest;
    defer xkb.deinit();

    // Activate Shift (bit 0) and confirm logical key remains unmodified 'a'.
    const mods = xkb.updateMask(1, 0, 0, 0);
    try std.testing.expect(mods.shift);
    try std.testing.expectEqual(
        LogicalKey{ .character = 'a' },
        xkb.translateLogical(30),
    );
    try std.testing.expectEqual(
        LogicalKey{ .named = .enter },
        xkb.translateLogical(28),
    );
    try std.testing.expect(xkb.keyRepeats(30));
    try std.testing.expect(!xkb.keyRepeats(42));

    // Direct UTF-8 text reflects active Shift ('A'), while Enter is filtered.
    var utf8_buf: [64]u8 = @splat(0);
    try std.testing.expectEqualStrings("A", xkb.translateText(30, &utf8_buf));
    try std.testing.expectEqualStrings("", xkb.translateText(28, &utf8_buf));
}
