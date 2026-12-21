# Common interface for all curve types (<: AbstractCurve)

"""
    control_points(c::AbstractCurve)

Return the control/interpolation points of `c`.
"""
control_points(c::AbstractCurve) = c.points

"""
    curve_type(c::AbstractCurve) -> Symbol

Return the symbol identifying the curve's type (e.g. `:bezier`, `:linear`, `:akima`).
"""
curve_type(::CubicBezierCurve) = :bezier
curve_type(c::InterpolationCurve) = c.kind

"""
    smoothness_flags(c::AbstractCurve) -> Vector{Bool}

Return per-control-point smoothness flags (only meaningful for `CubicBezierCurve`).
"""
smoothness_flags(c::CubicBezierCurve) = c.is_smooth
smoothness_flags(::InterpolationCurve) = Bool[]

"""
    make_curve(pts::Vector{SVector{2, T}}, ct::Symbol; is_smooth = nothing) where {T<:Real}

Construct a `CubicBezierCurve` or `InterpolationCurve` from `pts` and curve type `ct`.
"""
function make_curve(pts::Vector{SVector{2, T}}, ct::Symbol; is_smooth = nothing) where {T<:Real}
    @assert in(ct, InterpolationTypeList) "$ct not found in curve type list"
    if ct == :bezier
        if isnothing(is_smooth) || length(is_smooth) != div(length(pts) - 1, 3) + 1
            return CubicBezierCurve(pts)
        end
        return CubicBezierCurve(pts, is_smooth)
    end
    return InterpolationCurve(pts, ct)
end

# --- Mutation / editing operations returning a curve ---

function add_point(c::CubicBezierCurve, pos)
    C = CubicBezierCurve(copy(c.points), copy(c.is_smooth))
    segment_id = find_closest_projected_segment(C, pos)
    add_segment!(C, segment_id)
    return C
end

function add_point(c::InterpolationCurve, pos)
    pts = copy(c.points)
    add_point!(pts, pos)
    return InterpolationCurve(pts, c.kind)
end

function remove_point(c::CubicBezierCurve, pos)
    return delete_closest_segment(c, pos)
end

function remove_point(c::InterpolationCurve, pos)
    pts = copy(c.points)
    remove_point!(pts, pos; min_pts = minimum_points(c.kind))
    return InterpolationCurve(pts, c.kind)
end

function move!(c::InterpolationCurve, idx, pos)
    move_itp!(c.points, idx, pos)
    c.itp = make_new_interpolator(c.points, c.kind)
    return c
end

function move_point(c::CubicBezierCurve, idx, pos)
    move!(c, idx, pos)
    return c
end

function move_point(c::InterpolationCurve, idx, pos)
    return move!(c, idx, pos)
end

function toggle_sharp(c::CubicBezierCurve, pos)
    C = CubicBezierCurve(copy(c.points), copy(c.is_smooth))
    cp_id = find_closest_control_point_to_position(C, pos)
    toggle_smoothness(C, cp_id)
    return C
end

toggle_sharp(c::InterpolationCurve, pos) = c

# --- Evaluation & sampling ---

"""
    eval_curve!(buffer::AbstractVector{SVector{2, F}}, c::AbstractCurve) where {F<:AbstractFloat}

Overwrite `buffer` in-place with `length(buffer)` points sampled uniformly in the
parameter space of `c`, without allocating.
"""
function eval_curve!(buffer::AbstractVector{SVector{2, F}}, c::CubicBezierCurve) where {F<:AbstractFloat}
    M = length(buffer)
    M == 0 && return buffer
    pts = c.points
    if M == 1
        buffer[1] = SVector{2, F}(pts[1])
        return buffer
    end
    nseg = number_of_cubic_segments(pts)
    inv_denom = nseg / (M - 1)
    @inbounds for i in 1:M
        u = (i - 1) * inv_denom
        seg = min(floor(Int, u), nseg - 1)
        t = u - seg
        idx = 3 * seg + 1
        p = cubic_bezier_point(t, pts[idx], pts[idx + 1], pts[idx + 2], pts[idx + 3])
        buffer[i] = SVector{2, F}(p[1], p[2])
    end
    return buffer
end

function eval_curve!(buffer::AbstractVector{SVector{2, F}}, c::InterpolationCurve) where {F<:AbstractFloat}
    M = length(buffer)
    M == 0 && return buffer
    itp = c.itp
    t_vec = itp.t
    t0 = first(t_vec)
    t1 = last(t_vec)
    if M == 1
        buffer[1] = SVector{2, F}(t0, itp(t0))
        return buffer
    end
    dt = (t1 - t0) / (M - 1)
    @inbounds for i in 1:M
        ti = i == M ? t1 : t0 + (i - 1) * dt
        ui = itp(ti)
        buffer[i] = SVector{2, F}(ti, ui)
    end
    return buffer
end

"""
    eval_curve(c::AbstractCurve; samples = 1000)

Evaluate `c` at `samples` points uniformly in parameter space (for rendering).
"""
function eval_curve(c::CubicBezierCurve; samples = 1000)
    nseg = number_of_cubic_segments(c.points)
    N_segments = round(Int, samples / nseg)
    return piecewise_cubic_bezier(c.points; N_segments)
end

function eval_curve(c::InterpolationCurve; samples = 1000)
    return eval_pts(c.itp; samples)
end

"""
    sample_curve(c::AbstractCurve; samples = 1000, arclen = false, lut_samples = 100)

Sample `samples` points from `c` (for exporting).
If `arclen` is `true`, samples are approximately uniform along the curve arclength;
otherwise samples are uniform in the first coordinate.
"""
function sample_curve(c::CubicBezierCurve; samples = 1000, arclen = false, lut_samples = 100)
    if arclen
        return sample_cubic_bezier_curve(c.points; samples, lut_samples)
    else
        return sample_cubic_bezier_curve_horizontally(c.points; samples, lut_samples)
    end
end

function sample_curve(c::InterpolationCurve; samples = 1000, arclen = false, lut_samples = 100)
    if arclen
        return eval_pts_arclen(c.itp; samples, LUT_size = lut_samples)
    else
        return eval_pts(c.itp; samples)
    end
end

"""
    sample_curve_at_x(c::AbstractCurve, xs::AbstractVector; lut_samples = 20)

Sample `c` at the exact X coordinates in `xs`.
"""
function sample_curve_at_x(c::CubicBezierCurve, xs::AbstractVector; lut_samples = 20)
    return sample_cubic_bezier_at_x(c.points, xs; lut_samples)
end

function sample_curve_at_x(c::InterpolationCurve{T}, xs::AbstractVector; lut_samples = 20) where {T}
    return [SVector{2, T}(T(x), T(c.itp(x))) for x in xs]
end

"""
    curve_x_bounds(c::AbstractCurve) -> Tuple{Float64, Float64}

Return `(xmin, xmax)` of the curve's X span in image coordinates.
"""
function curve_x_bounds(c::AbstractCurve)
    pts = control_points(c)
    x1, x2 = Float64(first(pts)[1]), Float64(last(pts)[1])
    return x1 <= x2 ? (x1, x2) : (x2, x1)
end

function find_closest_point_to_position(c::AbstractCurve, pos; thresh::Union{Nothing, Real} = nothing)
    pts = control_points(c)
    idx = -1
    dmin = Inf
    for i in eachindex(pts)
        dist = _norm2(pts[i] - pos)
        if dist < dmin
            idx = i
            dmin = dist
        end
    end
    if !isnothing(thresh) && dmin >= thresh
        return -1
    end
    return idx
end

function change_curve_type(c::AbstractCurve, ct::Symbol)
    @assert in(ct, InterpolationTypeList) "$ct not found in curve type list"
    ct == curve_type(c) && return c

    pts = copy(control_points(c))
    if !has_valid_number_of_points(length(pts), ct)
        reset_curve!(pts, ct)
    end

    if ct == :bezier
        is_smooth = fill(false, div(length(pts) - 1, 3) + 1)
        return CubicBezierCurve(pts, is_smooth)
    else
        make_valid!(pts, ct)
        return InterpolationCurve(pts, ct)
    end
end

# --- CurveData: named & colored wrapper around an AbstractCurve ---

struct CurveData{T<:Real, C<:AbstractCurve{T}}
    name::String
    color::Color
    width::Float32
    curve::C
end

function CurveData(name::String, color::Color, curve::C; width::Real = 8.0f0) where {T<:Real, C<:AbstractCurve{T}}
    return CurveData{T, C}(name, color, Float32(width), curve)
end

function CurveData(name::String, pts::Vector{SVector{2, T}}, color::Color, ct::Symbol, is_smooth::Vector{Bool}; width::Real = 8.0f0) where {T<:Real}
    curve = make_curve(pts, ct; is_smooth)
    return CurveData{T, typeof(curve)}(name, color, Float32(width), curve)
end

function Base.getproperty(CD::CurveData, s::Symbol)
    if s === :points
        return control_points(getfield(CD, :curve))
    elseif s === :curve_type
        return curve_type(getfield(CD, :curve))
    elseif s === :is_smooth
        return smoothness_flags(getfield(CD, :curve))
    end
    return getfield(CD, s)
end

add(CD::CurveData, pos) = CurveData(CD.name, CD.color, add_point(CD.curve, pos); width = CD.width)
rem(CD::CurveData, pos) = CurveData(CD.name, CD.color, remove_point(CD.curve, pos); width = CD.width)
move!(CD::CurveData, idx, pos) = (move!(CD.curve, idx, pos); CD)
move(CD::CurveData, idx, pos) = move!(CD, idx, pos)
toggle_sharp(CD::CurveData, pos) = CurveData(CD.name, CD.color, toggle_sharp(CD.curve, pos); width = CD.width)
change_curve_type(CD::CurveData, ct::Symbol) = CurveData(CD.name, CD.color, change_curve_type(CD.curve, ct); width = CD.width)

eval_curve!(buffer::AbstractVector{SVector{2, F}}, CD::CurveData) where {F<:AbstractFloat} =
    eval_curve!(buffer, CD.curve)
eval_curve(CD::CurveData; samples = 1000) = eval_curve(CD.curve; samples)
sample_curve(CD::CurveData; samples = 1000, arclen = false, lut_samples = 100) =
    sample_curve(CD.curve; samples, arclen, lut_samples)
sample_curve_at_x(CD::CurveData, xs::AbstractVector; lut_samples = 20) =
    sample_curve_at_x(CD.curve, xs; lut_samples)
curve_x_bounds(CD::CurveData) = curve_x_bounds(CD.curve)

function overlap_x_bounds(curves::AbstractVector)
    isempty(curves) && return (0.0, 0.0)
    lo = -Inf
    hi = Inf
    for cd in curves
        cmin, cmax = curve_x_bounds(cd)
        lo = max(lo, cmin)
        hi = min(hi, cmax)
    end
    return (lo, hi)
end
find_closest_point_to_position(CD::CurveData, pos; thresh::Union{Nothing, Real} = nothing) =
    find_closest_point_to_position(CD.curve, pos; thresh)

function update(CD::CurveData; name = nothing, color = nothing, width = nothing)
    new_name = isnothing(name) ? CD.name : name
    @assert typeof(new_name) == typeof(CD.name)

    new_color = isnothing(color) ? CD.color : color
    @assert typeof(new_color) == typeof(CD.color)

    new_width = isnothing(width) ? CD.width : Float32(width)

    return CurveData(new_name, new_color, CD.curve; width = new_width)
end

"""
    CurveData(bbox::Tuple{T, T, T, T}, name, color; itp = :bezier, width = 8.0f0) where T<:Real

Construct a default curve from a bounding box `(xmin, xmax, ymin, ymax)` with the
minimum number of points required for `itp`.
"""
function CurveData(bbox::Tuple{T, T, T, T}, name, color; itp::Symbol = :bezier, width::Real = 8.0f0) where {T<:Real}
    @assert in(itp, InterpolationTypeList)

    N = minimum_points(itp)
    x1, x2, y1, y2 = bbox
    P1 = SVector{2}(0.8 * x1 + 0.2 * x2, 0.8 * y1 + 0.2 * y2)
    PN = SVector{2}(0.2 * x1 + 0.8 * x2, 0.2 * y1 + 0.8 * y2)

    pts = [P1]
    m = N - 2
    if m > 0
        for i in 1:m
            t = i / (N - 1)
            push!(pts, P1 * (1 - t) + PN * t)
        end
    end
    push!(pts, PN)

    curve = make_curve(pts, itp)
    return CurveData(name, color, curve; width)
end
