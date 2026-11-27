#!/usr/bin/env bash
# Check that this machine can run the OBI checks, and say how to fix what is missing.
#
#   ./doctor.sh            (or: make doctor)
#
# Checks: bash, python3, make, the bench files, Xcelium (xrun) and its license, the UVM
# that ships with Xcelium (by compiling and running a tiny UVM test), free disk space,
# and the Croc design this folder sits in. Nothing outside builds/ is changed.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/env.sh"
SIM=${SIM:-xcelium}
bad=0
ok()   { printf '  ok    %s\n' "$1"; }
warn() { printf '  warn  %s\n' "$1"; }
fail() { printf '  FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '        fix: %s\n' "$2"; bad=1; }

echo "Tools"
if [ "${BASH_VERSINFO[0]}" -ge 4 ]; then ok "bash $BASH_VERSION"
else fail "bash $BASH_VERSION is too old (need 4.2 or newer)"; fi

if command -v python3 > /dev/null 2>&1 && python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 6) else 1)'; then
  ok "python3 $(python3 -c 'import platform; print(platform.python_version())')"
else
  fail "python3 3.6 or newer not found" "ask for python3 on this machine, or load it (module load python3)"
fi

if command -v make > /dev/null 2>&1; then ok "$(make --version | head -1)"
else fail "make not found"; fi

if [ -d "$HERE/obi_fabric" ] || [ -d "$HERE/../common/obi_fabric" ]; then ok "bench files present"
else fail "obi_fabric/ is missing next to this script" "re-extract the obi_check kit"; fi

echo "Simulator ($SIM)"
if [ "$SIM" = xcelium ]; then
  if find_xrun; then
    ok "xrun: $XRUN"
    v=$("$XRUN" -version 2>&1 | head -1)
    ok "version: $v"
    case "$(command -v xrun 2>/dev/null)" in
      "") warn "xrun is not on your PATH; using $XRUN (add $(dirname "$XRUN") to PATH to silence this)" ;;
    esac
    if find_uvm; then ok "UVM: $UVM_FOUND"
    else warn "no CDNS-1.2 UVM found next to xrun; xrun's default UVM will be used"; fi
    # real test: compile and run a tiny UVM test (checks the license and UVM together)
    D=$HERE/builds/.doctor; mkdir -p "$D"
    cat > "$D/hello.sv" <<'EOF'
module doctor_top;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  class doctor_test extends uvm_test;
    `uvm_component_utils(doctor_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task run_phase(uvm_phase phase); `uvm_info("DOCTOR", "UVM runs", UVM_NONE) endtask
  endclass
  initial run_test("doctor_test");
endmodule
EOF
    ( cd "$D" && "$XRUN" -q -sv -uvm $UVMHOME_ARG hello.sv -top doctor_top -l hello.log \
        -xmlibdirname "$D/xcelium.d" +UVM_NO_RELNOTES ) > /dev/null 2>&1
    if grep -q "\[DOCTOR\] UVM runs" "$D/hello.log" 2>/dev/null; then
      ok "a UVM test compiles and runs (license and UVM work)"
    elif grep -qi "licen" "$D/hello.log" 2>/dev/null; then
      fail "Xcelium could not get a license:" "check you are on the course server / VPN; log: $D/hello.log"
      grep -i "licen" "$D/hello.log" | head -3 | sed 's/^/          /'
    else
      fail "a tiny UVM test did not run (log: $D/hello.log)"
      grep -E "\*E,|\*F," "$D/hello.log" 2>/dev/null | head -5 | sed 's/^/          /'
    fi
  else
    fail "xrun (Xcelium) not found" \
         "load Xcelium the way your course does (module load / source the setup script), or set XRUN_BIN=/path/to/xrun"
  fi
else
  if command -v verilator > /dev/null 2>&1; then ok "$(verilator --version)"; else fail "verilator not found"; fi
  if [ -f "${UVM_HOME:-/nonexistent}/uvm_pkg.sv" ]; then ok "UVM sources: $UVM_HOME"
  else fail "UVM_HOME does not point at UVM sources" "export UVM_HOME=<folder with uvm_pkg.sv>"; fi
fi

echo "Disk"
mkdir -p "$HERE/builds"
free_mb=$(df -Pm "$HERE/builds" | awk 'NR==2 {print $4}')
if [ "${free_mb:-0}" -ge 2000 ]; then ok "${free_mb} MB free for builds/"
elif [ "${free_mb:-0}" -ge 500 ]; then warn "only ${free_mb} MB free; one design needs a few hundred MB"
else fail "only ${free_mb} MB free in $HERE/builds" "free some space (quota?) or move the kit"; fi

echo "Design"
DESIGN=$(cd "$HERE" && python3 "$HERE/setup.py" --find-design 2>/dev/null)
if [ -n "$DESIGN" ]; then
  ok "Croc design found: $DESIGN  (make check will check it)"
  if [ -z "$(find -L "$DESIGN" -name jtag_test_simple.sv 2>/dev/null | head -1)" ]; then
    warn "no riscv-dbg/tb/jtag_test_simple.sv in the design: the full-SoC bench (make soc) needs it"
  fi
else
  warn "this folder is not inside a Croc design (no rtl/croc_pkg.sv above it);"
  warn "use make check DESIGN=<chip folder>, or TOP=<module> RTL=<folder> to check one module"
fi

echo
if [ $bad = 0 ]; then echo "All set. Next: make check"; else echo "Fix the FAIL lines above, then run make doctor again."; fi
exit $bad
