class debug_base_test extends uvm_test;
  `uvm_component_utils(debug_base_test)

  debug_env env;
  dmi_api   dmi;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    env = debug_env::type_id::create("env", this);
  endfunction

  function void end_of_elaboration_phase(uvm_phase phase);
    dmi = env.dmi;
  endfunction

  task run_phase(uvm_phase phase);
    phase.raise_objection(this);
    wait (env.vif.rst_n === 1'b1);
    wait_cycles(5);
    env.jtag.reset();
    body();
    wait_cycles(50);
    phase.drop_objection(this);
  endtask

  virtual task body();
  endtask

  task wait_cycles(int unsigned n);
    repeat (n) @(posedge env.vif.clk);
  endtask

  // Compares a field and reports it by name.
  function void expect_eq(string what, longint unsigned got, longint unsigned exp);
    if (got != exp) `uvm_error("TEST", $sformatf("%s = %0h, expected %0h", what, got, exp))
    else            `uvm_info("TEST", $sformatf("%s = %0h", what, got), UVM_MEDIUM)
  endfunction

  // ------------------------------------------------------------ DM control
  task activate();
    bit [31:0] d;
    dmi.write(DM_DMCONTROL, 32'h1);
    repeat (20) begin
      dmi.read(DM_DMCONTROL, d);
      if (d[0]) return;
    end
    `uvm_fatal("TEST", "dmcontrol.dmactive never read back as 1")
  endtask

  task poll_dmstatus(int unsigned bit_idx, string what);
    bit [31:0] d;
    repeat (50) begin
      dmi.read(DM_DMSTATUS, d);
      if (d[bit_idx]) return;
    end
    `uvm_error("TEST", $sformatf("dmstatus.%s never set (dmstatus=%08h)", what, d))
  endtask

  task halt();
    dmi.write(DM_DMCONTROL, 32'h8000_0001);     // haltreq | dmactive
    poll_dmstatus(9, "allhalted");
    dmi.write(DM_DMCONTROL, 32'h0000_0001);
  endtask

  task resume();
    dmi.write(DM_DMCONTROL, 32'h4000_0001);     // resumereq | dmactive
    poll_dmstatus(17, "allresumeack");
    dmi.write(DM_DMCONTROL, 32'h0000_0001);
  endtask

  // ------------------------------------------------------------ abstract commands
  function bit [31:0] access_reg(bit [15:0] regno, bit write, bit transfer = 1,
                                 bit postexec = 0, bit [2:0] aarsize = 3'd2);
    return {8'd0, 1'b0, aarsize, 1'b0, postexec, transfer, write, regno};
  endfunction

  task wait_cmd(output bit [2:0] cmderr);
    bit [31:0] d;
    repeat (100) begin
      dmi.read(DM_ABSTRACTCS, d);
      if (!d[12]) begin
        cmderr = d[10:8];
        return;
      end
    end
    `uvm_fatal("TEST", $sformatf("Abstract command stayed busy (abstractcs=%08h)", d))
  endtask

  task command(bit [31:0] cmd, bit [2:0] exp_err = CMDERR_NONE);
    bit [2:0] e;
    dmi.write(DM_COMMAND, cmd);
    wait_cmd(e);
    if (e != exp_err)
      `uvm_error("TEST", $sformatf("command %08h: cmderr=%0d, expected %0d (hart ran:%s)", cmd, e, exp_err, env.hart.last_trace))
    if (e != CMDERR_NONE) dmi.write(DM_ABSTRACTCS, 32'h0000_0700);   // W1C cmderr
  endtask

  // regno: 0x1000 + n for GPR xn, CSR number otherwise.
  task reg_write(bit [15:0] regno, bit [31:0] v);
    dmi.write(DM_DATA0, v);
    command(access_reg(regno, 1));
  endtask

  task reg_read(bit [15:0] regno, output bit [31:0] v);
    command(access_reg(regno, 0));
    dmi.read(DM_DATA0, v);
  endtask

  function void report_phase(uvm_phase phase);
    uvm_report_server rs = uvm_report_server::get_server();
    int n = rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL);
    `uvm_info("DMI", $sformatf("%0d DMI reads, %0d writes, %0d busy retries, %0d TCK cycles",
              dmi.n_reads, dmi.n_writes, dmi.n_busy, env.jtag.n_tck), UVM_LOW)
    `uvm_info("RESULT", (n == 0) ? "*** TEST PASSED ***" : $sformatf("*** TEST FAILED (%0d errors) ***", n), UVM_NONE)
  endfunction
endclass

// ============================================================================
// JTAG TAP and DTM: IR capture value, IDCODE after reset, BYPASS, DTMCS.
class debug_jtag_test extends debug_base_test;
  `uvm_component_utils(debug_jtag_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    bit [63:0] o, pat;
    bit [4:0]  cap;
    bit [31:0] idcode = 32'(croc_pkg::PulpJtagIdCode);

    // After reset IDCODE is selected, so a plain DR scan returns it.
    env.jtag.scan_dr('0, 32, o);
    expect_eq("IDCODE after reset", o[31:0], idcode);
    if (!o[0]) `uvm_error("TEST", "IDCODE bit 0 must be 1 (IEEE 1149.1)")

    env.jtag.scan_ir(IR_IDCODE, cap);
    expect_eq("IR capture[1:0]", cap[1:0], 2'b01);     // required by IEEE 1149.1
    env.jtag.scan_dr('0, 32, o);
    expect_eq("IDCODE", o[31:0], idcode);
    `uvm_info("TEST", $sformatf("IDCODE %08h: version %0h, part %04h, manufacturer %03h",
              o[31:0], o[31:28], o[27:12], o[11:1]), UVM_LOW)

    // BYPASS (both encodings): one-bit register, data comes out one clock late.
    for (int i = 0; i < 2; i++) begin
      bit [4:0] ir = (i == 0) ? IR_BYPASS : 5'h00;
      env.jtag.scan_ir(ir, cap);
      pat = {$urandom(), $urandom()};
      env.jtag.scan_dr(pat, 40, o);
      expect_eq($sformatf("BYPASS (IR %02h) shift-out", ir), o[39:1], pat[38:0]);
      expect_eq($sformatf("BYPASS (IR %02h) captured bit", ir), o[0], 0);
    end

    // DTMCS: version 1 (debug spec 0.13), abits 7
    env.jtag.scan_ir(IR_DTMCS, cap);
    env.jtag.scan_dr('0, 32, o);
    expect_eq("dtmcs.version", o[3:0], 1);
    expect_eq("dtmcs.abits", o[9:4], 7);
    expect_eq("dtmcs.dmistat", o[11:10], 0);
    `uvm_info("TEST", $sformatf("dtmcs = %08h (idle hint %0d)", o[31:0], o[14:12]), UVM_LOW)

    // Back to IDCODE after a TAP reset
    env.jtag.reset();
    env.jtag.scan_dr('0, 32, o);
    expect_eq("IDCODE after second reset", o[31:0], idcode);
  endtask
endclass

// ============================================================================
// DM registers over DMI: activation, status/info fields, data and progbuf storage,
// SBA capabilities, reset by dmactive=0.
class debug_dmi_test extends debug_base_test;
  `uvm_component_utils(debug_dmi_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    bit [31:0] d, v[DATA_COUNT + PROGBUF_SIZE];

    dmi.read(DM_DMCONTROL, d);
    expect_eq("dmcontrol.dmactive before activation", d[0], 0);
    activate();
    expect_eq("dmactive_o", env.vif.dmactive, 1);

    dmi.read(DM_DMSTATUS, d);
    expect_eq("dmstatus.version", d[3:0], 2);          // 0.13
    expect_eq("dmstatus.authenticated", d[7], 1);
    expect_eq("dmstatus.anyhalted/allhalted", d[9:8], 0);
    expect_eq("dmstatus.anyrunning/allrunning", d[11:10], 2'b11);
    expect_eq("dmstatus.anynonexistent/allnonexistent", d[15:14], 0);

    dmi.read(DM_HARTINFO, d);
    expect_eq("hartinfo.dataaddr", d[11:0], 12'h380);
    expect_eq("hartinfo.datasize", d[15:12], DATA_COUNT);
    expect_eq("hartinfo.dataaccess", d[16], 1);
    expect_eq("hartinfo.nscratch", d[23:20], 2);

    dmi.read(DM_ABSTRACTCS, d);
    expect_eq("abstractcs.datacount", d[3:0], DATA_COUNT);
    expect_eq("abstractcs.progbufsize", d[28:24], PROGBUF_SIZE);
    expect_eq("abstractcs.busy", d[12], 0);
    expect_eq("abstractcs.cmderr", d[10:8], 0);

    dmi.read(DM_SBCS, d);
    expect_eq("sbcs.sbversion", d[31:29], 1);
    expect_eq("sbcs.sbasize", d[11:5], 32);
    expect_eq("sbcs.sbaccess8/16/32/64/128", d[4:0], 5'b00111);

    // data0..1 and progbuf0..7 hold what is written
    repeat (3) begin
      foreach (v[i]) begin
        v[i] = $urandom();
        dmi.write(i < DATA_COUNT ? DM_DATA0 + i : DM_PROGBUF0 + i - DATA_COUNT, v[i]);
      end
      foreach (v[i]) begin
        dmi.read(i < DATA_COUNT ? DM_DATA0 + i : DM_PROGBUF0 + i - DATA_COUNT, d);
        if (d != v[i]) `uvm_error("TEST", $sformatf("%s%0d = %08h, wrote %08h",
                       i < DATA_COUNT ? "data" : "progbuf", i < DATA_COUNT ? i : i - DATA_COUNT, d, v[i]))
      end
    end

    // ndmreset drives its pin
    dmi.write(DM_DMCONTROL, 32'h0000_0003);
    wait_cycles(5);
    expect_eq("ndmreset_o with dmcontrol.ndmreset=1", env.vif.ndmreset, 1);
    dmi.write(DM_DMCONTROL, 32'h0000_0001);
    wait_cycles(5);
    expect_eq("ndmreset_o with dmcontrol.ndmreset=0", env.vif.ndmreset, 0);

    // dmactive=0 resets the DM: data0 and progbuf0 go back to 0
    dmi.write(DM_DMCONTROL, 32'h0);
    wait_cycles(5);
    expect_eq("dmactive_o after dmactive=0", env.vif.dmactive, 0);
    activate();
    dmi.read(DM_DATA0, d);
    expect_eq("data0 after DM reset", d, 0);
    dmi.read(DM_PROGBUF0, d);
    expect_eq("progbuf0 after DM reset", d, 0);
  endtask
endclass

// ============================================================================
// Halt and resume handshakes with the (emulated) hart.
class debug_halt_resume_test extends debug_base_test;
  `uvm_component_utils(debug_halt_resume_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    bit [31:0] d;
    activate();
    expect_eq("debug_req_o before haltreq", env.vif.debug_req, 0);
    repeat (5) begin
      dmi.write(DM_DMCONTROL, 32'h8000_0001);
      wait_cycles(10);
      expect_eq("debug_req_o with haltreq", env.vif.debug_req, 1);
      poll_dmstatus(9, "allhalted");
      dmi.read(DM_DMSTATUS, d);
      expect_eq("dmstatus.anyhalted/allhalted while halted", d[9:8], 2'b11);
      expect_eq("dmstatus.anyrunning/allrunning while halted", d[11:10], 0);
      dmi.read(DM_HALTSUM0, d);
      expect_eq("haltsum0[0] while halted", d[0], 1);
      dmi.write(DM_DMCONTROL, 32'h0000_0001);
      wait_cycles(10);
      expect_eq("debug_req_o after clearing haltreq", env.vif.debug_req, 0);
      if (!env.hart.halted) `uvm_error("TEST", "hart left debug mode without a resume request")

      wait_cycles($urandom_range(0, 200));
      resume();
      dmi.read(DM_DMSTATUS, d);
      expect_eq("dmstatus.anyresumeack/allresumeack", d[17:16], 2'b11);
      expect_eq("dmstatus.anyrunning/allrunning after resume", d[11:10], 2'b11);
      expect_eq("dmstatus.anyhalted/allhalted after resume", d[9:8], 0);
      wait_cycles($urandom_range(0, 200));
    end
    // A command while the hart runs is rejected with cmderr = 4
    command(access_reg(16'h1008, 0), CMDERR_HALTRESUME);
    expect_eq("hart halts", env.hart.n_halts, 5);
    expect_eq("hart resumes", env.hart.n_resumes, 5);
  endtask
endclass

// ============================================================================
// Abstract "access register" commands: every GPR and some CSRs, written and read
// through data0. The hart emulator really executes the instructions the DM serves,
// so values are checked at both ends.
class debug_abstract_test extends debug_base_test;
  `uvm_component_utils(debug_abstract_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    bit [31:0] v, d;
    bit [11:0] csrs[] = '{12'h340, 12'h305, 12'h341, 12'h7B0};   // mscratch, mtvec, mepc, dcsr
    activate();
    halt();

    // Read every GPR as the hart has it
    for (int r = 0; r < 32; r++) begin
      reg_read(16'h1000 + r, d);
      expect_eq($sformatf("x%0d read", r), d, env.hart.regs[r]);
    end
    // Write random values, check the hart's register file, read back
    repeat (2) for (int r = 1; r < 32; r++) begin
      v = $urandom();
      reg_write(16'h1000 + r, v);
      if (env.hart.regs[r] != v) `uvm_error("TEST", $sformatf("x%0d in the hart = %08h after writing %08h", r, env.hart.regs[r], v))
      reg_read(16'h1000 + r, d);
      if (d != v) `uvm_error("TEST", $sformatf("x%0d read back %08h, wrote %08h", r, d, v))
    end
    // x0 stays 0
    reg_write(16'h1000, 32'hFFFF_FFFF);
    reg_read(16'h1000, d);
    expect_eq("x0 after writing it", d, 0);
    // CSRs
    foreach (csrs[i]) begin
      v = $urandom();
      reg_write(csrs[i], v);
      reg_read(csrs[i], d);
      expect_eq($sformatf("CSR %03h read back", csrs[i]), d, v);
      expect_eq($sformatf("CSR %03h in the hart", csrs[i]), env.hart.csr(csrs[i]), v);
    end
    // The scratch registers the DM borrows must survive a command
    for (int r = 8; r <= 10; r++) begin
      reg_write(16'h1000 + r, 32'h1234_5600 + r);
    end
    reg_read(16'h1009, d);
    expect_eq("s0 kept across a command on s1", env.hart.regs[8], 32'h1234_5608);
    expect_eq("a0 kept across a command on s1", env.hart.regs[10], 32'h1234_560A);

    // Unsupported: 64-bit access on RV32, register numbers above 0x3FFF, other command types
    command(access_reg(16'h1008, 0, 1, 0, 3'd3), CMDERR_NOTSUP);
    command(access_reg(16'hC000, 0), CMDERR_NOTSUP);
    command(32'h0200_0000, CMDERR_NOTSUP);        // cmdtype 2 (access memory) not implemented
    command(32'h0100_0000, CMDERR_NOTSUP);        // cmdtype 1 (quick access) not implemented
    // Still works afterwards
    reg_write(16'h1005, 32'hCAFE_F00D);
    reg_read(16'h1005, d);
    expect_eq("x5 after the rejected commands", d, 32'hCAFE_F00D);
    resume();
  endtask
endclass

// ============================================================================
// Program buffer: postexec runs it after the transfer; an illegal instruction
// produces cmderr = 3 (exception) and the hart stays halted.
class debug_progbuf_test extends debug_base_test;
  `uvm_component_utils(debug_progbuf_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction

  function bit [31:0] addi(bit [4:0] rd, bit [4:0] rs1, bit [11:0] imm);
    return {imm, rs1, 3'b000, rd, 7'h13};
  endfunction

  localparam bit [31:0] EBREAK = 32'h0010_0073;

  task body();
    bit [31:0] v, d;
    bit [11:0] k;
    activate();
    halt();

    repeat (10) begin
      v = $urandom();
      k = $urandom_range(0, 2047);
      // progbuf: x7 = x6 + k; x7 = x7 + 1; ebreak
      dmi.write(DM_PROGBUF0 + 0, addi(7, 6, k));
      dmi.write(DM_PROGBUF0 + 1, addi(7, 7, 1));
      dmi.write(DM_PROGBUF0 + 2, EBREAK);
      // write x6 and run the program buffer in one command
      dmi.write(DM_DATA0, v);
      command(access_reg(16'h1006, 1, 1, 1));
      reg_read(16'h1007, d);
      expect_eq("x7 = x6 + k + 1", d, v + k + 1);
      // postexec without transfer
      command(access_reg(16'h1000, 0, 0, 1));
      reg_read(16'h1007, d);
      expect_eq("x7 after a second run", d, v + k + 1);
    end

    // Exception in the program buffer
    dmi.write(DM_PROGBUF0 + 0, 32'hFFFF_FFFF);      // not a valid instruction
    dmi.write(DM_PROGBUF0 + 1, EBREAK);
    command(access_reg(16'h1000, 0, 0, 1), CMDERR_EXCEPTION);
    dmi.read(DM_DMSTATUS, d);
    expect_eq("dmstatus.allhalted after the exception", d[9], 1);
    // and the next command works again
    reg_write(16'h1006, 32'h0000_0010);
    reg_read(16'h1006, d);
    expect_eq("x6 after the exception", d, 32'h10);
    resume();
  endtask
endclass

// ============================================================================
// System bus access: 8/16/32-bit writes and reads, autoincrement, read-on-data,
// bus errors, misaligned and unsupported sizes. Bus transactions are checked
// against the request, data against the memory model.
class debug_sba_test extends debug_base_test;
  `uvm_component_utils(debug_sba_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction

  // sbcs fields
  function bit [31:0] sbcs(bit [2:0] access, bit readonaddr = 0, bit autoinc = 0, bit readondata = 0);
    return {11'h0, readonaddr, access, autoinc, readondata, 15'h0};
  endfunction

  task wait_sb_idle(output bit [31:0] cs);
    repeat (50) begin
      dmi.read(DM_SBCS, cs);
      if (!cs[21]) return;                         // sbbusy
    end
    `uvm_fatal("TEST", "sbcs.sbbusy stuck")
  endtask

  // Takes the next system-bus transaction and checks it.
  task expect_bus(bit we, bit [31:0] addr, bit [3:0] be, bit [31:0] wdata = 0);
    obi_item it;
    if (!env.sba_fifo.try_get(it)) begin
      `uvm_error("TEST", $sformatf("No system-bus transaction for %s %08h", we ? "write" : "read", addr))
      return;
    end
    // The DM puts the byte address on the bus for 8/16-bit accesses; the lanes are
    // selected by be, so only the word address is compared.
    if (it.we !== we || it.addr[31:2] !== addr[31:2] || (we && it.be !== be))
      `uvm_error("TEST", $sformatf("System bus: %s, expected %s addr=%08h be=%b", it.convert2string(),
                 we ? "WR" : "RD", {addr[31:2], 2'b00}, be))
    if (we) for (int i = 0; i < 4; i++)
      if (be[i] && it.wdata[8*i +: 8] !== wdata[8*i +: 8])
        `uvm_error("TEST", $sformatf("System bus write data %08h, expected %08h (be %b)", it.wdata, wdata, be))
  endtask

  function bit [3:0] be_of(bit [2:0] access, bit [1:0] off);
    case (access)
      0: return 4'b0001 << off;
      1: return 4'b0011 << off;
      default: return 4'b1111;
    endcase
  endfunction

  task body();
    bit [31:0] cs, d, a, v, mask;
    activate();
    wait_sb_idle(cs);
    expect_eq("sbcs.sberror at start", cs[14:12], 0);

    // Single accesses of each size at random aligned addresses
    for (int access = 0; access <= 2; access++) begin
      mask = (access == 0) ? 32'hFF : (access == 1) ? 32'hFFFF : 32'hFFFF_FFFF;
      repeat (12) begin
        a = $urandom_range(0, 32'h00FF_FFFF) & ~((1 << access) - 1);
        v = $urandom();
        dmi.write(DM_SBCS, sbcs(access, 1));
        dmi.write(DM_SBADDRESS0, a);               // read-on-address: one read
        wait_sb_idle(cs);
        expect_bus(0, a, be_of(access, a[1:0]));
        dmi.write(DM_SBDATA0, v);                  // write
        wait_sb_idle(cs);
        expect_bus(1, a, be_of(access, a[1:0]), v << (8 * a[1:0]));
        expect_eq($sformatf("memory after %0d-bit write at %08h", 8 << access, a),
                  (env.mem.word_at(a) >> (8 * a[1:0])) & mask, v & mask);
        dmi.write(DM_SBADDRESS0, a);               // read back
        wait_sb_idle(cs);
        expect_bus(0, a, be_of(access, a[1:0]));
        dmi.read(DM_SBDATA0, d);
        expect_eq($sformatf("%0d-bit read at %08h", 8 << access, a), d & mask, v & mask);
        expect_eq("sbcs.sberror", cs[14:12], 0);
      end
    end

    // Block write with autoincrement, then block read with read-on-data
    a = 32'h0010_0000 + 4 * $urandom_range(0, 1000);
    dmi.write(DM_SBCS, sbcs(2, 0, 1));
    dmi.write(DM_SBADDRESS0, a);
    for (int i = 0; i < 16; i++) begin
      dmi.write(DM_SBDATA0, 32'h0BAD_0000 + i);
      expect_bus(1, a + 4 * i, 4'hF, 32'h0BAD_0000 + i);
    end
    dmi.read(DM_SBADDRESS0, d);
    expect_eq("sbaddress0 after 16 autoincrement writes", d, a + 64);
    dmi.write(DM_SBCS, sbcs(2, 1, 1, 1));
    dmi.write(DM_SBADDRESS0, a);                   // first read
    for (int i = 0; i < 16; i++) begin
      wait_sb_idle(cs);
      dmi.read(DM_SBDATA0, d);                     // returns word i, starts the next read
      expect_eq($sformatf("block read word %0d", i), d, 32'h0BAD_0000 + i);
    end
    wait_sb_idle(cs);
    while (env.sba_fifo.used()) begin obi_item it; void'(env.sba_fifo.try_get(it)); end

    // Bus error -> sberror = 2, cleared by writing 1s
    dmi.write(DM_SBCS, sbcs(2, 1));
    dmi.write(DM_SBADDRESS0, 32'hF000_0010);
    wait_sb_idle(cs);
    expect_eq("sbcs.sberror after a bus error", cs[14:12], 2);
    dmi.write(DM_SBCS, sbcs(2) | 32'h0000_7000);
    dmi.read(DM_SBCS, cs);
    expect_eq("sbcs.sberror after clearing", cs[14:12], 0);

    // Misaligned 32-bit access -> sberror = 3, no bus transaction
    dmi.write(DM_SBCS, sbcs(2, 1));
    dmi.write(DM_SBADDRESS0, 32'h0000_1002);
    wait_sb_idle(cs);
    expect_eq("sbcs.sberror after a misaligned access", cs[14:12], 3);
    dmi.write(DM_SBCS, sbcs(2) | 32'h0000_7000);

    // 64-bit access on a 32-bit bus -> sberror = 4
    dmi.write(DM_SBCS, sbcs(3, 1));
    dmi.write(DM_SBADDRESS0, 32'h0000_1000);
    wait_sb_idle(cs);
    expect_eq("sbcs.sberror after a 64-bit access", cs[14:12], 4);
    dmi.write(DM_SBCS, sbcs(2) | 32'h0000_7000);
    wait_cycles(20);
    expect_eq("system-bus transactions for the rejected accesses", env.sba_fifo.used(), 1);   // only the bus-error read
  endtask
endclass

// ============================================================================
// aarpostincrement. The DM does not implement it (regno is never incremented), so by
// the debug spec the command must fail with cmderr = 2 rather than run as a plain
// access. dm_mem.sv has a branch meant to do exactly that, but it is only reached
// when transfer = 0. Fails on the current RTL (see README).
class debug_postincrement_test extends debug_base_test;
  `uvm_component_utils(debug_postincrement_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    bit [31:0] d;
    activate();
    halt();
    reg_write(16'h1008, 32'h0000_0008);
    reg_write(16'h1009, 32'h0000_0009);
    // Read x8 with postincrement: must be rejected
    command(access_reg(16'h1008, 0) | 32'h0008_0000, CMDERR_NOTSUP);
    dmi.read(DM_DATA0, d);
    `uvm_info("TEST", $sformatf("data0 after the postincrement read: %08h (x8 = 8, x9 = 9)", d), UVM_LOW)
    // Write x9 with postincrement: must be rejected, x9 unchanged
    dmi.write(DM_DATA0, 32'hFFFF_0009);
    command(access_reg(16'h1009, 1) | 32'h0008_0000, CMDERR_NOTSUP);
    expect_eq("x9 after a rejected write", env.hart.regs[9], 32'h0000_0009);
    resume();
  endtask
endclass
