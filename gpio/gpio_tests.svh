class gpio_base_test extends uvm_test;
  `uvm_component_utils(gpio_base_test)

  gpio_env env;
  obi_bus  bus;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    env = gpio_env::type_id::create("env", this);
  endfunction

  function void end_of_elaboration_phase(uvm_phase phase);
    bus = env.bus;
  endfunction

  task run_phase(uvm_phase phase);
    phase.raise_objection(this);
    env.vif.gpio_i <= '0;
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
    bus.wr(GPIO_BASE + off, data, be);
  endtask

  task rd(bit [11:0] off, output bit [31:0] data);
    bus.rd(GPIO_BASE + off, data);
  endtask

  // Change the input pads, then wait until the change has been synchronized.
  task set_pins(bit [31:0] v);
    env.vif.drv_cb.gpio_i <= v;
    @(env.vif.drv_cb);
    wait_cycles(SETTLE + 2);
  endtask

  function void report_phase(uvm_phase phase);
    uvm_report_server rs = uvm_report_server::get_server();
    int n = rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL);
    `uvm_info("RESULT", (n == 0) ? "*** TEST PASSED ***" : $sformatf("*** TEST FAILED (%0d errors) ***", n), UVM_NONE)
  endfunction
endclass

// Every register and an unmapped offset straight out of reset.
class gpio_reset_test extends gpio_base_test;
  `uvm_component_utils(gpio_reset_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    bit [31:0] d;
    bit [11:0] offs[] = '{DIR_OFF, EN_OFF, IN_OFF, OUT_OFF, TOGGLE_OFF, IE_OFF, STATUS_OFF, EDGE_OFF,
                          12'h004, 12'h400, 12'hFFC};
    foreach (offs[i]) rd(offs[i], d);
    wr(IN_OFF, '1);       // read-only: expect an error response
    wr(STATUS_OFF, '1);   // read-only: expect an error response
    wr(12'h404, '1);      // unmapped
  endtask
endclass

// Direction/enable/output/toggle writes with partial byte enables; pads checked every cycle.
class gpio_output_test extends gpio_base_test;
  `uvm_component_utils(gpio_output_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    bit [31:0] d;
    bit [11:0] offs[] = '{DIR_OFF, EN_OFF, OUT_OFF, TOGGLE_OFF};
    repeat (300) begin
      bit [11:0] off = offs[$urandom_range(0, 3)];
      if ($urandom_range(0, 3)) wr(off, $urandom(), 4'($urandom_range(1, 15)));
      else                      rd(off, d);
    end
  endtask
endclass

// Pad inputs read back through GPIO_IN with random direction/enable settings.
class gpio_input_test extends gpio_base_test;
  `uvm_component_utils(gpio_input_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    bit [31:0] d;
    repeat (8) begin
      wr(DIR_OFF, $urandom());
      wr(EN_OFF,  $urandom() | $urandom());   // mostly enabled
      wait_cycles(SETTLE + 2);
      repeat (10) begin
        set_pins($urandom());
        rd(IN_OFF, d);
      end
    end
  endtask
endclass

// Rising/falling edge interrupts: status register, clear-on-read and the irq line.
class gpio_irq_test extends gpio_base_test;
  `uvm_component_utils(gpio_irq_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    bit [31:0] d;
    repeat (6) begin
      wr(DIR_OFF,  $urandom() & $urandom());   // mostly inputs
      wr(EN_OFF,   '1);
      wr(EDGE_OFF, $urandom());
      wr(IE_OFF,   $urandom());
      wait_cycles(SETTLE + 2);
      repeat (8) begin
        set_pins($urandom());
        if ($urandom_range(0, 1)) begin
          rd(STATUS_OFF, d);
          wait_cycles(SETTLE + 2);
        end
      end
      rd(STATUS_OFF, d);
      wait_cycles(SETTLE + 2);
      rd(STATUS_OFF, d);    // must now read 0
      wait_cycles(SETTLE + 2);
    end
  endtask
endclass

// Everything mixed, in random order.
class gpio_random_test extends gpio_base_test;
  `uvm_component_utils(gpio_random_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    bit [31:0] d;
    bit [11:0] offs[] = '{DIR_OFF, EN_OFF, IN_OFF, OUT_OFF, TOGGLE_OFF, IE_OFF, STATUS_OFF, EDGE_OFF};
    repeat (400) begin
      case ($urandom_range(0, 3))
        0: begin
             wr(offs[$urandom_range(0, 7)], $urandom(), 4'($urandom_range(1, 15)));
             wait_cycles(SETTLE + 2);
           end
        1: rd(offs[$urandom_range(0, 7)], d);
        2: set_pins($urandom());
        3: wait_cycles($urandom_range(0, 5));
      endcase
    end
  endtask
endclass
