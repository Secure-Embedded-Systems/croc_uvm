class obi_agent_cfg extends uvm_object;
  `uvm_object_utils(obi_agent_cfg)

  uvm_active_passive_enum is_active = UVM_ACTIVE;
  int unsigned id_width  = 1;  // ID width of the DUT port (aid is randomized within it)
  bit          check_rid = 1;  // flag responses whose rid != aid
  int unsigned max_wait  = 1000; // cycles to wait for gnt / rvalid before a fatal error

  function new(string name = "obi_agent_cfg");
    super.new(name);
  endfunction
endclass
