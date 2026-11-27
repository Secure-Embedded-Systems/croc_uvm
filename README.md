# croc_uvm: UVM verification tests for the Croc SoC

This repo is the [Croc SoC](https://github.com/pulp-platform/croc) plus a UVM verification framework in the folder `verif/`. The goal is to make it easy to check that new hardware added to Croc, especially modules in the user domain for the ECE 574 tapeout class, connects to the chip and communicates with it correctly over the OBI crossbar.

There is one main way to use this repo:

- **You have a module and want to check that it connects to the Croc OBI crossbar.**
  - Add the environment to your own repo as a submodule. See [Checking your module](#checking-your-module). 
  - ***You don't need to clone this repo!***

The testbenches are used as they are: you point them at your module, and they check
it. You don't need to change anything inside `verif/` or any of the other folders to use the various testbenches.

## Checking your module

On the class Linux server, inside your own repo of your final project design:

```bash
git submodule add -b verif-only git@github.com:Secure-Embedded-Systems/croc_uvm.git verif
cd verif/user
make doctor
make check TOP=<your_module> RTL=../../rtl/<your_module_folder>
```

All lines should say `PASS`. You only point the kit at your own RTL; it brings its own
copy of Croc. You don't need to set up UVM either: it comes with Xcelium.

The full tutorial is in [`verif/README.md`](verif/README.md). It covers what a pass
means and what it doesn't, how to read a failure, what UVM is, and how the testbench
works.

## What's in this repo

```
rtl/, sw/, ...        Croc SoC (upstream layout, see the Croc docs)
verif/
  README.md           tutorial and reference for the kit
  user/               the kit: make check, setup scripts, reference Croc, examples
  common/obi_fabric/  shared UVM code: OBI interfaces, protocol checker, drivers,
                      monitors, scoreboard, base tests
  obi_xbar/           bench for obi_xbar on its own (any managers x subordinates)
  croc_obi/           bench for Croc's main crossbar + the user domain in rtl/
  croc_sw/            bench for the whole SoC running real programs
  sim/                run.sh and regress.sh for the benches above
```

## Branches

- **`main`**: the full Croc plus `verif/`, where the testbenches are maintained.
- **`verif-only`**: only the `verif/` folder, which is what you add as a submodule. It is
  generated from `main`, and updated whenever the testbenches are.

## Status

The kit has been run under Xcelium on stock Croc and on ECE 574 class designs. The
examples and the fault-injection self test all behave as expected.

What is verified, and what isn't, is listed in
[`verif/README.md`](verif/README.md#what-a-pass-means-and-what-it-doesnt).

## Credits

Croc is developed by the PULP Platform team at ETH Zurich and the University of
Bologna. See [`LICENSE.md`](LICENSE.md) and the upstream
[Croc README](https://github.com/pulp-platform/croc#readme) for its documentation.

The UVM framework in `verif/` was written by Ryan Ranjitkar at WPI, as part of an ISP
in the Secure Embedded Systems group.
