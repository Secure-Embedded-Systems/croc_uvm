// Decodes characters on one serial line (the DUT's txd or rxd).
// Samples each bit in its middle, checks parity and stop bit, and for txd
// measures the stop time when the next character follows immediately.
class uart_monitor extends uvm_monitor;
  `uvm_component_utils(uart_monitor)

  virtual uart_if vif;
  uart_cfg        cfg;
  bit             watch_tx = 1;   // 1: watch txd (DUT output), 0: watch rxd (DUT input)
  uvm_analysis_port #(uart_frame) ap;
  longint unsigned cycle;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  function logic line();
    return watch_tx ? vif.mon_cb.txd : vif.mon_cb.rxd;
  endfunction

  task tick(int unsigned n = 1);
    repeat (n) begin
      @(vif.mon_cb);
      cycle++;
    end
  endtask

  task run_phase(uvm_phase phase);
    bit have_start = 0;
    wait (vif.rst_n === 1'b1);
    forever begin
      uart_frame       f;
      uart_cfg         fmt;
      longint unsigned s;
      int unsigned     b;
      logic            v;

      if (!have_start) begin
        do tick(); while (line() !== 1'b0);
      end
      have_start = 0;
      s   = cycle;
      fmt = uart_cfg::type_id::create("fmt");
      fmt.copy(cfg);
      b   = fmt.bit_cycles;

      tick(b / 2);                     // middle of the start bit
      if (line() !== 1'b0) begin
        `uvm_warning("UART_MON", $sformatf("%s: glitch, start bit not low at its middle",
                     watch_tx ? "txd" : "rxd"))
        continue;
      end

      f = uart_frame::type_id::create("f");
      f.fmt         = fmt;
      f.start_cycle = s;
      f.data        = '0;
      for (int i = 0; i < fmt.word_len; i++) begin
        tick(b);
        v = line();
        if ($isunknown(v)) `uvm_error("UART_MON", "X/Z on the serial line")
        f.data[i] = v;
      end
      f.parity_ok = 1;
      if (fmt.par_en) begin
        tick(b);
        f.parity_bit = line();
        f.parity_ok  = (f.parity_bit == fmt.parity(f.data));
      end
      tick(b);
      f.stop_ok = (line() === 1'b1);

      // rxd frames are published right away so the scoreboard knows about them
      // before software can read them out of the DUT.
      if (!watch_tx) begin
        ap.write(f);
        continue;
      end

      // txd: look for a following start bit to measure the stop time.
      for (int k = 0; k < 3 * b; k++) begin
        tick();
        if (line() === 1'b0) begin
          have_start = 1;
          break;
        end
      end
      if (have_start) f.stop_cycles = int'(cycle - s) - int'(fmt.frame_bits() * b);
      `uvm_info("UART_MON", $sformatf("txd %s [%s]", f.convert2string(), fmt.convert2string()), UVM_HIGH)
      ap.write(f);
    end
  endtask
endclass
