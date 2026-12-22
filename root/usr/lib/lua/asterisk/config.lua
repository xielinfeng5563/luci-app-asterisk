-- UCI data model and Asterisk configuration file generator
local util = require("asterisk.util")
local ami = require("asterisk.ami")
local uci = require("luci.model.uci").cursor()
local M = {}

local CONFIG = "asterisk_ui"
local B_BEGIN = "; ==== BEGIN luci-app-asterisk managed block ===="
local B_END = "; ==== END luci-app-asterisk managed block ===="
local M_BEGIN = "; ==== BEGIN luci-app-asterisk manager account ===="
local M_END = "; ==== END luci-app-asterisk manager account ===="

local FIELDS = {
	extension = {
		"enabled", "number", "secret", "display_name", "context",
		"codecs", "max_contacts", "dtmf_mode"
	},
	trunk = {
		"enabled", "name", "host", "port", "username", "secret",
		"from_user", "from_domain", "codecs", "register", "expiration",
		"qualify", "context", "protocol", "register_host", "auth_user",
		"insecure", "dtmf_mode", "trustrpid", "sendrpid", "canreinvite",
		"yvhu", "extra_options"
	},
	route = {
		"enabled", "name", "direction", "pattern", "trunk", "target",
		"priority", "description", "prefix", "strip"
	},
	ims = {
		"enabled", "context", "bindport", "bindaddr", "udpbindaddr",
		"transport", "allowguest", "nat", "minexpiry", "maxexpiry",
		"registertimeout", "usereqphone", "useragent", "realm",
		"srvlookup", "dtmfmode", "tcpenable", "tcpbindaddr",
		"allowoverlap", "localnet", "register_line", "auth_section",
		"general_extra"
	}
}

local IMS_DEFAULTS = {
	enabled = "0", context = "default", bindport = "5060",
	bindaddr = "0.0.0.0", udpbindaddr = "0.0.0.0", transport = "udp",
	allowguest = "yes", nat = "no", minexpiry = "1800", maxexpiry = "3600",
	registertimeout = "30", usereqphone = "yes",
	useragent = "HUAWEI-EchoLife HS8145V5", realm = "gd.ctcims.cn",
	srvlookup = "yes", dtmfmode = "rfc2833", tcpenable = "no",
	tcpbindaddr = "0.0.0.0", allowoverlap = "dtmf",
	localnet = "192.168.1.0/255.255.255.0",
	register_line = "", auth_section = "", general_extra = ""
}

function M.get_general()
	local g = uci:get_all(CONFIG, "general") or {}
	return {
		enabled = g.enabled ~= "0",
		sip_stack = g.sip_stack == "chan_sip" and "chan_sip" or "pjsip",
		config_dir = g.config_dir or "/etc/asterisk",
		cdr_csv = g.cdr_csv or "/var/log/asterisk/cdr-csv/Master.csv",
		ami_host = g.ami_host or "127.0.0.1",
		ami_port = tonumber(g.ami_port) or 5038,
		ami_user = g.ami_user or "luci",
		ami_secret = g.ami_secret or "",
		ami_timeout = tonumber(g.ami_timeout) or 3,
		context_internal = g.context_internal or "luci-internal",
		context_trunk = g.context_trunk or "luci-trunk",
		dial_timeout = tonumber(g.dial_timeout) or 30,
		auto_reload = g.auto_reload ~= "0"
	}
end

function M.get_ims()
	local raw = uci:get_all(CONFIG, "ims") or {}
	local out = {}
	for k, v in pairs(IMS_DEFAULTS) do
		out[k] = raw[k] ~= nil and tostring(raw[k]) or v
	end
	return out
end

function M.list(kind)
	local out = {}
	uci:foreach(CONFIG, kind, function(s)
		local item = { id = s[".name"] }
		for k, v in pairs(s) do
			if not k:match("^%.") then
				item[k] = v
			end
		end
		out[#out + 1] = item
	end)
	return out
end

function M.validate(kind, data)
	if kind == "extension" then
		local num = tostring(data.number or "")
		if num == "" or not num:match("^[0-9*#_Xx.%-]+$") then
			return nil, "invalid extension number"
		end
		if tostring(data.secret or "") == "" then
			return nil, "extension secret is required"
		end
	elseif kind == "trunk" then
		local name = tostring(data.name or "")
		if name == "" or not name:match("^[A-Za-z0-9_-]+$") then
			return nil, "invalid trunk name (letters, digits, _ and - only)"
		end
		local host = tostring(data.host or ""):gsub("^sip:", "")
		if host == "" or not host:match("^[A-Za-z0-9_.:%-]+$") then
			return nil, "invalid trunk host"
		end
		if data.port and not tostring(data.port):match("^[0-9]+$") then
			return nil, "invalid trunk port"
		end
		if data.expiration and not tostring(data.expiration):match("^[0-9]+$") then
			return nil, "invalid registration expiration"
		end
	elseif kind == "ims" then
		for _, k in ipairs({ "bindport", "minexpiry", "maxexpiry", "registertimeout" }) do
			if data[k] and data[k] ~= "" and not tostring(data[k]):match("^[0-9]+$") then
				return nil, "invalid numeric value for " .. k
			end
		end
	elseif kind == "route" then
		local pat = tostring(data.pattern or "")
		if pat == "" or not pat:match("^[0-9*#_XxZzNn.%-]+$") then
			return nil, "invalid dial pattern"
		end
		local dir = tostring(data.direction or "outbound")
		if dir ~= "outbound" and dir ~= "inbound" and dir ~= "internal" then
			return nil, "invalid route direction"
		end
		if data.strip and not tostring(data.strip):match("^[0-9]?$") then
			return nil, "strip must be a single digit"
		end
	end
	return true
end

function M.save(kind, data)
	local fields = FIELDS[kind]
	if not fields then
		return nil, "unknown object type"
	end
	local ok, err = M.validate(kind, data)
	if not ok then
		return nil, err
	end
	local id = tostring(data.id or "")
	if id ~= "" then
		local cur = uci:get_all(CONFIG, id)
		if not cur or cur[".type"] ~= kind then
			return nil, "section not found"
		end
	else
		id = uci:add(CONFIG, kind)
	end
	for _, field in ipairs(fields) do
		if data[field] ~= nil then
			uci:set(CONFIG, id, field, tostring(data[field]))
		end
	end
	uci:commit(CONFIG)
	return id
end

function M.save_ims(data)
	local ok, err = M.validate("ims", data)
	if not ok then
		return nil, err
	end
	if not uci:get(CONFIG, "ims") then
		uci:section(CONFIG, "ims", "ims", {})
	end
	for _, field in ipairs(FIELDS.ims) do
		if data[field] ~= nil then
			uci:set(CONFIG, "ims", field, tostring(data[field]))
		end
	end
	uci:commit(CONFIG)
	return true
end

function M.delete(kind, id)
	if not FIELDS[kind] then
		return nil, "unknown object type"
	end
	local cur = uci:get_all(CONFIG, id)
	if not cur or cur[".type"] ~= kind then
		return nil, "section not found"
	end
	uci:delete(CONFIG, id)
	uci:commit(CONFIG)
	return true
end

local function sorted_routes(routes, directions)
	local list = {}
	local wanted = {}
	for _, d in ipairs(directions) do
		wanted[d] = true
	end
	for _, r in ipairs(routes) do
		if util.bool(r.enabled) and wanted[r.direction or "outbound"] then
			list[#list + 1] = r
		end
	end
	table.sort(list, function(a, b)
		return (tonumber(a.priority) or 100) < (tonumber(b.priority) or 100)
	end)
	return list
end

local function endpoint_dial(stack, name)
	return (stack == "chan_sip" and "SIP/" or "PJSIP/") .. name
end

local function trunk_dial(tr, gen, number)
	local protocol = (tr.protocol and tr.protocol ~= "") and tr.protocol or gen.sip_stack
	local name = util.conf_section(tr.name)
	if protocol == "chan_sip" then
		return "SIP/" .. name .. "/" .. number
	end
	return "PJSIP/" .. number .. "@" .. name
end

local function cv(v)
	return util.conf_value(tostring(v or ""))
end

-- Convert dotted subnet mask (192.168.1.0/255.255.255.0) to CIDR (/24)
local function local_net_cidr(v)
	local addr, mask = tostring(v or ""):match("^([0-9.]+)/([0-9.]+)$")
	if not addr then return tostring(v or "") end
	local bits = 0
	for octet in mask:gmatch("%d+") do
		local n = tonumber(octet) or 0
		while n > 0 do
			bits = bits + (n % 2)
			n = math.floor(n / 2)
		end
	end
	return addr .. "/" .. tostring(bits)
end

-- chan_sip dtmfmode -> PJSIP dtmf_mode
local function pjsip_dtmf(v)
	v = tostring(v or ""):lower()
	if v == "rfc2833" or v == "rfc4733" then return "rfc4733" end
	if v == "inband" or v == "info" or v == "auto" then return v end
	return "rfc4733"
end

local function ims_on(ims)
	return ims and ims.enabled ~= "0"
end

-- Parse chan_sip register line:
--   [register =>] user[:secret[:auth_user]]@host[:port]
-- Supports IMS style: +86xxx@realm:secret:+86xxx@realm@outbound:5060
local function parse_register_line(line)
	local s = tostring(line or ""):gsub("^%s*register%s*=>?%s*", ""):gsub("%s+", "")
	local userpart, hostpart = s:match("^(.*)@([^@]+)$")
	if not userpart or not hostpart then return nil end
	local host, port = hostpart:match("^(.+):([0-9]+)$")
	if not host then host, port = hostpart, "5060" end
	local user, secret, auth_user = userpart:match("^([^:]+):([^:]*):(.+)$")
	if not user then
		user, secret = userpart:match("^([^:]+):(.+)$")
		if not user then user, secret = userpart, "" end
	end
	return { user = user, secret = secret, auth_user = auth_user or user, host = host, port = port }
end

function M.build_pjsip_conf(gen, extensions, trunks, ims)
	ims = ims or M.get_ims()
	local out = {}
	local function add(s) out[#out + 1] = s end
	local active = ims_on(ims)
	local bind_addr = (active and ims.udpbindaddr ~= "") and ims.udpbindaddr or "0.0.0.0"
	local bind_port = (active and ims.bindport ~= "") and ims.bindport or "5060"
	local net = (active and ims.localnet ~= "") and local_net_cidr(ims.localnet) or nil
	local overlap = active and ims.allowoverlap ~= "" and ims.allowoverlap ~= "no"

	add("; Generated by luci-app-asterisk - edits inside this block will be overwritten")
	if active then
		add("")
		add("[global]")
		if ims.realm ~= "" then add("default_realm = " .. cv(ims.realm)) end
		if ims.useragent ~= "" then add("user_agent = " .. cv(ims.useragent)) end
		if ims.registertimeout ~= "" then add("keep_alive_interval = " .. cv(ims.registertimeout)) end
	end
	add("")
	add("[luci-transport-udp]")
	add("type = transport")
	add("protocol = " .. ((active and ims.transport == "tcp") and "tcp" or "udp"))
	add("bind = " .. cv(bind_addr) .. ":" .. cv(bind_port))
	if net then add("local_net = " .. cv(net)) end
	if active and ims.tcpenable == "yes" then
		add("")
		add("[luci-transport-tcp]")
		add("type = transport")
		add("protocol = tcp")
		add("bind = " .. cv(ims.tcpbindaddr ~= "" and ims.tcpbindaddr or "0.0.0.0") .. ":" .. cv(bind_port))
		if net then add("local_net = " .. cv(net)) end
	end
	for _, ext in ipairs(extensions) do
		if util.bool(ext.enabled) and ext.number then
			local num = util.conf_section(ext.number)
			local auth = "auth_" .. num
			-- PJSIP registrar looks up the AOR by the REGISTER To username,
			-- so the AOR object name must equal the extension number.
			local aor = num
			add("")
			add("[" .. num .. "]")
			add("type = endpoint")
			add("context = " .. util.conf_value(ext.context or gen.context_internal))
			add("transport = luci-transport-udp")
			add("disallow = all")
			add("allow = " .. util.codecs(ext.codecs))
			add("allow = h264,h263")
			add("auth = " .. auth)
			add("aors = " .. aor)
			add("direct_media = no")
			add("rtp_symmetric = yes")
			add("rewrite_contact = yes")
			add("timers_min_se = 90")
			add("timers_sess_expires = 1800")
			add("dtmf_mode = " .. pjsip_dtmf((ext.dtmf_mode and ext.dtmf_mode ~= "")
				and ext.dtmf_mode or (active and ims.dtmfmode or "rfc2833")))
			if overlap then add("allow_overlap = yes") end
			if ext.display_name and ext.display_name ~= "" then
				add("callerid = " .. util.conf_value(ext.display_name) .. " <" .. num .. ">")
			end
			add("")
			add("[" .. auth .. "]")
			add("type = auth")
			add("auth_type = userpass")
			add("username = " .. num)
			add("password = " .. util.conf_value(ext.secret or num))
			add("")
			add("[" .. aor .. "]")
			add("type = aor")
			add("max_contacts = " .. tostring(math.max(1, tonumber(ext.max_contacts) or 2)))
			add("qualify_frequency = 30")
			add("qualify_timeout = 3")
		end
	end
	for _, tr in ipairs(trunks) do
		if util.bool(tr.enabled) and tr.name then
			local name = util.conf_section(tr.name)
			local host = util.conf_value(tr.host or ""):gsub("^sip:", "")
			local port = tonumber(tr.port) or 5060
			local user = util.conf_value(tr.username or "")
			local secret = util.conf_value(tr.secret or "")
			local auth = "auth_" .. name
			local aor = "aor_" .. name
			local parsed = (active and ims.register_line ~= "" and util.bool(tr.register))
				and parse_register_line(ims.register_line) or nil
			if parsed then
				user = parsed.user
				secret = parsed.secret
				host = parsed.host
				port = tonumber(parsed.port) or port
			end
			local has_auth = (user ~= "" and secret ~= "")
			add("")
			add("[" .. name .. "]")
			add("type = endpoint")
			add("context = " .. util.conf_value(tr.context or gen.context_trunk))
			add("transport = luci-transport-udp")
			add("disallow = all")
			add("allow = " .. util.codecs(tr.codecs))
			add("allow = h264,h263")
			if tr.from_user and tr.from_user ~= "" then
				add("from_user = " .. util.conf_value(tr.from_user))
			end
			if tr.from_domain and tr.from_domain ~= "" then
				add("from_domain = " .. util.conf_value(tr.from_domain))
			end
			if has_auth then
				add("auth = " .. auth)
				add("outbound_auth = " .. auth)
			end
			add("aors = " .. aor)
			add("direct_media = " .. (tr.canreinvite == "yes" and "yes" or "no"))
			add("dtmf_mode = " .. pjsip_dtmf((tr.dtmf_mode and tr.dtmf_mode ~= "")
				and tr.dtmf_mode or (active and ims.dtmfmode or "rfc2833")))
			if overlap then add("allow_overlap = yes") end
			if tr.sendrpid and tr.sendrpid ~= "" then
				add("send_rpid = " .. (tr.sendrpid == "yes" and "yes" or "no"))
			end
			if util.bool(tr.qualify) then
				add("qualify_frequency = 60")
			end
			if has_auth then
				add("")
				add("[" .. auth .. "]")
				add("type = auth")
				add("auth_type = userpass")
				add("username = " .. user)
				add("password = " .. secret)
			end
			add("")
			add("[" .. aor .. "]")
			add("type = aor")
			add("max_contacts = 1")
			if active and ims.minexpiry ~= "" and tonumber(ims.minexpiry) then
				add("default_expiration = " .. cv(ims.minexpiry))
			end
			if util.bool(tr.register) then
				add("remove_existing = yes")
			elseif host ~= "" then
				local contact = "sip:" .. host
				if port ~= 5060 and not contact:match(":[0-9]+$") then
					contact = contact .. ":" .. tostring(port)
				end
				add("contact = " .. contact)
			end
			if host ~= "" then
				add("")
				add("[identify_" .. name .. "]")
				add("type = identify")
				add("endpoint = " .. name)
				add("match = " .. host)
			end
			if util.bool(tr.register) and host ~= "" then
				local reg_host = (tr.register_host and tr.register_host ~= "")
					and util.conf_value(tr.register_host):gsub("^sip:", "") or host
				local domain = (tr.from_domain and tr.from_domain ~= "") and tr.from_domain
					or ((active and ims.realm ~= "") and ims.realm or reg_host)
				local client_user = (tr.auth_user and tr.auth_user ~= "") and tr.auth_user or user
				local server_uri = "sip:" .. cv(reg_host)
				if port ~= 5060 and not server_uri:match(":[0-9]+$") then
					server_uri = server_uri .. ":" .. tostring(port)
				end
				local client_uri = "sip:" .. cv(client_user) ..
					(client_user:find("@", 1, true) and "" or ("@" .. cv(domain)))
				if active and ims.usereqphone == "yes" and client_user:match("^%+?[0-9]") then
					client_uri = client_uri .. ";user=phone"
				end
				add("")
				add("[reg_" .. name .. "]")
				add("type = registration")
				if has_auth then
					add("outbound_auth = " .. auth)
				end
				add("server_uri = " .. server_uri)
				add("client_uri = " .. client_uri)
				add("expiration = " .. tostring(tonumber(tr.expiration)
					or (active and tonumber(ims.minexpiry)) or 3600))
				add("fatal_retry_interval = " .. tostring((active and tonumber(ims.registertimeout)) or 30))
			end
		end
	end
	return table.concat(out, "\n") .. "\n"
end

function M.build_sip_conf(gen, extensions, trunks, ims)
	ims = ims or M.get_ims()
	local out = {}
	local function add(s) out[#out + 1] = s end
	local active = ims_on(ims)
	local nat = (active and ims.nat ~= "") and ims.nat or "force_rport,comedia"

	add("; Generated by luci-app-asterisk - edits inside this block will be overwritten")
	add("")
	add("[general]")
	if active then
		local gkeys = {
			"context", "bindport", "bindaddr", "allowguest", "nat",
			"minexpiry", "maxexpiry", "registertimeout", "usereqphone",
			"useragent", "realm", "srvlookup", "udpbindaddr", "transport",
			"dtmfmode", "tcpenable", "tcpbindaddr", "allowoverlap", "localnet"
		}
		for _, k in ipairs(gkeys) do
			if ims[k] ~= nil and ims[k] ~= "" then
				add(k .. " = " .. cv(ims[k]))
			end
		end
		if ims.general_extra and ims.general_extra ~= "" then
			for line in tostring(ims.general_extra):gmatch("([^\n]+)") do
				add(line)
			end
		end
	else
		add("context = " .. util.conf_value(gen.context_internal))
		add("bindport = 5060")
		add("udpbindaddr = 0.0.0.0")
		add("nat = force_rport,comedia")
		add("allowguest = no")
		add("srvlookup = yes")
	end

	if active and ims.register_line and ims.register_line ~= "" then
		add("register => " .. tostring(ims.register_line):gsub("^%s*register%s*=>?%s*", ""))
	else
		for _, tr in ipairs(trunks) do
			if util.bool(tr.enabled) and util.bool(tr.register) then
				local host = (tr.register_host and tr.register_host ~= "")
					and cv(tr.register_host):gsub("^sip:", "")
					or cv(tr.host or ""):gsub("^sip:", "")
				local user = cv(tr.username or "")
				local secret = cv(tr.secret or "")
				local auth_user = cv(tr.auth_user or "")
				local port = tonumber(tr.port) or 5060
				if host ~= "" and user ~= "" then
					local reg = "register => " .. user
					if secret ~= "" then reg = reg .. ":" .. secret end
					if auth_user ~= "" and auth_user ~= user then reg = reg .. ":" .. auth_user end
					reg = reg .. "@" .. host
					if port ~= 5060 then reg = reg .. ":" .. tostring(port) end
					add(reg)
				end
			end
		end
	end

	if active then
		add("")
		add("[authentication]")
		if ims.auth_section and ims.auth_section ~= "" then
			for line in tostring(ims.auth_section):gmatch("([^\n]+)") do
				add(line)
			end
		end
	end

	for _, ext in ipairs(extensions) do
		if util.bool(ext.enabled) and ext.number then
			local num = util.conf_section(ext.number)
			add("")
			add("[" .. num .. "]")
			add("type = friend")
			add("host = dynamic")
			add("secret = " .. util.conf_value(ext.secret or num))
			add("context = " .. util.conf_value(ext.context or gen.context_internal))
			add("disallow = all")
			add("allow = " .. util.codecs(ext.codecs))
			add("allow = h264,h263")
			add("dtmfmode = " .. util.conf_value((ext.dtmf_mode and ext.dtmf_mode ~= "")
				and ext.dtmf_mode or (active and ims.dtmfmode or "rfc4733")))
			add("nat = " .. nat)
			add("qualify = yes")
			if ext.display_name and ext.display_name ~= "" then
				add("callerid = " .. util.conf_value(ext.display_name) .. " <" .. num .. ">")
			end
		end
	end
	for _, tr in ipairs(trunks) do
		if util.bool(tr.enabled) and tr.name then
			local name = util.conf_section(tr.name)
			local host = util.conf_value(tr.host or ""):gsub("^sip:", "")
			add("")
			add("[" .. name .. "]")
			add("type = peer")
			add("host = " .. host)
			add("port = " .. tostring(tonumber(tr.port) or 5060))
			if tr.username and tr.username ~= "" then
				add("username = " .. util.conf_value(tr.username))
			end
			if tr.secret and tr.secret ~= "" then
				add("secret = " .. util.conf_value(tr.secret))
			end
			add("context = " .. util.conf_value(tr.context or gen.context_trunk))
			add("disallow = all")
			add("allow = " .. util.codecs(tr.codecs))
			add("allow = h264,h263")
			add("insecure = " .. ((tr.insecure and tr.insecure ~= "") and cv(tr.insecure) or "invite"))
			add("nat = " .. nat)
			add("dtmfmode = " .. ((tr.dtmf_mode and tr.dtmf_mode ~= "") and cv(tr.dtmf_mode)
				or (active and ims.dtmfmode and cv(ims.dtmfmode) or "rfc2833")))
			if tr.canreinvite and tr.canreinvite ~= "" then
				add("canreinvite = " .. cv(tr.canreinvite))
			end
			if tr.trustrpid and tr.trustrpid ~= "" then
				add("trustrpid = " .. cv(tr.trustrpid))
			end
			if tr.sendrpid and tr.sendrpid ~= "" then
				add("sendrpid = " .. cv(tr.sendrpid))
			end
			if tr.yvhu and tr.yvhu ~= "" then
				add("yvhu = " .. cv(tr.yvhu))
			end
			if util.bool(tr.qualify) then
				add("qualify = yes")
			end
			if tr.from_user and tr.from_user ~= "" then
				add("fromuser = " .. util.conf_value(tr.from_user))
			end
			if tr.from_domain and tr.from_domain ~= "" then
				add("fromdomain = " .. util.conf_value(tr.from_domain))
			end
			if tr.extra_options and tr.extra_options ~= "" then
				for line in tostring(tr.extra_options):gmatch("([^\n]+)") do
					add(line)
				end
			end
		end
	end
	return table.concat(out, "\n") .. "\n"
end

function M.build_extensions_conf(gen, extensions, trunks, routes)
	local out = {}
	local function add(s) out[#out + 1] = s end
	local stack = gen.sip_stack
	local trunk_by_id = {}
	for _, tr in ipairs(trunks) do
		trunk_by_id[tr.id] = tr
	end

	add("; Generated by luci-app-asterisk - edits inside this block will be overwritten")
	add("")
	add("[" .. util.conf_value(gen.context_internal) .. "]")
	-- Exact extension-to-extension routes (most specific match wins in Asterisk)
	for _, ext in ipairs(extensions) do
		if util.bool(ext.enabled) and ext.number then
			local num = util.conf_section(ext.number)
			add("exten => " .. num .. ",1,NoOp(Local extension " .. num .. ")")
			add("\tsame => n,Dial(" .. endpoint_dial(stack, num) .. "," .. tostring(gen.dial_timeout) .. ")")
			add("\tsame => n,Hangup()")
		end
	end
	-- Outbound and custom internal routes
	local seen = {}
	for _, r in ipairs(sorted_routes(routes, { "outbound", "internal" })) do
		local pat = tostring(r.pattern)
		if not seen[pat] then
			seen[pat] = true
			local prep = {}
			local strip = tonumber(r.strip) or 0
			if strip > 0 then
				prep[#prep + 1] = "\tsame => n,Set(LUCI_DIALNUM=${EXTEN:" .. strip .. "})"
			end
			local num_expr = (strip > 0) and "${LUCI_DIALNUM}" or "${EXTEN}"
			if r.prefix and r.prefix ~= "" then
				num_expr = util.conf_value(r.prefix) .. num_expr
			end
			local dest
			if r.direction == "internal" then
				local parts = {}
				for token in tostring(r.target or ""):gmatch("[^,;%s]+") do
					parts[#parts + 1] = endpoint_dial(stack, util.conf_section(token))
				end
				dest = table.concat(parts, "&")
			else
				local tr = trunk_by_id[tostring(r.trunk or "")]
				if tr and util.bool(tr.enabled) then
					dest = trunk_dial(tr, gen, num_expr)
				end
			end
			if dest and dest ~= "" then
				add("")
				add("exten => " .. pat .. ",1,NoOp(Route " .. util.conf_value(r.name or r.id) .. ")")
				for _, line in ipairs(prep) do
					add(line)
				end
				add("\tsame => n,Dial(" .. dest .. "," .. tostring(gen.dial_timeout) .. ")")
				add("\tsame => n,Hangup()")
			end
		end
	end

	-- Record hangup cause via Verbose (func_cdr is not shipped by OpenWrt Asterisk)
	add("")
	add("exten => h,1,Verbose(1, LUCI-CALL-END ch=${CHANNEL}|cause=${HANGUPCAUSE}|dst=${DIALEDPEERNUMBER}|src=${CALLERID(num)})")

	add("")
	add("[" .. util.conf_value(gen.context_trunk) .. "]")
	for _, r in ipairs(sorted_routes(routes, { "inbound" })) do
		local pat = tostring(r.pattern)
		local parts = {}
		for token in tostring(r.target or ""):gmatch("[^,;%s]+") do
			if token:match("^(PJSIP|SIP)/") then
				parts[#parts + 1] = util.conf_value(token)
			else
				parts[#parts + 1] = endpoint_dial(stack, util.conf_section(token))
			end
		end
		if #parts > 0 then
			add("exten => " .. pat .. ",1,NoOp(Inbound " .. util.conf_value(r.name or r.id) .. ")")
			add("\tsame => n,Dial(" .. table.concat(parts, "&") .. "," .. tostring(gen.dial_timeout) .. ")")
			add("\tsame => n,Hangup()")
		end
	end
	return table.concat(out, "\n") .. "\n"
end

local function replace_block(content, content_body, bmark, emark)
	local b, e = content:find(bmark, 1, true)
	local body = bmark .. "\n" .. content_body .. "\n" .. emark .. "\n"
	if b and e then
		local eb, ee = content:find(emark, e, true)
		if eb then
			return content:sub(1, b - 1) .. body .. content:sub(ee + 1)
		end
	end
	local sep = (content == "" or content:match("\n$")) and "" or "\n"
	return content .. sep .. "\n" .. body
end

local function write_managed(path, body)
	local old = util.read_file(path)
	if old ~= "" and not old:find(B_BEGIN, 1, true) then
		-- Back up once before touching a hand-written config
		local backup = path .. ".luci-bak"
		if not util.file_exists(backup) then
			util.write_file(backup, old)
		end
	end
	local new = replace_block(old, body, B_BEGIN, B_END)
	return util.write_file(path, new)
end

-- Generate all managed Asterisk config files and optionally reload
function M.apply()
	local gen = M.get_general()
	local ims = M.get_ims()
	local extensions = M.list("extension")
	local trunks = M.list("trunk")
	local routes = M.list("route")
	local dir = gen.config_dir

	local targets = {
		{ dir .. "/extensions.conf", M.build_extensions_conf(gen, extensions, trunks, routes) }
	}
	if gen.sip_stack == "chan_sip" then
		targets[#targets + 1] = { dir .. "/sip.conf", M.build_sip_conf(gen, extensions, trunks, ims) }
	else
		targets[#targets + 1] = { dir .. "/pjsip.conf", M.build_pjsip_conf(gen, extensions, trunks, ims) }
	end
	for _, t in ipairs(targets) do
		local ok, err = write_managed(t[1], t[2])
		if not ok then
			return nil, err
		end
	end
	if gen.auto_reload then
		local ok, err = ami.reload(gen, "all")
		if not ok then
			util.log("reload via AMI failed: " .. tostring(err))
			return true, "Configuration written, but AMI reload failed: " .. tostring(err)
		end
	end
	return true, "Configuration written and reloaded"
end

-- Ensure manager.conf has AMI enabled with a local [luci] account
function M.setup_manager_conf()
	local gen = M.get_general()
	if gen.ami_secret == "" then
		local f = io.open("/dev/urandom", "rb")
		local raw = f and f:read(24) or nil
		if f then f:close() end
		if raw then
			local hex = {}
			for i = 1, #raw do
				hex[#hex + 1] = string.format("%02x", raw:byte(i))
			end
			gen.ami_secret = table.concat(hex):sub(1, 24)
			uci:set(CONFIG, "general", "ami_secret", gen.ami_secret)
			uci:commit(CONFIG)
		end
	end
	local path = gen.config_dir .. "/manager.conf"
	local old = util.read_file(path)
	local b, e = old:find(M_BEGIN, 1, true)
	if b and e then
		local eb, ee = old:find(M_END, e, true)
		if eb then
			old = old:sub(1, b - 1) .. old:sub(ee + 1)
		end
	end
	if old == "" then
		old = "[general]\nport = " .. tostring(gen.ami_port) .. "\n"
	end
	local lines = {}
	local in_general = false
	local has_enabled, has_bind, has_port = false, false, false
	for line in (old .. "\n"):gmatch("([^\n]*)\n") do
		local section = line:match("^%s*%[(.+)%]")
		if section then
			if in_general then
				if not has_enabled then lines[#lines + 1] = "enabled = yes" end
				if not has_bind then lines[#lines + 1] = "bindaddr = 127.0.0.1" end
				if not has_port then lines[#lines + 1] = "port = " .. tostring(gen.ami_port) end
			end
			in_general = (section:lower() == "general")
			has_enabled, has_bind, has_port = false, false, false
		elseif in_general then
			local key = line:match("^%s*([%w_-]+)%s*=")
			if key then
				local lk = key:lower()
				if lk == "enabled" then
					line = "enabled = yes"
					has_enabled = true
				elseif lk == "bindaddr" then
					has_bind = true
				elseif lk == "port" then
					line = "port = " .. tostring(gen.ami_port)
					has_port = true
				end
			end
		end
		lines[#lines + 1] = line
	end
	if in_general then
		if not has_enabled then lines[#lines + 1] = "enabled = yes" end
		if not has_bind then lines[#lines + 1] = "bindaddr = 127.0.0.1" end
		if not has_port then lines[#lines + 1] = "port = " .. tostring(gen.ami_port) end
	end
	local base = (table.concat(lines, "\n"):gsub("\n+$", "")) .. "\n"
	local permit = (gen.ami_host == "127.0.0.1" or gen.ami_host == "localhost")
		and "127.0.0.1/255.255.255.255" or "0.0.0.0/0.0.0.0"
	local block = table.concat({
		"[" .. util.conf_section(gen.ami_user) .. "]",
		"secret = " .. util.conf_value(gen.ami_secret),
		"deny = 0.0.0.0/0.0.0.0",
		"permit = " .. permit,
		"read = all",
		"write = all"
	}, "\n")
	local new = replace_block(base, block, M_BEGIN, M_END)
	local ok = util.write_file(path, new)
	if ok then
		pcall(function()
			require("luci.sys").exec("/etc/init.d/asterisk reload >/dev/null 2>&1")
		end)
	end
	return ok, ok and "manager.conf updated" or ("cannot write " .. path)
end

return M
