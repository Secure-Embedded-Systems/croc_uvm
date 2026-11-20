// End-to-end check on the complete Croc SoC: a real program runs on the real core,
// loaded over JTAG by Croc's own VIP (rtl/test/croc_vip.sv), and the bench only
// watches. Every port of the main crossbar, of the peripheral demux and of the user
// demux is checked (obi_fab_checker) and every transaction is followed through the
// interconnects (fab_scoreboard), exactly as in croc_obi, but with real traffic from
// the core, the debug module and the real peripherals.
//
//   ./run.sh croc_sw croc_sw_test                         helloworld
//   PLUSARGS="+binary=../croc_sw/bin/test_uart.hex" ./run.sh croc_sw croc_sw_test
//
// Expect OBI_RID errors on the UART and GPIO ports: that is the known rid truncation
// bug in those two blocks. +OBI_NO_RID_CHECK hides it.
`include "uvm_macros.svh"
`include "obi_fab_connect.svh"

module tb_croc_sw;
  import uvm_pkg::*;
  import obi_fab_pkg::*;
  import croc_sw_tests_pkg::*;
  import croc_pkg::*;
  import tb_croc_pkg::*;

  localparam int unsigned GpioCount = 32;
  localparam int unsigned NM = NumXbarManagers;
  localparam int unsigned NS = NumXbarSubordinates;
  localparam int unsigned NP = NumPeriphs;
  localparam int unsigned NU = user_pkg::NumDemuxSbr;

  function automatic string mgr_name(int i);
    case (i)
      0: return "user_mgr";
      1: return "dbg_mgr";
      2: return "core_data";
      3: return "core_instr";
      4: return "idma_write";
      5: return "idma_read";
      default: return $sformatf("xbar_mgr%0d", i);
    endcase
  endfunction
  function automatic string sbr_name(int j);
    if (j == XbarError)  return "xbar_err";
    if (j == XbarPeriph) return "periph";
    if (j == XbarUser)   return "user_sbr";
    if (j >= XbarBank0 && j < XbarBank0 + NumSramBanks) return $sformatf("bank%0d", j - XbarBank0);
    return $sformatf("xbar_sbr%0d", j);
  endfunction
  function automatic string per_name(int k);
    periph_outputs_e e = periph_outputs_e'(k);
    string n = e.name();
    return (n == "") ? $sformatf("periph%0d", k) : n;
  endfunction
  function automatic string usr_name(int k);
    user_pkg::user_demux_outputs_e e = user_pkg::user_demux_outputs_e'(k);
    string n = e.name();
    return (n == "") ? $sformatf("user%0d", k) : n;
  endfunction

  // ------------------------------------------------------------------------
  // Croc SoC + Croc's VIP (same connections as rtl/test/tb_croc_soc.sv)
  // ------------------------------------------------------------------------
  logic rst_n, sys_clk, ref_clk;
  logic jtag_tck, jtag_trst_n, jtag_tms, jtag_tdi, jtag_tdo;
  logic uart_rx, uart_tx;
  logic [GpioCount-1:0] gpio_in, gpio_out, gpio_out_en;

  croc_vip #(.GpioCount(GpioCount)) i_vip (
    .rst_no        ( rst_n       ),
    .sys_clk_o     ( sys_clk     ),
    .ref_clk_o     ( ref_clk     ),
    .jtag_tck_o    ( jtag_tck    ),
    .jtag_trst_no  ( jtag_trst_n ),
    .jtag_tms_o    ( jtag_tms    ),
    .jtag_tdi_o    ( jtag_tdi    ),
    .jtag_tdo_i    ( jtag_tdo    ),
    .uart_rx_o     ( uart_rx     ),
    .uart_tx_i     ( uart_tx     ),
    .gpio_out_en_i ( gpio_out_en ),
    .gpio_out_i    ( gpio_out    ),
    .gpio_in_o     ( gpio_in     )
  );

  croc_soc #(.GpioCount(GpioCount)) i_croc_soc (
    .clk_i         ( sys_clk     ),
    .rst_ni        ( rst_n       ),
    .ref_clk_i     ( ref_clk     ),
    .testmode_i    ( 1'b0        ),
    .status_o      (             ),
    .jtag_tck_i    ( jtag_tck    ),
    .jtag_tdi_i    ( jtag_tdi    ),
    .jtag_tdo_o    ( jtag_tdo    ),
    .jtag_tms_i    ( jtag_tms    ),
    .jtag_trst_ni  ( jtag_trst_n ),
    .uart_rx_i     ( uart_rx     ),
    .uart_tx_o     ( uart_tx     ),
    .gpio_i        ( gpio_in     ),
    .gpio_o        ( gpio_out    ),
    .gpio_out_en_o ( gpio_out_en )
  );

  // Same program flow as tb_croc_soc, except that the end of the program is detected
  // here (the VIP's jtag_wait_for_eoc calls $finish, which would skip the UVM checks).
  string binary_path;
  initial begin
    logic [31:0] status;
    if (!$value$plusargs("binary=%s", binary_path)) binary_path = "../croc_sw/bin/helloworld.hex";
    $display("[croc_sw] running %s", binary_path);
    #ClkPeriodSys;
    #1us;
    i_vip.jtag_init();
    i_vip.jtag_write_reg32(SramBaseAddr, 32'h1234_5678, 1'b1);
    i_vip.jtag_load_hex(binary_path);
    i_vip.jtag_write_reg32(ClintBaseAddr, 32'h1);
    i_vip.jtag_halt();
    i_vip.jtag_resume();
    // End of program: CORESTATUS non-zero and unchanged for 2000 cycles (the core has
    // halted). A program may write CORESTATUS on its way (test_soc_ctrl does), so a
    // single non-zero value is not enough.
    begin
      logic [31:0] last;
      int unsigned stable;
      last = 0; stable = 0;
      while (stable < 2000) begin
        @(posedge sys_clk);
        if (i_croc_soc.i_croc.i_soc_ctrl.core_status_q != 0 &&
            i_croc_soc.i_croc.i_soc_ctrl.core_status_q == last) stable++;
        else stable = 0;
        last = i_croc_soc.i_croc.i_soc_ctrl.core_status_q;
      end
    end
    status = i_croc_soc.i_croc.i_soc_ctrl.core_status_q >> 1;
    if (status == 0) $display("[croc_sw] program finished: SUCCESS");
    else             $display("[croc_sw] program finished: FAIL (return code 0x%0h)", status);
    if (status != 0) `uvm_error("SW", $sformatf("%s returned 0x%0h", binary_path, status))
    repeat (500) @(posedge sys_clk);
    obi_fab_pkg::stim_done = 1;
  end

  // ------------------------------------------------------------------------
  // Passive probes on every interconnect port
  // ------------------------------------------------------------------------
  wire bus_rst_n = i_croc_soc.synced_rst_n;

  for (genvar i = 0; i < NM; i++) begin : g_mgr
    obi_fab_if ifc (sys_clk, bus_rst_n);
    `OBI_FAB_PROBE(ifc, i_croc_soc.i_croc.xbar_mgr_obi_req[i], i_croc_soc.i_croc.xbar_mgr_obi_rsp[i])
    obi_fab_checker #(.ID_WIDTH(MgrObiCfg.IdWidth)) i_chk (ifc);
    initial begin
      i_chk.name = mgr_name(i);
      uvm_config_db#(virtual obi_fab_if)::set(null, "*", {"vif_", mgr_name(i)}, ifc);
    end
  end
  for (genvar j = 0; j < NS; j++) begin : g_sbr
    obi_fab_if ifc (sys_clk, bus_rst_n);
    `OBI_FAB_PROBE(ifc, i_croc_soc.i_croc.all_sbr_obi_req[j], i_croc_soc.i_croc.all_sbr_obi_rsp[j])
    obi_fab_checker #(.ID_WIDTH(SbrObiCfg.IdWidth)) i_chk (ifc);
    initial begin
      i_chk.name = sbr_name(j);
      uvm_config_db#(virtual obi_fab_if)::set(null, "*", {"vif_", sbr_name(j)}, ifc);
    end
  end
  for (genvar k = 0; k < NP; k++) begin : g_per
    obi_fab_if ifc (sys_clk, bus_rst_n);
    `OBI_FAB_PROBE(ifc, i_croc_soc.i_croc.all_periph_obi_req[k], i_croc_soc.i_croc.all_periph_obi_rsp[k])
    obi_fab_checker #(.ID_WIDTH(SbrObiCfg.IdWidth)) i_chk (ifc);
    initial begin
      i_chk.name = per_name(k);
      uvm_config_db#(virtual obi_fab_if)::set(null, "*", {"vif_", per_name(k)}, ifc);
    end
  end
  for (genvar k = 0; k < NU; k++) begin : g_usr
    obi_fab_if ifc (sys_clk, bus_rst_n);
    `OBI_FAB_PROBE(ifc, i_croc_soc.i_user.all_user_sbr_obi_req[k], i_croc_soc.i_user.all_user_sbr_obi_rsp[k])
    obi_fab_checker #(.ID_WIDTH(SbrObiCfg.IdWidth)) i_chk (ifc);
    initial begin
      i_chk.name = usr_name(k);
      uvm_config_db#(virtual obi_fab_if)::set(null, "*", {"vif_", usr_name(k)}, ifc);
    end
  end

  // ------------------------------------------------------------------------
  // Configuration: three interconnects, every port passive
  // ------------------------------------------------------------------------
  initial begin
    fab_env_cfg    cfg;
    fab_fabric_cfg xbar;
    fab_fabric_cfg per;
    fab_fabric_cfg usr;
    cfg = fab_env_cfg::type_id::create("fab_cfg");
    xbar = fab_fabric_cfg::type_id::create("xbar");
    per = fab_fabric_cfg::type_id::create("periph");
    usr = fab_fabric_cfg::type_id::create("user");

    xbar.name = "xbar"; xbar.id_grow = 1; xbar.mgr_id_width = MgrObiCfg.IdWidth; xbar.default_idx = 0;
    xbar.err_port[XbarError] = 1;
    for (int i = 0; i < NM; i++) xbar.mgr_ports.push_back(cfg.add_port(mgr_name(i), 1, 0, MgrObiCfg.IdWidth));
    for (int j = 0; j < NS; j++) xbar.sbr_ports.push_back(cfg.add_port(sbr_name(j), 0, 0, SbrObiCfg.IdWidth));
    for (int r = 0; r < $size(CrocAddrMap); r++)
      xbar.rules.push_back('{idx: CrocAddrMap[r].idx, start_addr: CrocAddrMap[r].start_addr,
                             end_addr: CrocAddrMap[r].end_addr});
    for (int i = 0; i < NM; i++) for (int j = 0; j < NS; j++) xbar.conn[i][j] = XbarConnectivity[i][j];

    per.name = "periph"; per.id_grow = 0; per.mgr_id_width = SbrObiCfg.IdWidth; per.default_idx = PeriphError;
    per.err_port[PeriphError] = 1;
    if (!iDMAEnable) per.err_port[PeriphiDMA] = 1;   // stubbed with an obi_err_sbr
    per.mgr_ports.push_back(cfg.find_port(sbr_name(XbarPeriph)));
    for (int k = 0; k < NP; k++) per.sbr_ports.push_back(cfg.add_port(per_name(k), 0, 0, SbrObiCfg.IdWidth));
    for (int r = 0; r < $size(PeriphAddrMap); r++)
      per.rules.push_back('{idx: PeriphAddrMap[r].idx, start_addr: PeriphAddrMap[r].start_addr,
                            end_addr: PeriphAddrMap[r].end_addr});

    usr.name = "user"; usr.id_grow = 0; usr.mgr_id_width = SbrObiCfg.IdWidth; usr.default_idx = user_pkg::UserError;
    usr.err_port[user_pkg::UserError] = 1;
    usr.mgr_ports.push_back(cfg.find_port(sbr_name(XbarUser)));
    for (int k = 0; k < NU; k++) usr.sbr_ports.push_back(cfg.add_port(usr_name(k), 0, 0, SbrObiCfg.IdWidth));
    for (int r = 0; r < $size(user_pkg::UserAddrMap); r++)
      usr.rules.push_back('{idx: user_pkg::UserAddrMap[r].idx, start_addr: user_pkg::UserAddrMap[r].start_addr,
                            end_addr: user_pkg::UserAddrMap[r].end_addr});

    xbar.map_check = 1;
    xbar.map_owner = "croc_pkg::CrocAddrMap";
    xbar.map_lo    = 33'h0;
    xbar.map_hi    = 33'h1_0000_0000;
    cfg.fabrics.push_back(xbar);
    cfg.fabrics.push_back(per);
    cfg.fabrics.push_back(usr);
    xbar.regions(33'h0, 33'h1_0000_0000, cfg.regions, "croc");   // only for the printout
    uvm_config_db#(fab_env_cfg)::set(null, "*", "fab_cfg", cfg);
    run_test();
  end
endmodule
