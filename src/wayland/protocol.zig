const std = @import("std");

const types = @import("../types.zig");
const Error = types.Error;

pub const WlDisplay = opaque {};
pub const WlObject = opaque {};
pub const WlProxy = opaque {};

pub const WlArray = extern struct {
    size: usize,
    alloc: usize,
    data: ?*anyopaque,
};

pub const WlArgument = extern union {
    array: ?*WlArray,
    fd: i32,
    fixed: i32,
    int: i32,
    new_id: u32,
    object: ?*WlObject,
    string: ?[*:0]const u8,
    uint: u32,
};

pub const WlMessage = extern struct {
    name: [*:0]const u8,
    signature: [*:0]const u8,
    types: [*]const ?*const WlInterface,
};

pub const WlInterface = extern struct {
    name: [*:0]const u8,
    version: c_int,
    method_count: c_int,
    methods: ?[*]const WlMessage,
    event_count: c_int,
    events: ?[*]const WlMessage,
};

pub const DispatcherFn = *const fn (
    ?*const anyopaque,
    ?*anyopaque,
    u32,
    *const WlMessage,
    [*]const WlArgument,
) callconv(.c) c_int;

pub const marshal_flag_destroy: u32 = 1;

pub const wl_display_get_registry: u32 = 1;
pub const wl_registry_bind: u32 = 0;

pub const wl_compositor_create_surface: u32 = 0;

pub const wl_surface_destroy: u32 = 0;
pub const wl_surface_attach: u32 = 1;
pub const wl_surface_damage: u32 = 2;
pub const wl_surface_frame: u32 = 3;
pub const wl_surface_commit: u32 = 6;
pub const wl_surface_set_buffer_scale: u32 = 8;
pub const wl_surface_damage_buffer: u32 = 9;

pub const wl_surface_event_enter: u32 = 0;
pub const wl_surface_event_leave: u32 = 1;
pub const surface_event_preferred_scale: u32 = 2;

pub const wl_output_release: u32 = 0;
pub const wl_output_event_mode: u32 = 1;
pub const wl_output_event_done: u32 = 2;
pub const wl_output_event_scale: u32 = 3;
pub const wl_output_event_name: u32 = 4;
pub const output_mode_current: u32 = 0x1;

pub const wl_seat_get_pointer: u32 = 0;
pub const wl_seat_get_keyboard: u32 = 1;
pub const wl_seat_release: u32 = 3;
pub const wl_seat_event_capabilities: u32 = 0;
pub const seat_capability_pointer: u32 = 1;
pub const seat_capability_keyboard: u32 = 2;

pub const wl_keyboard_release: u32 = 0;
pub const wl_keyboard_event_keymap: u32 = 0;
pub const wl_keyboard_event_enter: u32 = 1;
pub const wl_keyboard_event_leave: u32 = 2;
pub const wl_keyboard_event_key: u32 = 3;
pub const wl_keyboard_event_modifiers: u32 = 4;
pub const wl_keyboard_event_repeat: u32 = 5;

pub const keyboard_keymap_xkb_v1: u32 = 1;
pub const keyboard_key_released: u32 = 0;
pub const keyboard_key_pressed: u32 = 1;

pub const wl_pointer_set_cursor: u32 = 0;
pub const wl_pointer_release: u32 = 1;
pub const wl_pointer_event_enter: u32 = 0;
pub const wl_pointer_event_leave: u32 = 1;
pub const wl_pointer_event_motion: u32 = 2;
pub const wl_pointer_event_button: u32 = 3;
pub const wl_pointer_event_axis: u32 = 4;
pub const wl_pointer_event_frame: u32 = 5;
pub const wl_pointer_event_axis_source: u32 = 6;
pub const wl_pointer_event_axis_stop: u32 = 7;
pub const wl_pointer_event_axis_disc: u32 = 8;
pub const wl_pointer_event_axis_v120: u32 = 9;

pub const pointer_button_released: u32 = 0;
pub const pointer_button_pressed: u32 = 1;

pub const pointer_axis_vertical: u32 = 0;
pub const pointer_axis_horizontal: u32 = 1;

pub const pointer_axis_source_wheel: u32 = 0;
pub const pointer_axis_source_finger: u32 = 1;
pub const pointer_axis_source_cont: u32 = 2;
pub const pointer_axis_source_tilt: u32 = 3;

pub const data_manager_create_source: u32 = 0;
pub const data_manager_get_device: u32 = 1;

pub const data_source_offer: u32 = 0;
pub const data_source_destroy: u32 = 1;
pub const data_source_set_actions: u32 = 2;
pub const data_source_event_send: u32 = 1;
pub const data_source_event_cancelled: u32 = 2;
pub const data_source_event_dnd_finished: u32 = 4;

pub const dnd_action_copy: u32 = 1;

pub const data_device_start_drag: u32 = 0;
pub const data_device_set_selection: u32 = 1;
pub const data_device_release: u32 = 2;
pub const data_device_event_data_offer: u32 = 0;
pub const data_device_event_enter: u32 = 1;
pub const data_device_event_leave: u32 = 2;
pub const data_device_event_drop: u32 = 4;
pub const data_device_event_selection: u32 = 5;

pub const data_offer_receive: u32 = 1;
pub const data_offer_destroy: u32 = 2;
pub const data_offer_event_offer: u32 = 0;

pub const evdev_btn_left: u32 = 0x110;
pub const evdev_btn_right: u32 = 0x111;
pub const evdev_btn_middle: u32 = 0x112;
pub const evdev_btn_side: u32 = 0x113;
pub const evdev_btn_extra: u32 = 0x114;

pub fn wlFixedToF64(fixed: i32) f64 {
    return @as(f64, @floatFromInt(fixed)) / 256.0;
}

pub const xdg_wm_base_destroy: u32 = 0;
pub const xdg_wm_base_get_xdg_surface: u32 = 2;
pub const xdg_wm_base_pong: u32 = 3;
pub const xdg_wm_base_event_ping: u32 = 0;

pub const xdg_surface_destroy: u32 = 0;
pub const xdg_surface_get_toplevel: u32 = 1;
pub const xdg_surface_ack_configure: u32 = 4;
pub const xdg_surface_event_configure: u32 = 0;

pub const xdg_toplevel_destroy: u32 = 0;
pub const xdg_toplevel_set_title: u32 = 2;
pub const xdg_toplevel_set_app_id: u32 = 3;
pub const xdg_toplevel_move: u32 = 5;
pub const xdg_toplevel_resize: u32 = 6;
pub const xdg_toplevel_set_maximized: u32 = 9;
pub const xdg_toplevel_unset_maximized: u32 = 10;
pub const xdg_toplevel_set_minimized: u32 = 13;
pub const xdg_toplevel_event_configure: u32 = 0;
pub const xdg_toplevel_event_close: u32 = 1;

pub const xdg_toplevel_state_maximized: u32 = 1;

pub const xdg_resize_edge_top: u32 = 1;
pub const xdg_resize_edge_bottom: u32 = 2;
pub const xdg_resize_edge_left: u32 = 4;
pub const xdg_resize_edge_top_left: u32 = 5;
pub const xdg_resize_edge_bottom_left: u32 = 6;
pub const xdg_resize_edge_right: u32 = 8;
pub const xdg_resize_edge_top_right: u32 = 9;
pub const xdg_resize_edge_bottom_right: u32 = 10;

pub const fractional_manager_destroy: u32 = 0;
pub const fractional_manager_get_scale: u32 = 1;
pub const fractional_scale_destroy: u32 = 0;
pub const fractional_event_preferred: u32 = 0;

pub const viewporter_destroy: u32 = 0;
pub const viewporter_get_viewport: u32 = 1;
pub const viewport_destroy: u32 = 0;
pub const viewport_set_destination: u32 = 2;

pub const decoration_manager_destroy: u32 = 0;
pub const decoration_mgr_get_toplevel: u32 = 1;
pub const toplevel_decoration_destroy: u32 = 0;
pub const toplevel_decoration_set_mode: u32 = 1;
pub const decoration_mode_server_side: u32 = 2;

pub const cursor_shape_mgr_destroy: u32 = 0;
pub const cursor_shape_mgr_get_pointer: u32 = 1;
pub const cursor_shape_device_destroy: u32 = 0;
pub const cursor_shape_device_set_shape: u32 = 1;
pub const cursor_shape_default: u32 = 1;

pub const relative_pointer_mgr_destroy: u32 = 0;
pub const relative_pointer_mgr_get: u32 = 1;
pub const relative_pointer_destroy: u32 = 0;
pub const relative_pointer_event_motion: u32 = 0;

pub const pointer_constraints_destroy: u32 = 0;
pub const pointer_constraints_lock: u32 = 1;
pub const constraint_lifetime_persistent: u32 = 2;
pub const locked_pointer_destroy: u32 = 0;
pub const locked_pointer_event_locked: u32 = 0;
pub const locked_pointer_event_unlocked: u32 = 1;

pub const text_input_mgr_destroy: u32 = 0;
pub const text_input_mgr_get: u32 = 1;
pub const text_input_destroy: u32 = 0;
pub const text_input_enable: u32 = 1;
pub const text_input_disable: u32 = 2;
pub const text_input_set_content_type: u32 = 5;
pub const text_input_set_cursor_rect: u32 = 6;
pub const text_input_commit: u32 = 7;

pub const text_input_event_enter: u32 = 0;
pub const text_input_event_leave: u32 = 1;
pub const text_input_event_preedit: u32 = 2;
pub const text_input_event_commit: u32 = 3;
pub const text_input_event_delete: u32 = 4;
pub const text_input_event_done: u32 = 5;

pub const content_hint_completion: u32 = 0x1;
pub const content_hint_spellcheck: u32 = 0x2;
pub const content_hint_auto_cap: u32 = 0x4;
pub const content_hint_uppercase: u32 = 0x10;
pub const content_hint_titlecase: u32 = 0x20;
pub const content_hint_hidden_text: u32 = 0x40;
pub const content_hint_sensitive_data: u32 = 0x80;
pub const content_hint_multiline: u32 = 0x200;

pub const content_purpose_normal: u32 = 0;
pub const content_purpose_number: u32 = 3;
pub const content_purpose_phone: u32 = 4;
pub const content_purpose_url: u32 = 5;
pub const content_purpose_email: u32 = 6;
pub const content_purpose_password: u32 = 8;
pub const content_purpose_pin: u32 = 9;

// As long as the longest message that has no object arguments.
const null_types: [6]?*const WlInterface = .{
    null,
    null,
    null,
    null,
    null,
    null,
};

pub const CoreInterfaces = struct {
    wl_callback: *const WlInterface,
    wl_compositor: *const WlInterface,
    wl_data_device: *const WlInterface,
    wl_data_device_manager: *const WlInterface,
    wl_data_offer: *const WlInterface,
    wl_data_source: *const WlInterface,
    wl_keyboard: *const WlInterface,
    wl_output: *const WlInterface,
    wl_pointer: *const WlInterface,
    wl_registry: *const WlInterface,
    wl_seat: *const WlInterface,
    wl_shm: *const WlInterface,
    wl_surface: *const WlInterface,
};

pub const ProtocolTables = struct {
    core: CoreInterfaces,

    types_create_positioner: [1]?*const WlInterface,
    types_get_xdg_surface: [2]?*const WlInterface,
    types_get_toplevel: [1]?*const WlInterface,
    types_get_popup: [3]?*const WlInterface,
    types_set_parent: [1]?*const WlInterface,
    types_window_menu: [4]?*const WlInterface,
    types_move: [2]?*const WlInterface,
    types_resize: [3]?*const WlInterface,
    types_fullscreen: [1]?*const WlInterface,
    types_popup_seat: [2]?*const WlInterface,
    types_get_fractional: [2]?*const WlInterface,
    types_get_viewport: [2]?*const WlInterface,
    types_get_decoration: [2]?*const WlInterface,
    types_get_cursor_pointer: [2]?*const WlInterface,
    types_get_cursor_tablet: [2]?*const WlInterface,
    types_get_text_input: [2]?*const WlInterface,
    types_text_input_surface: [1]?*const WlInterface,
    types_get_relative_pointer: [2]?*const WlInterface,
    types_lock_pointer: [5]?*const WlInterface,

    wm_base_requests: [4]WlMessage,
    wm_base_events: [1]WlMessage,
    positioner_requests: [10]WlMessage,
    xdg_surface_requests: [5]WlMessage,
    xdg_surface_events: [1]WlMessage,
    xdg_toplevel_requests: [14]WlMessage,
    xdg_toplevel_events: [4]WlMessage,
    xdg_popup_requests: [3]WlMessage,
    xdg_popup_events: [3]WlMessage,
    fractional_mgr_requests: [2]WlMessage,
    fractional_requests: [1]WlMessage,
    fractional_events: [1]WlMessage,
    viewporter_requests: [2]WlMessage,
    viewport_requests: [3]WlMessage,
    decoration_mgr_requests: [2]WlMessage,
    decoration_requests: [3]WlMessage,
    decoration_events: [1]WlMessage,
    cursor_shape_mgr_requests: [3]WlMessage,
    cursor_shape_device_requests: [2]WlMessage,
    text_input_mgr_requests: [2]WlMessage,
    text_input_requests: [8]WlMessage,
    text_input_events: [6]WlMessage,
    relative_pointer_mgr_requests: [2]WlMessage,
    relative_pointer_requests: [1]WlMessage,
    relative_pointer_events: [1]WlMessage,
    // Only the requests in use; libwayland checks just the opcodes sent.
    pointer_constraints_requests: [2]WlMessage,
    locked_pointer_requests: [1]WlMessage,
    locked_pointer_events: [2]WlMessage,

    xdg_wm_base: WlInterface,
    xdg_positioner: WlInterface,
    xdg_surface: WlInterface,
    xdg_toplevel: WlInterface,
    xdg_popup: WlInterface,
    fractional_scale_manager: WlInterface,
    fractional_scale: WlInterface,
    viewporter: WlInterface,
    viewport: WlInterface,
    decoration_manager: WlInterface,
    toplevel_decoration: WlInterface,
    cursor_shape_manager: WlInterface,
    cursor_shape_device: WlInterface,
    text_input_manager: WlInterface,
    text_input: WlInterface,
    relative_pointer_manager: WlInterface,
    relative_pointer: WlInterface,
    pointer_constraints: WlInterface,
    locked_pointer: WlInterface,

    pub fn initInPlace(self: *ProtocolTables, core: CoreInterfaces) void {
        self.core = core;

        self.types_create_positioner = .{&self.xdg_positioner};
        self.types_get_xdg_surface = .{
            &self.xdg_surface,
            core.wl_surface,
        };
        self.types_get_toplevel = .{&self.xdg_toplevel};
        self.types_get_popup = .{
            &self.xdg_popup,
            &self.xdg_surface,
            &self.xdg_positioner,
        };
        self.types_set_parent = .{&self.xdg_toplevel};
        self.types_window_menu = .{
            core.wl_seat,
            null,
            null,
            null,
        };
        self.types_move = .{
            core.wl_seat,
            null,
        };
        self.types_resize = .{
            core.wl_seat,
            null,
            null,
        };
        self.types_fullscreen = .{core.wl_output};
        self.types_popup_seat = .{
            core.wl_seat,
            null,
        };
        self.types_get_fractional = .{
            &self.fractional_scale,
            core.wl_surface,
        };
        self.types_get_viewport = .{
            &self.viewport,
            core.wl_surface,
        };
        self.types_get_decoration = .{
            &self.toplevel_decoration,
            &self.xdg_toplevel,
        };
        self.types_get_cursor_pointer = .{
            &self.cursor_shape_device,
            core.wl_pointer,
        };
        self.types_get_cursor_tablet = .{
            &self.cursor_shape_device,
            null,
        };
        self.types_get_text_input = .{
            &self.text_input,
            core.wl_seat,
        };
        self.types_text_input_surface = .{core.wl_surface};
        self.types_get_relative_pointer = .{
            &self.relative_pointer,
            core.wl_pointer,
        };
        // The region is always null, so its interface is never needed.
        self.types_lock_pointer = .{
            &self.locked_pointer,
            core.wl_surface,
            core.wl_pointer,
            null,
            null,
        };

        self.wm_base_requests = .{
            msg("destroy", "", &null_types),
            msg("create_positioner", "n", &self.types_create_positioner),
            msg("get_xdg_surface", "no", &self.types_get_xdg_surface),
            msg("pong", "u", &null_types),
        };
        self.wm_base_events = .{
            msg("ping", "u", &null_types),
        };

        self.positioner_requests = .{
            msg("destroy", "", &null_types),
            msg("set_size", "ii", &null_types),
            msg("set_anchor_rect", "iiii", &null_types),
            msg("set_anchor", "u", &null_types),
            msg("set_gravity", "u", &null_types),
            msg("set_constraint_adjustment", "u", &null_types),
            msg("set_offset", "ii", &null_types),
            msg("set_reactive", "3", &null_types),
            msg("set_parent_size", "3ii", &null_types),
            msg("set_parent_configure", "3u", &null_types),
        };

        self.xdg_surface_requests = .{
            msg("destroy", "", &null_types),
            msg("get_toplevel", "n", &self.types_get_toplevel),
            msg("get_popup", "n?oo", &self.types_get_popup),
            msg("set_window_geometry", "iiii", &null_types),
            msg("ack_configure", "u", &null_types),
        };
        self.xdg_surface_events = .{
            msg("configure", "u", &null_types),
        };

        self.xdg_toplevel_requests = .{
            msg("destroy", "", &null_types),
            msg("set_parent", "?o", &self.types_set_parent),
            msg("set_title", "s", &null_types),
            msg("set_app_id", "s", &null_types),
            msg("show_window_menu", "ouii", &self.types_window_menu),
            msg("move", "ou", &self.types_move),
            msg("resize", "ouu", &self.types_resize),
            msg("set_max_size", "ii", &null_types),
            msg("set_min_size", "ii", &null_types),
            msg("set_maximized", "", &null_types),
            msg("unset_maximized", "", &null_types),
            msg("set_fullscreen", "?o", &self.types_fullscreen),
            msg("unset_fullscreen", "", &null_types),
            msg("set_minimized", "", &null_types),
        };
        self.xdg_toplevel_events = .{
            msg("configure", "iia", &null_types),
            msg("close", "", &null_types),
            msg("configure_bounds", "4ii", &null_types),
            msg("wm_capabilities", "5a", &null_types),
        };

        self.xdg_popup_requests = .{
            msg("destroy", "", &null_types),
            msg("grab", "ou", &self.types_popup_seat),
            msg("reposition", "3ou", &self.types_popup_seat),
        };
        self.xdg_popup_events = .{
            msg("configure", "iiii", &null_types),
            msg("popup_done", "", &null_types),
            msg("repositioned", "3u", &null_types),
        };

        self.fractional_mgr_requests = .{
            msg("destroy", "", &null_types),
            msg("get_fractional_scale", "no", &self.types_get_fractional),
        };
        self.fractional_requests = .{
            msg("destroy", "", &null_types),
        };
        self.fractional_events = .{
            msg("preferred_scale", "u", &null_types),
        };

        self.viewporter_requests = .{
            msg("destroy", "", &null_types),
            msg("get_viewport", "no", &self.types_get_viewport),
        };
        self.viewport_requests = .{
            msg("destroy", "", &null_types),
            msg("set_source", "ffff", &null_types),
            msg("set_destination", "ii", &null_types),
        };

        self.decoration_mgr_requests = .{
            msg("destroy", "", &null_types),
            msg("get_toplevel_decoration", "no", &self.types_get_decoration),
        };
        self.decoration_requests = .{
            msg("destroy", "", &null_types),
            msg("set_mode", "u", &null_types),
            msg("unset_mode", "", &null_types),
        };
        self.decoration_events = .{
            msg("configure", "u", &null_types),
        };

        self.cursor_shape_mgr_requests = .{
            msg("destroy", "", &null_types),
            msg("get_pointer", "no", &self.types_get_cursor_pointer),
            msg("get_tablet_tool_v2", "no", &self.types_get_cursor_tablet),
        };
        self.cursor_shape_device_requests = .{
            msg("destroy", "", &null_types),
            msg("set_shape", "uu", &null_types),
        };

        self.text_input_mgr_requests = .{
            msg("destroy", "", &null_types),
            msg("get_text_input", "no", &self.types_get_text_input),
        };
        self.text_input_requests = .{
            msg("destroy", "", &null_types),
            msg("enable", "", &null_types),
            msg("disable", "", &null_types),
            msg("set_surrounding_text", "sii", &null_types),
            msg("set_text_change_cause", "u", &null_types),
            msg("set_content_type", "uu", &null_types),
            msg("set_cursor_rectangle", "iiii", &null_types),
            msg("commit", "", &null_types),
        };
        self.text_input_events = .{
            msg("enter", "o", &self.types_text_input_surface),
            msg("leave", "o", &self.types_text_input_surface),
            msg("preedit_string", "?sii", &null_types),
            msg("commit_string", "?s", &null_types),
            msg("delete_surrounding_text", "uu", &null_types),
            msg("done", "u", &null_types),
        };

        self.relative_pointer_mgr_requests = .{
            msg("destroy", "", &null_types),
            msg("get_relative_pointer", "no", &self.types_get_relative_pointer),
        };
        self.relative_pointer_requests = .{
            msg("destroy", "", &null_types),
        };
        self.relative_pointer_events = .{
            msg("relative_motion", "uuffff", &null_types),
        };

        self.pointer_constraints_requests = .{
            msg("destroy", "", &null_types),
            msg("lock_pointer", "noo?ou", &self.types_lock_pointer),
        };
        self.locked_pointer_requests = .{
            msg("destroy", "", &null_types),
        };
        self.locked_pointer_events = .{
            msg("locked", "", &null_types),
            msg("unlocked", "", &null_types),
        };

        self.xdg_wm_base = iface(
            "xdg_wm_base",
            7,
            &self.wm_base_requests,
            &self.wm_base_events,
        );
        self.xdg_positioner = iface(
            "xdg_positioner",
            7,
            &self.positioner_requests,
            &.{},
        );
        self.xdg_surface = iface(
            "xdg_surface",
            7,
            &self.xdg_surface_requests,
            &self.xdg_surface_events,
        );
        self.xdg_toplevel = iface(
            "xdg_toplevel",
            7,
            &self.xdg_toplevel_requests,
            &self.xdg_toplevel_events,
        );
        self.xdg_popup = iface(
            "xdg_popup",
            7,
            &self.xdg_popup_requests,
            &self.xdg_popup_events,
        );
        self.fractional_scale_manager = iface(
            "wp_fractional_scale_manager_v1",
            1,
            &self.fractional_mgr_requests,
            &.{},
        );
        self.fractional_scale = iface(
            "wp_fractional_scale_v1",
            1,
            &self.fractional_requests,
            &self.fractional_events,
        );
        self.viewporter = iface(
            "wp_viewporter",
            1,
            &self.viewporter_requests,
            &.{},
        );
        self.viewport = iface(
            "wp_viewport",
            1,
            &self.viewport_requests,
            &.{},
        );
        self.decoration_manager = iface(
            "zxdg_decoration_manager_v1",
            2,
            &self.decoration_mgr_requests,
            &.{},
        );
        self.toplevel_decoration = iface(
            "zxdg_toplevel_decoration_v1",
            2,
            &self.decoration_requests,
            &self.decoration_events,
        );
        self.cursor_shape_manager = iface(
            "wp_cursor_shape_manager_v1",
            1,
            &self.cursor_shape_mgr_requests,
            &.{},
        );
        self.cursor_shape_device = iface(
            "wp_cursor_shape_device_v1",
            1,
            &self.cursor_shape_device_requests,
            &.{},
        );
        self.text_input_manager = iface(
            "zwp_text_input_manager_v3",
            1,
            &self.text_input_mgr_requests,
            &.{},
        );
        self.text_input = iface(
            "zwp_text_input_v3",
            1,
            &self.text_input_requests,
            &self.text_input_events,
        );
        self.relative_pointer_manager = iface(
            "zwp_relative_pointer_manager_v1",
            1,
            &self.relative_pointer_mgr_requests,
            &.{},
        );
        self.relative_pointer = iface(
            "zwp_relative_pointer_v1",
            1,
            &self.relative_pointer_requests,
            &self.relative_pointer_events,
        );
        self.pointer_constraints = iface(
            "zwp_pointer_constraints_v1",
            1,
            &self.pointer_constraints_requests,
            &.{},
        );
        self.locked_pointer = iface(
            "zwp_locked_pointer_v1",
            1,
            &self.locked_pointer_requests,
            &self.locked_pointer_events,
        );
    }
};

pub fn msg(
    name: [*:0]const u8,
    signature: [*:0]const u8,
    arg_types: []const ?*const WlInterface,
) WlMessage {
    return .{
        .name = name,
        .signature = signature,
        .types = arg_types.ptr,
    };
}

pub fn iface(
    name: [*:0]const u8,
    version: c_int,
    methods: []const WlMessage,
    events: []const WlMessage,
) WlInterface {
    return .{
        .name = name,
        .version = version,
        .method_count = @intCast(methods.len),
        .methods = if (methods.len > 0) methods.ptr else null,
        .event_count = @intCast(events.len),
        .events = if (events.len > 0) events.ptr else null,
    };
}

// zlinter-disable max_positional_args - libwayland-client C ABI signature.
const MarshalArrayFlagsFn = *const fn (
    *WlProxy,
    u32,
    ?*const WlInterface,
    u32,
    u32,
    ?[*]WlArgument,
) callconv(.c) ?*WlProxy;
// zlinter-enable max_positional_args

pub const Client = struct {
    handle: *anyopaque,
    tables: *ProtocolTables,

    displayConnect: *const fn (?[*:0]const u8) callconv(.c) ?*WlDisplay,
    displayConnectToFd: *const fn (c_int) callconv(.c) ?*WlDisplay,
    displayDisconnect: *const fn (*WlDisplay) callconv(.c) void,
    displayGetFd: *const fn (*WlDisplay) callconv(.c) c_int,
    displayDispatchPending: *const fn (*WlDisplay) callconv(.c) c_int,
    displayFlush: *const fn (*WlDisplay) callconv(.c) c_int,
    displayRoundtrip: *const fn (*WlDisplay) callconv(.c) c_int,
    displayPrepareRead: *const fn (*WlDisplay) callconv(.c) c_int,
    displayCancelRead: *const fn (*WlDisplay) callconv(.c) void,
    displayReadEvents: *const fn (*WlDisplay) callconv(.c) c_int,
    displayGetError: *const fn (*WlDisplay) callconv(.c) c_int,

    proxyMarshalArrayFlags: MarshalArrayFlagsFn,
    proxyDestroy: *const fn (*WlProxy) callconv(.c) void,
    proxyAddDispatcher: *const fn (
        *WlProxy,
        DispatcherFn,
        ?*const anyopaque,
        ?*anyopaque,
    ) callconv(.c) c_int,
    proxyGetVersion: *const fn (*WlProxy) callconv(.c) u32,

    pub fn load(allocator: std.mem.Allocator) Error!Client {
        const handle = std.c.dlopen(
            "libwayland-client.so.0",
            .{ .LAZY = true },
        ) orelse return error.LibraryNotFound;
        errdefer _ = std.c.dlclose(handle);

        const core: CoreInterfaces = .{
            .wl_callback = try loadSymbol(
                *const WlInterface,
                handle,
                "wl_callback_interface",
            ),
            .wl_compositor = try loadSymbol(
                *const WlInterface,
                handle,
                "wl_compositor_interface",
            ),
            .wl_data_device = try loadSymbol(
                *const WlInterface,
                handle,
                "wl_data_device_interface",
            ),
            .wl_data_device_manager = try loadSymbol(
                *const WlInterface,
                handle,
                "wl_data_device_manager_interface",
            ),
            .wl_data_offer = try loadSymbol(
                *const WlInterface,
                handle,
                "wl_data_offer_interface",
            ),
            .wl_data_source = try loadSymbol(
                *const WlInterface,
                handle,
                "wl_data_source_interface",
            ),
            .wl_keyboard = try loadSymbol(
                *const WlInterface,
                handle,
                "wl_keyboard_interface",
            ),
            .wl_output = try loadSymbol(
                *const WlInterface,
                handle,
                "wl_output_interface",
            ),
            .wl_pointer = try loadSymbol(
                *const WlInterface,
                handle,
                "wl_pointer_interface",
            ),
            .wl_registry = try loadSymbol(
                *const WlInterface,
                handle,
                "wl_registry_interface",
            ),
            .wl_seat = try loadSymbol(
                *const WlInterface,
                handle,
                "wl_seat_interface",
            ),
            .wl_shm = try loadSymbol(
                *const WlInterface,
                handle,
                "wl_shm_interface",
            ),
            .wl_surface = try loadSymbol(
                *const WlInterface,
                handle,
                "wl_surface_interface",
            ),
        };

        const tables = try allocator.create(ProtocolTables);
        errdefer allocator.destroy(tables);
        tables.initInPlace(core);

        return .{
            .handle = handle,
            .tables = tables,
            .displayConnect = try loadSymbol(
                *const fn (?[*:0]const u8) callconv(.c) ?*WlDisplay,
                handle,
                "wl_display_connect",
            ),
            .displayConnectToFd = try loadSymbol(
                *const fn (c_int) callconv(.c) ?*WlDisplay,
                handle,
                "wl_display_connect_to_fd",
            ),
            .displayDisconnect = try loadSymbol(
                *const fn (*WlDisplay) callconv(.c) void,
                handle,
                "wl_display_disconnect",
            ),
            .displayGetFd = try loadSymbol(
                *const fn (*WlDisplay) callconv(.c) c_int,
                handle,
                "wl_display_get_fd",
            ),
            .displayDispatchPending = try loadSymbol(
                *const fn (*WlDisplay) callconv(.c) c_int,
                handle,
                "wl_display_dispatch_pending",
            ),
            .displayFlush = try loadSymbol(
                *const fn (*WlDisplay) callconv(.c) c_int,
                handle,
                "wl_display_flush",
            ),
            .displayRoundtrip = try loadSymbol(
                *const fn (*WlDisplay) callconv(.c) c_int,
                handle,
                "wl_display_roundtrip",
            ),
            .displayPrepareRead = try loadSymbol(
                *const fn (*WlDisplay) callconv(.c) c_int,
                handle,
                "wl_display_prepare_read",
            ),
            .displayCancelRead = try loadSymbol(
                *const fn (*WlDisplay) callconv(.c) void,
                handle,
                "wl_display_cancel_read",
            ),
            .displayReadEvents = try loadSymbol(
                *const fn (*WlDisplay) callconv(.c) c_int,
                handle,
                "wl_display_read_events",
            ),
            .displayGetError = try loadSymbol(
                *const fn (*WlDisplay) callconv(.c) c_int,
                handle,
                "wl_display_get_error",
            ),
            .proxyMarshalArrayFlags = try loadSymbol(
                MarshalArrayFlagsFn,
                handle,
                "wl_proxy_marshal_array_flags",
            ),
            .proxyDestroy = try loadSymbol(
                *const fn (*WlProxy) callconv(.c) void,
                handle,
                "wl_proxy_destroy",
            ),
            .proxyAddDispatcher = try loadSymbol(
                *const fn (
                    *WlProxy,
                    DispatcherFn,
                    ?*const anyopaque,
                    ?*anyopaque,
                ) callconv(.c) c_int,
                handle,
                "wl_proxy_add_dispatcher",
            ),
            .proxyGetVersion = try loadSymbol(
                *const fn (*WlProxy) callconv(.c) u32,
                handle,
                "wl_proxy_get_version",
            ),
        };
    }

    pub fn unload(self: *Client, allocator: std.mem.Allocator) void {
        allocator.destroy(self.tables);
        _ = std.c.dlclose(self.handle);
    }

    pub fn marshal(
        self: *const Client,
        proxy: *WlProxy,
        opcode: u32,
        args: ?[*]WlArgument,
    ) void {
        const version = self.proxyGetVersion(proxy);
        _ = self.proxyMarshalArrayFlags(
            proxy,
            opcode,
            null,
            version,
            0,
            args,
        );
    }

    pub fn marshalDestroy(
        self: *const Client,
        proxy: *WlProxy,
        opcode: u32,
    ) void {
        const version = self.proxyGetVersion(proxy);
        _ = self.proxyMarshalArrayFlags(
            proxy,
            opcode,
            null,
            version,
            marshal_flag_destroy,
            null,
        );
    }

    pub fn marshalConstructor(
        self: *const Client,
        proxy: *WlProxy,
        opcode: u32,
        interface: *const WlInterface,
        args: [*]WlArgument,
    ) Error!*WlProxy {
        const version = self.proxyGetVersion(proxy);
        return self.proxyMarshalArrayFlags(
            proxy,
            opcode,
            interface,
            version,
            0,
            args,
        ) orelse error.OutOfMemory;
    }

    pub fn bindRegistry(
        self: *const Client,
        registry: *WlProxy,
        name: u32,
        interface: *const WlInterface,
        version: u32,
    ) Error!*WlProxy {
        var args: [4]WlArgument = .{
            .{ .uint = name },
            .{ .string = interface.name },
            .{ .uint = version },
            .{ .new_id = 0 },
        };

        return self.proxyMarshalArrayFlags(
            registry,
            wl_registry_bind,
            interface,
            version,
            0,
            &args,
        ) orelse error.OutOfMemory;
    }

    pub fn addDispatcher(
        self: *const Client,
        proxy: *WlProxy,
        dispatcher: DispatcherFn,
        data: ?*anyopaque,
    ) Error!void {
        const rc = self.proxyAddDispatcher(proxy, dispatcher, data, data);
        if (rc != 0) return error.ProtocolError;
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
