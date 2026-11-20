# UVM benches for the remaining Croc peripherals

SoC Ctrl, Bootrom, CLINT and the JTAG/Debug module, built the same way as the UART, GPIO
and timer benches: same OBI agent (`common/obi`), same `run.sh` / `regress.sh`, one folder
per block, top module `tb_<block>`. The RTL is not modified; each DUT is instantiated with
the same parameters as in `rtl/croc_domain.sv`.

```bash
cd verif/sim
./run.sh soc_ctrl soc_ctrl_random_test
./run.sh bootrom  bootrom_contents_test
./run.sh clint    clint_rollover_test
./run.sh debug    debug_abstract_test
./regress.sh "soc_ctrl bootrom clint debug" 3
```

## SoC Ctrl (`soc_ctrl/`)

Register model of BOOTADDR, FETCHEN, CORESTATUS, BOOTMODE, SRAM_DLY and INFO. Every read
and error response is checked, and `fetch_en_o` / `sram_dly_o` are checked every cycle. The
expected INFO word is built from `croc_pkg` using the bit layout in
`sw/lib/inc/soc_ctrl.h`, not from the RTL's own concatenation.

Tests: `soc_ctrl_reset_test`, `soc_ctrl_rw_test`, `soc_ctrl_outputs_test`,
`soc_ctrl_byte_enable_test`, `soc_ctrl_random_test`.

## Bootrom (`bootrom/`)

The golden image is assembled from Croc's own `rtl/bootrom/bootrom.S` with clang
(`gen_bootrom_hex.sh`), so the test compares the hand-copied words in `bootrom.sv` against
the source they were copied from. Implemented words must read back exactly; the rest of
the 4 KiB must answer with an error; every write must answer with an error and change
nothing. `bootrom_golden.hex` is committed, so clang is only needed if `bootrom.S` changes.

Tests: `bootrom_contents_test`, `bootrom_write_test`, `bootrom_random_test`.

## CLINT (`clint/`)

Cycle-accurate model, including the 2-flop RTC synchronizer and edge detector, stepped in
lock-step with the RTL: every read, `software_irq_o` and `timer_irq_o` every cycle. The
test drives `rtc_i` at random speeds (`+RTC_MIN=` / `+RTC_MAX=` in clock cycles per half
period). `clint_rollover_test` uses a testbench backdoor (`force`/`release` on `mtime_q`,
see `tb_clint.sv`) to start MTIME just below 2^32 and just below 2^64, since MTIME is
read-only over the bus.

Tests: `clint_reset_test`, `clint_msip_test`, `clint_mtime_test`, `clint_timer_irq_test`,
`clint_rollover_test`, `clint_random_test`.

## JTAG / Debug module (`debug/`)

`dmi_jtag` + `dm_obi_top`, wired as in `croc_domain.sv`.

- `jtag_driver` bit-bangs JTAG (TCK 33 MHz by default, `+JTAG_HALF_NS=` to change).
- `dmi_api` does DMI reads and writes through the DTM the way OpenOCD does, including
  busy handling.
- `hart_emu` takes the place of the core on the DM's memory port. It follows the debug ROM
  protocol (HALTED / GOING / RESUMING / EXCEPTION, FLAGS polling, WHERETO) and runs the
  abstract-command and program-buffer code with a small RV32I interpreter. So a register
  written through an abstract command really ends up in its register file, and a register
  read really travels back through `data0`.
- `sba_mem` is a memory with random delays on the system-bus port; addresses at or above
  `0xF000_0000` answer with a bus error.

Tests: `debug_jtag_test` (TAP, IDCODE, BYPASS, DTMCS), `debug_dmi_test` (DM registers,
activation, ndmreset, dmactive reset), `debug_halt_resume_test`, `debug_abstract_test`
(all GPRs, CSRs, unsupported commands, busy / halt-resume errors), `debug_progbuf_test`
(postexec, exceptions), `debug_sba_test` (8/16/32-bit, autoincrement, read-on-data, bus
error, misaligned, unsupported size), `debug_postincrement_test`.

## Findings

Found by running the benches in Verilator (not Xcelium yet). Each fails the same way on
every seed.

1. **SoC Ctrl ignores byte enables** (`soc_ctrl_byte_enable_test`). Writes use
   `wdata & be_mask`, so bytes whose enable is 0 are written as 0 instead of keeping their
   value. A byte store to BOOTADDR clears the other three bytes, and any write to FETCHEN,
   BOOTMODE or SRAM_DLY with `be[0] = 0` clears the bit. A write to FETCHEN with
   `be = 4'b1110` stops the core from fetching. The CLINT, in the same SoC, merges byte
   enables correctly. `+SOC_CTRL_RTL_BE` models the RTL's behaviour instead, so you can
   check that nothing else is wrong; with it the test passes.
2. **Debug module accepts `aarpostincrement` and ignores it** (`debug_postincrement_test`).
   The DM does not implement postincrement, and `dm_mem.sv` (around line 461) has a branch
   that rejects it with cmderr = 2. That branch comes after the transfer branches, so a
   normal register access with postincrement runs as a plain access, reports success, and
   `regno` is not incremented. A debugger relying on it would silently read the same
   register again. Impact is low: it only matters to a debugger that uses postincrement.

Things I noticed but did not count as bugs:

- The INFO field comments in `soc_ctrl_regs.sv` say `[15:12]` / `[11:5]`, but the actual
  concatenation (and `soc_ctrl.h`) is `[15:13]` / `[12:5]`. The hardware is consistent
  with software; only the comment is off.
- The CLINT makes MTIME read-only (writes answer with an error). The RISC-V ACLINT spec
  allows MTIME to be writable; this looks like a deliberate Croc choice.
- The bootrom decodes 4 KiB but gets a 16 KiB window, so it appears four times. SoC Ctrl
  likewise repeats its registers every 32 bytes. Both benches model this.
- For 8/16-bit system-bus accesses the DM puts the byte address on the bus (e.g.
  `...87` with `be = 1000`). The byte enables are right and Croc's subordinates only decode
  the word address, so this is harmless.

## Xcelium notes

- The SoC Ctrl bench is the first one that elaborates `soc_ctrl_regs.sv`, which Xcelium
  22.09 rejected in October (`*E,NOTDOT` on `$bits(obi_req_i.a.aid)`). If that comes back,
  try adding `-relax` to the `xrun` line in `run.sh`. If that is not enough, it is the same
  open question as for the SoC-level bench.
- `tb_clint.sv` uses `force` / `release` on an internal flop. That is plain SystemVerilog
  and needs no extra access flags.
