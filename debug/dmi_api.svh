// RISC-V debug (0.13) DMI register access through the JTAG DTM, the way a debugger
// such as OpenOCD does it: DMIACCESS scans of {address, data, op}, with dtmcs.dmireset
// and a longer idle time when the DTM answers "busy".
class dmi_api extends uvm_object;
  `uvm_object_utils(dmi_api)

  localparam int unsigned ABITS = 7;
  localparam int unsigned DMI_W = ABITS + 34;

  jtag_driver  jtag;
  int unsigned idle_cycles = 4;
  bit [4:0]    cur_ir = 5'h1f;
  int unsigned n_reads, n_writes, n_busy;

  function new(string name = "dmi_api");
    super.new(name);
  endfunction

  task select(bit [4:0] ir);
    bit [4:0] cap;
    if (cur_ir == ir) return;
    jtag.scan_ir(ir, cap);
    cur_ir = ir;
  endtask

  task dtmcs(bit [31:0] wr, output bit [31:0] rd);
    bit [63:0] o;
    select(IR_DTMCS);
    jtag.scan_dr(64'(wr), 32, o);
    rd = o[31:0];
  endtask

  // One DMI operation; the result of the operation comes out with the next scan.
  task access(bit [ABITS-1:0] addr, bit [31:0] data, bit [1:0] op, output bit [31:0] rdata);
    bit [63:0] o;
    bit [31:0] d;
    select(IR_DMIACCESS);
    for (int attempt = 0; attempt < 20; attempt++) begin
      jtag.scan_dr({addr, data, op}, DMI_W, o);
      jtag.idle(idle_cycles);
      jtag.scan_dr('0, DMI_W, o);                // nop, collects the result
      if (o[1:0] == 2'd0) begin
        rdata = o[33:2];
        return;
      end
      if (o[1:0] != 2'd3)
        `uvm_error("DMI", $sformatf("DMI op %0d at %02h failed (status %0d)", op, addr, o[1:0]))
      n_busy++;
      idle_cycles += 4;
      dtmcs(32'h0001_0000, d);                   // dmireset
      select(IR_DMIACCESS);
    end
    `uvm_fatal("DMI", $sformatf("DMI stayed busy for address %02h", addr))
  endtask

  task read(bit [ABITS-1:0] addr, output bit [31:0] data);
    access(addr, '0, 2'd1, data);
    n_reads++;
    `uvm_info("DMI", $sformatf("read  %02h -> %08h", addr, data), UVM_HIGH)
  endtask

  task write(bit [ABITS-1:0] addr, bit [31:0] data);
    bit [31:0] unused;
    access(addr, data, 2'd2, unused);
    n_writes++;
    `uvm_info("DMI", $sformatf("write %02h <- %08h", addr, data), UVM_HIGH)
  endtask
endclass
