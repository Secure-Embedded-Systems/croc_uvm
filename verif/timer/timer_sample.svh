class timer_sample extends uvm_sequence_item;
  `uvm_object_utils(timer_sample)
  longint unsigned cycle;
  bit              expired, overflow;
  function new(string name = "timer_sample");
    super.new(name);
  endfunction
endclass

class timer_monitor extends uvm_monitor;
  `uvm_component_utils(timer_monitor)
  virtual timer_if vif;
  uvm_analysis_port #(timer_sample) ap;
  longint unsigned cycle;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  task run_phase(uvm_phase phase);
    forever begin
      timer_sample s;
      @(vif.mon_cb);
      cycle++;
      if (vif.rst_n !== 1'b1) continue;
      s = timer_sample::type_id::create("s");
      s.cycle    = cycle;
      s.expired  = vif.mon_cb.expired;
      s.overflow = vif.mon_cb.overflow;
      if ($isunknown({vif.mon_cb.expired, vif.mon_cb.overflow}))
        `uvm_error("TIMER_MON", "X/Z on expired_o or overflow_o")
      ap.write(s);
    end
  endtask
endclass
