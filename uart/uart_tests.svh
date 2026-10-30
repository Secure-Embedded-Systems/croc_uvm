// Register offsets (16550 layout, 4-byte stride). Base address as in the Croc SoC.
localparam bit [31:0] UART_BASE = 32'h0300_2000;
localparam bit [31:0] RBR_THR_DLL = UART_BASE + 'h00;
localparam bit [31:0] IER_DLM     = UART_BASE + 'h04;
localparam bit [31:0] ISR_FCR     = UART_BASE + 'h08;
localparam bit [31:0] LCR         = UART_BASE + 'h0C;
localparam bit [31:0] MCR         = UART_BASE + 'h10;
localparam bit [31:0] LSR         = UART_BASE + 'h14;
localparam bit [31:0] MSR         = UART_BASE + 'h18;
localparam bit [31:0] SPR         = UART_BASE + 'h1C;

localparam bit [7:0] LSR_DR       = 8'h01;
localparam bit [7:0] LSR_THRE     = 8'h20;
localparam bit [7:0] LSR_TEMT     = 8'h40;

// ============================================================================
class uart_base_test extends uvm_test;
  `uvm_component_utils(uart_base_test)

  uart_env env;
  obi_bus  bus;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    env = uart_env::type_id::create("env", this);
  endfunction

  function void end_of_elaboration_phase(uvm_phase phase);
    bus = env.bus;
  endfunction

  task run_phase(uvm_phase phase);
    phase.raise_objection(this);
    wait (env.vif.rst_n === 1'b1);
    wait_cycles(5);
    body();
    wait_cycles(4 * env.cfg.bit_cycles + 20);  // let the monitors finish the last character
    phase.drop_objection(this);
  endtask

  virtual task body();
  endtask

  task wait_cycles(int unsigned n);
    repeat (n) @(posedge env.vif.clk);
  endtask

  // Divisor, line format (LCR value without DLAB), FIFOs on with RX trigger level 1.
  task configure(bit [15:0] div, bit [7:0] fmt);
    bus.wr(LCR, 8'h80);              // DLAB = 1
    bus.wr(RBR_THR_DLL, div[7:0]);
    bus.wr(IER_DLM,     div[15:8]);
    bus.wr(LCR, fmt & 8'h7F);        // DLAB = 0, format
    bus.wr(ISR_FCR, 8'h07);          // enable and reset both FIFOs
    wait_cycles(2);
    `uvm_info("TEST", $sformatf("Configured UART: %s", env.cfg.convert2string()), UVM_LOW)
  endtask

  task wait_lsr(bit [7:0] bits, int unsigned max_polls = 20000);
    bit [31:0] d;
    repeat (max_polls) begin
      bus.rd(LSR, d);
      if ((d[7:0] & bits) == bits) return;
    end
    `uvm_fatal("TEST", $sformatf("Timeout waiting for LSR bits %02h (last LSR=%02h)", bits, d[7:0]))
  endtask

  // Reads n characters from RHR, polling LSR.DR before each one.
  task receive(int unsigned n);
    bit [31:0] d;
    repeat (n) begin
      wait_lsr(LSR_DR);
      bus.rd(RBR_THR_DLL, d);
    end
  endtask

  // Waits until the transmitter is empty, then keeps txd idle for 4 bit times so
  // the next burst is not mistaken for a back-to-back character.
  // Waits for the scoreboard to have seen every written character on txd (so the
  // test does not depend on how quickly LSR updates), then for LSR.TEMT.
  task wait_tx_idle();
    int unsigned n = 0;
    while (env.sb.exp_tx.size() != 0) begin
      wait_cycles(1);
      if (++n > 40 * 16 * env.cfg.bit_cycles) begin
        `uvm_error("TEST", $sformatf("%0d character(s) never left the transmitter", env.sb.exp_tx.size()))
        break;
      end
    end
    wait_lsr(LSR_TEMT);
    wait_cycles(4 * env.cfg.bit_cycles);
  endtask

  // Writes a burst of random characters to THR (at most 16, the TX FIFO depth).
  task send_burst(int unsigned n);
    repeat (n) bus.wr(RBR_THR_DLL, $urandom());
  endtask

  function bit [7:0] random_format();
    return $urandom() & 8'h3F;   // word length, stop bits, parity enable/even/stick
  endfunction

  function void report_phase(uvm_phase phase);
    uvm_report_server rs = uvm_report_server::get_server();
    int n = rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL);
    `uvm_info("RESULT", (n == 0) ? "*** TEST PASSED ***" : $sformatf("*** TEST FAILED (%0d errors) ***", n), UVM_NONE)
  endfunction
endclass

// ============================================================================
// Reads every register straight out of reset.
class uart_reset_test extends uart_base_test;
  `uvm_component_utils(uart_reset_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction

  task body();
    bit [31:0] d;
    // DLAB = 0 view (IER, LCR, MCR, SPR checked by the scoreboard)
    bus.rd(IER_DLM, d);
    bus.rd(ISR_FCR, d);
    if (d[7:0] !== 8'hC1) `uvm_error("TEST", $sformatf("ISR reset value %02h, expected C1", d[7:0]))
    bus.rd(LCR, d);
    bus.rd(MCR, d);
    bus.rd(LSR, d);
    if (d[7:0] !== 8'h60) `uvm_error("TEST", $sformatf("LSR reset value %02h, expected 60", d[7:0]))
    bus.rd(MSR, d);
    bus.rd(SPR, d);
    // DLAB = 1 view (DLL = 1, DLM = 0 checked by the scoreboard)
    bus.wr(LCR, 8'h80);
    bus.rd(RBR_THR_DLL, d);
    bus.rd(IER_DLM, d);
    bus.wr(LCR, 8'h00);
  endtask
endclass

// ============================================================================
// Random register reads/writes with DLAB toggling, partial byte enables and
// accesses to read-only offsets. The scoreboard checks every response.
class uart_reg_test extends uart_base_test;
  `uvm_component_utils(uart_reg_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction

  task body();
    bit [31:0] d;
    bit [31:0] wd;
    bit [3:0]  be;
    bit [2:0]  off;
    bit        dlab = 0;
    repeat (300) begin
      off = $urandom_range(0, 7);
      if ($urandom_range(0, 1)) begin
        // Never write THR here: that would transmit with a random line setup.
        if (off == 0 && !dlab) continue;
        wd = $urandom();
        be = $urandom_range(1, 15);
        if (off == 3) wd[6] = 1'b0;   // LCR.set_break would hold txd low (a "character" on the line)
        bus.wr(UART_BASE + {off, 2'b00}, wd, be);
        if (off == 3 && be[0]) dlab = wd[7];
      end else begin
        bus.rd(UART_BASE + {off, 2'b00}, d);
      end
    end
    bus.wr(LCR, 8'h03);
  endtask
endclass

// ============================================================================
// Transmit: random formats and divisors, bursts into the TX FIFO.
class uart_tx_test extends uart_base_test;
  `uvm_component_utils(uart_tx_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction

  task body();
    repeat (4) begin
      configure($urandom_range(2, 4), random_format());
      repeat (4) begin
        send_burst($urandom_range(1, 8));
        wait_tx_idle();
      end
    end
  endtask
endclass

// ============================================================================
// Receive: random formats, characters driven into rxd and read from RHR.
class uart_rx_test extends uart_base_test;
  `uvm_component_utils(uart_rx_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction

  task body();
    repeat (4) begin
      uart_frames_seq s = uart_frames_seq::type_id::create("s");
      s.n = 12;
      configure($urandom_range(2, 4), random_format());
      fork
        s.start(env.ser.sqr);
        receive(s.n);
      join
    end
  endtask
endclass

// ============================================================================
// Transmit and receive at the same time.
class uart_duplex_test extends uart_base_test;
  `uvm_component_utils(uart_duplex_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction

  task body();
    uart_frames_seq s = uart_frames_seq::type_id::create("s");
    s.n = 16;
    configure(3, 8'h03);
    fork
      s.start(env.ser.sqr);
      receive(s.n);
      repeat (4) begin
        send_burst(4);
        wait_tx_idle();
      end
    join
  endtask
endclass

// ============================================================================
// MCR.loopback: THR data must come back through RHR and txd must stay high.
class uart_loopback_test extends uart_base_test;
  `uvm_component_utils(uart_loopback_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction

  task body();
    configure(2, 8'h03);
    bus.wr(MCR, 8'h10);
    repeat (4) begin
      int unsigned n = $urandom_range(1, 8);
      send_burst(n);
      receive(n);
    end
    bus.wr(MCR, 8'h00);
  endtask
endclass

// ============================================================================
// Back-to-back characters with LCR[2] = 0 and 1. In a 16550, LCR[2] = 0 means
// 1 stop bit and 1 means 2 stop bits (1.5 for 5-bit words). The scoreboard
// measures the stop time between consecutive characters on txd.
class uart_stop_bits_test extends uart_base_test;
  `uvm_component_utils(uart_stop_bits_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction

  task body();
    bit [7:0] fmts[4] = '{8'h03, 8'h07, 8'h00, 8'h04};   // 8N1, 8N2, 5N1, 5N1.5
    foreach (fmts[i]) begin
      configure(2, fmts[i]);
      send_burst(4);
      wait_tx_idle();
    end
  endtask
endclass

// ============================================================================
// Interrupt line and ISR codes for THR-empty and received-data interrupts.
class uart_irq_test extends uart_base_test;
  `uvm_component_utils(uart_irq_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction

  task expect_irq(bit exp_irq, bit [7:0] exp_isr, string what);
    bit [31:0] d;
    wait_cycles(4);
    if (env.vif.irq !== exp_irq)
      `uvm_error("TEST", $sformatf("%s: irq=%0b, expected %0b", what, env.vif.irq, exp_irq))
    bus.rd(ISR_FCR, d);
    if (d[7:0] !== exp_isr)
      `uvm_error("TEST", $sformatf("%s: ISR=%02h, expected %02h", what, d[7:0], exp_isr))
  endtask

  task body();
    uart_frames_seq s = uart_frames_seq::type_id::create("s");
    bit [31:0] d;
    int unsigned n;
    configure(2, 8'h03);

    bus.wr(IER_DLM, 8'h00);
    expect_irq(0, 8'hC1, "all interrupts disabled");

    bus.wr(IER_DLM, 8'h02);                 // THR empty
    expect_irq(1, 8'hC2, "THR empty enabled, transmitter idle");
    bus.wr(IER_DLM, 8'h00);
    expect_irq(0, 8'hC1, "THR empty disabled again");

    bus.wr(IER_DLM, 8'h01);                 // received data available
    s.n = 1;
    s.start(env.ser.sqr);
    n = 0;
    while (env.vif.irq !== 1'b1 && n < 50 * env.cfg.bit_cycles) begin
      wait_cycles(1);
      n++;
    end
    expect_irq(1, 8'hC4, "character received");
    bus.rd(RBR_THR_DLL, d);
    expect_irq(0, 8'hC1, "after reading RHR");
    bus.wr(IER_DLM, 8'h00);
  endtask
endclass

// ============================================================================
// Receive with the FIFOs disabled (FCR = 0): RHR is a single holding register.
// After each character, LSR must report data ready and no error/break bits.
class uart_rx_nofifo_test extends uart_base_test;
  `uvm_component_utils(uart_rx_nofifo_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction

  task body();
    bit [31:0] d;
    configure(2, 8'h03);
    bus.wr(ISR_FCR, 8'h00);                 // FIFOs off
    repeat (6) begin
      uart_frames_seq s = uart_frames_seq::type_id::create("s");
      s.n = 1;
      s.start(env.ser.sqr);
      wait_lsr(LSR_DR);
      wait_cycles(2 * env.cfg.bit_cycles);
      bus.rd(LSR, d);
      if (d[4:1] !== 4'b0000)
        `uvm_error("TEST", $sformatf("LSR=%02h after a clean character: break=%0b frame=%0b parity=%0b overrun=%0b",
                   d[7:0], d[4], d[3], d[2], d[1]))
      bus.rd(RBR_THR_DLL, d);
    end
  endtask
endclass

// ============================================================================
// 16550: writing THR clears LSR.THRE (and TEMT) right away, so software that
// writes a character and then polls TEMT cannot see "idle" too early.
class uart_lsr_test extends uart_base_test;
  `uvm_component_utils(uart_lsr_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction

  task body();
    bit [31:0] d;
    configure(4, 8'h03);
    repeat (5) begin
      bus.wr(RBR_THR_DLL, $urandom());
      bus.rd(LSR, d);
      if (d[6:5] !== 2'b00)
        `uvm_error("TEST", $sformatf("LSR=%02h right after a THR write: THRE=%0b TEMT=%0b, expected both 0",
                   d[7:0], d[5], d[6]))
      wait_tx_idle();
    end
  endtask
endclass
