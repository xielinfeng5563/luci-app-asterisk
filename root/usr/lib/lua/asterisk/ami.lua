-- Asterisk Manager Interface (AMI) client, LuaSocket based
local util = require("asterisk.util")
local M = {}

local socket_ok, socket = pcall(require, "socket")
M.__index = M

function M.available()
	return socket_ok
end

function M.new(host, port, timeout)
	if not socket_ok then
		return nil, "luasocket is not installed (opkg install luasocket)"
	end
	local sock, err = socket.tcp()
	if not sock then
		return nil, err
	end
	sock:settimeout(timeout or 3)
	local ok, cerr = sock:connect(host or "127.0.0.1", tonumber(port) or 5038)
	if not ok then
		sock:close()
		return nil, "AMI connect failed: " .. tostring(cerr)
	end
	sock:setoption("tcp-nodelay", true)
	return setmetatable({
		sock = sock,
		seq = 0,
		timeout = timeout or 3,
		logged_in = false
	}, M)
end

function M:close()
	if self.sock then
		self.sock:close()
		self.sock = nil
	end
	self.logged_in = false
end

-- Read one AMI message (key: value lines terminated by an empty line)
function M:read_message()
	local lines = {}
	while true do
		local line, err = self.sock:receive("*l")
		if not line then
			return nil, err
		end
		if line == "" then
			if #lines == 0 then
				-- ignore leading blank lines
			else
				break
			end
		else
			lines[#lines + 1] = line
		end
	end
	local msg = {}
	for _, line in ipairs(lines) do
		local k, v = line:match("^([^:]+):%s*(.*)$")
		if k then
			msg[k:lower()] = v
		end
	end
	return msg
end

-- Send an AMI action and collect its response plus all events carrying ActionID
function M:action(fields)
	self.seq = self.seq + 1
	local action_id = "LUCI" .. tostring(os.time()) .. tostring(self.seq)
	local lines = {}
	for k, v in pairs(fields) do
		lines[#lines + 1] = tostring(k) .. ": " .. util.conf_value(v)
	end
	lines[#lines + 1] = "ActionID: " .. action_id
	local ok, err = self.sock:send(table.concat(lines, "\r\n") .. "\r\n\r\n")
	if not ok then
		return nil, "AMI send failed: " .. tostring(err)
	end
	local events, responses = {}, {}
	local waiting_list = false
	while true do
		local msg, rerr = self:read_message()
		if not msg then
			return nil, "AMI read failed: " .. tostring(rerr)
		end
		local matches = (msg.actionid == action_id)
		local list_state = tostring(msg.eventlist or ""):lower()
		if msg.event then
			if matches or waiting_list then
				events[#events + 1] = msg
			end
			if list_state == "complete" then
				break
			end
		elseif msg.response then
			if matches then
				responses[#responses + 1] = msg
			end
			if list_state == "start" then
				-- Asterisk 16+ streams events after the initial Response
				waiting_list = true
			elseif waiting_list and list_state == "complete" then
				break
			elseif not waiting_list then
				break
			end
		end
	end
	return { response = responses[1] or {}, events = events }
end

function M:login(username, secret)
	local res, err = self:action({
		Action = "Login",
		Username = username or "luci",
		Secret = secret or ""
	})
	if not res then
		return nil, err
	end
	if res.response.response ~= "Success" then
		return nil, "AMI login failed: " .. tostring(res.response.message or "unauthorized")
	end
	self.logged_in = true
	return true
end

-- Run fn(cli) inside a short-lived AMI session
function M.with_ami(cfg, fn)
	local cli, err = M.new(cfg.ami_host, cfg.ami_port, cfg.ami_timeout)
	if not cli then
		return nil, err
	end
	local ok, lerr = cli:login(cfg.ami_user, cfg.ami_secret)
	if not ok then
		cli:close()
		return nil, lerr
	end
	local result, rerr = fn(cli)
	cli:close()
	if result == nil then
		return nil, rerr or "AMI action returned no result"
	end
	return result
end

local state_desc = {
	["0"] = "Down",
	["1"] = "Reserved",
	["2"] = "Offhook",
	["3"] = "Dialing",
	["4"] = "Ring",
	["5"] = "Ringing",
	["6"] = "Up"
}

local function local_endpoint(aor)
	return (tostring(aor or ""):gsub("^aor_", ""))
end

-- SIP peer / PJSIP endpoint registration status
function M.get_peers(cli, stack)
	local peers = {}
	if stack == "chan_sip" then
		local res, err = cli:action({ Action = "SIPpeers" })
		if not res then
			return nil, err
		end
		for _, ev in ipairs(res.events) do
			if ev.event == "PeerEntry" and ev.objectname then
				local status = ev.status or "Unknown"
				peers[#peers + 1] = {
					name = ev.objectname,
					status = status,
					online = status:lower() == "ok",
					host = ev.ipaddress or "",
					type = ev.chanobjecttype or "",
					dynamic = util.bool(ev.dynamic),
					protocol = "chan_sip"
				}
			end
		end
		return peers
	end

	local contacts = {}
	local cres, cerr = cli:action({ Action = "PJSIPShowContacts" })
	if not cres then
		return nil, cerr
	end
	-- "No Contacts found" is a normal Response: Error with an empty event list
	-- Asterisk 20 emits ContactList events with ObjectName "<aor>;@<hash>",
	-- Endpoint "<aor>", Uri "<contact>" and Status "NonQualified"/"Qualified".
	for _, ev in ipairs(cres.events) do
		if ev.event == "ContactList" or ev.event == "ContactDetail" then
			local aor = ev.endpoint
			if not aor or aor == "" then
				aor = tostring(ev.objectname or ""):match("^([^;]+)")
			end
			aor = local_endpoint(aor)
			if aor and aor ~= "" then
				contacts[aor] = {
					status = ev.status or "NonQualified",
					contact = ev.uri or ev.contact or ""
				}
			end
		end
	end

	local eres, eerr = cli:action({ Action = "PJSIPShowEndpoints" })
	if not eres then
		return nil, eerr
	end
	for _, ev in ipairs(eres.events) do
		if ev.event == "EndpointList" and ev.objectname then
			local c = contacts[ev.objectname] or {}
			local online = (c.contact ~= nil and c.contact ~= "")
			peers[#peers + 1] = {
				name = ev.objectname,
				status = online and "Registered" or "Unavailable",
				online = online,
				host = c.contact or "",
				contact = c.contact or "",
				protocol = "pjsip"
			}
		end
	end
	return peers
end

-- Live channels + peer registration status
function M.get_status(cfg)
	return M.with_ami(cfg, function(cli)
		local st, err = cli:action({ Action = "Status" })
		if not st then
			return nil, err
		end
		local channels = {}
		for _, ev in ipairs(st.events) do
			if ev.event == "Status" and ev.channel then
				local desc = ev.channelstatedesc
				if not desc or desc == "" then
					desc = state_desc[tostring(ev.channelstate)] or (ev.state or "Unknown")
				end
				channels[#channels + 1] = {
					channel = ev.channel,
					uniqueid = ev.uniqueid or "",
					callerid_num = ev.calleridnum or "",
					callerid_name = ev.calleridname or "",
					state = desc,
					state_code = tonumber(ev.channelstate) or 0,
					extension = ev.extension or "",
					context = ev.context or "",
					duration = tonumber(ev.duration) or 0,
					accountcode = ev.accountcode or "",
					bridged = ev.bridgeid ~= nil and ev.bridgeid ~= ""
				}
			end
		end
		local peers, perr = M.get_peers(cli, cfg.sip_stack)
		if not peers then
			peers = {}
			util.log("peer query: " .. tostring(perr))
		end
		return { channels = channels, peers = peers }
	end)
end

function M.hangup(cfg, channel)
	if not channel or channel == "" then
		return nil, "missing channel"
	end
	return M.with_ami(cfg, function(cli)
		return cli:action({ Action = "Hangup", Channel = channel })
	end)
end

function M.transfer(cfg, channel, extension, context)
	if not channel or channel == "" or not extension or extension == "" then
		return nil, "missing channel or destination"
	end
	return M.with_ami(cfg, function(cli)
		return cli:action({
			Action = "Transfer",
			Channel = channel,
			Extension = extension,
			Context = context or cfg.context_internal,
			Priority = "1"
		})
	end)
end

function M.originate(cfg, source, destination, context)
	if not source or source == "" or not destination or destination == "" then
		return nil, "missing source or destination"
	end
	local prefix = (cfg.sip_stack == "chan_sip") and "SIP/" or "PJSIP/"
	local src_channel = prefix .. source
	return M.with_ami(cfg, function(cli)
		return cli:action({
			Action = "Originate",
			Channel = src_channel,
			Context = context or cfg.context_internal,
			Exten = destination,
			Priority = "1",
			Callerid = source,
			Async = "true",
			Timeout = "30000"
		})
	end)
end

function M.command(cfg, command)
	return M.with_ami(cfg, function(cli)
		return cli:action({ Action = "Command", Command = command })
	end)
end

function M.reload(cfg, target)
	-- OpenWrt's stripped Asterisk build does not register "pjsip reload";
	-- reloading res_pjsip.so is the portable way to re-read pjsip.conf.
	local sip_cmd = (cfg.sip_stack == "chan_sip")
		and "module reload chan_sip.so"
		or "module reload res_pjsip.so"
	local cmds
	if target == "dialplan" then
		cmds = { "dialplan reload" }
	elseif target == "sip" then
		cmds = { sip_cmd }
	elseif target == "core" then
		cmds = { "core reload" }
	else
		cmds = { "dialplan reload", sip_cmd }
	end
	return M.with_ami(cfg, function(cli)
		for _, cmd in ipairs(cmds) do
			local res, err = cli:action({ Action = "Command", Command = cmd })
			if not res then
				return nil, err
			end
			if res.response.response ~= "Success" then
				return nil, tostring(res.response.message or "reload failed") .. " (" .. cmd .. ")"
			end
		end
		return { reloaded = cmds }
	end)
end

return M
