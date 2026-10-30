# UVM verification for Croc peripherals

Block-level UVM testbenches for the stock Croc peripherals, run with Cadence Xcelium (UVM 1.2).
The Croc RTL is not modified: every testbench instantiates the peripheral exactly as
`rtl/croc_domain.sv` does, with Croc's own OBI configuration (`croc_pkg::SbrObiCfg`).

## Running

All commands run on the Xcelium server, from `verif/sim`:

```bash
./run.sh uart uart_tx_test          # one test, seed 1
./run.sh uart uart_tx_test random   # random seed
./regress.sh                        # every test of every block, 3 seeds
./regress.sh gpio 10                # GPIO only, 10 seeds
WAVES=1 ./run.sh timer timer_random_test   # + waves.shm for SimVision
VERBOSE=1 ./run.sh uart uart_rx_test       # print every OBI transaction and character
```

Each run prints one `PASS`/`FAIL` line. On a failure it also prints the first errors;
the full log is in `sim/logs/<test>_<seed>.log`.

`sim/croc.f` is the Croc RTL file list (generated with Bender, see below). Each block
adds its own testbench files through `<block>/<block>.f`.

## Layout

```
verif/
  common/obi/      OBI agent shared by every block
    obi_if.sv        interface + OBI protocol assertions
    obi_agent_pkg    item, driver, monitor, agent, obi_bus (read/write API for tests)
    obi_connect.svh  macro that wires obi_if to Croc's OBI request/response structs
  uart/            UART: serial agent (driver + txd/rxd monitors), scoreboard, tests
  gpio/            GPIO: pad monitor, cycle-ordered scoreboard, tests
  timer/           Timer: cycle-accurate reference model, scoreboard, tests
  sim/             croc.f, run.sh, regress.sh
```

### OBI agent
- **Driver** issues one request at a time and waits for the response.
- **Monitor** records every completed transaction with its clock-cycle stamp, checks that
  responses come back in order, and checks `rid == aid` (Croc's subordinate ports carry a
  3-bit ID; the agent randomizes it over the full width).
- **obi_bus** lets tests read like software: `bus.wr(addr, data)`, `bus.rd(addr, data)`.

### Checking approach
| Block | Scoreboard | What is checked |
|---|---|---|
| UART | Register shadow + expected-data queues | Every register read and error response (with DLAB), THR → txd data/parity/stop bit, stop time between back-to-back characters, rxd → RHR data in order, loopback |
| GPIO | Register model merged with pad samples in clock-cycle order | Every register read and error response, `gpio_o`/`gpio_out_en_o` every cycle, `GPIO_IN`, edge interrupts, clear-on-read, `interrupt_o` |
| Timer | Cycle-accurate model stepped every clock | Every read value and error, `expired_o`/`overflow_o` every cycle |

GPIO inputs pass through a 2-stage synchronizer, so `GPIO_IN`, interrupt status and the
interrupt line are only compared once the pads have been stable for `SETTLE` (8) cycles.

## Tests

| Block | Test | Purpose |
|---|---|---|
| UART | `uart_reset_test` | Reset values of all registers (both DLAB views) |
| | `uart_reg_test` | Random reads/writes, DLAB toggling, partial byte enables, read-only offsets |
| | `uart_tx_test` | Random formats and divisors, bursts into the TX FIFO |
| | `uart_rx_test` | Random formats, characters into rxd, read back from RHR |
| | `uart_duplex_test` | TX and RX at the same time |
| | `uart_loopback_test` | `MCR.loopback`: data returns through RHR, txd stays idle |
| | `uart_stop_bits_test` | Stop time for `LCR[2]` = 0 and 1 (8-bit and 5-bit words) |
| | `uart_irq_test` | THR-empty and received-data interrupts, ISR codes |
| | `uart_rx_nofifo_test` | Receive with FIFOs off; LSR must show no error/break bits |
| | `uart_lsr_test` | LSR.THRE/TEMT must clear as soon as THR is written |
| GPIO | `gpio_reset_test` | Reset values, unmapped and read-only offsets |
| | `gpio_output_test` | DIR/EN/OUT/TOGGLE with partial byte enables |
| | `gpio_input_test` | Pads read through `GPIO_IN` |
| | `gpio_irq_test` | Rising/falling edge interrupts, clear-on-read, interrupt line |
| | `gpio_random_test` | All of the above mixed |
| Timer | `timer_reset_test` | Reset values, unmapped offsets |
| | `timer_compare_test` | One-shot compare and sticky expired flag |
| | `timer_autoreset_test` | Auto-reset at COMPARE |
| | `timer_overflow_test` | Wrap past `0xFFFFFFFF` and the sticky overflow flag |
| | `timer_random_test` | Random register traffic checked cycle by cycle |

## Findings

All five were confirmed by running these benches (with Verilator in a sandbox; still to be
confirmed in Xcelium and with waveforms). The benches check against the 16550/OBI
specification, so they fail until the RTL is fixed or the expectation is changed.

1. **OBI `rid` truncated in the UART and GPIO** (`OBI_RID`, every test of both blocks).
   `obi_uart` instantiates `obi_uart_register`, and `gpio` instantiates `gpio_reg_top`,
   without passing `ObiCfg`. The register blocks fall back to the default 1-bit ID and return
   only `aid[0]` in `rid`, while Croc's subordinate ports carry 3-bit IDs (e.g. `aid=6 -> rid=0`).
   Harmless in today's SoC (the crossbar routes responses in order, not by ID) but it violates
   OBI and breaks with `UseIdForRouting`. Add `PLUSARGS="+OBI_NO_RID_CHECK"` to see the rest.
2. **UART transmit stop bits inverted** (`UART_STOP`). In `obi_uart_tx.sv`, `LCR[2] = 0` sends
   2 stop bits and `LCR[2] = 1` sends 1. A 16550, Croc's receiver, and Croc's own
   `sw/lib/src/uart.c` (`LCR = 0x03`, "one stop bit") all use the opposite meaning.
   Measured: 8N1 is sent with 2.00 stop bits.
3. **RX FIFO trigger one character late** (`uart_irq_test`: ISR `CC` instead of `C4`).
   In FIFO mode the first character moves from the FIFO into RHR straight away, but the
   trigger compares the trigger level with the FIFO fill level only. At trigger level 1 a single
   received character never raises "data available"; software only gets the RX timeout
   interrupt about 4 character times later.
4. **Break reported for every character with FIFOs off** (`uart_rx_nofifo_test`: LSR `71`).
   In `obi_uart_rx.sv`, the FIFO-disabled branch assigns `reg_write_o.break_ind = break_interrupt;`
   and then `reg_write_o.break_ind = 1'b1;` (probably meant `break_valid`).
5. **LSR still says "empty" just after a THR write** (`uart_lsr_test`: LSR `60`).
   Reading LSR a few cycles after writing THR still shows THRE = TEMT = 1. Software that writes
   a character and then waits for TEMT (e.g. before changing the baud rate or sleeping) can
   continue too early and corrupt the character still queued. In a 16550 both bits clear on
   the THR write.

### Expected results until these are fixed

| Test | Fails because of |
|---|---|
| every UART and GPIO test | 1 (`OBI_RID`), unless `+OBI_NO_RID_CHECK` |
| `uart_tx_test`, `uart_duplex_test`, `uart_stop_bits_test` | 2 (`UART_STOP`) |
| `uart_irq_test` | 3 |
| `uart_rx_nofifo_test` | 4 |
| `uart_lsr_test` | 5 |
| all timer tests, the rest of GPIO and UART | should pass |

Smaller differences from a 16550, matched by the model rather than reported:
- Divisors below 2 (including the reset value DLL = 1) leave the baud generator stopped.
- The scratch register is not implemented (reads 0).
- With DLAB = 1, reading anything other than DLL/DLM returns an error (a 16550 still allows LCR).

## Not covered yet
- CLINT, bootrom, SoC control registers. (`soc_ctrl_regs.sv` does not elaborate in
  Xcelium 22.09 because of `$bits(obi_req_i.a.aid)`; needs a decision before an SoC-level bench.)
- UART receive errors (parity, framing, break, overrun), modem pins, RX timeout interrupt.
- Functional coverage.

## Regenerating `croc.f`
On a machine with Bender (from the repository root):
```bash
bender script flist-plus -t rtl -t vsim -t simulation -t verilator -DSYNTHESIS -DSIMULATION > verif/sim/croc.f
sed -i "s|$PWD|../..|g" verif/sim/croc.f
sed -i '/clk_mux_glitch_free.sv/d' verif/sim/croc.f   # unused; not supported by Xcelium 22.09
```
