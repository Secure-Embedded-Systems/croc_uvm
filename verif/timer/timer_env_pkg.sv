package timer_env_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import obi_agent_pkg::*;

  localparam bit [31:0] TIMER_BASE  = 32'h0300_A000;
  localparam bit [4:0]  COUNT_OFF   = 5'h00;
  localparam bit [4:0]  COMPARE_OFF = 5'h04;
  localparam bit [4:0]  CTRL_OFF    = 5'h08;
  localparam bit [4:0]  STATUS_OFF  = 5'h0C;

  `include "timer_sample.svh"
  `include "timer_model.svh"
  `include "timer_scoreboard.svh"
  `include "timer_env.svh"
  `include "timer_tests.svh"
endpackage
