# tools/art

Colour pipeline checks (ART-02). Source of truth: `tools/blender/palette.json`.

## Commands

```
python tools/art/cvd_check.py --selftest                    # CIEDE2000 vs Sharma et al. 2005 reference pairs
python tools/art/cvd_check.py tools/blender/palette.json    # threshold check, exit 1 on failure
python tools/blender/build_palette.py                       # regenerate godot/assets/textures/unit_atlas.png
python tools/blender/build_palette.py --check               # exit 1 if the committed atlas is stale
```

Standard library only (Python 3.10+). Thresholds are hard-coded in `cvd_check.py` (R0 C1-11, 07 s2.3):
team vs team >= 20 normal and >= 11.0 under each CVD (Machado 2009, severity 1.0); slots 0-3 >= 15;
slots 0-1 >= 40; team vs `hull_700` and UI plate >= 20; relation colours (ally/enemy/self) >= 20 under every
vision type, mutually and against `hull_500`-`hull_800` and the UI plate.

## Import pipeline (ART-05, docs/07 s4.6-4.7)

```
python tools/art/validate_glb.py godot/assets/models            # V01-V15; JSON on stdout, `file: Vnn fail: ...` on stderr, exit 0/1
python tools/art/validate_glb.py a.glb --quiet --report r.json
python tools/art/write_import.py godot/assets/models            # writes <asset>.glb.import from glb.import.template
python tools/art/write_import.py godot/assets/models --check    # CI: exit 1 on a missing or stale .import
```

- `asset_budgets.json` (schema `tools/schemas/asset_budgets.schema.json`, tools-only, not a content def): class and per-asset
  triangle ceilings (07 s5.1), file-size limits, scale-chart sizes (`size_m` = [X, Y, Z] in Blender axes; structures' height is
  above ground, the foundation skirt is not counted), required hardpoints / parts / Far mesh (`<PascalId>Far`, e.g. `ShipDartFar`).
  Hardpoint lists are minimums. Ships always need `HP_Nose`, `HP_Tail`, `HP_Gear_0..2` (V11). V03 sums all meshes including Far.
  Open points: 07 s5.1 says 14 props but lists 13 ids (13 are in the file); `wreck_*` models go to `assets/models/props/`.
- `validate_glb.py` reuses `tools/blender/lib/pw_core.run_checks` (the same rules `pw.finalize()` runs in Blender) and adds the
  glb-only V02, V05, V08, V13 plus the per-asset requirements. Pure Python (struct + json), no Blender, no numpy.
- `glb.import.template`: key names captured from a Godot 4.7.2 headless import (`.glb.import` it wrote), values set per 07 s4.6.
  uid and cache hash derive from the `res://` path, so output is reproducible and Godot leaves the file unchanged.
- `godot/assets/_pipeline/post_import_asset.gd`: `HP_*` -> `Marker3D`; hull `visibility_range_end` = Far swap distance
  (935 S / 24 px), Far `begin`/`end` = swap / hide (935 S / 3 px), `S` = longest horizontal extent; no shadows on props, wrecks,
  projectiles and Far meshes; `unit_lit.tres` assigned if it exists (v1 uses `UnitMaterialCache`, ART-03); triangle count printed, over-budget warned.
  `godot/tools/check_post_import.gd` asserts the result on an imported glb.
- Tests: `python -m unittest tools/tests/test_validate_glb.py tools/tests/test_art_import.py` (the Godot part needs `GODOT_BIN`
  or `godot` on PATH, otherwise skipped). CI job `art-import` runs them and validates every committed model.

## Mesh LOD gate (ART-36, docs/07 s4.6)

```
python tools/art/lod_gate.py --godot "$GODOT_BIN" godot/assets/models     # report; exit 1 if any asset is under 90 % overlap
python tools/art/lod_gate.py --godot "$GODOT_BIN" --selftest              # built-in sphere: passes LOD1-2, fails when all LODs are gated
python tools/art/lod_gate.py --masks masks.json [--threshold-px 3.0] [--min-iou 0.9] [--max-lod 2] [--report r.json] [--list-only]
```

- `godot/tools/lod_gate_render.gd` (needs a real renderer: not `--headless`; CI runs it under xvfb + llvmpipe in the
  `screenshot` job, locally it opens one short 64x64 window) loads each glb with `GLTFDocument` (no import needed, no `.import`
  churn), skips `*Far` meshes, regenerates LODs with `ImporterMesh.generate_lods` (import defaults: merge 25 deg, split 60 deg)
  and renders LOD0 and each LOD unshaded white on black, 256x256, fov 60, at the LOD's switch distance. Output: bit-packed masks as JSON.
- Switch distance = `lod_size * focal_px / threshold_px`: the distance at which the LOD's simplification error projects to
  `rendering/mesh_lod/lod_change/threshold_pixels` (1.0 PC, 3.0 mobile/web) pixels. This is the tool's model of Godot's
  screen-coverage selection, not a read-out of the renderer; pass `--threshold-px 3.0` to check the mobile tier.
- `lod_gate.py` computes the silhouette IoU (`silhouette_iou`) per LOD1..LOD2 and lists every asset under 90 %. Such an asset
  gets an authored `<PascalId>Far` and `meshes/generate_lods=false` in its `.glb.import`; assets whose `.glb.import` already says
  so are reported `exempt`. Assets with no generated LOD (too few triangles) are reported `no-lods`.
- Tests: `python -m unittest tools/tests/test_lod_gate.py` (set `PW_LOD_GATE_RENDER=1` and `GODOT_BIN` to include the render
  selftest); gdUnit `res://test/unit/tools/test_lod_gate_render.gd` for the GDScript helpers.

## CI wiring (for TA-03)

TA-03 creates the workflows. Add these steps (no dependencies to install) to the art/tools job, triggered on
changes to `tools/blender/palette.json`, `tools/art/**`, `tools/blender/build_palette.py` or
`godot/assets/textures/unit_atlas.png`:

```
python tools/art/cvd_check.py --selftest
python tools/art/cvd_check.py tools/blender/palette.json
! python tools/art/cvd_check.py tools/art/fixtures/palette_bad.json   # negative fixture must be rejected
python tools/blender/build_palette.py --check
```

The `!` line fails the job if the checker *accepts* the bad file. A non-zero exit from any other line fails the build.

`tools/art/fixtures/palette_bad.json` is a deliberately broken palette (Coral moved next to Amber, relation
colours too close under deuteranopia). Keep it failing.

## UI icon atlas (ART-20, docs/07 s7)

```
python tools/art/build_icon_atlas.py          # godot/assets/ui/icons/ico_*.svg -> icons_atlas.png + icons_atlas.json + tools/art/icons_contact_sheet.png
python tools/art/build_icon_atlas.py --check  # exit 1 if the committed atlas pixels or index are stale
python -m unittest tools/tests/test_icon_atlas.py
```

- 100 self-drawn SVGs (32 du grid, 3 du safe margin, 2 du strokes, white on transparent; the UI tints with `UiTokens`), 64 px cells,
  1024 x 512, sorted by id. Families: `team_*` 8 shapes, `frame_*` 3, `res_*` 3, `cls_*` 26 class glyphs (def id suffix), `status_*` 3,
  `alert_*` 24, `hud_*` 18, `cmd_*` 4, `menu_*` 8, `doctrine_*` 3. Add an icon: drop `ico_<name>.svg`, reference it in
  `godot/content/ui/icons.json` (the test demands every icon is referenced), re-run the builder; the atlas has room for 128.
- SVG subset only: polygon, polyline, line, rect, circle, ellipse, path with absolute M L H V Z; solid fills, round strokes.
- Pure stdlib, integer rasteriser (4x4 supersampling): pixels are identical everywhere; `--check` compares decoded pixels, not PNG bytes.
