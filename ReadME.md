# YetAnotherPlotDigitizer

## Overview
* Yet another plot digitizer, built around cubic Bézier curves and smooth spline interpolations instead of just raw point lists.
* Transforms digitized curves from image pixel space into calibrated plot coordinates (linear or logarithmic).
* Powered by a lightweight **Dear ImGui (`CImGui.jl`) + GLFW + OpenGL** frontend for fast startup, low memory footprint, and responsive 60+ fps interaction.

## Installation
* Requires a working Julia installation (recommended via [Juliaup](https://github.com/Juliaup)).
* Activate an environment and add the package:
```
activate .
add https://github.com/barabule/YetAnotherPlotDigitizer.git
```
* Start the GUI:
```julia
using YetAnotherPlotDigitizer
main()
```

### Install as a Julia App (`yapd`)
With Julia 1.12+, you can install the package as a standalone CLI-launched Julia App (using `[apps.yapd]` in `Project.toml`):
1. Open Julia and enter package mode via `]`:
```
app add https://github.com/barabule/YetAnotherPlotDigitizer.git
```
   *(Or `app add .` from a local clone.)*
2. Make sure `~/.julia/bin` is on your `PATH`, then launch directly from any terminal:
```bash
yapd
```

### Optional Launcher Script
1. Create a `script.jl` file:
```julia
import Pkg; Pkg.activate(pwd())
using YetAnotherPlotDigitizer
main()
```
2. Launch it with `julia -i script.jl` (or via a shell / `.bat` script).

## First Steps
* Drag and drop any image file onto the window to load and display it, **or paste a screenshot from the clipboard** using **`Ctrl+V`** or the **Paste Image (Ctrl+V)** button in the sidebar.
  * *Linux note:* Clipboard image paste uses `wl-paste` (Wayland) or `xclip` (X11).
  * *macOS / Windows:* Uses `pngpaste` / `osascript` (macOS) or PowerShell (Windows).
* The dominant background color is automatically detected on load, and two 10-color perceptual palettes (for the normal and inverted backgrounds) are generated.
* Press **`b`** (or toggle **Invert image (b)** in the sidebar) to invert only the background image for better contrast without changing the app UI.
* **Navigation:** Scroll wheel zooms toward the cursor, **RMB** drag pans, **Ctrl + LMB** resets zoom to fit, and resizing the window automatically re-centers and fits the image.

## Scale Markers & Calibration
* Four draggable scale markers are shown on the image: **`X1`, `X2`** (red, with vertical dashed guide lines) and **`Y1`, `Y2`** (green, with horizontal dashed guide lines).
* Scale markers are constrained within the image bounds.
* Set the output values for `X1`, `X2`, `Y1`, `Y2` in their sidebar inputs (press **Enter** to apply) and toggle **Log X** / **Log Y** for logarithmic axes (requires strictly positive values).
* Check **Freeze scale markers** to lock the markers against accidental movement.
* **Scale-line sticking:** Each of `X1`, `X2`, `Y1`, `Y2` has a checkbox next to its input box. When enabled, dragging a curve control point across that scale line stops it cleanly on the line (allowing it to slide along the line) until dragged far enough away to unstick.

## Curve Editing
* A 1-segment cubic Bézier curve is created by default; drag control points and handles with **LMB**.
* **Hotkeys** (when hovering the canvas):
  * **`a`** — add a control point / segment
  * **`d`** — delete the closest control point / segment (minimum points preserved)
  * **`s`** — toggle smooth vs. sharp control point (Bézier only)
  * **`b`** — invert the background image
* **Curve types:** Switch any curve between **Bezier**, **Linear**, **Akima**, **PCHIP**, **CubicSpline**, **QuadraticSpline**, **Constant**, **SmoothedConstant**, and **NearestNeighbor**.

## Curve Management & Styling
* Select, add, or remove curves in the **Curves** panel. Each entry in the curve selector displays a legend-style swatch showing its color, thickness, and the current plot background.
* Rename the active curve (press **Enter**), pick a color from the 2-row background-aware perceptual palette or the custom color picker, and adjust its **linewidth** (`1.0–20.0 px`).

## Export
* Choose the number of exported **Points**, output delimiter (**CSV**, **Tab**, **Space**, **Semicolon**), and click **Export**.
* Clicking **Export** opens a native file/folder dialog (via `NativeFileDialog`), defaulting to the loaded image's folder (or your home folder if no image file path is associated).
* **Standard export:** Prompts for an output folder and exports one file per curve, sampled uniformly in arclength by default, or uniformly in X when **Sample in X** is checked.
* **Synchronized X export (`Sync X`):**
  * Prompts for a single output filename and exports all curves into that combined file with `X` in column 1 and each curve's `Y` values in columns `2..N+1`, complete with a header row.
  * Two draggable vertical **`xmin` / `xmax`** lines appear on the canvas, linked bidirectionally with the **`xmin` / `xmax`** output-unit textboxes and clamped to the maximum overlapping X interval of all curves.
  * For **Tab** and **Space** delimited exports, whitespace in curve names is normalized to `_` in the header row.
