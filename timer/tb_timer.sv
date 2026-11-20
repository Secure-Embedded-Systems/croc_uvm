`include "obi_connect.svh"

module tb_timer;
  import uvm_pkg::*;
  import timer_env_pkg::*;

  localparam int unsigned IdW = croc_pkg::SbrObiCfg.IdWidth;

  logic clk = 1'b0;
  logic rst_n = 1'b0;
  always #5 clk = ~clk;
  initial begin
    repeat (5) @(posedge clk);
    rst_n <= 1'b1;
  end

  obi_if   obi (clk, rst_n);
  timer_if tif (clk, rst_n);

  croc_pkg::sbr_obi_req_t req;
  croc_pkg::sbr_obi_rsp_t rsp;
  `OBI_CONNECT(obi, req, rsp, IdW)

  obi_timer #(
    .obi_req_t ( croc_pkg::sbr_obi_req_t ),
    .obi_rsp_t ( croc_pkg::sbr_obi_rsp_t )
  ) dut (
    .clk_i      ( clk          ),
    .rst_ni     ( rst_n        ),
    .obi_req_i  ( req          ),
    .obi_rsp_o  ( rsp          ),
    .expired_o  ( tif.expired  ),
    .overflow_o ( tif.overflow )
  );

  initial begin
    uvm_config_db#(virtual obi_if)::set(null, "uvm_test_top.env.obi", "vif", obi);
    uvm_config_db#(virtual timer_if)::set(null, "uvm_test_top.env", "vif", tif);
    run_test();
  end
endmodule
