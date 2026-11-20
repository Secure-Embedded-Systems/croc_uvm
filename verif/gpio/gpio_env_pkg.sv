package gpio_env_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import obi_agent_pkg::*;

  localparam bit [31:0] GPIO_BASE   = 32'h0300_5000;
  localparam bit [11:0] DIR_OFF     = 12'h000;
  localparam bit [11:0] EN_OFF      = 12'h080;
  localparam bit [11:0] IN_OFF      = 12'h100;
  localparam bit [11:0] OUT_OFF     = 12'h180;
  localparam bit [11:0] TOGGLE_OFF  = 12'h200;
  localparam bit [11:0] IE_OFF      = 12'h280;
  localparam bit [11:0] STATUS_OFF  = 12'h300;
  localparam bit [11:0] EDGE_OFF    = 12'h380;

  // Inputs pass through 2 sync stages + 2 registers before software sees them.
  // Reads/interrupt checks within this many cycles of a pin change are not checked.
  localparam int SETTLE = 8;

  `include "gpio_sample.svh"
  `include "gpio_monitor.svh"
  `include "gpio_scoreboard.svh"
  `include "gpio_env.svh"
  `include "gpio_tests.svh"
endpackage
