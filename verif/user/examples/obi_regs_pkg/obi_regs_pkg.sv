// Example user module, correct: like obi_regs, but with its own package and an include
// file in a sub-folder, to show that RTL=<folder> brings a module's own dependencies.
`include "regs_defs.svh"
module obi_regs_pkg import regs_cfg_pkg::*; #(
  parameter obi_pkg::obi_cfg_t ObiCfg = obi_pkg::ObiDefaultConfig,
  parameter type obi_req_t = logic,
  parameter type obi_rsp_t = logic
) (
  input  logic     clk_i,
  input  logic     rst_ni,
  input  obi_req_t obi_req_i,
  output obi_rsp_t obi_rsp_o
);
  logic [NumRegs-1:0][31:0] regs_q;
  logic rvalid_q;
  logic [31:0] rdata_q;
  logic [ObiCfg.IdWidth-1:0] rid_q;
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      regs_q <= {NumRegs{ResetValue}}; rvalid_q <= 1'b0; rdata_q <= '0; rid_q <= '0;
    end else begin
      rvalid_q <= obi_req_i.req;
      if (obi_req_i.req) begin
        rid_q   <= obi_req_i.a.aid;
        rdata_q <= regs_q[`REGS_SEL(obi_req_i.a.addr)];
        if (obi_req_i.a.we)
          for (int b = 0; b < 4; b++)
            if (obi_req_i.a.be[b]) regs_q[`REGS_SEL(obi_req_i.a.addr)][8*b +: 8] <= obi_req_i.a.wdata[8*b +: 8];
      end
    end
  end
  always_comb begin
    obi_rsp_o         = '0;
    obi_rsp_o.gnt     = 1'b1;
    obi_rsp_o.rvalid  = rvalid_q;
    obi_rsp_o.r.rdata = rdata_q;
    obi_rsp_o.r.rid   = rid_q;
  end
endmodule
