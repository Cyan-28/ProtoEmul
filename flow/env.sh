# Reproducible open-source toolchain environment for this workspace (Git Bash).
# Source from the repository root:  . flow/env.sh
#
# The OSS CAD Suite Windows build needs BOTH bin and lib on PATH. Its own
# environment.bat sets PATH=<root>/bin;<root>/lib;... and binaries such as
# yosys.exe fail with "cannot open shared object file: libreadline8.dll" when
# only bin is on PATH. Several tools also ship as extensionless PE files that
# Git Bash will not exec, so invoke the .exe form explicitly.
OSSCAD_ROOT="${OSSCAD_ROOT:-$PWD/.local-tools/oss-cad-suite}"
IVERILOG_LOCAL="${IVERILOG_LOCAL:-$PWD/.local-tools/iverilog/ucrt64/bin}"
MSYS_RUNTIME="${MSYS_RUNTIME:-/c/msys64/ucrt64/bin}"

export PATH="$OSSCAD_ROOT/bin:$OSSCAD_ROOT/lib:$PATH"
export SSL_CERT_FILE="$OSSCAD_ROOT/etc/cacert.pem"
export PYTHON_EXECUTABLE="$OSSCAD_ROOT/lib/python3.exe"

# Icarus used for the simulation groups is the workspace-local MSYS2 build that
# the lead installed; the suite also ships an Icarus 14.0 devel build, which is a
# different version and is deliberately not used for the reproduction runs.
export IVERILOG_BIN="$IVERILOG_LOCAL"
# Must be exported: child scripts rebuild an isolated PATH from these two.
export MSYS_RUNTIME

alias yosys=yosys.exe
alias sby=sby.exe
alias eqy=eqy.exe
alias mcy=mcy.exe
