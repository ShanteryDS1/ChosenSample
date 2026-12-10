#===============================================================================
# CUI Build Script for ChosenSample.ldf (GUI-compatible flow)
# Run from project root: pnmainc.exe scripts/build.tcl
#===============================================================================

set prj_file  "ChosenSample.ldf"
set impl_name "impl1"

prj_project open $prj_file

proc run_step {cmd} {
    puts "=== RUN: $cmd ==="
    if {[catch {eval $cmd} err]} {
        puts stderr "ERROR in '$cmd': $err"
        prj_project save
        prj_project close
        exit 1
    }
}

run_step "prj_run Synthesis -impl $impl_name -forceOne"
run_step "prj_run Translate -impl $impl_name"
run_step "prj_run Map -impl $impl_name"
run_step "prj_run Map -impl $impl_name -task MapTrace"
run_step "prj_run PAR -impl $impl_name"
run_step "prj_run PAR -impl $impl_name -task PARTrace"
run_step "prj_run Export -impl $impl_name -task Bitgen"
# Note: For MachXO, Export -task Bitgen automatically generates both .bit and .jed via ddtcmd.

prj_project save
prj_project close

puts "=== BUILD COMPLETED SUCCESSFULLY ==="
