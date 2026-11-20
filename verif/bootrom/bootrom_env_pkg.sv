package bootrom_env_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import obi_agent_pkg::*;

  localparam bit [31:0] BOOTROM_BASE = 32'h0200_0000;
  localparam bit [31:0] BOOTROM_SIZE = 32'h0000_4000;   // window the peripheral demux gives it

  `include "bootrom_scoreboard.svh"
  `include "bootrom_env.svh"
  `include "bootrom_tests.svh"
endpackage
