#!/usr/bin/env bash
# Run a user-domain bench on a design prepared with setup.py.
#
#   ./run_user.sh <design> obi <test> [seed]     crossbar + your user_domain, UVM traffic
#   ./run_user.sh <design> soc [test] [seed]     your whole croc_soc, real core + debug module
#
# <design> is the name setup.py printed (a folder under builds/). Examples:
#   ./run_user.sh ece574f25a obi user_obi_smoke_test
#   ./run_user.sh ece574f25a obi user_obi_user_test 3
#   ./run_user.sh ece574f25a soc
#
# Options (put them in front):
#   SIM=xcelium | verilator   default: xcelium (found on the PATH or in /opt/cadence)
#   PLUSARGS="..."            extra plusargs, e.g. "+OBI_NO_RID_CHECK +FAB_WR_PCT=0"
#   WAVES=1                   Xcelium: save waves.shm in the log folder
#   REBUILD=1                 Verilator: rebuild even if a build exists
#   UVMHOME=<dir>             Xcelium: UVM to use (default: CDNS-1.2 that ships with Xcelium)
#   UVM_HOME=<uvm src>        Verilator only: UVM sources
# Written for bash 4.2 (the WPI server): no empty arrays, no newer syntax.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
# the shared OBI checker/agent: bundled next to this script in an installed kit, or
# verif/common/obi_fabric in the croc_uvm repo
if [ -d "$HERE/obi_fabric" ]; then FAB=$HERE/obi_fabric; else FAB=$(cd "$HERE/../common/obi_fabric" && pwd); fi
. "$HERE/env.sh"

if [ $# -lt 2 ]; then
  sed -n '2,20p' "$0"; exit 2
fi
D=$1; B=$2; T=${3:-}; S=${4:-1}
case "$B" in
  obi) TOP=tb_user_obi; [ -z "$T" ] && T=user_obi_smoke_test ;;
  soc) TOP=tb_user_soc; [ -z "$T" ] && T=user_soc_test ;;
  *) echo "bench must be obi or soc"; exit 2 ;;
esac
BD=$HERE/builds/$D
if [ ! -f "$BD/user.f" ]; then
  echo "no setup for '$D': run ./setup.py <path to the design> --name $D first"; exit 2
fi
if [ "$B" = soc ] && [ ! -f "$BD/jtag.f" ]; then
  echo "setup.py found no riscv-dbg/tb/jtag_test_simple.sv in $D; the soc bench needs it"; exit 2
fi
SIM=${SIM:-xcelium}
if [ "$SIM" = xcelium ]; then
  if ! find_xrun; then
    echo "xrun (Xcelium) not found. Load Xcelium first (the way your course says, e.g. a"
    echo "module load or a setup script), or set XRUN_BIN=/path/to/xrun. 'make doctor' checks it."
    exit 2
  fi
  find_uvm || true
fi
LOGS=$BD/logs; mkdir -p "$LOGS"
LOG=$LOGS/${B}_${T}_${S}_${SIM}.log

# bench files (absolute, so the runner works from any folder)
BF=$BD/bench_$B.f
{
  echo "+incdir+$FAB"
  echo "+incdir+$BD"
  echo "+incdir+$HERE/user_$B"
  echo "$FAB/obi_fab_if.sv"
  echo "$FAB/obi_fab_pkg.sv"
  echo "$FAB/obi_fab_checker.sv"
  if [ "$B" = soc ]; then cat "$BD/jtag.f"; fi
  echo "$HERE/user_$B/user_${B}_tests_pkg.sv"
  echo "$HERE/user_$B/tb_user_$B.sv"
} > "$BF"

# your PLUSARGS first: the first occurrence of a plusarg wins over the setup defaults
DEF=""
if [ -f "$BD/default_plusargs" ]; then DEF=$(cat "$BD/default_plusargs"); fi
PA="+UVM_TESTNAME=$T +UVM_NO_RELNOTES ${PLUSARGS:-} $DEF"
if [ "$SIM" = xcelium ]; then
  W=""
  if [ "${WAVES:-0}" = 1 ]; then W="-access +r +define+USER_WAVES"; fi
  ( cd "$LOGS" && "$XRUN" -q -sv -uvm $UVMHOME_ARG -timescale 1ns/1ps \
      -xmlibdirname "$BD/xcelium.d_$B" -l "$LOG" \
      -nowarn DSEMEL -nowarn DSEM2009 \
      -f "$BD/user.f" -f "$BF" -top "$TOP" -svseed "$S" $W $PA ) > /dev/null 2>&1
else
  UH=${UVM_HOME:-}
  if [ -z "$UH" ] || [ ! -f "$UH/uvm_pkg.sv" ]; then
    echo "SIM=verilator needs UVM_HOME=<folder with uvm_pkg.sv> (Accellera UVM sources)"; exit 2
  fi
  VL=${VERILATOR:-$(command -v verilator || echo /opt/verilator/bin/verilator)}
  OBJ=$BD/obj_$B
  STALE=0
  if [ -x "$OBJ/V$TOP" ]; then
    # rebuild when any bench file or the setup changed since the last build
    # (bench files, the setup, and every design file in user.f)
    if [ -n "$(find "$HERE/user_$B" "$FAB" "$BD/user.f" "$BD"/*.svh -newer "$OBJ/V$TOP" 2>/dev/null | head -1)" ]; then STALE=1; fi
    if [ $STALE = 0 ]; then
      for f in $(grep -v '^[+/][/d]' "$BD/user.f" | grep -v '^+'); do
        if [ "$f" -nt "$OBJ/V$TOP" ]; then STALE=1; break; fi
      done
    fi
  fi
  if [ ! -x "$OBJ/V$TOP" ] || [ "${REBUILD:-0}" = 1 ] || [ $STALE = 1 ]; then
    rm -rf "$OBJ"
    echo "building $TOP for $D with Verilator (several minutes the first time)..."
    J=${JOBS:-2}
    for attempt in 1 2; do
      "$VL" --binary --timing -j "$J" --build-jobs "$J" --output-split 8000 --output-split-cfuncs 2000 \
        -CFLAGS -O1 -CFLAGS -g0 --top-module "$TOP" \
        -Wno-fatal -Wno-lint -Wno-style -Wno-SYMRSVDWORD -Wno-CONSTRAINTIGN -Wno-ZERODLY \
        -Wno-MULTIDRIVEN -Wno-PINMISSING -Wno-TIMESCALEMOD -Wno-INITIALDLY \
        +define+UVM_NO_DPI --error-limit 50 --x-assign unique --x-initial unique \
        +incdir+"$UH" "$UH/uvm_pkg.sv" -f "$BD/user.f" -f "$BF" \
        -Mdir "$OBJ" -o "V$TOP" > "$LOGS/build_$B.log" 2>&1 && break
      # a design error will fail again; a C++ compile that ran out of memory usually
      # passes with one job
      if grep -q "^%Error: .*:[0-9]*:[0-9]*:" "$LOGS/build_$B.log" || [ $attempt = 2 ]; then
        echo "BUILD FAILED (log: $LOGS/build_$B.log)"; grep -m30 "%Error" "$LOGS/build_$B.log"; exit 3
      fi
      cp "$LOGS/build_$B.log" "$LOGS/build_$B.failed.log"
      echo "C++ build failed (out of memory?), retrying with one job..."
      J=1
    done
  fi
  # random initial values for every register without a reset (Verilator has no X)
  "$OBJ/V$TOP" +verilator+seed+"$S" +verilator+rand+reset+2 $PA > "$LOG" 2>&1
fi

if grep -q "TEST PASSED" "$LOG"; then
  echo "PASS  $D $B $T seed $S"
else
  echo "FAIL  $D $B $T seed $S   (log: $LOG)"
  grep -E "UVM_(ERROR|FATAL) |\*E,|%Error" "$LOG" | sed 's/^/    /' | head -${NERR:-12}
  exit 1
fi
