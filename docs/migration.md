# GUI Migration Plan: YetAnotherPlotDigitizer

## Goal
Replace `GLMakie` with a lightweight, fast-starting GUI that preserves all core functionality:
- Open and display images (including drag-and-drop)
- Smooth zoom, pan, and zoom reset
- Interactive placement and manipulation of scale markers, Bezier control points/handles, and interpolation curves
- Snappy widget interaction with minimal dependencies and a small footprint

## Current Codebase Split
Out of ~2,339 lines in `src/`, ~1,300 lines are pure math/data logic with no GUI coupling:
- `src/typedefs.jl` — `ScaleType`, `CubicBezierCurve`, control point/segment operations
- `src/bezier.jl` — Bezier evaluation and arc-length sampling
- `src/interpolation_curves.jl` — `Linear`, `Akima`, `CubicSpline`, `PCHIP` wrappers
- `src/curvedata.jl` — `CurveData` container

Almost all `GLMakie` and `Observables` coupling lives in `src/gui.jl` (alongside a few pure functions like `export_curves`, `transform_pts`, `transform`, `reset_marker_positions!`, and `is_bezier`).

---

## Option Comparison

| Criterion | **A. Julia + `CImGui.jl`** (Recommended in Julia) | **B. Julia + `Strata.jl`** | **C. Optimize `GLMakie`** | **D. Compiled (Odin / Go)** |
| :--- | :--- | :--- | :--- | :--- |
| **Startup & Footprint** | Fast (~1–2s cold, drops `GLMakie` / `Makie` / `Observables` UI overhead) | Small dep tree, fast once precompiled | Heavy (~10–20s TTFX; or ~300–600 MB if bundled with `PackageCompiler.jl`) | Instant (<100 ms), single ~5–15 MB binary |
| **Widget Snappiness** | Immediate mode, 60+ fps, zero layout-recompute lag | Immediate/hybrid, snappy | Sluggish `Textbox` / `Menu` / `GridLayout` relayouts | Native / 60+ fps |
| **Image + Zoom/Pan** | Manual (~100 lines): upload image as OpenGL texture, draw via `ImDrawList`, track `(pan, zoom)` | Manual / newer APIs | Built-in (`Axis` + `image!`) | Manual (~100 lines in Raylib / Sokol / Ebiten) |
| **Maturity / Risk** | High (wraps Dear ImGui + GLFW) | High risk (early-stage, sparse docs/examples for custom 2D canvases) | Low risk, hits Makie's fundamental weight ceiling | Medium (must port ~1,300 lines incl. Akima/PCHIP/CubicSpline) |

### When to Choose Compiled (Odin or Go)
If distributing a single <15 MB executable to non-Julia users with zero runtime setup and <100 ms startup is the top priority, **Odin + Raylib (or Sokol + Dear ImGui)** is the cleanest fit. The trade-off is porting ~1,300 lines of curve math and implementing Akima, PCHIP, and natural cubic spline interpolation without `DataInterpolations.jl`.

---

## Phased Migration Plan (Julia → `CImGui.jl`)

### Phase 1: Decouple Pure App Logic from `src/gui.jl`
Extract all non-Makie logic from `src/gui.jl` into a GUI-agnostic module/file (e.g., `src/state.jl` / `src/export.jl`):
- Move `export_curves`, `transform_pts`, `transform`, `get_initial_curve_pts`, `reset_marker_positions!`, and `is_bezier` out of `src/gui.jl`.
- Replace `BigDataStore::Dict{Symbol, Any}` and `Observable`s with a plain `mutable struct AppState` holding:
  - Image state (`ref_img`, `image_size`, `image_path`)
  - Scale state (`scale_rect`, `plot_range`, `scale_type`, `freeze_scale`)
  - Curve state (`all_curves`, `edited_curve_id`)
  - Export state (`num_export`, `export_horizontal`, `export_delimiter`, `export_folder`)
  - Viewport state (`cam_offset`, `cam_zoom`, `dragged_target`, `dragged_index`, `status_text`)
- Replace Makie `Point2f` with `SVector{2, Float32}` / `SVector{2, Float64}` (matching `src/typedefs.jl`).

**Outcome:** The core application is completely GUI-agnostic.

### Phase 2: Minimal `CImGui.jl` + `GLFW` Shell & Image Canvas
Update `Project.toml` to replace `GLMakie` and `Observables` with `CImGui` (plus `GLFW` / `ModernGL` for drop callbacks and texture upload):
1. **Window & Drag-and-Drop:** Initialize the GLFW + OpenGL + ImGui render loop. Hook `GLFW.SetDropCallback` to load dropped image files via `FileIO.load`.
2. **OpenGL Texture Upload:** Convert the loaded image to `RGBA{N0f8}` (or `RGB{N0f8}`) and upload once to an OpenGL `GLuint` texture (`glTexImage2D`), re-uploading only when a new image is loaded.
3. **2D Canvas with Smooth Zoom & Pan:**
   - Reserve the viewport area with `ImGui.InvisibleButton("##canvas", avail_size)` so ImGui tracks hover/active state cleanly.
   - Maintain `cam_offset::SVector{2, Float64}` and `cam_zoom::Float64` with two helpers: `image_to_screen(pt, cam)` and `screen_to_image(pt, cam)`.
   - **Zoom-to-cursor:** On mouse wheel while hovered, compute the image coordinate under the cursor before changing `cam_zoom`, update `cam_zoom`, and adjust `cam_offset` so the point under the cursor stays fixed.
   - **Pan:** On RMB drag, add `mouse_delta` to `cam_offset`.
   - **Reset zoom:** On `Ctrl + LMB` (or double-click), fit the image rect to `avail_size`.
   - Draw the image via `ImDrawList_AddImage` clipped to the canvas rect.

### Phase 3: Interactive Overlays & Hit-Testing
Render all curves and markers directly onto `ImDrawList` in screen coordinates (via `image_to_screen`):
1. **Scale Markers & Lines:** Draw the 4 `scale_rect` markers (`X1`, `X2`, `Y1`, `Y2`) and guide lines (`AddLine`, `AddCircle`, `AddQuad`).
2. **Curves:**
   - Non-active curves: sample `N` fine points, transform to screen space, draw with `AddPolyline`.
   - Active curve: draw the curve polyline, handle lines (`AddLine`), smooth control points (`AddCircle`), and sharp control points (`AddQuad` / diamond).
3. **Mouse & Keyboard Interactions:**
   - **Screen-space hit-testing:** Compare mouse position against `image_to_screen(pt)` with a fixed pixel radius (e.g., `12.0` px) so picking feels uniform at any zoom level.
   - **Dragging:** On LMB press, lock `dragged_target` (`:scale` or `:curve`) and `dragged_index`; while dragging, convert cursor to image space via `screen_to_image` and update via `move!`.
   - **Hotkeys:** When canvas is hovered and `!io.WantTextInput`, handle `'a'` (add segment), `'d'` (delete segment/point), and `'s'` (toggle smooth/sharp) using the existing functions in `src/typedefs.jl`.

### Phase 4: Sidebar & Bottom Bar Widgets
Port the Makie controls 1-to-1 to immediate-mode ImGui widgets:
- **Scale panel:** `Checkbox("Freeze scale markers")`, `InputDouble` for `X1`, `X2`, `Y1`, `Y2`, and `Checkbox("log")` for X and Y.
- **Curve list & settings:** `Combo` for active curve selection, `Button("Add")` / `Button("Rem")`, `InputText` for curve name, `ColorEdit3` (replaces the 32-button `CC_COLOR_GL` / `HIDDEN_GL` workaround), and `Combo` for interpolation type (`Bezier`, `Linear`, `Akima`, `CubicSpline`, `PCHIP`).
- **Export & Status bar:** `InputInt` for point count, `Combo` for delimiter, `Checkbox("Sample in X")`, `Button("Export")`, plus status and help text.

### Phase 5: Packaging & Distribution
- Benchmark cold startup time and memory footprint with the trimmed `Project.toml`.
- Optionally package with `juliac --trim` (Julia 1.12+) or `PackageCompiler.jl` for standalone distribution—now with a dramatically smaller dependency closure than `GLMakie`.
