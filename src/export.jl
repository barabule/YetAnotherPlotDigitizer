# GUI-agnostic coordinate transforms, export, and application state

function export_curves(ALL_CURVES, scale_rect, plot_range, scale_type;
                    N = 100,
                    format = :csv,
                    export_folder::Union{Nothing, String} = nothing,
                    sample_horizontal = false)

    if format == :csv
        ext, delim = ".csv", ','
    elseif format == :tab
        ext, delim = ".txt", '\t'
    elseif format == :space
        ext, delim = ".txt", ' '
    elseif format == :semicolon
        ext, delim = ".txt", ';'
    else
        error("Unsupported export format: $format")
    end

    X1, X2, Y1, Y2 = scale_rect
    source = (X1[1], X2[1], Y1[2], Y2[2])

    for CD in ALL_CURVES
        fn = isnothing(export_folder) ? CD.name * ext : joinpath(export_folder, CD.name * ext)
        data = sample_curve(CD; samples = N, arclen = !sample_horizontal)
        tdata = transform_pts(data, source, plot_range, scale_type)
        writedlm(fn, tdata, delim)
        @info "Exported" fn
    end

    return nothing
end

function transform_pts(PTS::Vector{PT}, source, target, scale_type) where PT
    out = zeros(eltype(source[1]), length(PTS), 2)
    for i in 1:2
        SP1, SP2 = source[2i - 1], source[2i]
        TP1, TP2 = target[2i - 1], target[2i]
        out[:, i] .= transform([p[i] for p in PTS], (SP1, SP2), (TP1, TP2), ScaleType(scale_type[i]))
    end
    return out
end

function transform(coords::Vector{T}, source::Tuple{T1, T1}, target::Tuple{T2, T2}, ::LinearScaleType) where {T, T1, T2}
    X1, X2 = source
    x1, x2 = target
    s = (x2 - x1) / (X2 - X1)
    return @. (coords - X1) * s + x1
end

function transform(coords::Vector{T}, source::Tuple{T1, T1}, target::Tuple{T2, T2}, ::LogScaleType) where {T, T1, T2}
    X1, X2 = source
    x1, x2 = target
    @assert x1 > 0 && x2 > 0 "Both target coordinates must be positive for logarithmic scaling!"
    lx1, lx2 = log(x1), log(x2)
    s = (lx2 - lx1) / (X2 - X1)
    return @. exp((coords - X1) * s + lx1)
end

function default_scale_markers(imsize)
    w, h = Float32(imsize[1]), Float32(imsize[2])
    return SVector{2, Float32}[
        SVector{2, Float32}(0.1f0 * w, 0.1f0 * h),
        SVector{2, Float32}(0.9f0 * w, 0.1f0 * h),
        SVector{2, Float32}(0.5f0 * w, 0.1f0 * h),
        SVector{2, Float32}(0.5f0 * w, 0.9f0 * h),
    ]
end

function reset_marker_positions!(imsize, markers)
    markers[] = default_scale_markers(imsize)
    return nothing
end

function get_initial_curve_pts(PTS)
    X1, X2, Y1, Y2 = PTS
    R1 = SVector{2, Float32}(X1[1], Y1[2])
    R2 = SVector{2, Float32}(X2[1], Y2[2])
    return SVector{2, Float32}[
        0.8f0 * R1 + 0.2f0 * R2,
        0.6f0 * R1 + 0.4f0 * R2,
        0.4f0 * R1 + 0.6f0 * R2,
        0.2f0 * R1 + 0.8f0 * R2,
    ]
end

is_bezier(s::Symbol) = (s == :bezier)

"""
    detect_dominant_bg(img) -> RGB{Float32}

Estimate the dominant background color of `img` using a strided 5-bit/channel RGB histogram.
"""
function detect_dominant_bg(img)
    h, w = size(img, 1), size(img, 2)
    (h == 0 || w == 0) && return RGB{Float32}(0.12f0, 0.12f0, 0.14f0)
    sy = max(1, div(h, 128))
    sx = max(1, div(w, 128))
    counts = zeros(Int, 32768)
    best_bin = 1
    best_count = 0
    @inbounds for y in 1:sy:h, x in 1:sx:w
        c = RGB{Float32}(img[y, x])
        r5 = clamp(round(Int, c.r * 31.0f0), 0, 31)
        g5 = clamp(round(Int, c.g * 31.0f0), 0, 31)
        b5 = clamp(round(Int, c.b * 31.0f0), 0, 31)
        bin = (r5 << 10) | (g5 << 5) | b5 + 1
        cnt = counts[bin] + 1
        counts[bin] = cnt
        if cnt > best_count
            best_count = cnt
            best_bin = bin
        end
    end
    idx = best_bin - 1
    r = ((idx >> 10) & 0x1f) / 31.0f0
    g = ((idx >> 5) & 0x1f) / 31.0f0
    b = (idx & 0x1f) / 31.0f0
    return RGB{Float32}(r, g, b)
end

"""
    AppState

GUI-agnostic application state holding image, scale calibration, curves,
export settings, and viewport state.
"""
mutable struct AppState
    cmap::Vector{RGB{Float64}}
    palette_normal::Vector{RGB{Float64}}
    palette_inverted::Vector{RGB{Float64}}
    ref_img::Any
    bg_color::RGB{Float32}
    invert_bg::Bool
    scale_rect::Vector{SVector{2, Float32}}
    scale_type::Vector{Symbol}
    plot_range::Vector{Float64}
    freeze_scale::Bool
    all_curves::Vector{CurveData}
    edited_curve_id::Int
    num_export::Int
    export_format::Symbol
    export_horizontal::Bool
    export_folder::Union{Nothing, String}
    status_text::String
    cam_offset::SVector{2, Float64}
    cam_zoom::Float64
end

function effective_bg_color(state::AppState)
    c = state.bg_color
    return state.invert_bg ? RGB{Float32}(1.0f0 - c.r, 1.0f0 - c.g, 1.0f0 - c.b) : c
end

"""
    make_bg_palettes(bg::Color; n::Int = 10) -> (normal, inverted)

Generate two `n`-color palettes using `Colors.distinguishable_colors` that are
perceptually distinguishable against `bg` (row 1) and `1 - bg` (row 2).
"""
function make_bg_palettes(bg::Color; n::Int = 10)
    bg64 = RGB{Float64}(bg)
    inv_bg64 = RGB{Float64}(1.0 - bg64.r, 1.0 - bg64.g, 1.0 - bg64.b)
    p_norm = RGB{Float64}.(distinguishable_colors(n, [bg64, rand(RGB{Float64})]; dropseed = true))
    p_inv = RGB{Float64}.(distinguishable_colors(n, [inv_bg64, rand(RGB{Float64})]; dropseed = true))
    return p_norm, p_inv
end

function AppState(ref_img; num_colors::Int = 32, palette_cols::Int = 10, num_export::Int = 100)
    bg_color = detect_dominant_bg(ref_img)
    p_norm, p_inv = make_bg_palettes(bg_color; n = palette_cols)
    cmap = vcat(p_norm, p_inv)
    scale_rect = default_scale_markers((size(ref_img, 2), size(ref_img, 1)))
    X1, X2, Y1, Y2 = scale_rect
    bbox = (X1[1], X2[1], Y1[2], Y2[2])
    cd_init = CurveData(bbox, "Curve 1", first(cmap))
    return AppState(
        cmap,
        p_norm,
        p_inv,
        ref_img,
        bg_color,
        false,
        scale_rect,
        [:linear, :linear],
        [0.0, 1.0, 0.0, 1.0],
        false,
        CurveData[cd_init],
        1,
        num_export,
        :csv,
        false,
        nothing,
        "Status",
        SVector{2, Float64}(0.0, 0.0),
        1.0,
    )
end
