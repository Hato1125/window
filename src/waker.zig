const builtin = @import("builtin");
const std = @import("std");

const types = @import("types.zig");
const Error = types.Error;

pub const Waker = struct {
    fd: i32,

    pub fn wake(self: Waker) void {
        if (builtin.os.tag != .linux) return;
        if (self.fd < 0) return;

        const increment: u64 = 1;
        const bytes = std.mem.asBytes(&increment);
        _ = std.os.linux.write(self.fd, bytes.ptr, bytes.len);
    }
};

pub const WakePipe = struct {
    fd: i32,

    pub fn init() Error!WakePipe {
        if (builtin.os.tag != .linux) return error.UnsupportedPlatform;

        const flags = std.os.linux.EFD.CLOEXEC | std.os.linux.EFD.NONBLOCK;
        const rc = std.os.linux.eventfd(0, flags);
        if (std.os.linux.errno(rc) != .SUCCESS) return error.SystemResources;

        return .{ .fd = @intCast(rc) };
    }

    pub fn deinit(self: *WakePipe) void {
        if (builtin.os.tag != .linux) return;
        if (self.fd < 0) return;

        _ = std.os.linux.close(self.fd);
        self.fd = -1;
    }

    pub fn waker(self: WakePipe) Waker {
        return .{ .fd = self.fd };
    }

    pub fn drain(self: WakePipe) bool {
        if (builtin.os.tag != .linux) return false;
        if (self.fd < 0) return false;

        var counter: [8]u8 = @splat(0);
        const count = std.posix.read(self.fd, &counter) catch return false;

        return count == counter.len;
    }
};

test "waker signals across threads" {
    if (builtin.os.tag != .linux) return;

    var pipe = try WakePipe.init();
    defer pipe.deinit();

    try std.testing.expect(!pipe.drain());

    const handle = pipe.waker();
    const thread = try std.Thread.spawn(.{}, Waker.wake, .{handle});
    thread.join();

    var poll_fds: [1]std.posix.pollfd = .{
        .{
            .fd = pipe.fd,
            .events = std.posix.POLL.IN,
            .revents = 0,
        },
    };
    const ready = try std.posix.poll(&poll_fds, 1000);
    try std.testing.expectEqual(@as(usize, 1), ready);
    try std.testing.expect(pipe.drain());
    try std.testing.expect(!pipe.drain());
}
