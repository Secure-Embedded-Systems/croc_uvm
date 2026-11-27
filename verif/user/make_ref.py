#!/usr/bin/env python3
"""Maintainers: copy the parts of a Croc tree that the benches need into ref_croc/.

    ./make_ref.py <croc folder> [out folder, default: ref_croc]

ref_croc/ is the reference Croc that plug-in mode (make check TOP=... RTL=...) puts a
module into, so a student only needs their own RTL and not a Croc-based repo. It holds
every file croc_soc uses (found the same way setup.py finds them), the include folders,
the JTAG driver the full-SoC bench uses, and nothing else. Run it again after updating
Croc, then commit ref_croc/.
"""
import os
import shutil
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import setup as S   # noqa: E402

if len(sys.argv) < 2:
    sys.exit(__doc__)
src = os.path.abspath(sys.argv[1])
rtl = os.path.join(src, "rtl") if os.path.isdir(os.path.join(src, "rtl")) else src
out = os.path.abspath(sys.argv[2] if len(sys.argv) > 2 else os.path.join(S.HERE, "ref_croc"))
orl = os.path.join(out, "rtl")

idx = S.Index(rtl, S.DEFAULT_EXCLUDE, [])
files, _ = S.resolve(idx, ["croc_soc", "user_domain", "croc_domain", "dm"], [])
for pkg in ("cf_math_pkg", "obi_pkg", "dm"):
    if pkg in idx.choice and idx.choice[pkg] not in files:
        files.append(idx.choice[pkg])
keep = set(os.path.realpath(f) for f in files)
for name in ("croc_pkg.sv", "user_pkg.sv", "user_domain.sv"):
    keep.add(os.path.realpath(os.path.join(rtl, name)))
# files included by the kept files, and every include/ folder
for dp, dn, fns in os.walk(rtl):
    dn[:] = [d for d in dn if d.lower() not in S.SKIP_DIRS]
    if os.sep + "include" in dp + os.sep or dp.endswith(os.sep + "include"):
        for fn in fns:
            if fn.endswith((".svh", ".sv", ".vh")):
                keep.add(os.path.realpath(os.path.join(dp, fn)))
for dp, dn, fns in os.walk(rtl):     # the JTAG driver sits in riscv-dbg/tb/ (a tb folder)
    if "jtag_test_simple.sv" in fns:
        keep.add(os.path.realpath(os.path.join(dp, "jtag_test_simple.sv")))
changed = True
while changed:                       # `include "x" relative to the including file
    changed = False
    for f in list(keep):
        for inc in S.INCLUDE_RE.findall(S.read(f)):
            g = os.path.realpath(os.path.join(os.path.dirname(f), inc))
            if os.path.exists(g) and g not in keep:
                keep.add(g)
                changed = True

if os.path.exists(orl):
    shutil.rmtree(orl)
real_rtl = os.path.realpath(rtl)
n = 0
for f in sorted(keep):
    if not f.startswith(real_rtl + os.sep):
        continue
    rel = os.path.relpath(f, real_rtl)
    os.makedirs(os.path.join(orl, os.path.dirname(rel)), exist_ok=True)
    shutil.copy2(f, os.path.join(orl, rel))
    n += 1
for lic in ("LICENSE", "LICENSE.md", "README.md"):
    if os.path.exists(os.path.join(src, lic)):
        shutil.copy2(os.path.join(src, lic), os.path.join(out, lic))
with open(os.path.join(out, "ORIGIN.txt"), "w") as fh:
    fh.write("Copied by make_ref.py from %s (%d files). Unmodified Croc RTL; licenses as in the\n"
             "original files (Solderpad / Apache). Regenerate with ./make_ref.py <croc folder>.\n" % (src, n))
print("copied %d files to %s" % (n, orl))
