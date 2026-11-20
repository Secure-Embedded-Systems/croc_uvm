// Test names for the stand-alone crossbar bench: xbar_smoke_test, xbar_paths_test, ...
package obi_xbar_tests_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  `include "obi_fab_macros.svh"
  import obi_fab_pkg::*;

  `FAB_DECLARE_TESTS(xbar)
endpackage
