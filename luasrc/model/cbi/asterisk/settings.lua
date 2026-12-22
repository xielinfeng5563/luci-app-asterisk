local cfg = require("asterisk.config")

local m = Map("asterisk_ui", "Asterisk PBX Settings",
	"AMI connection and generated configuration settings. Use the IMS / Carrier tab for sip.conf [general] and IMS trunk parameters; " ..
	"install asterisk-chan-sip before selecting the chan_sip stack.")

local s = m:section(NamedSection, "general", "general", "General")

local enabled = s:option(Flag, "enabled", "Enable management")
enabled.default = "1"
enabled.rmempty = false

local stack = s:option(ListValue, "sip_stack", "SIP stack")
stack:value("pjsip", "PJSIP (chan_pjsip, recommended)")
stack:value("chan_sip", "chan_sip (legacy, requires asterisk-chan-sip)")
stack.default = "pjsip"
stack.rmempty = false

local cdir = s:option(Value, "config_dir", "Asterisk config directory")
cdir.default = "/etc/asterisk"
cdir.rmempty = false

local cdr = s:option(Value, "cdr_csv", "CDR CSV file")
cdr.default = "/var/log/asterisk/cdr-csv/Master.csv"
cdr.rmempty = false

local cint = s:option(Value, "context_internal", "Managed internal context")
cint.default = "luci-internal"
cint.rmempty = false

local ctrk = s:option(Value, "context_trunk", "Managed inbound context")
ctrk.default = "luci-trunk"
ctrk.rmempty = false

local timeout = s:option(Value, "dial_timeout", "Dial timeout (seconds)")
timeout.datatype = "uinteger"
timeout.default = "30"
timeout.rmempty = false

local autoreload = s:option(Flag, "auto_reload", "Reload Asterisk after saving")
autoreload.default = "1"
autoreload.rmempty = false

local a = m:section(NamedSection, "general", "general", "AMI Connection")

local ahost = a:option(Value, "ami_host", "AMI host")
ahost.default = "127.0.0.1"
ahost.rmempty = false

local aport = a:option(Value, "ami_port", "AMI port")
aport.datatype = "port"
aport.default = "5038"
aport.rmempty = false

local auser = a:option(Value, "ami_user", "AMI username")
auser.default = "luci"
auser.rmempty = false

local asecret = a:option(Value, "ami_secret", "AMI secret")
asecret.password = true
asecret.rmempty = false

local atimeout = a:option(Value, "ami_timeout", "AMI timeout (seconds)")
atimeout.datatype = "uinteger"
atimeout.default = "3"
atimeout.rmempty = false

local fix = a:option(Button, "_fix_ami", "Repair manager.conf")
fix.inputtitle = "Enable AMI and apply secret"
fix.inputstyle = "apply"
function fix.write()
	local ok, msg = cfg.setup_manager_conf()
	if not ok then
		m.message = "manager.conf update failed: " .. tostring(msg)
	else
		m.message = "manager.conf updated. Restart Asterisk if AMI was previously disabled."
	end
end

return m
