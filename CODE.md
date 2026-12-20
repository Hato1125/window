# Code simplification proposals

These are proposals reviewed against the code at `3b70ca4`.
Each one was checked for its effect on speed and memory, for whether the
problem it addresses can really happen, and for whether it adds more
complexity than it removes.
Measurements were taken on this machine with Zig 0.17.1 and the system
libxkbcommon.
Line counts are approximate net changes.

## Worth implementing

| # | Change | Lines | Speed | Memory |
|---|---|---|---|---|
| 1 | Compare `?WindowId` with `==` | about −25 | none | none |
| 2 | Simplify the text input `done` handler | about −30 | none | −2 bytes |
| 3 | Load the default xkb keymap only when needed | about +5 | about −1.3 ms startup | about −196 KiB heap |
| 4 | Share how seat devices are created | about −15 | none | none |
| 5 | Share version-dependent proxy release | about −12 | none | none |
| 6 | Drop xdg_positioner and xdg_popup tables | about −55 | none | about −0.6 KiB heap |
| 7 | Small removals | about −25 | none | about −8 bytes |

### 1. Compare `?WindowId` with `==`

`backend.zig` checks many times whether a window is the focused one:

```zig
if (state.pointer_window) |focused| {
    if (focused.eql(self.id)) {
        ...
    }
}
```

Zig 0.17 can compare an optional with its payload type.
A test confirmed that `?WindowId == WindowId` is true only when the
optional holds an equal value, and that `null` never equals a value.
This works because `WindowId` is a `packed struct(u64)`.
The block above becomes:

```zig
if (state.pointer_window == self.id) {
    ...
}
```

- Where: `Window.close` (4 places), `beginTextInput`, `endTextInput`,
  `setCursorRect`, `startMove`, `startResize`, `showCursorOver`,
  the keyboard, text input, and pointer `leave` handlers, and
  `onLockedPointerEvent`.
  `WindowId.eql` can become `return self == other;`.
- Speed and memory: no change, because the compiler emits the same
  comparison.
- Excessive? No. Each site loses one level of nesting, and nothing new is
  added.
  Run `zig build lint` afterwards, because it is not yet known how zlinter
  treats this form.

### 2. Simplify the text input `done` handler

`PendingTextInput.has_commit` and `has_preedit` duplicate information
the text already holds:

- `done` only uses `has_commit and commit_text.len > 0`.
  A non-empty `commit_text` can only come from `setCommit`, and that
  always sets `has_commit`.
  So the expression equals `commit_text.len > 0`.
  The same holds for the preedit.
- That makes the branches `else if (commit_text.len > 0) free(...)`
  unreachable.
- The `if (text.len > 0)` checks around `dupe` and `free` are not needed.
  `Allocator.free` returns early for an empty slice
  (`std/mem/Allocator.zig:474`).
  `alloc(0)` returns without calling the allocator (`:320`).
  This also applies to `freeEventMemory`.

The handler can take the pending state by value and clear it:

```zig
var pending = state.pending_text_input;
state.pending_text_input = .{};
const win_id = state.enabledTextInputWindow() orelse {
    pending.reset(state.allocator);
    return 0;
};

const has_commit = pending.commit_text.len > 0;
const has_preedit = pending.preedit_text.len > 0;
// Per zwp_text_input_v3.done, ... (keep the existing comment)
if (state.text_input_has_preedit and (has_commit or !has_preedit))
    state.clearActivePreedit(win_id);
if (has_commit) state.enqueueEvent(...commit...);
if (has_preedit) { ... }
```

The three early returns, each of which reset the pending state, become
one return.
The manual clearing of six fields also goes away.

- Speed and memory: no meaningful change.
  `PendingTextInput` loses two `bool` fields.
- Excessive? No. It removes state instead of adding any.
  The existing wire tests cover the preedit and commit order.

### 3. Load the default xkb keymap only when needed

`Xkb.init` compiles the system default keymap with
`xkb_keymap_new_from_names`.
The keymap the compositor sends replaces it when the keyboard is created.
Measured on this machine:

- Compiling it takes 1.29–1.42 ms of startup time.
- Together with its `xkb_state`, it keeps about 196 KiB of heap alive.

A compositor must send `wl_keyboard.keymap` when the client creates its
keyboard.
So in real use the default keymap is only needed when the format is
`no_keymap` or the keymap fails to load.
The wire tests and the xkb unit test send no keymap and rely on the
default.

Proposal: `Xkb.init` keeps the `keymap_new_from_names` function pointer
but does not call it.
A new `Xkb.loadDefaultKeymap` loads the keymap.
The backend calls it on `wl_keyboard.enter` while `xkb.keymap == null`.
The xkb unit test calls it directly.

- Speed: about 1.3 ms faster `App.init`, and nothing is added to the key
  path.
- Memory: about 196 KiB less heap whenever the compositor sends a keymap,
  which is always the case in practice.
  The `Xkb` struct gains one pointer.
- Excessive? The fallback needs one function and one check.
  It is the only proposal here that adds code, and the measured gain is
  clear.

### 4. Share how seat devices are created

The pointer and keyboard branches of `onSeatEvent`
(`backend.zig:2031-2086`) are the same 25 lines with a different opcode,
interface, and dispatcher.
A helper `getSeatDevice(state, seat, opcode, interface, dispatcher)
?*WlProxy` can cover both.
It sets `allocation_failed` on failure, so the handler becomes:

```zig
if (state.pointer == null) {
    state.pointer = getSeatDevice(...) orelse return 0;
    syncPointerConstraints(state) catch { ... };
}
```

- Speed and memory: no change.
- Excessive? No. The two branches already have to stay in step, and the
  helper makes that automatic.

### 5. Share version-dependent proxy release

The pattern "send the release request if the version supports it,
otherwise destroy the proxy" appears five times: pointer, keyboard,
seat, and output twice.
Add `Client.release(proxy, opcode, since_version)`.
The output's release and free code appears in both `cleanupGlobals` and
`removeGlobal`, so it can become one `destroyOutput(state, output)`.
That also shortens the `while` loop in `removeGlobal` to a
`for ... |output, index|`.

- Speed and memory: no change.
- Excessive? No. It is a three-line helper, and every call becomes one line.

### 6. Drop the xdg_positioner and xdg_popup tables

`ProtocolTables` describes `xdg_positioner` and `xdg_popup` (16 messages,
2 interfaces, and 3 type arrays).
They are reachable only through `xdg_wm_base.create_positioner` and
`xdg_surface.get_popup`, which this library never sends.
libwayland reads a message's `types` only when that message is sent or
received.
The comment on `pointer_constraints_requests` already relies on this.

Point those two messages at `null_types`, and do the same for the other
requests that are never sent:

- `set_parent`
- `show_window_menu`
- `set_fullscreen`
- `get_tablet_tool_v2`

Then remove the unused tables and update the existing comment so that it
also covers these.

- Speed: no change.
- Memory: the heap-allocated `ProtocolTables` shrinks by about 0.6 KiB.
- Excessive? No; this only deletes code.
  Adding popups later would mean restoring these tables, which is what
  that feature would need anyway.

### 7. Small removals

- **`emitted_initial_metrics`:** this field always equals `configured`.
  Both are set only in `onXdgSurfaceEvent`.
  On the first configure, `changed` is always true, so both become true
  together, and neither is ever reset.
  Use `!entry.configured` and read it before `configured` is set.
- **Frame-ready condition:** `hasReadyFrame` and `deliverReadyFrames` repeat
  the same three-part check.
  Move it into `WindowEntry.frameReady()` so the two copies cannot drift
  apart.
- **`builtin.os.tag` checks:** the checks in `wayland/*` and xkb's
  `UnsupportedPlatform` error can never trigger.
  `root.zig` only selects the Wayland backend on Linux, and these files
  already call `std.os.linux` directly.
  `waker.zig` is left alone, because it sits outside the backend.
- **`Client.displayGetError`:** this function is loaded but never called.
- **`loadSymbol`:** `cursor.zig` has its own copy, but it already imports
  `protocol.zig`, so it can make `protocol.loadSymbol` public and use that.
  `xkb.zig` keeps its own copy so that it does not depend on the protocol
  module.

## Possible bug: output removal

`removeGlobal` frees an output but leaves its proxy in every window's
`entered_outputs`, and it does not recalculate the scale.

**Can it happen?**
It depends on the order in which the compositor sends events.

- If `wl_surface.leave` arrives before `global_remove`, the entry is
  removed normally.
- If the compositor removes the global first, `leave` either never comes,
  or it arrives after our release.
  In that case libwayland passes a null object for the destroyed proxy,
  and the handler ignores it.

This could not be checked against compositor sources here.
It is plausible when a monitor is unplugged.

**Effect when it happens:**

- **Integer scale:** this only matters on compositors without
  `preferred_buffer_scale` (`wl_compositor` v6) or fractional scale,
  because those values take priority.
  On such compositors the window keeps the removed output's scale.
- **Refresh rate:** the stale pointer can equal a new output proxy at the
  same address, for example when the same monitor is plugged back in.
  The refresh rate of an output the window is not on would then be used.
  Because the code takes the fastest output, pointer moves would only be
  delivered more often, which is harmless.

**Verdict:** the fix is about 8 lines.
Remove the proxy from each window's `entered_outputs`, then call
`notifyScaleMayHaveChanged`.
The effects are mild, so this is low priority, but the fix carries no
risk.

## Considered and rejected

| Proposal | Reason |
|---|---|
| `i128` to `i64` for nanosecond times | This saves one `__divti3` call per pointer motion, which is tens of nanoseconds. It would also make the `minInt` starting value overflow, which then needs saturating arithmetic. Not worth the subtlety. |
| `takeMove` reads the clock itself | This saves one vDSO read (about 20 ns) per frame or input event. The callers that already have `now` would read the clock twice. |
| Pass version 0 to `marshal` and `marshalDestroy` | libwayland only uses the version for constructors, so this saves one cheap call per request. The `0` would need a comment to explain it. |
| Move the move throttle from `WindowEntry` to `State` | Only the pointer window can hold a move, so this is correct. But it changes recently written code, and turning a loop over 1–3 windows into a single check saves nanoseconds. |
| Drop `MoveThrottle.position` | It always equals `state.pointer_position` while a move is held. But that relies on an unstated invariant, and it only saves 16 bytes per window. |
| Store `*OutputEntry` in `entered_outputs` | This removes an inner loop over 1–2 outputs. It is unsafe until the output removal bug is fixed. |
| Cache the cursor in `FallbackCursor` | This only matters on compositors without cursor-shape-v1, and it saves microseconds per pointer enter. |
| `bindGlobal` with `std.meta.stringToEnum` | This only runs at startup. The `and state.x == null` conditions would move into each branch, so the code gets little shorter. |
| Helpers for adding up wheel axes | The net saving is about 6 lines. Indexing arrays by axis number reads worse. |
| Delete unused protocol constants | `*_released` and the other axis sources document the values of their used counterparts. |
| Remove the `fd < 0` checks in `Waker` | `Waker.fd` is public, so `.{ .fd = -1 }` is a plausible no-op waker. |
| Reuse the pointer sample buffer instead of `toOwnedSlice` | Several moves can be queued before the queue is drained, so a shared buffer would need offsets or double buffering. |
