// Serial-side interface of the UART.
interface uart_if (input logic clk, input logic rst_n);
  logic rxd;   // testbench -> DUT
  logic txd;   // DUT -> testbench
  logic irq;   // DUT interrupt output

  clocking drv_cb @(posedge clk);
    default output #1;
    output rxd;
  endclocking

  clocking mon_cb @(posedge clk);
    default input #1step;
    input rxd, txd, irq;
  endclocking
endinterface
