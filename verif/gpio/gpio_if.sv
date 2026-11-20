// Pad side of the GPIO block.
interface gpio_if (input logic clk, input logic rst_n);
  logic [31:0] gpio_i;        // testbench -> DUT (pads)
  logic [31:0] gpio_o;
  logic [31:0] gpio_oe;
  logic [31:0] gpio_in_sync;
  logic        irq;

  clocking drv_cb @(posedge clk);
    default output #1;
    output gpio_i;
  endclocking

  clocking mon_cb @(posedge clk);
    default input #1step;
    input gpio_i, gpio_o, gpio_oe, gpio_in_sync, irq;
  endclocking
endinterface
