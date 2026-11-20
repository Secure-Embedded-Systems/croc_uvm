
// End-to-end bench on the full Croc SoC (paths relative to verif/sim). Needs croc.f
// first, including Croc's testbench files (rtl/test/tb_croc_pkg.sv, croc_vip.sv).
-ALLOWREDEFINITION
+incdir+../common/obi_fabric
// Xcelium 22.09 cannot elaborate rtl/soc_ctrl/soc_ctrl_regs.sv (see the file header)
../croc_sw/xcelium/soc_ctrl_regs.sv
../common/obi_fabric/obi_fab_if.sv
../common/obi_fabric/obi_fab_pkg.sv
../common/obi_fabric/obi_fab_checker.sv
../croc_sw/croc_sw_tests_pkg.sv
../croc_sw/tb_croc_sw.sv
