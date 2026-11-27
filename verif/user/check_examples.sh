#!/usr/bin/env bash
# Check the benches against the example modules: the four correct ones must pass,
# each broken one must fail. Uses plug-in mode on a base Croc.
#
#   ./check_examples.sh [base Croc folder]     (default: the reference Croc in ref_croc/)
#
# SIM=xcelium or SIM=verilator as for run_user.sh. Takes a while: one build per design.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
BASE=${1:-}
cd "$HERE"
ok=0; bad=0
note() { echo "$1"; if [ "$2" = ok ]; then ok=$((ok + 1)); else bad=$((bad + 1)); fi; }

./setup.py $BASE --top obi_regs --top obi_regs_flat --top obi_reader --top obi_regs_pkg --module examples \
  --name ex_good > /dev/null || exit 2
for t in user_obi_user_test user_obi_burst_test; do
  if ./run_user.sh ex_good obi $t 1 > /dev/null 2>&1; then note "  ok      good examples pass $t" ok
  else note "  WRONG   good examples fail $t (see builds/ex_good/logs)" bad; fi
done
if ./run_user.sh ex_good soc user_soc_test 1 > /dev/null 2>&1; then note "  ok      good examples pass the full-SoC bench" ok
else note "  WRONG   good examples fail the full-SoC bench (see builds/ex_good/logs)" bad; fi

for f in examples/broken/*.sv; do
  m=$(basename "$f" .sv)
  ./setup.py $BASE --top "$m" --module examples/broken --name "ex_$m" > /dev/null || exit 2
  caught=""; compile=0
  for t in user_obi_user_test user_obi_burst_test; do
    if ! ./run_user.sh "ex_$m" obi $t 1 > /dev/null 2>&1; then
      L=$(ls -t builds/ex_$m/logs/obi_${t}_1_*.log builds/ex_$m/logs/build_obi.log 2>/dev/null | head -1)
      if [ -z "$L" ] || ! grep -q "UVM_\(ERROR\|FATAL\) /" "$L"; then
        compile=1   # no checker error: the run did not get as far as simulating
      else
        caught="$caught $t:$(grep -m1 -E "UVM_(ERROR|FATAL) /" "$L" | grep -oE "\[[A-Za-z_]+\]" | head -1)"
      fi
    fi
  done
  bug=$(grep -m1 "BUG" "$f" | sed 's/.*BUG: *//')
  if [ $compile = 1 ]; then
    note "  WRONG   $m did not compile or start (see builds/ex_$m/logs: look for *E, or %Error)" bad
    E=$(ls -t builds/ex_$m/logs/*.log 2>/dev/null | head -1)
    [ -n "$E" ] && grep -m3 -E "\*E,|\*F,|%Error" "$E" | sed 's/^/          /'
  elif [ -n "$caught" ]; then note "  ok      $m caught by$caught   (bug: $bug)" ok
  else note "  WRONG   $m passed every test (bug: $bug)" bad; fi
done
echo "$ok as expected, $bad wrong"
[ $bad = 0 ]
