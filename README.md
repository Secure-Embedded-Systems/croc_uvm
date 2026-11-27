# Croc OBI crossbar check

A UVM testbench that checks whether your user-domain module talks to the Croc OBI
crossbar correctly. You point it at your RTL, it builds a Croc around your module,
runs it in Xcelium, and tells you PASS or FAIL with the first thing that went wrong.

You don't need to know UVM to use it. If you want to know what it is doing, the
second half of this page explains UVM and how this testbench is built.

- [Quick start](#quick-start)
- [Tutorial: your first check](#tutorial-your-first-check)
- [What a pass means (and what it doesn't)](#what-a-pass-means-and-what-it-doesnt)
- [Reading a failure](#reading-a-failure)
- [What is UVM?](#what-is-uvm)
- [How this testbench works](#how-this-testbench-works)
- [Proving the checks work](#proving-the-checks-work)
- [Options](#options)
- [For maintainers](#for-maintainers)

## Quick start

On the class Linux server (over the VPN), in your own repo:

```bash
git submodule add -b verif-only git@github.com:Secure-Embedded-Systems/croc_uvm.git verif
cd verif/user
make doctor
make check TOP=<your_module> RTL=../../rtl/<your_module_folder>
```

All lines should say `PASS`, ending with `-> <your_module> is connected to the crossbar correctly`.

## Tutorial: your first check

This walks through checking a CORDIC sine accelerator, `cordichw`, kept in
`rtl/cordichw/` of a WPI180B-style repo. Swap in your own names.

### 1. Add the kit to your repo

```bash
cd ~/path/to/your/repo
git submodule add -b verif-only git@github.com:Secure-Embedded-Systems/croc_uvm.git verif
git commit -m "Add OBI crossbar check"
```

This needs an SSH key on GitHub with access to the repo. If someone else already
added it, run `git submodule update --init --remote verif` after cloning instead.
Later, `git submodule update --remote verif` gets the newest version of the kit.

### 2. Check your environment

```bash
cd verif/user
make doctor
```

You don't need to set up UVM: Xcelium includes it, and the scripts find it. You
only need `xrun` available, loaded the way the course says (a `module load` or a
setup script). `make doctor` finds `xrun`, compiles and runs a tiny UVM test, and
checks bash, Python 3, `make` and disk space. Fix anything it flags before going on.

### 3. Run the check

```bash
make check TOP=cordichw RTL=../../rtl/cordichw
```

`TOP` is the name on your `module` line. `RTL` is the folder with your module's
files, relative to `verif/user`. Only your own RTL goes here: the kit brings its own
copy of the stock Croc (in `ref_croc/`), with the crossbar, core, packages and
common cells. See [what goes in RTL](#what-goes-in-rtl) if your module uses files
from somewhere else.

The first run compiles everything and takes a few minutes. You'll see something like:

```
User demux:    user_domain.i_obi_demux, user_pkg::NumDemuxSbr ports, map user_pkg::UserAddrMap
                 port 0 = UserError      served by i_user_err (obi_err_sbr)
                 port 1 = UserCordichw   served by i_cordichw (cordichw)
Plug-in mode: cordichw put into the user domain of .../verif/user/ref_croc/rtl
  * UserCordichw at user base + 0x0, 4096 bytes
PASS  cordichw obi user_obi_smoke_test seed 1
PASS  cordichw obi user_obi_user_test seed 1
PASS  cordichw obi user_obi_burst_test seed 1
PASS  cordichw obi user_obi_err_test seed 1
PASS  cordichw soc user_soc_test seed 1

==== cordichw ====
  ...
  -> cordichw is connected to the crossbar correctly
```

The first lines show how the kit wired your module: it got port 1 of the user
demux, at the start of the user region, with 4 KB of address space.

### 4. Break it on purpose

A test that never fails proves nothing. Make the kit inject a bug into your
module's port and watch it get caught:

```bash
make check TOP=cordichw RTL=../../rtl/cordichw PLUSARGS=+FAULT=rid0:UserCordichw
```

This forces your module's response ID (`rid`) to 0. The tests should FAIL with an
`OBI_RID` error. The port name (`UserCordichw`) is `User` plus your module name; it is
also listed in `builds/<module>/summary.txt`. Other faults to try: `nognt`, `norvalid`,
`extra`, `early`, `rdata`.

You can also break a copy of your RTL by hand. For example, return `rvalid` in the
same cycle as `gnt`, or forget to echo `aid` into `rid`.

### 5. Optional: check your whole chip

Steps 3 and 4 check that your module is ready to connect. To check how *your* chip
connects it (your `user_domain.sv`, your `user_pkg.sv` address map, your demux
indices), run this inside a repo that holds your full Croc, such as the ECE574 template:

```bash
make check
```

With no `TOP`, the kit finds your repo's `croc_soc` and tests it as it is.

### What goes in RTL

Usually just your module's folder. `RTL` takes folders, single files or a `.f` file
list, and several of each in quotes:

```bash
make check TOP=cordichw RTL="../../rtl/cordichw ../../rtl/shared_pkgs"
make check TOP="mmreg cordichw" RTL="../../rtl/mmreg ../../rtl/cordichw"
make check TOP=cordichw RTL=../../rtl/cordichw/cordichw.f
```

- Add a folder if your module uses packages or include files kept outside its own
  folder. The kit follows module and package references from what you give it, so
  it only needs to be able to see the files.
- Don't point it at your own copy of Croc, `obi`, `common_cells` or `croc_pkg`: those
  come from `ref_croc/`, and a second copy clashes.
- Your module should use the standard Croc OBI types (`croc_pkg::sbr_obi_req_t` and
  friends), or type parameters the kit can set. If it depends on changes you made
  to `croc_pkg` or `user_pkg`, module mode can't see them. Use whole-chip mode
  (step 5) instead.
- If your module needs more than 4 KB, give a size: `TOP=cordichw=0x10000`.

## What a pass means (and what it doesn't)

A pass in module mode means your module follows OBI and works behind the real Croc
crossbar:

- Every transfer to and from it followed the OBI handshake:
  - the request stays stable until `gnt`;
  - `rvalid` comes at least one cycle after `gnt`;
  - `rid` matches the request's `aid`;
  - responses come back in order;
  - nothing is sent during reset;
  - addresses are aligned.
- Every request got exactly one response, and no read data was X.
- Nothing hung, even with several managers hitting it back to back.
- The real CVE2 core and the debug module could read it, and your module answered
  correctly while they ran at the same time.
- Addresses outside your module went to the error port and got an error response.
- If your module is a manager, everything it sent reached the right place unchanged.

It does **not** check:

- **That your module computes the right values.** The kit doesn't know what a sine
  should be; that needs your own functional tests.
- **How your own chip wires it**, in module mode. The kit writes the `user_domain` and
  address map itself. Whole-chip mode checks yours.
- **Every possible timing.** Each run uses one random seed; try `SEED=2`, `SEED=3`.
- **Interrupt timing.** Interrupt outputs are wired up but not checked.
- **One wiring mistake, reliably.** If one instance's request is wired to another
  instance's response, simulation can still pass. The setup lint flags it under
  "Worth a look" in `summary.txt`.

## Reading a failure

Each failing test prints its first error. The full log is in `builds/<module>/logs/`,
and how your module was wired is in `builds/<module>/summary.txt`. Common errors:

- **`OBI_RID`**: your response ID doesn't match the request's `aid`. Register `aid`
  when `req && gnt` and return it as `rid` with the response.
- **`OBI_GNT_TIMEOUT` / `OBI_RSP_TIMEOUT`, or the test hangs**: a request never got
  `gnt`, or a granted request never got `rvalid`.
- **`OBI_RSP_NO_REQ`**: `rvalid` arrived with no granted request waiting for it, or in
  the same cycle as its `gnt`.
- **`OBI_REQ_UNSTABLE`** (managers): your module changed `addr`, `we`, `be` or `wdata`
  while waiting for `gnt`.
- **`OBI_RDATA_X`**: a read returned X. Usually a memory smaller than its address
  range, or a register that is never reset. Fix the RTL; if it's intended, `X_OK=<Port>`
  makes it a warning.
- **`OBI_RESET`**: your module raised `req` (or `rvalid`) while reset was active.
- **Scoreboard errors** (`..._ROUTE`, `..._DATA`, `..._ORDER`, `..._GHOST`, `..._STUCK`): a
  request arrived somewhere other than its address says, arrived changed, or its
  answer went to the wrong manager, out of order, or never. Check the address map
  and your `rid`/response logic.
- **`*E` compile errors**: a file is missing, or something is declared twice. The
  message names the file; `summary.txt` lists every file that was used.
- **"the core trapped"** (SoC test): a CPU load from your module got `err=1`, or was
  never answered.

## What is UVM?

UVM (Universal Verification Methodology) is a standard SystemVerilog class library
for building testbenches. Instead of one big `initial` block poking signals, the
testbench is split into small reusable parts, each with one job:

- **Interface**: the bundle of DUT signals, here one per OBI port.
- **Sequence item**: one transaction, such as "read address 0x20000004".
- **Sequence**: makes a stream of items, for example random reads and writes.
- **Driver**: turns items into wiggling signals (`req`, `addr`, then waiting for
  `gnt` and `rvalid`).
- **Monitor**: only watches signals, and reports each transaction it sees.
- **Scoreboard**: compares what monitors saw against what should have happened.
- **Agent / env**: groups drivers and monitors into a reusable block.
- **Test**: picks the configuration and which sequences to run.

They talk through a few standard mechanisms. Sequences hand items to drivers;
monitors broadcast what they see over analysis ports; and `uvm_config_db` passes
settings and interfaces from the top module down to the components. A run prints
`UVM_INFO`, `UVM_WARNING`, `UVM_ERROR` and `UVM_FATAL` messages, and a test passes when
it ends with zero errors and fatals.

The point is reuse: the same driver, monitor and scoreboard work for any OBI port,
so this kit checks a crossbar, a single module or a whole SoC by changing
configuration, not code.

Good places to learn more: the Accellera UVM User's Guide, Verification Academy's
UVM cookbook, and ChipVerify's UVM tutorials.

## How this testbench works

`make check` runs three steps.

**1. Setup** (`setup.py`, `plugin.py`). These find every file your module needs by
following references from your RTL folder. They then generate a `user_domain.sv` and
`user_pkg.sv` that put your module behind the user-domain demux of a copy of the
reference Croc, along with an error subordinate for unused addresses. Ports are matched
by name:

- OBI struct ports, or plain `req`/`gnt`/`addr`/... signals;
- clock, reset and interrupts are wired up;
- other inputs are tied to 0.

Everything lands in `builds/<module>/`.

**2. The crossbar bench** (`user_obi/`). Here the DUT is the Croc main crossbar plus
the generated user domain with your module. The core, debug module, SRAM and
peripherals are replaced by UVM parts:

```
 UVM managers --------> \                              /--> SRAM, periph  (UVM responders)
 your module (if mgr) -> -- Croc obi_xbar -------------+--> error port
                                                       \--> user demux --> your module
                         every arrow: protocol checker + monitor -> scoreboard
```

UVM drivers act as the crossbar's managers, and UVM responders play the SRAM and
peripherals. An `obi_fab_checker` sits on every port and checks the OBI rules
cycle by cycle. A scoreboard predicts where each request must go from the address
map, then checks that it got there unchanged and that the answer came back to the
right manager, in order. Four tests run on it:

- **`smoke`**: a few reads and writes to each region.
- **`user`**: random traffic to your module.
- **`burst`**: back-to-back traffic from all managers at once, so they compete for
  your module.
- **`err`**: accesses to unmapped addresses, which must get error responses.

**3. The SoC bench** (`user_soc/`). This runs the real Croc chip with the CVE2 core.
Over JTAG, the bench loads a small program into SRAM that makes the core read your
module in a loop. At the same time, the debug module reads and writes the first and
last word of your module. The same checkers watch every port, so a problem with the
real CPU shows up exactly like one with the UVM managers.

The shared UVM code (drivers, monitors, scoreboard, checker, base tests) is in
`common/obi_fabric/`. The Croc-level benches in `obi_xbar/`, `croc_obi/` and
`croc_sw/` reuse it to verify the stock crossbar and SoC.

## Proving the checks work

Run these from `verif/user` to confirm the kit itself catches bugs:

```bash
make examples
make selftest TOP=obi_regs RTL=examples
./selftest.sh obi_regs soc
```

- **`make examples`** runs the good example modules in `examples/`, which must pass,
  and the broken ones in `examples/broken/`, which must fail. Each broken file has a
  `BUG:` comment saying what is wrong. Every line should say `as expected`.
- **`make selftest`** injects one fault at a time into a working module and checks
  that each one is caught. Expect 8 caught, 0 missed.
- **`./selftest.sh obi_regs soc`** does the same on the SoC bench (run it after
  `make check TOP=obi_regs RTL=examples`).

On real class designs, the kit found:

- a DMA engine that changes its address while waiting for `gnt`;
- an address-map entry with no module behind it, which hangs the bus;
- a ROM smaller than its address range, which returns X.

## Options

These go on the `make check` line:

- `SEED=<n>`: a different random seed.
- `SKIP=<Port,...>`: leave ports out of the traffic.
- `X_OK=<Port,...>`: X read data from these ports is a warning, not an error.
- `PLUSARGS="..."`: extra simulator options, such as `+FAB_WR_PCT=0` (reads only) or
  `+OBI_TIMEOUT=20000`.
- `BASE=repo`: in module mode, use your repo's Croc instead of the reference one.
- `SIM=verilator`: use Verilator, which needs `UVM_HOME` pointing at UVM sources.

`make obi TEST=user_obi_burst_test` runs one crossbar test and `make soc` the SoC
test. `make help` lists every target; `make summary` reprints the last results; `make clean`
removes `builds/`.

## For maintainers

Development happens on the `main` branch of `croc_uvm`, where the kit lives in
`verif/` next to a full Croc. The `verif-only` branch is just that `verif/` folder, so
it can be added as a submodule. To publish changes:

```bash
git subtree split --prefix=verif -b verif-only
git push origin verif-only
```

After a Croc update, refresh the reference copy with `cd verif/user && ./make_ref.py <path to croc>`,
then rerun `make examples` and `make selftest TOP=obi_regs RTL=examples` before pushing.
`make kit` builds `obi_check.tar.gz` for anyone who can't use a submodule.
