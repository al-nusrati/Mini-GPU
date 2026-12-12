## =============================================================================
##  constraints/ax7z020.xdc  -  ALINX AX7Z020 (XC7Z020-2CLG400I), HDMI output
##  Pins from the ALINX AX7Z020 user manual, section "HDMI output interface":
##  the HDMI connector is wired straight to BANK34 differential pairs (3.3 V),
##  so TMDS is generated in the FPGA (rtl/tmds_phy.sv).
##  Port names = the external ports of the block design (see ZYNQ_GUIDE.md:
##  rename them to exactly these names after "Make External").
##  Clocks need no constraints here: the Clocking Wizard and the PS add them.
## =============================================================================
set_property -dict {PACKAGE_PIN U13 IOSTANDARD TMDS_33} [get_ports hdmi_clk_p]
set_property -dict {PACKAGE_PIN V13 IOSTANDARD TMDS_33} [get_ports hdmi_clk_n]
set_property -dict {PACKAGE_PIN W14 IOSTANDARD TMDS_33} [get_ports {hdmi_d_p[0]}]
set_property -dict {PACKAGE_PIN Y14 IOSTANDARD TMDS_33} [get_ports {hdmi_d_n[0]}]
set_property -dict {PACKAGE_PIN Y18 IOSTANDARD TMDS_33} [get_ports {hdmi_d_p[1]}]
set_property -dict {PACKAGE_PIN Y19 IOSTANDARD TMDS_33} [get_ports {hdmi_d_n[1]}]
set_property -dict {PACKAGE_PIN Y16 IOSTANDARD TMDS_33} [get_ports {hdmi_d_p[2]}]
set_property -dict {PACKAGE_PIN Y17 IOSTANDARD TMDS_33} [get_ports {hdmi_d_n[2]}]
