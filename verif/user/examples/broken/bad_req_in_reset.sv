// BROKEN example: an OBI manager whose req comes straight from logic that is
// already true while reset is asserted, so req is high during reset (OBI R-2:
// req must be low in reset). Otherwise like obi_reader.
module bad_req_in_reset #(
  parameter type sbr_req_t = logic,
  parameter type sbr_rsp_t = logic,
  parameter type mgr_req_t = logic,
  parameter type mgr_rsp_t = logic
) (
  input  logic     clk_i,
  input  logic     rst_ni,
  input  sbr_req_t sbr_req_i,
  output sbr_rsp_t sbr_rsp_o,
  output mgr_req_t mgr_req_o,
  input  mgr_rsp_t mgr_rsp_i
);
  logic [4:0]  issued_q, done_q;
  logic [31:0] sum_q;
  logic        rvalid_q;
  logic [2:0]  rid_q;

  // manager: one request at a time, address held until gnt
  always_comb begin
    mgr_req_o        = '0;
    mgr_req_o.req    = (issued_q < 16) && (issued_q == done_q);   // BUG: not gated by reset
    mgr_req_o.a.addr = 32'h1000_0000 + {issued_q, 2'b00};
    mgr_req_o.a.be   = 4'hf;
  end
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      issued_q <= '0; done_q <= '0; sum_q <= '0;
    end else begin
      if (mgr_req_o.req && mgr_rsp_i.gnt) issued_q <= issued_q + 1;
      if (mgr_rsp_i.rvalid) begin
        done_q <= done_q + 1;
        sum_q  <= sum_q + mgr_rsp_i.r.rdata;
      end
    end
  end

  // subordinate: read the checksum
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin rvalid_q <= 1'b0; rid_q <= '0; end
    else begin rvalid_q <= sbr_req_i.req; rid_q <= sbr_req_i.a.aid; end
  end
  always_comb begin
    sbr_rsp_o         = '0;
    sbr_rsp_o.gnt     = 1'b1;
    sbr_rsp_o.rvalid  = rvalid_q;
    sbr_rsp_o.r.rdata = sum_q;
    sbr_rsp_o.r.rid   = rid_q;
  end
endmodule
