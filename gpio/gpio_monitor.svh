// Publishes the pads every clock cycle after reset. Counts clock edges the same
// way as the OBI monitor, so cycle stamps from both can be compared.
class gpio_monitor extends uvm_monitor;
  `uvm_component_utils(gpio_monitor)

  virtual gpio_if vif;
  uvm_analysis_port #(gpio_sample) ap;
  longint unsigned cycle;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  task run_phase(uvm_phase phase);
    forever begin
      gpio_sample s;
      @(vif.mon_cb);
      cycle++;
      if (vif.rst_n !== 1'b1) continue;
      s = gpio_sample::type_id::create("s");
      s.cycle   = cycle;
      s.gpio_i  = vif.mon_cb.gpio_i;
      s.gpio_o  = vif.mon_cb.gpio_o;
      s.gpio_oe = vif.mon_cb.gpio_oe;
      s.irq     = vif.mon_cb.irq;
      if ($isunknown({vif.mon_cb.gpio_o, vif.mon_cb.gpio_oe, vif.mon_cb.irq}))
        `uvm_error("GPIO_MON", "X/Z on gpio_o, gpio_out_en_o or interrupt_o")
      ap.write(s);
    end
  endtask
endclass
