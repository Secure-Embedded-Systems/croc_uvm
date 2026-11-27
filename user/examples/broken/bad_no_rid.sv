// BROKEN example: forgets to return the request ID (rid is always 0).
// (Croc's struct types). Byte enables honoured, aid echoed in rid, the response one
// cycle after the grant, err=1 for offsets past the registers.
module bad_no_rid #(
  parameter obi_pkg::obi_cfg_t ObiCfg = obi_pkg::ObiDefaultConfig,
  parameter type obi_req_t = logic,
  parameter type obi_rsp_t = logic
) (
  input  logic     clk_i,
  input  logic     rst_ni,
  input  obi_req_t obi_req_i,
  output obi_rsp_t obi_rsp_o
);
  logic [7:0][31:0] regs_q;
  logic             rvalid_q, err_q;
  logic [31:0]      rdata_q;
  logic [ObiCfg.IdWidth-1:0] rid_q;
  logic [2:0]       sel;
  assign sel = obi_req_i.a.addr[4:2];

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      regs_q <= '0; rvalid_q <= 1'b0; err_q <= 1'b0; rdata_q <= '0; rid_q <= '0;
    end else begin
      rvalid_q <= obi_req_i.req;            // gnt is always 1, so every req is accepted
      if (obi_req_i.req) begin
        rid_q   <= obi_req_i.a.aid;
        err_q   <= |obi_req_i.a.addr[11:5];
        rdata_q <= regs_q[sel];
        if (obi_req_i.a.we && !(|obi_req_i.a.addr[11:5]))
          for (int b = 0; b < 4; b++)
            if (obi_req_i.a.be[b]) regs_q[sel][8*b +: 8] <= obi_req_i.a.wdata[8*b +: 8];
      end
    end
  end

  always_comb begin
    obi_rsp_o         = '0;
    obi_rsp_o.gnt     = 1'b1;
    obi_rsp_o.rvalid  = rvalid_q;
    obi_rsp_o.r.rdata = rdata_q;
    obi_rsp_o.r.rid   = '0;          // BUG: must be rid_q (the aid of the request)
    obi_rsp_o.r.err   = err_q;
  end
endmodule
