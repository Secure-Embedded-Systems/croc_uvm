class clint_sample extends uvm_sequence_item;
  `uvm_object_utils(clint_sample)
  longint unsigned cycle;
  bit              rtc, sw_irq, timer_irq;
  function new(string name = "clint_sample");
    super.new(name);
  endfunction
endclass

// Publishes rtc_i and both interrupt lines every clock after reset.
class clint_monitor extends uvm_monitor;
  `uvm_component_utils(clint_monitor)
  virtual clint_if vif;
  uvm_analysis_port #(clint_sample) ap;
  longint unsigned cycle;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  task run_phase(uvm_phase phase);
    forever begin
      clint_sample s;
      @(vif.mon_cb);
      cycle++;
      if (vif.rst_n !== 1'b1) continue;
      s = clint_sample::type_id::create("s");
      s.cycle     = cycle;
      s.rtc       = vif.mon_cb.rtc;
      s.sw_irq    = vif.mon_cb.sw_irq;
      s.timer_irq = vif.mon_cb.timer_irq;
      if ($isunknown({vif.mon_cb.rtc, vif.mon_cb.sw_irq, vif.mon_cb.timer_irq}))
        `uvm_error("CLINT_MON", "X/Z on rtc_i, software_irq_o or timer_irq_o")
      ap.write(s);
    end
  endtask
endclass
