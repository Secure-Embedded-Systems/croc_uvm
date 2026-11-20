# OBI interconnect benches

Two UVM benches that check Croc's OBI interconnect, plus the shared pieces they are
built from. They don't judge what a module's data means. They check that:

1. every request reaches the subordinate its address decodes to, unchanged, and
2. that subordinate's response reaches the manager that asked, unchanged and in order,
3. every port on the way follows the OBI protocol.

If a module answers with wrong data, that is the module's problem and these benches
won't flag it. If the answer gets lost, corrupted, duplicated, misrouted, or breaks
the protocol, they will.

```
verif/
  common/obi_fabric/   shared VIP: interfaces, protocol checker, scoreboard, agents, tests
  obi_xbar/            obi_xbar on its own, any number of managers x subordinates
  croc_obi/            Croc's main crossbar + YOUR user_domain (the integration bench)
  croc_sw/             the whole SoC running a real program, every bus port watched
```

## Running (Xcelium, from `verif/sim`)

Same `run.sh` / `regress.sh` as the other blocks:

```bash
./run.sh croc_obi croc_obi_user_test            # is my module wired into Croc correctly?
./run.sh croc_obi croc_obi_random_test 7
./run.sh obi_xbar xbar_random_test
./regress.sh "croc_obi obi_xbar" 3
```

Add these to `regress.sh` below the other `TESTS[...]` lines, and add `croc_obi obi_xbar`
to the default `BLOCKS` list:

```bash
TESTS[croc_obi]="croc_obi_smoke_test croc_obi_paths_test croc_obi_user_test croc_obi_random_test croc_obi_stress_test croc_obi_contention_test croc_obi_err_test"
TESTS[obi_xbar]="xbar_smoke_test xbar_paths_test xbar_random_test xbar_stress_test xbar_contention_test xbar_err_test"
```

`croc_obi` compiles `rtl/user_domain.sv` and `rtl/user_pkg.sv` from `croc.f`, so it
always tests the current version of the user domain.

## The Croc integration bench (`croc_obi`)

DUT: Croc's main `obi_xbar`, built with the same parameters as in `croc_domain.sv`
(`croc_pkg` address map, connectivity, ID widths), its error subordinate, and the
`user_domain` with whatever has been added to it. The bench stands in for the rest of
Croc:

- **Managers:** bench managers on the debug, core-data and core-instruction ports
  (and the iDMA ports if `iDMAEnable` is set). The user domain's own manager port is
  connected to the real crossbar port and watched, so a manager in the user domain is
  checked too.
- **Subordinates:** bench responders in place of the peripheral demux and the SRAM banks,
  with random `gnt`, latency and `err`. The crossbar error subordinate and the user
  domain are real RTL.
- **Inside the user domain:** every output of the user demux, i.e. the OBI port of each
  user module, is probed through `all_user_sbr_obi_req/rsp` from Croc's template. If that
  array has been renamed, add `+define+CROC_OBI_USER_REQ=i_user.<name>` and
  `+define+CROC_OBI_USER_RSP=...` to the compile.

So one test checks both interconnects: the main crossbar (manager to `user_sbr`) and
the user demux (`user_sbr` to each module), each with its own scoreboard.

At start of simulation it also checks `user_pkg::UserAddrMap`: rules that overlap, rules
outside the window the main crossbar sends to the user domain (so they can never be
reached), rules pointing at a port that doesn't exist, and demux ports no rule reaches.
4 KiB misalignment gives a warning.

### For someone adding a module

1. Add the module to `user_domain.sv` and its rule to `user_pkg.sv` as usual.
2. `./run.sh croc_obi croc_obi_smoke_test`, then `croc_obi_user_test` over a few seeds.
3. If random writes would upset the module (it starts a DMA, say), add
   `PLUSARGS="+FAB_WR_PCT=0"` for a read-only run.

The coverage matrix at the end of each log shows which manager reached which module,
and `croc_obi_user_test` fails if any manager did not both read and write every module.

## End to end: the whole SoC running software (`croc_sw`)

`tb_croc_sw` builds the complete `croc_soc` with Croc's own VIP
(`rtl/test/croc_vip.sv`), loads a program over JTAG and runs it on the real core, the
same way `tb_croc_soc` does. The bench drives nothing. It watches every port of the
main crossbar, of the peripheral demux and of the user demux, with the same checkers
and scoreboards as above. That checks the interconnect against real traffic from the
core, the debug module and the real peripherals, and it shows that the bench raises
no false alarms on Croc's own behaviour.

```bash
./run.sh croc_sw croc_sw_test                                          # helloworld
PLUSARGS="+binary=../croc_sw/bin/test_uart.hex" ./run.sh croc_sw croc_sw_test
PLUSARGS="+OBI_NO_RID_CHECK_PORTS=PeriphUart,PeriphGpio" ./run.sh croc_sw croc_sw_test
```

`verif/croc_sw/bin/` has prebuilt images of helloworld and Croc's `sw/test` programs
(built with clang from Croc's sources), so no RISC-V toolchain is needed. For your own
program, pass `+binary=<path to .hex>`. Without the last plusarg, expect
`OBI_RID` errors on the UART and GPIO ports: that is the known `rid` truncation bug in
those two blocks, found again from real software traffic. The test ends when the
program writes its exit code to the SoC control status register. A non-zero exit code
is reported as an error.

Add `TESTS[croc_sw]="croc_sw_test"` to `regress.sh` to include it.

## Tests (same set for both benches, prefixed `croc_obi_` or `xbar_`)

- `smoke`: one write and one read to the start of every address window, one manager at a
  time, no backpressure. Run this first.
- `paths`: every manager reads and writes the first and last word of every window, all at
  once; fails if any reachable manager-to-subordinate path was not used.
- `random`: random traffic and random timing on every port, 10% error responses.
- `stress`: heavy backpressure, latencies up to 20 cycles, 4 requests in flight, so the
  FIFOs inside the muxes fill up.
- `contention`: all managers hit one destination at a time, back to back (arbitration,
  starvation, deadlock).
- `err`: subordinates answer `err` half the time, plus traffic into holes in the map.
- `croc_obi_user_test` (Croc only): `random` limited to the user region.

## What is checked

**On every port** (`obi_fab_checker`, message IDs `OBI_*`):

- `req`, `gnt`, `rvalid` never X; the address phase is not X while `req` is high.
- `OBI_REQ_DROP` / `OBI_REQ_UNSTABLE`: once `req` is high it stays high, with the same
  address, `we`, `be`, `aid` and (for writes) all of `wdata`, until `gnt`. `be` does not
  relax this (OBI R-3.1.1).
- `OBI_REQ_ALIGN`: `addr[1:0]` does not point past the lowest enabled byte (OBI R-9).
- `OBI_RSP_NO_REQ`: `rvalid` only when an accepted request is waiting for its answer, and
  never in the same cycle as that request's `gnt`. Catches spurious and duplicated
  responses.
- `OBI_RID`: responses in the order the requests were accepted, with `rid` = `aid`.
  Croc's crossbar routes responses with a FIFO, so a subordinate that answers out of
  order breaks it. `+OBI_NO_RID_CHECK_PORTS=PeriphUart,PeriphGpio` turns the `rid` part
  off on the named ports only; `+OBI_NO_RID_CHECK` turns it off on every port. The
  scoreboards keep checking that the interconnect passes `rid` through unchanged either way.
- `OBI_RDATA_X` / `OBI_RSP_X`: no X on `err`/`rid`, and no X on `rdata` in any read
  response (including ones with `err` set).
- `OBI_RESET`: `req` and `rvalid` are driven low (not X) during reset (OBI R-2).
- `OBI_GNT_TIMEOUT` / `OBI_RSP_TIMEOUT`: nothing waits more than 4000 cycles
  (`+OBI_TIMEOUT=<n>`), and at the end nothing is still outstanding (`OBI_NOT_IDLE`).

**Per interconnect** (`fab_scoreboard`, message IDs `<xbar|user>_*`):

- `ROUTE`: the request appears on the subordinate port its address decodes to (same
  rule priority as `addr_decode`), and nowhere else.
- `DATA`: address, `we`, `be` and the enabled write bytes arrive unchanged.
- `AID`: the ID arrives as `{manager index, aid}` through the crossbar and unchanged
  through the demux.
- `RSP_DATA` / `RID` / `ORDER`: the subordinate's `rdata`, `err` and `rid` reach the
  issuing manager unchanged, in that manager's order.
- `ERR_SBR` / `CONN`: error subordinates and disabled crossbar paths answer `err`.
- `GHOST`, `SBR_EXTRA`, `MGR_EXTRA`, `STUCK`, `LEFT`: requests nobody sent, responses
  nobody asked for, and transactions stuck or left over at the end.

## The stand-alone crossbar bench (`obi_xbar`)

`obi_xbar` with bench managers on every input and bench responders on every output.
The size is set at compile time. `xrun` compiles and runs in one step, so the defines
can go in through `PLUSARGS`, e.g.
`PLUSARGS="+define+XBAR_MGRS=5 +define+XBAR_SBRS=6" ./run.sh obi_xbar xbar_random_test`:

- `XBAR_MGRS` (3), `XBAR_SBRS` (4), `XBAR_ID_W` (2), `XBAR_MAX_TRANS` (2)
- `XBAR_SPARSE`: disables manager *i* to subordinate *(i+1) % SBRS*, to check that
  disabled paths answer with an error

Port 0 is the default; port *j* gets `[j * 0x1000_0000, +0x0800_0000)`, and port 1 also
`[0xF000_0000, top)` so a second rule and `end_addr = 0` are covered.

## Reusing the pieces for another interconnect

`common/obi_fabric` doesn't know about Croc. A testbench lists its ports and
interconnects in a `fab_env_cfg` (see the `initial` block at the bottom of either
`tb_*.sv`):

- `add_port(name, is_mgr, active, id_width)`, plus an `obi_fab_if` (and for an active
  port an `obi_fab_drv_if`) in the config_db as `vif_<name>` / `drv_<name>`, and an
  `obi_fab_checker` whose `name` is set to the same name
- one `fab_fabric_cfg` per interconnect: its manager and subordinate ports, the address
  rules, the default port, which ports are error subordinates, and whether IDs grow
  (mux/crossbar) or pass through (demux)
- the address windows for traffic (`fab_fabric_cfg::regions` builds them from the map)

The `OBI_FAB_AS_MGR`, `OBI_FAB_AS_SBR` and `OBI_FAB_PROBE` macros in
`obi_fab_connect.svh` wire the interfaces to Croc-style request/response structs.

## Limits

- No `rready` (Croc doesn't use it) and no integrity signals.
- Combinational paths are not checked. Croc declares `CombGnt = 0`, but `obi_demux` /
  `obi_xbar` produce `gnt` combinationally from `req` and `addr`, and the demux's `req` to
  one subordinate depends on `rvalid` from another. The bench samples once per cycle, so
  it can't see this. It is how the PULP IP is built, so treat the crossbar's ports as
  combinational in practice. Bench responders always produce a registered `gnt`.
- The scoreboard predicts that a mux prepends the manager index to `aid`. It stops
  with a fatal error if the subordinate-side ID is too narrow for that (obi_mux would
  then pass `aid` through instead).
- Nothing handles a reset in the middle of a test.
- The bench assumes in-order responses per subordinate, which Croc requires
  (`UseIdForRouting = 0`).
- In `croc_obi` the cores, peripherals and SRAMs are bench models, so this checks the
  interconnect and the user domain's connection to it, not those blocks. `croc_sw` covers
  the real ones.
- The bench samples on the falling clock edge and assumes a single clock for the whole
  interconnect.
- If the interconnect deadlocks (a `*_TIMEOUT` or `STUCK` error), the test stops waiting
  for its traffic and ends with "the interconnect hung", so a broken module can't make a
  run hang forever.

## What has been run (Verilator 5.042)

- `obi_xbar`: all 6 tests over 2 seeds; also a 5x6 crossbar with disabled paths.
- `croc_obi` on stock Croc: all 7 tests over 2 seeds. Also with `iDMAEnable = 1`: smoke,
  paths, random, stress, contention and err, with all 6 managers reaching every
  subordinate.
- `croc_obi` with a test user domain (two correct modules and a manager): passes. Then
  each of these bugs, planted one at a time, was caught:
  - `rid` not echoed
  - a response in the same cycle as `gnt`
  - a dropped response
  - a duplicate response
  - the demux wired to the wrong port
  - a manager dropping `req` before `gnt`
  - a manager changing the address while waiting for `gnt`
  - overlapping address rules, and a rule outside the user window

  The X check couldn't be tested because Verilator has no X.
- `croc_sw` on the full SoC with helloworld and Croc's `test_uart`, `test_gpio`,
  `test_clint`, `test_soc_ctrl`, `test_obi_timer`, `test_compute` and
  `test_interrupts`. Helloworld alone is about 55,000 transactions through three
  interconnects.
  - No errors when the known UART/GPIO `rid` bug is exempted.
  - Without the exemption, that bug is the only thing flagged.

## Review

The rules were reviewed independently against the OBI v1.6.0 specification and the
Croc RTL. That review confirmed the ordering, `rid`, same-cycle-response and `gnt`
rules, the address decode model (rule priority, `end_addr = 0`, default port), the ID
growth prediction, the disabled-path response, and that `tb_croc_obi` builds the
crossbar exactly as `croc_domain.sv` does. Its findings led to these changes:
- full `wdata` stability
- the R-9 check
- the per-port `rid` exemption
- X checks during reset and on error responses
- wider `be`/address stimulus (`be = 0`, non-contiguous, unaligned)
- the ID-width guard
- address-map checks on every interconnect

## Verilator notes

The benches were developed and run in Verilator 5.042 with Accellera UVM 2020.3.1. Three
things in the code exist for Verilator, and are harmless in Xcelium:

- The bench drives through a clocking block in `obi_fab_drv_if`. Verilator doesn't pass
  plain writes through a virtual interface on into the RTL.
- `fab_mgr_driver` fetches items in a separate process, and polls rather than using
  `wait()` on a class variable. Verilator doesn't wake up a `wait()` on class members.
- Under `` `ifdef VERILATOR ``, if the run phase hasn't ended 100 cycles after the last
  objection drops, the test runs the check and report phases itself and calls `$finish`.
  With that UVM version the run phase never ended. The fallback never triggers when the
  phase ends normally.

X checks (`OBI_RDATA_X`, `OBI_REQ_X`, `OBI_X`) can only fire in a 4-state simulator
like Xcelium. Verilator turns X into 0.
