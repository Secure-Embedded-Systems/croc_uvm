// croc_sw_test: watch the whole SoC while a program runs on the core.
package croc_sw_tests_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import obi_fab_pkg::*;

  class croc_sw_test extends fab_passive_test;
    `uvm_component_utils(croc_sw_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
  endclass
endpackage
