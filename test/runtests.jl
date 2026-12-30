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
        export_curves_test_ok = isfile(joinpath(dir, "out_curve.csv"))
        @test export_curves_test_ok
    end

    # Synced X export & bounds
    cd1 = YAPD.CurveData((0.0, 10.0, 0.0, 10.0), "Curve 1", RGB(1.0, 0.0, 0.0); itp = :bezier)
    cd2 = YAPD.CurveData((2.0, 8.0, 0.0, 10.0), "Curve  2", RGB(0.0, 0.0, 1.0); itp = :linear)
    lo, hi = YAPD.overlap_x_bounds([cd1, cd2])
    c1_min, c1_max = YAPD.curve_x_bounds(cd1)
    c2_min, c2_max = YAPD.curve_x_bounds(cd2)
    @test lo == max(c1_min, c2_min)
    @test hi == min(c1_max, c2_max)
    @test lo < hi

    mktempdir() do dir
        scale_rect = [SVector(0.0f0, 0.0f0), SVector(10.0f0, 0.0f0), SVector(5.0f0, 0.0f0), SVector(5.0f0, 10.0f0)]
        YAPD.export_curves([cd1, cd2], scale_rect, [0.0, 100.0, 0.0, 10.0], [:linear, :linear];
                           N = 15, format = :csv, export_folder = dir, sync_x = (lo + 0.5, hi - 0.5))
        csv_fn = joinpath(dir, "exported_curves.csv")
        @test isfile(csv_fn)
        lines = readlines(csv_fn)
        @test length(lines) == 16
        @test split(lines[1], ',') == ["X", "Curve 1", "Curve  2"]
        @test length(split(lines[2], ',')) == 3

        # Space / tab delimited normalize whitespace in header names
        YAPD.export_curves([cd1, cd2], scale_rect, [0.0, 100.0, 0.0, 10.0], [:linear, :linear];
                           N = 10, format = :space, export_folder = dir, sync_x = (lo + 0.5, hi - 0.5))
        txt_fn = joinpath(dir, "exported_curves.txt")
        @test isfile(txt_fn)
        tlines = readlines(txt_fn)
        @test length(tlines) == 11
        @test split(tlines[1], ' ') == ["X", "Curve_1", "Curve_2"]
        @test length(split(tlines[2], ' ')) == 3

        # Explicit sync_filename (auto-appends extension if omitted)
        custom_fn = joinpath(dir, "my_sync_out")
        YAPD.export_curves([cd1, cd2], scale_rect, [0.0, 100.0, 0.0, 10.0], [:linear, :linear];
                           N = 5, format = :csv, sync_x = (lo + 0.5, hi - 0.5), sync_filename = custom_fn)
        @test isfile(custom_fn * ".csv")

        # Synced X export to multiple files (sync_single_file = false)
        multi_dir = joinpath(dir, "multi_sync")
        mkpath(multi_dir)
        YAPD.export_curves([cd1, cd2], scale_rect, [0.0, 100.0, 0.0, 10.0], [:linear, :linear];
                           N = 7, format = :csv, export_folder = multi_dir,
                           sync_x = (lo + 0.5, hi - 0.5), sync_single_file = false)
        fn1 = joinpath(multi_dir, "Curve 1.csv")
        fn2 = joinpath(multi_dir, "Curve  2.csv")
        @test isfile(fn1)
        @test isfile(fn2)
        lines1 = readlines(fn1)
        lines2 = readlines(fn2)
        @test length(lines1) == 7
        @test length(lines2) == 7
        xs1 = [parse(Float64, split(l, ',')[1]) for l in lines1]
        xs2 = [parse(Float64, split(l, ',')[1]) for l in lines2]
        @test xs1 ≈ xs2
    end

    # Round-trip img_x <-> out_x (linear and log)
    sr = [SVector(10.0f0, 0.0f0), SVector(110.0f0, 0.0f0), SVector(0.0f0, 0.0f0), SVector(0.0f0, 100.0f0)]
    @test YAPD.img_x_to_out_x(60.0, sr, [0.0, 50.0, 0.0, 1.0], :linear) ≈ 25.0
    @test YAPD.out_x_to_img_x(25.0, sr, [0.0, 50.0, 0.0, 1.0], :linear) ≈ 60.0
    @test YAPD.img_x_to_out_x(60.0, sr, [1.0, 100.0, 1.0, 10.0], :log) ≈ 10.0
    @test YAPD.out_x_to_img_x(10.0, sr, [1.0, 100.0, 1.0, 10.0], :log) ≈ 60.0

    # Default scale markers: top of image (smaller y_img) maps to larger output Y
    def_sr = YAPD.default_scale_markers((100, 100))
    src = (def_sr[1][1], def_sr[2][1], def_sr[3][2], def_sr[4][2])
    top_vs_bot = YAPD.transform_pts([SVector(50.0, 20.0), SVector(50.0, 80.0)], src, [0.0, 1.0, 0.0, 1.0], [:linear, :linear])
    @test top_vs_bot[1, 2] > top_vs_bot[2, 2]

    # Scale line sticking: crossing stops at line, slides orthogonally, unsticks past threshold
    stick_flags = [true, false, true, false] # X1 and Y1 enabled
    sr_stick = [SVector(10.0f0, 0.0f0), SVector(90.0f0, 0.0f0), SVector(0.0f0, 80.0f0), SVector(0.0f0, 20.0f0)]
    # Approaching X1=10 without crossing -> free
    p, sx, sy = YAPD.apply_scale_stick(SVector(5.0, 40.0), SVector(8.0, 42.0), sr_stick, stick_flags, 0, 0, 10.0)
    @test p == SVector(8.0, 42.0) && sx == 0 && sy == 0
    # Crossing X1=10 -> stops at x=10, y moves freely
    p, sx, sy = YAPD.apply_scale_stick(SVector(8.0, 42.0), SVector(12.0, 50.0), sr_stick, stick_flags, sx, sy, 10.0)
    @test p == SVector(10.0, 50.0) && sx == 1 && sy == 0
    # Moving within threshold -> stays stuck on X1=10, slides in y
    p, sx, sy = YAPD.apply_scale_stick(SVector(12.0, 50.0), SVector(18.0, 60.0), sr_stick, stick_flags, sx, sy, 10.0)
    @test p == SVector(10.0, 60.0) && sx == 1 && sy == 0
    # Dragging far enough away (> 10.0) -> unsticks
    p, sx, sy = YAPD.apply_scale_stick(SVector(18.0, 60.0), SVector(22.0, 65.0), sr_stick, stick_flags, sx, sy, 10.0)
    @test p == SVector(22.0, 65.0) && sx == 0 && sy == 0
    # Crossing Y1=80 -> stops at y=80, slides in x
    p, sx, sy = YAPD.apply_scale_stick(SVector(22.0, 75.0), SVector(30.0, 84.0), sr_stick, stick_flags, 0, 0, 10.0)
    @test p == SVector(30.0, 80.0) && sx == 0 && sy == 3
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
