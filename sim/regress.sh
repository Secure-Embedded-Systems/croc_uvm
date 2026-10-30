#!/usr/bin/env bash
# Run every test of one or more blocks over several seeds and print a summary.
#   ./regress.sh                 -> all blocks, 3 seeds each
#   ./regress.sh uart 5          -> UART only, 5 seeds
set -u
cd "$(dirname "$0")"

declare -A TESTS
TESTS[uart]="uart_reset_test uart_reg_test uart_tx_test uart_rx_test uart_duplex_test uart_loopback_test uart_stop_bits_test uart_irq_test uart_rx_nofifo_test uart_lsr_test"
TESTS[gpio]="gpio_reset_test gpio_output_test gpio_input_test gpio_irq_test gpio_random_test"
TESTS[timer]="timer_reset_test timer_compare_test timer_autoreset_test timer_overflow_test timer_random_test"

BLOCKS=${1:-"uart gpio timer"}
SEEDS=${2:-3}
pass=0; fail=0; failed=()

for b in $BLOCKS; do
  for t in ${TESTS[$b]}; do
    for s in $(seq 1 "$SEEDS"); do
      if ./run.sh "$b" "$t" "$s" > /dev/null; then
        pass=$((pass+1)); printf '  PASS  %-22s seed %s\n' "$t" "$s"
      else
        fail=$((fail+1)); failed+=("$b $t $s"); printf '  FAIL  %-22s seed %s\n' "$t" "$s"
      fi
    done
  done
done

echo "------------------------------------------------------------"
echo "  $pass passed, $fail failed"
for f in "${failed[@]+"${failed[@]}"}"; do echo "  rerun: ./run.sh $f"; done
[ "$fail" -eq 0 ]
