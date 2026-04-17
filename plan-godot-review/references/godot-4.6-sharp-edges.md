# Godot 4.6 sharp edges (review callouts)

Fast reference for reviewers: what to flag when a plan or code touches
Godot 4.5→4.6 migration areas. Full delta in `research/godot-4.5-to-4.6-delta.md`.

---

## New APIs that matter for review

- **`IKModifier3D` / `ChainIK3D` / `TwoBoneIK3D` / `CCDIK3D` / `FABRIK3D` /
  `JacobianIK3D` / `SplineIK3D` / `IterateIK3D`** — 4.6 node-based IK
  modifier stack. All new 3D IK work must use these; do not use `SkeletonIK3D`
  or hand-rolled `SkeletonModifier3D`.

- **`Node3D.get_global_transform_interpolated()`** — real in 4.6; returns the
  interpolated transform between physics ticks. Use in `_process` for smooth
  3D reads. Call it once before `reset_physics_interpolation` to avoid
  transform streaking.

- **`Control.focus_behavior_recursive`** — new enum property
  (`FOCUS_BEHAVIOR_INHERITED`, `FOCUS_BEHAVIOR_DISABLED`, `FOCUS_BEHAVIOR_ENABLED`).
  Use `get_focus_mode_with_override()` for the effective mode after recursion.

- **`FOCUS_ACCESSIBILITY`** — new `Control.FocusMode` value; node receives
  focus only when a screen reader is active. Pair with
  `SceneTree.is_accessibility_enabled()`.

- **`Control.pivot_offset_ratio: Vector2`** — responsive pivot (0..1 of
  control size) that sums with legacy `pivot_offset`. Read the sum via
  `get_combined_pivot_offset()`.

- **`Control.grab_focus(hide_focus)` / `has_focus(ignore_hidden_focus)`** —
  hidden focus is first-class in 4.6. Mouse-click focus is hidden by default;
  visual rings only show for keyboard/gamepad. Flag plans relying on mouse-activated rings.

- **`SceneTree.scene_changed` signal** — emitted after the new scene is added
  and initialized. Await it before touching `current_scene` post-swap.

- **`AnimationNodeStateMachinePlayback.state_finished(state)`** — new signal,
  fires in sync with fade completion. New fading accessors include
  `get_fading_from_length()`, `get_fading_from_node()`, `get_fading_length()`.

- **`Dictionary.get_or_add(key, default)`** — reliably present in 4.6. Flag
  plans still using the `if not key in dict: dict[key] = default` pattern.

- **`AudioStreamRandomizer.random_pitch_semitones`** — preferred 4.6 pitch
  API. Setting either `random_pitch` (legacy multiplier) or
  `random_pitch_semitones` mutates the other.

- **`Array.reserve()` / `PackedByteArray.reserve()` etc.** — capacity
  pre-allocation added across Array and Packed*Array types in 4.6.

---

## Behavioral shifts

- **`SceneTree.change_scene_to_*` timing** — outgoing scene removed immediately
  (`get_tree()` → `null`); new scene installs at end-of-frame. Code after the
  call runs on the old scene. Await `scene_changed` before using `current_scene`.

- **`Quaternion()` initializes to identity** — not zero. Code relying on
  `Quaternion(0,0,0,0)` as the default value will break; construct zero quats
  explicitly when that is the intent.

- **Glow composites before tonemapping** — `Screen` blend is the new default.
  Scenes tuned for 4.5 glow will look different. `Environment.glow_blend_mode`
  values are unchanged; runtime behavior is not.

- **Octahedral reflection / radiance probes** — internal storage switched from
  cubemaps to octahedral maps. Real-time probe performance is ~5x better;
  user-facing `ReflectionProbe` API is unchanged. Scenes migrated from 4.5
  may show visual shifts.

- **`@abstract` class annotation is enforced** — `.new()` on an abstract class
  errors at runtime; un-overridden abstract methods cause parse errors. Flag
  plans that instantiate `@abstract` classes.

- **Mouse-click focus is hidden by default** — focus styleboxes do not render
  on mouse-activated focus. Tests validating focus appearance under mouse
  interaction must pass `ignore_hidden_focus`.

- **Jolt is the default 3D physics engine for new projects** — some
  GodotPhysics-only joint properties silently no-op under Jolt (e.g.
  `HingeJoint3D.damp`). Flag any plan that tunes joint properties without
  confirming which physics engine is active.

- **`Camera2D` reset is a no-op before `_ready`** — calling reset before the
  node is in the scene tree silently does nothing in 4.6.

- **`JSON.stringify` / `var_to_str` handles `NaN` / `Infinity` explicitly** —
  behavior changed; exact emitted tokens differ from 4.5.

- **Scenes re-saved in 4.6 gain unique Node IDs** — stabilizes `NodePath`
  references through renames. Old scenes need re-save or
  `Project → Tools → Upgrade Project Files` to acquire IDs.

---

## Deprecated / removed

- **`AnimationMixer.get_animation_libraries()`** — removed. Use
  `get_animation_library_list()` + `get_animation_library(name)` per entry.

- **`SkeletonIK3D`** — still functional, not formally deprecated, but new 3D
  IK work must use the `IKModifier3D` modifier stack.

- **`EditorScript.get_scene()`** — deprecated in 4.6 CHANGELOG; still
  works but flagged for removal. Flag plans that call it.

- **`Object::script` raw member** — removed from C++/GDExtension public API.
  GDScript `obj.get_script()` / `obj.set_script()` are unaffected.

---

## Hallucinations to flag (4.6-specific)

- **`@rpc("server")`, `@rpc("client")`, `@rpc("sync")`** — Godot 3 RPC modes;
  do not exist in Godot 4. Valid 4.x modes: `authority`, `any_peer`; modifiers:
  `call_local`, `reliable`, `unreliable`, `unreliable_ordered`, `channel`.

- **Typed signal emit enforcement** — `signal my_signal(value: int)` is accepted
  but runtime emit type-checking is NOT implemented in 4.6. Do not rely on it
  to catch bad signal emits.

- **`AnimationMixer.get_animation_libraries()`** — removed; LLMs still generate
  this. See Deprecated section.

- **3D physics interpolation via plugin** — `Node3D.get_global_transform_interpolated()`
  is native in 4.6. No plugin or manual transform subtraction needed.

- **`SkeletonIK3D` as current 3D IK** — LLMs will recommend `SkeletonIK3D` or
  bespoke `SkeletonModifier3D`. Correct 4.6 answer: the `IKModifier3D` stack.

- **OpenXR spatial entities via manual extension wrappers** — 4.6 ships ~25
  `OpenXRSpatial*` classes natively (anchors, plane tracking, QR/ArUco/AprilTag).
  Flag plans still describing the 4.5 "do it by hand" workaround.

---

## Windows-specific

- **D3D12 is the default rendering backend on Windows** — Vulkan remains
  selectable. Plans relying on Vulkan-specific behavior or 4.5-era tutorial
  perf numbers may be stale. Branch on
  `RenderingServer.get_rendering_device().get_driver_name()` if needed.

- **Headless rendering returns nothing on Windows** —
  `get_viewport().get_texture()` in `--headless` mode produces no image.
  Screenshot capture must use the Option A in-engine PNG write path (autoload
  command channel); no external capture library works reliably on Windows.
