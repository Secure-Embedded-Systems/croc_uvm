// Pad values seen at one clock edge.
class gpio_sample extends uvm_sequence_item;
  `uvm_object_utils(gpio_sample)
  longint unsigned cycle;
  bit [31:0]       gpio_i, gpio_o, gpio_oe;
  bit              irq;
  function new(string name = "gpio_sample");
    super.new(name);
  endfunction
endclass
