class fab_env extends uvm_env;
  `uvm_component_utils(fab_env)

  fab_env_cfg               cfg;
  fab_monitor               mons[int];
  uvm_sequencer #(fab_item) sqrs[int];
  fab_mgr_driver            drvs[int];
  fab_sbr_responder         rsps[int];
  fab_scoreboard            sbs[$];

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    if (!uvm_config_db#(fab_env_cfg)::get(this, "", "fab_cfg", cfg))
      `uvm_fatal("FAB_ENV", "no fab_env_cfg in the config_db (the testbench sets \"fab_cfg\")")
    foreach (cfg.ports[i]) begin
      fab_port_cfg p = cfg.ports[i];
      if (!uvm_config_db#(virtual obi_fab_if)::get(this, "", {"vif_", p.name}, p.vif))
        `uvm_fatal("FAB_ENV", $sformatf("port %s has no virtual interface (config_db \"vif_%s\")", p.name, p.name))
      mons[i]      = fab_monitor::type_id::create({"mon_", p.name}, this);
      mons[i].vif  = p.vif;
      mons[i].port = i;
      if (p.active && !uvm_config_db#(virtual obi_fab_drv_if)::get(this, "", {"drv_", p.name}, p.dvif))
        `uvm_fatal("FAB_ENV", $sformatf("active port %s has no obi_fab_drv_if (config_db \"drv_%s\")", p.name, p.name))
      if (p.active && p.is_mgr) begin
        sqrs[i]      = uvm_sequencer#(fab_item)::type_id::create({"sqr_", p.name}, this);
        drvs[i]      = fab_mgr_driver::type_id::create({"drv_", p.name}, this);
        drvs[i].vif  = p.vif;
        drvs[i].dvif = p.dvif;
        drvs[i].cfg  = p;
      end
      if (p.active && !p.is_mgr) begin
        rsps[i]      = fab_sbr_responder::type_id::create({"rsp_", p.name}, this);
        rsps[i].vif  = p.vif;
        rsps[i].dvif = p.dvif;
        rsps[i].cfg  = p;
      end
    end
    foreach (cfg.fabrics[k]) begin
      fab_scoreboard sb = fab_scoreboard::type_id::create({"sb_", cfg.fabrics[k].name}, this);
      sb.setup(cfg.fabrics[k], cfg);
      sbs.push_back(sb);
    end
  endfunction

  function void connect_phase(uvm_phase phase);
    foreach (drvs[i]) drvs[i].seq_item_port.connect(sqrs[i].seq_item_export);
    foreach (cfg.fabrics[k]) begin
      foreach (cfg.fabrics[k].mgr_ports[j]) mons[cfg.fabrics[k].mgr_ports[j]].sbs.push_back(sbs[k]);
      foreach (cfg.fabrics[k].sbr_ports[j]) mons[cfg.fabrics[k].sbr_ports[j]].sbs.push_back(sbs[k]);
    end
  endfunction

  function void start_of_simulation_phase(uvm_phase phase);
    foreach (cfg.fabrics[k]) begin
      `uvm_info("FAB_ENV", cfg.fabrics[k].sprint_map(), UVM_LOW)
      if (cfg.fabrics[k].map_check)
        void'(cfg.fabrics[k].check_map(cfg.fabrics[k].map_owner, cfg.fabrics[k].map_lo,
                                       cfg.fabrics[k].map_hi));
    end
    `uvm_info("FAB_ENV", cfg.sprint_regions(), UVM_MEDIUM)
  endfunction

  function bit idle();
    return busy_reason() == "";
  endfunction

  // What is still busy ("" when everything is idle); printed if a test fails to drain.
  function string busy_reason();
    foreach (drvs[i]) if (!drvs[i].idle())
      return $sformatf("driver %s (%0d queued, %0d outstanding)", cfg.ports[i].name,
                       drvs[i].q.size() + (drvs[i].cur != null), drvs[i].outstanding);
    foreach (sbs[k]) if (!sbs[k].idle()) return $sformatf("scoreboard %s", sbs[k].f.name);
    foreach (cfg.checker_names[i])
      if (chk_pending.exists(cfg.checker_names[i]) && chk_pending[cfg.checker_names[i]] != 0)
        return $sformatf("checker %s (%0d outstanding)", cfg.checker_names[i], chk_pending[cfg.checker_names[i]]);
    return "";
  endfunction

  function void check_phase(uvm_phase phase);
    foreach (cfg.checker_names[i]) begin
      string n = cfg.checker_names[i];
      if (!chk_pending.exists(n))
        `uvm_error("FAB_ENV", $sformatf("no obi_fab_checker named \"%s\" is instantiated in the testbench", n))
      else if (chk_pending[n] != 0 && !chk_disabled.exists(n))
        `uvm_error("OBI_NOT_IDLE", $sformatf("[%s] %0d request(s) never got a response, oldest: %s",
                   n, chk_pending[n], chk_oldest[n]))
    end
  endfunction

  function void report_phase(uvm_phase phase);
    string s = "per-port traffic (obi_fab_checker):\n";
    foreach (cfg.checker_names[i]) begin
      string n = cfg.checker_names[i];
      if (chk_summary.exists(n))
        s = {s, $sformatf("    %-20s %s %s  %s\n", n, cfg.ports[i].is_mgr ? "mgr" : "sbr",
                          cfg.ports[i].active ? "bench" : "DUT  ", chk_summary[n])};
    end
    `uvm_info("FAB_ENV", s, UVM_LOW)
  endfunction
endclass
