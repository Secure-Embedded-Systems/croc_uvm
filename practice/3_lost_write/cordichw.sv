// OBI memory-mapped wrapper for the CORDIC sine coprocessor
module cordichw import cordichw_pkg::*; #(
  parameter obi_pkg::obi_cfg_t ObiCfg    = obi_pkg::ObiDefaultConfig,
  parameter type               obi_req_t = logic,
  parameter type               obi_rsp_t = logic
) (
  input  logic     clk_i,
  input  logic     rst_ni,
  input  obi_req_t obi_req_i,
  output obi_rsp_t obi_rsp_o
);

  // Software-written registers
  logic signed [31:0] angle_q;

  // Hardware-written registers
  logic signed [31:0] sine_q;
  logic               done_q;
  logic               busy_q;

  // Start pulse to the CORDIC core
  logic               start_q;

  // CORDIC core signals
  logic signed [31:0] sine_out;
  logic               valid;

  // Decode the bus request
  logic       req, we;
  logic [3:0] offset;
  assign req    = obi_req_i.req;
  assign we     = obi_req_i.a.we;
  assign offset = {obi_req_i.a.addr[3:2], 2'b00};

  logic ctrl_start;
  assign ctrl_start = req && we && (offset == CORDIC_CTRL_OFFSET) && obi_req_i.a.wdata[0];

  // Response pipeline: one-cycle latency
  logic                      rvalid_q;
  logic [ObiCfg.IdWidth-1:0] rid_q;
  logic [31:0]               rdata_q;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      angle_q  <= '0;
      sine_q   <= '0;
      done_q   <= 1'b0;
      busy_q   <= 1'b0;
      start_q  <= 1'b0;
      rvalid_q <= 1'b0;
      rid_q    <= '0;
      rdata_q  <= '0;
    end else begin
      // Bus write to CTRL becomes a single-cycle start pulse
      start_q <= ctrl_start && !busy_q;

      // Software writes
      if (req && we && offset == CORDIC_ANGLE_OFFSET)
        angle_q <= obi_req_i.a.wdata;

      // Status: cleared on start, set when the core reports valid
      if (ctrl_start && !busy_q) begin
        done_q <= 1'b0;
        busy_q <= 1'b1;
      end else if (valid) begin
        done_q <= 1'b1;
        busy_q <= 1'b0;
        sine_q <= sine_out;
      end

      // Read data and response handshake
      rvalid_q <= req && !we;
      rid_q    <= obi_req_i.a.aid;
      if (req && !we) begin
        case (offset)
          CORDIC_ANGLE_OFFSET:  rdata_q <= angle_q;
          CORDIC_STATUS_OFFSET: rdata_q <= {30'b0, busy_q, done_q};
          CORDIC_SINE_OFFSET:   rdata_q <= sine_q;
          default:              rdata_q <= '0;
        endcase
      end
    end
  end

  // OBI response: always grant, respond next cycle
  always_comb begin
    obi_rsp_o         = '0;
    obi_rsp_o.gnt     = 1'b1;
    obi_rsp_o.rvalid  = rvalid_q;
    obi_rsp_o.r.rid   = rid_q;
    obi_rsp_o.r.rdata = rdata_q;
    obi_rsp_o.r.err   = 1'b0;
  end

  // CORDIC core
  cordic_sine i_cordic_sine (
    .clk         ( clk_i    ),
    .rst_n       ( rst_ni   ),
    .start       ( start_q  ),
    .input_angle ( angle_q  ),
    .sine_out    ( sine_out ),
    .valid       ( valid    )
  );

endmodule
