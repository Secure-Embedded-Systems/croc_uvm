// ---------------------------------------------------------------------------
// Generic tests. Each testbench derives its own test names from these (so logs
// don't collide), see FAB_DECLARE_TESTS at the bottom.
//
// Plusargs common to all tests:
//   +FAB_N=<n>          transactions per active manager (random tests)
//   +FAB_GROUP=<name>   only send traffic to address windows of this group (e.g. user)
//   +FAB_WR_PCT=<0..100> share of writes (0 = read-only, for modules where random
//                        writes are harmful)
//   +OBI_TIMEOUT=<n>    cycles before a waiting request counts as hung (default 4000)
//   +OBI_NO_RID_CHECK_PORTS=<a,b>  don't check that these ports echo aid in rid
//                       (e.g. PeriphUart,PeriphGpio for the known rid truncation)
//   +OBI_NO_RID_CHECK   the same for every port (the scoreboards still check that the
//                       interconnect passes rid through unchanged)
// ---------------------------------------------------------------------------
class fab_base_test extends uvm_test;
  `uvm_component_utils(fab_base_test)

  fab_env      env;
  fab_env_cfg  cfg;
  int unsigned n = 300;
  string       group = "";
  int          wr_pct = -1;
  fab_region_t regions[$];     // traffic windows after +FAB_GROUP filtering
  bit          body_done;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    env = fab_env::type_id::create("env", this);
    if (!uvm_config_db#(fab_env_cfg)::get(this, "", "fab_cfg", cfg))
      `uvm_fatal("TEST", "no fab_env_cfg")
    void'($value$plusargs("FAB_N=%d", n));
    void'($value$plusargs("FAB_GROUP=%s", group));
    void'($value$plusargs("FAB_WR_PCT=%d", wr_pct));
    foreach (cfg.regions[i])
      if (group == "" || cfg.regions[i].group == group) regions.push_back(cfg.regions[i]);
    if (regions.size() == 0) `uvm_fatal("TEST", $sformatf("no address windows in group \"%s\"", group))
    configure();
    if (wr_pct >= 0) foreach (cfg.ports[i]) cfg.ports[i].wr_pct = wr_pct;
  endfunction

  // Tests override this to set traffic and timing knobs.
  virtual function void configure();
  endfunction

  // Sets the same knobs on every active port.
  function void knobs(int gnt_pct, int lat_min, int lat_max, int err_pct, int max_out, int idle_max);
    foreach (cfg.ports[i]) begin
      cfg.ports[i].gnt_pct  = gnt_pct;
      cfg.ports[i].lat_min  = lat_min;
      cfg.ports[i].lat_max  = lat_max;
      cfg.ports[i].err_pct  = err_pct;
      cfg.ports[i].max_out  = max_out;
      cfg.ports[i].idle_max = idle_max;
    end
  endfunction

  task run_phase(uvm_phase phase);
    virtual obi_fab_if v = cfg.ports[0].vif;
    phase.raise_objection(this);
    wait (v.rst_n === 1'b1);
    repeat (5) @(posedge v.clk);
    // Run the traffic, but stop waiting for it if the interconnect hangs.
    fork begin body(); body_done = 1; end join_none
    while (!body_done && !hang_seen) @(posedge v.clk);
    if (hang_seen) begin
      repeat (200) @(posedge v.clk);
      `uvm_error("TEST", $sformatf("the interconnect hung (see the TIMEOUT/STUCK errors above), ending the test early; still busy: %s",
                 env.busy_reason()))
    end else drain();
    `uvm_info("TEST", "traffic done, ending the test", UVM_LOW)
    phase.drop_objection(this);
`ifdef VERILATOR
    // With Verilator and Accellera UVM 2020 the run phase can fail to end after the last
    // objection drops. If it is still running 100 cycles later, run the check and
    // report phases here and finish. (Never triggers when the phase ends normally:
    // this process is killed with the run phase.)
    fork begin
      repeat (100) @(posedge v.clk);
      manual_end();
    end join_none
`endif
  endtask

  virtual task body();
  endtask

  function void manual_end();
    uvm_component comps[$];
    uvm_root top = uvm_root::get();
    `uvm_info("TEST", "run phase did not end; running check/report directly (Verilator workaround)", UVM_LOW)
    top.find_all("*", comps);
    foreach (comps[i]) comps[i].extract_phase(null);
    foreach (comps[i]) comps[i].check_phase(null);
    foreach (comps[i]) comps[i].report_phase(null);
    uvm_report_server::get_server().report_summarize();
    $finish;
  endfunction

  task drain();
    virtual obi_fab_if v = cfg.ports[0].vif;
    int unsigned t;
    while (!env.idle()) begin
      @(posedge v.clk);
      if (++t == 50000) begin
        `uvm_error("TEST", $sformatf("traffic did not drain within 50000 cycles, still busy: %s",
                   env.busy_reason()))
        break;
      end
    end
    repeat (20) @(posedge v.clk);
  endtask

  // Active manager ports (indices into cfg.ports).
  function void active_mgrs(ref int unsigned out[$]);
    foreach (cfg.ports[i]) if (cfg.ports[i].is_mgr && cfg.ports[i].active) out.push_back(i);
  endfunction

  // Random traffic from every active manager at the same time.
  task run_random(int unsigned count, fab_region_t win[$]);
    int unsigned ms[$];
    active_mgrs(ms);
    foreach (ms[k]) begin
      automatic int unsigned p = ms[k];
      fork begin
        fab_rand_seq s = fab_rand_seq::type_id::create($sformatf("rand_%s", cfg.ports[p].name));
        s.n        = count;
        s.regions  = win;
        s.wr_pct   = cfg.ports[p].wr_pct;
        s.idle_max = cfg.ports[p].idle_max;
        s.id_width = cfg.ports[p].id_width;
        s.start(env.sqrs[p]);
      end join_none
    end
    wait fork;
  endtask

  task run_list(int unsigned p, fab_item items[$]);
    fab_list_seq s = fab_list_seq::type_id::create($sformatf("list_%s", cfg.ports[p].name));
    s.items = items;
    s.start(env.sqrs[p]);
  endtask

  function fab_item mk(bit [31:0] addr, bit we, int unsigned id_width, int unsigned idle);
    fab_item it = fab_item::type_id::create("it");
    it.addr  = addr;
    it.we    = we;
    it.be    = 4'b1111;
    it.wdata = $urandom();
    it.aid   = $urandom() & ((8'h1 << id_width) - 1);
    it.idle  = idle;
    return it;
  endfunction

  // Which subordinate ports of fabric f the windows in 'win' reach (through the
  // chain of interconnects), for the coverage check.
  function bit reaches(fab_fabric_cfg f, fab_region_t r);
    foreach (f.mgr_ports[j]) begin
      int unsigned p = f.mgr_ports[j];
      if (cfg.ports[p].active) return 1;
      foreach (cfg.fabrics[g]) begin
        int idx = -1;
        foreach (cfg.fabrics[g].sbr_ports[k]) if (cfg.fabrics[g].sbr_ports[k] == p) idx = k;
        if (idx >= 0 && cfg.fabrics[g] != f && cfg.fabrics[g].route(r.lo[31:0]) == idx &&
            reaches(cfg.fabrics[g], r)) return 1;
      end
    end
    return 0;
  endfunction

  // Error if a bench manager, or a port its traffic passes through, did not read and
  // write every subordinate port the traffic windows decode to.
  function void check_paths(fab_region_t win[$]);
    foreach (env.sbs[k]) begin
      fab_fabric_cfg f = env.sbs[k].f;
      foreach (f.mgr_ports[m]) begin
        int unsigned p;
        bit          originator;
        p          = f.mgr_ports[m];
        originator = !cfg.ports[p].active;   // a manager inside the DUT ...
        foreach (cfg.fabrics[g]) foreach (cfg.fabrics[g].sbr_ports[j])
          if (cfg.fabrics[g].sbr_ports[j] == p) originator = 0;   // ... not a hop between interconnects
        // The bench doesn't choose what a manager inside the DUT sends, so only
        // bench managers (and the hops their traffic goes through) must cover every path.
        if (originator) continue;
        foreach (win[i]) begin
          int s;
          if (!reaches(f, win[i])) continue;
          s = f.route(win[i].lo[31:0]);
          if (!f.connected(m, s)) s = -1;
          if (env.sbs[k].hits(m, s, 0) == 0 || env.sbs[k].hits(m, s, 1) == 0)
            `uvm_error("COVERAGE", $sformatf("%s: %s -> %s was not both read and written",
                       f.name, cfg.ports[p].name, s < 0 ? "disabled path" : env.sbs[k].sname(s)))
        end
      end
    end
  endfunction

  function void report_phase(uvm_phase phase);
    uvm_report_server rs = uvm_report_server::get_server();
    if (rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL) == 0)
      `uvm_info("TEST", "TEST PASSED", UVM_NONE)
    else
      `uvm_info("TEST", "TEST FAILED", UVM_NONE)
  endfunction
endclass

// One write and one read to the start of every window, one manager at a time,
// no backpressure. The first thing to run on a new integration.
class fab_smoke_test extends fab_base_test;
  `uvm_component_utils(fab_smoke_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction

  function void configure();
    knobs(100, 1, 1, 0, 1, 0);
  endfunction

  task body();
    int unsigned ms[$];
    active_mgrs(ms);
    foreach (ms[k]) begin
      fab_item items[$];
      items.delete();    // some simulators keep block-local queues between iterations
      foreach (regions[i]) begin
        items.push_back(mk(regions[i].lo[31:0], 1, cfg.ports[ms[k]].id_width, 1));
        items.push_back(mk(regions[i].lo[31:0], 0, cfg.ports[ms[k]].id_width, 1));
      end
      `uvm_info("TEST", $sformatf("smoke: %s, %0d requests (managers: %p)", cfg.ports[ms[k]].name,
                items.size(), ms), UVM_MEDIUM)
      run_list(ms[k], items);
      drain();
    end
  endtask
endclass

// Every manager reads and writes the first and last word of every window, all
// managers at once, with backpressure; then every reachable path must have been used.
class fab_paths_test extends fab_base_test;
  `uvm_component_utils(fab_paths_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction

  function void configure();
    knobs(60, 1, 4, 0, 2, 2);
  endfunction

  task body();
    int unsigned ms[$];
    active_mgrs(ms);
    foreach (ms[k]) begin
      automatic int unsigned p = ms[k];
      automatic fab_item items[$];
      items.delete();
      foreach (regions[i]) begin
        bit [31:0] last = (regions[i].hi[31:0] - 4) & ~32'h3;
        items.push_back(mk(regions[i].lo[31:0], 1, cfg.ports[p].id_width, $urandom_range(2)));
        items.push_back(mk(regions[i].lo[31:0], 0, cfg.ports[p].id_width, $urandom_range(2)));
        items.push_back(mk(last, 1, cfg.ports[p].id_width, $urandom_range(2)));
        items.push_back(mk(last, 0, cfg.ports[p].id_width, $urandom_range(2)));
      end
      items.shuffle();
      fork run_list(p, items); join_none
    end
    wait fork;
  endtask

  function void check_phase(uvm_phase phase);
    check_paths(regions);
  endfunction
endclass

// Random traffic with random timing on every port.
class fab_random_test extends fab_base_test;
  `uvm_component_utils(fab_random_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction

  function void configure();
    foreach (cfg.ports[i]) begin
      cfg.ports[i].gnt_pct  = $urandom_range(100, 30);
      cfg.ports[i].lat_min  = 1;
      cfg.ports[i].lat_max  = $urandom_range(8, 1);
      cfg.ports[i].err_pct  = 10;
      cfg.ports[i].max_out  = $urandom_range(4, 1);
      cfg.ports[i].idle_max = $urandom_range(4);
    end
  endfunction

  task body();
    run_random(n, regions);
  endtask

  function void check_phase(uvm_phase phase);
    check_paths(regions);
  endfunction
endclass

// Heavy backpressure and long latencies with several requests in flight, so the
// FIFOs inside the muxes and demuxes fill up.
class fab_stress_test extends fab_base_test;
  `uvm_component_utils(fab_stress_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction

  function void configure();
    knobs(15, 1, 20, 5, 4, 0);
  endfunction

  task body();
    run_random(n / 2, regions);
  endtask
endclass

// All managers hammer one destination at a time, back to back: arbitration.
// Every manager must get through (no starvation, no deadlock).
class fab_contention_test extends fab_base_test;
  `uvm_component_utils(fab_contention_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction

  function void configure();
    knobs(50, 1, 3, 0, 4, 0);
  endfunction

  task body();
    foreach (regions[i]) begin
      fab_region_t one[$];
      one.push_back(regions[i]);
      `uvm_info("TEST", $sformatf("all managers -> %s", regions[i].name), UVM_MEDIUM)
      run_random(40, one);
      drain();
    end
  endtask
endclass

// Error responses: subordinates answer err half the time, and a third of the
// traffic goes to holes in the map. err must come back to the right manager.
class fab_err_test extends fab_base_test;
  `uvm_component_utils(fab_err_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction

  function void configure();
    knobs(70, 1, 4, 50, 2, 1);
  endfunction

  task body();
    fab_region_t holes[$];
    foreach (regions[i]) if (regions[i].hole) holes.push_back(regions[i]);
    fork
      run_random(n / 2, regions);
    join
    if (holes.size() > 0) run_random(n / 4, holes);
  endtask
endclass


// No bench traffic: every port is watched while something outside UVM (software on
// the real core, a JTAG loader, ...) drives the chip. Ends when the testbench sets
// obi_fab_pkg::stim_done (or +FAB_MAX_CYCLES=<n>, default 5000000, runs out).
class fab_passive_test extends fab_base_test;
  `uvm_component_utils(fab_passive_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction

  task body();
    virtual obi_fab_if v = cfg.ports[0].vif;
    longint unsigned max_cycles = 5000000, t;
    void'($value$plusargs("FAB_MAX_CYCLES=%d", max_cycles));
    while (!stim_done) begin
      @(posedge v.clk);
      if (++t == max_cycles) begin
        `uvm_error("TEST", $sformatf("stimulus did not finish within %0d cycles", max_cycles))
        break;
      end
    end
  endtask
endclass
