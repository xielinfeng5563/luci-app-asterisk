-- Asterisk CDR CSV reader and statistics
local util = require("asterisk.util")
local M = {}

-- Standard cdr-csv column order (Asterisk 11+, including lastapp/lastdata)
local COLS = {
	"accountcode", "src", "dst", "dcontext", "clid", "channel",
	"dstchannel", "lastapp", "lastdata", "start", "answer", "end",
	"duration", "billsec", "disposition", "amaflags", "uniqueid", "userfield"
}

local function split_csv(line)
	local fields, cur, in_quotes = {}, {}, false
	local len = #line
	local i = 1
	while i <= len do
		local c = line:sub(i, i)
		if c == '"' then
			if in_quotes and line:sub(i + 1, i + 1) == '"' then
				cur[#cur + 1] = '"'
				i = i + 1
			else
				in_quotes = not in_quotes
			end
		elseif c == "," and not in_quotes then
			fields[#fields + 1] = table.concat(cur)
			cur = {}
		else
			cur[#cur + 1] = c
		end
		i = i + 1
	end
	fields[#fields + 1] = table.concat(cur)
	return fields
end

local function parse_line(line)
	if line == "" or line:sub(1, 1) == "#" then
		return nil
	end
	local f = split_csv(line)
	local row = {}
	for idx, key in ipairs(COLS) do
		row[key] = f[idx] or ""
	end
	-- Some setups prefix Date;_Account;... with semicolons or extra columns
	if row.src == "" and row.dst == "" then
		return nil
	end
	row.duration = tonumber(row.duration) or 0
	row.billsec = tonumber(row.billsec) or 0
	row.date = row.start:sub(1, 10)
	row.time = row.start:sub(12, 19)
	return row
end

-- Load all CDR rows (cap at 30000 lines to protect low-memory routers)
function M.load(path, filter)
	path = path or "/var/log/asterisk/cdr-csv/Master.csv"
	filter = filter or {}
	local f = io.open(path, "r")
	if not f then
		return {}, "CDR file not found: " .. path
	end
	local rows = {}
	local count = 0
	for line in f:lines() do
		count = count + 1
		if count > 30000 then
			break
		end
		local row = parse_line(line)
		if row then
			local ok = true
			if filter.extension and filter.extension ~= "" then
				local ext = filter.extension
				ok = (row.src == ext or row.dst == ext or
					row.src:find(ext, 1, true) ~= nil or
					row.dst:find(ext, 1, true) ~= nil)
			end
			if ok and filter.date and filter.date ~= "" then
				ok = (row.date == filter.date)
			end
			if ok and filter.disposition and filter.disposition ~= "" then
				ok = (row.disposition == filter.disposition)
			end
			if ok and filter.keyword and filter.keyword ~= "" then
				local hay = table.concat({
					row.src, row.dst, row.clid, row.channel,
					row.dstchannel, row.disposition, row.accountcode
				}, " "):lower()
				ok = hay:find(filter.keyword:lower(), 1, true) ~= nil
			end
			if ok then
				rows[#rows + 1] = row
			end
		end
	end
	f:close()
	return rows
end

-- Newest first, with a limit
function M.query(path, filter)
	local rows, err = M.load(path, filter)
	if err then
		return nil, err
	end
	table.sort(rows, function(a, b)
		return a.start > b.start
	end)
	local limit = math.min(tonumber(filter.limit) or 100, 500)
	local out = {}
	for i = 1, math.min(limit, #rows) do
		out[#out + 1] = rows[i]
	end
	return { rows = out, matched = #rows }
end

-- Aggregate statistics and daily buckets for the last N days
function M.stats(path, days)
	days = tonumber(days) or 7
	if days < 1 or days > 30 then
		days = 7
	end
	local rows = M.load(path, {})
	local today = os.date("%Y-%m-%d")
	local daily = {}
	for i = days - 1, 0, -1 do
		local d = os.date("%Y-%m-%d", os.time() - i * 86400)
		daily[d] = { date = d:sub(6), calls = 0, answered = 0, duration = 0 }
	end
	local dispositions = {}
	local total, answered, total_duration, today_calls = 0, 0, 0, 0
	for _, r in ipairs(rows) do
		total = total + 1
		local ans = (r.disposition == "ANSWERED")
		if ans then
			answered = answered + 1
		end
		local bill = math.max(0, r.billsec or 0)
		total_duration = total_duration + bill
		dispositions[r.disposition] = (dispositions[r.disposition] or 0) + 1
		if r.date == today then
			today_calls = today_calls + 1
		end
		if daily[r.date] then
			daily[r.date].calls = daily[r.date].calls + 1
			daily[r.date].duration = daily[r.date].duration + bill
			if ans then
				daily[r.date].answered = daily[r.date].answered + 1
			end
		end
	end
	local series = {}
	for i = days - 1, 0, -1 do
		local d = os.date("%Y-%m-%d", os.time() - i * 86400)
		series[#series + 1] = daily[d]
	end
	return {
		total = total,
		answered = answered,
		answer_rate = total > 0 and math.floor(answered * 1000 / total + 0.5) / 10 or 0,
		total_duration = total_duration,
		avg_duration = total > 0 and math.floor(total_duration / total + 0.5) or 0,
		today_calls = today_calls,
		daily = series,
		dispositions = dispositions
	}
end

function M.export_csv(path, filter)
	local rows, err = M.load(path, filter)
	if err then
		return nil, err
	end
	table.sort(rows, function(a, b)
		return a.start < b.start
	end)
	local header = "#Account Code,Source,Destination,Context,Caller ID,Channel,Destination Channel,Start,Answer,End,Duration,Billable Seconds,Disposition,AMA Flags,Unique ID,User Field"
	local lines = { header }
	for _, r in ipairs(rows) do
		local cells = {}
		for _, col in ipairs(COLS) do
			local v = tostring(r[col] or "")
			if v:find("[,%\"]") then
				v = '"' .. v:gsub('"', '""') .. '"'
			end
			cells[#cells + 1] = v
		end
		lines[#lines + 1] = table.concat(cells, ",")
	end
	return table.concat(lines, "\r\n") .. "\r\n"
end

return M
