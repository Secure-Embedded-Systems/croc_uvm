// BROKEN example: applies backpressure (gnt low every other cycle) but answers every
// cycle req is high, including the cycles it did not grant.
module bad_rvalid_no_gnt #(
  parameter obi_pkg::obi_cfg_t ObiCfg = obi_pkg::ObiDefaultConfig,
  parameter type obi_req_t = logic,
  parameter type obi_rsp_t = logic
) (
  input  logic     clk_i,
  input  logic     rst_ni,
  input  obi_req_t obi_req_i,
  output obi_rsp_t obi_rsp_o
);
  logic toggle_q, rvalid_q;
  logic [ObiCfg.IdWidth-1:0] rid_q;
  always_ff @(posedge clk_i or negedge rst_ni)
    if (!rst_ni) begin toggle_q <= 1'b0; rvalid_q <= 1'b0; rid_q <= '0; end
    else begin
      toggle_q <= ~toggle_q;
      rvalid_q <= obi_req_i.req;              // BUG: should be obi_req_i.req && gnt
      rid_q    <= obi_req_i.a.aid;
    end
  always_comb begin
    obi_rsp_o         = '0;
    obi_rsp_o.gnt     = toggle_q;
    obi_rsp_o.rvalid  = rvalid_q;
    obi_rsp_o.r.rdata = '0;
    obi_rsp_o.r.rid   = rid_q;
  end
endmodule
