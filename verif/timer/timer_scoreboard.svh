// Runs timer_model in lock-step with the RTL. A sample stamped c shows the
// outputs during the cycle before edge c; an OBI request stamped k was
// presented during the cycle before edge k.
`uvm_analysis_imp_decl(_obi)
`uvm_analysis_imp_decl(_smp)

class timer_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(timer_scoreboard)

  uvm_analysis_imp_obi #(obi_item,     timer_scoreboard) obi_imp;
  uvm_analysis_imp_smp #(timer_sample, timer_scoreboard) smp_imp;

  obi_item     obi_q[$];
  timer_sample smp_q[$];
  timer_model  model = new();
  longint      mcycle = -1;   // the model state describes the cycle after edge 'mcycle'
  int unsigned n_reads, n_writes, n_cycles, n_expired, n_overflow;
  bit          prev_exp, prev_ovf;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    obi_imp = new("obi_imp", this);
    smp_imp = new("smp_imp", this);
  endfunction

  function void write_obi(obi_item it); obi_q.push_back(it); endfunction

  function void write_smp(timer_sample s);
    smp_q.push_back(s);
    while (smp_q.size() && smp_q[0].cycle + 2 <= s.cycle) check_sample(smp_q.pop_front());
  endfunction

  // Step the model up to the cycle the sample describes, then compare outputs.
  function void check_sample(timer_sample s);
    if (mcycle < 0) mcycle = longint'(s.cycle) - 1;   // first cycle out of reset
    while (mcycle < longint'(s.cycle) - 1) advance();
    n_cycles++;
    if (s.expired !== model.expired || s.overflow !== model.overflow)
      `uvm_error("TIMER_SB", $sformatf("@%0d expired_o=%0b overflow_o=%0b, expected %0b/%0b (count=%08h compare=%08h en=%0b)",
                 s.cycle, s.expired, s.overflow, model.expired, model.overflow,
                 model.count, model.compare, model.enable))
    if (s.expired && !prev_exp)  n_expired++;
    if (s.overflow && !prev_ovf) n_overflow++;
    prev_exp = s.expired;
    prev_ovf = s.overflow;
  endfunction

  function void advance();
    obi_item   it = null;
    bit [31:0] exp_rdata;
    bit        exp_err;
    if (obi_q.size() && longint'(obi_q[0].a_cycle) == mcycle + 1) it = obi_q.pop_front();
    else if (obi_q.size() && longint'(obi_q[0].a_cycle) <= mcycle)
      `uvm_fatal("TIMER_SB", "OBI transaction arrived out of order")
    model.step(it, exp_rdata, exp_err);
    mcycle++;
    if (it == null) return;
    if (it.we) n_writes++; else n_reads++;
    if (it.err !== exp_err)
      `uvm_error("TIMER_SB", $sformatf("err=%0d, expected %0d: %s", it.err, exp_err, it.convert2string()))
    if (!it.we && it.rdata !== exp_rdata)
      `uvm_error("TIMER_SB", $sformatf("read %08h, expected %08h: %s", it.rdata, exp_rdata, it.convert2string()))
  endfunction

  function void check_phase(uvm_phase phase);
    while (smp_q.size()) check_sample(smp_q.pop_front());
    if (obi_q.size())
      `uvm_error("TIMER_SB", $sformatf("%0d OBI transaction(s) were never checked", obi_q.size()))
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("TIMER_SB", $sformatf("Checked: %0d reads, %0d writes, %0d cycles (%0d expiries, %0d overflows)",
              n_reads, n_writes, n_cycles, n_expired, n_overflow), UVM_LOW)
  endfunction
endclass
