// user_soc_test: watch the whole SoC while the core and the debug module access every
// module of the user domain (the stimulus is in tb_user_soc.sv).
package user_soc_tests_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import obi_fab_pkg::*;

  class user_soc_test extends fab_passive_test;
    `uvm_component_utils(user_soc_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
  endclass
endpackage
