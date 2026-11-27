# WPI180BF26-CORDIC

The CORDIC sine accelerator (`cordichw`) from ECE574 lab 2, as a standalone block in the
WPI180B flow layout.

- `rtl/cordichw/`: the accelerator (`cordichw`, `cordic_sine`, `cordichw_pkg`), an OBI subordinate
- `rtl/top.sv`: block top for synthesis and layout, wraps `cordichw` with the Croc OBI types
- `deps/croc/`: the Croc packages and headers synthesis needs (`croc_pkg`, `obi_pkg`, ...)
- `syn/`, `layout/`, `constraints/`, `chip/`, `stdcelllib/`, `make.lib`: Genus and Innovus flow

Synthesis: `cd syn && make syn`. Layout: `cd layout && make layout`.

## Checking the crossbar connection

```bash
git submodule add -b verif-only git@github.com:Secure-Embedded-Systems/croc_uvm.git verif
cd verif/user
make doctor
make check TOP=cordichw RTL=../../rtl/cordichw
```

This puts `cordichw` into the user domain of a reference Croc and checks every OBI
transfer to it, from the testbench and from the real core.
