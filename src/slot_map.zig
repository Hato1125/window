const std = @import("std");

const types = @import("types.zig");
const WindowId = types.WindowId;

pub fn SlotMap(Value: type) type {
    return struct {
        const Self = @This();

        const Slot = struct {
            generation: u32,
            value: ?Value,
        };

        slots: std.ArrayList(Slot) = .empty,
        free_indices: std.ArrayList(u32) = .empty,

        pub fn deinit(self: *Self, allocator: std.mem.Allocator) void {
            self.slots.deinit(allocator);
            self.free_indices.deinit(allocator);
        }

        pub fn insert(
            self: *Self,
            allocator: std.mem.Allocator,
            value: Value,
        ) std.mem.Allocator.Error!WindowId {
            // Room for every index lets remove never fail.
            try self.free_indices.ensureTotalCapacity(
                allocator,
                self.slots.items.len + 1,
            );

            if (self.free_indices.pop()) |index| {
                const slot = &self.slots.items[index];
                slot.value = value;

                return .{
                    .index = index,
                    .generation = slot.generation,
                };
            }

            const index: u32 = @intCast(self.slots.items.len);
            try self.slots.append(allocator, .{
                .generation = 1,
                .value = value,
            });

            return .{
                .index = index,
                .generation = 1,
            };
        }

        pub fn get(self: *const Self, id: WindowId) ?*Value {
            if (id.index >= self.slots.items.len) return null;

            const slot = &self.slots.items[id.index];
            if (slot.generation != id.generation) return null;

            if (slot.value) |*value| return value;

            return null;
        }

        pub fn contains(self: *const Self, id: WindowId) bool {
            return self.get(id) != null;
        }

        pub fn remove(self: *Self, id: WindowId) ?Value {
            if (id.index >= self.slots.items.len) return null;

            const slot = &self.slots.items[id.index];
            if (slot.generation != id.generation) return null;

            const removed = slot.value orelse return null;
            self.free_indices.appendAssumeCapacity(id.index);
            slot.value = null;
            slot.generation +%= 1;
            if (slot.generation == 0) slot.generation = 1;

            return removed;
        }
    };
}

test "slot map rejects stale generation after removal" {
    const allocator = std.testing.allocator;
    var map: SlotMap(u32) = .{};
    defer map.deinit(allocator);

    const first = try map.insert(allocator, 10);
    try std.testing.expect(map.contains(first));
    try std.testing.expectEqual(@as(u32, 10), map.get(first).?.*);

    const removed = map.remove(first);
    try std.testing.expectEqual(@as(?u32, 10), removed);
    try std.testing.expect(!map.contains(first));

    const second = try map.insert(allocator, 20);
    try std.testing.expectEqual(first.index, second.index);
    try std.testing.expect(!first.eql(second));
    try std.testing.expect(map.get(first) == null);
    try std.testing.expectEqual(@as(u32, 20), map.get(second).?.*);
}
