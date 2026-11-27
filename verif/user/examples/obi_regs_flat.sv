// Example user module, correct: the same registers with plain OBI signals instead of
// structs, and a 2-cycle latency with backpressure (gnt low while busy).
module obi_regs_flat (
  input  logic        clk_i,
  input  logic        rst_ni,
  input  logic        obi_req_i,
  output logic        obi_gnt_o,
  input  logic [31:0] obi_addr_i,
  input  logic        obi_we_i,
  input  logic [3:0]  obi_be_i,
  input  logic [31:0] obi_wdata_i,
  input  logic [2:0]  obi_aid_i,
  output logic        obi_rvalid_o,
  output logic [31:0] obi_rdata_o,
  output logic [2:0]  obi_rid_o,
  output logic        obi_err_o,
  output logic        irq_o
);
  logic [7:0][31:0] regs_q;
  logic [1:0]       busy_q;        // countdown to the response
  logic [31:0]      rdata_q;
  logic [2:0]       rid_q;
  assign obi_gnt_o    = (busy_q == 0);
  assign obi_rvalid_o = (busy_q == 1);
  assign obi_rdata_o  = rdata_q;
  assign obi_rid_o    = rid_q;
  assign obi_err_o    = 1'b0;
  assign irq_o        = regs_q[7][0];

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      regs_q <= '0; busy_q <= '0; rdata_q <= '0; rid_q <= '0;
    end else begin
      if (busy_q != 0) busy_q <= busy_q - 1;
      if (obi_req_i && obi_gnt_o) begin
        busy_q  <= 2;
        rid_q   <= obi_aid_i;
        rdata_q <= regs_q[obi_addr_i[4:2]];
        if (obi_we_i)
          for (int b = 0; b < 4; b++)
            if (obi_be_i[b]) regs_q[obi_addr_i[4:2]][8*b +: 8] <= obi_wdata_i[8*b +: 8];
      end
    end
  end
endmodule
