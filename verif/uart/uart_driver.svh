// Drives characters into the DUT's rxd pin using the current uart_cfg format.
class uart_driver extends uvm_driver #(uart_frame);
  `uvm_component_utils(uart_driver)

  virtual uart_if vif;
  uart_cfg        cfg;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  task run_phase(uvm_phase phase);
    vif.rxd <= 1'b1;
    @(posedge vif.rst_n);
    forever begin
      seq_item_port.get_next_item(req);
      drive_frame(req);
      seq_item_port.item_done();
    end
  endtask

  task put(bit v, int unsigned cycles);
    vif.drv_cb.rxd <= v;
    repeat (cycles) @(vif.drv_cb);
  endtask

  task drive_frame(uart_frame f);
    int unsigned b = cfg.bit_cycles;
    put(1'b1, f.gap_bits * b);
    put(1'b0, b);                                           // start
    for (int i = 0; i < cfg.word_len; i++) put(f.data[i], b); // data, LSB first
    if (cfg.par_en) put(cfg.parity(f.data), b);              // parity
    put(1'b1, (cfg.stop_half_bits() * b + 1) / 2);           // stop
  endtask
endclass
