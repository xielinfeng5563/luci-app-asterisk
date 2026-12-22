-- Shared helpers for luci-app-asterisk (Lua 5.1 / OpenWrt)
local M = {}

local ok_jsonc, jsonc = pcall(require, "luci.jsonc")
if not ok_jsonc then
	jsonc = nil
end

function M.json_encode(obj)
	if jsonc and jsonc.stringify then
		return jsonc.stringify(obj)
	end
	local ok, lu = pcall(require, "luci.util")
	if ok and lu.serialize_json then
		return lu.serialize_json(obj)
	end
	-- Minimal fallback encoder (never used on stock LuCI)
	return '"' .. tostring(obj):gsub('[%z\1-\31"\\]', function(c)
		return string.format("\\u%04x", c:byte())
	end) .. '"'
end

function M.json_decode(str)
	if jsonc and jsonc.parse then
		return jsonc.parse(str)
	end
	return nil
end

function M.write_json(data)
	local http = require("luci.http")
	http.prepare_content("application/json; charset=utf-8")
	http.write(M.json_encode(data))
end

function M.bool(v)
	return v == true or v == "1" or v == "true" or v == "on" or v == "yes"
end

function M.toflag(v)
	return M.bool(v) and "1" or "0"
end

function M.safe_name(s)
	return type(s) == "string" and s:match("^[A-Za-z0-9_.:@-]+$") ~= nil
end

function M.safe_number(s)
	return type(s) == "string" and s:match("^[0-9]+$") ~= nil
end

-- Strip line breaks and control characters before writing to Asterisk configs
function M.conf_value(s)
	s = tostring(s or "")
	s = s:gsub("[\r\n%z]", "")
	return s
end

-- Sanitise section names used in pjsip.conf / sip.conf
function M.conf_section(s)
	s = tostring(s or "")
	s = s:gsub("[^A-Za-z0-9_.-]", "_")
	if s == "" then
		s = "unnamed"
	end
	return s
end

function M.log(msg)
	local f = io.open("/tmp/luci-asterisk.log", "a")
	if f then
		f:write(os.date("%Y-%m-%d %H:%M:%S ") .. tostring(msg) .. "\n")
		f:close()
	end
end

function M.file_exists(path)
	local f = io.open(path, "r")
	if f then
		f:close()
		return true
	end
	return false
end

-- Read whole file, returns "" when missing
function M.read_file(path)
	local f = io.open(path, "r")
	if not f then
		return ""
	end
	local content = f:read("*a") or ""
	f:close()
	return content
end

function M.write_file(path, content)
	local f = io.open(path, "w")
	if not f then
		return nil, "cannot write " .. path
	end
	f:write(content)
	f:close()
	return true
end

-- Parse "ulaw,alaw,g729" into a comma separated allow list
function M.codecs(s)
	local result = {}
	local seen = {}
	for token in tostring(s or "ulaw,alaw"):gmatch("[^,;%s]+") do
		local c = token:lower():gsub("[^a-z0-9_]", "")
		if c ~= "" and not seen[c] then
			seen[c] = true
			result[#result + 1] = c
		end
	end
	if #result == 0 then
		result = { "ulaw", "alaw" }
	end
	return table.concat(result, ",")
end

return M
