// The debug module's system-bus port (OBI manager side): the DM drives the request,
// sba_mem drives the response. No clocking-block outputs, so the DM's ports can be
// connected directly.
interface sba_if (input logic clk, input logic rst_n);
  logic        req;
  logic        gnt;
  logic [31:0] addr;
  logic        we;
  logic [3:0]  be;
  logic [31:0] wdata;
  logic        rvalid;
  logic [31:0] rdata;
  logic        err;

  clocking mon_cb @(posedge clk);
    default input #1step;
    input req, gnt, addr, we, be, wdata, rvalid, rdata, err;
  endclocking

  a_req_stable: assert property (@(posedge clk) disable iff (!rst_n)
      (req && !gnt) |=> (req && $stable(addr) && $stable(we) && $stable(be) && $stable(wdata)))
    else $error("SBA: request changed or dropped before gnt");
endinterface
