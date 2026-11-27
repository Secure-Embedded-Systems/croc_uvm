# croc_uvm: UVM verification for the Croc SoC

This repo is the [Croc SoC](https://github.com/pulp-platform/croc) plus a UVM
verification framework in `verif/`. The goal is to make it easy to check that new
hardware added to Croc, especially modules in the user domain, connects to the chip
correctly.

There are two ways to use it:

- **You have a module and want to check it connects to the Croc OBI crossbar.** Add
  the kit to your own repo as a submodule. See [Checking your module](#checking-your-module).
  You don't need to clone this repo.
- **You want to work on the testbenches or on Croc itself.** Clone this repo. See
  [Working on this repo](#working-on-this-repo).

## Checking your module

On the class Linux server (over the VPN, with Xcelium loaded), inside your own repo:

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

<!-- TODO: add the peripheral benches (gpio, timer, ...) here if they live in verif/ -->

## Branches

- **`main`**: development. The full Croc plus `verif/`. Work happens here.
- **`verif-only`**: only the `verif/` folder, so other repos can add it as a submodule.
  It is generated from `main`, so don't commit to it directly.

## Working on this repo

### Setup

```bash
git clone git@github.com:Secure-Embedded-Systems/croc_uvm.git
cd croc_uvm
```

You need Xcelium (tested with 22.09, which includes the CDNS-1.2 UVM), bash 4+ and
Python 3.6+. Verilator 5 with Accellera UVM sources also works for the `verif/user`
kit, with `SIM=verilator UVM_HOME=<uvm>/src`.

### Running the Croc benches

From `verif/sim`:

```bash
./run.sh croc_obi croc_obi_user_test        # Croc crossbar + the user domain in rtl/
./run.sh croc_obi croc_obi_random_test 7    # with seed 7
./run.sh obi_xbar xbar_random_test
./regress.sh "croc_obi obi_xbar" 3          # every test, 3 seeds each
```

<!-- TODO: add the croc_sw and peripheral bench commands as you run them -->

`croc_obi` builds from `rtl/user_domain.sv` and `rtl/user_pkg.sv`, so it always tests
the current user domain in this repo.

### Running the kit from here

```bash
cd verif/user
make check                                   # this repo's whole chip
make check TOP=obi_regs RTL=examples         # an example module in the reference Croc
make examples                                # good examples pass, broken ones fail
make selftest TOP=obi_regs RTL=examples      # injected faults are all caught
```

### Publishing the kit to students

After committing changes under `verif/` on `main`:

```bash
git push origin main
git subtree split --prefix=verif -b verif-only
git push origin verif-only
```

Students get the update with `git submodule update --remote verif`. Before pushing,
rerun `make examples` and `make selftest TOP=obi_regs RTL=examples` in `verif/user`.

If Croc itself is updated, refresh the reference copy the kit uses with
`cd verif/user && ./make_ref.py ../..`.

## Status

The kit has been run under Xcelium on stock Croc and on ECE574 class designs. The
examples and the fault-injection self test all behave as expected.

What is verified, and what isn't, is listed in
[`verif/README.md`](verif/README.md#what-a-pass-means-and-what-it-doesnt).

<!-- TODO: known open items, e.g. SoC-bench self test not yet run under Xcelium -->

## Credits

Croc is developed by the PULP Platform team at ETH Zurich and the University of
Bologna. See [`LICENSE.md`](LICENSE.md) and the upstream
[Croc README](https://github.com/pulp-platform/croc#readme) for its documentation.

The UVM framework in `verif/` was written by Ryan Ranjitkar at WPI, as part of an ISP
in the Secure Embedded Systems group.
<!-- TODO: advisor name / course -->
