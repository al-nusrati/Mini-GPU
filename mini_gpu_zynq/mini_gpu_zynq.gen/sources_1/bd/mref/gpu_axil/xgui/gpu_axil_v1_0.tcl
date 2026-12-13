# Definitional proc to organize widgets for parameters.
proc init_gui { IPINST } {
  ipgui::add_param $IPINST -name "Component_Name"
  #Adding Page
  set Page_0 [ipgui::add_page $IPINST -name "Page 0"]
  ipgui::add_param $IPINST -name "H" -parent ${Page_0}
  ipgui::add_param $IPINST -name "MAX_TRIS" -parent ${Page_0}
  ipgui::add_param $IPINST -name "W" -parent ${Page_0}


}

proc update_PARAM_VALUE.H { PARAM_VALUE.H } {
	# Procedure called to update H when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.H { PARAM_VALUE.H } {
	# Procedure called to validate H
	return true
}

proc update_PARAM_VALUE.MAX_TRIS { PARAM_VALUE.MAX_TRIS } {
	# Procedure called to update MAX_TRIS when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.MAX_TRIS { PARAM_VALUE.MAX_TRIS } {
	# Procedure called to validate MAX_TRIS
	return true
}

proc update_PARAM_VALUE.W { PARAM_VALUE.W } {
	# Procedure called to update W when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.W { PARAM_VALUE.W } {
	# Procedure called to validate W
	return true
}


proc update_MODELPARAM_VALUE.W { MODELPARAM_VALUE.W PARAM_VALUE.W } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.W}] ${MODELPARAM_VALUE.W}
}

proc update_MODELPARAM_VALUE.H { MODELPARAM_VALUE.H PARAM_VALUE.H } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.H}] ${MODELPARAM_VALUE.H}
}

proc update_MODELPARAM_VALUE.MAX_TRIS { MODELPARAM_VALUE.MAX_TRIS PARAM_VALUE.MAX_TRIS } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.MAX_TRIS}] ${MODELPARAM_VALUE.MAX_TRIS}
}

