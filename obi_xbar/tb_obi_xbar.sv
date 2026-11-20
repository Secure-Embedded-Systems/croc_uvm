// Stand-alone bench for Croc's obi_xbar IP with any number of managers and
// subordinates. Every manager port is driven by a bench manager and every
// subordinate port by a bench responder.
//
// Compile-time knobs (add to the xrun/verilator command line):
//   +define+XBAR_MGRS=<n>        manager (input) ports         default 3
//   +define+XBAR_SBRS=<n>        subordinate (output) ports    default 4   (>= 2)
//   +define+XBAR_ID_W=<n>        manager ID width              default 2
//   +define+XBAR_MAX_TRANS=<n>   obi_xbar NumMaxTrans          default 2
//   +define+XBAR_SPARSE          disable manager i -> subordinate (i+1) % SBRS
//
// Address map (port 0 is the default for everything unmapped):
//   port j (j >= 1): [j * 0x1000_0000, j * 0x1000_0000 + 0x0800_0000)
//   port 1 also:     [0xF000_0000, top of memory)   (a second rule, end_addr = 0)
`include "obi/typedef.svh"
`include "obi_fab_connect.svh"

`ifndef XBAR_MGRS
  `define XBAR_MGRS 3
`endif
`ifndef XBAR_SBRS
  `define XBAR_SBRS 4
`endif
`ifndef XBAR_ID_W
  `define XBAR_ID_W 2
`endif
`ifndef XBAR_MAX_TRANS
  `define XBAR_MAX_TRANS 2
`endif

module tb_obi_xbar;
  import uvm_pkg::*;
  import obi_fab_pkg::*;
  import obi_xbar_tests_pkg::*;

  localparam int unsigned NM    = `XBAR_MGRS;
  localparam int unsigned NS    = `XBAR_SBRS;
  localparam int unsigned MIDW  = `XBAR_ID_W;
  localparam int unsigned SIDW  = MIDW + cf_math_pkg::idx_width(NM);
  localparam int unsigned NR    = NS;   // NS-1 rules plus the extra one for port 1

  localparam obi_pkg::obi_cfg_t MgrCfg =
    obi_pkg::obi_default_cfg(32, 32, MIDW, obi_pkg::ObiMinimalOptionalConfig);
  localparam obi_pkg::obi_cfg_t SbrCfg = obi_pkg::mux_grow_cfg(MgrCfg, NM);

  `OBI_TYPEDEF_DEFAULT_ALL(m_obi, MgrCfg)
  `OBI_TYPEDEF_DEFAULT_ALL(s_obi, SbrCfg)

  typedef struct packed {
    logic [31:0] idx;
    logic [31:0] start_addr;
    logic [31:0] end_addr;
  } rule_t;

  function automatic rule_t [NR-1:0] make_map();
    for (int j = 1; j < NS; j++) begin
      make_map[j-1].idx        = j;
      make_map[j-1].start_addr = j * 32'h1000_0000;
      make_map[j-1].end_addr   = j * 32'h1000_0000 + 32'h0800_0000;
    end
    make_map[NR-1] = '{idx: 1, start_addr: 32'hF000_0000, end_addr: 32'h0};
  endfunction
  localparam rule_t [NR-1:0] AddrMap = make_map();
  if (NS < 2 || NS > 15) begin : g_bad_size
    $error("XBAR_SBRS must be 2..15: the generated map gives port j the window starting at j * 0x1000_0000");
  end

  function automatic bit [NM-1:0][NS-1:0] make_conn();
    make_conn = '1;
`ifdef XBAR_SPARSE
    for (int i = 0; i < NM; i++) make_conn[i][(i + 1) % NS] = 1'b0;
`endif
  endfunction
  localparam bit [NM-1:0][NS-1:0] Conn = make_conn();

  logic clk = 0, rst_n = 0;
  always #5 clk = ~clk;
  initial begin
    repeat (5) @(posedge clk);
    rst_n <= 1;
  end

  m_obi_req_t [NM-1:0] m_req;
  m_obi_rsp_t [NM-1:0] m_rsp;
  s_obi_req_t [NS-1:0] s_req;
  s_obi_rsp_t [NS-1:0] s_rsp;

  obi_xbar #(
    .SbrPortObiCfg      ( MgrCfg          ),
    .MgrPortObiCfg      ( SbrCfg          ),
    .sbr_port_obi_req_t ( m_obi_req_t     ),
    .sbr_port_a_chan_t  ( m_obi_a_chan_t  ),
    .sbr_port_obi_rsp_t ( m_obi_rsp_t     ),
    .sbr_port_r_chan_t  ( m_obi_r_chan_t  ),
    .mgr_port_obi_req_t ( s_obi_req_t     ),
    .mgr_port_obi_rsp_t ( s_obi_rsp_t     ),
    .NumSbrPorts        ( NM              ),
    .NumMgrPorts        ( NS              ),
    .NumMaxTrans        ( `XBAR_MAX_TRANS ),
    .NumAddrRules       ( NR              ),
    .addr_map_rule_t    ( rule_t          ),
    .UseIdForRouting    ( 1'b0            ),
    .Connectivity       ( Conn            )
  ) i_xbar (
    .clk_i            ( clk     ),
    .rst_ni           ( rst_n   ),
    .testmode_i       ( 1'b0    ),
    .sbr_ports_req_i  ( m_req   ),
    .sbr_ports_rsp_o  ( m_rsp   ),
    .mgr_ports_req_o  ( s_req   ),
    .mgr_ports_rsp_i  ( s_rsp   ),
    .addr_map_i       ( AddrMap ),
    .en_default_idx_i ( '1      ),
    .default_idx_i    ( '0      )
  );

  for (genvar i = 0; i < NM; i++) begin : g_mgr
    obi_fab_if     ifc (clk, rst_n);
    obi_fab_drv_if drv (clk);
    `OBI_FAB_AS_MGR(ifc, drv, m_req[i], m_rsp[i])
    obi_fab_checker #(.ID_WIDTH(MIDW)) i_chk (ifc);
    initial begin
      i_chk.name = $sformatf("m%0d", i);
      uvm_config_db#(virtual obi_fab_if)::set(null, "*", $sformatf("vif_m%0d", i), ifc);
      uvm_config_db#(virtual obi_fab_drv_if)::set(null, "*", $sformatf("drv_m%0d", i), drv);
    end
  end
  for (genvar j = 0; j < NS; j++) begin : g_sbr
    obi_fab_if     ifc (clk, rst_n);
    obi_fab_drv_if drv (clk);
    `OBI_FAB_AS_SBR(ifc, drv, s_req[j], s_rsp[j])
    obi_fab_checker #(.ID_WIDTH(SIDW)) i_chk (ifc);
    initial begin
      i_chk.name = $sformatf("s%0d", j);
      uvm_config_db#(virtual obi_fab_if)::set(null, "*", $sformatf("vif_s%0d", j), ifc);
      uvm_config_db#(virtual obi_fab_drv_if)::set(null, "*", $sformatf("drv_s%0d", j), drv);
    end
  end

  initial begin
    fab_env_cfg    cfg;
    fab_fabric_cfg f;
    cfg = fab_env_cfg::type_id::create("fab_cfg");
    f = fab_fabric_cfg::type_id::create("xbar");
    f.name         = "xbar";
    f.id_grow      = 1;
    f.mgr_id_width = MIDW;
    f.default_idx  = 0;
    for (int i = 0; i < NM; i++) f.mgr_ports.push_back(cfg.add_port($sformatf("m%0d", i), 1, 1, MIDW));
    for (int j = 0; j < NS; j++) f.sbr_ports.push_back(cfg.add_port($sformatf("s%0d", j), 0, 1, SIDW));
    for (int r = 0; r < NR; r++)
      f.rules.push_back('{idx: AddrMap[r].idx, start_addr: AddrMap[r].start_addr, end_addr: AddrMap[r].end_addr});
    for (int i = 0; i < NM; i++)
      for (int j = 0; j < NS; j++) f.conn[i][j] = Conn[i][j];
    f.map_check = 1;
    f.map_owner = "tb_obi_xbar AddrMap";
    f.map_lo    = 33'h0;
    f.map_hi    = 33'h1_0000_0000;
    cfg.fabrics.push_back(f);
    f.regions(33'h0, 33'h1_0000_0000, cfg.regions, "xbar");
    uvm_config_db#(fab_env_cfg)::set(null, "*", "fab_cfg", cfg);
    run_test();
  end
endmodule
