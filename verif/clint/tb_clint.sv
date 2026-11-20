`include "obi_connect.svh"

module tb_clint;
  import uvm_pkg::*;
  import clint_env_pkg::*;

  localparam int unsigned IdW = croc_pkg::SbrObiCfg.IdWidth;

  logic clk = 1'b0;
  logic rst_n = 1'b0;
  always #5 clk = ~clk;
  initial begin
    repeat (5) @(posedge clk);
    rst_n <= 1'b1;
  end

  obi_if   obi (clk, rst_n);
  clint_if cif (clk, rst_n);

  croc_pkg::sbr_obi_req_t req;
  croc_pkg::sbr_obi_rsp_t rsp;
  `OBI_CONNECT(obi, req, rsp, IdW)

  // Same parameters as in croc_domain.sv
  clint #(
    .obi_req_t ( croc_pkg::sbr_obi_req_t ),
    .obi_rsp_t ( croc_pkg::sbr_obi_rsp_t )
  ) dut (
    .clk_i          ( clk           ),
    .rst_ni         ( rst_n         ),
    .rtc_i          ( cif.rtc       ),
    .software_irq_o ( cif.sw_irq    ),
    .timer_irq_o    ( cif.timer_irq ),
    .obi_req_i      ( req           ),
    .obi_rsp_o      ( rsp           )
  );

  // Backdoor for clint_rollover_test: MTIME is read-only over the bus and reaching
  // 2^32 by counting would take billions of RTC edges, so the test overwrites the
  // flops between two clock edges. force + release leaves the new value in place
  // until the next clock edge updates it as usual (IEEE 1800 10.6.2).
  always @(cif.bd_strobe) begin
    force dut.mtime_q = cif.bd_value;
    #0 release dut.mtime_q;
  end

  initial begin
    uvm_config_db#(virtual obi_if)::set(null, "uvm_test_top.env.obi", "vif", obi);
    uvm_config_db#(virtual clint_if)::set(null, "uvm_test_top.env", "vif", cif);
    run_test();
  end
endmodule
