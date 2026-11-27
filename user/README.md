# Checking a user domain against the Croc crossbar

These benches check that the modules someone adds to Croc's user domain are wired
into the OBI crossbar correctly. They don't check what the modules compute. They check
that every request reaches the module its address belongs to, that the module answers
by the OBI rules, and that the answer gets back to the right manager unchanged. If a
module returns the wrong data, that's the module's problem, not the integration's.

You only give it your own RTL. The kit brings its own reference Croc (`ref_croc/`, the
stock Croc that the benches are tested on), builds a user domain around your module,
and runs everything. Your repo can look however it likes, and nothing in it changes.

## Getting started (on the Linux server)

1. Get the kit, either way works:
   ```
   # as a git submodule in your repo (gives verif/, update later with git submodule update --remote)
   cd ~/my_repo
   git submodule add -b verif-only git@github.com:Secure-Embedded-Systems/croc_uvm.git verif
   cd verif/user

   # or from the tarball, anywhere you like
   tar xzf obi_check.tar.gz && cd obi_check
   ```
2. Check the machine is ready:
   ```
   make doctor
   ```
   This checks bash, python3 and make. It finds Xcelium (on your PATH or under
   `/opt/cadence`) and the UVM that ships with it, then compiles and runs a tiny UVM
   test, which proves the license works. Every FAIL line says how to fix it, usually
   by loading Xcelium the way the course says or setting `XRUN_BIN=/path/to/xrun`.
   Nothing needs installing: UVM comes with Xcelium.
3. Check your module:
   ```
   make check TOP=my_accel RTL=~/my_repo/rtl/my_accel
   ```
   - `TOP` is the name of your top module.
   - `RTL` is where its source is: a folder, files, or a `.f` file list. Files the
     module uses (its packages, include files, sub-modules) are found in there.
   - Several modules at once: `TOP="dma regs" RTL="~/rtl/dma ~/rtl/regs"`.

   It prints what it connected (your OBI ports, clock, reset, interrupts, and what was
   tied off). Then it runs the smoke, user, burst and error tests on the obi bench and
   the full-SoC bench, and ends with one PASS/FAIL list. Each failure comes with its
   first error, and the run exits with status 1 if anything failed.

**A whole chip instead of one module:** if your repo is a full Croc chip (`rtl/` with
`croc_pkg.sv`, `croc_soc.sv`, your `user_domain.sv`) and the kit sits inside it, plain
`make check` checks the chip as it is: your Croc, your user domain, every module in
it. `make check DESIGN=<chip folder>` does the same for a chip elsewhere. Use
`BASE=repo` to put a single module into your repo's Croc instead of the reference
one. In this mode the defines from your `sim/*.flist` are used too. On the ECE574
template, the QSPI memory windows are left out by default, because they wait for
software to set up the controller (`summary.txt` says so).

`make help` lists the single steps (`make obi TEST=...`, `make soc`, `make selftest`,
`make examples`, `make summary`, `make clean`) and the variables (`SEED`, `NAME`,
`SKIP`, `X_OK`, `PLUSARGS`, `BASE`, `SIM=verilator`). Everything generated goes to `builds/`,
which git ignores.

## Handing the kit out (maintainers)

- **Submodule branch:** after pushing changes to `croc_uvm`, refresh the branch
  students use with
  `git subtree split --prefix=verif -b verif-only && git push origin verif-only`.
- **Tarball:** `make kit` writes `obi_check.tar.gz` (reference Croc included) to post
  on the course page.
- **Updating the reference Croc:** after updating Croc, run `./make_ref.py <croc folder>`
  and commit `ref_croc/`.

## Check one module (plug-in mode)

If you have a module and want to know whether it talks to the crossbar correctly, you
don't need a whole chip. Point `setup.py` at the module and it builds a user domain
around it, on top of the reference Croc in `ref_croc/` (or any Croc you give as the
first argument, or `repo` for the chip repo the kit sits in):

```
cd obi_check                 # or verif/user in the croc_uvm repo
./setup.py --top my_accel --module ~/my_accel/rtl
./run_user.sh my_accel obi user_obi_user_test
./run_user.sh my_accel obi user_obi_burst_test
./run_user.sh my_accel soc
./selftest.sh my_accel           # optional: check the bench catches seeded bugs
```

`--top` is the name of your top module. Repeat it for several modules, and write
`--top my_accel=0x4000` to give one a larger address range (the default is 4 KiB).
`--module` is the file or folder with its RTL; files the module uses are found there
automatically. `summary.txt` shows what was connected to what. To use a different Croc
(for example the ECE574 template), pass its folder first:
`./setup.py ~/ece574_template --top my_accel --module ...`.

What your module needs, and how it gets connected:

- **An OBI subordinate port.** Either Croc's structs, such as
  `input obi_req_t obi_req_i, output obi_rsp_t obi_rsp_o` with type parameters (they
  are set to Croc's types), or plain signals: `<p>req_i`, `<p>gnt_o`, `<p>addr_i`,
  `<p>we_i`, `<p>be_i`, `<p>wdata_i`, `<p>rvalid_o`, `<p>rdata_o`, and optionally
  `<p>err_o`, `<p>aid_i`, `<p>rid_o`, where `<p>` is any prefix such as `obi_`.
  Without `aid_i`/`rid_o` the module can't echo the ID, and the checker reports it.
- **Optionally, an OBI manager port** (structs: `output ..._req_t`, `input ..._rsp_t`).
  It becomes the user domain's manager port. One module may have one.
- **Clock and reset** named `clk_i` / `clk` and `rst_ni` / `rst_n`. `rst_i` / `rst` is
  taken as active-high. Outputs with `irq` or `interrupt` in their name go to the core's
  interrupt lines. Every other input is tied to 0, and every other output is left open.

`examples/` has three correct modules (`obi_regs`, `obi_regs_flat`, `obi_reader`), and
`examples/broken/` has six with a typical interfacing bug each, marked `BUG` in the
source. Every broken one fails the obi bench with an error that points at its bug.

## 1. Set up a whole design

```
cd obi_check
./setup.py ~/ece574f25a --name ece574f25a
```

The argument is the folder that contains the design's `rtl/` (or `rtl/` itself). The
script starts from `croc_soc` and follows every module, package and include file the
design uses, so a new module only has to be instantiated in `user_domain.sv` and given
an address in `user_pkg.sv` to be picked up. It reads the address maps, the demux and
crossbar instances and the port lists from the design itself, and writes
`builds/<name>/`. Read `builds/<name>/summary.txt` first. It lists what was found,
which pins were tied off, and any wiring problem it can see without simulating, such as
a module that has an address but isn't connected.

Options:

- `--add-dir DIR` adds a folder of RTL to search, for files the automatic search
  can't reach.
- `--flist FILE` uses your own file list instead of the search.
- `--exclude PATTERN` leaves out matching files.
- `--define NAME=VALUE` adds a define to every compile.

Rerun `setup.py` whenever the design's file list changes. It only rewrites files whose
content changed, and `run_user.sh` rebuilds by itself when any design file is newer than
the last build. Run `setup.py` on the machine you simulate on: `builds/` holds absolute
paths. On stock Croc, `setup.py` compiles a copy of `soc_ctrl_regs.sv` with one width
written as a constant, because Xcelium 22.09 rejects the original (`*E,NOTDOT`). The
hardware is the same.

## 2. Run the benches

```
./run_user.sh ece574f25a obi user_obi_smoke_test      # first run
./run_user.sh ece574f25a obi user_obi_user_test 3     # random traffic into the user region, seed 3
./run_user.sh ece574f25a soc                          # the whole SoC
```

`SIM=xcelium` (the default) or `SIM=verilator` (needs `UVM_HOME` pointing at Accellera UVM sources). Logs go to
`builds/<name>/logs/`.

**obi bench.** The design's crossbar (same parameters and map as its `croc_domain.sv`)
plus its whole `user_domain`. UVM managers stand in for the core and the debug module,
and UVM responders stand in for the peripherals and SRAM. The user domain's own manager
port, if it has one, is watched and its requests are answered. Tests:

- `user_obi_smoke_test`: one write and one read to every address window.
- `user_obi_paths_test`: first and last word of every window, from every manager.
- `user_obi_random_test`, `user_obi_stress_test`, `user_obi_contention_test`: random
  traffic, heavy backpressure, and every manager hitting the same module.
- `user_obi_err_test`: the error paths.
- `user_obi_user_test`: random traffic into the user region only. This is the most
  useful one for a new module.
- `user_obi_burst_test`: every manager sends back-to-back requests to one user module
  at a time, so a module gets a new request before it has answered the last one. This
  catches modules that lose a response when two requests are in flight.

**soc bench.** The design's own `croc_soc`, unchanged: the real core, the real debug
module and everything else. Inputs other than clock, reset and JTAG are tied off, so
external chips such as flash and PSRAM are not present. The core runs a small program,
generated from the user address map and loaded over JTAG, that reads every user
module. At the same time the debug module reads, writes back, and probes every hole of
the user region, where an error response is expected.

Both benches put a protocol checker on every port of the crossbar, the peripheral
demux and the user demux, and a scoreboard follows every transaction through them.

## Checking the benches themselves

`./check_examples.sh` runs the example modules through plug-in mode: the three correct
ones must pass the obi and full-SoC benches, and each of the six broken ones must fail.
It prints which error caught each bug. Run it once on the server with `SIM=xcelium` to
confirm the benches behave the same there.

`./selftest.sh <design> [obi|soc]` runs the bench clean, then once with each of these
faults forced onto one user module port. Each faulty run has to fail:

- `rid0`: the module answers with the wrong ID.
- `nognt`: the module never grants.
- `norvalid`: the module grants but never answers.
- `early`: the module answers in the same cycle as `gnt`.
- `extra`: the module answers requests nobody made.
- `ghost`: the module also receives requests meant for another port.
- `rdata` (obi bench only): read data is corrupted between the module and the crossbar.
- `mgr_drop` (obi bench only): the user domain's manager drops `req` before `gnt`.

Any single fault can be run by hand with `PLUSARGS="+FAULT=rid0:UserMmreg"`.

Wiring mistakes in the RTL itself, such as a response taken from the wrong module or an
error port left unconnected, are reported by `setup.py` before simulating. The
`summary.txt` file lists which module instance serves each port.

What the benches cannot see: if a port's request **and** response are both connected
to the wrong module, every transaction is still well-formed OBI. `setup.py` flags it
only when the module's name doesn't match the port name. Data correctness is the
module's own testbench's job.

## Useful plusargs

Pass these with `PLUSARGS="..."`:

- `+USER_SKIP_PORTS=A,B` sends no traffic to those user modules. Use it for a module
  that holds `gnt` low until software has initialised it.
- `+USER_X_OK_PORTS=A,B` (or `make check X_OK=A,B`) turns X/Z read data from those user
  modules into a warning. Use it for a module that has nothing behind part of its
  address range, such as a ROM smaller than its map entry; the real fix is in the
  module or the map.
- `+FAB_WR_PCT=0` makes the obi bench read-only, for modules that random writes would
  upset.
- `+OBI_TIMEOUT=<cycles>` sets how long a request may wait before it counts as a hang
  (default 4000).
- `+OBI_NO_RID_CHECK_PORTS=A,B` skips the check that a module echoes the request ID on
  those ports.
- `+USER_SOC_LOOPS=<n>` sets how often the core repeats its reads in the soc bench, and
  `+USER_SOC_NO_WRITE` stops the debug module from writing.

## Reading a failure

- **`OBI_GNT_TIMEOUT` on a user port:** that module never accepted the request. Either
  nothing is connected to that demux output (check `summary.txt`), or the module waits
  for something first. Once a request is stuck like this, every later access to the
  user domain is blocked behind it.
- **`OBI_RSP_TIMEOUT`:** the request was accepted but never answered.
- **`OBI_RID`:** the module didn't return the request's `aid` in `rid`.
- **`OBI_X`, `OBI_REQ_X`, `OBI_RSP_X`:** an undriven or X signal on the bus. This shows up in Xcelium (4-state).
  Verilator turns X into 0, so there the same fault usually appears as a timeout.
- **Scoreboard errors such as `user_ROUTE` or `user_DATA`:** a transaction came out at the wrong module, or
  changed on the way.
- **`MAP` errors:** the address map itself is inconsistent: overlapping rules, a rule
  outside the user region, or a rule pointing at a port that doesn't exist.
