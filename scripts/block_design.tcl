# Shared RTL project and block-design creation.
# Sourced by create_sample_and_hold_project.tcl and vivado_build.tcl.
# All 16 E1 digital inputs are readable; H16 / E1 pin 5 is the default hold source.
# ADC A -> controller -> DAC A; ADC B -> DAC B passthrough.
# AXI GPIO data registers (signed words, two's complement):
#   Kp       0x40020000, 16 bits
#   Ki       0x40020008, 16 bits
#   setpoint 0x40030000, 14 bits
#   integrator clear 0x40030008, bit 0, active high
#   hold invert      0x40040000, bit 0: 0=high holds, 1=low holds
#   trigger status   0x40040008, bit 0=pin level, bit 1=effective hold (read only)
#   E1 source index  0x40050000, bits 3:0; default 2 = E1 pin 5 / H16
#   E1 status        0x40050008: bits 15:0 = levels, bits 19:16 = selected index
# Resolve inputs from this script so the build works from any working directory.
set project_root [file normalize [file join [file dirname [info script]] ..]]
set build_dir [file join $project_root build vivado_rtl_workspace]
# STEMlab 125-14 Gen 2 (standard Z10 model, 512 MB DDR3).
# https://redpitaya.readthedocs.io/en/latest/developerGuide/hardware/GEN2/125-14_Gen2/top.html
set target_board {STEMlab 125-14 Gen 2}
set fpga_part xc7z010clg400-1
puts "TARGET_BOARD: $target_board ($fpga_part)"
create_project sample_and_hold_rtl $build_dir -part $fpga_part -force
add_files -norecurse $project_root/extern/red-pitaya-notes/cores/axis_red_pitaya_adc.v
add_files -norecurse $project_root/src/axis_red_pitaya_dac.v

foreach source {sample_and_hold.sv sample_and_hold_wrapper.v pmod_sync.v gpio_input_mux.v setpoint_sequencer.v} {
    add_files -norecurse [file join $project_root src $source]
}

add_files -fileset constrs_1 -norecurse $project_root/src/constraints.xdc

update_compile_order -fileset sources_1

create_bd_design "system"

  # Create interface ports
  set DDR [ create_bd_intf_port -mode Master -vlnv xilinx.com:interface:ddrx_rtl:1.0 DDR ]

  set FIXED_IO [ create_bd_intf_port -mode Master -vlnv xilinx.com:display_processing_system7:fixedio_rtl:1.0 FIXED_IO ]

  # Bit 0 = E1 pin 3; bit 15 = E1 pin 18. All are inputs, never drivers.
  create_bd_port -dir I -from 15 -to 0 e1_in

  # Create ports
  set adc_enc_p_o [ create_bd_port -dir O adc_enc_p_o ]
  set adc_clk_n_i [ create_bd_port -dir I adc_clk_n_i ]
  set adc_enc_n_o [ create_bd_port -dir O adc_enc_n_o ]
  set adc_csn_o [ create_bd_port -dir O adc_csn_o ]
  set adc_dat_a_i [ create_bd_port -dir I -from 15 -to 0 adc_dat_a_i ]
  set adc_dat_b_i [ create_bd_port -dir I -from 15 -to 0 adc_dat_b_i ]
  set adc_clk_p_i [ create_bd_port -dir I adc_clk_p_i ]
  set dac_clk_o [ create_bd_port -dir O dac_clk_o ]
  set dac_rst_o [ create_bd_port -dir O dac_rst_o ]
  set dac_sel_o [ create_bd_port -dir O dac_sel_o ]
  set dac_wrt_o [ create_bd_port -dir O dac_wrt_o ]
  set dac_dat_o [ create_bd_port -dir O -from 13 -to 0 dac_dat_o ]
  set pll_locked_o [ create_bd_port -dir O pll_locked_o ]

  # Create instance: processing_system7_0, and set properties
  set processing_system7_0 [ create_bd_cell -type ip -vlnv xilinx.com:ip:processing_system7:5.5 processing_system7_0 ]
  # DDR3 has one 4-Gbit x16 device. PS initialization is supplied by the board OS.
  set_property -dict [list \
    CONFIG.PCW_FPGA_FCLK0_ENABLE {1} \
    CONFIG.PCW_FPGA0_PERIPHERAL_FREQMHZ {125} \
    CONFIG.PCW_UIPARAM_DDR_PARTNO {MT41J256M16 RE-125} \
    CONFIG.PCW_UIPARAM_DDR_BUS_WIDTH {16 Bit} \
    CONFIG.PCW_DDR_RAM_HIGHADDR {0x1FFFFFFF} \
  ] $processing_system7_0

  # Create instance: clk_wiz_0, and set properties
  set clk_wiz_0 [ create_bd_cell -type ip -vlnv xilinx.com:ip:clk_wiz:6.0 clk_wiz_0 ]
  set_property -dict [list \
    CONFIG.CLKIN1_JITTER_PS {80.0} \
    CONFIG.CLKOUT1_JITTER {119.348} \
    CONFIG.CLKOUT1_PHASE_ERROR {96.948} \
    CONFIG.CLKOUT1_REQUESTED_OUT_FREQ {125} \
    CONFIG.CLKOUT2_JITTER {119.348} \
    CONFIG.CLKOUT2_PHASE_ERROR {96.948} \
    CONFIG.CLKOUT2_REQUESTED_OUT_FREQ {125} \
    CONFIG.CLKOUT2_USED {true} \
    CONFIG.CLKOUT3_JITTER {119.348} \
    CONFIG.CLKOUT3_PHASE_ERROR {96.948} \
    CONFIG.CLKOUT3_REQUESTED_OUT_FREQ {125} \
    CONFIG.CLKOUT3_USED {true} \
    CONFIG.CLKOUT4_JITTER {104.759} \
    CONFIG.CLKOUT4_PHASE_ERROR {96.948} \
    CONFIG.CLKOUT4_REQUESTED_OUT_FREQ {250} \
    CONFIG.CLKOUT4_USED {true} \
    CONFIG.MMCM_CLKFBOUT_MULT_F {8.000} \
    CONFIG.MMCM_CLKIN1_PERIOD {8.000} \
    CONFIG.MMCM_CLKOUT0_DIVIDE_F {8.000} \
    CONFIG.MMCM_CLKOUT1_DIVIDE {8} \
    CONFIG.MMCM_CLKOUT2_DIVIDE {8} \
    CONFIG.MMCM_CLKOUT3_DIVIDE {4} \
    CONFIG.NUM_OUT_CLKS {4} \
    CONFIG.PRIM_IN_FREQ {125} \
    CONFIG.PRIM_SOURCE {Differential_clock_capable_pin} \
    CONFIG.USE_RESET {false} \
  ] $clk_wiz_0

  # Create instance: axis_red_pitaya_adc_0, and set properties
  set block_name axis_red_pitaya_adc
  set block_cell_name axis_red_pitaya_adc_0
  if { [catch {set axis_red_pitaya_adc_0 [create_bd_cell -type module -reference $block_name $block_cell_name] } errmsg] } {
     catch {common::send_gid_msg -ssname BD::TCL -id 2095 -severity "ERROR" "Unable to add referenced block <$block_name>. Please add the files for ${block_name}'s definition into the project."}
     error "Unable to add module reference $block_name"
   } elseif { $axis_red_pitaya_adc_0 eq "" } {
     catch {common::send_gid_msg -ssname BD::TCL -id 2096 -severity "ERROR" "Unable to referenced block <$block_name>. Please add the files for ${block_name}'s definition into the project."}
     error "Unable to add module reference $block_name"
   }

  # Create instance: proc_sys_reset_0, and set properties
  set proc_sys_reset_0 [ create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:5.0 proc_sys_reset_0 ]

  # Create instance: axis_red_pitaya_dac_0, and set properties
  set block_name axis_red_pitaya_dac
  set block_cell_name axis_red_pitaya_dac_0
  if { [catch {set axis_red_pitaya_dac_0 [create_bd_cell -type module -reference $block_name $block_cell_name] } errmsg] } {
     catch {common::send_gid_msg -ssname BD::TCL -id 2095 -severity "ERROR" "Unable to add referenced block <$block_name>. Please add the files for ${block_name}'s definition into the project."}
     error "Unable to add module reference $block_name"
   } elseif { $axis_red_pitaya_dac_0 eq "" } {
     catch {common::send_gid_msg -ssname BD::TCL -id 2096 -severity "ERROR" "Unable to referenced block <$block_name>. Please add the files for ${block_name}'s definition into the project."}
     error "Unable to add module reference $block_name"
   }

  # Create instance: axis_clock_converter_0, and set properties
  set axis_clock_converter_0 [ create_bd_cell -type ip -vlnv xilinx.com:ip:axis_clock_converter:1.1 axis_clock_converter_0 ]
  set_property -dict [list \
    CONFIG.ACLK_RATIO {1:2} \
    CONFIG.IS_ACLK_ASYNC {0} \
    CONFIG.TDATA_NUM_BYTES {4} \
  ] $axis_clock_converter_0

  # Create instance: proc_sys_reset_1, and set properties
  set proc_sys_reset_1 [ create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:5.0 proc_sys_reset_1 ]

  # Create instance: ps7_0_axi_periph, and set properties
  set ps7_0_axi_periph [ create_bd_cell -type ip -vlnv xilinx.com:ip:axi_interconnect:2.1 ps7_0_axi_periph ]
  set_property CONFIG.NUM_MI {9} $ps7_0_axi_periph

  # GPIO outputs and controller share clk_out1 (125 MHz): direct synchronous wiring.
  # Keep these on the same clock; the external E1 inputs need synchronization.
  create_bd_cell -type module -reference sample_and_hold_wrapper sample_and_hold_0
  create_bd_cell -type module -reference pmod_sync_edge pmod_sync_0
  create_bd_cell -type module -reference gpio_input_mux e1_mux
  connect_bd_net [get_bd_ports e1_in] [get_bd_pins e1_mux/gpio_in]
  # Select before the existing two-flop trigger synchronizer to retain latency.
  connect_bd_net [get_bd_pins e1_mux/selected_raw] [get_bd_pins pmod_sync_0/pmod_in]
  # Polarity is applied after synchronization; readback retains physical polarity.
  connect_bd_net [get_bd_pins pmod_sync_0/hold_en] [get_bd_pins sample_and_hold_0/hold_en]
  foreach pin {sample_and_hold_0/clk pmod_sync_0/clk e1_mux/clk} {
    connect_bd_net [get_bd_pins clk_wiz_0/clk_out1] [get_bd_pins $pin]
  }
  foreach pin {sample_and_hold_0/rst_n pmod_sync_0/rst_n e1_mux/rst_n} {
    connect_bd_net [get_bd_pins proc_sys_reset_0/peripheral_aresetn] [get_bd_pins $pin]
  }

  # Signed configuration words; software writes two's-complement bit patterns.
  create_bd_cell -type ip -vlnv xilinx.com:ip:axi_gpio:2.0 servo_gains
  set_property -dict [list CONFIG.C_IS_DUAL {1} CONFIG.C_GPIO_WIDTH {16} \
    CONFIG.C_GPIO2_WIDTH {16} CONFIG.C_ALL_OUTPUTS {1} CONFIG.C_ALL_OUTPUTS_2 {1} \
    CONFIG.C_DOUT_DEFAULT {0x00000000} CONFIG.C_DOUT_DEFAULT_2 {0x00000000}] [get_bd_cells servo_gains]
  create_bd_cell -type ip -vlnv xilinx.com:ip:axi_gpio:2.0 servo_setpoint
  set_property -dict [list CONFIG.C_GPIO_WIDTH {14} CONFIG.C_ALL_OUTPUTS {1} \
    CONFIG.C_IS_DUAL {1} CONFIG.C_GPIO2_WIDTH {1} CONFIG.C_ALL_OUTPUTS_2 {1} \
    CONFIG.C_DOUT_DEFAULT {0x00000000} CONFIG.C_DOUT_DEFAULT_2 {0x00000000}] [get_bd_cells servo_setpoint]
  create_bd_cell -type ip -vlnv xilinx.com:ip:axi_gpio:2.0 dac_manual_setpoint
  set_property -dict [list CONFIG.C_GPIO_WIDTH {14} CONFIG.C_ALL_OUTPUTS {1} \
    CONFIG.C_IS_DUAL {1} CONFIG.C_GPIO2_WIDTH {1} CONFIG.C_ALL_OUTPUTS_2 {1} \
    CONFIG.C_DOUT_DEFAULT {0x00000000} CONFIG.C_DOUT_DEFAULT_2 {0x00000000}] [get_bd_cells dac_manual_setpoint]
  connect_bd_net [get_bd_pins servo_gains/gpio_io_o] [get_bd_pins sample_and_hold_0/Kp]
  connect_bd_net [get_bd_pins servo_gains/gpio2_io_o] [get_bd_pins sample_and_hold_0/Ki]
  connect_bd_net [get_bd_pins servo_setpoint/gpio_io_o] [get_bd_pins sample_and_hold_0/setpoint]
  connect_bd_net [get_bd_pins servo_setpoint/gpio2_io_o] [get_bd_pins sample_and_hold_0/integrator_reset]
  connect_bd_net [get_bd_pins dac_manual_setpoint/gpio_io_o] [get_bd_pins sample_and_hold_0/dac_manual_setpoint]
  connect_bd_net [get_bd_pins dac_manual_setpoint/gpio2_io_o] [get_bd_pins sample_and_hold_0/dac_manual_setpoint_en]
  # Setpoint sequencer: hardware playback of a BRAM setpoint table on an E1 trigger edge
  # (pulse shaping). Idle unless seq_ctrl bit 0 is set; then setpoint_ext_en overrides the
  # register setpoint while a table plays. See src/setpoint_sequencer.v for the bit map.
  create_bd_cell -type module -reference setpoint_sequencer seq_0
  connect_bd_net [get_bd_pins clk_wiz_0/clk_out1] [get_bd_pins seq_0/clk]
  connect_bd_net [get_bd_pins proc_sys_reset_0/peripheral_aresetn] [get_bd_pins seq_0/rst_n]
  connect_bd_net [get_bd_pins e1_mux/sync_levels] [get_bd_pins seq_0/e1_sync]
  connect_bd_net [get_bd_pins seq_0/setpoint_out] [get_bd_pins sample_and_hold_0/setpoint_ext]
  connect_bd_net [get_bd_pins seq_0/active] [get_bd_pins sample_and_hold_0/setpoint_ext_en]
  create_bd_cell -type ip -vlnv xilinx.com:ip:axi_gpio:2.0 seq_ctrl
  set_property -dict [list CONFIG.C_IS_DUAL {1} CONFIG.C_GPIO_WIDTH {32} CONFIG.C_ALL_OUTPUTS {1} CONFIG.C_GPIO2_WIDTH {32} CONFIG.C_ALL_OUTPUTS_2 {1} CONFIG.C_DOUT_DEFAULT {0x00000000} CONFIG.C_DOUT_DEFAULT_2 {0x00000001}] [get_bd_cells seq_ctrl]
  connect_bd_net [get_bd_pins seq_ctrl/gpio_io_o] [get_bd_pins seq_0/ctrl]
  connect_bd_net [get_bd_pins seq_ctrl/gpio2_io_o] [get_bd_pins seq_0/divider]
  create_bd_cell -type ip -vlnv xilinx.com:ip:axi_gpio:2.0 seq_status
  set_property -dict [list CONFIG.C_GPIO_WIDTH {32} CONFIG.C_ALL_INPUTS {1}] [get_bd_cells seq_status]
  connect_bd_net [get_bd_pins seq_0/status] [get_bd_pins seq_status/gpio_io_i]
  # 8192 x 32-bit table (bits 13:0 = setpoint counts). The PS writes it through the BRAM
  # controller (port A); the sequencer reads port B (byte addressed, one-clock latency).
  create_bd_cell -type ip -vlnv xilinx.com:ip:axi_bram_ctrl:4.1 seq_bram_ctrl
  set_property -dict [list CONFIG.SINGLE_PORT_BRAM {1} CONFIG.DATA_WIDTH {32} CONFIG.ECC_TYPE {0}] [get_bd_cells seq_bram_ctrl]
  create_bd_cell -type ip -vlnv xilinx.com:ip:blk_mem_gen:8.4 seq_bram
  set_property -dict [list CONFIG.Memory_Type {True_Dual_Port_RAM} CONFIG.use_bram_block {BRAM_Controller} CONFIG.Enable_B {Use_ENB_Pin} CONFIG.Write_Width_A {32} CONFIG.Read_Width_A {32} CONFIG.Write_Width_B {32} CONFIG.Read_Width_B {32} CONFIG.Write_Depth_A {8192} CONFIG.Register_PortA_Output_of_Memory_Primitives {false} CONFIG.Register_PortB_Output_of_Memory_Primitives {false} CONFIG.EN_SAFETY_CKT {false}] [get_bd_cells seq_bram]
  connect_bd_intf_net [get_bd_intf_pins seq_bram_ctrl/BRAM_PORTA] [get_bd_intf_pins seq_bram/BRAM_PORTA]
  connect_bd_net [get_bd_pins clk_wiz_0/clk_out1] [get_bd_pins seq_bram/clkb]
  connect_bd_net [get_bd_pins seq_0/bram_addr] [get_bd_pins seq_bram/addrb]
  connect_bd_net [get_bd_pins seq_bram/doutb] [get_bd_pins seq_0/bram_dout]
  connect_bd_net [get_bd_pins seq_0/bram_en] [get_bd_pins seq_bram/enb]
  foreach {name width} {seq_bram_zero32 32 seq_bram_zero4 4 seq_bram_zero1 1} {
    create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant:1.1 $name
    set_property -dict [list CONFIG.CONST_WIDTH $width CONFIG.CONST_VAL {0}] [get_bd_cells $name]
  }
  connect_bd_net [get_bd_pins seq_bram_zero32/dout] [get_bd_pins seq_bram/dinb]
  connect_bd_net [get_bd_pins seq_bram_zero4/dout] [get_bd_pins seq_bram/web]
  connect_bd_net [get_bd_pins seq_bram_zero1/dout] [get_bd_pins seq_bram/rstb]
  # Monitor (read-only snapshot for a slow software scope):
  #   ch1 = IN1 counts in bits 13:0, IN2 counts in bits 29:16
  #   ch2 = OUT1 (DAC command) in bits 13:0, effective setpoint in bits 29:16
  create_bd_cell -type ip -vlnv xilinx.com:ip:axi_gpio:2.0 servo_monitor
  set_property -dict [list CONFIG.C_IS_DUAL {1} CONFIG.C_GPIO_WIDTH {32} CONFIG.C_ALL_INPUTS {1}     CONFIG.C_GPIO2_WIDTH {32} CONFIG.C_ALL_INPUTS_2 {1}] [get_bd_cells servo_monitor]
  create_bd_cell -type ip -vlnv xilinx.com:ip:axi_gpio:2.0 servo_trigger
  set_property -dict [list CONFIG.C_IS_DUAL {1} CONFIG.C_GPIO_WIDTH {1} \
    CONFIG.C_ALL_OUTPUTS {1} CONFIG.C_DOUT_DEFAULT {0x00000000} \
    CONFIG.C_GPIO2_WIDTH {2} CONFIG.C_ALL_INPUTS_2 {1}] [get_bd_cells servo_trigger]
  connect_bd_net [get_bd_pins servo_trigger/gpio_io_o] [get_bd_pins pmod_sync_0/hold_invert]
  create_bd_cell -type ip -vlnv xilinx.com:ip:xlconcat:2.1 trigger_status
  set_property -dict [list CONFIG.NUM_PORTS {2} CONFIG.IN0_WIDTH {1} \
    CONFIG.IN1_WIDTH {1}] [get_bd_cells trigger_status]
  connect_bd_net [get_bd_pins pmod_sync_0/sync_level] [get_bd_pins trigger_status/In0]
  connect_bd_net [get_bd_pins pmod_sync_0/hold_en] [get_bd_pins trigger_status/In1]
  connect_bd_net [get_bd_pins trigger_status/dout] [get_bd_pins servo_trigger/gpio2_io_i]
  create_bd_cell -type ip -vlnv xilinx.com:ip:axi_gpio:2.0 servo_gpio
  set_property -dict [list CONFIG.C_IS_DUAL {1} CONFIG.C_GPIO_WIDTH {4} \
    CONFIG.C_ALL_OUTPUTS {1} CONFIG.C_DOUT_DEFAULT {0x00000002} \
    CONFIG.C_GPIO2_WIDTH {20} CONFIG.C_ALL_INPUTS_2 {1}] [get_bd_cells servo_gpio]
  connect_bd_net [get_bd_pins servo_gpio/gpio_io_o] [get_bd_pins e1_mux/select_pin]
  # AXI GPIO output registers read as zero: explicitly loop selection into status.
  create_bd_cell -type ip -vlnv xilinx.com:ip:xlconcat:2.1 e1_status
  set_property -dict [list CONFIG.NUM_PORTS {2} CONFIG.IN0_WIDTH {16} CONFIG.IN1_WIDTH {4}] [get_bd_cells e1_status]
  connect_bd_net [get_bd_pins e1_mux/sync_levels] [get_bd_pins e1_status/In0]
  connect_bd_net [get_bd_pins servo_gpio/gpio_io_o] [get_bd_pins e1_status/In1]
  connect_bd_net [get_bd_pins e1_status/dout] [get_bd_pins servo_gpio/gpio2_io_i]
  foreach {index cell} {00 servo_gains 01 servo_setpoint 02 servo_trigger 03 servo_gpio 04 dac_manual_setpoint
                        05 seq_ctrl 06 servo_monitor 07 seq_status 08 seq_bram_ctrl} {
    connect_bd_intf_net [get_bd_intf_pins ps7_0_axi_periph/M${index}_AXI] [get_bd_intf_pins $cell/S_AXI]
    connect_bd_net [get_bd_pins clk_wiz_0/clk_out1] [get_bd_pins ps7_0_axi_periph/M${index}_ACLK] [get_bd_pins $cell/s_axi_aclk]
    connect_bd_net [get_bd_pins proc_sys_reset_0/peripheral_aresetn] [get_bd_pins ps7_0_axi_periph/M${index}_ARESETN] [get_bd_pins $cell/s_axi_aresetn]
  }

  # ADC A is a signed 14-bit sample in bits 13:0, ADC B in bits 29:16 (31:30 are sign
  # copies). B is only monitored (free input).
  foreach {name from to width} {adc_a 13 0 14 adc_b 29 16 14} {
    create_bd_cell -type ip -vlnv xilinx.com:ip:xlslice:1.0 $name
    set_property -dict [list CONFIG.DIN_WIDTH {32} CONFIG.DIN_FROM $from \
      CONFIG.DIN_TO $to CONFIG.DOUT_WIDTH $width] [get_bd_cells $name]
    connect_bd_net [get_bd_pins axis_red_pitaya_adc_0/m_axis_tdata] [get_bd_pins $name/Din]
  }
  connect_bd_net [get_bd_pins adc_a/Dout] [get_bd_pins sample_and_hold_0/data_in]
  create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant:1.1 dac_padding
set_property -dict [list CONFIG.CONST_WIDTH {2} CONFIG.CONST_VAL {0}] \
  [get_bd_cells dac_padding]

  # Monitor words: {pad2, IN2[13:0], pad2, IN1[13:0]} and {pad2, setpoint_eff[13:0], pad2, OUT1[13:0]}
  foreach {name lo hi} {mon_inputs adc_a/Dout adc_b/Dout
                        mon_outputs sample_and_hold_0/data_out sample_and_hold_0/setpoint_mon} {
    create_bd_cell -type ip -vlnv xilinx.com:ip:xlconcat:2.1 $name
    set_property -dict [list CONFIG.NUM_PORTS {4} CONFIG.IN0_WIDTH {14} CONFIG.IN1_WIDTH {2}       CONFIG.IN2_WIDTH {14} CONFIG.IN3_WIDTH {2}] [get_bd_cells $name]
    connect_bd_net [get_bd_pins $lo] [get_bd_pins $name/In0]
    connect_bd_net [get_bd_pins $hi] [get_bd_pins $name/In2]
    connect_bd_net [get_bd_pins dac_padding/dout] [get_bd_pins $name/In1] [get_bd_pins $name/In3]
  }
  connect_bd_net [get_bd_pins mon_inputs/dout] [get_bd_pins servo_monitor/gpio_io_i]
  connect_bd_net [get_bd_pins mon_outputs/dout] [get_bd_pins servo_monitor/gpio2_io_i]

  create_bd_cell -type ip -vlnv xilinx.com:ip:xlconcat:2.1 dac_channels
  set_property -dict [list CONFIG.NUM_PORTS {4} \
  CONFIG.IN0_WIDTH {14} CONFIG.IN1_WIDTH {2} \
  CONFIG.IN2_WIDTH {14} CONFIG.IN3_WIDTH {2}] \
  [get_bd_cells dac_channels]

  connect_bd_net [get_bd_pins sample_and_hold_0/data_out] \
  [get_bd_pins dac_channels/In0] [get_bd_pins dac_channels/In2]

  connect_bd_net [get_bd_pins dac_padding/dout] \
  [get_bd_pins dac_channels/In1] [get_bd_pins dac_channels/In3]
  connect_bd_net [get_bd_pins dac_channels/dout] [get_bd_pins axis_clock_converter_0/s_axis_tdata]
  connect_bd_net [get_bd_pins proc_sys_reset_0/peripheral_aresetn] [get_bd_pins axis_clock_converter_0/s_axis_tvalid]
  # Source runs at 125 MS/s; the 250 MHz DAC sink is permanently ready.

  # Create interface connections
  connect_bd_intf_net -intf_net axis_clock_converter_0_M_AXIS [get_bd_intf_pins axis_clock_converter_0/M_AXIS] [get_bd_intf_pins axis_red_pitaya_dac_0/s_axis]
  connect_bd_intf_net -intf_net processing_system7_0_DDR [get_bd_intf_ports DDR] [get_bd_intf_pins processing_system7_0/DDR]
  connect_bd_intf_net -intf_net processing_system7_0_FIXED_IO [get_bd_intf_ports FIXED_IO] [get_bd_intf_pins processing_system7_0/FIXED_IO]
  connect_bd_intf_net -intf_net processing_system7_0_M_AXI_GP0 [get_bd_intf_pins processing_system7_0/M_AXI_GP0] [get_bd_intf_pins ps7_0_axi_periph/S00_AXI]

  connect_bd_net -net adc_clk_n_i_1 [get_bd_ports adc_clk_n_i] [get_bd_pins clk_wiz_0/clk_in1_n]
  connect_bd_net -net adc_clk_p_i_1 [get_bd_ports adc_clk_p_i] [get_bd_pins clk_wiz_0/clk_in1_p]
  connect_bd_net -net adc_dat_a_i_1 [get_bd_ports adc_dat_a_i] [get_bd_pins axis_red_pitaya_adc_0/adc_dat_a]
  connect_bd_net -net adc_dat_b_i_1 [get_bd_ports adc_dat_b_i] [get_bd_pins axis_red_pitaya_adc_0/adc_dat_b]
  connect_bd_net -net axis_red_pitaya_adc_0_adc_csn [get_bd_pins axis_red_pitaya_adc_0/adc_csn] [get_bd_ports adc_csn_o]
  connect_bd_net -net axis_red_pitaya_dac_0_dac_dat [get_bd_pins axis_red_pitaya_dac_0/dac_dat] [get_bd_ports dac_dat_o]
  connect_bd_net -net axis_red_pitaya_dac_0_dac_clk [get_bd_pins axis_red_pitaya_dac_0/dac_clk] [get_bd_ports dac_clk_o]
  connect_bd_net -net axis_red_pitaya_dac_0_dac_rst [get_bd_pins axis_red_pitaya_dac_0/dac_rst] [get_bd_ports dac_rst_o]
  connect_bd_net -net axis_red_pitaya_dac_0_dac_sel [get_bd_pins axis_red_pitaya_dac_0/dac_sel] [get_bd_ports dac_sel_o]
  connect_bd_net -net axis_red_pitaya_dac_0_dac_wrt [get_bd_pins axis_red_pitaya_dac_0/dac_wrt] [get_bd_ports dac_wrt_o]
  connect_bd_net -net clk_wiz_0_locked [get_bd_pins clk_wiz_0/locked] [get_bd_ports pll_locked_o]
  connect_bd_net -net clk_wiz_0_clk_out1 [get_bd_pins clk_wiz_0/clk_out1] [get_bd_pins processing_system7_0/M_AXI_GP0_ACLK] [get_bd_pins axis_red_pitaya_adc_0/aclk] [get_bd_pins proc_sys_reset_0/slowest_sync_clk] [get_bd_pins axis_clock_converter_0/s_axis_aclk] [get_bd_pins ps7_0_axi_periph/ACLK] [get_bd_pins ps7_0_axi_periph/S00_ACLK]
  connect_bd_net -net clk_wiz_0_clk_out2 [get_bd_pins clk_wiz_0/clk_out2] [get_bd_pins axis_red_pitaya_dac_0/ddr_clk]
  connect_bd_net -net clk_wiz_0_clk_out3 [get_bd_pins clk_wiz_0/clk_out3] [get_bd_pins axis_red_pitaya_dac_0/wrt_clk]
  connect_bd_net -net clk_wiz_0_clk_out4 [get_bd_pins clk_wiz_0/clk_out4] [get_bd_pins axis_red_pitaya_dac_0/aclk] [get_bd_pins proc_sys_reset_1/slowest_sync_clk] [get_bd_pins axis_clock_converter_0/m_axis_aclk]
  connect_bd_net -net clk_wiz_0_locked [get_bd_pins clk_wiz_0/locked] [get_bd_pins axis_red_pitaya_dac_0/locked]
  connect_bd_net -net proc_sys_reset_0_peripheral_aresetn [get_bd_pins proc_sys_reset_0/peripheral_aresetn] [get_bd_pins axis_clock_converter_0/s_axis_aresetn] [get_bd_pins ps7_0_axi_periph/S00_ARESETN] [get_bd_pins ps7_0_axi_periph/ARESETN]
  connect_bd_net -net proc_sys_reset_1_peripheral_aresetn [get_bd_pins proc_sys_reset_1/peripheral_aresetn] [get_bd_pins axis_clock_converter_0/m_axis_aresetn]
  connect_bd_net -net processing_system7_0_FCLK_RESET0_N [get_bd_pins processing_system7_0/FCLK_RESET0_N] [get_bd_pins proc_sys_reset_0/ext_reset_in] [get_bd_pins proc_sys_reset_1/ext_reset_in]

  # Create address segments

assign_bd_address -offset 0x40020000 -range 0x00010000 -target_address_space [get_bd_addr_spaces processing_system7_0/Data] [get_bd_addr_segs servo_gains/S_AXI/Reg] -force
assign_bd_address -offset 0x40030000 -range 0x00010000 -target_address_space [get_bd_addr_spaces processing_system7_0/Data] [get_bd_addr_segs servo_setpoint/S_AXI/Reg] -force

assign_bd_address -offset 0x40040000 -range 0x00010000 -target_address_space [get_bd_addr_spaces processing_system7_0/Data] [get_bd_addr_segs servo_trigger/S_AXI/Reg] -force

assign_bd_address -offset 0x40050000 -range 0x00010000 -target_address_space [get_bd_addr_spaces processing_system7_0/Data] [get_bd_addr_segs servo_gpio/S_AXI/Reg] -force

assign_bd_address -offset 0x40060000 -range 0x00010000 -target_address_space [get_bd_addr_spaces processing_system7_0/Data] [get_bd_addr_segs dac_manual_setpoint/S_AXI/Reg] -force

assign_bd_address -offset 0x40070000 -range 0x00010000 -target_address_space [get_bd_addr_spaces processing_system7_0/Data] [get_bd_addr_segs seq_ctrl/S_AXI/Reg] -force

assign_bd_address -offset 0x40080000 -range 0x00010000 -target_address_space [get_bd_addr_spaces processing_system7_0/Data] [get_bd_addr_segs servo_monitor/S_AXI/Reg] -force

assign_bd_address -offset 0x40090000 -range 0x00010000 -target_address_space [get_bd_addr_spaces processing_system7_0/Data] [get_bd_addr_segs seq_status/S_AXI/Reg] -force

assign_bd_address -offset 0x40100000 -range 0x00008000 -target_address_space [get_bd_addr_spaces processing_system7_0/Data] [get_bd_addr_segs seq_bram_ctrl/S_AXI/Mem0] -force


# The board supplies the ADC oscillator; unused FPGA encode outputs stay low.
create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant:1.1 adc_encode_idle
set_property CONFIG.CONST_VAL {0} [get_bd_cells adc_encode_idle]
connect_bd_net [get_bd_pins adc_encode_idle/dout] [get_bd_ports adc_enc_p_o] [get_bd_ports adc_enc_n_o]

# Synchronize reset release in both clock domains after the PLL locks.
# Vivado propagates active-low polarity from PS FCLK_RESET0_N.
connect_bd_net [get_bd_pins clk_wiz_0/locked] [get_bd_pins proc_sys_reset_0/dcm_locked] [get_bd_pins proc_sys_reset_1/dcm_locked]

validate_bd_design
save_bd_design
set bd_file [get_files */system.bd]
# Synthesize the BD together to avoid lost module-reference OOC checkpoints.
set_property synth_checkpoint_mode None $bd_file
set wrapper_files [make_wrapper -files $bd_file -top]
add_files -norecurse $wrapper_files
set_property top system_wrapper [current_fileset]
update_compile_order -fileset sources_1

# Save a readable reconstruction and connectivity report beside the project.
write_bd_tcl -force [file join $build_dir system_generated.tcl]
set report [open [file join $build_dir connectivity.txt] w]
foreach net [lsort [get_bd_nets]] {
    puts $report "$net: [get_bd_ports -quiet -of_objects $net] [get_bd_pins -quiet -of_objects $net]"
}
close $report
puts "PROJECT_READY: [file join $build_dir sample_and_hold_rtl.xpr]"
