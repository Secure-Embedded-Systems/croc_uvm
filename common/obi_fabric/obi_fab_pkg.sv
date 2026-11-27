// OBI fabric verification package.
//
// Checks that an OBI interconnect (Croc's obi_xbar, obi_demux, or both chained)
// moves every transaction from the manager that issued it to the subordinate its
// address decodes to, unchanged, and brings the response back, unchanged, to the
// right manager in the right order. It does NOT check what the data means: a
// subordinate may answer anything, the bench only checks that what it answered is
// what the manager received.
//
// Pieces (one set per port, ports are listed in fab_env_cfg by the testbench):
//   fab_monitor        samples a port, feeds the scoreboards and coverage
//   fab_mgr_driver     active manager with several requests in flight
//   fab_sbr_responder  active subordinate with random gnt, latency and err
//   fab_scoreboard     one per interconnect ("fabric"): routing, data, ID, order
//   obi_fab_checker    (module, one per port) protocol rules every port must follow
package obi_fab_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  // Published by every obi_fab_checker instance (keyed by its NAME); read by fab_env.
  int unsigned chk_pending[string];
  string       chk_oldest[string];
  string       chk_summary[string];
  int unsigned chk_errors[string];
  bit          chk_disabled[string];
  // Address ranges [lo, hi) where X/Z read data is only a warning, for a module that has
  // nothing behind part of its address range (e.g. a ROM smaller than its map entry).
  // Set by the user benches from +USER_X_OK_PORTS.
  longint      xok_lo[$], xok_hi[$];
  function automatic bit x_ok(bit [31:0] a);
    foreach (xok_lo[i]) if (a >= xok_lo[i] && a < xok_hi[i]) return 1;
    return 0;
  endfunction
  // Set when a checker or scoreboard sees something hang (timeout / stuck), so the
  // test can end instead of waiting forever for traffic that cannot finish.
  bit          hang_seen;
  // Set by a testbench whose stimulus comes from outside UVM (e.g. software running
  // on the real core) when that stimulus is finished; fab_passive_test waits for it.
  bit          stim_done;

  // How the bench drives an active port. Xcelium (and any standard simulator): plain
  // nonblocking assignments right after the rising edge. Verilator: through the
  // clocking block, because it does not pass plain writes through a virtual interface
  // on into the RTL.
`ifdef VERILATOR
  `define FAB_DRIVE(SIG, VAL) dvif.cb.SIG <= (VAL)
  `define FAB_EDGE @(dvif.cb)
`else
  `define FAB_DRIVE(SIG, VAL) dvif.SIG <= (VAL)
  `define FAB_EDGE @(posedge dvif.clk)
`endif

  `include "fab_cfg.svh"
  `include "fab_item.svh"
  `include "fab_scoreboard.svh"
  `include "fab_monitor.svh"
  `include "fab_mgr_driver.svh"
  `include "fab_sbr_responder.svh"
  `include "fab_seqs.svh"
  `include "fab_env.svh"
  `include "fab_tests.svh"
endpackage
