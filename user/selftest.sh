#!/usr/bin/env bash
# Check that the benches catch integration bugs, on a design prepared with setup.py.
#
#   ./selftest.sh <design> [obi|soc] [user port]
#
# First runs the bench clean (it must pass), then once per fault kind with that fault
# forced onto one user module port (default: the first port that is not the error
# port). Every faulty run must FAIL; the script prints CAUGHT or MISSED for each.
# Extra plusargs for every run (e.g. +USER_SKIP_PORTS=...) go in PLUSARGS as usual.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
D=${1:?usage: ./selftest.sh <design> [obi|soc] [user port]}
B=${2:-obi}
CFG=$HERE/builds/$D/user_cfg.svh
[ -f "$CFG" ] || { echo "no setup for $D (run setup.py first)"; exit 2; }
# user ports from the generated name table, minus the error port
PORTS=$(sed -n 's/^ *[0-9]*: return "\(.*\)";/\1/p' "$CFG")
P=${3:-}
if [ -z "$P" ]; then
  # first port served by a real module (not an error subordinate, not unconnected)
  P=$(sed -n 's/^ *port [0-9]* = \([A-Za-z0-9_]*\) *served by \(.*\)$/\1 \2/p' "$HERE/builds/$D/summary.txt" \
      | grep -v "obi_err_sbr\|NOTHING" | head -1 | cut -d' ' -f1)
fi
if [ -z "$P" ]; then
  for x in $PORTS; do
    case "$x" in *rror*) ;; *) P=$x; break ;; esac
  done
fi
[ -n "$P" ] || { echo "no user port found in $CFG; give one as the third argument"; exit 2; }
if [ "$B" = obi ]; then T=user_obi_user_test; K="rid0 nognt norvalid early extra ghost rdata mgr_drop"
else T=user_soc_test; K="rid0 nognt norvalid early extra ghost"; fi
BASE=${PLUSARGS:-}

echo "clean run ($D $B):"
if ! PLUSARGS="$BASE" "$HERE/run_user.sh" "$D" "$B" "$T" 1; then
  echo "The clean run fails, so faults cannot be told apart. Fix that first (or skip ports)."
  exit 1
fi
caught=0; missed=0
for k in $K; do
  case "$k" in rdata|mgr_drop) f=$k ;; *) f=$k:$P ;; esac
  if PLUSARGS="$BASE +FAULT=$f" "$HERE/run_user.sh" "$D" "$B" "$T" 1 > /dev/null 2>&1; then
    echo "  MISSED  $f"; missed=$((missed + 1))
  else
    L=$(ls -t "$HERE/builds/$D/logs/${B}_${T}_1_"*.log | head -1)
    if ! grep -q "UVM_\(ERROR\|FATAL\) /" "$L"; then
      echo "  ERROR   $f did not compile or start: see $L"; missed=$((missed + 1)); continue
    fi
    first=$(grep -m1 -E "UVM_(ERROR|FATAL) /|%Error" "$L" | grep -oE "\[[A-Za-z_]+\]" | head -1)
    echo "  CAUGHT  $f   first error: $first"; caught=$((caught + 1))
  fi
done
echo "$caught caught, $missed missed"
[ $missed = 0 ]
