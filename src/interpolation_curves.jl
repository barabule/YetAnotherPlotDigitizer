####  List of possible interpolation curves

const InterpolationTypeList = (
    :bezier,
    :linear,
    :akima,
    :pchip,
    :cubicspline,
    :quadraticspline,
    :constant,
    :smoothedconstant,
    :nearestneighbor,
)

const InterpolationTypeNames = (
    "Bezier",
    "Linear",
    "Akima",
    "PCHIP",
    "CubicSpline",
    "QuadraticSpline",
    "Constant",
    "SmoothedConstant",
    "NearestNeighbor",
)

const ITP_Dict = Dict{Symbol, Integer}(InterpolationTypeList[i] => i for i in eachindex(InterpolationTypeList))

abstract type AbstractPlotInterpolator{T<:Real} end

@inline function _search_interval(t::Vector{T}, ti::Real) where {T}
    idx = searchsortedlast(t, ti)
    return clamp(idx, 1, length(t) - 1)
end

@inline function _eval_hermite(t::Vector{T}, u::Vector{T}, d::Vector{T}, ti::Real) where {T}
    ti <= first(t) && return first(u)
    ti >= last(t) && return last(u)
    i = _search_interval(t, ti)
    h = t[i + 1] - t[i]
    h == 0 && return u[i]
    s = (ti - t[i]) / h
    s2 = s * s
    s3 = s2 * s
    h00 = 2 * s3 - 3 * s2 + 1
    h10 = s3 - 2 * s2 + s
    h01 = -2 * s3 + 3 * s2
    h11 = s3 - s2
    return T(h00 * u[i] + h10 * h * d[i] + h01 * u[i + 1] + h11 * h * d[i + 1])
end

# --- Linear ---
struct LinearInterp{T<:Real} <: AbstractPlotInterpolator{T}
    u::Vector{T}
    t::Vector{T}
end

function (itp::LinearInterp{T})(ti::Real) where {T}
    t, u = itp.t, itp.u
    ti <= first(t) && return first(u)
    ti >= last(t) && return last(u)
    i = _search_interval(t, ti)
    h = t[i + 1] - t[i]
    h == 0 && return u[i]
    s = (ti - t[i]) / h
    return T(u[i] * (1 - s) + u[i + 1] * s)
end

# --- Constant ---
struct ConstantInterp{T<:Real} <: AbstractPlotInterpolator{T}
    u::Vector{T}
    t::Vector{T}
end

function (itp::ConstantInterp{T})(ti::Real) where {T}
    t, u = itp.t, itp.u
    ti <= first(t) && return first(u)
    ti >= last(t) && return last(u)
    return u[_search_interval(t, ti)]
end

# --- Smoothed Constant ---
struct SmoothedConstantInterp{T<:Real} <: AbstractPlotInterpolator{T}
    u::Vector{T}
    t::Vector{T}
end

function (itp::SmoothedConstantInterp{T})(ti::Real) where {T}
    t, u = itp.t, itp.u
    n = length(t)
    ti <= first(t) && return first(u)
    ti >= last(t) && return last(u)
    i = _search_interval(t, ti)
    # Smoothly blend across 20% of the interval near interior knots
    if i < n - 1
        d = T(0.2) * min(t[i + 1] - t[i], t[i + 2] - t[i + 1])
        if ti > t[i + 1] - d && d > 0
            s = (ti - (t[i + 1] - d)) / (2 * d)
            w = s * s * (3 - 2 * s)
            return T(u[i] * (1 - w) + u[i + 1] * w)
        end
    end
    if i > 1
        d = T(0.2) * min(t[i] - t[i - 1], t[i + 1] - t[i])
        if ti < t[i] + d && d > 0
            s = (ti - (t[i] - d)) / (2 * d)
            w = s * s * (3 - 2 * s)
            return T(u[i - 1] * (1 - w) + u[i] * w)
        end
    end
    return u[i]
end

# --- Nearest Neighbor ---
struct NearestNeighborInterpolator{T<:Real} <: AbstractPlotInterpolator{T}
    u::Vector{T}
    t::Vector{T}

    function NearestNeighborInterpolator(u::Vector, t::Vector)
        @assert issorted(t) "t must be sorted!"
        @assert length(u) == length(t)
        T = promote_type(eltype(u), eltype(t))
        return new{T}(T.(u), T.(t))
    end
end

function (NN::NearestNeighborInterpolator{T})(ti::Real) where {T}
    u, t = NN.u, NN.t
    ti <= first(t) && return first(u)
    ti >= last(t) && return last(u)
    i = _search_interval(t, ti)
    return abs(ti - t[i]) <= abs(t[i + 1] - ti) ? u[i] : u[i + 1]
end

# --- Quadratic Spline ---
struct QuadraticSplineInterp{T<:Real} <: AbstractPlotInterpolator{T}
    u::Vector{T}
    t::Vector{T}
    b::Vector{T}
    c::Vector{T}

    function QuadraticSplineInterp(u::Vector, t::Vector)
        T = promote_type(eltype(u), eltype(t))
        uv, tv = T.(u), T.(t)
        n = length(tv)
        b = zeros(T, n - 1)
        c = zeros(T, n - 1)
        b[1] = (uv[2] - uv[1]) / (tv[2] - tv[1])
        for i in 1:(n - 1)
            h = tv[i + 1] - tv[i]
            slope = (uv[i + 1] - uv[i]) / h
            c[i] = (slope - b[i]) / h
            if i < n - 1
                b[i + 1] = b[i] + 2 * c[i] * h
            end
        end
        return new{T}(uv, tv, b, c)
    end
end

function (itp::QuadraticSplineInterp{T})(ti::Real) where {T}
    t, u = itp.t, itp.u
    ti <= first(t) && return first(u)
    ti >= last(t) && return last(u)
    i = _search_interval(t, ti)
    dx = ti - t[i]
    return T(u[i] + itp.b[i] * dx + itp.c[i] * dx * dx)
end

# --- Natural Cubic Spline ---
struct CubicSplineInterp{T<:Real} <: AbstractPlotInterpolator{T}
    u::Vector{T}
    t::Vector{T}
    d::Vector{T}

    function CubicSplineInterp(u::Vector, t::Vector)
        T = promote_type(eltype(u), eltype(t))
        uv, tv = T.(u), T.(t)
        n = length(tv)
        h = diff(tv)
        if n == 2
            s = (uv[2] - uv[1]) / h[1]
            return new{T}(uv, tv, T[s, s])
        end
        m_int = n - 2
        dl = [h[i] for i in 2:m_int]
        du = [h[i] for i in 2:m_int]
        diag = [2 * (h[i] + h[i + 1]) for i in 1:m_int]
        rhs = [6 * ((uv[i + 2] - uv[i + 1]) / h[i + 1] - (uv[i + 1] - uv[i]) / h[i]) for i in 1:m_int]
        M = zeros(T, n)
        # Solve tridiagonal system via Thomas algorithm (strictly diagonally dominant)
        for i in 2:m_int
            w = dl[i - 1] / diag[i - 1]
            diag[i] -= w * du[i - 1]
            rhs[i] -= w * rhs[i - 1]
        end
        M[n - 1] = rhs[m_int] / diag[m_int]
        for i in (m_int - 1):-1:1
            M[i + 1] = (rhs[i] - du[i] * M[i + 2]) / diag[i]
        end
        d = zeros(T, n)
        for i in 1:(n - 1)
            d[i] = (uv[i + 1] - uv[i]) / h[i] - h[i] * (2 * M[i] + M[i + 1]) / 6
        end
        d[n] = (uv[n] - uv[n - 1]) / h[n - 1] + h[n - 1] * M[n - 1] / 6
        return new{T}(uv, tv, d)
    end
end

(itp::CubicSplineInterp)(ti::Real) = _eval_hermite(itp.t, itp.u, itp.d, ti)

# --- PCHIP (Fritsch-Carlson) ---
struct PCHIPInterp{T<:Real} <: AbstractPlotInterpolator{T}
    u::Vector{T}
    t::Vector{T}
    d::Vector{T}

    function PCHIPInterp(u::Vector, t::Vector)
        T = promote_type(eltype(u), eltype(t))
        uv, tv = T.(u), T.(t)
        n = length(tv)
        h = diff(tv)
        delta = [(uv[i + 1] - uv[i]) / h[i] for i in 1:(n - 1)]
        d = zeros(T, n)
        if n == 2
            d[1] = delta[1]
            d[2] = delta[1]
            return new{T}(uv, tv, d)
        end
        for k in 2:(n - 1)
            if delta[k - 1] * delta[k] > 0
                w1 = 2 * h[k] + h[k - 1]
                w2 = h[k] + 2 * h[k - 1]
                d[k] = (w1 + w2) / (w1 / delta[k - 1] + w2 / delta[k])
            end
        end
        d[1] = _pchip_endpoint(h[1], h[2], delta[1], delta[2])
        d[n] = _pchip_endpoint(h[end], h[end - 1], delta[end], delta[end - 1])
        return new{T}(uv, tv, d)
    end
end

function _pchip_endpoint(h1::T, h2::T, del1::T, del2::T) where {T}
    d = ((2 * h1 + h2) * del1 - h1 * del2) / (h1 + h2)
    if sign(d) != sign(del1)
        return zero(T)
    elseif sign(del1) != sign(del2) && abs(d) > abs(3 * del1)
        return 3 * del1
    end
    return d
end

(itp::PCHIPInterp)(ti::Real) = _eval_hermite(itp.t, itp.u, itp.d, ti)

# --- Akima ---
struct AkimaInterp{T<:Real} <: AbstractPlotInterpolator{T}
    u::Vector{T}
    t::Vector{T}
    d::Vector{T}

    function AkimaInterp(u::Vector, t::Vector)
        T = promote_type(eltype(u), eltype(t))
        uv, tv = T.(u), T.(t)
        n = length(tv)
        if n == 2
            s = (uv[2] - uv[1]) / (tv[2] - tv[1])
            return new{T}(uv, tv, T[s, s])
        end
        # Pad 2 virtual slopes on each end: indices 1..n+3 correspond to m_{-1}..m_{n+1}
        m = zeros(T, n + 3)
        for i in 1:(n - 1)
            m[i + 2] = (uv[i + 1] - uv[i]) / (tv[i + 1] - tv[i])
        end
        m[2] = 2 * m[3] - m[4]
        m[1] = 2 * m[2] - m[3]
        m[n + 2] = 2 * m[n + 1] - m[n]
        m[n + 3] = 2 * m[n + 2] - m[n + 1]

        d = zeros(T, n)
        for i in 1:n
            k = i + 2 # m[k] is m_i, m[k-1] is m_{i-1}
            w1 = abs(m[k + 1] - m[k])
            w2 = abs(m[k - 1] - m[k - 2])
            if w1 + w2 == 0
                d[i] = T(0.5) * (m[k - 1] + m[k])
            else
                d[i] = (w1 * m[k - 1] + w2 * m[k]) / (w1 + w2)
            end
        end
        return new{T}(uv, tv, d)
    end
end

(itp::AkimaInterp)(ti::Real) = _eval_hermite(itp.t, itp.u, itp.d, ti)

const ITP = AbstractPlotInterpolator

"""
    InterpolationCurve{T<:Real, I<:ITP} <: AbstractCurve{T}

Unified curve wrapper around `AbstractPlotInterpolator`, storing the control points,
interpolation kind (`Symbol`), and the compiled interpolator instance.
"""
mutable struct InterpolationCurve{T<:Real, I<:ITP} <: AbstractCurve{T}
    points::Vector{SVector{2, T}}
    kind::Symbol
    itp::I

    function InterpolationCurve(pts::Vector{SVector{2, T}}, kind::Symbol) where {T<:Real}
        itp = make_new_interpolator(pts, kind)
        return new{T, typeof(itp)}(pts, kind, itp)
    end
end

function make_new_interpolator(pts::Vector{PT}, interpolatortype::Symbol) where PT
    if interpolatortype == :bezier
        return nothing
    end
    u, t = last.(pts), first.(pts)
    if !in(interpolatortype, InterpolationTypeList)
        error("Interpolation type not found: $(interpolatortype)")
    end
    @assert issorted(t) "t must be sorted!"

    if interpolatortype == :linear
        return LinearInterp(u, t)
    elseif interpolatortype == :akima
        return AkimaInterp(u, t)
    elseif interpolatortype == :constant
        return ConstantInterp(u, t)
    elseif interpolatortype == :smoothedconstant
        return SmoothedConstantInterp(u, t)
    elseif interpolatortype == :cubicspline
        return CubicSplineInterp(u, t)
    elseif interpolatortype == :pchip
        return PCHIPInterp(u, t)
    elseif interpolatortype == :quadraticspline
        return QuadraticSplineInterp(u, t)
    elseif interpolatortype == :nearestneighbor
        return NearestNeighborInterpolator(u, t)
    else
        error("Unsupported interpolation type: $(interpolatortype)")
    end
end

function find_closest(pts::Vector{PT}, pt) where PT
    dmin, idx = Inf, -1
    for i in eachindex(pts)
        dist = _norm2(pt - pts[i])
        if dist < dmin
            dmin = dist
            idx = i
        end
    end
    @assert idx != -1
    return idx
end

function move_itp!(pts::Vector{PT}, idx, position) where PT
    t = position[1]
    invalid = (idx != 1 && pts[idx - 1][1] >= t) || (idx != lastindex(pts) && pts[idx + 1][1] <= t)
    if !invalid
        pts[idx] = PT(position)
    end
    return nothing
end

function eval_pts(itp::ITP; samples = 1000)
    t = itp.t
    ti = LinRange(first(t), last(t), samples)
    return [SVector{2}(ti[i], itp(ti[i])) for i in eachindex(ti)]
end

function eval_pts_arclen(itp::ITP; samples = 1000, LUT_size = 100)
    t = itp.t
    u = itp.u

    tlut = LinRange(first(t), last(t), LUT_size)
    uLUT = [itp(x) for x in tlut]
    T = eltype(uLUT)
    LUT = vcat(T(0), cumsum([hypot(tlut[i] - tlut[i - 1], uLUT[i] - uLUT[i - 1]) for i in 2:LUT_size]))
    Ltotal = last(LUT)
    Li = LinRange(0, Ltotal, samples)

    P1 = SVector{2}(first(tlut), first(uLUT))
    PT = typeof(P1)
    out = [P1]
    previndex = 1
    for i in 2:(samples - 1)
        Ltarget = Li[i]
        for j in (previndex + 1):lastindex(LUT)
            if LUT[j] > Ltarget
                previndex = j - 1
                break
            end
        end
        s = (Ltarget - LUT[previndex]) / (LUT[previndex + 1] - LUT[previndex])
        s1, s2 = tlut[previndex], tlut[previndex + 1]
        tout = clamp(s1 * (1 - s) + s2 * s, first(t), last(t))
        push!(out, PT(tout, itp(tout)))
    end

    push!(out, PT(last(t), last(u)))
    return out
end

function add_point!(pts::Vector{PT}, pos) where PT
    idx = -1
    for (i, point) in enumerate(pts)
        if point[1] > pos[1]
            idx = i
            break
        end
    end
    if idx == -1
        push!(pts, PT(pos...))
    else
        splice!(pts, idx:(idx - 1), [PT(pos...)])
    end
    return nothing
end

function minimum_points(itp_type::Symbol)
    if in(itp_type, (:akima, :cubicspline, :quadratic, :pchip))
        return 3
    elseif in(itp_type, (:bspline, :bezier))
        return 4
    else
        return 2
    end
end

function remove_point!(pts::Vector{PT}, pos; min_pts = 2) where PT
    length(pts) <= min_pts && return nothing
    idx = find_closest(pts, pos)
    deleteat!(pts, idx)
    return nothing
end

has_valid_number_of_points(pts::Vector{PT}, itp::Symbol) where PT = has_valid_number_of_points(length(pts), itp)

function has_valid_number_of_points(N::Integer, itp::Symbol)
    ret = N >= minimum_points(itp)
    if itp == :bezier
        ret = ret && (mod(N - 1, 3) == 0)
    end
    return ret
end

function reset_curve!(pts::Vector{PT}, itp::Symbol) where PT
    N = length(pts)
    Nmin = minimum_points(itp)
    N == Nmin && return nothing

    P1, PN = pts[1], pts[N]

    if N > Nmin && itp == :bezier
        nsegs = div(N - 1, 3)
        next_N = 3 * nsegs + 1
        @assert next_N <= N
        m = N - next_N
        deleteat!(pts, 3:(3 + m - 1))
    elseif N < Nmin
        m = Nmin - N
        push!(pts, fill(zero(PT), m)...)
        dt = 1 / (Nmin - 1)
        for i in 1:Nmin
            t = (i - 1) * dt
            pts[i] = P1 * (1 - t) + PN * t
        end
    end
    @assert has_valid_number_of_points(pts, itp) "invalid number of points"
    return nothing
end

function make_valid!(pts::Vector{PT}, itp::Symbol) where PT
    itp == :bezier && return nothing
    ordering = sign(last(pts)[1] - first(pts)[1])
    for i in eachindex(pts)
        i == firstindex(pts) && continue
        ti = pts[i][1]
        ti_before = pts[i - 1][1]
        if sign(ti - ti_before) != ordering
            new_t = ti_before + ordering * 1e-3
            pts[i] = PT(new_t, pts[i][2])
        end
    end
    @assert issorted(first.(pts))
    return nothing
end
