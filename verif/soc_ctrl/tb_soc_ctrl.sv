`include "obi_connect.svh"

module tb_soc_ctrl;
  import uvm_pkg::*;
  import soc_ctrl_env_pkg::*;

  localparam int unsigned IdW = croc_pkg::SbrObiCfg.IdWidth;

  logic clk = 1'b0;
  logic rst_n = 1'b0;
  always #5 clk = ~clk;
  initial begin
    repeat (5) @(posedge clk);
    rst_n <= 1'b1;
  end

  obi_if      obi (clk, rst_n);
  soc_ctrl_if sif (clk, rst_n);

  croc_pkg::sbr_obi_req_t req;
  croc_pkg::sbr_obi_rsp_t rsp;
  `OBI_CONNECT(obi, req, rsp, IdW)

  // Same parameters as in croc_domain.sv
  soc_ctrl_regs #(
    .obi_req_t       ( croc_pkg::sbr_obi_req_t ),
    .obi_rsp_t       ( croc_pkg::sbr_obi_rsp_t ),
    .BootAddrDefault ( croc_pkg::BootAddr      )
  ) dut (
    .clk_i      ( clk          ),
    .rst_ni     ( rst_n        ),
    .obi_req_i  ( req          ),
    .obi_rsp_o  ( rsp          ),
    .fetch_en_o ( sif.fetch_en ),
    .sram_dly_o ( sif.sram_dly )
  );

  initial begin
    uvm_config_db#(virtual obi_if)::set(null, "uvm_test_top.env.obi", "vif", obi);
    uvm_config_db#(virtual soc_ctrl_if)::set(null, "uvm_test_top.env", "vif", sif);
    run_test();
  end
endmodule
