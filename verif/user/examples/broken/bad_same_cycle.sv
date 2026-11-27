// BROKEN example: answers in the same cycle as the grant (rvalid = req). OBI needs the
// response at least one cycle after the handshake.
module bad_same_cycle #(
  parameter obi_pkg::obi_cfg_t ObiCfg = obi_pkg::ObiDefaultConfig,
  parameter type obi_req_t = logic,
  parameter type obi_rsp_t = logic
) (
  input  logic     clk_i,
  input  logic     rst_ni,
  input  obi_req_t obi_req_i,
  output obi_rsp_t obi_rsp_o
);
  logic [31:0] reg_q;
  always_ff @(posedge clk_i or negedge rst_ni)
    if (!rst_ni) reg_q <= '0;
    else if (obi_req_i.req && obi_req_i.a.we) reg_q <= obi_req_i.a.wdata;
  always_comb begin
    obi_rsp_o         = '0;
    obi_rsp_o.gnt     = 1'b1;
    obi_rsp_o.rvalid  = obi_req_i.req;     // BUG: should be a register (one cycle later)
    obi_rsp_o.r.rdata = reg_q;
    obi_rsp_o.r.rid   = obi_req_i.a.aid;
  end
endmodule
