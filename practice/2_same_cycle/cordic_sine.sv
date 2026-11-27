// Iterative CORDIC sine, fix<32,15>, 16 iterations
module cordic_sine (
                   input  logic                clk,
                   input  logic                rst_n,
                   input  logic                start,
                   input  logic signed [31:0]  input_angle, // Fixed-point <int,15>
                   output logic signed [31:0]  sine_out,    // Fixed-point <int,15>
                   output logic                valid
                   );

  localparam int FRAC  = 15;
  localparam int NITER = FRAC + 1;

  localparam logic signed [31:0] PI2      = 32'sh0000_c90f; // pi/2
  localparam logic signed [31:0] PI       = 2 * PI2;        // pi
  localparam logic signed [31:0] PI3_2    = 3 * PI2;        // 3pi/2
  localparam logic signed [31:0] PI_2X    = 4 * PI2;        // 2pi
  localparam logic signed [31:0] AG_CONST = 32'sh0000_4dba; // 1/K

  // arctan(2^-i) lookup table
  function automatic logic signed [31:0] atan_lut(input logic [3:0] i);
    case (i)
      4'd0:  atan_lut = 32'sh6487;
      4'd1:  atan_lut = 32'sh3b58;
      4'd2:  atan_lut = 32'sh1f5b;
      4'd3:  atan_lut = 32'sh0fea;
      4'd4:  atan_lut = 32'sh07fd;
      4'd5:  atan_lut = 32'sh03ff;
      4'd6:  atan_lut = 32'sh01ff;
      4'd7:  atan_lut = 32'sh00ff;
      4'd8:  atan_lut = 32'sh007f;
      4'd9:  atan_lut = 32'sh003f;
      4'd10: atan_lut = 32'sh001f;
      4'd11: atan_lut = 32'sh000f;
      4'd12: atan_lut = 32'sh0007;
      4'd13: atan_lut = 32'sh0003;
      4'd14: atan_lut = 32'sh0001;
      default: atan_lut = 32'sh0000;
    endcase
  endfunction

  // Fold input angle into the first quadrant
  logic signed [31:0] wrapped;
  logic signed [31:0] adj_angle;
  logic               negate_in;

  always_comb begin
    wrapped = (input_angle > PI_2X) ? (input_angle - PI_2X) : input_angle;

    if (wrapped > PI3_2) begin
      adj_angle = PI_2X - wrapped;
      negate_in = 1'b1;
    end else if (wrapped > PI) begin
      adj_angle = wrapped - PI;
      negate_in = 1'b1;
    end else if (wrapped > PI2) begin
      adj_angle = PI - wrapped;
      negate_in = 1'b0;
    end else begin
      adj_angle = wrapped;
      negate_in = 1'b0;
    end
  end

  logic signed [31:0] x_q, y_q, curr_q, target_q;
  logic [3:0]         step_q;
  logic               negate_q;
  logic               busy_q;

  // Start decision in its own comb process to avoid a testbench race
  logic               load;
  always_comb load = start && !busy_q;

  // One CORDIC micro-rotation
  logic               rot_ccw;
  logic signed [31:0] x_shift, y_shift;
  logic signed [31:0] x_nxt, y_nxt, curr_nxt;

  always_comb begin
    rot_ccw = (target_q > curr_q);
    x_shift = x_q >>> step_q;
    y_shift = y_q >>> step_q;
    if (rot_ccw) begin
      x_nxt    = x_q - y_shift;
      y_nxt    = y_q + x_shift;
      curr_nxt = curr_q + atan_lut(step_q);
    end else begin
      x_nxt    = x_q + y_shift;
      y_nxt    = y_q - x_shift;
      curr_nxt = curr_q - atan_lut(step_q);
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      x_q      <= '0;
      y_q      <= '0;
      curr_q   <= '0;
      target_q <= '0;
      step_q   <= '0;
      negate_q <= 1'b0;
      busy_q   <= 1'b0;
      sine_out <= '0;
      valid    <= 1'b0;
    end else begin
      valid <= 1'b0;

      if (!busy_q) begin
        if (load) begin
          x_q      <= AG_CONST;
          y_q      <= '0;
          curr_q   <= '0;
          target_q <= adj_angle;
          negate_q <= negate_in;
          step_q   <= '0;
          busy_q   <= 1'b1;
        end
      end else begin
        x_q    <= x_nxt;
        y_q    <= y_nxt;
        curr_q <= curr_nxt;
        step_q <= step_q + 4'd1;

        // Last iteration: output result and pulse valid
        if (step_q == 4'(NITER - 1)) begin
          sine_out <= negate_q ? -y_nxt : y_nxt;
          valid    <= 1'b1;
          busy_q   <= 1'b0;
        end
      end
    end
  end

endmodule
