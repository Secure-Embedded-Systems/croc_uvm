// RTC input and interrupt outputs of the CLINT.
interface clint_if (input logic clk, input logic rst_n);
  logic rtc;          // testbench -> DUT (ref_clk_i in Croc)
  logic sw_irq;       // software_irq_o
  logic timer_irq;    // timer_irq_o

  // Backdoor used by clint_rollover_test: toggling bd_strobe makes the testbench
  // overwrite the DUT's MTIME flops with bd_value (see tb_clint.sv).
  logic [63:0] bd_value;
  bit          bd_strobe;

  clocking drv_cb @(posedge clk);
    default output #1;
    output rtc;
  endclocking

  clocking mon_cb @(posedge clk);
    default input #1step;
    input rtc, sw_irq, timer_irq;
  endclocking
endinterface
