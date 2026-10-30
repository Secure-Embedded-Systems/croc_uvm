typedef uvm_sequencer #(obi_item) obi_sequencer;

class obi_agent extends uvm_agent;
  `uvm_component_utils(obi_agent)

  obi_agent_cfg  cfg;
  obi_driver     drv;
  obi_monitor    mon;
  obi_sequencer  sqr;
  uvm_analysis_port #(obi_item) ap;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    virtual obi_if vif;
    if (!uvm_config_db#(obi_agent_cfg)::get(this, "", "cfg", cfg))
      cfg = obi_agent_cfg::type_id::create("cfg");
    if (!uvm_config_db#(virtual obi_if)::get(this, "", "vif", vif))
      `uvm_fatal("OBI_AGT", "No virtual obi_if set for this agent")
    if ($test$plusargs("OBI_NO_RID_CHECK")) cfg.check_rid = 0;

    mon = obi_monitor::type_id::create("mon", this);
    mon.vif = vif;
    mon.cfg = cfg;
    if (cfg.is_active == UVM_ACTIVE) begin
      drv = obi_driver::type_id::create("drv", this);
      sqr = obi_sequencer::type_id::create("sqr", this);
      drv.vif = vif;
      drv.cfg = cfg;
    end
  endfunction

  function void connect_phase(uvm_phase phase);
    ap = mon.ap;
    if (cfg.is_active == UVM_ACTIVE) drv.seq_item_port.connect(sqr.seq_item_export);
  endfunction
endclass
