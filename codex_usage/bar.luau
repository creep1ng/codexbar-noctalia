--!nonstrict
-- Compact bar client. CodexBar execution is owned by service.luau.

local STATUS_KEY = "usage_status"
local COMMAND_KEY = "usage_command"
local PANEL_ID = "reariast128/codex_usage:details"

local status = noctalia.state.get(STATUS_KEY)
local refreshNonce = 0

local function cfg(key)
	return noctalia.getConfig(key)
end

local function roundedPercent(value)
	if type(value) ~= "number" then
		return nil
	end
	return math.floor(value + 0.5)
end

local function windowText(label, window, compact)
	if type(window) ~= "table" then
		return label .. " --"
	end
	local used = roundedPercent(window.used_percent)
	if used == nil then
		return label .. " --"
	end
	if compact then
		return label .. used .. "%"
	end
	return label .. " " .. used .. "%"
end

local function usageText(data)
	if type(data) ~= "table" then
		return nil
	end
	local compact = cfg("compact_mode") == true
	local parts = {}
	if cfg("show_five_hour") ~= false then
		table.insert(parts, windowText(if compact then "5h" else "5h", data.five_hour, compact))
	end
	if cfg("show_weekly") ~= false then
		table.insert(parts, windowText(if compact then "W" else "W", data.weekly, compact))
	end
	if #parts == 0 then
		return "Codex"
	end
	return table.concat(parts, compact and "·" or " · ")
end

local function highestUsage(data)
	if type(data) ~= "table" then
		return nil
	end
	local highest = nil
	for _, window in ipairs({ data.five_hour, data.weekly }) do
		if type(window) == "table" and type(window.used_percent) == "number" then
			highest = if highest == nil then window.used_percent else math.max(highest, window.used_percent)
		end
	end
	return highest
end

local function colorRole()
	if type(status) ~= "table" then
		return "on_surface_variant"
	end
	if status.error_kind == "not_found" or (status.phase == "error" and status.data == nil) then
		return "error"
	end
	if status.loading and status.data == nil then
		return "on_surface_variant"
	end

	local used = highestUsage(status.data)
	local configuredWarning = tonumber(cfg("warning_threshold")) or 75
	local configuredCritical = tonumber(cfg("critical_threshold")) or 90
	local warning = math.min(configuredWarning, configuredCritical)
	local critical = math.max(configuredWarning, configuredCritical)
	if used ~= nil and used >= critical then
		return "error"
	elseif used ~= nil and used >= warning then
		return "tertiary"
	end
	return "on_surface"
end

local function resetLine(label, window)
	if type(window) ~= "table" then
		return nil
	end
	if type(window.resets_at) == "string" and window.resets_at ~= "" then
		return label .. ": " .. window.resets_at
	end
	if type(window.reset_description) == "string" and window.reset_description ~= "" then
		return label .. ": " .. window.reset_description
	end
	return nil
end

local function tooltipText()
	if type(status) ~= "table" then
		return "Codex Usage\nCargando datos..."
	end

	local lines = { "Codex Usage" }
	local text = usageText(status.data)
	if text ~= nil then
		table.insert(lines, text)
	end
	if status.loading then
		table.insert(lines, "Actualizando...")
	end
	if type(status.error_message) == "string" then
		table.insert(lines, status.error_message)
		if status.stale then
			table.insert(lines, "Mostrando la última lectura válida.")
		end
	end
	if type(status.last_updated_label) == "string" then
		table.insert(lines, "Última actualización: " .. status.last_updated_label)
	end
	if type(status.next_refresh_label) == "string" then
		table.insert(lines, "Próxima consulta: " .. status.next_refresh_label)
	end
	if type(status.data) == "table" then
		local fiveReset = resetLine("Reset 5h", status.data.five_hour)
		local weeklyReset = resetLine("Reset semanal", status.data.weekly)
		if fiveReset ~= nil then
			table.insert(lines, fiveReset)
		end
		if weeklyReset ~= nil then
			table.insert(lines, weeklyReset)
		end
	end
	return table.concat(lines, "\n")
end

local function render()
	barWidget.setGlyph("sparkles")
	local text = if type(status) == "table" then usageText(status.data) else nil
	if text == nil then
		if type(status) == "table" and status.error_kind == "not_found" then
			text = "CodexBar?"
		elseif type(status) == "table" and status.phase == "error" then
			text = "Codex error"
		else
			text = "Cargando..."
		end
	elseif type(status) == "table" and status.loading then
		text ..= "..."
	elseif type(status) == "table" and status.stale then
		text ..= " !"
	end

	local role = colorRole()
	barWidget.setText(text)
	barWidget.setColor(role)
	barWidget.setGlyphColor(role)
	barWidget.setTooltip(tooltipText())
end

function update()
	render()
end

function onClick()
	noctalia.togglePanel(PANEL_ID)
end

function onRightClick()
	refreshNonce += 1
	noctalia.state.set(COMMAND_KEY, {
		action = "refresh",
		source = "bar",
		nonce = refreshNonce,
		requested_at = tonumber(noctalia.formatTime("%s")) or 0,
	})
end

function onIpc(event, _payload)
	if event == "refresh" then
		onRightClick()
	elseif event == "open" or event == "toggle" then
		onClick()
	end
end

noctalia.state.watch(STATUS_KEY, function(value)
	status = value
	render()
end)

render()
