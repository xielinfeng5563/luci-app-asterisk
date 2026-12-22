module("luci.controller.asterisk", package.seeall)

function index()
	if not nixio.fs.access("/etc/config/asterisk_ui") then
		return
	end

	local page = entry({ "admin", "services", "asterisk" }, firstchild(), "Asterisk PBX", 60)
	page.dependent = false

	entry({ "admin", "services", "asterisk", "status" },
		template("asterisk/index"), "Status / Calls", 1)
	entry({ "admin", "services", "asterisk", "extensions" },
		template("asterisk/index"), "Extensions", 2)
	entry({ "admin", "services", "asterisk", "routes" },
		template("asterisk/index"), "Trunks / Dialplan", 3)
	entry({ "admin", "services", "asterisk", "cdr" },
		template("asterisk/index"), "Call Records", 4)
	entry({ "admin", "services", "asterisk", "ims" },
		template("asterisk/index"), "IMS / Carrier", 5)
	entry({ "admin", "services", "asterisk", "settings" },
		cbi("asterisk/settings"), "Settings", 6)

	entry({ "admin", "services", "asterisk", "api" }, call("api_action")).leaf = true
end

local function collect(fields)
	local d = { id = luci.http.formvalue("id") }
	for _, f in ipairs(fields) do
		d[f] = luci.http.formvalue(f)
	end
	return d
end

local function ami_result(res, err)
	if not res then
		return { ok = false, error = tostring(err) }
	end
	local r = res.response or {}
	if r.response ~= "Success" then
		return { ok = false, error = tostring(r.message or r.response or "AMI error") }
	end
	return { ok = true, message = r.message or "OK" }
end

local function apply_or_error(cfg)
	local ok, msg = cfg.apply()
	if not ok then
		return { ok = false, error = tostring(msg), saved = true }
	end
	return { ok = true, message = tostring(msg) }
end

function api_action()
	local op = luci.http.formvalue("op") or ""
	local cfg = require("asterisk.config")
	local util = require("asterisk.util")
	local gen = cfg.get_general()
	-- First-run bootstrap: create a local AMI account if uci-defaults did not run
	if gen.ami_secret == "" then
		if cfg.setup_manager_conf() then
			gen = cfg.get_general()
		end
	end
	local ok_call, result = pcall(function()
		local ami = require("asterisk.ami")
		local cdr = require("asterisk.cdr")

		if op == "status" then
			local st, serr = ami.get_status(gen)
			local stats = cdr.stats(gen.cdr_csv, 7)
			return {
				ok = true,
				ami_available = ami.available(),
				error = serr and tostring(serr) or nil,
				stack = gen.sip_stack,
				channels = st and st.channels or {},
				peers = st and st.peers or {},
				extensions = cfg.list("extension"),
				today_calls = stats.today_calls,
				enabled = gen.enabled,
				server_time = os.date("%Y-%m-%d %H:%M:%S")
			}

		elseif op == "hangup" then
			return ami_result(ami.hangup(gen, luci.http.formvalue("channel")))

		elseif op == "transfer" then
			return ami_result(ami.transfer(gen,
				luci.http.formvalue("channel"),
				luci.http.formvalue("extension"),
				luci.http.formvalue("context")))

		elseif op == "originate" then
			return ami_result(ami.originate(gen,
				luci.http.formvalue("source"),
				luci.http.formvalue("destination"),
				luci.http.formvalue("context")))

		elseif op == "reload" then
			return ami_result(ami.reload(gen, luci.http.formvalue("target") or "all"))

		elseif op == "extensions_list" then
			local st, serr = ami.get_status(gen)
			return {
				ok = true,
				items = cfg.list("extension"),
				peers = st and st.peers or {},
				stack = gen.sip_stack,
				error = serr and tostring(serr) or nil
			}

		elseif op == "extension_save" then
			local id, err = cfg.save("extension", collect({
				"enabled", "number", "secret", "display_name",
				"context", "codecs", "max_contacts", "dtmf_mode"
			}))
			if not id then return { ok = false, error = tostring(err) } end
			local res = apply_or_error(cfg)
			res.id = id
			return res

		elseif op == "extension_delete" then
			local okd, err = cfg.delete("extension", luci.http.formvalue("id"))
			if not okd then return { ok = false, error = tostring(err) } end
			return apply_or_error(cfg)

		elseif op == "trunks_list" then
			return { ok = true, items = cfg.list("trunk"), stack = gen.sip_stack }

		elseif op == "trunk_save" then
			local id, err = cfg.save("trunk", collect({
				"enabled", "name", "host", "port", "username", "secret",
				"from_user", "from_domain", "codecs", "register",
				"expiration", "qualify", "context", "protocol",
				"register_host", "auth_user", "insecure", "dtmf_mode",
				"trustrpid", "sendrpid", "canreinvite", "yvhu", "extra_options"
			}))
			if not id then return { ok = false, error = tostring(err) } end
			local res = apply_or_error(cfg)
			res.id = id
			return res

		elseif op == "trunk_delete" then
			local okd, err = cfg.delete("trunk", luci.http.formvalue("id"))
			if not okd then return { ok = false, error = tostring(err) } end
			return apply_or_error(cfg)

		elseif op == "routes_list" then
			return {
				ok = true,
				items = cfg.list("route"),
				trunks = cfg.list("trunk"),
				extensions = cfg.list("extension")
			}

		elseif op == "route_save" then
			local id, err = cfg.save("route", collect({
				"enabled", "name", "direction", "pattern", "trunk",
				"target", "priority", "description", "prefix", "strip"
			}))
			if not id then return { ok = false, error = tostring(err) } end
			local res = apply_or_error(cfg)
			res.id = id
			return res

		elseif op == "route_delete" then
			local okd, err = cfg.delete("route", luci.http.formvalue("id"))
			if not okd then return { ok = false, error = tostring(err) } end
			return apply_or_error(cfg)

		elseif op == "ims_get" then
			return {
				ok = true,
				ims = cfg.get_ims(),
				stack = gen.sip_stack,
				trunks = cfg.list("trunk")
			}

		elseif op == "ims_save" then
			local ok, err = cfg.save_ims(collect({
				"enabled", "context", "bindport", "bindaddr", "udpbindaddr",
				"transport", "allowguest", "nat", "minexpiry", "maxexpiry",
				"registertimeout", "usereqphone", "useragent", "realm",
				"srvlookup", "dtmfmode", "tcpenable", "tcpbindaddr",
				"allowoverlap", "localnet", "register_line", "auth_section",
				"general_extra"
			}))
			if not ok then return { ok = false, error = tostring(err) } end
			return apply_or_error(cfg)

		elseif op == "apply" then
			return apply_or_error(cfg)

		elseif op == "config_preview" then
			local dir = gen.config_dir
			local ims = cfg.get_ims()
			local exts, trunks, routes = cfg.list("extension"), cfg.list("trunk"), cfg.list("route")
			local files = {}
			files[dir .. "/extensions.conf"] = cfg.build_extensions_conf(gen, exts, trunks, routes)
			if gen.sip_stack == "chan_sip" then
				files[dir .. "/sip.conf"] = cfg.build_sip_conf(gen, exts, trunks, ims)
			else
				files[dir .. "/pjsip.conf"] = cfg.build_pjsip_conf(gen, exts, trunks, ims)
			end
			return { ok = true, files = files }

		elseif op == "cdr_query" then
			local filter = {
				extension = luci.http.formvalue("extension"),
				date = luci.http.formvalue("date"),
				disposition = luci.http.formvalue("disposition"),
				keyword = luci.http.formvalue("keyword"),
				limit = luci.http.formvalue("limit") or "100"
			}
			local data, err = cdr.query(gen.cdr_csv, filter)
			if not data then return { ok = false, error = tostring(err) } end
			return { ok = true, rows = data.rows, matched = data.matched }

		elseif op == "cdr_stats" then
			return { ok = true, stats = cdr.stats(gen.cdr_csv, tonumber(luci.http.formvalue("days")) or 7) }

		elseif op == "fix_ami" then
			local okf, msg = cfg.setup_manager_conf()
			return { ok = okf, message = tostring(msg) }

		else
			return { ok = false, error = "unknown operation: " .. op }
		end
	end)

	if not ok_call then
		result = { ok = false, error = "Lua error: " .. tostring(result) }
	end

	if op == "cdr_export" then
		local cdr = require("asterisk.cdr")
		local csv, err = cdr.export_csv(gen.cdr_csv, {
			extension = luci.http.formvalue("extension"),
			date = luci.http.formvalue("date"),
			disposition = luci.http.formvalue("disposition"),
			keyword = luci.http.formvalue("keyword")
		})
		if not csv then
			util.write_json({ ok = false, error = tostring(err) })
			return
		end
		luci.http.header("Content-Disposition", "attachment; filename=\"asterisk-cdr.csv\"")
		luci.http.prepare_content("text/csv; charset=utf-8")
		luci.http.write(csv)
		return
	end

	util.write_json(result)
end
