class soc_ctrl_base_test extends uvm_test;
  `uvm_component_utils(soc_ctrl_base_test)

  soc_ctrl_env env;
  obi_bus      bus;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    env = soc_ctrl_env::type_id::create("env", this);
  endfunction

  function void end_of_elaboration_phase(uvm_phase phase);
    bus = env.bus;
  endfunction

  task run_phase(uvm_phase phase);
    phase.raise_objection(this);
    wait (env.vif.rst_n === 1'b1);
    wait_cycles(5);
    body();
    wait_cycles(20);
    phase.drop_objection(this);
  endtask

  virtual task body();
  endtask

  task wait_cycles(int unsigned n);
    repeat (n) @(posedge env.vif.clk);
  endtask

  task wr(bit [11:0] off, bit [31:0] data, bit [3:0] be = 4'hF);
    bus.wr(SOC_CTRL_BASE + off, data, be);
  endtask

  task rd(bit [11:0] off, output bit [31:0] data);
    bus.rd(SOC_CTRL_BASE + off, data);
  endtask

  function void report_phase(uvm_phase phase);
    uvm_report_server rs = uvm_report_server::get_server();
    int n = rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL);
    `uvm_info("RESULT", (n == 0) ? "*** TEST PASSED ***" : $sformatf("*** TEST FAILED (%0d errors) ***", n), UVM_NONE)
  endfunction
endclass

// Every register straight out of reset, including INFO, plus unmapped offsets.
class soc_ctrl_reset_test extends soc_ctrl_base_test;
  `uvm_component_utils(soc_ctrl_reset_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    bit [31:0] d;
    for (int o = 0; o < 'h20; o += 4) rd(12'(o), d);   // six registers + 0x18, 0x1C (unmapped)
    rd(INFO_OFF, d);
    `uvm_info("TEST", $sformatf("INFO = %08h: version %0d, %0d SRAM bank(s) of %0d words, core id %0d, iDMA %0d, PMP %0d",
              d, d[31:28], d[15:13], d[12:5] * 64, d[23:21], d[27], d[20]), UVM_LOW)
  endtask
endclass

// Full-word writes and read-back of every R/W register, INFO write rejected.
class soc_ctrl_rw_test extends soc_ctrl_base_test;
  `uvm_component_utils(soc_ctrl_rw_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    bit [31:0] d;
    bit [11:0] rw[] = '{BOOTADDR_OFF, FETCHEN_OFF, CORESTATUS_OFF, BOOTMODE_OFF, SRAM_DLY_OFF};
    repeat (20) begin
      foreach (rw[i]) wr(rw[i], $urandom());
      foreach (rw[i]) rd(rw[i], d);
    end
    // Walking ones/zeros on the 32-bit registers
    for (int b = 0; b < 32; b++) begin
      wr(BOOTADDR_OFF, 32'h1 << b);   rd(BOOTADDR_OFF, d);
      wr(CORESTATUS_OFF, ~(32'h1 << b)); rd(CORESTATUS_OFF, d);
    end
    wr(INFO_OFF, '1);                 // read-only: error, value unchanged
    rd(INFO_OFF, d);
    wr(12'h018, '1);  wr(12'h01C, '1);  // unmapped: error
    wr(FETCHEN_OFF, 32'h1);
  endtask
endclass

// The two output pins follow FETCHEN and SRAM_DLY (checked every cycle).
class soc_ctrl_outputs_test extends soc_ctrl_base_test;
  `uvm_component_utils(soc_ctrl_outputs_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    repeat (50) begin
      wr($urandom_range(0, 1) ? FETCHEN_OFF : SRAM_DLY_OFF, $urandom());
      wait_cycles($urandom_range(0, 5));
    end
  endtask
endclass

// Partial byte enables. Under the OBI spec only the enabled bytes change.
// Fails on the current RTL (see README); +SOC_CTRL_RTL_BE models the RTL instead.
class soc_ctrl_byte_enable_test extends soc_ctrl_base_test;
  `uvm_component_utils(soc_ctrl_byte_enable_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    bit [31:0] d;
    // Byte stores to BOOTADDR, as `sb` from software would produce
    wr(BOOTADDR_OFF, 32'h1000_0000);
    wr(BOOTADDR_OFF, 32'h0000_8000, 4'b0010);   // set byte 1 only -> expect 0x1000_8000
    rd(BOOTADDR_OFF, d);
    // A write to FETCHEN that does not enable byte 0 must not clear fetch enable
    wr(FETCHEN_OFF, 32'h1);
    wr(FETCHEN_OFF, 32'h0, 4'b1110);
    rd(FETCHEN_OFF, d);
    // Random partial writes everywhere
    repeat (100) begin
      bit [11:0] off = {$urandom_range(0, 5), 2'b00};
      if ($urandom_range(0, 1)) wr(off, $urandom(), 4'($urandom_range(1, 15)));
      else                      rd(off, d);
    end
    wr(FETCHEN_OFF, 32'h1);
  endtask
endclass

// Everything mixed: random offsets across the 4 KiB window (aliases, unmapped
// offsets) and random gaps. Full-word writes, so it is independent of the byte-enable
// issue; +SOC_CTRL_BE_MIX adds random byte enables (needs +SOC_CTRL_RTL_BE on the
// current RTL).
class soc_ctrl_random_test extends soc_ctrl_base_test;
  `uvm_component_utils(soc_ctrl_random_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    bit [31:0] d;
    bit        be_mix = $test$plusargs("SOC_CTRL_BE_MIX");
    repeat (500) begin
      bit [11:0] off = ($urandom_range(0, 3) == 0) ? 12'({$urandom_range(0, 1023), 2'b00})
                                                    : 12'({$urandom_range(0, 7), 2'b00});
      case ($urandom_range(0, 4))
        0, 1: rd(off, d);
        2, 3: wr(off, $urandom(), be_mix ? 4'($urandom_range(1, 15)) : 4'hF);
        4:    wait_cycles($urandom_range(0, 10));
      endcase
    end
    wr(FETCHEN_OFF, 32'h1);
  endtask
endclass
