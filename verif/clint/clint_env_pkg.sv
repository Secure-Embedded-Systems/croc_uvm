package clint_env_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import obi_agent_pkg::*;

  localparam bit [31:0] CLINT_BASE      = 32'h0204_0000;
  localparam bit [15:0] MSIP_OFF        = 16'h0000;
  localparam bit [15:0] MTIMECMP_LO_OFF = 16'h4000;
  localparam bit [15:0] MTIMECMP_HI_OFF = 16'h4004;
  localparam bit [15:0] MTIME_LO_OFF    = 16'hBFF8;
  localparam bit [15:0] MTIME_HI_OFF    = 16'hBFFC;

  `include "clint_model.svh"
  `include "clint_monitor.svh"
  `include "clint_scoreboard.svh"
  `include "clint_env.svh"
  `include "clint_tests.svh"
endpackage
