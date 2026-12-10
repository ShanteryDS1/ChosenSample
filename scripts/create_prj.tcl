#===============================================================================
# Create Lattice Diamond project (ChosenSample.ldf) for K01 Board
# Run from project root: pnmainc.exe scripts/create_prj.tcl
#===============================================================================

set prj_name  "ChosenSample"
set impl_name "impl1"
set device    "LCMXO1200C-3T100C"
set top_mod   "chosen_sample_top"

# Clean old project file if regenerating from scratch
if {[file exists "${prj_name}.ldf"]} {
    file delete -force "${prj_name}.ldf"
}

# Create new project referencing existing LPF
prj_project new -name $prj_name -impl $impl_name -dev $device -impl_dir $impl_name -lpf "${prj_name}.lpf"

# Set synthesis tool to Lattice Synthesis Engine (LSE)
prj_syn set lse

# Register synthesizable RTL sources (relative paths, forward slashes)
prj_src add "rtl/rst_sync.v"
prj_src add "rtl/sw_debounce.v"
prj_src add "rtl/ad7914_ctrl.v"
prj_src add "rtl/pwm_gen_4ch.v"
prj_src add "rtl/fx2_slave_fifo_tx.v"
prj_src add "rtl/chosen_sample_top.v"

# Register simulation-only testbench (excluded from synthesis)
prj_src add -simulate_only "sim/tb_chosen_sample.v"

# Set top module
prj_impl option top $top_mod

# Save and close (creates GUI-compatible ChosenSample.ldf)
prj_project save
prj_project close

puts "=== PROJECT '${prj_name}.ldf' CREATED SUCCESSFULLY ==="
