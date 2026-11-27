// Memory-mapped register map for the CORDIC coprocessor
package cordichw_pkg;

  // Byte offsets from the coprocessor base address
  localparam logic [3:0] CORDIC_ANGLE_OFFSET  = 4'h0; // RW: input angle, fix<32,15>
  localparam logic [3:0] CORDIC_CTRL_OFFSET   = 4'h4; // W : bit0 = 1 starts a computation
  localparam logic [3:0] CORDIC_STATUS_OFFSET = 4'h8; // R : bit0 = DONE, bit1 = BUSY
  localparam logic [3:0] CORDIC_SINE_OFFSET   = 4'hC; // R : result, fix<32,15>

  localparam int CORDIC_STATUS_DONE_BIT = 0;
  localparam int CORDIC_STATUS_BUSY_BIT = 1;

endpackage
