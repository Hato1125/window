// What a package needs to add a kind of window of its own: the objects of
// its protocol are made and heard through these.

const backend = @import("backend.zig");
pub const Role = backend.Role;
pub const Surface = backend.Surface;
const protocol = @import("protocol.zig");
pub const Argument = protocol.WlArgument;
pub const Connection = protocol.Client;
pub const Interface = protocol.WlInterface;
pub const iface = protocol.iface;
pub const Message = protocol.WlMessage;
pub const msg = protocol.msg;
pub const Proxy = protocol.WlProxy;
