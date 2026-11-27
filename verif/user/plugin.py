"""Plug-in mode of setup.py: put one or more modules into a Croc user domain.

Given a base Croc tree (the repo's own rtl/ by default) and the top module(s) of
someone's design, this writes a design folder that is the base Croc with
user_pkg.sv and user_domain.sv replaced:

  * user_pkg.sv     one address rule per module (4 KiB each by default, from the start
                    of the user region), plus the error port
  * user_domain.sv  the same ports as the base user_domain, the usual address decoder +
                    obi_demux + error subordinate, and the modules connected to it

How a module's ports are connected:
  * OBI subordinate, as structs: an input whose type or name ends in req (for example
    `input obi_req_t obi_req_i`) and an output whose type or name ends in rsp.
  * OBI subordinate, as plain signals: <p>req_i, <p>gnt_o, <p>addr_i, <p>we_i, <p>be_i,
    <p>wdata_i, <p>rvalid_o, <p>rdata_o and, if the module has them, <p>err_o,
    <p>aid_i, <p>rid_o (any common prefix <p>, e.g. obi_ or sbr_). If the module has
    no rid_o, the wrapper cannot know the ID and answers with rid = 0, which the
    checker reports: a module without an ID output is not OBI compliant on its own.
  * OBI manager (struct only): an output ...req and an input ...rsp; it becomes the
    user domain's manager port. At most one module may have one.
  * clk_i / clk, rst_ni / rst_n (active low), rst_i / rst (active high), testmode_i,
    outputs with irq or interrupt in their name -> interrupts_o; every other input is
    tied to 0 and every other output is left open (both are listed in summary.txt).
  * Type and configuration parameters (obi_req_t, obi_rsp_t, ObiCfg, ...) are set to
    Croc's subordinate (or manager) OBI types when the module has them.
"""
import os
import re

SV_EXT = (".sv", ".v")


def _camel(name):
    parts = re.split(r"[_\W]+", name)
    return "".join(p[:1].upper() + p[1:] for p in parts if p)


def parse_ports_full(text, name, module_header, split_top):
    params, ports = module_header(text, name)
    if ports is None:
        return None, None
    res = []
    direction, typ = None, ""
    for item in split_top(ports):
        item = item.strip()
        m = re.match(r"(input|output|inout)\b\s*(.*)$", item, re.S)
        if m:
            direction = m.group(1)
            rest = m.group(2)
            ids = re.findall(r"[A-Za-z_]\w*|\[[^\]]*\]", rest)
            # type = everything but the last identifier (and dimensions after it)
            words = [w for w in ids]
            name_i = max(i for i, w in enumerate(words) if not w.startswith("["))
            typ = " ".join(words[:name_i])
            pname = words[name_i]
        else:
            ids = re.findall(r"[A-Za-z_]\w*", re.sub(r"\[[^\]]*\]", " ", item))
            if not ids:
                continue
            pname = ids[-1]
        width = re.findall(r"\[[^\]]*\]", typ)
        res.append({"dir": direction, "name": pname, "type": typ, "width": width})
    plist = []
    for p in split_top(params or ""):
        p = p.strip()
        m = re.match(r"(?:parameter\s+|localparam\s+)?(type\s+)?(?:[\w:]+\s+)?(?:\[[^\]]*\]\s*)*(\w+)\s*(=|$)", p)
        if m:
            plist.append({"name": m.group(2), "is_type": bool(m.group(1))})
    return res, plist


def _obi_type_for(pname, is_type, side):
    n = pname.lower()
    mgr = side == "mgr" or "mgr" in n or "mst" in n or "manager" in n
    pre = "mgr" if mgr else "sbr"
    if is_type:
        if "req" in n:
            return "%s_obi_req_t" % pre
        if "rsp" in n or "resp" in n:
            return "%s_obi_rsp_t" % pre
        if "a_chan" in n:
            return "%s_obi_a_chan_t" % pre
        if "r_chan" in n:
            return "%s_obi_r_chan_t" % pre
        return None
    if "cfg" in n and "obi" in n or n in ("cfg", "obicfg"):
        return "MgrObiCfg" if mgr else "SbrObiCfg"
    return None


def classify(ports, params):
    """How to connect each port of a user module."""
    by = {p["name"]: p for p in ports}
    sbr_struct, mgr_struct, flat = [], [], []
    used = set()
    # struct OBI ports
    for p in ports:
        t, n = p["type"].lower(), p["name"].lower()
        is_req = re.search(r"req(_t)?$", t) or (re.search(r"req", n) and "obi" in (t + n) and not p["width"])
        if not is_req or p["width"]:
            continue
        # find the matching rsp in the other direction
        want = "output" if p["dir"] == "input" else "input"
        cands = [q for q in ports if q["dir"] == want and q["name"] not in used and
                 (re.search(r"(rsp|resp)(_t)?$", q["type"].lower()) or re.search(r"rsp|resp", q["name"].lower()))
                 and not q["width"]]
        if not cands:
            continue
        stem = re.sub(r"req", "", n)
        cands.sort(key=lambda q: 0 if re.sub(r"rsp|resp", "", q["name"].lower()) == stem else 1)
        q = cands[0]
        (sbr_struct if p["dir"] == "input" else mgr_struct).append((p["name"], q["name"]))
        used |= {p["name"], q["name"]}
    # plain-signal OBI subordinate
    for p in ports:
        m = re.match(r"(.*)gnt_o$", p["name"])
        if p["dir"] != "output" or not m:
            continue
        pre = m.group(1)
        need = {"req": "%sreq_i", "addr": "%saddr_i", "we": "%swe_i", "be": "%sbe_i",
                "wdata": "%swdata_i", "rvalid": "%srvalid_o", "rdata": "%srdata_o"}
        opt = {"err": "%serr_o", "aid": "%said_i", "rid": "%srid_o", "gnt": "%sgnt_o"}
        sig = {k: v % pre for k, v in need.items()}
        if all(s in by for s in sig.values()):
            for k, v in opt.items():
                if v % pre in by:
                    sig[k] = v % pre
            flat.append(sig)
            used |= set(sig.values())
    conn = {}
    notes = []
    for p in ports:
        n, nl = p["name"], p["name"].lower()
        if n in used:
            continue
        if p["dir"] == "input":
            if nl in ("clk_i", "clk", "clock", "clk_sys_i", "sys_clk_i"):
                conn[n] = "clk_i"
            elif nl in ("ref_clk_i", "rtc_i", "ref_clk"):
                conn[n] = "ref_clk_i"
            elif nl in ("rst_ni", "rst_n", "rstn", "rstn_i", "reset_n", "resetn", "rst_n_i"):
                conn[n] = "rst_ni"
            elif nl in ("rst_i", "rst", "reset", "reset_i"):
                conn[n] = "~rst_ni"
            elif nl in ("testmode_i", "test_mode_i", "scan_en_i"):
                conn[n] = "testmode_i"
            else:
                conn[n] = "'0"
                notes.append("input %s tied to 0" % n)
        elif p["dir"] == "output":
            if "irq" in nl or "interrupt" in nl:
                conn[n] = "@irq"
            else:
                conn[n] = ""
                notes.append("output %s left open" % n)
        else:
            conn[n] = ""
            notes.append("inout %s left open" % n)
    pover = {}
    for prm in params or []:
        side = "mgr" if (mgr_struct and not sbr_struct) else "sbr"
        v = _obi_type_for(prm["name"], prm["is_type"], side)
        if v:
            pover[prm["name"]] = v
    return sbr_struct, mgr_struct, flat, conn, pover, notes


def header_text(text, module_header):
    """'module user_domain ... ( ports );' of the base user_domain, comments removed."""
    m = re.search(r"\bmodule\s+user_domain\b", text)
    s = text[m.start():]
    # find the end of the port list: first ');' at paren depth 0 after the port '('
    depth, i, seen_port = 0, 0, False
    hash_block = False
    while i < len(s):
        c = s[i]
        if c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
            if depth == 0:
                rest = s[i + 1:].lstrip()
                if rest.startswith(";"):
                    return s[:i + 1] + ";"
        i += 1
    raise ValueError("cannot find the end of user_domain's port list")


def generate(base_rtl, tops, idx, read, strip_comments, module_header, split_top, parse_ports,
             out_dir, addr0=None, size=0x1000):
    """Write out_dir/rtl (links to base_rtl + generated user files). Returns notes."""
    notes, conns = [], []
    rtl = os.path.join(out_dir, "rtl")
    os.makedirs(rtl, exist_ok=True)
    for e in os.listdir(rtl):
        p = os.path.join(rtl, e)
        if os.path.islink(p) or os.path.isfile(p):
            os.remove(p)
    for e in sorted(os.listdir(base_rtl)):
        if e in ("user_pkg.sv", "user_domain.sv"):
            continue
        os.symlink(os.path.join(base_rtl, e), os.path.join(rtl, e))

    t_ud = strip_comments(read(os.path.join(base_rtl, "user_domain.sv")))
    head = header_text(t_ud, module_header)
    base_ports = parse_ports(t_ud, "user_domain")
    base_names = [n for _, n in base_ports]
    t_cp = strip_comments(read(os.path.join(base_rtl, "croc_pkg.sv")))
    v2 = "CrocAddrMap" in t_cp

    mods = []
    for spec in tops:
        top, _, sz = spec.partition("=")
        if top not in idx.choice:
            raise SystemExit("setup.py: error: module '%s' not found (give its folder or file with --module)" % top)
        f = idx.choice[top]
        ports, params = parse_ports_full(idx.text[f], top, module_header, split_top)
        if ports is None:
            raise SystemExit("setup.py: error: cannot read the ports of %s" % top)
        sbr, mgr, flat, conn, pover, pn = classify(ports, params)
        if not sbr and not flat:
            raise SystemExit("setup.py: error: %s has no OBI subordinate port I can recognise "
                             "(see the docstring of plugin.py for what is recognised)" % top)
        mods.append({"top": top, "file": f, "size": int(sz, 0) if sz else size, "sbr": sbr, "mgr": mgr,
                     "flat": flat, "conn": conn, "pover": pover, "notes": pn,
                     "port": "User" + _camel(top)})
    if sum(len(m["mgr"]) for m in mods) > 1:
        raise SystemExit("setup.py: error: more than one manager port among the modules; "
                         "plug-in mode supports one (write your own user_domain for more)")

    # ---------------- user_pkg.sv ----------------
    rules, ent = [], ["    UserError = 0"]
    k, off = 1, 0
    for m in mods:
        for j in range(max(1, len(m["sbr"]) + len(m["flat"]))):
            pn = m["port"] if j == 0 else "%s%d" % (m["port"], j)
            ent.append("    %s = %d" % (pn, k))
            sz = m["size"]
            off = (off + sz - 1) // sz * sz          # naturally aligned
            rules.append((pn, off, sz))
            m.setdefault("ports_used", []).append(pn)
            off += sz
            k += 1
    base_expr = "croc_pkg::UserBaseAddr" if "UserBaseAddr" in t_cp else "32'h2000_0000"
    if addr0 is not None:
        base_expr = "32'h%08x" % addr0
    P = []
    P.append("// Generated by verif/user/setup.py (plug-in mode). Do not edit; rerun setup.py.")
    P.append("package user_pkg;")
    P.append("  typedef enum int {\n%s\n  } user_demux_outputs_e;" % ",\n".join(ent))
    P.append("  localparam int unsigned NumUserRules = %d;" % len(rules))
    P.append("  localparam croc_pkg::addr_map_rule_t [NumUserRules-1:0] UserAddrMap = '{")
    P.append(",\n".join("    '{ idx: %s, start_addr: %s + 32'h%x, end_addr: %s + 32'h%x }" %
                        (pn, base_expr, o, base_expr, o + s) for pn, o, s in reversed(rules)))
    P.append("  };")
    P.append("  localparam croc_pkg::addr_map_rule_t [NumUserRules-1:0] user_addr_map = UserAddrMap;")
    P.append("  localparam int unsigned NumDemuxSbrRules = NumUserRules;")
    P.append("  localparam int unsigned NumDemuxSbr = NumUserRules + 1;")
    P.append("endpackage")
    with open(os.path.join(rtl, "user_pkg.sv"), "w") as fh:
        fh.write("\n".join(P) + "\n")

    # ---------------- user_domain.sv ----------------
    U = ["// Generated by verif/user/setup.py (plug-in mode) from %s and" % os.path.join(base_rtl, "user_domain.sv"),
         "// the module(s): %s. Do not edit; rerun setup.py." % ", ".join(m["top"] for m in mods),
         head, ""]
    U.append("  sbr_obi_req_t [NumDemuxSbr-1:0] all_user_sbr_obi_req;")
    U.append("  sbr_obi_rsp_t [NumDemuxSbr-1:0] all_user_sbr_obi_rsp;")
    U.append("  logic [cf_math_pkg::idx_width(NumDemuxSbr)-1:0] user_idx;")
    U.append("""
  addr_decode #(
    .NoIndices ( NumDemuxSbr                    ),
    .NoRules   ( NumUserRules                   ),
    .addr_t    ( logic[SbrObiCfg.AddrWidth-1:0] ),
    .rule_t    ( addr_map_rule_t                ),
    .Napot     ( 1'b0                           )
  ) i_addr_decode_user (
    .addr_i           ( user_sbr_obi_req_i.a.addr ),
    .addr_map_i       ( UserAddrMap               ),
    .idx_o            ( user_idx                  ),
    .dec_valid_o      (),
    .dec_error_o      (),
    .en_default_idx_i ( 1'b1      ),
    .default_idx_i    ( UserError )
  );

  obi_demux #(
    .ObiCfg      ( SbrObiCfg     ),
    .obi_req_t   ( sbr_obi_req_t ),
    .obi_rsp_t   ( sbr_obi_rsp_t ),
    .NumMgrPorts ( NumDemuxSbr   ),
    .NumMaxTrans ( 2             )
  ) i_obi_demux (
    .clk_i,
    .rst_ni,
    .sbr_port_select_i ( user_idx             ),
    .sbr_port_req_i    ( user_sbr_obi_req_i   ),
    .sbr_port_rsp_o    ( user_sbr_obi_rsp_o   ),
    .mgr_ports_req_o   ( all_user_sbr_obi_req ),
    .mgr_ports_rsp_i   ( all_user_sbr_obi_rsp )
  );

  obi_err_sbr #(
    .ObiCfg      ( SbrObiCfg     ),
    .obi_req_t   ( sbr_obi_req_t ),
    .obi_rsp_t   ( sbr_obi_rsp_t ),
    .NumMaxTrans ( 1             ),
    .RspData     ( 32'hBADCAB1E  )
  ) i_user_err (
    .clk_i,
    .rst_ni,
    .testmode_i ( testmode_i                      ),
    .obi_req_i  ( all_user_sbr_obi_req[UserError] ),
    .obi_rsp_o  ( all_user_sbr_obi_rsp[UserError] )
  );
""")
    irqs, mgr_done = [], False
    for m in mods:
        top, inst = m["top"], "i_" + m["top"]
        lines = []
        pi = 0
        for (rq, rs) in m["sbr"]:
            pn = m["ports_used"][pi]; pi += 1
            lines.append("    .%s ( all_user_sbr_obi_req[%s] )" % (rq, pn))
            lines.append("    .%s ( all_user_sbr_obi_rsp[%s] )" % (rs, pn))
        for fl in m["flat"]:
            pn = m["ports_used"][pi]; pi += 1
            w = "%s_%s" % (inst, pn)
            U.append("  // %s: plain OBI signals of %s" % (pn, top))
            U.append("  logic %s_gnt, %s_rvalid, %s_err;" % (w, w, w))
            U.append("  logic [31:0] %s_rdata;" % w)
            if "rid" in fl:
                U.append("  logic [SbrObiCfg.IdWidth-1:0] %s_rid;" % w)
            U.append("  assign all_user_sbr_obi_rsp[%s].gnt       = %s_gnt;" % (pn, w))
            U.append("  assign all_user_sbr_obi_rsp[%s].rvalid    = %s_rvalid;" % (pn, w))
            U.append("  assign all_user_sbr_obi_rsp[%s].r.rdata   = %s_rdata;" % (pn, w))
            U.append("  assign all_user_sbr_obi_rsp[%s].r.err     = %s;" % (pn, ("%s_err" % w) if "err" in fl else "1'b0"))
            U.append("  assign all_user_sbr_obi_rsp[%s].r.rid     = %s;" % (pn, ("%s_rid" % w) if "rid" in fl else "'0"))
            U.append("  assign all_user_sbr_obi_rsp[%s].r.r_optional = '0;" % pn)
            req = "all_user_sbr_obi_req[%s]" % pn
            lines += ["    .%s ( %s.req )" % (fl["req"], req), "    .%s ( %s_gnt )" % (fl["gnt"], w),
                      "    .%s ( %s.a.addr )" % (fl["addr"], req), "    .%s ( %s.a.we )" % (fl["we"], req),
                      "    .%s ( %s.a.be )" % (fl["be"], req), "    .%s ( %s.a.wdata )" % (fl["wdata"], req),
                      "    .%s ( %s_rvalid )" % (fl["rvalid"], w), "    .%s ( %s_rdata )" % (fl["rdata"], w)]
            if "err" in fl:
                lines.append("    .%s ( %s_err )" % (fl["err"], w))
            if "aid" in fl:
                lines.append("    .%s ( %s.a.aid )" % (fl["aid"], req))
            if "rid" in fl:
                lines.append("    .%s ( %s_rid )" % (fl["rid"], w))
            else:
                notes.append("%s has no rid output: the wrapper answers rid=0 and the checker will report "
                             "OBI_RID (OBI needs the ID echoed); add aid_i/rid_o to %s" % (pn, top))
        for (rq, rs) in m["mgr"]:
            lines.append("    .%s ( user_mgr_obi_req_o )" % rq)
            lines.append("    .%s ( user_mgr_obi_rsp_i )" % rs)
            mgr_done = True
        for n, c in m["conn"].items():
            if c == "@irq":
                irqs.append("%s_%s" % (inst, n))
                U.append("  logic %s_%s;" % (inst, n))
                lines.append("    .%s ( %s_%s )" % (n, inst, n))
            else:
                lines.append("    .%s ( %s )" % (n, c))
        pv = ""
        if m["pover"]:
            pv = " #(\n" + ",\n".join("    .%s ( %s )" % (k2, v) for k2, v in m["pover"].items()) + "\n  )"
        U.append("  %s%s %s (\n%s\n  );\n" % (top, pv, inst, ",\n".join(lines)))
        notes += ["%s: %s" % (top, x) for x in m["notes"]]
        if m["pover"]:
            notes.append("%s: parameters set: %s" % (top, ", ".join("%s=%s" % kv for kv in m["pover"].items())))
    if not mgr_done and "user_mgr_obi_req_o" in base_names:
        U.append("  assign user_mgr_obi_req_o = '0;")
    if "interrupts_o" in base_names:
        if irqs:
            U.append("  always_comb begin")
            U.append("    interrupts_o = '0;")
            for i, q in enumerate(irqs):
                U.append("    interrupts_o[%d] = |%s;" % (i, q))
            U.append("  end")
            notes.append("interrupts: " + ", ".join("%s -> interrupts_o[%d]" % (q, i) for i, q in enumerate(irqs)))
        else:
            U.append("  assign interrupts_o = '0;")
    # any other outputs of the base user_domain (flash pins, ...) held inactive
    idle_out = []
    for d, n in base_ports:
        if d == "output" and n not in ("user_sbr_obi_rsp_o", "user_mgr_obi_req_o", "interrupts_o"):
            low = re.search(r"_n(_o)?$|_ni?$", n) is not None      # active low: inactive = 1
            U.append("  assign %s = %s;" % (n, "'1" if low else "'0"))
            idle_out.append("%s=%s" % (n, "1" if low else "0"))
    if idle_out:
        notes.append("other user_domain outputs of the base held inactive: " + ", ".join(idle_out))
    U.append("endmodule")
    with open(os.path.join(rtl, "user_domain.sv"), "w") as fh:
        fh.write("\n".join(U) + "\n")
    notes[0:0] = ["%s at user base + 0x%x, %d bytes" % (pn, o, s) for pn, o, s in rules]
    return notes, v2
