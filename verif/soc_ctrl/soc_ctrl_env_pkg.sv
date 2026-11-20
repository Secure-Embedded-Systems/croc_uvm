package soc_ctrl_env_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import obi_agent_pkg::*;

  localparam bit [31:0] SOC_CTRL_BASE  = 32'h0300_0000;
  localparam bit [11:0] BOOTADDR_OFF   = 12'h000;
  localparam bit [11:0] FETCHEN_OFF    = 12'h004;
  localparam bit [11:0] CORESTATUS_OFF = 12'h008;
  localparam bit [11:0] BOOTMODE_OFF   = 12'h00C;
  localparam bit [11:0] SRAM_DLY_OFF   = 12'h010;
  localparam bit [11:0] INFO_OFF       = 12'h014;

  // Expected INFO word, built from Croc's configuration using the field layout that
  // software uses (sw/lib/inc/soc_ctrl.h), not the RTL's own concatenation.
  function automatic bit [31:0] expected_info();
    bit [31:0] v = '0;
    v[31:28] = croc_pkg::PulpJtagIdCode.version;
    v[27]    = croc_pkg::iDMAEnable;
    v[23:21] = croc_pkg::CoreId;
    v[20]    = croc_pkg::CorePMPEnable;
    v[15:13] = croc_pkg::NumSramBanks;
    v[12:5]  = croc_pkg::SramBankNumWords / 64;
    return v;
  endfunction

  `include "soc_ctrl_monitor.svh"
  `include "soc_ctrl_scoreboard.svh"
  `include "soc_ctrl_env.svh"
  `include "soc_ctrl_tests.svh"
endpackage
