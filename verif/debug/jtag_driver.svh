// Bit-bangs IEEE 1149.1 JTAG on debug_if. All scans start and end in Run-Test/Idle.
// TMS/TDI change while TCK is low, TDO is sampled just before the rising edge.
class jtag_driver extends uvm_component;
  `uvm_component_utils(jtag_driver)

  virtual debug_if vif;
  realtime         half = 15ns;   // TCK = 33 MHz (+JTAG_HALF_NS=<n> overrides)
  int unsigned     n_tck;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    int unsigned h;
    if ($value$plusargs("JTAG_HALF_NS=%d", h)) half = h * 1ns;
  endfunction

  task run_phase(uvm_phase phase);
    vif.tck    = 1'b0;
    vif.tms    = 1'b1;
    vif.tdi    = 1'b0;
    vif.trst_n = 1'b0;
  endtask

  // One TCK cycle; returns TDO as seen before the rising edge.
  task clock(bit tms, bit tdi, output bit tdo);
    vif.tms = tms;
    vif.tdi = tdi;
    #(half);
    tdo = vif.tdo;
    if ($isunknown(vif.tdo)) `uvm_error("JTAG", "TDO is X/Z while being sampled")
    vif.tck = 1'b1;
    #(half);
    vif.tck = 1'b0;
    n_tck++;
  endtask

  task tms_seq(bit [7:0] bits, int unsigned n);   // LSB first
    bit unused;
    for (int i = 0; i < n; i++) clock(bits[i], 1'b0, unused);
  endtask

  // TRST pulse, then 5 x TMS=1 (Test-Logic-Reset), then Run-Test/Idle.
  task reset();
    vif.trst_n = 1'b0;
    #(4 * half);
    vif.trst_n = 1'b1;
    #(2 * half);
    tms_seq(8'b0001_1111, 6);
  endtask

  task idle(int unsigned n);
    tms_seq(8'b0, 1);
    repeat (n - 1) tms_seq(8'b0, 1);
  endtask

  // Shift 'len' bits (LSB first) through the selected register; returns what came out.
  task shift(bit [63:0] din, int unsigned len, output bit [63:0] dout);
    bit b;
    dout = '0;
    for (int i = 0; i < len; i++) begin
      clock(i == len - 1, din[i], b);   // TMS=1 on the last bit -> Exit1
      dout[i] = b;
    end
    tms_seq(8'b01, 2);                   // Update, Run-Test/Idle
  endtask

  task scan_ir(bit [4:0] ir, output bit [4:0] captured);
    bit [63:0] o;
    tms_seq(8'b0011, 4);                 // Select-DR, Select-IR, Capture-IR, Shift-IR
    shift(64'(ir), 5, o);
    captured = o[4:0];
  endtask

  task scan_dr(bit [63:0] din, int unsigned len, output bit [63:0] dout);
    tms_seq(8'b001, 3);                  // Select-DR, Capture-DR, Shift-DR
    shift(din, len, dout);
  endtask
endclass
