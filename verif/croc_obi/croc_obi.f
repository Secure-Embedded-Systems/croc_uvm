// Croc OBI integration bench (paths are relative to verif/sim). Needs croc.f first,
// so that rtl/user_domain.sv and rtl/user_pkg.sv (your versions) are compiled.
+incdir+../common/obi_fabric
../common/obi_fabric/obi_fab_if.sv
../common/obi_fabric/obi_fab_pkg.sv
../common/obi_fabric/obi_fab_checker.sv
../croc_obi/croc_obi_tests_pkg.sv
../croc_obi/tb_croc_obi.sv
