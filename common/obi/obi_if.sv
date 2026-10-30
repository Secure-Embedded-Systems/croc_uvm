// OBI subordinate-side interface used by all block-level testbenches.
// Widths are fixed at the maximum; the testbench connects only the bits the DUT uses.
interface obi_if (input logic clk, input logic rst_n);
  logic        req;
  logic        gnt;
  logic [31:0] addr;
  logic        we;
  logic [3:0]  be;
  logic [31:0] wdata;
  logic [7:0]  aid;
  logic        rvalid;
  logic [31:0] rdata;
  logic [7:0]  rid;
  logic        err;

  clocking drv_cb @(posedge clk);
    default input #1step output #1;
    output req, addr, we, be, wdata, aid;
    input  gnt, rvalid, rdata, rid, err;
  endclocking

  clocking mon_cb @(posedge clk);
    default input #1step;
    input req, gnt, addr, we, be, wdata, aid, rvalid, rdata, rid, err;
  endclocking

  // ---------------- OBI protocol checks ----------------
  // A-channel signals must stay stable while req is waiting for gnt.
  a_req_stable: assert property (@(posedge clk) disable iff (!rst_n)
      (req && !gnt) |=> (req && $stable(addr) && $stable(we) && $stable(be) &&
                         $stable(wdata) && $stable(aid)))
    else $error("OBI: A-channel changed or req dropped before gnt");

  // Handshake/valid signals from the DUT must never be X/Z out of reset.
  a_no_x_gnt: assert property (@(posedge clk) disable iff (!rst_n) !$isunknown(gnt))
    else $error("OBI: gnt is X/Z");
  a_no_x_rvalid: assert property (@(posedge clk) disable iff (!rst_n) !$isunknown(rvalid))
    else $error("OBI: rvalid is X/Z");
  a_no_x_rdata: assert property (@(posedge clk) disable iff (!rst_n)
      rvalid |-> !$isunknown({rdata, err}))
    else $error("OBI: rdata/err is X/Z while rvalid");
endinterface
