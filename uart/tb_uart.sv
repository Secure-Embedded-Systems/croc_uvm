`include "obi_connect.svh"

module tb_uart;
  import uvm_pkg::*;
  import uart_env_pkg::*;

  localparam int unsigned IdW = croc_pkg::SbrObiCfg.IdWidth;

  logic clk = 1'b0;
  logic rst_n = 1'b0;
  always #5 clk = ~clk;   // 100 MHz
  initial begin
    repeat (5) @(posedge clk);
    rst_n <= 1'b1;
  end

  obi_if  obi (clk, rst_n);
  uart_if uif (clk, rst_n);

  croc_pkg::sbr_obi_req_t req;
  croc_pkg::sbr_obi_rsp_t rsp;
  `OBI_CONNECT(obi, req, rsp, IdW)

  obi_uart #(
    .ObiCfg    ( croc_pkg::SbrObiCfg     ),
    .obi_req_t ( croc_pkg::sbr_obi_req_t ),
    .obi_rsp_t ( croc_pkg::sbr_obi_rsp_t )
  ) dut (
    .clk_i     ( clk     ),
    .rst_ni    ( rst_n   ),
    .obi_req_i ( req     ),
    .obi_rsp_o ( rsp     ),
    .irq_o     ( uif.irq ),
    .irq_no    (         ),
    .rxd_i     ( uif.rxd ),
    .txd_o     ( uif.txd ),
    .cts_ni    ( 1'b1    ),   // modem inputs tied inactive, as in croc_domain
    .dsr_ni    ( 1'b1    ),
    .ri_ni     ( 1'b1    ),
    .cd_ni     ( 1'b1    ),
    .rts_no    (         ),
    .dtr_no    (         ),
    .out1_no   (         ),
    .out2_no   (         )
  );

  initial begin
    uvm_config_db#(virtual obi_if)::set(null, "uvm_test_top.env.obi", "vif", obi);
    uvm_config_db#(virtual uart_if)::set(null, "uvm_test_top.env*", "vif", uif);
    run_test();
  end
endmodule
