class uart_env extends uvm_env;
  `uvm_component_utils(uart_env)

  obi_agent       obi;
  uart_agent      ser;
  uart_scoreboard sb;
  uart_cfg        cfg;
  obi_bus         bus;
  virtual uart_if vif;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    obi_agent_cfg ocfg = obi_agent_cfg::type_id::create("ocfg");
    ocfg.id_width = croc_pkg::SbrObiCfg.IdWidth;
    uvm_config_db#(obi_agent_cfg)::set(this, "obi", "cfg", ocfg);
    if (!uvm_config_db#(virtual uart_if)::get(this, "", "vif", vif))
      `uvm_fatal("UART_ENV", "No virtual uart_if")

    cfg = uart_cfg::type_id::create("cfg");
    obi = obi_agent::type_id::create("obi", this);
    ser = uart_agent::type_id::create("ser", this);
    sb  = uart_scoreboard::type_id::create("sb", this);
    ser.cfg = cfg;
    sb.cfg  = cfg;
    bus = obi_bus::type_id::create("bus");
    bus.id_width = croc_pkg::SbrObiCfg.IdWidth;
  endfunction

  function void connect_phase(uvm_phase phase);
    obi.ap.connect(sb.obi_imp);
    ser.tx_mon.ap.connect(sb.tx_imp);
    ser.rx_mon.ap.connect(sb.rx_imp);
    bus.sqr = obi.sqr;
  endfunction
endclass
