class timer_base_test extends uvm_test;
  `uvm_component_utils(timer_base_test)

  timer_env env;
  obi_bus   bus;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    env = timer_env::type_id::create("env", this);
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

  task wr(bit [4:0] off, bit [31:0] data, bit [3:0] be = 4'hF);
    bus.wr(TIMER_BASE + off, data, be);
  endtask

  task rd(bit [4:0] off, output bit [31:0] data);
    bus.rd(TIMER_BASE + off, data);
  endtask

  task wait_expired(int unsigned max_cycles);
    repeat (max_cycles) begin
      if (env.vif.expired === 1'b1) return;
      wait_cycles(1);
    end
    `uvm_error("TEST", $sformatf("expired_o did not rise within %0d cycles", max_cycles))
  endtask

  function void report_phase(uvm_phase phase);
    uvm_report_server rs = uvm_report_server::get_server();
    int n = rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL);
    `uvm_info("RESULT", (n == 0) ? "*** TEST PASSED ***" : $sformatf("*** TEST FAILED (%0d errors) ***", n), UVM_NONE)
  endfunction
endclass

// Reset values, plus unmapped offsets (error responses).
class timer_reset_test extends timer_base_test;
  `uvm_component_utils(timer_reset_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    bit [31:0] d;
    rd(COUNT_OFF, d);  rd(COMPARE_OFF, d);  rd(CTRL_OFF, d);  rd(STATUS_OFF, d);
    rd(5'h10, d);      rd(5'h1C, d);
    wr(5'h10, '1);     wr(5'h14, '1);
  endtask
endclass

// One-shot compare: expired_o rises when COUNT reaches COMPARE and stays set until cleared.
class timer_compare_test extends timer_base_test;
  `uvm_component_utils(timer_compare_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    bit [31:0] d;
    repeat (5) begin
      int unsigned n = $urandom_range(10, 300);
      wr(COMPARE_OFF, n);
      wr(CTRL_OFF, 32'h1);                 // enable, no auto-reset
      rd(COUNT_OFF, d);
      wait_expired(n + 50);
      wait_cycles($urandom_range(1, 30));  // keeps counting past COMPARE
      rd(STATUS_OFF, d);
      rd(COUNT_OFF, d);
      wr(CTRL_OFF, 32'h0);
      wr(STATUS_OFF, 32'h1);               // clear expired
      rd(STATUS_OFF, d);
    end
  endtask
endclass

// Auto-reset: COUNT wraps to 0 at COMPARE and the timer keeps running.
class timer_autoreset_test extends timer_base_test;
  `uvm_component_utils(timer_autoreset_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    bit [31:0] d;
    int unsigned n = $urandom_range(10, 40);
    wr(COMPARE_OFF, n);
    wr(CTRL_OFF, 32'h3);                   // enable + auto-reset
    repeat (40) begin
      wait_cycles($urandom_range(0, 15));
      rd(COUNT_OFF, d);
      if ($urandom_range(0, 3) == 0) wr(STATUS_OFF, 32'h1);
    end
    wr(CTRL_OFF, 32'h0);
  endtask
endclass

// COUNT wrapping past 0xFFFFFFFF sets the sticky overflow flag.
class timer_overflow_test extends timer_base_test;
  `uvm_component_utils(timer_overflow_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    bit [31:0] d;
    wr(COMPARE_OFF, 32'h0);                // 0 = never expire
    wr(COUNT_OFF, 32'hFFFF_FFF0);
    wr(CTRL_OFF, 32'h1);
    wait_cycles(40);
    rd(STATUS_OFF, d);
    rd(COUNT_OFF, d);
    wr(STATUS_OFF, 32'h2);                 // clear overflow only
    rd(STATUS_OFF, d);
    wr(CTRL_OFF, 32'h0);
  endtask
endclass

// Random register traffic, byte enables and waits. The model checks every cycle.
class timer_random_test extends timer_base_test;
  `uvm_component_utils(timer_random_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    bit [31:0] d, v;
    bit [4:0]  off;
    repeat (400) begin
      off = {$urandom_range(0, 7), 2'b00};   // includes the unmapped offsets 0x10-0x1C
      case ($urandom_range(0, 9))
        0, 1, 2:  rd(off, d);
        3, 4, 5:  begin
                    case (off)
                      COUNT_OFF:   v = ($urandom_range(0, 7) == 0) ? 32'hFFFF_FF00 + $urandom_range(0, 255)
                                                                   : $urandom_range(0, 200);
                      COMPARE_OFF: v = $urandom_range(0, 200);
                      default:     v = $urandom();
                    endcase
                    wr(off, v, 4'($urandom_range(1, 15)));
                  end
        default:  wait_cycles($urandom_range(0, 100));
      endcase
    end
  endtask
endclass
