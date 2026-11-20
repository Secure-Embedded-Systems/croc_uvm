// Reference model of the GPIO block, run in clock-cycle order.
// OBI transactions and pad samples are merged by cycle stamp, so the model
// state seen by each check is exactly what the RTL had at that point:
//  - gpio_o / gpio_out_en_o are checked every cycle,
//  - every register read and error response is checked,
//  - IN and INTRPT_STATUS reads and the interrupt line are checked once the
//    inputs have been stable for SETTLE cycles (synchronizer latency).
`uvm_analysis_imp_decl(_obi)
`uvm_analysis_imp_decl(_smp)

class gpio_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(gpio_scoreboard)

  uvm_analysis_imp_obi #(obi_item,    gpio_scoreboard) obi_imp;
  uvm_analysis_imp_smp #(gpio_sample, gpio_scoreboard) smp_imp;

  obi_item    obi_q[$];
  gpio_sample smp_q[$];

  // Model registers (reset value 0)
  bit [31:0] dir, en, out, ie, edge_sel;
  bit [31:0] status;        // interrupt status known to be set
  bit [31:0] status_x;      // interrupt status bits whose value is uncertain

  // History
  bit [31:0]       prev_pins;
  bit              have_prev;
  longint          last_pin_change = -1000;
  longint          last_edge[32];
  longint          last_cfg_write  = -1000;
  longint          last_stat_read  = -1000;
  longint unsigned now;

  int unsigned n_reads, n_pin_checks, n_irq_checks, n_skipped;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    obi_imp = new("obi_imp", this);
    smp_imp = new("smp_imp", this);
    foreach (last_edge[i]) last_edge[i] = -1000;
  endfunction

  function bit [31:0] is_input();  return en & ~dir; endfunction
  function bit [31:0] is_output(); return en & dir;  endfunction

  function void write_obi(obi_item it); obi_q.push_back(it); endfunction

  function void write_smp(gpio_sample s);
    smp_q.push_back(s);
    // Wait two cycles so every OBI transaction that affects this sample has completed.
    while (smp_q.size() && smp_q[0].cycle + 2 <= s.cycle) begin
      gpio_sample x = smp_q.pop_front();
      apply_obi_before(x.cycle);
      step(x);
    end
  endfunction

  function void apply_obi_before(longint unsigned c);
    while (obi_q.size() && obi_q[0].a_cycle < c) apply_obi(obi_q.pop_front());
  endfunction

  // ------------------------------------------------------------------ registers
  function void apply_obi(obi_item it);
    bit [11:0] off  = it.addr[11:0];
    bit [31:0] m    = {{8{it.be[3]}}, {8{it.be[2]}}, {8{it.be[1]}}, {8{it.be[0]}}};
    bit [31:0] wd   = it.wdata;
    bit        exp_err = 0;
    bit [31:0] exp  = 0;
    bit        check   = 1;
    bit [31:0] care = '1;

    if (it.we) begin
      case (off)
        DIR_OFF:    dir      = (dir & ~m)      | (wd & m);
        EN_OFF:     en       = (en & ~m)       | (wd & m);
        OUT_OFF:    out      = (out & ~m)      | (wd & m);
        TOGGLE_OFF: out      = out ^ (wd & m & is_output());
        IE_OFF:     ie       = (ie & ~m)       | (wd & m);
        EDGE_OFF:   edge_sel = (edge_sel & ~m) | (wd & m);
        default:    exp_err  = 1;
      endcase
      if (off != OUT_OFF && off != TOGGLE_OFF && !exp_err) last_cfg_write = it.a_cycle;
      if (it.err !== exp_err)
        `uvm_error("GPIO_SB", $sformatf("Write err=%0d, expected %0d: %s", it.err, exp_err, it.convert2string()))
      return;
    end

    n_reads++;
    case (off)
      DIR_OFF:    exp = dir;
      EN_OFF:     exp = en;
      OUT_OFF:    exp = out;
      TOGGLE_OFF: exp = 0;
      IE_OFF:     exp = ie;
      EDGE_OFF:   exp = edge_sel;
      IN_OFF: begin
        exp = prev_pins & is_input();
        if (longint'(it.a_cycle) - last_pin_change < SETTLE || longint'(it.a_cycle) - last_cfg_write < SETTLE) begin
          check = 0;
          n_skipped++;
        end
      end
      STATUS_OFF: begin
        bit [31:0] recent = 0;
        foreach (last_edge[i]) if (longint'(it.a_cycle) - last_edge[i] <= SETTLE) recent[i] = 1;
        exp  = status;
        care = ~(status_x | recent);
        // Reading clears the status; edges close to the read may or may not be cleared.
        status         = 0;
        status_x       = recent;
        last_stat_read = it.a_cycle;
      end
      default: begin
        exp_err = 1;
        exp     = 32'hBADCAB1E;
      end
    endcase

    if (it.err !== exp_err)
      `uvm_error("GPIO_SB", $sformatf("Read err=%0d, expected %0d: %s", it.err, exp_err, it.convert2string()))
    if (check && ((it.rdata ^ exp) & care) != 0)
      `uvm_error("GPIO_SB", $sformatf("Read offset %03h = %08h, expected %08h (mask %08h)",
                 off, it.rdata, exp, care))
  endfunction

  // ------------------------------------------------------------------ pads
  function void step(gpio_sample s);
    bit [31:0] exp_oe = is_output();
    bit [31:0] exp_o  = out & is_output();
    now = s.cycle;

    // Outputs are combinational from the registers: exact check every cycle.
    n_pin_checks++;
    if (s.gpio_oe !== exp_oe)
      `uvm_error("GPIO_SB", $sformatf("gpio_out_en_o=%08h, expected %08h @%0d", s.gpio_oe, exp_oe, s.cycle))
    if (s.gpio_o !== exp_o)
      `uvm_error("GPIO_SB", $sformatf("gpio_o=%08h, expected %08h @%0d", s.gpio_o, exp_o, s.cycle))

    // Input edges that should raise an interrupt
    if (have_prev && s.gpio_i != prev_pins) begin
      bit [31:0] rise = s.gpio_i & ~prev_pins;
      bit [31:0] fall = ~s.gpio_i & prev_pins;
      bit [31:0] hit  = ((rise & edge_sel) | (fall & ~edge_sel)) & ie & is_input();
      last_pin_change = s.cycle;
      for (int i = 0; i < 32; i++) begin
        if (!hit[i]) continue;
        last_edge[i] = s.cycle;
        if (longint'(s.cycle) - last_stat_read <= 4) status_x[i] = 1;  // races the clear
        else                                         status[i]   = 1;
      end
    end
    prev_pins = s.gpio_i;
    have_prev = 1;

    // Interrupt line = OR of the status bits, once things have settled.
    if (status_x == 0 &&
        longint'(s.cycle) - last_pin_change > SETTLE &&
        longint'(s.cycle) - last_stat_read  > 4 &&
        longint'(s.cycle) - last_cfg_write  > 4) begin
      n_irq_checks++;
      if (s.irq !== (status != 0))
        `uvm_error("GPIO_SB", $sformatf("interrupt_o=%0b, expected %0b (status %08h) @%0d",
                   s.irq, status != 0, status, s.cycle))
    end
  endfunction

  function void check_phase(uvm_phase phase);
    while (smp_q.size()) begin
      gpio_sample x = smp_q.pop_front();
      apply_obi_before(x.cycle);
      step(x);
    end
    while (obi_q.size()) apply_obi(obi_q.pop_front());
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("GPIO_SB", $sformatf("Checked: %0d reads (%0d unsettled IN reads skipped), %0d cycles of pad outputs, %0d irq samples",
              n_reads, n_skipped, n_pin_checks, n_irq_checks), UVM_LOW)
  endfunction
endclass
