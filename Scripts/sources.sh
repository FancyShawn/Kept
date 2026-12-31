#!/bin/bash
# Source from the repository root. App and test executables have separate entry points.
core_sources=(Sources/Core/*/*.swift)
sources=("${core_sources[@]}" Sources/UI/*/*.swift)
