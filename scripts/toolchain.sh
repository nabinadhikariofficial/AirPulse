# Sourced by the build and test scripts after changing to the repository root.
if [ -x "$PWD/.private/conda/airpulse/bin/cmake" ]; then
    default_cmake="$PWD/.private/conda/airpulse/bin/cmake"
    default_python="$PWD/.private/conda/airpulse/bin/python"
else
    default_cmake=cmake
    default_python=python3
fi
cmake_bin="${CMAKE_BIN:-$default_cmake}"
python_bin="${PYTHON_BIN:-$default_python}"
