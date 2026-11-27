// User-domain integration bench, for any Croc-based design set up with setup.py.
//
// DUT: that design's main crossbar (obi_xbar with the parameters and address map from
// its croc_domain.sv / croc_pkg.sv) + its own user_domain, with every module in it.
// The core, debug module, peripherals and SRAM are replaced by the bench:
//
//   bench managers ---> [m1..] \                             /--> periph  (bench responder)
//   user_domain mgr --> [m0]   -- obi_xbar (design's map) ---+--> banks   (bench responder)
//                                                            +--> xbar_err (obi_err_sbr)
//                                                            \--> user_sbr --> user_domain
//                                                                   user demux (user_pkg map)
//                                                                    +--> each module (probed)
//
// Every arrow is watched by obi_fab_checker (protocol) and by the scoreboard (each
// request reaches the module its address decodes to, unchanged, and the module's answer
// comes back to the right manager, unchanged). What a module answers is not judged.
//
// Inputs of user_domain other than clock, reset and OBI (SPI pins, GPIO, ...) are tied
// to 0 by the generated instance (builds/<design>/user_domain_inst.svh).
`include "obi_fab_connect.svh"
`include "user_cfg.svh"

module tb_user_obi;
  import uvm_pkg::*;
  import obi_fab_pkg::*;
  import user_obi_tests_pkg::*;
  import croc_pkg::*;

  localparam int unsigned NM = `CROC_XBAR_NUM_MGR;
  localparam int unsigned NS = `CROC_XBAR_NUM_SBR;

  function automatic string mgr_name(int i);
    case (i)
      0: return "user_mgr";       // user_domain's manager port (driven by the design)
      1: return "dbg_mgr";
      2: return "core_data";
      3: return "core_instr";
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

  function automatic bit in_csv(string n, string list);
    string item = "";
    for (int i = 0; i <= list.len(); i++) begin
      if (i == list.len() || list[i] == ",") begin
        if (item == n) return 1;
        item = "";
      end else item = {item, string'(list[i])};
    end
    return 0;
  endfunction

  logic clk = 0, rst_n = 0, ref_clk = 0;
  always #5  clk     = ~clk;     // 100 MHz
  always #50 ref_clk = ~ref_clk;
  initial begin
    repeat (5) @(posedge clk);
    rst_n <= 1;
  end

  // ------------------------------------------------------------------------
  // DUT
  // ------------------------------------------------------------------------
  mgr_obi_req_t [NM-1:0] xbar_mgr_req;
  mgr_obi_rsp_t [NM-1:0] xbar_mgr_rsp;
  sbr_obi_req_t [NS-1:0] xbar_sbr_req;
  sbr_obi_rsp_t [NS-1:0] xbar_sbr_rsp;

  obi_xbar #(
    .SbrPortObiCfg      ( MgrObiCfg                  ),
    .MgrPortObiCfg      ( SbrObiCfg                  ),
    .sbr_port_obi_req_t ( mgr_obi_req_t              ),
    .sbr_port_a_chan_t  ( mgr_obi_a_chan_t           ),
    .sbr_port_obi_rsp_t ( mgr_obi_rsp_t              ),
    .sbr_port_r_chan_t  ( mgr_obi_r_chan_t           ),
    .mgr_port_obi_req_t ( sbr_obi_req_t              ),
    .mgr_port_obi_rsp_t ( sbr_obi_rsp_t              ),
    .NumSbrPorts        ( NM                         ),
    .NumMgrPorts        ( NS                         ),
    .NumMaxTrans        ( `CROC_XBAR_MAX_TRANS       ),
    .NumAddrRules       ( `CROC_XBAR_NUM_RULES       ),
    .addr_map_rule_t    ( addr_map_rule_t            ),
    .UseIdForRouting    ( 1'b0                       ),
    .Connectivity       ( `CROC_XBAR_CONN            )
  ) i_main_xbar (
    .clk_i            ( clk             ),
    .rst_ni           ( rst_n           ),
    .testmode_i       ( 1'b0            ),
    .sbr_ports_req_i  ( xbar_mgr_req    ),
    .sbr_ports_rsp_o  ( xbar_mgr_rsp    ),
    .mgr_ports_req_o  ( xbar_sbr_req    ),
    .mgr_ports_rsp_i  ( xbar_sbr_rsp    ),
    .addr_map_i       ( `CROC_XBAR_MAP  ),
    .en_default_idx_i ( '1              ),
    .default_idx_i    ( '0              )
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

  sbr_obi_req_t u_sbr_req;
  sbr_obi_rsp_t u_sbr_rsp;
  mgr_obi_req_t u_mgr_req;
  mgr_obi_rsp_t u_mgr_rsp;
  assign u_sbr_req              = xbar_sbr_req[XbarUser];
  assign xbar_sbr_rsp[XbarUser] = u_sbr_rsp;
  // +FAULT=mgr_drop replaces the user domain's manager with one that drops req before gnt
  logic         fault_mgr = 1'b0;
  mgr_obi_req_t fault_mgr_req;
  assign xbar_mgr_req[0]        = fault_mgr ? fault_mgr_req : u_mgr_req;
  assign u_mgr_rsp              = xbar_mgr_rsp[0];

  `include "user_domain_inst.svh"

  // ------------------------------------------------------------------------
  // Bench side of every port
  // ------------------------------------------------------------------------
  for (genvar i = 0; i < NM; i++) begin : g_mgr
    obi_fab_if ifc (clk, rst_n);
    if (i == 0) begin : g_probe       // user_domain's manager: watched, not driven
      `OBI_FAB_PROBE(ifc, xbar_mgr_req[i], xbar_mgr_rsp[i])
    end else begin : g_drive          // stands in for the debug module and the core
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

  // ------------------------------------------------------------------------
  // Fault injection, to check that the bench catches integration bugs:
  //   +FAULT=<kind>:<user port name>   e.g. +FAULT=rid0:UserMmreg
  // kinds on a user module port:
  //   rid0         the module answers with rid = 0 instead of the request's aid
  //   nognt        the module never grants (unconnected port, stuck module)
  //   norvalid     the module grants but never answers
  //   early        rvalid in the same cycle as gnt (OBI needs at least one cycle)
  //   extra        rvalid stuck high: answers nobody asked for
  //   ghost        the module also receives the requests meant for the next port
  // kinds on the user domain as a whole (no port name needed):
  //   rdata        user_domain corrupts read data on its way out (bit 0 flipped)
  //   mgr_drop     the user domain's manager drops req before gnt
  // ------------------------------------------------------------------------
  string fault_kind = "", fault_port = "";
  initial begin
    string f;
    if ($value$plusargs("FAULT=%s", f)) begin
      int c;
      c = -1;
      for (int i = 0; i < f.len(); i++) if (f[i] == ":") c = i;
      if (c < 0) fault_kind = f;
      else begin
        fault_kind = f.substr(0, c - 1);
        fault_port = f.substr(c + 1, f.len() - 1);
      end
      $display("[user_obi] FAULT INJECTED: %s %s", fault_kind, fault_port);
    end
  end

  logic fault_toggle = 0;
  always @(posedge clk) fault_toggle <= ~fault_toggle;
  initial begin
    #1;
    if (fault_kind == "rdata" || fault_kind == "mgr_drop") begin
      @(posedge rst_n);
      repeat (10) @(posedge clk);
      if (fault_kind == "rdata")
        force xbar_sbr_rsp[XbarUser].r.rdata = u_sbr_rsp.r.rdata ^ 32'h1;
      else begin
        bit [31:0] fault_addr;
        fault_addr = 32'h0;
`ifdef USER_DEMUX
        fault_addr = `USER_MAP[0].start_addr;
`endif
        fault_mgr = 1'b1;
        forever begin
          @(posedge clk);
          fault_mgr_req        <= '0;
          fault_mgr_req.a.addr <= fault_addr + 4 * ($urandom % 4);
          fault_mgr_req.req    <= ($urandom % 2);
        end
      end
    end
  end

`ifdef USER_DEMUX
  localparam int unsigned NU = `USER_NUM;
  for (genvar k = 0; k < NU; k++) begin : g_fault
    initial begin
      #1;
      if (fault_port == user_port_name(k)) begin
        @(posedge rst_n);
        repeat (10) @(posedge clk);
        case (fault_kind)
          "rid0":     force i_user.`USER_RSP[k].r.rid = '0;
          "nognt":    force i_user.`USER_RSP[k].gnt = 1'b0;
          "norvalid": force i_user.`USER_RSP[k].rvalid = 1'b0;
          "early":    force i_user.`USER_RSP[k].rvalid = i_user.`USER_REQ[k].req & i_user.`USER_RSP[k].gnt;
          "extra":    force i_user.`USER_RSP[k].rvalid = 1'b1;
          "ghost":    force i_user.`USER_REQ[k] = i_user.`USER_REQ[(k + 1) % NU];
          default:    $fatal(1, "unknown +FAULT kind %s", fault_kind);
        endcase
      end
    end
  end

  // Probes on every output of the user demux, i.e. on the OBI port of each module.
  for (genvar k = 0; k < NU; k++) begin : g_usr
    obi_fab_if ifc (clk, rst_n);
    `OBI_FAB_PROBE(ifc, i_user.`USER_REQ[k], i_user.`USER_RSP[k])
    obi_fab_checker #(.ID_WIDTH(SbrObiCfg.IdWidth)) i_chk (ifc);
    initial begin
      i_chk.name = user_port_name(k);
      uvm_config_db#(virtual obi_fab_if)::set(null, "*", {"vif_", user_port_name(k)}, ifc);
    end
  end
`endif

  // ------------------------------------------------------------------------
  // Configuration: ports, the interconnects and where random traffic goes
  // ------------------------------------------------------------------------
  initial begin
    fab_env_cfg    cfg;
    fab_fabric_cfg xbar;
    fab_fabric_cfg usr;
    fab_region_t   top[$];
    bit [32:0]     user_lo, user_hi;
    cfg     = fab_env_cfg::type_id::create("fab_cfg");
    xbar    = fab_fabric_cfg::type_id::create("xbar");
    user_lo = 0;
    user_hi = 0;
    $display("[user_obi] design %s", `USER_DESIGN_NAME);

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
    for (int r = 0; r < $size(`CROC_XBAR_MAP); r++) begin
      xbar.rules.push_back('{idx: `CROC_XBAR_MAP[r].idx, start_addr: `CROC_XBAR_MAP[r].start_addr,
                             end_addr: `CROC_XBAR_MAP[r].end_addr});
      if (`CROC_XBAR_MAP[r].idx == XbarUser) begin
        user_lo = `CROC_XBAR_MAP[r].start_addr;
        user_hi = `CROC_XBAR_MAP[r].end_addr == 0 ? 33'h1_0000_0000 : `CROC_XBAR_MAP[r].end_addr;
      end
    end
    begin
      bit [NM-1:0][NS-1:0] conn;
      conn = `CROC_XBAR_CONN;
      for (int i = 0; i < NM; i++)
        for (int j = 0; j < NS; j++) xbar.conn[i][j] = conn[i][j];
    end
    xbar.map_check = 1;
    xbar.map_owner = "croc_pkg (main crossbar map)";
    xbar.map_lo    = 33'h0;
    xbar.map_hi    = 33'h1_0000_0000;
    cfg.fabrics.push_back(xbar);

`ifdef USER_DEMUX
    usr = fab_fabric_cfg::type_id::create("user");
    usr.name         = "user";
    usr.id_grow      = 0;
    usr.mgr_id_width = SbrObiCfg.IdWidth;
    usr.default_idx  = `USER_DEFAULT_IDX;
    usr.err_port[`USER_DEFAULT_IDX] = 1;
    usr.mgr_ports.push_back(cfg.find_port(sbr_name(XbarUser)));
    for (int k = 0; k < NU; k++)
      usr.sbr_ports.push_back(cfg.add_port(user_port_name(k), 0, 0, SbrObiCfg.IdWidth));
    for (int r = 0; r < $size(`USER_MAP); r++)
      usr.rules.push_back('{idx: `USER_MAP[r].idx, start_addr: `USER_MAP[r].start_addr,
                            end_addr: `USER_MAP[r].end_addr});
    usr.map_check = 1;
    usr.map_owner = "user_pkg (user address map)";
    usr.map_lo    = user_lo;
    usr.map_hi    = user_hi;
    cfg.fabrics.push_back(usr);
`endif

    // Traffic windows: every rule and hole of the main map, with the user region
    // replaced by every rule and hole of the user map.
    xbar.regions(33'h0, 33'h1_0000_0000, top, "croc");
    foreach (top[i])
      if (top[i].lo >= user_lo && top[i].hi <= user_hi && !top[i].hole) begin
`ifdef USER_DEMUX
        if (user_hi > user_lo) usr.regions(top[i].lo, top[i].hi, cfg.regions, "user");
`else
        top[i].group = "user";
        cfg.regions.push_back(top[i]);
`endif
      end else cfg.regions.push_back(top[i]);

`ifdef USER_DEMUX
    // +USER_SKIP_PORTS=A,B: no traffic to these user modules (for example a module that
    // holds gnt low until software has initialised it).
    begin
      string skip;
      if ($value$plusargs("USER_SKIP_PORTS=%s", skip)) begin
        fab_region_t keep[$];
        foreach (cfg.regions[i]) begin
          int dst;
          dst = usr.route(cfg.regions[i].lo[31:0]);
          if (cfg.regions[i].group == "user" && !cfg.regions[i].hole && in_csv(user_port_name(dst), skip))
            $display("[user_obi] +USER_SKIP_PORTS: no traffic to %s [%09h, %09h)",
                     user_port_name(dst), cfg.regions[i].lo, cfg.regions[i].hi);
          else keep.push_back(cfg.regions[i]);
        end
        cfg.regions = keep;
      end
    end
`endif

`ifdef USER_DEMUX
    // +USER_X_OK_PORTS=A,B: X/Z read data from these user modules is only a warning
    begin
      string xok;
      if ($value$plusargs("USER_X_OK_PORTS=%s", xok))
        for (int r = 0; r < $size(`USER_MAP); r++)
          if (in_csv(user_port_name(`USER_MAP[r].idx), xok)) begin
            obi_fab_pkg::xok_lo.push_back(`USER_MAP[r].start_addr);
            obi_fab_pkg::xok_hi.push_back(`USER_MAP[r].end_addr);
            $display("[user] +USER_X_OK_PORTS: X read data allowed from %s [%08h, %08h)",
                     user_port_name(`USER_MAP[r].idx), `USER_MAP[r].start_addr, `USER_MAP[r].end_addr);
          end
    end
`endif
    uvm_config_db#(fab_env_cfg)::set(null, "*", "fab_cfg", cfg);
    run_test();
  end
endmodule
