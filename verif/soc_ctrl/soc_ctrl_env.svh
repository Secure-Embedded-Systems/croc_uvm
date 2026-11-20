class soc_ctrl_env extends uvm_env;
  `uvm_component_utils(soc_ctrl_env)

  obi_agent           obi;
  soc_ctrl_monitor    mon;
  soc_ctrl_scoreboard sb;
  obi_bus             bus;
  virtual soc_ctrl_if vif;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    obi_agent_cfg ocfg = obi_agent_cfg::type_id::create("ocfg");
    ocfg.id_width = croc_pkg::SbrObiCfg.IdWidth;
    uvm_config_db#(obi_agent_cfg)::set(this, "obi", "cfg", ocfg);
    if (!uvm_config_db#(virtual soc_ctrl_if)::get(this, "", "vif", vif))
      `uvm_fatal("SOC_CTRL_ENV", "No virtual soc_ctrl_if")
    obi = obi_agent::type_id::create("obi", this);
    mon = soc_ctrl_monitor::type_id::create("mon", this);
    sb  = soc_ctrl_scoreboard::type_id::create("sb", this);
    mon.vif = vif;
    bus = obi_bus::type_id::create("bus");
    bus.id_width = croc_pkg::SbrObiCfg.IdWidth;
  endfunction

  function void connect_phase(uvm_phase phase);
    obi.ap.connect(sb.obi_imp);
    mon.ap.connect(sb.smp_imp);
    bus.sqr = obi.sqr;
  endfunction
endclass
