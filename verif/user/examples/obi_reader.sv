// Example user module, correct: an OBI manager. A write to its register starts it:
// it then reads the first 4 words of SRAM (like a tiny DMA) and keeps a checksum,
// which a read of the register returns. It never reads memory nobody has written
// (in 4-state simulation that returns X, which the checker reports).
module obi_reader #(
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
  logic [2:0]  issued_q, done_q;
  logic        busy_q;
  logic        run_q;          // set one cycle after reset: req must be low during reset
  logic [31:0] sum_q;
  logic        rvalid_q;
  logic [2:0]  rid_q;

  // manager: one request at a time, address held until gnt
  always_comb begin
    mgr_req_o        = '0;
    mgr_req_o.req    = run_q && busy_q && (issued_q < 4) && (issued_q == done_q);
    mgr_req_o.a.addr = 32'h1000_0000 + {27'b0, issued_q, 2'b00};
    mgr_req_o.a.be   = 4'hf;
  end
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      issued_q <= '0; done_q <= '0; sum_q <= '0; run_q <= 1'b0; busy_q <= 1'b0;
    end else begin
      run_q <= 1'b1;
      if (!busy_q && sbr_req_i.req && sbr_req_i.a.we) begin   // start
        busy_q <= 1'b1; issued_q <= '0; done_q <= '0; sum_q <= '0;
      end
      if (busy_q && done_q == 4) busy_q <= 1'b0;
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
