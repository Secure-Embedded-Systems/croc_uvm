class debug_env extends uvm_env;
  `uvm_component_utils(debug_env)

  jtag_driver      jtag;
  dmi_api          dmi;
  obi_agent        hart_obi;   // drives the DM memory port (OBI subordinate)
  hart_emu         hart;
  sba_monitor      sba_mon;    // watches the DM system-bus port (OBI manager)
  sba_mem          mem;
  obi_bus          hart_bus;
  virtual debug_if vif;
  uvm_tlm_analysis_fifo #(obi_item) sba_fifo;   // system-bus transactions, for the tests

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    obi_agent_cfg hcfg = obi_agent_cfg::type_id::create("hcfg");
    virtual sba_if svif;
    hcfg.id_width  = croc_pkg::SbrObiCfg.IdWidth;
    uvm_config_db#(obi_agent_cfg)::set(this, "hart_obi", "cfg", hcfg);
    if (!uvm_config_db#(virtual debug_if)::get(this, "", "vif", vif))
      `uvm_fatal("DEBUG_ENV", "No virtual debug_if")
    if (!uvm_config_db#(virtual sba_if)::get(this, "", "sba_vif", svif))
      `uvm_fatal("DEBUG_ENV", "No virtual obi_if for the system bus")

    jtag     = jtag_driver::type_id::create("jtag", this);
    hart_obi = obi_agent::type_id::create("hart_obi", this);
    hart     = hart_emu::type_id::create("hart", this);
    sba_mon  = sba_monitor::type_id::create("sba_mon", this);
    mem      = sba_mem::type_id::create("mem", this);
    jtag.vif = vif;
    hart.vif = vif;
    mem.vif  = svif;
    sba_mon.vif = svif;

    sba_fifo = new("sba_fifo", this);
    dmi = dmi_api::type_id::create("dmi");
    dmi.jtag = jtag;
    hart_bus = obi_bus::type_id::create("hart_bus");
    hart_bus.id_width = croc_pkg::SbrObiCfg.IdWidth;
    hart.bus = hart_bus;
  endfunction

  function void connect_phase(uvm_phase phase);
    hart_bus.sqr = hart_obi.sqr;
    sba_mon.ap.connect(sba_fifo.analysis_export);
  endfunction
endclass
