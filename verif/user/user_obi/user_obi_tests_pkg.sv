// Tests for the user-domain bench: user_obi_smoke_test, user_obi_paths_test,
// user_obi_random_test, user_obi_stress_test, user_obi_contention_test, user_obi_err_test
// (see common/obi_fabric/fab_tests.svh), plus user_obi_user_test: traffic into the user
// region only, i.e. into every module of the user domain and every hole between them,
// and user_obi_burst_test: every bench manager sends back-to-back requests (no idle
// cycles, up to 4 in flight) to one user module at a time, so a module sees a new
// request before it has answered the last one.
package user_obi_tests_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  `include "obi_fab_macros.svh"
  import obi_fab_pkg::*;

  `FAB_DECLARE_TESTS(user_obi)

  class user_obi_user_test extends fab_random_test;
    `uvm_component_utils(user_obi_user_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction

    function void build_phase(uvm_phase phase);
      uvm_cmdline_processor clp = uvm_cmdline_processor::get_inst();
      string v[$];
      if (clp.get_arg_matches("+FAB_GROUP=", v) == 0) group = "user";
      super.build_phase(phase);
    endfunction
  endclass
  class user_obi_burst_test extends fab_contention_test;
    `uvm_component_utils(user_obi_burst_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction

    function void build_phase(uvm_phase phase);
      uvm_cmdline_processor clp = uvm_cmdline_processor::get_inst();
      string v[$];
      if (clp.get_arg_matches("+FAB_GROUP=", v) == 0) group = "user";
      super.build_phase(phase);
      begin   // modules only, not the holes between them
        fab_region_t keep[$];
        foreach (regions[i]) if (!regions[i].hole) keep.push_back(regions[i]);
        regions = keep;
      end
    endfunction

    task body();
      foreach (regions[i]) begin
        fab_region_t one[$];
        one.push_back(regions[i]);
        `uvm_info("TEST", $sformatf("back-to-back bursts -> %s", regions[i].name), UVM_LOW)
        run_random(120, one);
        drain();
      end
    endtask
  endclass
endpackage
