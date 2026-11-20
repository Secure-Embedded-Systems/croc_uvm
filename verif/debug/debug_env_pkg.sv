package debug_env_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import obi_agent_pkg::*;

  // JTAG instructions (RISC-V debug spec 0.13 DTM)
  localparam bit [4:0] IR_IDCODE    = 5'h01;
  localparam bit [4:0] IR_DTMCS     = 5'h10;
  localparam bit [4:0] IR_DMIACCESS = 5'h11;
  localparam bit [4:0] IR_BYPASS    = 5'h1F;

  // Debug module registers (DMI addresses)
  localparam bit [6:0] DM_DATA0      = 7'h04;
  localparam bit [6:0] DM_DATA1      = 7'h05;
  localparam bit [6:0] DM_DMCONTROL  = 7'h10;
  localparam bit [6:0] DM_DMSTATUS   = 7'h11;
  localparam bit [6:0] DM_HARTINFO   = 7'h12;
  localparam bit [6:0] DM_ABSTRACTCS = 7'h16;
  localparam bit [6:0] DM_COMMAND    = 7'h17;
  localparam bit [6:0] DM_PROGBUF0   = 7'h20;
  localparam bit [6:0] DM_SBCS       = 7'h38;
  localparam bit [6:0] DM_SBADDRESS0 = 7'h39;
  localparam bit [6:0] DM_SBDATA0    = 7'h3C;
  localparam bit [6:0] DM_HALTSUM0   = 7'h40;

  // abstractcs.cmderr values
  localparam bit [2:0] CMDERR_NONE      = 3'd0;
  localparam bit [2:0] CMDERR_BUSY      = 3'd1;
  localparam bit [2:0] CMDERR_NOTSUP    = 3'd2;
  localparam bit [2:0] CMDERR_EXCEPTION = 3'd3;
  localparam bit [2:0] CMDERR_HALTRESUME = 3'd4;

  localparam int unsigned DATA_COUNT   = 2;   // dm::DataCount
  localparam int unsigned PROGBUF_SIZE = 8;   // dm::ProgBufSize

  `include "jtag_driver.svh"
  `include "dmi_api.svh"
  `include "hart_emu.svh"
  `include "sba_mem.svh"
  `include "debug_env.svh"
  `include "debug_tests.svh"
endpackage
