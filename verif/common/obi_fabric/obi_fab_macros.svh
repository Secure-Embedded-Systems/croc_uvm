`ifndef OBI_FAB_MACROS_SVH
`define OBI_FAB_MACROS_SVH
// Declares a block's own test names on top of the generic ones, e.g.
//   `FAB_DECLARE_TESTS(xbar)  ->  xbar_smoke_test, xbar_paths_test, ...
`define FAB_DECLARE_TEST(PFX, KIND) \
  class PFX``_``KIND``_test extends fab_``KIND``_test; \
    `uvm_component_utils(PFX``_``KIND``_test) \
    function new(string name, uvm_component parent); super.new(name, parent); endfunction \
  endclass

`define FAB_DECLARE_TESTS(PFX) \
  `FAB_DECLARE_TEST(PFX, smoke) \
  `FAB_DECLARE_TEST(PFX, paths) \
  `FAB_DECLARE_TEST(PFX, random) \
  `FAB_DECLARE_TEST(PFX, stress) \
  `FAB_DECLARE_TEST(PFX, contention) \
  `FAB_DECLARE_TEST(PFX, err)

`endif
