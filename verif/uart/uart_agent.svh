typedef uvm_sequencer #(uart_frame) uart_sequencer;

class uart_agent extends uvm_agent;
  `uvm_component_utils(uart_agent)

  uart_cfg       cfg;
  uart_driver    drv;
  uart_sequencer sqr;
  uart_monitor   tx_mon;  // DUT -> line
  uart_monitor   rx_mon;  // line -> DUT

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    virtual uart_if vif;
    if (!uvm_config_db#(virtual uart_if)::get(this, "", "vif", vif))
      `uvm_fatal("UART_AGT", "No virtual uart_if")
    if (cfg == null) `uvm_fatal("UART_AGT", "cfg must be set by the env before build")
    drv    = uart_driver::type_id::create("drv", this);
    sqr    = uart_sequencer::type_id::create("sqr", this);
    tx_mon = uart_monitor::type_id::create("tx_mon", this);
    rx_mon = uart_monitor::type_id::create("rx_mon", this);
    drv.vif = vif;     drv.cfg = cfg;
    tx_mon.vif = vif;  tx_mon.cfg = cfg;  tx_mon.watch_tx = 1;
    rx_mon.vif = vif;  rx_mon.cfg = cfg;  rx_mon.watch_tx = 0;
  endfunction

  function void connect_phase(uvm_phase phase);
    drv.seq_item_port.connect(sqr.seq_item_export);
  endfunction
endclass

// Sends n random characters into the DUT.
class uart_frames_seq extends uvm_sequence #(uart_frame);
  `uvm_object_utils(uart_frames_seq)
  int unsigned n = 8;

  function new(string name = "uart_frames_seq");
    super.new(name);
  endfunction

  task body();
    repeat (n) begin
      uart_frame f = uart_frame::type_id::create("f");
      start_item(f);
      if (!f.randomize()) `uvm_fatal("UART_SEQ", "randomize failed")
      finish_item(f);
    end
  endtask
endclass
