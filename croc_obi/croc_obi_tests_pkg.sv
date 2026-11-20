// Tests for the Croc integration bench: croc_obi_smoke_test, croc_obi_paths_test, ...
// plus croc_obi_user_test (traffic into the user region only).
package croc_obi_tests_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  `include "obi_fab_macros.svh"
  import obi_fab_pkg::*;

  `FAB_DECLARE_TESTS(croc_obi)

  // All managers -> only the user region: every module in the user domain and every
  // hole between them, with random timing on the bench side. Ends with a check that
  // every manager both read and wrote every user module.
  class croc_obi_user_test extends fab_random_test;
    `uvm_component_utils(croc_obi_user_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction

    function void build_phase(uvm_phase phase);
      uvm_cmdline_processor clp = uvm_cmdline_processor::get_inst();
      string v[$];
      if (clp.get_arg_matches("+FAB_GROUP=", v) == 0) begin
        // default to the user windows (super.build_phase reads +FAB_GROUP)
        group = "user";
      end
      super.build_phase(phase);
    endfunction
  endclass
endpackage
