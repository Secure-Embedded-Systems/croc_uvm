// Runs clint_model in lock-step with the RTL. A sample stamped c shows the outputs
// after clock edge c-1 and the rtc value the DUT samples at edge c; an OBI request
// stamped c is accepted at edge c. For each sample: compare outputs, then step the
// model through edge c.
`uvm_analysis_imp_decl(_obi)
`uvm_analysis_imp_decl(_smp)

class clint_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(clint_scoreboard)

  uvm_analysis_imp_obi #(obi_item,     clint_scoreboard) obi_imp;
  uvm_analysis_imp_smp #(clint_sample, clint_scoreboard) smp_imp;

  obi_item     obi_q[$];
  clint_sample smp_q[$];
  clint_model  model = new();

  // Backdoor writes of MTIME (see tb_clint.sv): value takes effect at sample 'cycle'
  longint unsigned bd_cycle[$];
  bit [63:0]       bd_value[$];

  int unsigned n_reads, n_writes, n_cycles, n_ticks, n_timer_irqs, n_sw_irqs;
  bit          prev_timer, prev_sw;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    obi_imp = new("obi_imp", this);
    smp_imp = new("smp_imp", this);
  endfunction

  function void write_obi(obi_item it); obi_q.push_back(it); endfunction

  function void write_smp(clint_sample s);
    smp_q.push_back(s);
    while (smp_q.size() && smp_q[0].cycle + 2 <= s.cycle) process(smp_q.pop_front());
  endfunction

  function void set_mtime(longint unsigned cycle, bit [63:0] v);
    bd_cycle.push_back(cycle);
    bd_value.push_back(v);
  endfunction

  function void process(clint_sample s);
    obi_item   it = null;
    bit [31:0] exp_rdata;
    bit        exp_err;
    bit [63:0] prev_mtime;

    while (bd_cycle.size() && bd_cycle[0] <= s.cycle) begin
      void'(bd_cycle.pop_front());
      model.mtime = bd_value.pop_front();
    end

    // Outputs after the previous edge
    n_cycles++;
    if (s.sw_irq !== model.msip)
      `uvm_error("CLINT_SB", $sformatf("@%0d software_irq_o=%0b, expected %0b", s.cycle, s.sw_irq, model.msip))
    if (s.timer_irq !== model.timer_irq())
      `uvm_error("CLINT_SB", $sformatf("@%0d timer_irq_o=%0b, expected %0b (mtime=%016h mtimecmp=%016h)",
                 s.cycle, s.timer_irq, model.timer_irq(), model.mtime, model.mtimecmp))
    if (s.timer_irq && !prev_timer) n_timer_irqs++;
    if (s.sw_irq && !prev_sw)       n_sw_irqs++;
    prev_timer = s.timer_irq;
    prev_sw    = s.sw_irq;

    // Edge s.cycle
    if (obi_q.size() && obi_q[0].a_cycle == s.cycle) it = obi_q.pop_front();
    else if (obi_q.size() && obi_q[0].a_cycle < s.cycle)
      `uvm_fatal("CLINT_SB", $sformatf("OBI transaction out of order: %s", obi_q[0].convert2string()))
    prev_mtime = model.mtime;
    model.step(s.rtc, it, exp_rdata, exp_err);
    if (model.mtime != prev_mtime) n_ticks++;
    if (it == null) return;

    if (it.we) n_writes++; else n_reads++;
    if (it.err !== exp_err)
      `uvm_error("CLINT_SB", $sformatf("err=%0d, expected %0d: %s", it.err, exp_err, it.convert2string()))
    if (!it.we && it.rdata !== exp_rdata)
      `uvm_error("CLINT_SB", $sformatf("read %08h, expected %08h: %s", it.rdata, exp_rdata, it.convert2string()))
  endfunction

  function void check_phase(uvm_phase phase);
    while (smp_q.size()) process(smp_q.pop_front());
    if (obi_q.size())
      `uvm_error("CLINT_SB", $sformatf("%0d OBI transaction(s) were never checked", obi_q.size()))
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("CLINT_SB", $sformatf("Checked: %0d reads, %0d writes, %0d cycles, %0d mtime ticks, %0d timer / %0d software interrupts; final mtime=%016h",
              n_reads, n_writes, n_cycles, n_ticks, n_timer_irqs, n_sw_irqs, model.mtime), UVM_LOW)
  endfunction
endclass
