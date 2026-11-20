class bootrom_base_test extends uvm_test;
  `uvm_component_utils(bootrom_base_test)

  bootrom_env env;
  obi_bus     bus;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    env = bootrom_env::type_id::create("env", this);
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

  task read_all(bit [31:0] base);
    bit [31:0] d;
    for (int a = 0; a < 'h1000; a += 4) bus.rd(base + a, d);
  endtask

  function void report_phase(uvm_phase phase);
    uvm_report_server rs = uvm_report_server::get_server();
    int n = rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL);
    `uvm_info("RESULT", (n == 0) ? "*** TEST PASSED ***" : $sformatf("*** TEST FAILED (%0d errors) ***", n), UVM_NONE)
  endfunction
endclass

// Every word of the 4 KiB ROM, in order, against bootrom.S.
class bootrom_contents_test extends bootrom_base_test;
  `uvm_component_utils(bootrom_contents_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    read_all(BOOTROM_BASE);
  endtask
endclass

// Writes anywhere are rejected and leave the contents unchanged.
class bootrom_write_test extends bootrom_base_test;
  `uvm_component_utils(bootrom_write_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    for (int a = 0; a < 'h400; a += 4)          // every word of the four sections
      bus.wr(BOOTROM_BASE + a, $urandom(), 4'($urandom_range(1, 15)));
    repeat (100) bus.wr(BOOTROM_BASE + {$urandom_range(0, 'hFFF), 2'b00}, $urandom());
    read_all(BOOTROM_BASE);
  endtask
endclass

// Random reads and writes over the whole 16 KiB window, random byte enables.
class bootrom_random_test extends bootrom_base_test;
  `uvm_component_utils(bootrom_random_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    bit [31:0] d;
    repeat (1500) begin
      // Mostly the implemented sections, sometimes anywhere in the window
      bit [31:0] a = ($urandom_range(0, 3) == 0) ? {$urandom_range(0, BOOTROM_SIZE / 4 - 1), 2'b00}
                                                  : {$urandom_range(0, 'h3FF / 4), 2'b00};
      if ($urandom_range(0, 4) == 0) bus.wr(BOOTROM_BASE + a, $urandom(), 4'($urandom_range(1, 15)));
      else                           bus.rd(BOOTROM_BASE + a, d);
    end
  endtask
endclass
