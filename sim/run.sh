#!/usr/bin/env bash
# Compile and run one UVM test with Xcelium.
#
#   ./run.sh <block> <test> [seed]
#     block : uart | gpio | timer
#     test  : a test class name, e.g. uart_tx_test
#     seed  : number, or "random" (default 1)
#
#   WAVES=1 ./run.sh uart uart_tx_test   -> also dumps waves.shm (open with: simvision waves.shm)
#   VERBOSE=1 ./run.sh ...               -> UVM_HIGH messages (every OBI transaction, every UART character)
#   PLUSARGS="+OBI_NO_RID_CHECK" ./run.sh ...  -> extra simulator plusargs
#
# The log goes to logs/<test>_<seed>.log; a one-line PASS/FAIL summary is printed.
set -u
cd "$(dirname "$0")"

BLOCK=${1:?usage: ./run.sh <uart|gpio|timer> <test> [seed]}
TEST=${2:?usage: ./run.sh <block> <test> [seed]}
SEED=${3:-1}
[ "$SEED" = random ] && SEED=$RANDOM

if [ ! -f "../$BLOCK/$BLOCK.f" ]; then
  echo "Unknown block '$BLOCK' (expected uart, gpio or timer)"; exit 2
fi

mkdir -p logs
LOG="logs/${TEST}_${SEED}.log"
EXTRA=()
if [ "${WAVES:-0}" = 1 ]; then
  printf 'database -open waves -shm -default\nprobe -create tb_%s -depth all -all -memories\nrun\nexit\n' "$BLOCK" > waves.tcl
  EXTRA+=(-access +rwc -input waves.tcl)
fi
[ "${VERBOSE:-0}" = 1 ] && EXTRA+=(+UVM_VERBOSITY=UVM_HIGH)
for p in ${PLUSARGS:-}; do EXTRA+=("$p"); done

xrun -sv -uvm -uvmhome CDNS-1.2 -timescale 1ns/1ps \
  -f croc.f -f "../$BLOCK/$BLOCK.f" -top "tb_$BLOCK" \
  -xmlibdirname "xcelium.d/$BLOCK" \
  -nowarn DSEMEL -nowarn DSEM2009 \
  +UVM_TESTNAME="$TEST" -svseed "$SEED" +UVM_NO_RELNOTES \
  ${EXTRA[@]+"${EXTRA[@]}"} -l "$LOG" > /dev/null 2>&1

if grep -q "TEST PASSED" "$LOG"; then
  echo "PASS  $BLOCK $TEST seed=$SEED"
  exit 0
fi

echo "FAIL  $BLOCK $TEST seed=$SEED   (log: verif/sim/$LOG)"
# Compile/elaboration errors first, then UVM errors grouped by ID with an example of each.
grep -m 8 -E '\*E,|\*F,' "$LOG" | sed 's/^/      /'
grep -E '^UVM_(ERROR|FATAL) ' "$LOG" | sed -n 's/^UVM_[A-Z]* [^@]*@ [0-9]*: [^ ]* \[\([^]]*\)\] \(.*\)/\1|\2/p' |
  awk -F'|' '{n[$1]++; if (!($1 in ex)) ex[$1]=$2} END {for (k in n) printf "      %-10s x%-5d e.g. %s\n", k, n[k], substr(ex[k],1,150)}'
grep -q 'UVM Report Summary' "$LOG" || echo "      (simulation did not reach the end; see the log)"
exit 1
