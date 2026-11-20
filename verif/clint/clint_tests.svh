class clint_base_test extends uvm_test;
  `uvm_component_utils(clint_base_test)

  clint_env env;
  obi_bus   bus;

  // RTC drive: half period in clock cycles, picked at random in [rtc_min, rtc_max]
  // for every half period. +RTC_MIN=<n> / +RTC_MAX=<n> override. 0/0 stops the RTC.
  int unsigned rtc_min = 2, rtc_max = 12;
  bit          rtc_run = 1;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    env = clint_env::type_id::create("env", this);
    void'($value$plusargs("RTC_MIN=%d", rtc_min));
    void'($value$plusargs("RTC_MAX=%d", rtc_max));
    if (rtc_max < rtc_min) rtc_max = rtc_min;
  endfunction

  function void end_of_elaboration_phase(uvm_phase phase);
    bus = env.bus;
  endfunction

  task run_phase(uvm_phase phase);
    phase.raise_objection(this);
    env.vif.rtc <= 1'b0;
    wait (env.vif.rst_n === 1'b1);
    fork
      drive_rtc();
    join_none
    wait_cycles(5);
    body();
    wait_cycles(20);
    phase.drop_objection(this);
  endtask

  // Toggles rtc_i while rtc_run = 1 (tests can pause it).
  task drive_rtc();
    bit v = 0;
    if (rtc_max == 0) return;
    forever begin
      repeat ($urandom_range(rtc_min, rtc_max)) @(env.vif.drv_cb);
      if (rtc_run) begin
        v = !v;
        env.vif.drv_cb.rtc <= v;
      end
    end
  endtask

  virtual task body();
  endtask

  task wait_cycles(int unsigned n);
    repeat (n) @(posedge env.vif.clk);
  endtask

  task wr(bit [15:0] off, bit [31:0] data, bit [3:0] be = 4'hF);
    bus.wr(CLINT_BASE + off, data, be);
  endtask

  task rd(bit [15:0] off, output bit [31:0] data);
    bus.rd(CLINT_BASE + off, data);
  endtask

  // Reads the 64-bit MTIME the way Croc's software does (hi, lo, hi again).
  task read_mtime(output bit [63:0] t);
    bit [31:0] hi, lo, hi2;
    do begin
      rd(MTIME_HI_OFF, hi);
      rd(MTIME_LO_OFF, lo);
      rd(MTIME_HI_OFF, hi2);
    end while (hi != hi2);
    t = {hi, lo};
  endtask

  // Writes MTIMECMP without a spurious interrupt window (RISC-V privileged spec recipe).
  task write_mtimecmp(bit [63:0] v);
    wr(MTIMECMP_LO_OFF, 32'hFFFF_FFFF);
    wr(MTIMECMP_HI_OFF, v[63:32]);
    wr(MTIMECMP_LO_OFF, v[31:0]);
  endtask

  // Overwrites MTIME through the testbench backdoor. Called away from a clock edge;
  // the new value is visible from the next edge on.
  task backdoor_mtime(bit [63:0] v);
    @(negedge env.vif.clk);
    env.sb.set_mtime(env.mon.cycle + 1, v);
    env.vif.bd_value  = v;
    env.vif.bd_strobe = !env.vif.bd_strobe;
    `uvm_info("TEST", $sformatf("Backdoor: MTIME <= %016h", v), UVM_MEDIUM)
  endtask

  task wait_timer_irq(int unsigned max_cycles);
    repeat (max_cycles) begin
      if (env.vif.timer_irq === 1'b1) return;
      wait_cycles(1);
    end
    `uvm_error("TEST", $sformatf("timer_irq_o did not rise within %0d cycles", max_cycles))
  endtask

  function void report_phase(uvm_phase phase);
    uvm_report_server rs = uvm_report_server::get_server();
    int n = rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL);
    `uvm_info("RESULT", (n == 0) ? "*** TEST PASSED ***" : $sformatf("*** TEST FAILED (%0d errors) ***", n), UVM_NONE)
  endfunction
endclass

// Reset values, MTIME writes rejected, unmapped offsets.
class clint_reset_test extends clint_base_test;
  `uvm_component_utils(clint_reset_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    bit [31:0] d;
    bit [15:0] offs[] = '{MSIP_OFF, MTIMECMP_LO_OFF, MTIMECMP_HI_OFF, MTIME_LO_OFF, MTIME_HI_OFF,
                          16'h0004, 16'h4008, 16'hBFF4, 16'hFFFC};
    foreach (offs[i]) rd(offs[i], d);
    wr(MTIME_LO_OFF, '1);  wr(MTIME_HI_OFF, '1);   // read-only in Croc: error
    wr(16'h0004, '1);      wr(16'h8000, '1);       // unmapped: error
    foreach (offs[i]) rd(offs[i], d);
  endtask
endclass

// MSIP drives software_irq_o; only byte 0 bit 0 is implemented.
class clint_msip_test extends clint_base_test;
  `uvm_component_utils(clint_msip_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    bit [31:0] d;
    repeat (60) begin
      wr(MSIP_OFF, $urandom(), $urandom_range(0, 1) ? 4'hF : 4'($urandom_range(1, 15)));
      wait_cycles($urandom_range(0, 4));
      rd(MSIP_OFF, d);
    end
    wr(MSIP_OFF, 0);
  endtask
endclass

// MTIME follows rtc_i at different RTC speeds, including one change per clock.
class clint_mtime_test extends clint_base_test;
  `uvm_component_utils(clint_mtime_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    bit [63:0] t0, t1;
    int unsigned speeds[][2] = '{'{1, 1}, '{1, 3}, '{2, 12}, '{20, 60}};
    foreach (speeds[i]) begin
      rtc_min = speeds[i][0];
      rtc_max = speeds[i][1];
      read_mtime(t0);
      repeat (30) begin
        bit [31:0] d;
        wait_cycles($urandom_range(0, 40));
        rd(MTIME_LO_OFF, d);
      end
      read_mtime(t1);
      `uvm_info("TEST", $sformatf("RTC half period %0d-%0d cycles: MTIME %0d -> %0d",
                speeds[i][0], speeds[i][1], t0, t1), UVM_LOW)
      if (t1 <= t0) `uvm_error("TEST", "MTIME did not advance")
    end
  endtask
endclass

// MTIMECMP compare: the interrupt rises when MTIME reaches MTIMECMP and drops when
// MTIMECMP is moved ahead again. Includes compares that differ only in the high word.
class clint_timer_irq_test extends clint_base_test;
  `uvm_component_utils(clint_timer_irq_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    bit [63:0] t;
    rtc_min = 1; rtc_max = 2;
    repeat (8) begin
      read_mtime(t);
      write_mtimecmp(t + $urandom_range(5, 60));
      wait_timer_irq(1000);
      wait_cycles($urandom_range(0, 20));
      write_mtimecmp(64'hFFFF_FFFF_FFFF_FFFF);    // effectively never
      wait_cycles(5);
    end
    // High word only: mtimecmp = {1, 0} is far in the future, {0, x} is in the past
    write_mtimecmp(64'h0000_0001_0000_0000);
    wait_cycles(20);
    write_mtimecmp(64'h0000_0000_0000_0001);
    wait_cycles(20);
    write_mtimecmp(64'hFFFF_FFFF_FFFF_FFFF);
  endtask
endclass

// 32-bit carry of MTIME: the backdoor puts MTIME just below 2^32, the RTC carries it
// over while software reads it, and MTIMECMP fires right after the carry.
class clint_rollover_test extends clint_base_test;
  `uvm_component_utils(clint_rollover_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    bit [63:0] t;
    bit [31:0] d;
    rtc_min = 1; rtc_max = 2;
    write_mtimecmp(64'h0000_0001_0000_0008);
    backdoor_mtime(64'h0000_0000_FFFF_FFF0);
    repeat (60) begin
      rd($urandom_range(0, 1) ? MTIME_LO_OFF : MTIME_HI_OFF, d);
    end
    read_mtime(t);
    if (t < 64'h1_0000_0000) `uvm_error("TEST", $sformatf("MTIME=%016h did not carry into the high word", t))
    wait_timer_irq(500);
    // Top of the 64-bit range
    write_mtimecmp(64'hFFFF_FFFF_FFFF_FFFF);
    backdoor_mtime(64'hFFFF_FFFF_FFFF_FFF8);
    wait_cycles(150);   // wraps to 0: interrupt must drop again
    read_mtime(t);
    write_mtimecmp(64'hFFFF_FFFF_FFFF_FFFF);
  endtask
endclass

// Random register traffic, byte enables, RTC speeds and gaps; checked every cycle.
class clint_random_test extends clint_base_test;
  `uvm_component_utils(clint_random_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    bit [31:0] d, v;
    bit [15:0] offs[] = '{MSIP_OFF, MTIMECMP_LO_OFF, MTIMECMP_HI_OFF, MTIME_LO_OFF, MTIME_HI_OFF};
    repeat (600) begin
      bit [15:0] off = ($urandom_range(0, 9) == 0) ? 16'({$urandom_range(0, 'h3FFF), 2'b00})
                                                    : offs[$urandom_range(0, 4)];
      case ($urandom_range(0, 9))
        0, 1, 2, 3: rd(off, d);
        4, 5, 6: begin
          v = (off == MTIMECMP_HI_OFF) ? $urandom_range(0, 1) : $urandom_range(0, 3000);
          wr(off, v, $urandom_range(0, 2) ? 4'hF : 4'($urandom_range(1, 15)));
        end
        7: begin
          rtc_min = $urandom_range(1, 10);
          rtc_max = rtc_min + $urandom_range(0, 20);
        end
        default: wait_cycles($urandom_range(0, 50));
      endcase
    end
  endtask
endclass
