// One character on the serial line.
class uart_frame extends uvm_sequence_item;
  `uvm_object_utils(uart_frame)

  rand bit [7:0]    data;
  rand int unsigned gap_bits;    // idle bit times before the start bit (driver)

  // Filled in by the monitor
  bit               parity_bit;
  bit               parity_ok;
  bit               stop_ok;
  int               stop_cycles = -1; // high time before the next start bit; -1 if the line went idle
  longint unsigned  start_cycle;
  uart_cfg          fmt;              // format the frame was decoded with

  constraint c_gap { gap_bits inside {[0:3]}; }

  function new(string name = "uart_frame");
    super.new(name);
  endfunction

  function string convert2string();
    return $sformatf("data=%02h par_ok=%0d stop_ok=%0d stop_cycles=%0d @%0d",
                     data, parity_ok, stop_ok, stop_cycles, start_cycle);
  endfunction
endclass
