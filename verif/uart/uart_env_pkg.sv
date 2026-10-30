package uart_env_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import obi_agent_pkg::*;

  `include "uart_cfg.svh"
  `include "uart_frame.svh"
  `include "uart_driver.svh"
  `include "uart_monitor.svh"
  `include "uart_agent.svh"
  `include "uart_scoreboard.svh"
  `include "uart_env.svh"
  `include "uart_tests.svh"
endpackage
