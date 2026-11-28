# Practice: checking a module with the Croc OBI crossbar kit

This branch is a small practice repo. It holds the CORDIC sine accelerator (`cordichw`) from ECE 574 lab 2, laid out like a WPI180B block repo. You'll use it to learn the kit before you run it on your own module:

- add the kit as a submodule;
- check your environment;
- run the tests and read the results;
- break the module on purpose and see the kit catch it.

Everything runs on the class Linux server, over the VPN, with Xcelium loaded. It takes about 30 minutes.

```
rtl/cordichw/    the accelerator: cordichw.sv (OBI subordinate), cordic_sine.sv, cordichw_pkg.sv
rtl/top.sv       block top for synthesis and layout
deps/croc/       Croc packages that synthesis needs
practice/        four copies of cordichw, each with one bug (exercise 6)
syn/, layout/, constraints/, chip/, stdcelllib/, make.lib   Genus / Innovus flow
```

`cordichw` has four 32-bit registers. `0x0` holds the angle (read/write), `0x4` is control (write 1 to start), `0x8` is status (bit 0 `done`, bit 1 `busy`), and `0xC` holds the result (the sine). It always grants a request at once and answers one cycle later.

## 1. Clone this practice repo

```bash
cd ~
git clone -b tutorial --single-branch git@github.com:Secure-Embedded-Systems/croc_uvm.git cordic_practice
cd cordic_practice
ls
```

You should see `rtl/`, `practice/`, `syn/` and so on, and no `verif/` folder yet.

If the clone fails with `Permission denied (publickey)`, your SSH key isn't set up for GitHub on this server. Run `ssh-keygen -t ed25519`, add `~/.ssh/id_ed25519.pub` under GitHub → Settings → SSH and GPG keys, and test with `ssh -T git@github.com`.

## 2. Add the kit as a submodule

This is the same command you'll use in your own repo:

```bash
git submodule add -b verif-only git@github.com:Secure-Embedded-Systems/croc_uvm.git verif
git status
```

`git status` shows two new entries: `.gitmodules`, which records where the kit comes from, and `verif`, which pins the kit version. In your own repo you would commit them. Here it doesn't matter.

Look at what arrived:

```bash
ls verif verif/user
```

## 3. Check the environment

```bash
cd verif/user
make doctor
```

Every line under Tools and Simulator should be `ok`. The two `warn` lines under Design are expected here: they only say this folder isn't a whole Croc chip, which is why you pass `TOP` and `RTL` below. Read what it found: where `xrun` is, which UVM it uses (CDNS-1.2, which ships with Xcelium), and the result of a tiny UVM test. If it says `xrun` isn't found, load Xcelium the way the course says, and run it again.

**Question:** you never installed UVM. Where does it come from?

## 4. Run the check

```bash
make check TOP=cordichw RTL=../../rtl/cordichw
```

`TOP` is the name on the `module` line. `RTL` is the folder with the module's files, relative to `verif/user`. The first run compiles a whole Croc and takes a few minutes.

At the end you should see five `PASS` lines, then `-> cordichw is connected to the crossbar correctly`.

Now read the top of the output, before the PASS lines:

- `port 1 = UserCordichw served by i_cordichw (cordichw)`: the kit put your module on port 1 of the user demux. Port 0 is the error subordinate.
- `UserCordichw at user base + 0x0, 4096 bytes`: where it sits in the address map.
- `parameters set: ObiCfg=SbrObiCfg, ...`: how the kit filled in the module's type parameters.

**Questions:**

- Open `builds/cordichw/user.f`, the file list the kit compiles. Which files came from your `RTL` folder? (`summary.txt` only gives the count.)
- Open `builds/cordichw/design/rtl/user_domain.sv`. Find where `cordichw` is instantiated, and what its `obi_req_i` is connected to.
- `cordichw` only decodes `addr[3:2]`, so what does a read of `0x...FFC` return? (The kit reads the first and last word of every module.)

## 5. Look at a log

```bash
ls builds/cordichw/logs
less builds/cordichw/logs/obi_user_obi_user_test_1_xcelium.log
```

Search (`/`) for `UVM_INFO`. Near the end there's a report of every manager → subordinate path with read, write and error counts, then the UVM summary with `UVM_ERROR : 0`.

Try the other options:

```bash
make check TOP=cordichw RTL=../../rtl/cordichw SEED=7              # different random traffic
make obi   TOP=cordichw RTL=../../rtl/cordichw TEST=user_obi_burst_test
make soc   TOP=cordichw RTL=../../rtl/cordichw                     # only the SoC test
make summary TOP=cordichw RTL=../../rtl/cordichw                    # the setup summary again
make help                                                           # everything else
```

## 6. Find the bugs

Each folder in `practice/` is a copy of `rtl/cordichw/` with **one** bug in `cordichw.sv`. Run the kit on each folder, read the first error, and work out what is wrong before you diff it against the original.

```bash
make check TOP=cordichw RTL=../../practice/1_wrong_rid   NAME=bug1
make check TOP=cordichw RTL=../../practice/2_same_cycle  NAME=bug2
make check TOP=cordichw RTL=../../practice/3_lost_write  NAME=bug3
make check TOP=cordichw RTL=../../practice/4_unreset_reg NAME=bug4
```

`NAME` keeps each run in its own `builds/` folder, so they don't overwrite each other.

When you have a guess, check it:

```bash
diff ../../rtl/cordichw/cordichw.sv ../../practice/1_wrong_rid/cordichw.sv
```

<details> <summary>Hints and answers</summary>

1. **`1_wrong_rid`**: the error is `OBI_RID`. The response ID must be the `aid` of the request it answers. The crossbar adds manager bits to `aid` and uses them to send the answer back. This module always answers with `rid = 0`.
2. **`2_same_cycle`**: the error is `OBI_RSP_NO_REQ`. `rvalid` comes from `req` directly, so the response appears in the same cycle as the request. OBI needs it at least one cycle after `gnt`.
3. **`3_lost_write`**: the error is `OBI_RSP_TIMEOUT`, or an `OBI_RID` if another request reaches the module first (the next read's response is then taken as the answer to the write, so IDs stop lining up). Writes need a response too, but this module only raises `rvalid` for reads, so a manager that writes waits forever.
4. **`4_unreset_reg`**: the error is `OBI_RDATA_X`. The smoke test still passes, because it never reads the result before starting a computation; the other four tests do. `sine_q` has no reset value, so reading the result before the first computation returns X. Xcelium shows X; Verilator would quietly return a random value, which is why the class uses Xcelium.

</details>

## 7. Inject a fault without editing the RTL

The kit can also break a working module from the outside. That's how it tests itself:

```bash
make check TOP=cordichw RTL=../../rtl/cordichw PLUSARGS=+FAULT=nognt:UserCordichw
```

This holds `gnt` low on the module's port. You might expect a timeout first, but the first error is `OBI_RSP_NO_REQ`: `cordichw` raises `rvalid` for every `req`, granted or not, so it answers requests the bus never handed it. The `OBI_GNT_TIMEOUT` comes later. Other faults to try in place of `nognt`: `rid0`, `norvalid`, `extra`, `early`, `ghost`. For each, predict which error you'll get first. `rdata` (and `mgr_drop`) apply to the whole user domain, so they take no port name: use `PLUSARGS=+FAULT=rdata`. Only the four `obi` tests know these two faults, so the `soc` test still passes with them. Writing `+FAULT=rdata:UserCordichw` stops every run with `unknown +FAULT kind rdata` (the summary then shows an empty `first error:`).

To see every fault caught automatically, on the kit's own example:

```bash
make check TOP=obi_regs RTL=examples
make selftest TOP=obi_regs RTL=examples
```

The self test should report `8 caught, 0 missed`.

## 8. Fix one and confirm

Pick one of the practice folders, fix the bug in its `cordichw.sv`, and rerun its `make check`. It should pass. A passing module and a failing one differ only in the line you fixed, and the kit can tell them apart. That's the whole point.

## 9. Clean up

```bash
rm -rf builds       # every run's folder (a few hundred MB each); make clean TOP=... RTL=... [NAME=...] removes one
cd ~ && rm -rf cordic_practice
```

## Next: your own module

In your own repo, run the same three commands with your names:

```bash
git submodule add -b verif-only git@github.com:Secure-Embedded-Systems/croc_uvm.git verif
cd verif/user && make doctor
make check TOP=<your_module> RTL=../../rtl/<your_module_folder>
```

Then commit `.gitmodules` and `verif`. The full reference is `verif/README.md`. It covers what a pass means and what it doesn't, every error name, what goes in `RTL`, and how the testbench works.