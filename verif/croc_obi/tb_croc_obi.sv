// Croc OBI integration bench.
//
// Checks that whatever is put in the user domain is wired into Croc's interconnect
// correctly: requests from every Croc manager reach the right user module unchanged,
// and that module's responses get back to the right manager unchanged. What the
// module answers is not judged, only that it follows the OBI protocol and that its
// answer arrives intact.
//
// DUT: Croc's main crossbar (obi_xbar, configured exactly as in croc_domain.sv, with
// its error subordinate) + YOUR user_domain (from rtl/user_domain.sv, with your modules
// and your user_pkg address map). Cores, peripherals and SRAMs are replaced by the bench:
//
//   bench managers ---> [m1..] \                            /--> periph   (bench responder)
//   user_domain mgr --> [m0]   -- obi_xbar (croc_pkg map) --+--> bank0..  (bench responder)
//                                                           +--> xbar_err (Croc's obi_err_sbr)
//                                                           \--> user_sbr --> user_domain
//                                                                  obi_demux (user_pkg map)
//                                                                   +--> UserError (probed)
//                                                                   +--> your module(s) (probed)
//
// Every arrow is monitored and checked: the user demux outputs are probed inside
// user_domain through the array all_user_sbr_obi_req/rsp from Croc's template. If you
// renamed it, define CROC_OBI_USER_REQ / CROC_OBI_USER_RSP on the command line.
//
// Plusargs: see fab_tests.svh. Most useful here:
//   +FAB_GROUP=user    only traffic into the user region (croc_obi_user_test does this)
//   +FAB_WR_PCT=0      read-only, if random writes would upset your module
`include "obi_fab_connect.svh"

`ifndef CROC_OBI_USER_REQ
  `define CROC_OBI_USER_REQ i_user.all_user_sbr_obi_req
`endif
`ifndef CROC_OBI_USER_RSP
  `define CROC_OBI_USER_RSP i_user.all_user_sbr_obi_rsp
`endif
`ifndef CROC_OBI_USER_ERR_IDX
  `define CROC_OBI_USER_ERR_IDX user_pkg::UserError
`endif

module tb_croc_obi;
  import uvm_pkg::*;
  import obi_fab_pkg::*;
  import croc_obi_tests_pkg::*;
  import croc_pkg::*;

  localparam int unsigned NM = NumXbarManagers;
  localparam int unsigned NS = NumXbarSubordinates;
  localparam int unsigned NU = user_pkg::NumDemuxSbr;

  // Names for the ports, used in every message.
  function automatic string mgr_name(int i);
    case (i)
      0: return "user_mgr";       // user_domain's manager port (driven by your design)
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
  function automatic string usr_name(int k);
    user_pkg::user_demux_outputs_e e = user_pkg::user_demux_outputs_e'(k);
    string n = e.name();
    return (n == "") ? $sformatf("user%0d", k) : n;
  endfunction

  logic clk = 0, rst_n = 0, ref_clk = 0;
  always #5  clk     = ~clk;     // 100 MHz
  always #50 ref_clk = ~ref_clk;
  initial begin
    repeat (5) @(posedge clk);
    rst_n <= 1;
  end

  // ------------------------------------------------------------------------
  // DUT: Croc's main interconnect (same parameters as croc_domain.sv) + user_domain
  // ------------------------------------------------------------------------
  mgr_obi_req_t [NM-1:0] xbar_mgr_req;
  mgr_obi_rsp_t [NM-1:0] xbar_mgr_rsp;
  sbr_obi_req_t [NS-1:0] xbar_sbr_req;
  sbr_obi_rsp_t [NS-1:0] xbar_sbr_rsp;

  obi_xbar #(
    .SbrPortObiCfg      ( MgrObiCfg            ),
    .MgrPortObiCfg      ( SbrObiCfg            ),
    .sbr_port_obi_req_t ( mgr_obi_req_t        ),
    .sbr_port_a_chan_t  ( mgr_obi_a_chan_t     ),
    .sbr_port_obi_rsp_t ( mgr_obi_rsp_t        ),
    .sbr_port_r_chan_t  ( mgr_obi_r_chan_t     ),
    .mgr_port_obi_req_t ( sbr_obi_req_t        ),
    .mgr_port_obi_rsp_t ( sbr_obi_rsp_t        ),
    .NumSbrPorts        ( NumXbarManagers      ),
    .NumMgrPorts        ( NumXbarSubordinates  ),
    .NumMaxTrans        ( 2                    ),
    .NumAddrRules       ( $size(CrocAddrMap)   ),
    .addr_map_rule_t    ( addr_map_rule_t      ),
    .UseIdForRouting    ( 1'b0                 ),
    .Connectivity       ( XbarConnectivity     )
  ) i_main_xbar (
    .clk_i            ( clk          ),
    .rst_ni           ( rst_n        ),
    .testmode_i       ( 1'b0         ),
    .sbr_ports_req_i  ( xbar_mgr_req ),
    .sbr_ports_rsp_o  ( xbar_mgr_rsp ),
    .mgr_ports_req_o  ( xbar_sbr_req ),
    .mgr_ports_rsp_i  ( xbar_sbr_rsp ),
    .addr_map_i       ( CrocAddrMap  ),
    .en_default_idx_i ( '1           ),
    .default_idx_i    ( '0           )
  );

  obi_err_sbr #(
    .ObiCfg      ( SbrObiCfg     ),
    .obi_req_t   ( sbr_obi_req_t ),
    .obi_rsp_t   ( sbr_obi_rsp_t ),
    .NumMaxTrans ( 1             ),
    .RspData     ( 32'hBADCAB1E  )
  ) i_xbar_err (
    .clk_i      ( clk                     ),
    .rst_ni     ( rst_n                   ),
    .testmode_i ( 1'b0                    ),
    .obi_req_i  ( xbar_sbr_req[XbarError] ),
    .obi_rsp_o  ( xbar_sbr_rsp[XbarError] )
  );

  user_domain i_user (
    .clk_i              ( clk                    ),
    .ref_clk_i          ( ref_clk                ),
    .rst_ni             ( rst_n                  ),
    .testmode_i         ( 1'b0                   ),
    .user_sbr_obi_req_i ( xbar_sbr_req[XbarUser] ),
    .user_sbr_obi_rsp_o ( xbar_sbr_rsp[XbarUser] ),
    .user_mgr_obi_req_o ( xbar_mgr_req[0]        ),
    .user_mgr_obi_rsp_i ( xbar_mgr_rsp[0]        ),
    .gpio_in_sync_i     ( '0                     ),
    .interrupts_o       (                        )
  );

  // ------------------------------------------------------------------------
  // Bench side of every port
  // ------------------------------------------------------------------------
  for (genvar i = 0; i < NM; i++) begin : g_mgr
    obi_fab_if ifc (clk, rst_n);
    if (i == 0) begin : g_probe       // user_domain's manager: watched, not driven
      `OBI_FAB_PROBE(ifc, xbar_mgr_req[i], xbar_mgr_rsp[i])
    end else begin : g_drive          // stands in for the debug module, core, iDMA
      obi_fab_drv_if drv (clk);
      `OBI_FAB_AS_MGR(ifc, drv, xbar_mgr_req[i], xbar_mgr_rsp[i])
      initial uvm_config_db#(virtual obi_fab_drv_if)::set(null, "*", {"drv_", mgr_name(i)}, drv);
    end
    obi_fab_checker #(.ID_WIDTH(MgrObiCfg.IdWidth)) i_chk (ifc);
    initial begin
      i_chk.name = mgr_name(i);
      uvm_config_db#(virtual obi_fab_if)::set(null, "*", {"vif_", mgr_name(i)}, ifc);
    end
  end

  for (genvar j = 0; j < NS; j++) begin : g_sbr
    obi_fab_if ifc (clk, rst_n);
    if (j == XbarError || j == XbarUser) begin : g_probe   // real RTL answers
      `OBI_FAB_PROBE(ifc, xbar_sbr_req[j], xbar_sbr_rsp[j])
    end else begin : g_drive                              // stands in for periphs / SRAM
      obi_fab_drv_if drv (clk);
      `OBI_FAB_AS_SBR(ifc, drv, xbar_sbr_req[j], xbar_sbr_rsp[j])
      initial uvm_config_db#(virtual obi_fab_drv_if)::set(null, "*", {"drv_", sbr_name(j)}, drv);
    end
    obi_fab_checker #(.ID_WIDTH(SbrObiCfg.IdWidth)) i_chk (ifc);
    initial begin
      i_chk.name = sbr_name(j);
      uvm_config_db#(virtual obi_fab_if)::set(null, "*", {"vif_", sbr_name(j)}, ifc);
    end
  end

  // Probes on every output of the user-domain demux, i.e. on the OBI port of each
  // of your modules (and of the user error subordinate).
  for (genvar k = 0; k < NU; k++) begin : g_usr
    obi_fab_if ifc (clk, rst_n);
    `OBI_FAB_PROBE(ifc, `CROC_OBI_USER_REQ[k], `CROC_OBI_USER_RSP[k])
    obi_fab_checker #(.ID_WIDTH(SbrObiCfg.IdWidth)) i_chk (ifc);
    initial begin
      i_chk.name = usr_name(k);
      uvm_config_db#(virtual obi_fab_if)::set(null, "*", {"vif_", usr_name(k)}, ifc);
    end
  end

  // ------------------------------------------------------------------------
  // Bench configuration: ports, the two interconnects and the traffic windows
  // ------------------------------------------------------------------------
  initial begin
    fab_env_cfg    cfg;
    fab_fabric_cfg xbar;
    fab_fabric_cfg usr;
    fab_region_t   top[$];
    bit [32:0]     user_lo, user_hi;
    cfg     = fab_env_cfg::type_id::create("fab_cfg");
    xbar    = fab_fabric_cfg::type_id::create("xbar");
    usr     = fab_fabric_cfg::type_id::create("user");
    user_lo = 0;
    user_hi = 0;

    // main crossbar
    xbar.name         = "xbar";
    xbar.id_grow      = 1;
    xbar.mgr_id_width = MgrObiCfg.IdWidth;
    xbar.default_idx  = 0;
    xbar.err_port[XbarError] = 1;
    for (int i = 0; i < NM; i++)
      xbar.mgr_ports.push_back(cfg.add_port(mgr_name(i), 1, i != 0, MgrObiCfg.IdWidth));
    for (int j = 0; j < NS; j++)
      xbar.sbr_ports.push_back(cfg.add_port(sbr_name(j), 0, !(j == XbarError || j == XbarUser),
                                            SbrObiCfg.IdWidth));
    for (int r = 0; r < $size(CrocAddrMap); r++) begin
      xbar.rules.push_back('{idx: CrocAddrMap[r].idx, start_addr: CrocAddrMap[r].start_addr,
                             end_addr: CrocAddrMap[r].end_addr});
      if (CrocAddrMap[r].idx == XbarUser) begin
        user_lo = CrocAddrMap[r].start_addr;
        user_hi = CrocAddrMap[r].end_addr == 0 ? 33'h1_0000_0000 : CrocAddrMap[r].end_addr;
      end
    end
    for (int i = 0; i < NM; i++)
      for (int j = 0; j < NS; j++) xbar.conn[i][j] = XbarConnectivity[i][j];

    // user-domain demux
    usr.name         = "user";
    usr.id_grow      = 0;
    usr.mgr_id_width = SbrObiCfg.IdWidth;
    usr.default_idx  = `CROC_OBI_USER_ERR_IDX;
    usr.err_port[`CROC_OBI_USER_ERR_IDX] = 1;
    usr.mgr_ports.push_back(cfg.find_port(sbr_name(XbarUser)));
    for (int k = 0; k < NU; k++)
      usr.sbr_ports.push_back(cfg.add_port(usr_name(k), 0, 0, SbrObiCfg.IdWidth));
    for (int r = 0; r < $size(user_pkg::UserAddrMap); r++)
      usr.rules.push_back('{idx: user_pkg::UserAddrMap[r].idx,
                            start_addr: user_pkg::UserAddrMap[r].start_addr,
                            end_addr: user_pkg::UserAddrMap[r].end_addr});
    // sanity checks on user_pkg::UserAddrMap (run at start of simulation)
    usr.map_check = 1;
    usr.map_owner = "user_pkg::UserAddrMap";
    usr.map_lo    = user_lo;
    usr.map_hi    = user_hi;

    xbar.map_check = 1;
    xbar.map_owner = "croc_pkg::CrocAddrMap";
    xbar.map_lo    = 33'h0;
    xbar.map_hi    = 33'h1_0000_0000;
    cfg.fabrics.push_back(xbar);
    cfg.fabrics.push_back(usr);

    // Traffic windows: every rule and hole of the main map, with the user region
    // replaced by every rule and hole of the user map.
    xbar.regions(33'h0, 33'h1_0000_0000, top, "croc");
    foreach (top[i])
      if (top[i].lo >= user_lo && top[i].hi <= user_hi && !top[i].hole) begin
        if (user_hi > user_lo) usr.regions(top[i].lo, top[i].hi, cfg.regions, "user");
      end else cfg.regions.push_back(top[i]);

    uvm_config_db#(fab_env_cfg)::set(null, "*", "fab_cfg", cfg);
    run_test();
  end
endmodule
