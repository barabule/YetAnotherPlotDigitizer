# SPDX-License-Identifier: MIT

module YetAnotherPlotDigitizer

using CImGui
using CImGui.lib
import GLFW
import ModernGL as GL
using LinearAlgebra
using StaticArrays
import PNGFiles
import JpegTurbo
using Colors
using DelimitedFiles
import NativeFileDialog

include("typedefs.jl")
include("bezier.jl")
include("interpolation_curves.jl")
include("curvedata.jl")
include("export.jl")
include("gui.jl")

export main

end # module YetAnotherPlotDigitizer
