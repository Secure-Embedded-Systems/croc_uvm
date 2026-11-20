interface timer_if (input logic clk, input logic rst_n);
  logic expired;
  logic overflow;

  clocking mon_cb @(posedge clk);
    default input #1step;
    input expired, overflow;
  endclocking
endinterface
