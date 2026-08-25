--!nonstrict
-- Native declarative details panel backed by the service's shared snapshot.

local STATUS_KEY = "usage_status"

local status = noctalia.state.get(STATUS_KEY)
local isOpen = false
local showTechnicalDetails = false
local render

local function cfg(key)
	return noctalia.getConfig(key)
end

local function displayValue(value)
	if type(value) == "string" and value ~= "" then
		return value
	end
	return "No disponible"
end

local function displayTimestamp(value)
	if type(value) ~= "string" or value == "" then
		return "No disponible"
	end
	local formatted = value:gsub("T", " "):gsub("%.%d+Z$", " UTC"):gsub("Z$", " UTC")
	return formatted
end

local function displayNumber(value)
	if type(value) ~= "number" then
		return "No disponible"
	end
	if value == math.floor(value) then
		return tostring(math.floor(value))
	end
	return string.format("%.2f", value)
end

local function roundedPercent(value)
	if type(value) ~= "number" then
		return nil
	end
	return math.floor(value + 0.5)
end

local function usageRole(value)
	local configuredWarning = tonumber(cfg("warning_threshold")) or 75
	local configuredCritical = tonumber(cfg("critical_threshold")) or 90
	local warning = math.min(configuredWarning, configuredCritical)
	local critical = math.max(configuredWarning, configuredCritical)
	if type(value) == "number" and value >= critical then
		return "error"
	elseif type(value) == "number" and value >= warning then
		return "tertiary"
	end
	return "primary"
end

local function metadataRow(label, value)
	return ui.row({ gap = 12, align = "center", justify = "space_between" }, {
		ui.label({ text = label, color = "on_surface_variant", fontSize = 12 }),
		ui.label({
			text = displayValue(value),
			color = "on_surface",
			fontSize = 12,
			maxLines = 1,
			textAlign = "end",
			flexGrow = 1,
		}),
	})
end

local function usageCard(title, window)
	if type(window) ~= "table" then
		return ui.column({
			gap = 8,
			padding = 14,
			fill = "surface_variant/0.45",
			radius = 12,
			border = "outline/0.35",
			borderWidth = 1,
		}, {
			ui.label({ text = title, color = "on_surface", fontWeight = "bold" }),
			ui.label({ text = "Datos no disponibles", color = "on_surface_variant", fontSize = 12 }),
		})
	end

	local used = roundedPercent(window.used_percent)
	local remaining = roundedPercent(window.remaining_percent)
	local role = usageRole(window.used_percent)
	local reset = if type(window.resets_at) == "string" and window.resets_at ~= ""
		then displayTimestamp(window.resets_at)
		elseif
			type(window.reset_description) == "string" and window.reset_description ~= ""
		then window.reset_description
		else "No disponible"
	return ui.column({
		gap = 10,
		padding = 14,
		fill = "surface_variant/0.45",
		radius = 12,
		border = role .. "/0.45",
		borderWidth = 1,
	}, {
		ui.row({ align = "center", justify = "space_between", gap = 8 }, {
			ui.label({ text = title, color = "on_surface", fontWeight = "bold" }),
			ui.label({
				text = if used ~= nil then used .. "% usado" else "--",
				color = role,
				fontWeight = "bold",
			}),
		}),
		ui.progress({
			progress = if type(window.used_percent) == "number" then window.used_percent / 100 else 0,
			fill = role,
			track = "outline/0.25",
			radius = 4,
			height = 8,
		}),
		ui.row({ align = "center", justify = "space_between", gap = 8 }, {
			ui.label({
				text = if remaining ~= nil then remaining .. "% restante" else "Restante no disponible",
				color = "on_surface_variant",
				fontSize = 12,
			}),
			ui.label({
				text = "Reset: " .. reset,
				color = "on_surface_variant",
				fontSize = 12,
				textAlign = "end",
			}),
		}),
	})
end

local function errorSection()
	if type(status) ~= "table" or type(status.error_message) ~= "string" then
		return nil
	end

	local children = {
		ui.row({ gap = 10, align = "center" }, {
			ui.glyph({ name = "alert-triangle", size = 20, color = "error" }),
			ui.label({ text = status.error_message, color = "on_surface", maxLines = 3, flexGrow = 1 }),
		}),
	}
	if status.stale then
		table.insert(
			children,
			ui.label({
				text = "Se conserva y muestra la última lectura válida.",
				color = "on_surface_variant",
				fontSize = 12,
			})
		)
	end
	if type(status.technical_detail) == "string" and status.technical_detail ~= "" then
		table.insert(
			children,
			ui.button({
				text = if showTechnicalDetails then "Ocultar detalle técnico" else "Mostrar detalle técnico",
				glyph = if showTechnicalDetails then "chevron-up" else "chevron-down",
				variant = "ghost",
				onClick = "toggleTechnicalDetails",
			})
		)
		if showTechnicalDetails then
			table.insert(
				children,
				ui.label({
					text = status.technical_detail,
					color = "on_surface_variant",
					fontSize = 11,
					maxLines = 4,
				})
			)
		end
	end

	return ui.column({
		gap = 8,
		padding = 12,
		fill = "error/0.10",
		radius = 10,
		border = "error/0.35",
		borderWidth = 1,
	}, children)
end

local function contentNodes()
	local nodes = {}
	local errorNode = errorSection()
	if errorNode ~= nil then
		table.insert(nodes, errorNode)
	end

	local data = if type(status) == "table" and type(status.data) == "table" then status.data else nil
	if data == nil then
		table.insert(
			nodes,
			ui.column({ gap = 10, paddingV = 24, align = "center" }, {
				ui.glyph({ name = "database-off", size = 36, color = "on_surface_variant" }),
				ui.label({
					text = if type(status) == "table" and status.loading
						then "Consultando CodexBar..."
						else "Datos de uso no disponibles.",
					color = "on_surface_variant",
					textAlign = "center",
				}),
			})
		)
		return nodes
	end

	table.insert(
		nodes,
		ui.column({
			gap = 8,
			padding = 14,
			fill = "surface_variant/0.28",
			radius = 12,
		}, {
			metadataRow("Cuenta", data.account),
			metadataRow("Proveedor", data.provider),
			metadataRow("Fuente", data.source),
			metadataRow("Autenticación", data.auth_method),
		})
	)

	if cfg("show_five_hour") ~= false then
		table.insert(nodes, usageCard("Límite de 5 horas", data.five_hour))
	end
	if cfg("show_weekly") ~= false then
		table.insert(nodes, usageCard("Límite semanal", data.weekly))
	end

	if data.five_hour == nil and data.weekly == nil then
		table.insert(
			nodes,
			ui.label({
				text = "CodexBar no informó ventanas de límite en esta respuesta.",
				color = "on_surface_variant",
				fontSize = 12,
				textAlign = "center",
			})
		)
	end

	if data.credits ~= nil then
		table.insert(
			nodes,
			ui.column({
				gap = 6,
				padding = 14,
				fill = "primary/0.08",
				radius = 12,
				border = "primary/0.25",
				borderWidth = 1,
			}, {
				ui.label({ text = "Créditos disponibles", color = "on_surface_variant", fontSize = 12 }),
				ui.label({ text = displayNumber(data.credits), color = "primary", fontSize = 22, fontWeight = "bold" }),
			})
		)
	end

	table.insert(
		nodes,
		ui.column({ gap = 6, paddingH = 2 }, {
			metadataRow("CodexBar", data.codexbar_version),
			metadataRow("Codex CLI", data.codex_cli_version),
			metadataRow("Datos de Codex", displayTimestamp(data.updated_at)),
			metadataRow(
				"Última actualización",
				if type(status.last_updated_label) == "string" then status.last_updated_label else nil
			),
		})
	)

	return nodes
end

render = function()
	if not isOpen then
		return
	end
	local loading = type(status) == "table" and status.loading == true
	panel.render(ui.column({ flexGrow = 1, gap = 14, padding = 18, align = "stretch" }, {
		ui.row({ gap = 10, align = "center" }, {
			ui.glyph({ name = "sparkles", size = 24, color = loading and "on_surface_variant" or "primary" }),
			ui.column({ gap = 2, flexGrow = 1 }, {
				ui.label({ text = "Codex Usage", fontSize = 17, fontWeight = "bold", color = "on_surface" }),
				ui.label({
					text = if loading then "Actualizando límites..." else "Límites de OpenAI Codex",
					fontSize = 11,
					color = "on_surface_variant",
				}),
			}),
			ui.button({ glyph = "x", variant = "ghost", onClick = "closePanel" }),
		}),
		ui.separator({ color = "outline/0.3" }),
		ui.scroll({ flexGrow = 1, gap = 12 }, contentNodes()),
	}))
end

function onOpen(_context)
	isOpen = true
	showTechnicalDetails = false
	status = noctalia.state.get(STATUS_KEY)
	render()
end

function onClose()
	isOpen = false
end

function closePanel()
	panel.close()
end

function toggleTechnicalDetails()
	showTechnicalDetails = not showTechnicalDetails
	render()
end

noctalia.state.watch(STATUS_KEY, function(value)
	status = value
	render()
end)
