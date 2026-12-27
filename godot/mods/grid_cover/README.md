# grid_cover mod

A self-contained cover builder for **Drill #12 "Rapid Cover Build-Edit Sandbox"** (`mod_required = "grid_cover"`, map `tac_site_a`). It is never referenced at startup: `mods/mod_loader.gd` only loads `res://mods/grid_cover/mod.gd` when `OTLModLoader.load_mod("grid_cover", parent)` is called.

## Files

| File | Purpose |
| --- | --- |
| `mod.gd` | `OTLGridCoverMod` (`extends Node3D`) — placement, edit mode, undo, materials, colliders |
| `grid_cover.tscn` | Optional scene wrapper: a `Node3D` named `GridCover` with `mod.gd` attached |
| `README.md` | This file |

Both routes work:

```gdscript
# Route A — lazy load through the loader (recommended; returns null for unknown mods)
var cover: Node = OTLModLoader.load_mod("grid_cover", arena)
if cover != null:
	cover.edits_changed.connect(_on_cover_edits_changed)
	cover.toggle_edit()
	cover.set_kind("wall")
	cover.place_at_aim(camera)

# Route B — instantiate the scene yourself
var cover: Node = preload("res://mods/grid_cover/grid_cover.tscn").instantiate()
arena.add_child(cover)
```

`OTLModLoader.is_loaded("grid_cover")` is true while the instance is alive; `OTLModLoader.unload_mod("grid_cover")` frees it.

## API (`OTLGridCoverMod`)

| Member | Behaviour |
| --- | --- |
| `signal edits_changed(count: int)` | Emitted after every successful placement, undo or reset with the new piece count (0..40) |
| `toggle_edit() -> bool` | Flips edit mode, returns the new state (`true` = editing) |
| `set_edit_mode(on: bool) -> void` | Explicit setter; `get_edit_mode() -> bool` reads it |
| `set_kind(kind: String) -> void` | `"wall"`, `"ramp"` or `"cone"`; unknown values push a warning and keep the current kind |
| `get_kind() -> String` | Current piece kind |
| `place_at_aim(cam: Camera3D, max_distance := 12.0) -> bool` | Places one piece at the camera's aim point; returns `false` when full (40), when `cam` is invalid, or when the mod is not in the scene tree |
| `undo_last() -> bool` | Removes the newest piece; `false` when there is nothing to undo |
| `reset_edits() -> void` | Removes every piece and emits `edits_changed(0)` |
| `get_edit_count() -> int` | Number of live pieces |

`place_at_aim()` works whether or not edit mode is on — `main.gd` decides when the input action should call it. In the default binding, the left mouse button places a piece while edit mode is on (Drill #12), the right mouse button calls `undo_last()`, and `R` calls `reset_edits()`.

## Pieces

All pieces are `MeshInstance3D` nodes under an internal `Pieces` node, each with a `StaticBody3D` (`Body`) → `CollisionShape3D` (`Shape`) child so they collide with the player, line-of-sight rays and later pieces. Materials come from `OTLMapMaterials.surface(2, ...)` — the matte-grid procedural shader with 0.5 m cells (`grid_scale = 2.0`):

| Kind | Mesh | Size | Colour | Collider |
| --- | --- | --- | --- | --- |
| `wall` | `BoxMesh` | 2.4 × 2.4 × 0.3 m, base on the snap point, wide face toward the player | slate grey `(0.30, 0.34, 0.40)`, roughness 0.90 | `BoxShape3D` 2.4 × 2.4 × 0.3 |
| `ramp` | `BoxMesh` | 2.4 × 0.45 × 2.4 m, slab tilted 0.3 rad (~17°); the far (−Z) edge rises, lowest corner sits on the snap point | steel grey `(0.36, 0.40, 0.46)`, roughness 0.90 | `BoxShape3D` 2.4 × 0.45 × 2.4 (tilted) |
| `cone` | `CylinderMesh` | r 0.45 m, h 0.9 m, top radius 0.04 m, 16 segments (pointed marker post), centre 0.45 m above the snap point | safety amber `(0.80, 0.52, 0.14)`, roughness 0.90 | `CylinderShape3D` r 0.45, h 0.9 |

## Placement rules (`place_at_aim`)

1. A ray is cast from the camera origin along its forward axis (`-camera.global_transform.basis.z`) up to `max(max_distance, 0.5)` m. If it hits a physics body (arena floor/wall/block or an earlier piece), that hit position is the aim point.
2. Otherwise the aim point is dropped 4 m ahead of the camera along its flat forward direction: a downward ray from `origin.y + 0.25` to `origin.y − 8.0` finds the ground. If that also misses, the point is 4 m ahead at camera height.
3. The point is snapped to the 0.5 m grid on all three axes (`snappedf(v, 0.5)`).
4. Yaw follows the camera's heading, snapped to 90° steps, so pieces stay aligned with the arena grid.
5. **Cap:** at most 40 pieces may exist at once. `place_at_aim()` returns `false` once the cap is reached; undo or reset to continue.

Pieces are parented to the mod node, so they move with it and are freed with it (e.g. when the arena is unloaded). The mod keeps no references to arenas, drills or UI.
