# SPDX-License-Identifier: MIT

module YetAnotherPlotDigitizer

using CImGui
using CImGui.lib
import GLFW
import ModernGL as GL
using LinearAlgebra
using StaticArrays
using FileIO
using Colors
using DelimitedFiles
using DataInterpolations
using FileTypes

include("typedefs.jl")
include("bezier.jl")
include("interpolation_curves.jl")
include("curvedata.jl")
include("export.jl")
include("gui.jl")

export main

end # module YetAnotherPlotDigitizer
