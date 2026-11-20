// JTAG DTM + debug module, connected exactly as in croc_domain.sv. The DM's memory
// port (where the core fetches the debug ROM) is driven by the hart emulator through
// an OBI agent; its system-bus port goes to a memory model.
module tb_debug;
  import uvm_pkg::*;
  import debug_env_pkg::*;

  localparam int unsigned IdW = croc_pkg::SbrObiCfg.IdWidth;

  logic clk = 1'b0;
  logic rst_n = 1'b0;
  always #5 clk = ~clk;
  initial begin
    repeat (5) @(posedge clk);
    rst_n <= 1'b1;
  end

  debug_if dif     (clk, rst_n);
  obi_if   hart    (clk, rst_n);   // DM memory port, driven by the hart emulator
  sba_if   sba     (clk, rst_n);   // DM system-bus port, answered by sba_mem

  // Same hart info as croc_domain.sv
  localparam dm::hartinfo_t HARTINFO = '{
    zero1:      '0,
    nscratch:   2,
    zero0:      '0,
    dataaccess: 1'b1,
    datasize:   dm::DataCount,
    dataaddr:   dm::DataAddr
  };
  dm::hartinfo_t [0:0] hartinfo;
  assign hartinfo[0] = HARTINFO;

  logic        dmi_rst_n, dmi_req_valid, dmi_req_ready, dmi_resp_valid, dmi_resp_ready;
  dm::dmi_req_t  dmi_req;
  dm::dmi_resp_t dmi_resp;

  dmi_jtag #(
    .IdcodeValue ( croc_pkg::PulpJtagIdCode )
  ) i_dmi_jtag (
    .clk_i            ( clk            ),
    .rst_ni           ( rst_n          ),
    .testmode_i       ( 1'b0           ),
    .dmi_rst_no       ( dmi_rst_n      ),
    .dmi_req_o        ( dmi_req        ),
    .dmi_req_valid_o  ( dmi_req_valid  ),
    .dmi_req_ready_i  ( dmi_req_ready  ),
    .dmi_resp_i       ( dmi_resp       ),
    .dmi_resp_ready_o ( dmi_resp_ready ),
    .dmi_resp_valid_i ( dmi_resp_valid ),
    .tck_i            ( dif.tck        ),
    .tms_i            ( dif.tms        ),
    .trst_ni          ( dif.trst_n     ),
    .td_i             ( dif.tdi        ),
    .td_o             ( dif.tdo        ),
    .tdo_oe_o         (                )
  );

  logic [IdW-1:0] hart_rid;
  assign hart.err = 1'b0;                 // croc_domain ties the DM's err to 0
  assign hart.rid = 8'(hart_rid);


  dm_obi_top #(
    .BusWidth ( croc_pkg::SbrObiCfg.DataWidth ),
    .IdWidth  ( IdW                           )
  ) i_dm_top (
    .clk_i              ( clk           ),
    .rst_ni             ( rst_n         ),
    .testmode_i         ( 1'b0          ),
    .ndmreset_o         ( dif.ndmreset  ),
    .dmactive_o         ( dif.dmactive  ),
    .debug_req_o        ( dif.debug_req ),
    .unavailable_i      ( 1'b0          ),
    .hartinfo_i         ( hartinfo      ),

    .slave_req_i        ( hart.req      ),
    .slave_we_i         ( hart.we       ),
    .slave_addr_i       ( hart.addr     ),
    .slave_be_i         ( hart.be       ),
    .slave_wdata_i      ( hart.wdata    ),
    .slave_aid_i        ( hart.aid[IdW-1:0] ),
    .slave_gnt_o        ( hart.gnt      ),
    .slave_rvalid_o     ( hart.rvalid   ),
    .slave_rdata_o      ( hart.rdata    ),
    .slave_rid_o        ( hart_rid      ),

    .master_req_o       ( sba.req       ),
    .master_addr_o      ( sba.addr      ),
    .master_we_o        ( sba.we        ),
    .master_wdata_o     ( sba.wdata     ),
    .master_be_o        ( sba.be        ),
    .master_gnt_i       ( sba.gnt       ),
    .master_rvalid_i    ( sba.rvalid    ),
    .master_rdata_i     ( sba.rdata     ),
    .master_err_i       ( sba.err       ),
    .master_other_err_i ( 1'b0          ),

    .dmi_rst_ni         ( dmi_rst_n      ),
    .dmi_req_valid_i    ( dmi_req_valid  ),
    .dmi_req_ready_o    ( dmi_req_ready  ),
    .dmi_req_i          ( dmi_req        ),
    .dmi_resp_valid_o   ( dmi_resp_valid ),
    .dmi_resp_ready_i   ( dmi_resp_ready ),
    .dmi_resp_o         ( dmi_resp       )
  );

  initial begin
    uvm_config_db#(virtual obi_if)::set(null, "uvm_test_top.env.hart_obi", "vif", hart);
    uvm_config_db#(virtual sba_if)::set(null, "uvm_test_top.env", "sba_vif", sba);
    uvm_config_db#(virtual debug_if)::set(null, "uvm_test_top.env", "vif", dif);
    run_test();
  end
endmodule
