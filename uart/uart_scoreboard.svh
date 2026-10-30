// Reference model of the UART register interface and data paths.
//  - Shadows IER/LCR/MCR/DLL/DLM/FCR and checks every read and error response.
//  - Bytes written to THR are expected on txd (or back in RHR when MCR.loopback=1).
//  - Characters driven on rxd are expected back, in order, from RHR.
//  - Checks parity, stop bit, and stop time between back-to-back characters on txd.
`uvm_analysis_imp_decl(_obi)
`uvm_analysis_imp_decl(_tx)
`uvm_analysis_imp_decl(_rx)

class uart_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(uart_scoreboard)

  uvm_analysis_imp_obi #(obi_item,   uart_scoreboard) obi_imp;
  uvm_analysis_imp_tx  #(uart_frame, uart_scoreboard) tx_imp;
  uvm_analysis_imp_rx  #(uart_frame, uart_scoreboard) rx_imp;

  uart_cfg cfg;  // shared with the serial agent; updated here from LCR/DLL/DLM writes

  // Shadow registers, at their reset values
  bit [7:0] ier = 8'h00;
  bit [7:0] lcr = 8'h00;
  bit [7:0] mcr = 8'h00;
  bit [7:0] fcr = 8'h00;
  bit [7:0] dll = 8'h01;
  bit [7:0] dlm = 8'h00;

  bit [7:0] exp_tx[$];       // written to THR, not yet seen on txd
  uart_cfg  exp_tx_fmt[$];   // line format at the time of the THR write
  bit [7:0] exp_rx[$];       // seen on rxd (or looped back), not yet read from RHR

  int unsigned n_reg_checks, n_tx_ok, n_rx_ok, n_stop_checks;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    obi_imp = new("obi_imp", this);
    tx_imp  = new("tx_imp", this);
    rx_imp  = new("rx_imp", this);
  endfunction

  function void update_baud();
    int unsigned div = {dlm, dll};
    cfg.bit_cycles = 16 * div;
    if (div < 2)
      `uvm_info("UART_SB", $sformatf("Divisor %0d: the baud generator only runs for divisors >= 2", div), UVM_MEDIUM)
  endfunction

  // ---------------------------------------------------------------- OBI side
  function void write_obi(obi_item it);
    bit [2:0] off  = it.addr[4:2];
    bit       dlab = lcr[7];
    bit [7:0] wd   = it.wdata[7:0];
    if (it.we) check_write(it, off, dlab, wd);
    else       check_read(it, off, dlab);
  endfunction

  function void check_write(obi_item it, bit [2:0] off, bit dlab, bit [7:0] wd);
    bit exp_err = 0;
    if (it.be[0]) begin   // the UART only acts on writes that enable byte 0
      case (off)
        3'd0: if (dlab) begin dll = wd; update_baud(); end
              else      push_thr(wd);
        3'd1: if (dlab) begin dlm = wd; update_baud(); end
              else      ier = wd;
        3'd2: begin
                fcr = wd;
                if (wd[1]) exp_rx.delete();                         // RX FIFO reset
                if (wd[2] && exp_tx.size()) begin                   // TX FIFO reset
                  `uvm_info("UART_SB", "TX FIFO reset: dropping queued characters", UVM_MEDIUM)
                  exp_tx.delete(); exp_tx_fmt.delete();
                end
              end
        3'd3: begin lcr = wd; cfg.set_from_lcr(wd); end
        3'd4: mcr = wd;
        3'd5, 3'd6: exp_err = 1;   // LSR / MSR are read-only
        3'd7: ;                    // scratch register: not implemented, writes ignored
      endcase
    end
    if (it.err !== exp_err)
      `uvm_error("UART_SB", $sformatf("Write err=%0d, expected %0d (DLAB=%0d): %s",
                 it.err, exp_err, dlab, it.convert2string()))
    n_reg_checks++;
  endfunction

  function void push_thr(bit [7:0] wd);
    uart_cfg fmt = uart_cfg::type_id::create("fmt");
    fmt.copy(cfg);
    wd &= cfg.mask();
    if (mcr[4]) begin
      exp_rx.push_back(wd);   // loopback: comes straight back to RHR, txd stays idle
    end else begin
      exp_tx.push_back(wd);
      exp_tx_fmt.push_back(fmt);
    end
  endfunction

  function void check_read(obi_item it, bit [2:0] off, bit dlab);
    bit       exp_err   = 0;
    bit       check_val = 1;
    bit [7:0] exp       = 0;
    string    name;
    if (!dlab) begin
      case (off)
        3'd0: begin
                name = "RHR";
                if (exp_rx.size() == 0) check_val = 0;   // nothing received: value undefined
                else begin
                  exp = exp_rx.pop_front();
                  n_rx_ok++;
                end
              end
        3'd1: begin name = "IER"; exp = ier; end
        3'd2: begin
                name = "ISR"; check_val = 0;              // dynamic; check the fixed bits only
                if (it.rdata[7:4] !== 4'hC)
                  `uvm_error("UART_SB", $sformatf("ISR[7:4]=%h, expected C (16550A FIFOs)", it.rdata[7:4]))
              end
        3'd3: begin name = "LCR"; exp = lcr; end
        3'd4: begin name = "MCR"; exp = mcr; end
        3'd5: begin name = "LSR"; check_val = 0; end   // dynamic, checked by the tests
        3'd6: begin name = "MSR"; check_val = 0; end
        3'd7: begin name = "SPR"; exp = 8'h00; end     // not implemented, reads 0
      endcase
    end else begin
      case (off)
        3'd0: begin name = "DLL"; exp = dll; end
        3'd1: begin name = "DLM"; exp = dlm; end
        default: begin name = "DLAB=1 other"; exp_err = 1; check_val = 0; end
      endcase
    end

    if (it.err !== exp_err)
      `uvm_error("UART_SB", $sformatf("%s read err=%0d, expected %0d: %s",
                 name, it.err, exp_err, it.convert2string()))
    if (check_val && it.rdata !== {24'h0, exp})
      `uvm_error("UART_SB", $sformatf("%s read %08h, expected %08h", name, it.rdata, {24'h0, exp}))
    n_reg_checks++;
  endfunction

  // ---------------------------------------------------------------- serial side
  function void write_tx(uart_frame f);
    bit [7:0] exp;
    uart_cfg  fmt;
    if (exp_tx.size() == 0) begin
      `uvm_error("UART_SB", $sformatf("Unexpected character on txd: %s%s", f.convert2string(),
                 mcr[4] ? " (MCR.loopback=1, txd must stay idle)" : ""))
      return;
    end
    exp = exp_tx.pop_front();
    fmt = exp_tx_fmt.pop_front();
    if (f.data !== exp)
      `uvm_error("UART_SB", $sformatf("txd data %02h, expected %02h [%s]", f.data, exp, fmt.convert2string()))
    else n_tx_ok++;
    if (!f.parity_ok)
      `uvm_error("UART_SB", $sformatf("txd parity bit %0d wrong for data %02h [%s]",
                 f.parity_bit, f.data, fmt.convert2string()))
    if (!f.stop_ok)
      `uvm_error("UART_SB", $sformatf("txd stop bit low for data %02h [%s]", f.data, fmt.convert2string()))
    if (f.stop_cycles >= 0) check_stop_time(f, fmt);
  endfunction

  // The next character followed immediately, so the high time between them is the
  // stop time the DUT generated. Compare it with LCR[2] (16550: 0 -> 1 bit, 1 -> 2 / 1.5).
  function void check_stop_time(uart_frame f, uart_cfg fmt);
    int exp_cyc = (fmt.stop_half_bits() * fmt.bit_cycles) / 2;
    int tol     = (fmt.stop_half_bits() == 3) ? fmt.bit_cycles / 2 : fmt.bit_cycles / 4;
    int diff    = f.stop_cycles - exp_cyc;
    n_stop_checks++;
    if (diff < -tol || diff > tol)
      `uvm_error("UART_STOP", $sformatf("Stop time %0d cycles (%0.2f bits), expected %0.1f bits for LCR[2]=%0d [%s]",
                 f.stop_cycles, real'(f.stop_cycles) / fmt.bit_cycles, fmt.stop_half_bits() / 2.0,
                 fmt.stop_bits, fmt.convert2string()))
  endfunction

  function void write_rx(uart_frame f);
    if (mcr[4]) return;  // loopback: rxd is disconnected inside the DUT
    if (!f.parity_ok || !f.stop_ok)
      `uvm_warning("UART_SB", "Errored character driven on rxd; not expecting it in RHR")
    else
      exp_rx.push_back(f.data & f.fmt.mask());
  endfunction

  // ---------------------------------------------------------------- end of test
  function void check_phase(uvm_phase phase);
    if (exp_tx.size())
      `uvm_error("UART_SB", $sformatf("%0d character(s) written to THR never appeared on txd", exp_tx.size()))
    if (exp_rx.size())
      `uvm_error("UART_SB", $sformatf("%0d received character(s) were never read from RHR", exp_rx.size()))
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("UART_SB", $sformatf("Checked: %0d register accesses, %0d txd chars, %0d RHR chars, %0d stop times",
              n_reg_checks, n_tx_ok, n_rx_ok, n_stop_checks), UVM_LOW)
  endfunction
endclass
