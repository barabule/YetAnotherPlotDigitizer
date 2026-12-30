# SPDX-License-Identifier: MIT

function (@main)(ARGS)
    main()
end

mutable struct GuiRuntime
    tex_ref::Union{Nothing, CImGui.lib.ImTextureRef}
    img_w::Int
    img_h::Int
    last_canvas_size::CImGui.ImVec2
    needs_fit::Bool
    drop_registered::Bool
    pending_drop::Union{Nothing, String}
    dragged_target::Symbol # :none, :scale, :sync_line, :curve
    dragged_index::Int
    prev_drag_img::SVector{2, Float64}
    stuck_x_line::Int
    stuck_y_line::Int
    eval_buf::Vector{SVector{2, Float32}}
    screen_buf::Vector{CImGui.ImVec2}
    name_buf::Vector{UInt8}
    last_curve_id::Int
    export_num_ref::Ref{Cint}
    scale_bufs::Vector{Vector{UInt8}}
    sync_bufs::Vector{Vector{UInt8}}
    color_buf::Vector{Cfloat}
    width_ref::Ref{Cfloat}
    preview_export::Bool
end

function GuiRuntime(state::AppState; num_eval_points::Int = 1000)
    name_buf = zeros(UInt8, 128)
    cd = state.all_curves[state.edited_curve_id]
    _sync_name_buf!(name_buf, cd.name)
    c = RGB{Float32}(cd.color)
    sx1 = img_x_to_out_x(state.sync_x_img[1], state.scale_rect, state.plot_range, state.scale_type[1])
    sx2 = img_x_to_out_x(state.sync_x_img[2], state.scale_rect, state.plot_range, state.scale_type[1])
    scale_bufs = [_sync_name_buf!(zeros(UInt8, 64), string(v)) for v in state.plot_range]
    sync_bufs = [
        _sync_name_buf!(zeros(UInt8, 64), string(round(sx1; sigdigits = 8))),
        _sync_name_buf!(zeros(UInt8, 64), string(round(sx2; sigdigits = 8))),
    ]
    return GuiRuntime(
        nothing,
        size(state.ref_img, 2),
        size(state.ref_img, 1),
        CImGui.ImVec2(0.0f0, 0.0f0),
        true,
        false,
        nothing,
        :none,
        0,
        SVector{2, Float64}(0.0, 0.0),
        0,
        0,
        Vector{SVector{2, Float32}}(undef, num_eval_points),
        Vector{CImGui.ImVec2}(undef, num_eval_points),
        name_buf,
        state.edited_curve_id,
        Ref{Cint}(state.num_export),
        scale_bufs,
        sync_bufs,
        Cfloat[c.r, c.g, c.b],
        Ref{Cfloat}(cd.width),
        false,
    )
end

function _sync_export_ui!(state::AppState, rt::GuiRuntime)
    lo, hi = clamp_sync_bounds!(state)
    v1 = img_x_to_out_x(state.sync_x_img[1], state.scale_rect, state.plot_range, state.scale_type[1])
    v2 = img_x_to_out_x(state.sync_x_img[2], state.scale_rect, state.plot_range, state.scale_type[1])
    _sync_name_buf!(rt.sync_bufs[1], string(round(v1; sigdigits = 8)))
    _sync_name_buf!(rt.sync_bufs[2], string(round(v2; sigdigits = 8)))
    return (lo, hi)
end

function _sync_name_buf!(buf::Vector{UInt8}, s::AbstractString)
    fill!(buf, 0x00)
    bytes = codeunits(s)
    n = min(length(bytes), length(buf) - 1)
    copyto!(buf, 1, bytes, 1, n)
    return buf
end

function _read_name_buf(buf::Vector{UInt8})
    z = findfirst(iszero, buf)
    n = isnothing(z) ? length(buf) : z - 1
    return String(buf[1:n])
end

function col_u32(c::Color, alpha::Float32 = 1.0f0)
    rgb = RGB{Float32}(c)
    return CImGui.ColorConvertFloat4ToU32(CImGui.ImVec4(rgb.r, rgb.g, rgb.b, alpha))
end

function to_rgba_bytes(img; invert::Bool = false)
    h, w = size(img, 1), size(img, 2)
    out = Array{UInt8, 3}(undef, 4, w, h)
    @inbounds for y in 1:h, x in 1:w
        px = RGBA{Float32}(img[y, x])
        r = round(UInt8, clamp(px.r, 0.0f0, 1.0f0) * 255.0f0)
        g = round(UInt8, clamp(px.g, 0.0f0, 1.0f0) * 255.0f0)
        b = round(UInt8, clamp(px.b, 0.0f0, 1.0f0) * 255.0f0)
        out[1, x, y] = invert ? UInt8(255) - r : r
        out[2, x, y] = invert ? UInt8(255) - g : g
        out[3, x, y] = invert ? UInt8(255) - b : b
        out[4, x, y] = round(UInt8, clamp(px.alpha, 0.0f0, 1.0f0) * 255.0f0)
    end
    return out, w, h
end

function upload_image_texture!(rt::GuiRuntime, img; invert::Bool = false, reset_fit::Bool = true)
    rgba, w, h = to_rgba_bytes(img; invert)
    if !isnothing(rt.tex_ref)
        CImGui.destroy_image_texture(rt.tex_ref)
    end
    tex = CImGui.create_image_texture(w, h)
    CImGui.update_image_texture(tex, rgba, w, h)
    rt.tex_ref = tex
    rt.img_w = w
    rt.img_h = h
    if reset_fit
        rt.needs_fit = true
    end
    return nothing
end

function toggle_invert_bg!(state::AppState, rt::GuiRuntime)
    state.invert_bg = !state.invert_bg
    upload_image_texture!(rt, state.ref_img; invert = state.invert_bg, reset_fit = false)
    state.status_text = state.invert_bg ? "Background inverted" : "Background normal"
    return nothing
end

function apply_loaded_image!(state::AppState, rt::GuiRuntime, img, label::AbstractString; export_folder::Union{Nothing, String} = nothing)
    state.ref_img = img
    state.bg_color = detect_dominant_bg(img)
    state.invert_bg = false
    p_norm, p_inv = make_bg_palettes(state.bg_color; n = length(state.palette_normal))
    state.palette_normal = p_norm
    state.palette_inverted = p_inv
    state.cmap = vcat(p_norm, p_inv)
    upload_image_texture!(rt, img; invert = false, reset_fit = true)
    state.scale_rect = default_scale_markers((rt.img_w, rt.img_h))
    X1, X2, Y1, Y2 = state.scale_rect
    bbox = (X1[1], X2[1], Y1[2], Y2[2])
    cd = CurveData(bbox, "Curve 1", first(state.cmap))
    state.all_curves = CurveData[cd]
    state.edited_curve_id = 1
    state.sync_export = false
    lo, hi = overlap_x_bounds(state.all_curves)
    state.sync_x_img = Float64[lo, hi]
    state.export_folder = export_folder
    state.status_text = "Loaded $label ($(rt.img_w)x$(rt.img_h))"
    _sync_curve_ui!(state, rt)
    _sync_export_ui!(state, rt)
    return true
end

function _load_image(path::AbstractString)
    header = open(path, "r") do io
        read(io, 8)
    end
    if length(header) >= 8 && header[1:8] == UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
        return PNGFiles.load(path)
    elseif length(header) >= 3 && header[1:3] == UInt8[0xff, 0xd8, 0xff]
        return JpegTurbo.jpeg_decode(read(path))
    else
        error("Unsupported image format (only PNG and JPEG are supported): $(basename(path))")
    end
end

function load_image_file!(state::AppState, rt::GuiRuntime, path::AbstractString)
    if !isfile(path)
        state.status_text = "File not found: $path"
        return false
    end
    try
        img = _load_image(path)
        return apply_loaded_image!(state, rt, img, basename(path); export_folder = dirname(abspath(path)))
    catch e
        state.status_text = "Failed to load image: $(sprint(showerror, e))"
        return false
    end
end

function _fetch_clipboard_png(tmp_png::AbstractString)
    if Sys.islinux()
        is_wayland = get(ENV, "XDG_SESSION_TYPE", "") == "wayland" || haskey(ENV, "WAYLAND_DISPLAY")
        if is_wayland && !isnothing(Sys.which("wl-paste"))
            open(tmp_png, "w") do io
                run(pipeline(`wl-paste --no-newline --type image/png`, stdout = io))
            end
            return true, ""
        elseif !isnothing(Sys.which("xclip"))
            open(tmp_png, "w") do io
                run(pipeline(`xclip -selection clipboard -t image/png -o`, stdout = io))
            end
            return true, ""
        elseif !isnothing(Sys.which("wl-paste"))
            open(tmp_png, "w") do io
                run(pipeline(`wl-paste --no-newline --type image/png`, stdout = io))
            end
            return true, ""
        else
            return false, "Install wl-paste (Wayland) or xclip (X11) for clipboard paste"
        end
    elseif Sys.isapple()
        if !isnothing(Sys.which("pngpaste"))
            run(`pngpaste $tmp_png`)
            return true, ""
        else
            script = "try\nset imgData to the clipboard as «class PNGf»\nset f to open for access POSIX file \"$tmp_png\" with write permission\nwrite imgData to f\nclose access f\non error errMsg\ntry\nclose access POSIX file \"$tmp_png\"\nend try\nerror errMsg\nend try"
            run(`osascript -e $script`)
            return true, ""
        end
    elseif Sys.iswindows()
        ps = "Add-Type -AssemblyName System.Windows.Forms; \$img = [System.Windows.Forms.Clipboard]::GetImage(); if (\$null -eq \$img) { exit 1 }; \$img.Save('$tmp_png', [System.Drawing.Imaging.ImageFormat]::Png)"
        run(`powershell -NoProfile -Command $ps`)
        return true, ""
    end
    return false, "Clipboard image paste not supported on this OS"
end

function paste_clipboard_image!(state::AppState, rt::GuiRuntime)
    tmp_png = tempname() * ".png"
    try
        ok, msg = _fetch_clipboard_png(tmp_png)
        if !ok
            state.status_text = msg
            return false
        end
        if !isfile(tmp_png) || filesize(tmp_png) == 0
            state.status_text = "No image found in clipboard"
            return false
        end
        img = PNGFiles.load(tmp_png)
        return apply_loaded_image!(state, rt, img, "clipboard image"; export_folder = pwd())
    catch
        state.status_text = "No image found in clipboard"
        return false
    finally
        isfile(tmp_png) && rm(tmp_png; force = true)
    end
end

function _sync_curve_ui!(state::AppState, rt::GuiRuntime)
    cd = state.all_curves[state.edited_curve_id]
    _sync_name_buf!(rt.name_buf, cd.name)
    c = RGB{Float32}(cd.color)
    rt.color_buf[1] = c.r
    rt.color_buf[2] = c.g
    rt.color_buf[3] = c.b
    rt.width_ref[] = Cfloat(cd.width)
    rt.last_curve_id = state.edited_curve_id
    return nothing
end

@inline function image_to_screen(pt, origin::CImGui.ImVec2, cam_offset::SVector{2, Float64}, cam_zoom::Float64)
    sx = Float32(origin.x + cam_offset[1] + pt[1] * cam_zoom)
    sy = Float32(origin.y + cam_offset[2] + pt[2] * cam_zoom)
    return CImGui.ImVec2(sx, sy)
end

@inline function screen_to_image(s_pt::CImGui.ImVec2, origin::CImGui.ImVec2, cam_offset::SVector{2, Float64}, cam_zoom::Float64)
    ix = (Float64(s_pt.x) - Float64(origin.x) - cam_offset[1]) / cam_zoom
    iy = (Float64(s_pt.y) - Float64(origin.y) - cam_offset[2]) / cam_zoom
    return SVector{2, Float64}(ix, iy)
end

function fit_image_to_canvas!(state::AppState, rt::GuiRuntime, canvas_size::CImGui.ImVec2)
    cw, ch = Float64(canvas_size.x), Float64(canvas_size.y)
    (cw <= 1.0 || ch <= 1.0 || rt.img_w <= 0 || rt.img_h <= 0) && return nothing
    pad = 0.95
    zx = (cw * pad) / rt.img_w
    zy = (ch * pad) / rt.img_h
    zoom = min(zx, zy)
    ox = (cw - rt.img_w * zoom) * 0.5
    oy = (ch - rt.img_h * zoom) * 0.5
    state.cam_zoom = zoom
    state.cam_offset = SVector{2, Float64}(ox, oy)
    rt.needs_fit = false
    return nothing
end

function marker_radius_px(rt::GuiRuntime)
    return clamp(Float32(hypot(rt.img_w, rt.img_h) / 100.0), 6.0f0, 9.0f0)
end

function _draw_halo_line!(draw_list, p1::CImGui.ImVec2, p2::CImGui.ImVec2, halo_col, fg_col, thickness::Float32)
    CImGui.AddLine(draw_list, p1, p2, halo_col, thickness + 2.0f0)
    CImGui.AddLine(draw_list, p1, p2, fg_col, thickness)
    return nothing
end

function _draw_halo_marker!(draw_list, center::CImGui.ImVec2, r::Float32, shape::Symbol, halo_col, fg_col, thickness::Float32)
    halo_t = thickness + 2.4f0
    if shape === :diamond
        top = CImGui.ImVec2(center.x, center.y - r)
        right = CImGui.ImVec2(center.x + r, center.y)
        bot = CImGui.ImVec2(center.x, center.y + r)
        left = CImGui.ImVec2(center.x - r, center.y)
        CImGui.AddQuad(draw_list, top, right, bot, left, halo_col, halo_t)
        CImGui.AddQuad(draw_list, top, right, bot, left, fg_col, thickness)
    else
        CImGui.AddCircle(draw_list, center, r, halo_col, 20, halo_t)
        CImGui.AddCircle(draw_list, center, r, fg_col, 20, thickness)
    end
    return nothing
end

function _adaptive_halo_rgb(state::AppState)
    bg = effective_bg_color(state)
    lum = 0.2126f0 * bg.r + 0.7152f0 * bg.g + 0.0722f0 * bg.b
    return lum < 0.5f0 ? RGB(0.95, 0.95, 0.95) : RGB(0.05, 0.05, 0.05)
end

function draw_curve!(draw_list, CD::CurveData, rt::GuiRuntime, origin::CImGui.ImVec2,
                     cam_offset::SVector{2, Float64}, cam_zoom::Float64;
                     is_active::Bool = false, highlighted_idx::Int = -1,
                     halo_rgb::RGB{Float64} = RGB(0.05, 0.05, 0.05))
    eval_curve!(rt.eval_buf, CD)
    M = length(rt.eval_buf)
    @inbounds for i in 1:M
        rt.screen_buf[i] = image_to_screen(rt.eval_buf[i], origin, cam_offset, cam_zoom)
    end
    line_col = col_u32(CD.color, is_active ? 0.8f0 : 0.55f0)
    thickness = is_active ? CD.width : 0.75f0 * CD.width
    CImGui.AddPolyline(draw_list, pointer(rt.screen_buf), M, line_col, thickness, CImGui.ImDrawFlags_None)

    is_active || return nothing

    r_cp = marker_radius_px(rt)
    r_handle = 0.7f0 * r_cp
    halo_col = col_u32(halo_rgb, 0.9f0)
    halo_line_col = col_u32(halo_rgb, 0.7f0)
    cp_col = col_u32(RGB(1.0, 0.25, 0.25), 1.0f0)
    hi_col = col_u32(RGB(1.0, 0.9, 0.2), 1.0f0)
    pts = control_points(CD.curve)

    if is_bezier(CD.curve_type)
        handle_line_col = col_u32(RGB(0.65, 0.65, 0.65), 0.9f0)
        handle_col = col_u32(RGB(0.3, 0.7, 1.0), 1.0f0)

        for i in eachindex(pts)
            p_scr = image_to_screen(pts[i], origin, cam_offset, cam_zoom)
            is_hi = (i == highlighted_idx)
            if is_control_point(i)
                if i > 1
                    h_scr = image_to_screen(pts[i - 1], origin, cam_offset, cam_zoom)
                    _draw_halo_line!(draw_list, p_scr, h_scr, halo_line_col, handle_line_col, 1.5f0)
                end
                if i < length(pts)
                    h_scr = image_to_screen(pts[i + 1], origin, cam_offset, cam_zoom)
                    _draw_halo_line!(draw_list, p_scr, h_scr, halo_line_col, handle_line_col, 1.5f0)
                end
                cp_id = div(i - 1, 3) + 1
                shape = CD.is_smooth[cp_id] ? :circle : :diamond
                r = is_hi ? r_cp * 1.3f0 : r_cp
                t = is_hi ? 3.0f0 : 2.2f0
                _draw_halo_marker!(draw_list, p_scr, r, shape, halo_col, is_hi ? hi_col : cp_col, t)
            else
                r = is_hi ? r_handle * 1.3f0 : r_handle
                t = is_hi ? 2.6f0 : 1.8f0
                _draw_halo_marker!(draw_list, p_scr, r, :circle, halo_col, is_hi ? hi_col : handle_col, t)
            end
        end
    else
        for (i, p) in enumerate(pts)
            p_scr = image_to_screen(p, origin, cam_offset, cam_zoom)
            is_hi = (i == highlighted_idx)
            r = is_hi ? r_cp * 1.3f0 : r_cp
            t = is_hi ? 3.0f0 : 2.2f0
            _draw_halo_marker!(draw_list, p_scr, r, :circle, halo_col, is_hi ? hi_col : cp_col, t)
        end
    end
    return nothing
end

function add_dashed_line!(draw_list, p1::CImGui.ImVec2, p2::CImGui.ImVec2, col, thickness::Float32;
                          dash_px::Float32 = 8.0f0, gap_px::Float32 = 6.0f0)
    dx = p2.x - p1.x
    dy = p2.y - p1.y
    len = hypot(dx, dy)
    len <= 0.5f0 && return nothing
    ux = dx / len
    uy = dy / len
    step = dash_px + gap_px
    d = 0.0f0
    while d < len
        d_end = min(d + dash_px, len)
        q1 = CImGui.ImVec2(p1.x + ux * d, p1.y + uy * d)
        q2 = CImGui.ImVec2(p1.x + ux * d_end, p1.y + uy * d_end)
        CImGui.AddLine(draw_list, q1, q2, col, thickness)
        d += step
    end
    return nothing
end

function draw_scale_markers!(draw_list, state::AppState, rt::GuiRuntime, origin::CImGui.ImVec2,
                             cam_offset::SVector{2, Float64}, cam_zoom::Float64;
                             highlighted_idx::Int = -1)
    col_x = col_u32(RGB(0.95, 0.2, 0.2), 0.95f0)
    col_y = col_u32(RGB(0.2, 0.9, 0.25), 0.95f0)
    col_x_line = col_u32(RGB(0.95, 0.2, 0.2), 0.7f0)
    col_y_line = col_u32(RGB(0.2, 0.9, 0.25), 0.7f0)
    halo_col = col_u32(_adaptive_halo_rgb(state), 0.9f0)
    hi_col = col_u32(RGB(1.0, 0.9, 0.2), 1.0f0)
    r = marker_radius_px(rt)
    w = Float64(rt.img_w)
    h = Float64(rt.img_h)
    labels = ("X1", "X2", "Y1", "Y2")
    for (i, pt) in enumerate(state.scale_rect)
        s = image_to_screen(pt, origin, cam_offset, cam_zoom)
        is_hi = (i == highlighted_idx)
        r_m = is_hi ? r * 1.3f0 : r
        t = is_hi ? 3.0f0 : 2.2f0
        is_x = (i <= 2)
        fg_col = is_hi ? hi_col : (is_x ? col_x : col_y)
        if is_x
            p_top = image_to_screen(SVector(Float64(pt[1]), 0.0), origin, cam_offset, cam_zoom)
            p_bot = image_to_screen(SVector(Float64(pt[1]), h), origin, cam_offset, cam_zoom)
            add_dashed_line!(draw_list, p_top, p_bot, col_x_line, 2.0f0)
        else
            p_left = image_to_screen(SVector(0.0, Float64(pt[2])), origin, cam_offset, cam_zoom)
            p_right = image_to_screen(SVector(w, Float64(pt[2])), origin, cam_offset, cam_zoom)
            add_dashed_line!(draw_list, p_left, p_right, col_y_line, 2.0f0)
        end
        _draw_halo_marker!(draw_list, s, r_m, :circle, halo_col, fg_col, t)
        lbl_pos = CImGui.ImVec2(s.x + r_m + 4.0f0, s.y - r_m - 2.0f0)
        CImGui.AddText(draw_list, CImGui.ImVec2(lbl_pos.x + 1.0f0, lbl_pos.y + 1.0f0), halo_col, labels[i])
        CImGui.AddText(draw_list, lbl_pos, fg_col, labels[i])
    end
    return nothing
end

function draw_sync_lines!(draw_list, state::AppState, rt::GuiRuntime, origin::CImGui.ImVec2,
                          cam_offset::SVector{2, Float64}, cam_zoom::Float64)
    state.sync_export || return nothing
    col_sync = col_u32(RGB(0.15, 0.85, 0.95), 0.95f0)
    h = Float64(rt.img_h)
    labels = ("xmin", "xmax")
    for i in 1:2
        x = state.sync_x_img[i]
        p_top = image_to_screen(SVector(x, 0.0), origin, cam_offset, cam_zoom)
        p_bot = image_to_screen(SVector(x, h), origin, cam_offset, cam_zoom)
        CImGui.AddLine(draw_list, p_top, p_bot, col_sync, 2.5f0)
        CImGui.AddText(draw_list, CImGui.ImVec2(p_top.x + 4.0f0, p_top.y + 4.0f0), col_sync, labels[i])
    end
    return nothing
end

function draw_export_preview!(draw_list, state::AppState, rt::GuiRuntime, origin::CImGui.ImVec2,
                              cam_offset::SVector{2, Float64}, cam_zoom::Float64)
    rt.preview_export || return nothing
    n = max(2, state.num_export)
    cross_r = 4.0f0
    thickness = 1.5f0

    xs_img = nothing
    if state.sync_export
        lo, hi = overlap_x_bounds(state.all_curves)
        (lo < hi && state.sync_x_img[1] <= state.sync_x_img[2]) || return nothing
        xs_img = LinRange(state.sync_x_img[1], state.sync_x_img[2], n)
    end

    for cd in state.all_curves
        pts = isnothing(xs_img) ?
            sample_curve(cd; samples = n, arclen = !state.export_horizontal) :
            sample_curve_at_x(cd, xs_img)
        col = col_u32(cd.color, 1.0f0)
        for pt in pts
            sp = image_to_screen(pt, origin, cam_offset, cam_zoom)
            CImGui.AddLine(draw_list, CImGui.ImVec2(sp.x - cross_r, sp.y - cross_r),
                           CImGui.ImVec2(sp.x + cross_r, sp.y + cross_r), col, thickness)
            CImGui.AddLine(draw_list, CImGui.ImVec2(sp.x - cross_r, sp.y + cross_r),
                           CImGui.ImVec2(sp.x + cross_r, sp.y - cross_r), col, thickness)
        end
    end
    return nothing
end

function find_closest_screen_point(pts, mouse_pos::CImGui.ImVec2, origin::CImGui.ImVec2,
                                   cam_offset::SVector{2, Float64}, cam_zoom::Float64, thresh_px::Float64)
    best_idx = -1
    best_d2 = thresh_px * thresh_px
    for i in eachindex(pts)
        sp = image_to_screen(pts[i], origin, cam_offset, cam_zoom)
        dx = Float64(sp.x - mouse_pos.x)
        dy = Float64(sp.y - mouse_pos.y)
        d2 = dx * dx + dy * dy
        if d2 < best_d2
            best_d2 = d2
            best_idx = i
        end
    end
    return best_idx
end

function render_canvas!(state::AppState, rt::GuiRuntime, avail_size::CImGui.ImVec2; pick_thresh_px::Float64 = 12.0)
    canvas_w = max(avail_size.x, 100.0f0)
    canvas_h = max(avail_size.y, 100.0f0)
    canvas_size = CImGui.ImVec2(canvas_w, canvas_h)

    if rt.needs_fit ||
       abs(canvas_w - rt.last_canvas_size.x) > 0.5f0 ||
       abs(canvas_h - rt.last_canvas_size.y) > 0.5f0
        rt.last_canvas_size = canvas_size
        fit_image_to_canvas!(state, rt, canvas_size)
    end

    origin = CImGui.GetCursorScreenPos()
    CImGui.InvisibleButton("##canvas", canvas_size,
        CImGui.ImGuiButtonFlags_MouseButtonLeft | CImGui.ImGuiButtonFlags_MouseButtonRight)
    is_hovered = CImGui.IsItemHovered()

    draw_list = CImGui.GetWindowDrawList()
    canvas_max = CImGui.ImVec2(origin.x + canvas_w, origin.y + canvas_h)
    CImGui.PushClipRect(draw_list, origin, canvas_max, true)

    bg_col = col_u32(effective_bg_color(state), 1.0f0)
    CImGui.AddRectFilled(draw_list, origin, canvas_max, bg_col)

    if !isnothing(rt.tex_ref)
        p_min = image_to_screen(SVector(0.0, 0.0), origin, state.cam_offset, state.cam_zoom)
        p_max = image_to_screen(SVector(Float64(rt.img_w), Float64(rt.img_h)), origin, state.cam_offset, state.cam_zoom)
        CImGui.AddImage(draw_list, rt.tex_ref, p_min, p_max)
    end

    io = CImGui.GetIO()
    mouse_pos = CImGui.GetMousePos()

    effective_pick = max(pick_thresh_px, Float64(marker_radius_px(rt)) * 1.25)

    if is_hovered
        wheel = Float64(unsafe_load(io.MouseWheel))
        if wheel != 0.0
            img_before = screen_to_image(mouse_pos, origin, state.cam_offset, state.cam_zoom)
            factor = wheel > 0 ? 1.12^wheel : (1.0 / 1.12)^(-wheel)
            new_zoom = clamp(state.cam_zoom * factor, 0.05, 50.0)
            state.cam_zoom = new_zoom
            state.cam_offset = SVector{2, Float64}(
                Float64(mouse_pos.x) - Float64(origin.x) - img_before[1] * new_zoom,
                Float64(mouse_pos.y) - Float64(origin.y) - img_before[2] * new_zoom,
            )
        end

        if CImGui.IsMouseDragging(CImGui.ImGuiMouseButton_Right, 0.0f0)
            delta = unsafe_load(io.MouseDelta)
            state.cam_offset = state.cam_offset + SVector{2, Float64}(Float64(delta.x), Float64(delta.y))
        end

        ctrl_down = unsafe_load(io.KeyCtrl)
        if ctrl_down && CImGui.IsMouseClicked(CImGui.ImGuiMouseButton_Left)
            fit_image_to_canvas!(state, rt, canvas_size)
        elseif CImGui.IsMouseClicked(CImGui.ImGuiMouseButton_Left)
            idx = state.freeze_scale ? -1 :
                find_closest_screen_point(state.scale_rect, mouse_pos, origin, state.cam_offset, state.cam_zoom, effective_pick)
            if idx != -1
                rt.dragged_target = :scale
                rt.dragged_index = idx
            else
                sync_idx = -1
                if state.sync_export
                    best_dx = effective_pick
                    for i in 1:2
                        sx = image_to_screen(SVector(state.sync_x_img[i], 0.0), origin, state.cam_offset, state.cam_zoom).x
                        dx = abs(Float64(mouse_pos.x - sx))
                        if dx < best_dx
                            best_dx = dx
                            sync_idx = i
                        end
                    end
                end
                if sync_idx != -1
                    rt.dragged_target = :sync_line
                    rt.dragged_index = sync_idx
                else
                    cd = state.all_curves[state.edited_curve_id]
                    idx = find_closest_screen_point(control_points(cd.curve), mouse_pos, origin, state.cam_offset, state.cam_zoom, effective_pick)
                    if idx != -1
                        rt.dragged_target = :curve
                        rt.dragged_index = idx
                        rt.prev_drag_img = screen_to_image(mouse_pos, origin, state.cam_offset, state.cam_zoom)
                        rt.stuck_x_line = 0
                        rt.stuck_y_line = 0
                    end
                end
            end
        end

        if !unsafe_load(io.WantTextInput)
            img_pos = screen_to_image(mouse_pos, origin, state.cam_offset, state.cam_zoom)
            cd = state.all_curves[state.edited_curve_id]
            if CImGui.IsKeyPressed(CImGui.ImGuiKey_A, false)
                state.all_curves[state.edited_curve_id] = add(cd, img_pos)
            elseif CImGui.IsKeyPressed(CImGui.ImGuiKey_D, false)
                state.all_curves[state.edited_curve_id] = rem(cd, img_pos)
            elseif CImGui.IsKeyPressed(CImGui.ImGuiKey_S, false)
                state.all_curves[state.edited_curve_id] = toggle_sharp(cd, img_pos)
            elseif CImGui.IsKeyPressed(CImGui.ImGuiKey_B, false)
                toggle_invert_bg!(state, rt)
            end
        end
    end

    if rt.dragged_target != :none && CImGui.IsMouseDown(CImGui.ImGuiMouseButton_Left)
        img_pos = screen_to_image(mouse_pos, origin, state.cam_offset, state.cam_zoom)
        if rt.dragged_target == :scale
            cx = clamp(img_pos[1], 0.0, Float64(rt.img_w))
            cy = clamp(img_pos[2], 0.0, Float64(rt.img_h))
            state.scale_rect[rt.dragged_index] = SVector{2, Float32}(cx, cy)
            state.sync_export && _sync_export_ui!(state, rt)
        elseif rt.dragged_target == :sync_line
            lo, hi = overlap_x_bounds(state.all_curves)
            if lo <= hi
                if rt.dragged_index == 1
                    state.sync_x_img[1] = clamp(img_pos[1], lo, state.sync_x_img[2])
                else
                    state.sync_x_img[2] = clamp(img_pos[1], state.sync_x_img[1], hi)
                end
                _sync_export_ui!(state, rt)
            end
        elseif rt.dragged_target == :curve
            cd = state.all_curves[state.edited_curve_id]
            unstick_thresh = 18.0 / state.cam_zoom
            stick_pos, sx, sy = apply_scale_stick(
                rt.prev_drag_img, img_pos, state.scale_rect, state.scale_stick,
                rt.stuck_x_line, rt.stuck_y_line, unstick_thresh
            )
            rt.stuck_x_line = sx
            rt.stuck_y_line = sy
            rt.prev_drag_img = img_pos
            move!(cd, rt.dragged_index, stick_pos)
            state.sync_export && _sync_export_ui!(state, rt)
        end
    elseif !CImGui.IsMouseDown(CImGui.ImGuiMouseButton_Left)
        rt.dragged_target = :none
        rt.dragged_index = 0
        rt.stuck_x_line = 0
        rt.stuck_y_line = 0
    end

    for (i, cd) in enumerate(state.all_curves)
        i == state.edited_curve_id && continue
        draw_curve!(draw_list, cd, rt, origin, state.cam_offset, state.cam_zoom; is_active = false)
    end
    active_cd = state.all_curves[state.edited_curve_id]
    active_pt_idx = if rt.dragged_target == :curve
        rt.dragged_index
    elseif is_hovered && rt.dragged_target == :none
        find_closest_screen_point(control_points(active_cd.curve), mouse_pos, origin, state.cam_offset, state.cam_zoom, effective_pick)
    else
        -1
    end
    draw_curve!(draw_list, active_cd, rt, origin, state.cam_offset, state.cam_zoom;
                is_active = true, highlighted_idx = active_pt_idx, halo_rgb = _adaptive_halo_rgb(state))
    active_scale_idx = if rt.dragged_target == :scale
        rt.dragged_index
    elseif is_hovered && rt.dragged_target == :none && !state.freeze_scale
        find_closest_screen_point(state.scale_rect, mouse_pos, origin, state.cam_offset, state.cam_zoom, effective_pick)
    else
        -1
    end
    draw_scale_markers!(draw_list, state, rt, origin, state.cam_offset, state.cam_zoom; highlighted_idx = active_scale_idx)
    draw_sync_lines!(draw_list, state, rt, origin, state.cam_offset, state.cam_zoom)
    draw_export_preview!(draw_list, state, rt, origin, state.cam_offset, state.cam_zoom)

    help_text = "Keys: 'a' add | 'd' delete | 's' sharp | 'b' invert | Ctrl+V paste  |  Scroll: zoom | RMB: pan | Ctrl+LMB: reset | Drop image"
    txt_sz = CImGui.CalcTextSize(help_text)
    pad_x = 12.0f0
    pad_y = 6.0f0
    banner_w = txt_sz.x + 2.0f0 * pad_x
    banner_h = txt_sz.y + 2.0f0 * pad_y
    bx = origin.x + max(8.0f0, (canvas_w - banner_w) * 0.5f0)
    by = origin.y + 10.0f0
    CImGui.AddRectFilled(draw_list, CImGui.ImVec2(bx, by), CImGui.ImVec2(bx + banner_w, by + banner_h),
                         col_u32(RGB(0.08, 0.08, 0.10), 0.72f0), 6.0f0)
    CImGui.AddText(draw_list, CImGui.ImVec2(bx + pad_x, by + pad_y),
                   col_u32(RGB(0.92, 0.92, 0.95), 0.95f0), help_text)

    CImGui.PopClipRect(draw_list)
    return nothing
end

function render_sidebar!(state::AppState, rt::GuiRuntime)
    if rt.last_curve_id != state.edited_curve_id
        _sync_curve_ui!(state, rt)
    end

    CImGui.Text("Scale")
    CImGui.Separator()
    freeze_ref = Ref(state.freeze_scale)
    if CImGui.Checkbox("Freeze scale markers", freeze_ref)
        state.freeze_scale = freeze_ref[]
    end

    scale_labels = ("X1", "X2", "Y1", "Y2")
    input_w = 110.0f0
    max_label_w = maximum(lbl -> CImGui.CalcTextSize(lbl).x, scale_labels)
    base_x = CImGui.GetCursorPosX()
    snap_x = base_x + input_w + max_label_w + 24.0f0

    CImGui.Text("Scale")
    CImGui.SameLine()
    CImGui.SetCursorPosX(snap_x)
    CImGui.Text("Snap")

    for i in 1:4
        CImGui.PushItemWidth(input_w)
        if CImGui.InputText(scale_labels[i], pointer(rt.scale_bufs[i]), length(rt.scale_bufs[i]), CImGui.ImGuiInputTextFlags_EnterReturnsTrue)
            parsed = tryparse(Float64, strip(_read_name_buf(rt.scale_bufs[i])))
            if !isnothing(parsed) && isfinite(parsed)
                state.plot_range[i] = parsed
                _sync_name_buf!(rt.scale_bufs[i], string(parsed))
                state.sync_export && _sync_export_ui!(state, rt)
                state.status_text = "$(scale_labels[i]) set to $(state.plot_range[i])"
            else
                _sync_name_buf!(rt.scale_bufs[i], string(state.plot_range[i]))
                state.status_text = "Invalid number for $(scale_labels[i])"
            end
        end
        CImGui.PopItemWidth()
        CImGui.SameLine()
        CImGui.SetCursorPosX(snap_x)
        stick_ref = Ref(state.scale_stick[i])
        if CImGui.Checkbox("##stick_$i", stick_ref)
            state.scale_stick[i] = stick_ref[]
        end
        if CImGui.IsItemHovered()
            CImGui.SetTooltip("Stick dragged points when crossing $(scale_labels[i])")
        end
    end

    logx_ref = Ref(state.scale_type[1] == :log)
    if CImGui.Checkbox("Log X", logx_ref)
        state.scale_type[1] = logx_ref[] ? :log : :linear
        state.sync_export && _sync_export_ui!(state, rt)
    end
    CImGui.SameLine()
    logy_ref = Ref(state.scale_type[2] == :log)
    if CImGui.Checkbox("Log Y", logy_ref)
        state.scale_type[2] = logy_ref[] ? :log : :linear
    end

    inv_ref = Ref(state.invert_bg)
    if CImGui.Checkbox("Invert image (b)", inv_ref)
        toggle_invert_bg!(state, rt)
    end
    if CImGui.Button("Paste Image (Ctrl+V)", CImGui.ImVec2(-1.0f0, 0.0f0))
        paste_clipboard_image!(state, rt)
    end

    CImGui.Spacing()
    CImGui.Dummy(CImGui.ImVec2(0.0f0, 10.0f0))
    CImGui.Text("Curves")
    CImGui.Separator()

    active_cd = state.all_curves[state.edited_curve_id]
    swatch_w = 28.0f0
    line_h = CImGui.GetTextLineHeight()
    combo_w = CImGui.GetContentRegionAvail().x - swatch_w - 8.0f0
    bg_u32 = col_u32(effective_bg_color(state), 1.0f0)
    let p = CImGui.GetCursorScreenPos(), dl = CImGui.GetWindowDrawList(), fh = CImGui.GetFrameHeight()
        cy = p.y + fh * 0.5f0
        sw_col = col_u32(active_cd.color, 0.85f0)
        sw_thick = clamp(active_cd.width * 0.5f0, 1.5f0, 8.0f0)
        CImGui.AddRectFilled(dl, p, CImGui.ImVec2(p.x + swatch_w, p.y + fh), bg_u32, 2.0f0)
        CImGui.AddLine(dl, CImGui.ImVec2(p.x + 2.0f0, cy), CImGui.ImVec2(p.x + swatch_w - 2.0f0, cy), sw_col, sw_thick)
        CImGui.Dummy(CImGui.ImVec2(swatch_w, fh))
    end
    CImGui.SameLine()
    CImGui.PushItemWidth(max(combo_w, 80.0f0))
    if CImGui.BeginCombo("##curve_select", active_cd.name)
        dl = CImGui.GetWindowDrawList()
        for (i, cd) in enumerate(state.all_curves)
            is_sel = (i == state.edited_curve_id)
            p = CImGui.GetCursorScreenPos()
            cy = p.y + line_h * 0.5f0
            sw_col = col_u32(cd.color, 0.85f0)
            sw_thick = clamp(cd.width * 0.5f0, 1.5f0, 8.0f0)
            CImGui.AddRectFilled(dl, p, CImGui.ImVec2(p.x + swatch_w, p.y + line_h), bg_u32, 2.0f0)
            CImGui.AddLine(dl, CImGui.ImVec2(p.x + 2.0f0, cy), CImGui.ImVec2(p.x + swatch_w - 2.0f0, cy), sw_col, sw_thick)
            CImGui.Dummy(CImGui.ImVec2(swatch_w, line_h))
            CImGui.SameLine()
            if CImGui.Selectable("$(cd.name)##curve_$i", is_sel)
                state.edited_curve_id = i
                _sync_curve_ui!(state, rt)
            end
            is_sel && CImGui.SetItemDefaultFocus()
        end
        CImGui.EndCombo()
    end
    CImGui.PopItemWidth()

    if CImGui.Button("Add Curve")
        X1, X2, Y1, Y2 = state.scale_rect
        bbox = (X1[1], X2[1], Y1[2], Y2[2])
        n = length(state.all_curves) + 1
        col = state.cmap[mod1(n, length(state.cmap))]
        push!(state.all_curves, CurveData(bbox, "Curve $n", col))
        state.edited_curve_id = length(state.all_curves)
        _sync_curve_ui!(state, rt)
        state.status_text = "Added Curve $n"
    end
    CImGui.SameLine()
    if CImGui.Button("Remove") && length(state.all_curves) > 1
        removed_name = active_cd.name
        deleteat!(state.all_curves, state.edited_curve_id)
        state.edited_curve_id = clamp(state.edited_curve_id, 1, length(state.all_curves))
        _sync_curve_ui!(state, rt)
        state.status_text = "Removed $removed_name"
    end

    CImGui.Spacing()
    CImGui.Dummy(CImGui.ImVec2(0.0f0, 10.0f0))
    CImGui.Text("Current Curve")
    CImGui.Separator()

    active_cd = state.all_curves[state.edited_curve_id]
    CImGui.PushItemWidth(-1.0f0)
    if CImGui.InputText("##curve_name", pointer(rt.name_buf), length(rt.name_buf), CImGui.ImGuiInputTextFlags_EnterReturnsTrue)
        new_name = _read_name_buf(rt.name_buf)
        if !isempty(new_name)
            state.all_curves[state.edited_curve_id] = update(active_cd; name = new_name)
            state.status_text = "Renamed curve to $new_name"
        end
    end
    CImGui.PopItemWidth()

    CImGui.Spacing()
    CImGui.Text("Palette")
    for (row_idx, pal) in enumerate((state.palette_normal, state.palette_inverted))
        CImGui.PushStyleVar(CImGui.ImGuiStyleVar_ItemSpacing, CImGui.ImVec2(3.0f0, 3.0f0))
        for (col_idx, c) in enumerate(pal)
            col_idx > 1 && CImGui.SameLine()
            iv4 = CImGui.ImVec4(Float32(c.r), Float32(c.g), Float32(c.b), 1.0f0)
            if CImGui.ColorButton("##pal_$(row_idx)_$(col_idx)", iv4, CImGui.ImGuiColorEditFlags_NoTooltip, CImGui.ImVec2(17.0f0, 17.0f0))
                state.all_curves[state.edited_curve_id] = update(state.all_curves[state.edited_curve_id]; color = c)
                rt.color_buf[1] = Float32(c.r)
                rt.color_buf[2] = Float32(c.g)
                rt.color_buf[3] = Float32(c.b)
            end
        end
        CImGui.PopStyleVar()
    end

    if CImGui.ColorEdit3("Color", pointer(rt.color_buf), CImGui.ImGuiColorEditFlags_NoInputs)
        new_col = RGB{Float64}(rt.color_buf[1], rt.color_buf[2], rt.color_buf[3])
        state.all_curves[state.edited_curve_id] = update(state.all_curves[state.edited_curve_id]; color = new_col)
    end
    CImGui.SameLine()
    CImGui.PushItemWidth(-1.0f0)
    if CImGui.SliderFloat("##curve_width", rt.width_ref, 1.0f0, 20.0f0, "%.1f px")
        state.all_curves[state.edited_curve_id] = update(state.all_curves[state.edited_curve_id]; width = rt.width_ref[])
    end
    CImGui.PopItemWidth()

    CImGui.Spacing()
    CImGui.Text("Curve type")
    active_cd = state.all_curves[state.edited_curve_id]
    cur_itp_idx = ITP_Dict[active_cd.curve_type]
    CImGui.PushItemWidth(-1.0f0)
    if CImGui.BeginCombo("##curve_type", InterpolationTypeNames[cur_itp_idx])
        for (i, ct_name) in enumerate(InterpolationTypeNames)
            is_sel = (i == cur_itp_idx)
            if CImGui.Selectable(ct_name, is_sel)
                new_ct = InterpolationTypeList[i]
                state.all_curves[state.edited_curve_id] = change_curve_type(active_cd, new_ct)
                state.status_text = "Changed curve type to $ct_name"
            end
            is_sel && CImGui.SetItemDefaultFocus()
        end
        CImGui.EndCombo()
    end
    CImGui.PopItemWidth()

    return nothing
end

function render_bottombar!(state::AppState, rt::GuiRuntime)
    formats = (:csv, :tab, :space, :semicolon)
    format_names = ("CSV (,)", "Tab (\\t)", "Space ( )", "Semicolon (;)")

    ctrl_spacing = 24.0f0

    CImGui.PushItemWidth(90.0f0)
    if CImGui.InputInt("Points", rt.export_num_ref, 0, 0)
        state.num_export = max(2, Int(rt.export_num_ref[]))
        rt.export_num_ref[] = Cint(state.num_export)
    end
    CImGui.PopItemWidth()

    CImGui.SameLine(0.0f0, ctrl_spacing)
    cur_fmt_idx = something(findfirst(==(state.export_format), formats), 1)
    CImGui.PushItemWidth(120.0f0)
    if CImGui.BeginCombo("##export_fmt", format_names[cur_fmt_idx])
        for (i, fn) in enumerate(format_names)
            is_sel = (i == cur_fmt_idx)
            if CImGui.Selectable(fn, is_sel)
                state.export_format = formats[i]
            end
            is_sel && CImGui.SetItemDefaultFocus()
        end
        CImGui.EndCombo()
    end
    CImGui.PopItemWidth()

    CImGui.SameLine(0.0f0, ctrl_spacing)
    sync_ref = Ref(state.sync_export)
    if CImGui.Checkbox("Sync X", sync_ref)
        state.sync_export = sync_ref[]
        if state.sync_export
            lo, hi = overlap_x_bounds(state.all_curves)
            state.sync_x_img[1] = lo
            state.sync_x_img[2] = hi
            _sync_export_ui!(state, rt)
        end
    end

    if state.sync_export
        CImGui.SameLine(0.0f0, ctrl_spacing)
        single_ref = Ref(state.sync_single_file)
        if CImGui.Checkbox("Single File", single_ref)
            state.sync_single_file = single_ref[]
        end
    else
        CImGui.SameLine(0.0f0, ctrl_spacing)
        horiz_ref = Ref(state.export_horizontal)
        if CImGui.Checkbox("Sample in X", horiz_ref)
            state.export_horizontal = horiz_ref[]
        end
    end

    CImGui.Spacing()
    preview_ref = Ref(rt.preview_export)
    if CImGui.Checkbox("Preview", preview_ref)
        rt.preview_export = preview_ref[]
    end

    if state.sync_export
        sync_row_spacing = 32.0f0
        CImGui.SameLine(0.0f0, sync_row_spacing)
        lo, hi = overlap_x_bounds(state.all_curves)
        CImGui.PushItemWidth(100.0f0)
        if CImGui.InputText("xmin", pointer(rt.sync_bufs[1]), length(rt.sync_bufs[1]), CImGui.ImGuiInputTextFlags_EnterReturnsTrue)
            parsed = tryparse(Float64, strip(_read_name_buf(rt.sync_bufs[1])))
            if !isnothing(parsed) && isfinite(parsed)
                x_img = out_x_to_img_x(parsed, state.scale_rect, state.plot_range, state.scale_type[1])
                state.sync_x_img[1] = clamp(x_img, lo, state.sync_x_img[2])
            end
            _sync_export_ui!(state, rt)
        end
        CImGui.PopItemWidth()
        CImGui.SameLine(0.0f0, sync_row_spacing)
        CImGui.PushItemWidth(100.0f0)
        if CImGui.InputText("xmax", pointer(rt.sync_bufs[2]), length(rt.sync_bufs[2]), CImGui.ImGuiInputTextFlags_EnterReturnsTrue)
            parsed = tryparse(Float64, strip(_read_name_buf(rt.sync_bufs[2])))
            if !isnothing(parsed) && isfinite(parsed)
                x_img = out_x_to_img_x(parsed, state.scale_rect, state.plot_range, state.scale_type[1])
                state.sync_x_img[2] = clamp(x_img, state.sync_x_img[1], hi)
            end
            _sync_export_ui!(state, rt)
        end
        CImGui.PopItemWidth()
    end

    CImGui.Spacing()
    btn_w = 110.0f0
    box_w = CImGui.GetContentRegionAvail().x
    if box_w > btn_w
        CImGui.SetCursorPosX(CImGui.GetCursorPosX() + (box_w - btn_w) * 0.5f0)
    end
    if CImGui.Button("Export", CImGui.ImVec2(btn_w, 0.0f0))
        try
            default_dir = (!isnothing(state.export_folder) && isdir(state.export_folder)) ? state.export_folder : homedir()
            if state.sync_export
                lo, hi = overlap_x_bounds(state.all_curves)
                if lo >= hi
                    error("Curves have no overlapping X interval")
                end
                if state.sync_single_file
                    flt = state.export_format == :csv ? "csv" : "txt"
                    chosen = NativeFileDialog.save_file(default_dir; filterlist = flt)
                    if isempty(chosen)
                        state.status_text = "Export cancelled"
                    else
                        state.export_folder = dirname(chosen)
                        export_curves(state.all_curves, state.scale_rect, state.plot_range, state.scale_type;
                                      N = state.num_export,
                                      format = state.export_format,
                                      export_folder = state.export_folder,
                                      sample_horizontal = false,
                                      sync_x = (state.sync_x_img[1], state.sync_x_img[2]),
                                      sync_filename = chosen,
                                      sync_single_file = true)
                        state.status_text = "Exported $(basename(chosen))"
                    end
                else
                    chosen = NativeFileDialog.pick_folder(default_dir)
                    if isempty(chosen)
                        state.status_text = "Export cancelled"
                    else
                        state.export_folder = chosen
                        export_curves(state.all_curves, state.scale_rect, state.plot_range, state.scale_type;
                                      N = state.num_export,
                                      format = state.export_format,
                                      export_folder = chosen,
                                      sample_horizontal = false,
                                      sync_x = (state.sync_x_img[1], state.sync_x_img[2]),
                                      sync_single_file = false)
                        state.status_text = "Exported $(length(state.all_curves)) curve(s) to $chosen"
                    end
                end
            else
                chosen = NativeFileDialog.pick_folder(default_dir)
                if isempty(chosen)
                    state.status_text = "Export cancelled"
                else
                    state.export_folder = chosen
                    export_curves(state.all_curves, state.scale_rect, state.plot_range, state.scale_type;
                                  N = state.num_export,
                                  format = state.export_format,
                                  export_folder = chosen,
                                  sample_horizontal = state.export_horizontal)
                    state.status_text = "Exported $(length(state.all_curves)) curve(s) to $chosen"
                end
            end
        catch e
            state.status_text = "Export error: $(sprint(showerror, e))"
        end
    end

    CImGui.Spacing()
    status_str = "Status: $(state.status_text)"
    txt_w = CImGui.CalcTextSize(status_str).x
    box_w = CImGui.GetContentRegionAvail().x
    if box_w > txt_w
        CImGui.SetCursorPosX(CImGui.GetCursorPosX() + (box_w - txt_w) * 0.5f0)
    end
    CImGui.TextDisabled(status_str)
    return nothing
end

function main(;
        num_colors = 32,
        sidebar_width = 260.0f0,
        bottombar_height = 148.0f0,
        PICK_THRESHOLD = 12.0,
        number_of_fine_points = 1000,
        window_size = (1150, 780),
    )

    assets_folder = joinpath(dirname(@__DIR__), "assets")
    init_img = try
        _load_image(joinpath(assets_folder, "example_raster_plot.jpg"))
    catch
        fill(RGB(0.1, 0.1, 0.1), 480, 640)
    end

    state = AppState(init_img; num_colors)
    rt = GuiRuntime(state; num_eval_points = number_of_fine_points)

    CImGui.set_backend(:GlfwOpenGL3)
    ctx = CImGui.CreateContext()
    CImGui.StyleColorsDark()
    style = Ptr{CImGui.lib.ImGuiStyle}(CImGui.GetStyle())
    style.FontScaleMain = 1.25f0

    CImGui.render(ctx; window_size, window_title = "YetAnotherPlotDigitizer") do
        if !rt.drop_registered
            win = GLFW.GetCurrentContext()
            if win.handle != C_NULL
                GLFW.SetDropCallback(win, (_, paths) -> begin
                    if !isempty(paths)
                        rt.pending_drop = first(paths)
                    end
                end)
                rt.drop_registered = true
            end
        end

        if isnothing(rt.tex_ref)
            upload_image_texture!(rt, state.ref_img)
        end

        if !isnothing(rt.pending_drop)
            path = rt.pending_drop
            rt.pending_drop = nothing
            load_image_file!(state, rt, path)
        end

        vp = CImGui.GetMainViewport()
        vp_pos = unsafe_load(vp.WorkPos)
        vp_size = unsafe_load(vp.WorkSize)
        CImGui.SetNextWindowPos(vp_pos)
        CImGui.SetNextWindowSize(vp_size)

        flags = CImGui.ImGuiWindowFlags_NoTitleBar |
                CImGui.ImGuiWindowFlags_NoResize |
                CImGui.ImGuiWindowFlags_NoMove |
                CImGui.ImGuiWindowFlags_NoCollapse |
                CImGui.ImGuiWindowFlags_NoBringToFrontOnFocus

        if CImGui.Begin("##MainWindow", C_NULL, flags)
            io = CImGui.GetIO()
            if !unsafe_load(io.WantTextInput) && unsafe_load(io.KeyCtrl) && CImGui.IsKeyPressed(CImGui.ImGuiKey_V, false)
                paste_clipboard_image!(state, rt)
            end
            avail = CImGui.GetContentRegionAvail()
            canvas_w = max(avail.x - sidebar_width - 8.0f0, 100.0f0)
            canvas_h = max(avail.y - bottombar_height - 8.0f0, 100.0f0)

            if CImGui.BeginChild("##CanvasPane", CImGui.ImVec2(canvas_w, canvas_h), false)
                render_canvas!(state, rt, CImGui.GetContentRegionAvail(); pick_thresh_px = Float64(PICK_THRESHOLD))
            end
            CImGui.EndChild()

            CImGui.SameLine()
            if CImGui.BeginChild("##SidebarPane", CImGui.ImVec2(sidebar_width, canvas_h), true)
                render_sidebar!(state, rt)
            end
            CImGui.EndChild()

            bottom_box_w = min(canvas_w, 600.0f0)
            CImGui.SetCursorPosX(CImGui.GetCursorPosX() + max(0.0f0, (canvas_w - bottom_box_w) * 0.5f0))
            if CImGui.BeginChild("##BottomPane", CImGui.ImVec2(bottom_box_w, bottombar_height), true)
                render_bottombar!(state, rt)
            end
            CImGui.EndChild()
        end
        CImGui.End()
    end

    return nothing
end
