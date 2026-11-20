// One OBI port (A + R channel, no rready) as seen by the fabric bench.
// Widths are fixed at their maximum (32-bit address/data, 8-bit IDs); narrower
// ports connect to the low bits and set id_width so that checks ignore the rest.
//
// obi_fab_if only ever carries continuous assignments (see obi_fab_connect.svh) and
// is what monitors, checkers and drivers sample. The bench samples on the FALLING
// edge: everything changes right after a rising edge, so the value at the falling
// edge is exactly what the next rising edge will see, in any simulator. What the bench drives goes into a separate obi_fab_drv_if:
//   - active manager:     fab_mgr_driver writes req/addr/we/be/wdata/aid there
//   - active subordinate: fab_sbr_responder writes gnt/rvalid/rdata/rid/err there
//   - passive port:       no obi_fab_drv_if, every signal comes from the DUT
// (Keeping them apart is also what Verilator needs to propagate signals written
// through a virtual interface into the DUT; there they go through a clocking block.)
interface obi_fab_if (input logic clk, input logic rst_n);
  // A channel
  logic        req;
  logic        gnt;
  logic [31:0] addr;
  logic        we;
  logic [ 3:0] be;
  logic [31:0] wdata;
  logic [ 7:0] aid;
  // R channel
  logic        rvalid;
  logic [31:0] rdata;
  logic [ 7:0] rid;
  logic        err;

endinterface

// Signals the bench drives on an active port, right after a rising edge.
interface obi_fab_drv_if (input logic clk);
  logic        req;
  logic [31:0] addr;
  logic        we;
  logic [ 3:0] be;
  logic [31:0] wdata;
  logic [ 7:0] aid;
  logic        gnt;
  logic        rvalid;
  logic [31:0] rdata;
  logic [ 7:0] rid;
  logic        err;

`ifdef VERILATOR
  // Used only under Verilator (see FAB_DRIVE in obi_fab_pkg.sv); other simulators use NBAs.
  clocking cb @(posedge clk);
    output req, addr, we, be, wdata, aid, gnt, rvalid, rdata, rid, err;
  endclocking
`endif

  // Driven low from time 0 (OBI R-2: req and rvalid low during reset).
  initial begin
    req = 0; addr = '0; we = 0; be = '0; wdata = '0; aid = '0;
    gnt = 0; rvalid = 0; rdata = '0; rid = '0; err = 0;
  end
endinterface
