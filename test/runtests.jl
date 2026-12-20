using Test
using StaticArrays
using Colors
import YetAnotherPlotDigitizer

const YAPD = YetAnotherPlotDigitizer

@testset "Unified AbstractCurve & CurveData" begin
    bbox = (0.0, 10.0, 0.0, 10.0)
    cd = YAPD.CurveData(bbox, "TestCurve", RGB(1.0, 0.0, 0.0); itp = :bezier)

    @test cd.curve isa YAPD.AbstractCurve
    @test cd.curve isa YAPD.CubicBezierCurve
    @test YAPD.curve_type(cd.curve) === :bezier
    @test cd.curve_type === :bezier
    @test length(YAPD.control_points(cd.curve)) == 4
    @test length(cd.points) == 4
    @test cd.width === 8.0f0

    cd_w = YAPD.update(cd; width = 12.5)
    @test cd_w.width === 12.5f0
    @test YAPD.add(cd_w, SVector(5.0, 5.0)).width === 12.5f0
    @test YAPD.change_curve_type(cd_w, :linear).width === 12.5f0

    # Add, move, toggle_sharp, remove on Bezier CurveData
    cd2 = YAPD.add(cd, SVector(5.0, 5.0))
    @test length(cd2.points) == 7

    cd3 = YAPD.move(cd2, 4, SVector(5.0, 6.0))
    @test cd3.points[4] == SVector(5.0, 6.0)

    cd4 = YAPD.toggle_sharp(cd3, SVector(5.0, 6.0))
    @test cd4.is_smooth[2] != cd3.is_smooth[2]

    cd5 = YAPD.rem(cd4, SVector(5.0, 6.0))
    @test length(cd5.points) == 4

    # Evaluate and sample Bezier
    pts_eval = YAPD.eval_curve(cd; samples = 50)
    @test !isempty(pts_eval)
    pts_arc = YAPD.sample_curve(cd; samples = 25, arclen = true)
    @test length(pts_arc) == 25
    pts_horiz = YAPD.sample_curve(cd; samples = 25, arclen = false)
    @test length(pts_horiz) == 25

    # Convert across all DataInterpolations + NearestNeighbor types
    for ct in YAPD.InterpolationTypeList
        ct == :bezier && continue
        cd_itp = YAPD.change_curve_type(cd, ct)
        @test cd_itp.curve isa YAPD.AbstractCurve
        @test cd_itp.curve isa YAPD.InterpolationCurve
        @test YAPD.curve_type(cd_itp.curve) === ct
        @test cd_itp.curve_type === ct

        # Common methods work uniformly
        cd_added = YAPD.add(cd_itp, SVector(5.0, 5.5))
        @test length(cd_added.points) == length(cd_itp.points) + 1

        ev = YAPD.eval_curve(cd_added; samples = 30)
        @test length(ev) == 30

        smp_x = YAPD.sample_curve(cd_added; samples = 20, arclen = false)
        @test length(smp_x) == 20

        smp_arc = YAPD.sample_curve(cd_added; samples = 20, arclen = true)
        @test length(smp_arc) == 20

        # toggle_sharp is a no-op for non-Bezier
        @test YAPD.toggle_sharp(cd_added, SVector(5.0, 5.5)).points == cd_added.points

        # Convert back to :bezier
        cd_back = YAPD.change_curve_type(cd_added, :bezier)
        @test cd_back.curve isa YAPD.CubicBezierCurve
        @test mod(length(cd_back.points) - 1, 3) == 0
    end
end

@testset "Transforms & Export" begin
    pts = [SVector(0.0, 0.0), SVector(5.0, 5.0), SVector(10.0, 10.0)]
    lin = YAPD.transform_pts(pts, (0.0, 10.0, 0.0, 10.0), (100.0, 200.0, -1.0, 1.0), [:linear, :linear])
    @test lin[1, :] ≈ [100.0, -1.0]
    @test lin[2, :] ≈ [150.0, 0.0]
    @test lin[3, :] ≈ [200.0, 1.0]

    log_t = YAPD.transform_pts(pts, (0.0, 10.0, 0.0, 10.0), (1.0, 100.0, 10.0, 1000.0), [:log, :log])
    @test log_t[1, :] ≈ [1.0, 10.0]
    @test log_t[2, :] ≈ [10.0, 100.0]
    @test log_t[3, :] ≈ [100.0, 1000.0]

    mktempdir() do dir
        cd = YAPD.CurveData((0.0, 10.0, 0.0, 10.0), "out_curve", RGB(0.0, 1.0, 0.0))
        scale_rect = YAPD.default_scale_markers((100, 100))
        YAPD.export_curves([cd], scale_rect, [0.0, 1.0, 0.0, 1.0], [:linear, :linear];
                           N = 10, format = :csv, export_folder = dir)
        @test isfile(joinpath(dir, "out_curve.csv"))
    end
end

@testset "AppState" begin
    img = fill(RGB(0.1, 0.1, 0.1), 640, 480)
    st = YAPD.AppState(img)
    @test length(st.all_curves) == 1
    @test length(st.scale_rect) == 4
    @test st.cam_zoom == 1.0
    @test st.edited_curve_id == 1

    rgba, w, h = YAPD.to_rgba_bytes(img)
    @test size(rgba) == (4, 480, 640)
    @test eltype(rgba) === UInt8
    @test w == 480 && h == 640

    # Background color detection, inversion, and perceptual palettes
    white_img = fill(RGB(1.0, 1.0, 1.0), 100, 100)
    white_img[1:5, 1:5] .= RGB(0.0, 0.0, 0.0)
    st_w = YAPD.AppState(white_img)
    @test st_w.bg_color ≈ RGB{Float32}(1.0f0, 1.0f0, 1.0f0) atol = 0.05
    @test !st_w.invert_bg
    @test YAPD.effective_bg_color(st_w) == st_w.bg_color
    st_w.invert_bg = true
    @test YAPD.effective_bg_color(st_w) ≈ RGB{Float32}(0.0f0, 0.0f0, 0.0f0) atol = 0.05

    @test length(st_w.palette_normal) == 10
    @test length(st_w.palette_inverted) == 10
    @test all(c -> colordiff(c, st_w.bg_color) > 15.0, st_w.palette_normal)
    @test all(c -> colordiff(c, RGB{Float32}(0.0f0, 0.0f0, 0.0f0)) > 15.0, st_w.palette_inverted)

    rgba_inv, _, _ = YAPD.to_rgba_bytes(fill(RGB(1.0, 0.0, 0.5), 2, 2); invert = true)
    @test rgba_inv[1, 1, 1] == 0x00
    @test rgba_inv[2, 1, 1] == 0xff
    @test rgba_inv[3, 1, 1] == 0x7f || rgba_inv[3, 1, 1] == 0x80
    @test rgba_inv[4, 1, 1] == 0xff
end

@testset "Allocation-free eval_curve! & in-place move!" begin
    bbox = (0.0, 10.0, 0.0, 10.0)
    buf = Vector{SVector{2, Float32}}(undef, 200)

    # Bezier: 0 allocations for eval_curve! and move!
    cd_bez = YAPD.CurveData(bbox, "Bez", RGB(1.0, 0.0, 0.0); itp = :bezier)
    pts_ref = cd_bez.points
    YAPD.eval_curve!(buf, cd_bez) # warmup
    @test (@allocated YAPD.eval_curve!(buf, cd_bez)) == 0
    @test buf[1] ≈ SVector{2, Float32}(cd_bez.points[1])
    @test buf[end] ≈ SVector{2, Float32}(cd_bez.points[end])

    YAPD.move!(cd_bez, 2, SVector(3.0, 4.0)) # warmup
    alloc_move(c, idx, pos) = @allocated YAPD.move!(c, idx, pos)
    alloc_move(cd_bez, 2, SVector(3.1, 4.1)) # compile
    @test alloc_move(cd_bez, 2, SVector(3.5, 4.5)) == 0
    @test cd_bez.points === pts_ref
    @test cd_bez.points[2] == SVector(3.5, 4.5)

    # InterpolationCurve: 0 allocations for eval_curve! across all types, in-place points update
    for ct in YAPD.InterpolationTypeList
        ct == :bezier && continue
        cd_itp = YAPD.change_curve_type(cd_bez, ct)
        itp_pts_ref = cd_itp.points
        YAPD.eval_curve!(buf, cd_itp) # warmup
        @test (@allocated YAPD.eval_curve!(buf, cd_itp)) == 0
        @test buf[1][1] ≈ Float32(cd_itp.points[1][1])
        @test buf[end][1] ≈ Float32(cd_itp.points[end][1])

        YAPD.move!(cd_itp, 2, SVector(cd_itp.points[2][1], 5.0))
        @test cd_itp.points === itp_pts_ref
        @test cd_itp.points[2][2] == 5.0
    end
end
