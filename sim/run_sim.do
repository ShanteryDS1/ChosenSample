# ModelSim Lattice FPGA Edition batch simulation script for ChosenSample
# Run from sim/ directory: vsim.exe -c -do run_sim.do

if {[file exists work]} {
    vdel -lib work -all
}
vlib work

vlog -work work ../rtl/rst_sync.v
vlog -work work ../rtl/sw_debounce.v
vlog -work work ../rtl/ad7914_ctrl.v
vlog -work work ../rtl/pwm_gen_4ch.v
vlog -work work ../rtl/fx2_slave_fifo_tx.v
vlog -work work ../rtl/chosen_sample_top.v
vlog -work work tb_chosen_sample.v

vsim -c -t 1ps work.tb_chosen_sample -do "run -all; quit -f"
