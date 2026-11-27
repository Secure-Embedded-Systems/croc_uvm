#!/usr/bin/env python3
"""Point the user-domain OBI benches at someone's Croc design.

    ./setup.py <repo-or-rtl-dir> [--name NAME] [--add-dir DIR]... [--flist FILE]
               [--exclude PATTERN]... [--define NAME[=VALUE]]...

<repo-or-rtl-dir> is a copy of a Croc-based chip: the folder that holds rtl/ (or rtl/
itself). Nothing in it is changed. The script writes builds/<NAME>/ next to this file:

    user.f                 every RTL file the benches need, in compile order
    user_cfg.svh           names of this design's address maps, ports and instances
    user_domain_inst.svh   user_domain instance for the user_obi bench
    croc_soc_inst.svh      croc_soc instance for the user_soc bench
    summary.txt            what was found (read this first)

Which files to compile: by default the script starts from croc_soc and follows every
module, package and interface it uses through the RTL folder, so a new module only has
to be instantiated in user_domain.sv to be picked up. --add-dir adds a folder whose
files are used but not found that way (for example a module only reached through a
macro). --flist uses your own file list instead of the search.

Works with Python 3.6 and later (the WPI server has 3.6).
"""
import argparse
import fnmatch
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))

# Folders never searched: other technologies, FPGA flows, test benches, netlists.
SKIP_DIRS = {"fpga", "xilinx", "ihp13", "gf22", "tsmc", "tsmc65", "sky130", "netlist",
             "test", "tests", "tb", "verif", "deprecated", ".git", ".bender", "build",
             "work", "xcelium.d", "obj_dir", "syn", "layout", "openroad", "yosys"}
# Files never compiled: pad rings and test benches.
DEFAULT_EXCLUDE = ["chip.sv", "croc_chip.sv", "tb_*.sv", "*_tb.sv", "*_tb_*.sv"]
SV_EXT = (".sv", ".v", ".svh")


def die(msg):
    sys.stderr.write("setup.py: error: " + msg + "\n")
    sys.exit(1)


def read(path):
    with open(path, errors="replace") as f:
        return f.read()


def ifdef_filter(text, defined):
    """Drop the branches of `ifdef/`ifndef/`elsif/`else that are inactive with the given
    macros defined (plus any `define seen on the way), so that units mentioned only in
    unused branches are not pulled into the file list."""
    out, stack = [], []          # stack of [active_now, taken_already, parent_active]
    active = True
    defined = set(defined)
    for line in text.split("\n"):
        m = re.match(r"\s*`(ifdef|ifndef|elsif|else|endif)\b\s*(\w*)", line)
        if m:
            kw, name = m.group(1), m.group(2)
            if kw in ("ifdef", "ifndef"):
                cond = (name in defined) == (kw == "ifdef")
                stack.append([active and cond, cond, active])
                active = active and cond
            elif kw == "elsif" and stack:
                top = stack[-1]
                cond = (not top[1]) and (name in defined)
                top[0] = top[2] and cond
                top[1] = top[1] or cond
                active = top[0]
            elif kw == "else" and stack:
                top = stack[-1]
                top[0] = top[2] and not top[1]
                top[1] = True
                active = top[0]
            elif kw == "endif" and stack:
                active = stack.pop()[2]
            out.append("")
            continue
        if active:
            dm = re.match(r"\s*`define\s+(\w+)", line)
            if dm:
                defined.add(dm.group(1))
            out.append(line)
        else:
            out.append("")
    return "\n".join(out)


def design_flist(root):
    """The design's own file list for simulation (one that lists croc_soc.sv), if any."""
    cands = []
    for dp, dn, fns in os.walk(root):
        dn[:] = [d for d in dn if d.lower() not in SKIP_DIRS and not d.startswith(".")
                 and d not in ("verif", "obi_check")]
        if dp.count(os.sep) - root.count(os.sep) > 2:
            dn[:] = []
        for fn in fns:
            # only simulation file lists (sim/, as in the ECE574 template): Croc's own
            # verilator/ and vsim/ lists carry tool-specific defines
            if fn.endswith((".flist", ".f")) and "sim" in os.path.relpath(dp, root).split(os.sep):
                f = os.path.join(dp, fn)
                try:
                    if "croc_soc.sv" in read(f):
                        cands.append(f)
                except OSError:
                    pass
    cands.sort(key=lambda f: (0 if "sim" in os.path.relpath(f, root) else 1, len(f)))
    return cands[0] if cands else None


def flist_defines(path):
    """+define+ entries of a file list, except VERILATOR (each simulator sets its own)."""
    out = []
    for tok in read(path).split():
        if tok.startswith("+define+"):
            for d in tok[len("+define+"):].split("+"):
                if d and not d.startswith("VERILATOR"):
                    out.append(d)
    return out


class _W:
    """Write a file only if its content changes (keeps simulator builds up to date)."""
    def __init__(self, path):
        self.path, self.buf = path, []
    def __enter__(self):
        return self
    def write(self, t):
        self.buf.append(t)
    def __exit__(self, *a):
        new = "".join(self.buf)
        if os.path.exists(self.path) and read(self.path) == new:
            return
        with open(self.path, "w") as f:
            f.write(new)


def strip_comments(text):
    """Remove // and /* */ comments (a // inside a block comment or the other way round
    is handled the way a compiler does it)."""
    out, i, n = [], 0, len(text)
    while i < n:
        c = text[i]
        if c == '"':
            j = i + 1
            while j < n and text[j] != '"' and text[j] != "\n":
                j += 2 if text[j] == "\\" else 1
            out.append(text[i:j + 1])
            i = j + 1
        elif text.startswith("//", i):
            j = text.find("\n", i)
            i = n if j < 0 else j
        elif text.startswith("/*", i):
            j = text.find("*/", i + 2)
            i = n if j < 0 else j + 2
            out.append(" ")
        else:
            out.append(c)
            i += 1
    return "".join(out)


# ---------------------------------------------------------------------------
# Index of every design unit under the RTL folder
# ---------------------------------------------------------------------------
UNIT_RE = re.compile(r"^\s*(module|package|interface)\s+(?:automatic\s+|static\s+)?(\w+)", re.M)
IDENT_RE = re.compile(r"\b([A-Za-z_]\w*)\b")
PKG_REF_RE = re.compile(r"\b([A-Za-z_]\w*)\s*::")
INCLUDE_RE = re.compile(r'`include\s+"([^"]+)"')
KEYWORDS = set("""module endmodule package endpackage interface endinterface input output inout
logic wire reg bit int integer unsigned signed parameter localparam typedef struct enum packed
assign always always_ff always_comb always_latch initial begin end if else for generate endgenerate
genvar case endcase default function endfunction task endtask return import automatic static
posedge negedge or and not type string real modport clocking endclocking""".split())


def walk_sources(root, excludes):
    for dirpath, dirnames, filenames in os.walk(root, followlinks=True):
        dirnames[:] = sorted(d for d in dirnames if d.lower() not in SKIP_DIRS and not d.startswith("."))
        for fn in sorted(filenames):
            if not fn.endswith(SV_EXT):
                continue
            if any(fnmatch.fnmatch(fn, p) for p in excludes):
                continue
            yield os.path.join(dirpath, fn)


def path_rank(path, rtl, unit=None):
    """Lower is preferred when two files define the same unit: a file named after the
    unit first, then the shallowest path, then generic technology cells."""
    rel = os.path.relpath(path, rtl)
    if unit is not None:
        named = 0 if os.path.splitext(os.path.basename(path))[0] == unit else 1
        return (named,) + path_rank(path, rtl)
    depth = rel.count(os.sep)
    generic = 0 if "tech_cells_generic" in rel else 1
    return (generic, depth, rel)


class Index:
    def __init__(self, rtl, excludes, extra_dirs, search_only=(), defines=()):
        self.rtl = rtl
        self.defs = {}        # unit name -> [files]
        self.kind = {}        # unit name -> module/package/interface
        self.text = {}        # file -> comment-free text
        self.headers = set()  # folders with .svh files (include paths)
        self.hdr_text = {}    # header path -> comment-free text
        roots = [rtl] + list(extra_dirs) + list(search_only)
        for r in roots:
            files_r = [r] if os.path.isfile(r) else walk_sources(r, excludes)
            for f in files_r:
                if f.endswith(".svh"):
                    self.headers.add(os.path.dirname(f))
                    self.hdr_text[f] = strip_comments(read(f))
                    continue
                t = ifdef_filter(strip_comments(read(f)), [d.split("=")[0] for d in defines])
                self.text[f] = t
                for kind, name in UNIT_RE.findall(t):
                    self.defs.setdefault(name, []).append(f)
                    self.kind[name] = kind
                if INCLUDE_RE.search(t):
                    pass
        self.dups = {}
        self.choice = {}
        for name, files in self.defs.items():
            files = sorted(set(files), key=lambda p: path_rank(p, rtl, name))
            self.choice[name] = files[0]
            if len(files) > 1:
                self.dups[name] = files

    def uses(self, f):
        """Units referenced by file f (by name) that the index knows."""
        t = self.text.get(f, "")
        # macros from included headers can refer to packages (e.g. apb_pkg::prot_t)
        for inc in INCLUDE_RE.findall(read(f)) if os.path.exists(f) else []:
            for h, ht in self.hdr_text.items():
                if h.endswith(os.sep + inc) or os.path.basename(h) == os.path.basename(inc):
                    t = t + "\n" + ht
        own = set(n for _, n in UNIT_RE.findall(t))
        found = set()
        for m in IDENT_RE.finditer(t):
            n = m.group(1)
            if n in self.choice and n not in own and n not in KEYWORDS:
                found.add(n)
        return found


def resolve(index, tops, extra_files):
    """Files needed for the given top units, packages before everything else."""
    need_units = set()
    todo = list(tops)
    files = []
    while todo:
        u = todo.pop()
        if u in need_units or u not in index.choice:
            continue
        need_units.add(u)
        f = index.choice[u]
        if f not in files:
            files.append(f)
        todo.extend(sorted(index.uses(f)))
    for f in extra_files:
        if f not in files:
            files.append(f)
            todo.extend(sorted(index.uses(f)))
    while todo:   # dependencies of the extra files
        u = todo.pop()
        if u in need_units or u not in index.choice:
            continue
        need_units.add(u)
        f = index.choice[u]
        if f not in files:
            files.append(f)
        todo.extend(sorted(index.uses(f)))

    def kind_of(f):
        kinds = [index.kind[n] for n in (n for _, n in UNIT_RE.findall(index.text.get(f, "")))]
        if kinds and all(k == "package" for k in kinds):
            return 0
        if kinds and all(k == "interface" for k in kinds):
            return 1
        return 2

    pkgs = [f for f in files if kind_of(f) == 0]
    # order packages so each comes after the packages it refers to
    pkg_names = {f: set(n for _, n in UNIT_RE.findall(index.text[f])) for f in pkgs}
    deps = {}
    for f in pkgs:
        refs = set(PKG_REF_RE.findall(index.text[f])) | set(re.findall(r"\bimport\s+(\w+)\s*::", index.text[f]))
        deps[f] = set(g for g in pkgs if g != f and refs & pkg_names[g])
    ordered = []
    seen = set()

    def visit(f, stack):
        if f in seen:
            return
        if f in stack:
            return  # cycle: keep going, the compiler will say if it matters
        stack.add(f)
        for g in sorted(deps[f]):
            visit(g, stack)
        seen.add(f)
        ordered.append(f)

    for f in sorted(pkgs, key=lambda p: path_rank(p, index.rtl)):
        visit(f, set())
    intfs = [f for f in files if kind_of(f) == 1]
    rest = [f for f in files if kind_of(f) == 2]
    rest.sort(key=lambda p: path_rank(p, index.rtl))
    return ordered + intfs + rest, need_units


# ---------------------------------------------------------------------------
# Reading the user's own file list (--flist)
# ---------------------------------------------------------------------------
def read_flist(path, excludes, out_files, out_inc, out_def, notes, depth=0):
    base = os.path.dirname(os.path.abspath(path))
    toks = []
    for line in read(path).splitlines():
        line = line.split("//")[0].strip()
        if line.startswith("#"):
            continue
        toks.extend(line.split())
    i = 0
    while i < len(toks):
        t = toks[i]
        if t in ("-f", "-F") and i + 1 < len(toks):
            read_flist(os.path.join(base, toks[i + 1]), excludes, out_files, out_inc, out_def, notes, depth + 1)
            i += 2
            continue
        if t.startswith("+incdir+"):
            for d in t[len("+incdir+"):].split("+"):
                if d:
                    out_inc.append(os.path.normpath(os.path.join(base, d)))
        elif t.startswith("+define+"):
            for d in t[len("+define+"):].split("+"):
                if d and not d.startswith("VERILATOR"):
                    out_def.append(d)
                elif d:
                    notes.append("dropped +define+%s from your file list (each simulator sets it itself)" % d)
        elif t.startswith("-") or t.startswith("+"):
            notes.append("ignored option %s from your file list" % t)
        else:
            f = os.path.normpath(os.path.join(base, t))
            if any(fnmatch.fnmatch(os.path.basename(f), p) for p in excludes):
                notes.append("left out %s (pad ring / test bench)" % os.path.relpath(f, base))
            elif not os.path.exists(f):
                notes.append("file in your list does not exist: %s" % f)
            elif f not in out_files:
                out_files.append(f)
        i += 1


# ---------------------------------------------------------------------------
# Ports and instances
# ---------------------------------------------------------------------------
def module_header(text, name):
    m = re.search(r"\bmodule\s+%s\b" % re.escape(name), text)
    if not m:
        return None, None
    s = text[m.end():]
    s = re.sub(r"\bimport\s+[\w:*,\s]+;", " ", s)   # module X import a::*; #(...)
    # parameter block
    params = ""
    s = s.lstrip()
    if s.startswith("#"):
        k = s.index("(")
        lvl, j = 0, k
        while j < len(s):
            if s[j] == "(":
                lvl += 1
            elif s[j] == ")":
                lvl -= 1
                if lvl == 0:
                    break
            j += 1
        params = s[k + 1:j]
        s = s[j + 1:]
    k = s.index("(")
    lvl, j = 0, k
    while j < len(s):
        if s[j] == "(":
            lvl += 1
        elif s[j] == ")":
            lvl -= 1
            if lvl == 0:
                break
        j += 1
    return params, s[k + 1:j]


def split_top(s, sep=","):
    out, lvl, cur = [], 0, ""
    for ch in s:
        if ch in "([{":
            lvl += 1
        elif ch in ")]}":
            lvl -= 1
        if ch == sep and lvl == 0:
            out.append(cur)
            cur = ""
        else:
            cur += ch
    if cur.strip():
        out.append(cur)
    return out


def parse_ports(text, name):
    _, ports = module_header(text, name)
    if ports is None:
        return None
    res = []
    direction = None
    for item in split_top(ports):
        item = item.strip()
        m = re.match(r"(input|output|inout)\b", item)
        if m:
            direction = m.group(1)
        item = re.sub(r"\[[^\]]*\]", " ", item)          # drop dimensions
        ids = re.findall(r"[A-Za-z_]\w*", item)
        if not ids or direction is None:
            continue
        res.append((direction, ids[-1]))
    return res


def instance_block(text, module):
    """(instance name, parameter text, connection text) of the first instance."""
    for m in re.finditer(r"\b%s\b\s*" % re.escape(module), text):
        s = text[m.end():]
        params = ""
        if s.startswith("#"):
            k = s.index("(")
            lvl, j = 0, k
            while j < len(s):
                if s[j] == "(":
                    lvl += 1
                elif s[j] == ")":
                    lvl -= 1
                    if lvl == 0:
                        break
                j += 1
            params = s[k + 1:j]
            s = s[j + 1:]
        mm = re.match(r"\s*(\w+)\s*\(", s)
        if not mm:
            continue
        s = s[mm.end():]
        lvl, j = 1, 0
        while j < len(s) and lvl:
            if s[j] == "(":
                lvl += 1
            elif s[j] == ")":
                lvl -= 1
            j += 1
        return mm.group(1), params, s[:j - 1]
    return None, None, None


def named_arg(block, port):
    if block is None:
        return None
    m = re.search(r"\.%s\s*\(" % re.escape(port), block)
    if not m:
        return None
    s = block[m.end():]
    lvl, j = 1, 0
    while j < len(s) and lvl:
        if s[j] == "(":
            lvl += 1
        elif s[j] == ")":
            lvl -= 1
        j += 1
    return s[:j - 1].strip()


def enum_names(pkg_text, idx_names):
    """{value: name} for the enum in pkg_text that contains the given names."""
    for m in re.finditer(r"typedef\s+enum\b[^{]*\{([^}]*)\}\s*(\w+)\s*;", pkg_text):
        body = m.group(1)
        if not any(re.search(r"\b%s\b" % re.escape(n), body) for n in idx_names):
            continue
        res, val = {}, -1
        for ent in body.split(","):
            ent = ent.strip()
            if not ent:
                continue
            mm = re.match(r"(\w+)\s*(?:=\s*(.+))?$", ent, re.S)
            if not mm:
                continue
            if mm.group(2) is not None:
                try:
                    val = int(mm.group(2).strip(), 0)
                except ValueError:
                    val = None
            else:
                val = None if val is None else val + 1
            if val is not None:
                res[val] = mm.group(1)
        return m.group(2), res
    return None, {}


# ---------------------------------------------------------------------------
def find_design():
    """The Croc design this kit sits in: the folder above it (an obi_check/ folder in a
    chip repo), two above (verif/user in the croc_uvm repo), or a sub-folder of the one
    above (repos with the chip in a sub-folder). None if there is none or several."""
    up = os.path.abspath(os.path.join(HERE, ".."))
    for d in (up, os.path.abspath(os.path.join(HERE, "..", ".."))):
        if os.path.exists(os.path.join(d, "rtl", "croc_pkg.sv")):
            return d
    subs = [os.path.join(up, e) for e in sorted(os.listdir(up))
            if os.path.exists(os.path.join(up, e, "rtl", "croc_pkg.sv"))]
    return subs[0] if len(subs) == 1 else None


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("design", nargs="?", help="folder of the Croc-based design (the one holding rtl/); "
                    "with --top: the base Croc to put the module(s) into (default: this repo's rtl/)")
    ap.add_argument("--top", action="append", default=[],
                    help="plug-in mode: top module of a design to put into the user domain "
                         "(repeat for several; NAME=0x2000 sets its address range size)")
    ap.add_argument("--module", action="append", default=[],
                    help="plug-in mode: file or folder with the module's RTL (repeatable)")
    ap.add_argument("--size", default="0x1000", help="plug-in mode: address range per module (default 4 KiB)")
    ap.add_argument("--no-design-defines", action="store_true",
                    help="do not take the +define+s of the design's own file list (sim/*.flist)")
    ap.add_argument("--no-default-skips", action="store_true",
                    help="also send traffic to modules that are skipped by default (QSPI memory windows)")
    ap.add_argument("--find-design", action="store_true",
                    help="print the Croc design this kit sits in, and exit")
    ap.add_argument("--name", help="name for this setup (default: folder name)")
    ap.add_argument("--add-dir", action="append", default=[], help="extra folder with RTL to search")
    ap.add_argument("--flist", help="use this file list instead of searching the RTL")
    ap.add_argument("--exclude", action="append", default=[], help="file name pattern to leave out")
    ap.add_argument("--define", action="append", default=[], help="extra +define+ for every compile")
    a = ap.parse_args()
    if a.find_design:
        d = find_design()
        if d:
            print(d)
        sys.exit(0 if d else 1)

    plugin_notes = []
    if a.top:
        import plugin
        # base Croc: the reference copy shipped with the kit (works whatever the student's
        # repo looks like); "repo" = the Croc of the chip repo the kit sits in
        ref = os.path.join(HERE, "ref_croc")
        if a.design == "repo":
            base = find_design()
        else:
            base = a.design or (ref if os.path.exists(os.path.join(ref, "rtl", "croc_pkg.sv")) else find_design())
        if not base:
            die("no base Croc found: give one as the first argument")
        base = os.path.abspath(base)
        base_rtl = os.path.join(base, "rtl") if os.path.exists(os.path.join(base, "rtl", "croc_pkg.sv")) else base
        if not os.path.exists(os.path.join(base_rtl, "croc_pkg.sv")):
            die("no Croc at %s: give the base Croc folder as the first argument" % base)
        mods = []
        for m in a.module:
            m = os.path.abspath(os.path.expanduser(m))
            if not os.path.exists(m):
                die("--module %s does not exist" % m)
            if m.endswith((".f", ".flist")):          # a file list of the module's RTL
                fl, fi, fd = [], [], []
                read_flist(m, DEFAULT_EXCLUDE + a.exclude, fl, fi, fd, plugin_notes)
                mods += fl
                a._mod_incs = getattr(a, "_mod_incs", []) + fi
                a.define += [d for d in fd if d not in a.define]
            else:
                mods.append(m)
        name0 = a.name or "_".join(t.partition("=")[0] for t in a.top)
        name0 = re.sub(r"[^\w.-]", "_", name0)
        ddir = os.path.join(HERE, "builds", name0, "design")
        a._base_root = os.path.dirname(base_rtl) if os.path.basename(base_rtl) == "rtl" else base_rtl
        bidx = Index(base_rtl, DEFAULT_EXCLUDE + a.exclude, [], mods)
        plugin_notes, _ = plugin.generate(base_rtl, a.top, bidx, read, strip_comments, module_header,
                                          split_top, parse_ports, ddir, size=int(a.size, 0))
        a.design = ddir
        a.name = name0
        a.add_dir = a.add_dir
        a._search = mods
    else:
        if not a.design:
            a.design = find_design()
        if not a.design:
            die("no Croc design found around this folder: give the design folder (or use --top)")
        a._search = []
    design = os.path.abspath(a.design)
    if os.path.exists(os.path.join(design, "rtl", "croc_pkg.sv")):
        rtl = os.path.join(design, "rtl")
    elif os.path.exists(os.path.join(design, "croc_pkg.sv")):
        rtl = design
    else:
        cands = [os.path.dirname(f) for f in walk_sources(design, []) if os.path.basename(f) == "croc_pkg.sv"]
        if not cands:
            die("no croc_pkg.sv under %s; point me at the folder that holds rtl/" % design)
        rtl = sorted(cands, key=len)[0]
    name = a.name or os.path.basename(design.rstrip("/"))
    name = re.sub(r"[^\w.-]", "_", name)
    out = os.path.join(HERE, "builds", name)
    os.makedirs(out, exist_ok=True)
    excludes = DEFAULT_EXCLUDE + a.exclude
    extra_dirs = [os.path.abspath(d) for d in a.add_dir]
    for d in extra_dirs:
        if not os.path.isdir(d):
            die("--add-dir %s is not a folder" % d)
    notes = []

    # the design's own defines (e.g. SYNTHESIS=1 in the ECE574 template's sim/chip.flist):
    # they decide which code is compiled, so use them too
    droot = getattr(a, "_base_root", None) or (os.path.dirname(rtl) if os.path.basename(rtl) == "rtl" else rtl)
    dfl = None if (a.no_design_defines or a.flist) else design_flist(droot)
    ddefs = flist_defines(dfl) if dfl else []
    for d in ddefs:
        if d not in a.define:
            a.define.append(d)
    if dfl:
        notes.append("using the defines of %s: %s" % (dfl, " ".join(ddefs) or "(none)"))
    idx = Index(rtl, excludes, extra_dirs, a._search, a.define)
    for need in ("croc_pkg", "user_pkg", "croc_soc", "croc_domain", "user_domain"):
        if need not in idx.choice:
            die("could not find '%s' under %s" % (need, rtl))
    jtag_tb = None
    for dp, _, fns in os.walk(rtl, followlinks=True):
        if "jtag_test_simple.sv" in fns:
            jtag_tb = os.path.join(dp, "jtag_test_simple.sv")
            break

    # ---------------- file list ----------------
    files, incs, defs = [], [], list(a.define)
    if a.flist:
        read_flist(a.flist, excludes, files, incs, defs, notes)
        extra = [f for d in extra_dirs for f in walk_sources(d, excludes) if not f.endswith(".svh")]
        for f in extra:
            if f not in files:
                files.append(f)
        used = set()
        how = "your file list %s" % os.path.abspath(a.flist)
    else:
        extra = [f for d in extra_dirs for f in walk_sources(d, excludes) if not f.endswith(".svh")]
        files, used = resolve(idx, ["croc_soc", "user_domain", "croc_domain", "dm"], extra)
        how = "search from croc_soc through %s" % rtl
        # Packages are sometimes only used through `include'd macros or ::; make sure the
        # basic ones are there.
        for pkg in ("cf_math_pkg", "obi_pkg", "dm"):
            if pkg in idx.choice and idx.choice[pkg] not in files:
                files.insert(0, idx.choice[pkg])
        # include paths: for every `include in a used file, the folder it resolves from
        allf = [os.path.join(dp, fn) for r in [rtl] + [d for d in a._search if os.path.isdir(d)]
                for dp, dn, fns in os.walk(r, followlinks=True) for fn in fns if fn.endswith(SV_EXT)]
        incs += getattr(a, "_mod_incs", [])
        seen_inc = set()
        for f in files:
            for inc in INCLUDE_RE.findall(read(f)):
                if inc in seen_inc:
                    continue
                seen_inc.add(inc)
                hits = [x for x in allf if x.endswith(os.sep + inc)]
                hits.sort(key=lambda p: path_rank(p, rtl))
                if os.path.exists(os.path.join(os.path.dirname(f), inc)):
                    incs.append(os.path.dirname(f))   # relative to the including file
                    seen_inc.discard(inc)
                    continue
                if hits:
                    incs.append(hits[0][:-len(inc) - 1])
                elif inc not in ("uvm_macros.svh",):
                    notes.append("`include \"%s\" (in %s) not found under the RTL folder (fine if it sits in an unused `ifdef)" %
                                 (inc, os.path.relpath(f, rtl)))
        # include dirs: also every folder called include
        for dp, dn, _ in os.walk(rtl, followlinks=True):
            dn[:] = [x for x in dn if x.lower() not in SKIP_DIRS]
            if os.path.basename(dp) == "include":
                incs.append(dp)
        for u, fs in sorted(idx.dups.items()):
            if u in used:
                notes.append("'%s' is defined in %d files; using %s" %
                             (u, len(fs), os.path.relpath(idx.choice[u], rtl)))
    incs = list(dict.fromkeys(os.path.normpath(i) for i in incs))

    # Xcelium 22.09 rejects $bits(<port>.a.aid) in a declaration (*E,NOTDOT); stock Croc's
    # soc_ctrl_regs.sv has one. Compile a copy with the same width written as a constant.
    pdir = os.path.join(out, "patched")
    for i, f in enumerate(files):
        if os.path.basename(f) == "soc_ctrl_regs.sv":
            t = read(f)
            t2 = t.replace("$bits(obi_req_i.a.aid)", "croc_pkg::SbrObiCfg.IdWidth")
            if t2 != t:
                os.makedirs(pdir, exist_ok=True)
                with _W(os.path.join(pdir, "soc_ctrl_regs.sv")) as fh:
                    fh.write("// Copy of %s with $bits(obi_req_i.a.aid) written as\n"
                             "// croc_pkg::SbrObiCfg.IdWidth (same width) for Xcelium 22.09.\n" % f + t2)
                files[i] = os.path.join(pdir, "soc_ctrl_regs.sv")
                notes.append("compiling a copy of soc_ctrl_regs.sv with one width written as a constant "
                             "(Xcelium 22.09 *E,NOTDOT); same hardware")

    # ---------------- design facts ----------------
    t_croc_pkg = idx.text[idx.choice["croc_pkg"]]
    t_user_pkg = idx.text[idx.choice["user_pkg"]]
    t_domain = idx.text[idx.choice["croc_domain"]]
    t_user = idx.text[idx.choice["user_domain"]]
    t_soc = idx.text[idx.choice["croc_soc"]]
    v2 = "CrocAddrMap" in t_croc_pkg

    xbar_inst, xbar_par, xbar_conn = instance_block(t_domain, "obi_xbar")
    if not xbar_inst:
        die("no obi_xbar instance in croc_domain.sv")
    xbar_map = named_arg(xbar_par, "NumAddrRules")
    xbar_map = named_arg(xbar_conn, "addr_map_i")
    xbar_nmgr = named_arg(xbar_par, "NumSbrPorts")
    xbar_nsbr = named_arg(xbar_par, "NumMgrPorts")
    xbar_ntr = named_arg(xbar_par, "NumMaxTrans") or "2"
    xbar_conn_p = named_arg(xbar_par, "Connectivity") or "'1"
    xbar_rules = named_arg(xbar_par, "NumAddrRules")

    def demux_of(text, label):
        """(instance, NumMgrPorts expr, mgr_ports_req_o signal, rsp signal) of a demux."""
        res = []
        for m in re.finditer(r"\bobi_demux\b", text):
            inst, par, conn = instance_block(text[m.start():], "obi_demux")
            if not inst:
                continue
            res.append((inst, named_arg(par, "NumMgrPorts"), named_arg(conn, "mgr_ports_req_o"),
                        named_arg(conn, "mgr_ports_rsp_i"), named_arg(conn, "sbr_port_req_i"),
                        named_arg(conn, "sbr_port_select_i")))
        return res

    per_demux = demux_of(t_domain, "periph")
    usr_demux = demux_of(t_user, "user")
    if not per_demux:
        die("no obi_demux in croc_domain.sv (peripheral demux)")
    per = per_demux[0]
    usr = None
    for d in usr_demux:
        if d[4] and "user_sbr_obi_req_i" in d[4]:
            usr = d
    if usr is None and usr_demux:
        usr = usr_demux[0]

    # address maps
    def map_from_addr_decode(text, sel):
        for m in re.finditer(r"\baddr_decode\b", text):
            inst, par, conn = instance_block(text[m.start():], "addr_decode")
            if inst and (sel is None or (named_arg(conn, "idx_o") or "") == sel):
                return named_arg(conn, "addr_map_i"), named_arg(conn, "default_idx_i")
        return None, None

    per_map, per_def = map_from_addr_decode(t_domain, per[5])
    usr_map, usr_def = (None, None)
    if usr:
        usr_map, usr_def = map_from_addr_decode(t_user, usr[5])
    if not per_map:
        per_map = "PeriphAddrMap" if v2 else "periph_addr_map"
    rule_type_maps = re.findall(r"addr_map_rule_t\s*\[[^\]]*\]\s*(\w+)\s*=", t_user_pkg)
    if not usr_map and rule_type_maps:
        usr_map = rule_type_maps[0]

    def qualify(expr, pkg, pkg_text):
        if expr is None:
            return None
        def q(m):
            n = m.group(0)
            if re.search(r"\b(localparam|parameter)\b[^;]*\b%s\b\s*=" % re.escape(n), pkg_text) or \
               re.search(r"\b%s\s*=\s*\d" % re.escape(n), pkg_text) and n in pkg_text:
                return "%s::%s" % (pkg, n)
            return n
        if "::" in expr:
            return expr
        return re.sub(r"\b[A-Za-z_]\w*\b", q, expr)

    xbar_map_q = qualify(xbar_map, "croc_pkg", t_croc_pkg)
    xbar_nmgr_q = qualify(xbar_nmgr, "croc_pkg", t_croc_pkg)
    xbar_nsbr_q = qualify(xbar_nsbr, "croc_pkg", t_croc_pkg)
    xbar_rules_q = qualify(xbar_rules, "croc_pkg", t_croc_pkg)
    xbar_conn_q = qualify(xbar_conn_p, "croc_pkg", t_croc_pkg)
    per_map_q = qualify(per_map, "croc_pkg", t_croc_pkg)
    per_n_q = qualify(per[1], "croc_pkg", t_croc_pkg)
    usr_map_q = qualify(usr_map, "user_pkg", t_user_pkg) if usr_map else None
    usr_n_q = qualify(usr[1], "user_pkg", t_user_pkg) if usr else None

    # port names of the user demux, from the enum the address rules use
    usr_names = {}
    if usr_map:
        m = re.search(r"\b%s\b\s*=\s*'\{(.*?)\};" % re.escape(usr_map), t_user_pkg, re.S)
        idx_names = re.findall(r"idx\s*:\s*(\w+)", m.group(1)) if m else []
        _, usr_names = enum_names(t_user_pkg, idx_names)

    # Static wiring check: every port of the user demux that has an address rule must
    # be driven by something, or any access to its range hangs the bus.
    lint, look = [], []
    if usr and usr_map:
        m = re.search(r"\b%s\b\s*=\s*'\{(.*?)\};" % re.escape(usr_map), t_user_pkg, re.S)
        for nm in (re.findall(r"idx\s*:\s*(\w+)", m.group(1)) if m else []):
            pat = r"\b%s\s*\[\s*(?:user_pkg::)?%s\s*\]" % (re.escape(usr[3] or ""), re.escape(nm))
            hits = list(re.finditer(pat, t_user))
            if re.match(r"^\d+$", nm):
                lint.append("an address rule in user_pkg uses idx %s, which is not a named port: "
                            "check it is below the number of demux ports" % nm)
                continue
            if not hits:
                lint.append("%s has an address rule in user_pkg, but nothing in user_domain.sv drives "
                            "%s[%s]: every access to it will hang (no gnt)" % (nm, usr[3], nm))
                continue
            for h in hits:
                mm = re.match(r"\s*=\s*(\w+)\s*;", t_user[h.end():])
                if mm:
                    sig = mm.group(1)
                    if len(re.findall(r"\b%s\b" % re.escape(sig), t_user)) < 3:
                        lint.append("%s: %s[%s] is assigned from %s, but %s is not connected to any module" %
                                    (nm, usr[3], nm, sig, sig))

    # Which instance serves each user port: follow the request and the response of the
    # port through simple assigns to the instance they are connected to.
    port_map = []
    if usr and usr_map:
        stmts = t_user.split(";")

        def alias(sig_expr):
            """signals assigned from / to sig_expr (assign X = sig_expr; or assign sig_expr = X;)"""
            out = []
            e = re.escape(sig_expr).replace("\\ ", "\\s*")
            for st in stmts:
                m1 = re.match(r"\s*assign\s+(\w+)\s*=\s*%s(?:\.[\w.]+)?\s*$" % e, st)
                m2 = re.match(r"\s*assign\s+%s(?:\.[\w.]+)?\s*=\s*(\w+)\s*$" % e, st)
                if m1: out.append(m1.group(1))
                if m2: out.append(m2.group(1))
            return out

        def inst_with(sig):
            for st in stmts:
                if re.search(r"\.\w+\s*\(\s*%s(?:\.[\w.]+)?\s*\)" % re.escape(sig).replace("\\[", "\\s*\\[\\s*").replace("\\]", "\\s*\\]"), st):
                    m = re.search(r"\b(\w+)\s*\(\s*\.", st)
                    mod = re.match(r"\s*(\w+)", st)
                    if m and mod:
                        return "%s (%s)" % (m.group(1), mod.group(1))
            return None

        names = dict(usr_names)
        for v, nm in sorted(names.items()):
            req_e = "%s[%s]" % (usr[2], nm)
            rsp_e = "%s[%s]" % (usr[3], nm)
            ri = inst_with(req_e) or next((inst_with(a) for a in alias(req_e) if inst_with(a)), None)
            si = inst_with(rsp_e) or next((inst_with(a) for a in alias(rsp_e) if inst_with(a)), None)
            port_map.append((v, nm, ri, si))
            if ri is None and si is None:
                continue   # reported above if the port has a rule
            if ri != si and si is not None:
                lint.append("%s: requests go to %s but responses come from %s" % (nm, ri, si))
            else:
                # does any word of the port name (UserFlashReg -> flash, reg) appear in the
                # instance or module name?
                words = [w.lower() for w in re.findall(r"[A-Z]+(?![a-z])|[A-Z]?[a-z]+|\d+", re.sub(r"^User", "", nm))]
                words = [w for w in words if len(w) > 2 and w not in ("error", "err")]
                inst_l = re.sub(r"[^a-z0-9]", "", ri.lower())
                if words and not any(w in inst_l for w in words):
                    look.append("%s is served by %s: is that the right module? (no part of the names match)" % (nm, ri))
        dflt = usr_def if usr_def not in (None, "'0", "0") else "0"
        try:
            dnm = names.get(int(dflt, 0))
        except ValueError:
            dnm = dflt.split("::")[-1] if dflt.split("::")[-1] in names.values() else None
        if dnm:
            for v, nm, ri, si in port_map:
                if nm == dnm and si is None:
                    lint.append("%s (the error port for unmapped user addresses) has no response: every access "
                                "to an unmapped user address will hang" % nm)

    # Defaults for known modules: memory windows of the ECE574 template's QSPI controller
    # hold gnt low until software has written its registers, so no traffic goes there by
    # default (+USER_SKIP_PORTS); they also answer slowly (+OBI_TIMEOUT).
    default_skip = [nm for v, nm, ri, si in port_map if ri and "qspi" in ri.lower() and "mem" in nm.lower()]
    default_pa = []
    if any(ri and "qspi" in ri.lower() for v, nm, ri, si in port_map):
        default_pa.append("+OBI_TIMEOUT=20000")
    if default_skip and not a.no_default_skips:
        default_pa.append("+USER_SKIP_PORTS=" + ",".join(default_skip))
        notes.append("no traffic to %s by default: QSPI memory windows wait for software to set up the "
                     "controller (setup.py --no-default-skips to include them)" % ", ".join(default_skip))

    # croc_soc: instance names
    soc_dom_inst, _, _ = instance_block(t_soc, "croc_domain")
    soc_usr_inst, _, _ = instance_block(t_soc, "user_domain")
    soc_ports = parse_ports(t_soc, "croc_soc")
    usr_ports = parse_ports(t_user, "user_domain")
    if soc_ports is None or usr_ports is None:
        die("could not read the port lists of croc_soc / user_domain")
    soc_ctrl_inst, _, _ = instance_block(t_domain, "soc_ctrl_reg_top")
    if not soc_ctrl_inst:
        soc_ctrl_inst, _, _ = instance_block(t_domain, "soc_ctrl_regs")

    # ---------------- user.f ----------------
    with _W(os.path.join(out, "user.f")) as f:
        f.write("// Generated by verif/user/setup.py from %s (%s). Do not edit; rerun setup.py.\n" % (rtl, how))
        for d in defs:
            f.write("+define+%s\n" % d)
        for d in incs:
            f.write("+incdir+%s\n" % d)
        for x in files:
            f.write(x + "\n")

    # ---------------- user_cfg.svh ----------------
    U = []
    U.append("// Generated by verif/user/setup.py for %s. Do not edit; rerun setup.py." % name)
    U.append("`ifndef USER_CFG_SVH")
    U.append("`define USER_CFG_SVH")
    U.append('`define USER_DESIGN_NAME "%s"' % name)
    if v2:
        U.append("`define CROC_V2")
    U.append("// main crossbar (croc_domain.%s)" % xbar_inst)
    U.append("`define CROC_XBAR_INST %s" % xbar_inst)
    U.append("`define CROC_XBAR_MAP %s" % xbar_map_q)
    U.append("`define CROC_XBAR_NUM_RULES %s" % (xbar_rules_q or "$size(%s)" % xbar_map_q))
    U.append("`define CROC_XBAR_NUM_MGR %s" % xbar_nmgr_q)
    U.append("`define CROC_XBAR_NUM_SBR %s" % xbar_nsbr_q)
    U.append("`define CROC_XBAR_MAX_TRANS %s" % xbar_ntr)
    U.append("`define CROC_XBAR_CONN %s" % xbar_conn_q)
    U.append("// peripheral demux (croc_domain.%s)" % per[0])
    U.append("`define CROC_PERIPH_MAP %s" % per_map_q)
    U.append("`define CROC_PERIPH_NUM %s" % per_n_q)
    U.append("`define CROC_PERIPH_REQ %s" % per[2])
    U.append("`define CROC_PERIPH_RSP %s" % per[3])
    if usr:
        U.append("// user demux (user_domain.%s)" % usr[0])
        U.append("`define USER_DEMUX")
        U.append("`define USER_MAP %s" % usr_map_q)
        U.append("`define USER_NUM %s" % usr_n_q)
        U.append("`define USER_REQ %s" % usr[2])
        U.append("`define USER_RSP %s" % usr[3])
        U.append("`define USER_DEFAULT_IDX %s" % (qualify(usr_def, "user_pkg", t_user_pkg)
                                                 if usr_def not in (None, "'0", "0") else "0"))
    U.append("`define SOC_CROC_INST %s" % soc_dom_inst)
    U.append("`define SOC_USER_INST %s" % soc_usr_inst)
    if soc_ctrl_inst:
        U.append("`define SOC_CTRL_INST %s" % soc_ctrl_inst)
    U.append("function automatic string user_port_name(int k);")
    U.append("  case (k)")
    for v, n in sorted(usr_names.items()):
        U.append('    %d: return "%s";' % (v, n))
    U.append('    default: return $sformatf("user%0d", k);')
    U.append("  endcase")
    U.append("endfunction")
    U.append("`endif")
    with _W(os.path.join(out, "user_cfg.svh")) as f:
        f.write("\n".join(U) + "\n")

    # ---------------- instances ----------------
    std_usr = {
        "clk_i": "clk", "ref_clk_i": "ref_clk", "rst_ni": "rst_n", "testmode_i": "1'b0",
        "user_sbr_obi_req_i": "u_sbr_req", "user_sbr_obi_rsp_o": "u_sbr_rsp",
        "user_mgr_obi_req_o": "u_mgr_req", "user_mgr_obi_rsp_i": "u_mgr_rsp",
    }
    lines, tied = [], []
    for d, p in usr_ports:
        if p in std_usr:
            lines.append("    .%-22s ( %s )" % (p, std_usr[p]))
        elif d == "input":
            lines.append("    .%-22s ( '0 )" % p)
            tied.append(p)
        else:
            lines.append("    .%-22s ( )" % p)
            tied.append(p)
    missing = [p for p in ("user_sbr_obi_req_i", "user_sbr_obi_rsp_o") if p not in [q for _, q in usr_ports]]
    if missing:
        die("user_domain has no %s port" % ", ".join(missing))
    with _W(os.path.join(out, "user_domain_inst.svh")) as f:
        f.write("// Generated by verif/user/setup.py. Inputs that are not OBI or clock/reset are tied to 0.\n")
        f.write("user_domain i_user (\n" + ",\n".join(lines) + "\n);\n")

    std_soc = {
        "clk_i": "clk", "rst_ni": "rst_n", "ref_clk_i": "ref_clk", "testmode_i": "1'b0",
        "jtag_tck_i": "jtag_tck", "jtag_tdi_i": "jtag_tdi", "jtag_tdo_o": "jtag_tdo",
        "jtag_tms_i": "jtag_tms", "jtag_trst_ni": "jtag_trst_n", "uart_rx_i": "1'b1",
        "fetch_en_i": "1'b0",
    }
    lines, soc_tied = [], []
    for d, p in soc_ports:
        if p in std_soc:
            lines.append("    .%-16s ( %s )" % (p, std_soc[p]))
        elif d == "input":
            lines.append("    .%-16s ( '0 )" % p)
            soc_tied.append(p)
        else:
            lines.append("    .%-16s ( )" % p)
    for p in ("jtag_tck_i", "jtag_tdo_o", "clk_i", "rst_ni"):
        if p not in [q for _, q in soc_ports]:
            die("croc_soc has no %s port" % p)
    with _W(os.path.join(out, "croc_soc_inst.svh")) as f:
        f.write("// Generated by verif/user/setup.py. Inputs other than clock, reset and JTAG are tied off.\n")
        f.write("croc_soc i_croc_soc (\n" + ",\n".join(lines) + "\n);\n")

    with _W(os.path.join(out, "default_plusargs")) as f:
        f.write(" ".join(default_pa) + "\n")

    # ---------------- summary ----------------
    S = []
    S.append("Design:        %s" % name)
    S.append("RTL folder:    %s" % rtl)
    S.append("Croc version:  %s" % ("2025+ (CrocAddrMap, bootrom, CLINT)" if v2 else "2024 (croc_addr_map, ECE574 template)"))
    S.append("Files:         %d, from %s" % (len(files), how))
    S.append("Main crossbar: croc_domain.%s, %s managers, %s subordinates, map %s" %
             (xbar_inst, xbar_nmgr_q, xbar_nsbr_q, xbar_map_q))
    S.append("Periph demux:  croc_domain.%s, map %s" % (per[0], per_map_q))
    if usr:
        S.append("User demux:    user_domain.%s, %s ports, map %s" % (usr[0], usr_n_q, usr_map_q))
        for v, n, ri, si in port_map or [(v, n, None, None) for v, n in sorted(usr_names.items())]:
            S.append("                 port %d = %-14s served by %s" % (v, n, ri or si or "NOTHING"))
    else:
        S.append("User demux:    none found in user_domain.sv (only the user_domain port is checked)")
    S.append("user_domain ports tied off in the user_obi bench: %s" % (", ".join(tied) or "none"))
    S.append("croc_soc inputs tied to 0 in the user_soc bench: %s" % (", ".join(soc_tied) or "none"))
    S.append("JTAG driver:   %s" % (jtag_tb or "NOT FOUND (user_soc needs riscv-dbg/tb/jtag_test_simple.sv)"))
    if plugin_notes:
        S.append("Plug-in mode: %s put into the user domain of %s" % (", ".join(a.top), os.path.realpath(
            os.path.join(rtl, "croc_pkg.sv")).rsplit(os.sep, 1)[0]))
        for n in plugin_notes:
            S.append("  * " + n)
        S.append("  generated: %s and user_domain.sv" % os.path.join(rtl, "user_pkg.sv"))
    if lint:
        S.append("WIRING PROBLEMS (found without simulating):")
        for n in lint:
            S.append("  ! " + n)
    if look:
        S.append("Worth a look:")
        for n in look:
            S.append("  ? " + n)
    if notes:
        S.append("Notes:")
        for n in notes:
            S.append("  - " + n)
    with _W(os.path.join(out, "summary.txt")) as f:
        f.write("\n".join(S) + "\n")
    if jtag_tb:
        with _W(os.path.join(out, "jtag.f")) as f:
            f.write(jtag_tb + "\n")
    print("\n".join(S))
    print("\nWrote %s" % out)
    print("Next:  ./run_user.sh %s obi user_obi_smoke_test" % name)
    print("       ./run_user.sh %s soc user_soc_test" % name)


if __name__ == "__main__":
    main()
