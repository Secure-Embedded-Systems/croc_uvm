// ---------------------------------------------------------------------------
// Configuration objects. The testbench builds one fab_env_cfg describing every
// port and every interconnect, and puts it in the config_db as "fab_cfg".
// ---------------------------------------------------------------------------

// One address rule, same meaning as Croc's addr_map_rule_t / addr_decode:
// start <= addr < end, end = 0 means "to the top of the address space",
// and when rules overlap the one with the higher index wins.
typedef struct {
  int unsigned idx;
  bit [31:0]   start_addr;
  bit [31:0]   end_addr;
} fab_rule_t;

// An address window that random traffic picks from.
typedef struct {
  string       name;
  string       group;     // e.g. "user": lets a test restrict traffic to part of the map
  bit [32:0]   lo;        // inclusive
  bit [32:0]   hi;        // exclusive (33 bits so the top of the map fits)
  bit          hole;      // not covered by any rule: should end in an error subordinate
} fab_region_t;

class fab_port_cfg extends uvm_object;
  `uvm_object_utils(fab_port_cfg)

  string             name;
  virtual obi_fab_if     vif;      // set by fab_env from the config_db ("vif_<name>")
  virtual obi_fab_drv_if dvif;     // active ports only ("drv_<name>")
  bit                is_mgr;       // 1: the port is a manager (requests come out of it)
  bit                active;       // 1: driven by the bench, 0: passive probe on DUT signals
  int unsigned       id_width = 1;

  // active manager
  int unsigned max_out  = 2;       // requests in flight
  int unsigned idle_max = 3;       // random idle cycles between requests: 0..idle_max
  int unsigned wr_pct   = 50;

  // active subordinate
  int unsigned gnt_pct  = 70;      // chance gnt is high in a cycle
  int unsigned lat_min  = 1;       // response latency in cycles after gnt (>= 1)
  int unsigned lat_max  = 4;
  int unsigned err_pct  = 0;       // chance a response has err = 1
  int unsigned sbr_max_out = 8;    // gnt is held low while this many are waiting

  function new(string name = "fab_port_cfg");
    super.new(name);
  endfunction
endclass

// One interconnect: which ports are its managers and subordinates, and how it decodes.
class fab_fabric_cfg extends uvm_object;
  `uvm_object_utils(fab_fabric_cfg)

  string       name;
  int unsigned mgr_ports[$];      // indices into fab_env_cfg.ports, in manager-port order
  int unsigned sbr_ports[$];      // indices into fab_env_cfg.ports, in subordinate-port order
  fab_rule_t   rules[$];
  bit          en_default = 1;
  int unsigned default_idx;
  bit          err_port[int];     // subordinate-port idx -> it is an error subordinate
  // ID handling: obi_mux prepends the manager index above the manager's own ID bits
  // (aid at the subordinate = {mgr idx, aid}); obi_demux passes the ID through.
  bit          id_grow;
  int unsigned mgr_id_width = 1;
  bit          conn[int][int];    // [mgr][sbr] = 0: path disabled (xbar answers with err)
  // optional address-map sanity check run at start of simulation (see check_map)
  bit          map_check;
  string       map_owner;
  bit [32:0]   map_lo, map_hi;

  function new(string name = "fab_fabric_cfg");
    super.new(name);
  endfunction

  function int unsigned n_mgr(); return mgr_ports.size(); endfunction
  function int unsigned n_sbr(); return sbr_ports.size(); endfunction

  // Subordinate port an address goes to, exactly like addr_decode (non-NAPOT).
  // Returns -1 if no rule matches and there is no default.
  function int route(bit [31:0] addr);
    route = en_default ? int'(default_idx) : -1;
    foreach (rules[i])
      if (addr >= rules[i].start_addr && (addr < rules[i].end_addr || rules[i].end_addr == 0))
        route = rules[i].idx;
  endfunction

  function bit connected(int m, int s);
    if (conn.exists(m) && conn[m].exists(s)) return conn[m][s];
    return 1;
  endfunction

  function bit is_err(int s);
    return err_port.exists(s) && err_port[s];
  endfunction

  // Splits [lo, hi) into the windows covered by each rule plus the holes between them.
  // Overlaps are resolved the way addr_decode resolves them.
  function void regions(bit [32:0] lo, bit [32:0] hi, ref fab_region_t out[$],
                        input string group = "");
    bit [32:0] cuts[$];
    cuts.push_back(lo);
    cuts.push_back(hi);
    foreach (rules[i]) begin
      bit [32:0] s = rules[i].start_addr;
      bit [32:0] e = rules[i].end_addr == 0 ? 33'h1_0000_0000 : rules[i].end_addr;
      if (s > lo && s < hi) cuts.push_back(s);
      if (e > lo && e < hi) cuts.push_back(e);
    end
    cuts.sort();
    for (int i = 0; i + 1 < cuts.size(); i++) begin
      fab_region_t r;
      int          dst;
      if (cuts[i] == cuts[i + 1]) continue;
      dst    = route(cuts[i][31:0]);
      r.lo   = cuts[i];
      r.hi   = cuts[i + 1];
      r.hole = 1;
      foreach (rules[j])
        if (cuts[i] >= rules[j].start_addr &&
            (cuts[i] < rules[j].end_addr || rules[j].end_addr == 0)) r.hole = 0;
      r.group = group;
      r.name  = $sformatf("%s %s -> port %0d", name, r.hole ? "hole" : "rule", dst);
      // merge with the previous window if it goes to the same place
      if (out.size() > 0 && out[$].hi == r.lo && out[$].name == r.name) out[$].hi = r.hi;
      else out.push_back(r);
    end
  endfunction

  // Sanity checks for a user-supplied map (rules must stay in [lo, hi), not overlap,
  // and every non-default subordinate must be reachable). Returns the number of errors.
  function int check_map(string who, bit [32:0] lo, bit [32:0] hi);
    int n;
    bit reached[int];
    foreach (rules[i]) begin
      bit [32:0] s = rules[i].start_addr;
      bit [32:0] e = rules[i].end_addr == 0 ? 33'h1_0000_0000 : rules[i].end_addr;
      if (e <= s) begin
        `uvm_error("MAP", $sformatf("%s rule %0d (idx %0d): start %08h is not below end %08h",
                   who, i, rules[i].idx, rules[i].start_addr, rules[i].end_addr)) n++;
      end
      if (s < lo || e > hi) begin
        `uvm_error("MAP", $sformatf("%s rule %0d (idx %0d) [%09h, %09h) leaves the window [%09h, %09h) that reaches this interconnect, so part of it can never be accessed",
                   who, i, rules[i].idx, s, e, lo, hi)) n++;
      end
      if (rules[i].idx >= n_sbr()) begin
        `uvm_error("MAP", $sformatf("%s rule %0d points at port %0d, but the demux only has %0d ports",
                   who, i, rules[i].idx, n_sbr())) n++;
      end
      if (en_default && rules[i].idx == default_idx)
        `uvm_warning("MAP", $sformatf("%s rule %0d points at the error/default port %0d", who, i, default_idx))
      if (rules[i].start_addr[11:0] != 0 || rules[i].end_addr[11:0] != 0)
        `uvm_warning("MAP", $sformatf("%s rule %0d [%08h, %08h) is not 4 KiB aligned (Croc recommends 4 KiB boundaries)",
                     who, i, rules[i].start_addr, rules[i].end_addr))
      for (int j = i + 1; j < rules.size(); j++) begin
        bit [32:0] s2 = rules[j].start_addr;
        bit [32:0] e2 = rules[j].end_addr == 0 ? 33'h1_0000_0000 : rules[j].end_addr;
        if (s2 < e && e2 > s) begin
          `uvm_error("MAP", $sformatf("%s rules %0d (idx %0d) and %0d (idx %0d) overlap at [%09h, %09h); rule %0d wins there",
                     who, i, rules[i].idx, j, rules[j].idx, s2 > s ? s2 : s, e2 < e ? e2 : e, j)) n++;
        end
      end
      reached[rules[i].idx] = 1;
    end
    for (int s = 0; s < n_sbr(); s++)
      if (!(en_default && s == default_idx) && !reached.exists(s))
        `uvm_warning("MAP", $sformatf("%s port %0d has no address rule, so nothing can reach it", who, s))
    return n;
  endfunction

  function string sprint_map();
    string str = $sformatf("%s address map (higher rule wins on overlap):\n", name);
    foreach (rules[i])
      str = {str, $sformatf("    rule %0d: [%08h, %08h) -> port %0d\n", i,
                            rules[i].start_addr, rules[i].end_addr, rules[i].idx)};
    if (en_default) str = {str, $sformatf("    anything else -> port %0d\n", default_idx)};
    return str;
  endfunction
endclass

class fab_env_cfg extends uvm_object;
  `uvm_object_utils(fab_env_cfg)

  fab_port_cfg   ports[$];
  fab_fabric_cfg fabrics[$];
  fab_region_t   regions[$];     // where random traffic goes (filled by the testbench)
  string         checker_names[$];

  function new(string name = "fab_env_cfg");
    super.new(name);
  endfunction

  // The port's interface is looked up by fab_env as config_db "vif_<name>".
  function int add_port(string name, bit is_mgr, bit active, int unsigned id_width);
    fab_port_cfg p = fab_port_cfg::type_id::create(name);
    p.name     = name;
    p.is_mgr   = is_mgr;
    p.active   = active;
    p.id_width = id_width;
    ports.push_back(p);
    checker_names.push_back(name);
    return ports.size() - 1;
  endfunction

  function int find_port(string name);
    foreach (ports[i]) if (ports[i].name == name) return i;
    return -1;
  endfunction

  function string sprint_regions();
    string s = "address windows used by random traffic:\n";
    foreach (regions[i])
      s = {s, $sformatf("    [%09h, %09h) %-6s %s\n", regions[i].lo, regions[i].hi,
                        regions[i].group, regions[i].name)};
    return s;
  endfunction
endclass
