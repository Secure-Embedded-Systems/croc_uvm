// BROKEN example: always grants, but has only one response slot and a 2-cycle
// latency. A second request that arrives before the first is answered overwrites it,
// so a response is lost (the crossbar allows two requests in flight per port).
module bad_lost_rsp #(
  parameter obi_pkg::obi_cfg_t ObiCfg = obi_pkg::ObiDefaultConfig,
  parameter type obi_req_t = logic,
  parameter type obi_rsp_t = logic
) (
  input  logic     clk_i,
  input  logic     rst_ni,
  input  obi_req_t obi_req_i,
  output obi_rsp_t obi_rsp_o
);
  logic [1:0]  cnt_q;
  logic [ObiCfg.IdWidth-1:0] rid_q;
  always_ff @(posedge clk_i or negedge rst_ni)
    if (!rst_ni) begin cnt_q <= '0; rid_q <= '0; end
    else if (obi_req_i.req) begin cnt_q <= 2; rid_q <= obi_req_i.a.aid; end   // BUG: no gnt=0 while busy
    else if (cnt_q != 0) cnt_q <= cnt_q - 1;
  always_comb begin
    obi_rsp_o         = '0;
    obi_rsp_o.gnt     = 1'b1;
    obi_rsp_o.rvalid  = (cnt_q == 1);
    obi_rsp_o.r.rdata = 32'h1234_5678;
    obi_rsp_o.r.rid   = rid_q;
  end
endmodule
