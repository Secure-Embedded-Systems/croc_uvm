// Output side of the SoC control registers.
interface soc_ctrl_if (input logic clk, input logic rst_n);
  logic fetch_en;
  logic sram_dly;

  clocking mon_cb @(posedge clk);
    default input #1step;
    input fetch_en, sram_dly;
  endclocking
endinterface
