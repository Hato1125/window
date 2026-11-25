const builtin = @import("builtin");
const std = @import("std");

const protocol = @import("protocol.zig");
const Client = protocol.Client;
const WlArgument = protocol.WlArgument;
const WlProxy = protocol.WlProxy;
const types = @import("../types.zig");
const Error = types.Error;

const WlCursorTheme = opaque {};

const WlCursorImage = extern struct {
    width: u32,
    height: u32,
    hotspot_x: u32,
    hotspot_y: u32,
    delay: u32,
};

const WlCursor = extern struct {
    image_count: c_uint,
    images: [*]*WlCursorImage,
    name: [*:0]u8,
};

const default_cursor_size: c_int = 24;

const InitError = Error || error{ThemeLoadFailed};

pub const FallbackCursor = struct {
    handle: *anyopaque,
    theme: *WlCursorTheme,
    surface: *WlProxy,
    themeDestroy: *const fn (*WlCursorTheme) callconv(.c) void,
    themeGetCursor: *const fn (
        *WlCursorTheme,
        [*:0]const u8,
    ) callconv(.c) ?*WlCursor,
    imageGetBuffer: *const fn (*WlCursorImage) callconv(.c) ?*WlProxy,

    pub fn init(
        client: *const Client,
        compositor: *WlProxy,
        shm: *WlProxy,
    ) InitError!FallbackCursor {
        if (builtin.os.tag != .linux) return error.UnsupportedPlatform;

        const handle = std.c.dlopen(
            "libwayland-cursor.so.0",
            .{ .LAZY = true },
        ) orelse return error.LibraryNotFound;
        errdefer _ = std.c.dlclose(handle);

        const theme_load = try loadSymbol(
            *const fn (?[*:0]const u8, c_int, *WlProxy) callconv(.c) ?*WlCursorTheme,
            handle,
            "wl_cursor_theme_load",
        );
        const theme_destroy = try loadSymbol(
            *const fn (*WlCursorTheme) callconv(.c) void,
            handle,
            "wl_cursor_theme_destroy",
        );
        const theme_get_cursor = try loadSymbol(
            *const fn (*WlCursorTheme, [*:0]const u8) callconv(.c) ?*WlCursor,
            handle,
            "wl_cursor_theme_get_cursor",
        );
        const image_get_buffer = try loadSymbol(
            *const fn (*WlCursorImage) callconv(.c) ?*WlProxy,
            handle,
            "wl_cursor_image_get_buffer",
        );

        const theme = theme_load(null, default_cursor_size, shm) orelse
            return error.ThemeLoadFailed;
        errdefer theme_destroy(theme);

        var surf_args: [1]WlArgument = .{.{ .new_id = 0 }};
        const surface = try client.marshalConstructor(
            compositor,
            protocol.wl_compositor_create_surface,
            client.tables.core.wl_surface,
            &surf_args,
        );

        return .{
            .handle = handle,
            .theme = theme,
            .surface = surface,
            .themeDestroy = theme_destroy,
            .themeGetCursor = theme_get_cursor,
            .imageGetBuffer = image_get_buffer,
        };
    }

    pub fn deinit(self: *FallbackCursor, client: *const Client) void {
        client.marshalDestroy(self.surface, protocol.wl_surface_destroy);
        self.themeDestroy(self.theme);
        if (builtin.os.tag == .linux) _ = std.c.dlclose(self.handle);
    }

    pub fn applyDefault(
        self: *const FallbackCursor,
        client: *const Client,
        pointer: *WlProxy,
        serial: u32,
    ) void {
        const cursor = self.themeGetCursor(self.theme, "default") orelse
            self.themeGetCursor(self.theme, "left_ptr") orelse
            return;
        if (cursor.image_count == 0) return;

        const image = cursor.images[0];
        const buffer = self.imageGetBuffer(image) orelse return;

        var attach_args: [3]WlArgument = .{
            .{ .object = @ptrCast(buffer) },
            .{ .int = 0 },
            .{ .int = 0 },
        };
        client.marshal(self.surface, protocol.wl_surface_attach, &attach_args);

        var dmg_args: [4]WlArgument = .{
            .{ .int = 0 },
            .{ .int = 0 },
            .{ .int = @intCast(image.width) },
            .{ .int = @intCast(image.height) },
        };
        const dmg_opcode = if (client.proxyGetVersion(self.surface) >= 4)
            protocol.wl_surface_damage_buffer
        else
            protocol.wl_surface_damage;
        client.marshal(self.surface, dmg_opcode, &dmg_args);
        client.marshal(self.surface, protocol.wl_surface_commit, null);

        var set_args: [4]WlArgument = .{
            .{ .uint = serial },
            .{ .object = @ptrCast(self.surface) },
            .{ .int = @intCast(image.hotspot_x) },
            .{ .int = @intCast(image.hotspot_y) },
        };
        client.marshal(pointer, protocol.wl_pointer_set_cursor, &set_args);
    }
};

fn loadSymbol(
    Symbol: type,
    handle: *anyopaque,
    name: [*:0]const u8,
) Error!Symbol {
    const raw = std.c.dlsym(handle, name) orelse return error.SymbolNotFound;

    return @ptrCast(@alignCast(raw));
}
