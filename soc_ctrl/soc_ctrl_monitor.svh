class soc_ctrl_sample extends uvm_sequence_item;
  `uvm_object_utils(soc_ctrl_sample)
  longint unsigned cycle;
  bit              fetch_en, sram_dly;
  function new(string name = "soc_ctrl_sample");
    super.new(name);
  endfunction
endclass

// Publishes fetch_en_o / sram_dly_o every clock after reset.
// Counts clock edges the same way as the OBI monitor.
class soc_ctrl_monitor extends uvm_monitor;
  `uvm_component_utils(soc_ctrl_monitor)
  virtual soc_ctrl_if vif;
  uvm_analysis_port #(soc_ctrl_sample) ap;
  longint unsigned cycle;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  task run_phase(uvm_phase phase);
    forever begin
      soc_ctrl_sample s;
      @(vif.mon_cb);
      cycle++;
      if (vif.rst_n !== 1'b1) continue;
      s = soc_ctrl_sample::type_id::create("s");
      s.cycle    = cycle;
      s.fetch_en = vif.mon_cb.fetch_en;
      s.sram_dly = vif.mon_cb.sram_dly;
      if ($isunknown({vif.mon_cb.fetch_en, vif.mon_cb.sram_dly}))
        `uvm_error("SOC_CTRL_MON", "X/Z on fetch_en_o or sram_dly_o")
      ap.write(s);
    end
  endtask
endclass
