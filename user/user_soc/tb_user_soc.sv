// Full-SoC integration bench, for any Croc-based design set up with setup.py.
//
// DUT: the design's own croc_soc, unchanged: real core, debug module, crossbar,
// peripherals, SRAM and user_domain. Inputs other than clock, reset and JTAG are tied
// off (builds/<design>/croc_soc_inst.svh), so external chips (SPI flash, PSRAM, ...) are
// not there: modules that talk to them still have to answer on OBI, which is what is
// checked here.
//
// Two real crossbar managers access every module of the user domain at the same time:
//   - the CORE runs a short program, generated here from the user address map and
//     loaded into SRAM over JTAG: it reads the first word of every user address rule,
//     many times over (+USER_SOC_LOOPS=<n>, default 20);
//   - the DEBUG MODULE (JTAG system bus access) meanwhile reads the first and last
//     word of every rule, writes the first word back with the value it read
//     (+USER_SOC_NO_WRITE to skip the writes), and reads every hole of the user
//     region, where an error response is expected.
//   +USER_SKIP_PORTS=A,B leaves out modules that cannot be accessed before software
//   has set them up. Or set them up: +USER_SOC_INIT=<addr>:<data>,<addr>:<data> (hex)
//   makes the debug module write these registers before anything else runs.
// Every port of the main crossbar, the peripheral demux and the user demux is checked
// by obi_fab_checker and followed by the scoreboards, as in user_obi.
//
// The program ends by writing 0xC0DE0001 to the last SRAM word; a trap (for example a
// load that got err=1 back) writes 0xBAD00001 and the faulting PC below it.
`include "uvm_macros.svh"
`include "obi_fab_connect.svh"
`include "user_cfg.svh"

module tb_user_soc;
  import uvm_pkg::*;
  import obi_fab_pkg::*;
  import user_soc_tests_pkg::*;
  import croc_pkg::*;

  localparam int unsigned NM = `CROC_XBAR_NUM_MGR;
  localparam int unsigned NS = `CROC_XBAR_NUM_SBR;
  localparam int unsigned NP = `CROC_PERIPH_NUM;
  localparam time ClkPeriod  = 20ns;      // 50 MHz
  localparam time JtagPeriod = 100ns;     // 10 MHz
  localparam time RefPeriod  = 30518ns;   // 32.768 kHz

  function automatic string mgr_name(int i);
    case (i)
      0: return "user_mgr";
      1: return "dbg_mgr";
      2: return "core_data";
      3: return "core_instr";
      default: return $sformatf("xbar_mgr%0d", i);
    endcase
  endfunction
  function automatic string sbr_name(int j);
    if (j == XbarError)  return "xbar_err";
    if (j == XbarPeriph) return "periph";
    if (j == XbarUser)   return "user_sbr";
    if (j >= XbarBank0 && j < XbarBank0 + NumSramBanks) return $sformatf("bank%0d", j - XbarBank0);
    return $sformatf("xbar_sbr%0d", j);
  endfunction
  function automatic string per_name(int k);
    periph_outputs_e e = periph_outputs_e'(k);
    string n = e.name();
    return (n == "") ? $sformatf("periph%0d", k) : n;
  endfunction

  // ------------------------------------------------------------------------
  // Clocks, reset, JTAG, DUT
  // ------------------------------------------------------------------------
  logic clk = 0, ref_clk = 0, rst_n = 0;
  logic jtag_tck = 0, jtag_trst_n, jtag_tms, jtag_tdi, jtag_tdo;
  always #(ClkPeriod / 2)  clk      = ~clk;
  always #(RefPeriod / 2)  ref_clk  = ~ref_clk;
  always #(JtagPeriod / 2) jtag_tck = ~jtag_tck;
  initial begin
    repeat (10) @(posedge clk);
    rst_n <= 1;
  end

  riscv_dbg_simple #(
    .IrLength ( 5                 ),
    .TA       ( JtagPeriod * 0.2  ),
    .TT       ( JtagPeriod * 0.8  )
  ) jtag_dbg (
    .jtag_tck_i   ( jtag_tck    ),
    .jtag_trst_no ( jtag_trst_n ),
    .jtag_tms_o   ( jtag_tms    ),
    .jtag_tdi_o   ( jtag_tdi    ),
    .jtag_tdo_i   ( jtag_tdo    )
  );

  `include "croc_soc_inst.svh"

  // ------------------------------------------------------------------------
  // JTAG / debug-module access
  // ------------------------------------------------------------------------
  task automatic dmi_write(input dm::dm_csr_e addr, input logic [31:0] data);
    jtag_dbg.write_dmi(addr, data);
  endtask

  task automatic dmi_read(input dm::dm_csr_e addr, output logic [31:0] data);
    jtag_dbg.read_dmi_exp_backoff(addr, data);
  endtask

  // Wait for the system bus to be idle; returns sberror and clears it.
  task automatic sba_wait(output logic [2:0] sberr);
    dm::sbcs_t sbcs;
    int unsigned n = 0;
    do begin
      dmi_read(dm::SBCS, sbcs);
      n++;
      if (n > 2000) `uvm_fatal("JTAG", "system bus access never finished (debug module stuck?)")
    end while (sbcs.sbbusy);
    sberr = sbcs.sberror;
    if (sbcs.sberror != 0 || sbcs.sbbusyerror) begin
      sbcs.sberror     = 3'b111;   // write 1 to clear
      sbcs.sbbusyerror = 1'b1;
      dmi_write(dm::SBCS, sbcs);
    end
  endtask

  task automatic sba_read(input logic [31:0] addr, output logic [31:0] data, output bit err);
    dm::sbcs_t   sbcs = '0;
    logic [2:0]  e;
    sbcs.sbreadonaddr = 1'b1;
    sbcs.sbaccess     = 3'd2;
    dmi_write(dm::SBCS, sbcs);
    dmi_write(dm::SBAddress0, addr);
    sba_wait(e);
    err = (e != 0);
    data = '0;
    if (!err) dmi_read(dm::SBData0, data);
  endtask

  task automatic sba_write(input logic [31:0] addr, input logic [31:0] data, output bit err);
    dm::sbcs_t   sbcs = '0;
    logic [2:0]  e;
    sbcs.sbaccess = 3'd2;
    dmi_write(dm::SBCS, sbcs);
    dmi_write(dm::SBAddress0, addr);
    dmi_write(dm::SBData0, data);
    sba_wait(e);
    err = (e != 0);
  endtask

  task automatic jtag_init();
    logic [31:0] idcode;
    dm::dmcontrol_t dmcontrol = '{dmactive: 1, default: '0};
    jtag_dbg.reset_master();
    repeat (100) @(posedge jtag_tck);
    jtag_dbg.get_idcode(idcode);
    `uvm_info("JTAG", $sformatf("IDCODE 0x%08h", idcode), UVM_LOW)
    if (idcode !== croc_pkg::PulpJtagIdCode)
      `uvm_error("JTAG", $sformatf("IDCODE 0x%08h, croc_pkg says 0x%08h: is JTAG connected?",
                                   idcode, croc_pkg::PulpJtagIdCode))
    dmi_write(dm::DMControl, dmcontrol);
    do dmi_read(dm::DMControl, dmcontrol);
    while (!dmcontrol.dmactive);
    dmi_write(dm::SBAddress1, '0);
  endtask

  // ------------------------------------------------------------------------
  // The core's program (RV32I machine code, built here)
  // ------------------------------------------------------------------------
  // SRAM base: the start of the main-map rule for bank 0 (same in every Croc version)
  function automatic bit [31:0] sram_base();
    for (int i = 0; i < $size(`CROC_XBAR_MAP); i++)
      if (`CROC_XBAR_MAP[i].idx == XbarBank0) return `CROC_XBAR_MAP[i].start_addr;
    return 32'h1000_0000;
  endfunction
  localparam int unsigned SramBytes = NumSramBanks * SramBankNumWords * 4;
  bit [31:0] SramBase, ResultAddr, MepcAddr, ProgBase;
  initial begin
    SramBase   = sram_base();
    ResultAddr = SramBase + SramBytes - 4;
    MepcAddr   = SramBase + SramBytes - 8;
    // The program starts at SRAM + 0x80; SRAM + 0 holds the entry/trap code (below).
    ProgBase   = SramBase + 32'h80;
  end
  localparam bit [31:0] PassMagic  = 32'hC0DE_0001;
  localparam bit [31:0] TrapMagic  = 32'hBAD0_0001;

  localparam int T0 = 5, T1 = 6, T4 = 29;
  function automatic bit [31:0] hi20(bit [31:0] a); return (a + 32'h800) >> 12; endfunction
  function automatic bit [11:0] lo12(bit [31:0] a); return a[11:0]; endfunction
  function automatic bit [31:0] i_lui(int rd, bit [31:0] imm20);
    return {imm20[19:0], 5'(rd), 7'h37};
  endfunction
  function automatic bit [31:0] i_addi(int rd, int rs, bit [11:0] imm);
    return {imm, 5'(rs), 3'b000, 5'(rd), 7'h13};
  endfunction
  function automatic bit [31:0] i_lw(int rd, int rs, bit [11:0] imm);
    return {imm, 5'(rs), 3'b010, 5'(rd), 7'h03};
  endfunction
  function automatic bit [31:0] i_sw(int rs2, int rs, bit [11:0] imm);
    return {imm[11:5], 5'(rs2), 5'(rs), 3'b010, imm[4:0], 7'h23};
  endfunction
  function automatic bit [31:0] i_csrw(int csr, int rs);    // csrrw x0, csr, rs
    return {12'(csr), 5'(rs), 3'b001, 5'd0, 7'h73};
  endfunction
  function automatic bit [31:0] i_csrr(int rd, int csr);    // csrrs rd, csr, x0
    return {12'(csr), 5'd0, 3'b010, 5'(rd), 7'h73};
  endfunction
  function automatic bit [31:0] i_bne(int rs1, int rs2, int off);
    bit [12:0] o = 13'(off);
    return {o[12], o[10:5], 5'(rs2), 5'(rs1), 3'b001, o[4:1], o[11], 7'h63};
  endfunction
  // End of program: wfi, so the core stops fetching (the bench checks that the bus is
  // idle at the end), then jump back to the wfi.
  localparam bit [31:0] I_WFI  = 32'h1050_0073;
  localparam bit [31:0] I_NOP  = 32'h0000_0013;             // addi x0, x0, 0
  localparam bit [31:0] I_BACK = 32'hffdf_f06f;             // jal x0, -4

  bit [31:0] prog[$];
  bit [31:0] user_addrs[$];     // what the core reads
  bit [32:0] user_lo, user_hi;  // the user region of the main map
  int unsigned loops = 20;

  function automatic void emit_li(int rd, bit [31:0] v);
    prog.push_back(i_lui(rd, hi20(v)));
    prog.push_back(i_addi(rd, rd, lo12(v)));
  endfunction

  // SRAM layout:
  //   base + 0x00  entry: reset (mcause = 0, on CVE2 versions that start at the boot
  //                address) jumps to the program; a trap (mcause != 0) runs the handler.
  //                mtvec points here: CVE2 only has vectored mode, so the trap base
  //                must be 256-byte aligned.
  //   base + 0x80  the program (CVE2 versions that start at boot address + 0x80 land here)
  bit [31:0] entry[$];

  function automatic void build_program();
    int unsigned loop_at;
    int unsigned room = (MepcAddr - ProgBase) / 4 - 20;   // fixed code + 8 nops
    int unsigned n_addr = user_addrs.size();
    if (2 * n_addr > room) begin
      `uvm_warning("PROG", $sformatf("SRAM only fits %0d of the %0d core reads; the rest is left to the debug module",
                                     room / 2, n_addr))
      n_addr = room / 2;
    end
    // entry / trap handler at the SRAM base
    entry.delete();
    entry.push_back(i_csrr(T1, 12'h342));                  // 0x00 t1 = mcause
    entry.push_back(i_bne(T1, 0, 12));                     // 0x04 trap -> 0x10
    entry.push_back(32'h0780_006f);                        // 0x08 jal x0, +0x78 (-> 0x80)
    entry.push_back(I_NOP);                                // 0x0c
    entry.push_back(i_csrr(T1, 12'h341));                  // 0x10 t1 = mepc
    entry.push_back(i_lui(T0, hi20(MepcAddr)));
    entry.push_back(i_sw(T1, T0, lo12(MepcAddr)));
    entry.push_back(i_lui(T1, hi20(TrapMagic)));
    entry.push_back(i_addi(T1, T1, lo12(TrapMagic)));
    entry.push_back(i_lui(T0, hi20(ResultAddr)));
    entry.push_back(i_sw(T1, T0, lo12(ResultAddr)));
    entry.push_back(I_WFI);
    entry.push_back(I_BACK);
    // The core prefetches past jumps and past the end of the code. Fill the rest of
    // the entry area (up to the program at 0x80) with nops, so it never fetches SRAM
    // that was never written (X in 4-state simulation, reported as OBI_RDATA_X).
    while (entry.size() < 32) entry.push_back(I_NOP);
    // the program
    prog.delete();
    emit_li(T0, SramBase);
    prog.push_back(i_csrw(12'h305, T0));      // mtvec = SRAM base
    prog.push_back(i_addi(T4, 0, 12'(loops)));
    loop_at = prog.size();
    for (int i = 0; i < n_addr; i++) begin
      prog.push_back(i_lui(T0, hi20(user_addrs[i])));
      prog.push_back(i_lw(T1, T0, lo12(user_addrs[i])));
    end
    prog.push_back(i_addi(T4, T4, 12'hfff));  // t4 -= 1
    prog.push_back(i_bne(T4, 0, (int'(loop_at) - int'(prog.size())) * 4));
    emit_li(T1, PassMagic);
    prog.push_back(i_lui(T0, hi20(ResultAddr)));
    prog.push_back(i_sw(T1, T0, lo12(ResultAddr)));
    prog.push_back(I_WFI);
    prog.push_back(I_BACK);
    repeat (8) prog.push_back(I_NOP);          // prefetch past the end (see above)
  endfunction

  // ------------------------------------------------------------------------
  // Stimulus
  // ------------------------------------------------------------------------
  typedef struct { bit [31:0] lo; bit [31:0] last; string name; bit hole; } win_t;
  win_t wins[$];

  function automatic bit in_csv(string n, string list);
    string item = "";
    for (int i = 0; i <= list.len(); i++) begin
      if (i == list.len() || list[i] == ",") begin
        if (item == n) return 1;
        item = "";
      end else item = {item, string'(list[i])};
    end
    return 0;
  endfunction

  function automatic void make_windows();
    fab_fabric_cfg tmp = new("tmp");
    fab_region_t   r[$];
    string         skip = "";
    void'($value$plusargs("USER_SKIP_PORTS=%s", skip));
    user_lo = 0; user_hi = 0;
    for (int i = 0; i < $size(`CROC_XBAR_MAP); i++)
      if (`CROC_XBAR_MAP[i].idx == XbarUser) begin
        user_lo = `CROC_XBAR_MAP[i].start_addr;
        user_hi = `CROC_XBAR_MAP[i].end_addr == 0 ? 33'h1_0000_0000 : `CROC_XBAR_MAP[i].end_addr;
      end
`ifdef USER_DEMUX
    tmp.name = "user";
    tmp.default_idx = `USER_DEFAULT_IDX;
    for (int i = 0; i < $size(`USER_MAP); i++)
      tmp.rules.push_back('{idx: `USER_MAP[i].idx, start_addr: `USER_MAP[i].start_addr,
                            end_addr: `USER_MAP[i].end_addr});
    tmp.regions(user_lo, user_hi, r, "user");
    foreach (r[i]) begin
      win_t w;
      w.lo   = r[i].lo[31:0];
      w.last = 32'(r[i].hi - 4);
      w.hole = r[i].hole;
      w.name = r[i].hole ? "hole" : user_port_name(tmp.route(r[i].lo[31:0]));
      if (!w.hole && in_csv(w.name, skip)) begin
        $display("[user_soc] +USER_SKIP_PORTS: not accessing %s", w.name);
        continue;
      end
      wins.push_back(w);
      // The core reads the first word of every module (a module may answer err=1 for
      // unused addresses further up its window, which would trap the core; the debug
      // module checks the last words instead).
      // (which of these the core reads is decided after the debug module has probed them)
    end
`else
    wins.push_back('{lo: user_lo[31:0], last: 32'(user_hi - 4), name: "user_domain", hole: 0});
    user_addrs.push_back(user_lo[31:0]);
`endif
  endfunction

  task automatic start_core();
    bit err;
`ifdef CROC_V2
    // Croc 2025+: the core is already running the boot ROM. Halt it, point dpc at the
    // program and resume.
    dm::dmstatus_t   st;
    dm::command_t    cmd;
    dm::ac_ar_cmd_t  ar;
    dm::abstractcs_t acs;
    dmi_write(dm::DMControl, dm::dmcontrol_t'{haltreq: 1, dmactive: 1, default: '0});
    do dmi_read(dm::DMStatus, st); while (!st.allhalted);
    dmi_write(dm::Data0, ProgBase);
    ar = '0; ar.aarsize = 3'd2; ar.transfer = 1'b1; ar.write = 1'b1; ar.regno = 16'h07b1;
    cmd.cmdtype = dm::AccessRegister; cmd.control = ar;
    dmi_write(dm::Command, cmd);
    do dmi_read(dm::AbstractCS, acs); while (acs.busy);
    if (acs.cmderr != 0) `uvm_error("JTAG", "could not write dpc")
    dmi_write(dm::DMControl, dm::dmcontrol_t'{resumereq: 1, dmactive: 1, default: '0});
`else
    // Croc 2024: the core waits for fetch enable and then starts at boot address + 0x80.
    sba_write(SocCtrlAddrOffset + 32'h0, SramBase, err);   // BOOTADDR
    if (err) `uvm_error("BOOT", "could not write the SoC control boot address")
    sba_write(SocCtrlAddrOffset + 32'h4, 32'h1, err);      // FETCHEN
    if (err) `uvm_error("BOOT", "could not set fetch enable")
`endif
  endtask

  int unsigned n_sba, n_sba_err;
  task automatic debug_sweep();
    logic [31:0] d;
    bit          err;
    bit          writes = !$test$plusargs("USER_SOC_NO_WRITE");
    foreach (wins[i]) begin
      sba_read(wins[i].lo, d, err); n_sba++;
      if (wins[i].hole) begin
        if (!err) `uvm_error("HOLE", $sformatf("0x%08h is in a hole of the user map but answered without err (data 0x%08h)", wins[i].lo, d))
        else `uvm_info("SBA", $sformatf("0x%08h hole -> error response, as expected", wins[i].lo), UVM_LOW)
        continue;
      end
      if (err) begin
        n_sba_err++;
        `uvm_warning("SBA", $sformatf("%s: read of 0x%08h answered with err=1 (allowed, but is that what %s should do?)",
                                     wins[i].name, wins[i].lo, wins[i].name))
      end else
        `uvm_info("SBA", $sformatf("%s: read 0x%08h = 0x%08h", wins[i].name, wins[i].lo, d), UVM_LOW)
      if (writes && !err && $isunknown(d))
        `uvm_warning("SBA", $sformatf("%s: read of 0x%08h returned X (reported above); not writing it back",
                                     wins[i].name, wins[i].lo))
      else if (writes && !err) begin
        sba_write(wins[i].lo, d, err); n_sba++;
        if (err) `uvm_info("SBA", $sformatf("%s: write of 0x%08h answered with err=1 (read-only?)", wins[i].name, wins[i].lo), UVM_LOW)
      end
      if (wins[i].last != wins[i].lo) begin
        sba_read(wins[i].last, d, err); n_sba++;
        if (err) begin
          n_sba_err++;
          `uvm_warning("SBA", $sformatf("%s: read of 0x%08h (last word) answered with err=1", wins[i].name, wins[i].last))
        end
      end
    end
  endtask

  initial begin
    logic [31:0] res, mepc;
    bit          err;
    int unsigned polls;
    void'($value$plusargs("USER_SOC_LOOPS=%d", loops));
    make_windows();
    @(posedge rst_n);
    repeat (20) @(posedge clk);
    jtag_init();
    // SRAM sanity check, then load the program
    sba_write(SramBase, 32'h1234_5678, err);
    sba_read(SramBase, res, err);
    if (err || res !== 32'h1234_5678) `uvm_error("SRAM", $sformatf("SRAM at 0x%08h reads back 0x%08h", SramBase, res))
    sba_write(ResultAddr, 0, err);
    // probe the first word of every module; the core only reads those that answered
    // without an error (a load that gets err=1 traps the core, which is legal OBI)
    foreach (wins[i]) if (!wins[i].hole) begin
      logic [31:0] d;
      sba_read(wins[i].lo, d, err);
      if (!err) user_addrs.push_back(wins[i].lo);
      else `uvm_info("PROG", $sformatf("%s answers reads of 0x%08h with err=1: the core will not read it",
                                       wins[i].name, wins[i].lo), UVM_NONE)
    end
    build_program();
    `uvm_info("SOC", $sformatf("design %s: %0d user windows, core program of %0d words reading %0d addresses %0d times",
                               `USER_DESIGN_NAME, wins.size(), prog.size(), user_addrs.size(), loops), UVM_NONE)
    foreach (entry[i]) begin
      sba_write(SramBase + 4 * i, entry[i], err);
      if (err) `uvm_fatal("LOAD", $sformatf("could not write the entry code at 0x%08h", SramBase + 4 * i))
    end
    foreach (prog[i]) begin
      sba_write(ProgBase + 4 * i, prog[i], err);
      if (err) `uvm_fatal("LOAD", $sformatf("could not write the program at 0x%08h", ProgBase + 4 * i))
    end
    begin   // +USER_SOC_INIT=20002068:100000,...
      string init, item;
      if ($value$plusargs("USER_SOC_INIT=%s", init)) begin
        item = "";
        for (int i = 0; i <= init.len(); i++) begin
          if (i == init.len() || init[i] == ",") begin
            logic [31:0] a, d;
            if ($sscanf(item, "%h:%h", a, d) == 2) begin
              sba_write(a, d, err);
              `uvm_info("INIT", $sformatf("wrote 0x%08h to 0x%08h%s", d, a, err ? " (err=1!)" : ""), UVM_NONE)
            end else if (item != "") `uvm_error("INIT", $sformatf("cannot read '%s' (expected addr:data in hex)", item))
            item = "";
          end else item = {item, string'(init[i])};
        end
      end
    end
    start_core();
    `uvm_info("SOC", "core started; debug module now sweeps the user region in parallel", UVM_NONE)
    debug_sweep();
    `uvm_info("SOC", $sformatf("debug module done: %0d accesses, %0d unexpected error responses", n_sba, n_sba_err), UVM_NONE)
    // wait for the core
    polls = 0;
    do begin
      repeat (2000) @(posedge clk);
      sba_read(ResultAddr, res, err);
      polls++;
    end while (res != PassMagic && res != TrapMagic && polls < 500);
    if (res == PassMagic)
      `uvm_info("CORE", "program finished: every user address was read without a bus error", UVM_NONE)
    else if (res == TrapMagic) begin
      sba_read(MepcAddr, mepc, err);
      `uvm_error("CORE", $sformatf("the core trapped at pc 0x%08h: a read from the user region came back with err=1 (or hung and was replaced)", mepc))
    end else
      `uvm_error("CORE", $sformatf("the program did not finish (result word 0x%08h): something on the bus hangs?", res))
    repeat (200) @(posedge clk);
    obi_fab_pkg::stim_done = 1;
  end

  // +USER_SOC_TRACE: print the first instruction fetches of the core
  initial if ($test$plusargs("USER_SOC_TRACE")) begin
    int unsigned n;
    n = 0;
    while (n < 200) begin
      @(posedge clk);
      if (i_croc_soc.`SOC_CROC_INST.`CROC_XBAR_INST.sbr_ports_req_i[3].req &&
          i_croc_soc.`SOC_CROC_INST.`CROC_XBAR_INST.sbr_ports_rsp_o[3].gnt) begin
        $display("[trace] fetch %08h", i_croc_soc.`SOC_CROC_INST.`CROC_XBAR_INST.sbr_ports_req_i[3].a.addr);
        n++;
      end
    end
  end

  // ------------------------------------------------------------------------
  // Passive probes on every interconnect port
  // ------------------------------------------------------------------------
  for (genvar i = 0; i < NM; i++) begin : g_mgr
    obi_fab_if ifc (clk, rst_n);
    `OBI_FAB_PROBE(ifc, i_croc_soc.`SOC_CROC_INST.`CROC_XBAR_INST.sbr_ports_req_i[i],
                        i_croc_soc.`SOC_CROC_INST.`CROC_XBAR_INST.sbr_ports_rsp_o[i])
    obi_fab_checker #(.ID_WIDTH(MgrObiCfg.IdWidth)) i_chk (ifc);
    initial begin
      i_chk.name = mgr_name(i);
      uvm_config_db#(virtual obi_fab_if)::set(null, "*", {"vif_", mgr_name(i)}, ifc);
    end
  end
  for (genvar j = 0; j < NS; j++) begin : g_sbr
    obi_fab_if ifc (clk, rst_n);
    `OBI_FAB_PROBE(ifc, i_croc_soc.`SOC_CROC_INST.`CROC_XBAR_INST.mgr_ports_req_o[j],
                        i_croc_soc.`SOC_CROC_INST.`CROC_XBAR_INST.mgr_ports_rsp_i[j])
    obi_fab_checker #(.ID_WIDTH(SbrObiCfg.IdWidth)) i_chk (ifc);
    initial begin
      i_chk.name = sbr_name(j);
      uvm_config_db#(virtual obi_fab_if)::set(null, "*", {"vif_", sbr_name(j)}, ifc);
    end
  end
  for (genvar k = 0; k < NP; k++) begin : g_per
    obi_fab_if ifc (clk, rst_n);
    `OBI_FAB_PROBE(ifc, i_croc_soc.`SOC_CROC_INST.`CROC_PERIPH_REQ[k],
                        i_croc_soc.`SOC_CROC_INST.`CROC_PERIPH_RSP[k])
    obi_fab_checker #(.ID_WIDTH(SbrObiCfg.IdWidth)) i_chk (ifc);
    initial begin
      i_chk.name = per_name(k);
      uvm_config_db#(virtual obi_fab_if)::set(null, "*", {"vif_", per_name(k)}, ifc);
    end
  end
`ifdef USER_DEMUX
  localparam int unsigned NU = `USER_NUM;
  // Fault injection on one user module port (same kinds as the obi bench):
  //   +FAULT=rid0|nognt|norvalid|early|extra|ghost:<user port name>
  string fault_kind = "", fault_port = "";
  initial begin
    string f;
    if ($value$plusargs("FAULT=%s", f)) begin
      int c;
      c = -1;
      for (int i = 0; i < f.len(); i++) if (f[i] == ":") c = i;
      if (c > 0) begin
        fault_kind = f.substr(0, c - 1);
        fault_port = f.substr(c + 1, f.len() - 1);
      end
      $display("[user_soc] FAULT INJECTED: %s %s", fault_kind, fault_port);
    end
  end
  for (genvar k = 0; k < NU; k++) begin : g_fault
    initial begin
      #1;
      if (fault_port == user_port_name(k)) begin
        @(posedge rst_n);
        repeat (10) @(posedge clk);
        case (fault_kind)
          "rid0":     force i_croc_soc.`SOC_USER_INST.`USER_RSP[k].r.rid = '0;
          "nognt":    force i_croc_soc.`SOC_USER_INST.`USER_RSP[k].gnt = 1'b0;
          "norvalid": force i_croc_soc.`SOC_USER_INST.`USER_RSP[k].rvalid = 1'b0;
          "early":    force i_croc_soc.`SOC_USER_INST.`USER_RSP[k].rvalid =
                        i_croc_soc.`SOC_USER_INST.`USER_REQ[k].req & i_croc_soc.`SOC_USER_INST.`USER_RSP[k].gnt;
          "extra":    force i_croc_soc.`SOC_USER_INST.`USER_RSP[k].rvalid = 1'b1;
          "ghost":    force i_croc_soc.`SOC_USER_INST.`USER_REQ[k] = i_croc_soc.`SOC_USER_INST.`USER_REQ[(k + 1) % NU];
          default:    $fatal(1, "unknown +FAULT kind %s", fault_kind);
        endcase
      end
    end
  end
  for (genvar k = 0; k < NU; k++) begin : g_usr
    obi_fab_if ifc (clk, rst_n);
    `OBI_FAB_PROBE(ifc, i_croc_soc.`SOC_USER_INST.`USER_REQ[k],
                        i_croc_soc.`SOC_USER_INST.`USER_RSP[k])
    obi_fab_checker #(.ID_WIDTH(SbrObiCfg.IdWidth)) i_chk (ifc);
    initial begin
      i_chk.name = user_port_name(k);
      uvm_config_db#(virtual obi_fab_if)::set(null, "*", {"vif_", user_port_name(k)}, ifc);
    end
  end
`endif

  // ------------------------------------------------------------------------
  // Configuration: three interconnects, every port passive
  // ------------------------------------------------------------------------
  initial begin
    fab_env_cfg    cfg;
    fab_fabric_cfg xbar, per, usr;
    bit [32:0]     ulo, uhi;
    cfg  = fab_env_cfg::type_id::create("fab_cfg");
    xbar = fab_fabric_cfg::type_id::create("xbar");
    per  = fab_fabric_cfg::type_id::create("periph");
    ulo = 0; uhi = 0;

    xbar.name = "xbar"; xbar.id_grow = 1; xbar.mgr_id_width = MgrObiCfg.IdWidth; xbar.default_idx = 0;
    xbar.err_port[XbarError] = 1;
    for (int i = 0; i < NM; i++) xbar.mgr_ports.push_back(cfg.add_port(mgr_name(i), 1, 0, MgrObiCfg.IdWidth));
    for (int j = 0; j < NS; j++) xbar.sbr_ports.push_back(cfg.add_port(sbr_name(j), 0, 0, SbrObiCfg.IdWidth));
    for (int r = 0; r < $size(`CROC_XBAR_MAP); r++) begin
      xbar.rules.push_back('{idx: `CROC_XBAR_MAP[r].idx, start_addr: `CROC_XBAR_MAP[r].start_addr,
                             end_addr: `CROC_XBAR_MAP[r].end_addr});
      if (`CROC_XBAR_MAP[r].idx == XbarUser) begin
        ulo = `CROC_XBAR_MAP[r].start_addr;
        uhi = `CROC_XBAR_MAP[r].end_addr == 0 ? 33'h1_0000_0000 : `CROC_XBAR_MAP[r].end_addr;
      end
    end
    begin
      bit [NM-1:0][NS-1:0] conn;
      conn = `CROC_XBAR_CONN;
      for (int i = 0; i < NM; i++) for (int j = 0; j < NS; j++) xbar.conn[i][j] = conn[i][j];
    end
    xbar.map_check = 1;
    xbar.map_owner = "croc_pkg (main crossbar map)";
    xbar.map_lo    = 33'h0;
    xbar.map_hi    = 33'h1_0000_0000;

    per.name = "periph"; per.id_grow = 0; per.mgr_id_width = SbrObiCfg.IdWidth; per.default_idx = PeriphError;
    per.err_port[PeriphError] = 1;
`ifdef CROC_V2
    if (!iDMAEnable) per.err_port[PeriphiDMA] = 1;
`endif
    per.mgr_ports.push_back(cfg.find_port(sbr_name(XbarPeriph)));
    for (int k = 0; k < NP; k++) per.sbr_ports.push_back(cfg.add_port(per_name(k), 0, 0, SbrObiCfg.IdWidth));
    for (int r = 0; r < $size(`CROC_PERIPH_MAP); r++)
      per.rules.push_back('{idx: `CROC_PERIPH_MAP[r].idx, start_addr: `CROC_PERIPH_MAP[r].start_addr,
                            end_addr: `CROC_PERIPH_MAP[r].end_addr});
    cfg.fabrics.push_back(xbar);
    cfg.fabrics.push_back(per);

`ifdef USER_DEMUX
    usr = fab_fabric_cfg::type_id::create("user");
    usr.name = "user"; usr.id_grow = 0; usr.mgr_id_width = SbrObiCfg.IdWidth; usr.default_idx = `USER_DEFAULT_IDX;
    usr.err_port[`USER_DEFAULT_IDX] = 1;
    usr.mgr_ports.push_back(cfg.find_port(sbr_name(XbarUser)));
    for (int k = 0; k < NU; k++) usr.sbr_ports.push_back(cfg.add_port(user_port_name(k), 0, 0, SbrObiCfg.IdWidth));
    for (int r = 0; r < $size(`USER_MAP); r++)
      usr.rules.push_back('{idx: `USER_MAP[r].idx, start_addr: `USER_MAP[r].start_addr,
                            end_addr: `USER_MAP[r].end_addr});
    usr.map_check = 1;
    usr.map_owner = "user_pkg (user address map)";
    usr.map_lo    = ulo;
    usr.map_hi    = uhi;
    cfg.fabrics.push_back(usr);
`endif
    xbar.regions(33'h0, 33'h1_0000_0000, cfg.regions, "croc");   // only for the printout
`ifdef USER_DEMUX
    // +USER_X_OK_PORTS=A,B: X/Z read data from these user modules is only a warning
    begin
      string xok;
      if ($value$plusargs("USER_X_OK_PORTS=%s", xok))
        for (int r = 0; r < $size(`USER_MAP); r++)
          if (in_csv(user_port_name(`USER_MAP[r].idx), xok)) begin
            obi_fab_pkg::xok_lo.push_back(`USER_MAP[r].start_addr);
            obi_fab_pkg::xok_hi.push_back(`USER_MAP[r].end_addr);
            $display("[user] +USER_X_OK_PORTS: X read data allowed from %s [%08h, %08h)",
                     user_port_name(`USER_MAP[r].idx), `USER_MAP[r].start_addr, `USER_MAP[r].end_addr);
          end
    end
`endif
    uvm_config_db#(fab_env_cfg)::set(null, "*", "fab_cfg", cfg);
    run_test();
  end
endmodule
