`include "obi_connect.svh"

module tb_gpio;
  import uvm_pkg::*;
  import gpio_env_pkg::*;

  localparam int unsigned IdW = croc_pkg::SbrObiCfg.IdWidth;

  logic clk = 1'b0;
  logic rst_n = 1'b0;
  always #5 clk = ~clk;
  initial begin
    repeat (5) @(posedge clk);
    rst_n <= 1'b1;
  end

  obi_if  obi (clk, rst_n);
  gpio_if gif (clk, rst_n);

  croc_pkg::sbr_obi_req_t req;
  croc_pkg::sbr_obi_rsp_t rsp;
  `OBI_CONNECT(obi, req, rsp, IdW)

  gpio #(
    .ObiCfg    ( croc_pkg::SbrObiCfg     ),
    .obi_req_t ( croc_pkg::sbr_obi_req_t ),
    .obi_rsp_t ( croc_pkg::sbr_obi_rsp_t ),
    .GpioCount ( 32                      )   // as in croc_chip
  ) dut (
    .clk_i          ( clk              ),
    .rst_ni         ( rst_n            ),
    .gpio_i         ( gif.gpio_i       ),
    .gpio_o         ( gif.gpio_o       ),
    .gpio_out_en_o  ( gif.gpio_oe      ),
    .gpio_in_sync_o ( gif.gpio_in_sync ),
    .interrupt_o    ( gif.irq          ),
    .obi_req_i      ( req              ),
    .obi_rsp_o      ( rsp              )
  );

  initial begin
    uvm_config_db#(virtual obi_if)::set(null, "uvm_test_top.env.obi", "vif", obi);
    uvm_config_db#(virtual gpio_if)::set(null, "uvm_test_top.env", "vif", gif);
    run_test();
  end
endmodule
