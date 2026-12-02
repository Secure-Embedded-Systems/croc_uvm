> [!NOTE]
> The kit gets fixes as bugs are found. Before you report a failure, check
> [Updates and fixes](#updates-and-fixes) to see if it's already fixed, and update your
> copy of the kit: it takes one command.
# croc_uvm: UVM verification tests for the Croc SoC

This repo is the [Croc SoC](https://github.com/pulp-platform/croc) plus a UVM verification framework in the folder `verif/`. The goal is to make it easy to check that new hardware added to Croc, especially modules in the user domain for the ECE 574 tapeout class, connects to the chip and communicates with it correctly over the OBI crossbar.

> [!WARNING]
> I tried to cover as many cases as I could, but the uvm kit may still have bugs that haven't been found yet. If a check fails, assume the problem is real: read the error and check your module against it before deciding the kit is wrong. Also verify your own implementation separately, since a PASS won't catch everything, and its better to be safe then sorry!
>
> Also keep in mind what a `PASS` does and doesn't tell you. The kit checks that your module connects to Croc and talks to it correctly over the OBI crossbar. It does **not** check:
> - That your module's internal logic does the right thing (a PASS just means the bus traffic is correct, not that your math is)
> - Anything outside the OBI connection, like external I/O pins (VGA, SPI, etc.)
> - Timing, synthesis, or anything past RTL simulation
>
> The full list is in [`verif/README.md`](verif/README.md#what-a-pass-means-and-what-it-doesnt).
>
> If you think you've found a bug in the kit, or have any issues or questions, please email me: [rmranjitkar@wpi.edu](mailto:rmranjitkar@wpi.edu)

There is one main way to use this repo:

- **You have a module and want to check that it connects to the Croc OBI crossbar.**
  - Add the environment to your own repo as a submodule. See [Checking your module](#checking-your-module). 
  - ***You don't need to clone this repo!***
- More ways for uvm expansion will be added soon!

The testbenches are used as they are: you point them at your module, and they check it. You don't need to change anything inside `verif/` or any of the other folders to use the various testbenches.

For a short introduction to what UVM is and why this project was done go down to [UVM Overview](#uvm-overview)

## UVM Overview

### Formal vs. Functional
There are two main ways to verify a chip. **Formal verification** proves that a design always follows certain rules by checking every possible state. It's thorough, but it gets expensive fast, so it's usually saved for small, critical blocks. **Functional verification** runs the design in simulation, feeds it inputs, and checks that the outputs are correct. You can't test every input, so the goal is to pick the right tests and measure how much of the design you've covered. UVM is a functional verification framework.

Say you want to show that adding two even numbers always gives an even number. One way is to write a proof: any even number can be written as 2a, so 2a + 2b = 2(a + b), which is always even. That's formal verification! It covers every case at once through the proof. The other way is to try a bunch of examples, like 2 + 4 = 6, 10 + 12 = 22, and 100 + 38 = 138. That's functional verification. Each example gives you more confidence, but it never proves the rule for every possible pair, so you have to choose your examples carefully.
### What is UVM?
UVM, or Universal Verification Methodology, is the industry standard framework used every day to verify modern chips with robust, scalable, and reusable methods. It's built on SystemVerilog and gives engineers a common structure for building testbenches. This is just a high-level overview, but there are tons of great resources online if you want to dig deeper!

### Why use UVM?
Simple testbenches work fine for small modules, but they fall apart on large designs like a full SoC. UVM keeps things organized and adds a few big advantages:

- **Reusable:** Components built for one project can be reused in the next.
- **Scalable:** The same structure works for a single block or an entire chip.
- **Randomized:** You describe legal inputs and the simulator generates thousands of test cases, catching bugs you wouldn't think to test for.
- **Measurable:** Coverage tracking shows what's been tested and what hasn't.
### What are the components of UVM
- **Test:** Picks the scenario to run and configures the environment.
- **Environment:** Holds all the other components.
- **Agent:** Handles one interface on the design, like a bus or UART. It contains:
    - **Sequencer:** Feeds transactions to the driver.
    - **Driver:** Turns transactions into actual signals on the design's pins.
    - **Monitor:** Watches the pins and converts signals back into transactions.
- **Scoreboard:** Checks the design's output against what was expected.
- **Coverage collector:** Tracks which scenarios have been tested.

Transactions are called **sequence items**, and groups of them that form a scenario are called **sequences**. Keeping _what_ you test separate from _how_ you drive the design is a big reason UVM is so reusable.
### New to the kit?

Try it on a practice design first. The `tutorial` branch is a small practice repo: the
CORDIC sine accelerator from ECE 574 lab 2, with step-by-step exercises. You clone it,
add the kit, run the checks, read the results, and find four bugs planted in copies of
the module. It takes about 30 minutes:

```bash
git clone -b tutorial --single-branch git@github.com:Secure-Embedded-Systems/croc_uvm.git cordic_practice
cd cordic_practice
```

Then follow its `README.md`.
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

The full reference is in [`verif/README.md`](verif/README.md). It covers what a pass
means and what it doesn't, how to read a failure, what goes in `RTL`, and how the
testbench works.

## Updates and fixes

When a bug in the kit is fixed, the fix goes to the `verif-only` branch and gets a line
in the list below. Your repo keeps the kit version you added until you update it.

### Updating the kit

From the top of your repo (not inside `verif/`):

```bash
git submodule update --remote verif     # get the latest verif-only
git add verif
git commit -m "Update croc_uvm kit"
cd verif/user
rm -rf builds                           # drop runs made with the old kit
make doctor
make check TOP=<your_module> RTL=../../rtl/<your_module_folder>
```

`git status` shows `verif` as changed after the update; committing it records the new
kit version, so your teammates get the same one when they pull. Teammates then run
`git submodule update --init` after `git pull` to check out that version.

To see which kit version you have: `git -C verif log -1 --format="%h %cd %s"`.

### Fixes

Newest first. If a fix says "rerun", update the kit and rerun `make check`: a module that
passed or failed before the fix may now give a different result.

| Date | What was wrong | Who it affects | What to do |
|------|----------------|----------------|------------|
| _none yet..._ | | | |

<!-- Example entry:
| 2026-12-03 | `OBI_RSP_TIMEOUT` reported for slow but legal modules (timeout was too short) | modules that take more than 4000 cycles to answer | update, rerun `make check` |
-->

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
- **`tutorial`**: a practice repo with exercises for learning the kit. See
  [New to the kit?](#new-to-the-kit).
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
