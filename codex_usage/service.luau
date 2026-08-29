--!nonstrict
-- Headless owner of CodexBar execution and the normalized shared snapshot.

local STATUS_KEY = "usage_status"
local COMMAND_KEY = "usage_command"
local SELF_TEST_KEY = "self_test"
local PROCESS_TIMEOUT_MS = 20000
local VERSION_TIMEOUT_MS = 5000

local loading = false
local manualRefreshQueued = false
local queuedCheckTokens = {}
local activeCheckTokens = {}
local requestRefresh
local configGeneration = 0

local executable = "codexbar"
local configuredSource = "cli"
local refreshIntervalSeconds = 300
local configKey = ""
local nextRefreshEpoch = nil
local nextRefreshLabel = nil
local lastData = nil
local lastUpdatedEpoch = nil
local lastUpdatedLabel = nil
local codexbarVersion = nil
local versionChecked = false

local function cfg(key)
	return noctalia.getConfig(key)
end

local function clamp(value, minimum, maximum)
	return math.max(minimum, math.min(maximum, value))
end

local function nowEpoch()
	return tonumber(noctalia.formatTime("%s")) or 0
end

local function nonEmptyString(value)
	if type(value) == "string" then
		local trimmed = noctalia.string.trim(value)
		if trimmed ~= "" then
			return trimmed
		end
	end
	return nil
end

local function firstValue(container, keys)
	if type(container) ~= "table" then
		return nil
	end
	for _, key in ipairs(keys) do
		if container[key] ~= nil then
			return container[key]
		end
	end
	return nil
end

local function finiteNumber(value)
	if type(value) == "string" then
		value = tonumber((value:gsub("%%", "")))
	end
	if type(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
		return nil
	end
	return value
end

local function percent(value)
	local number = finiteNumber(value)
	if number == nil then
		return nil
	end
	return clamp(number, 0, 100)
end

local function parseWindow(raw)
	if type(raw) ~= "table" then
		return nil
	end

	local used = percent(firstValue(raw, {
		"usedPercent",
		"used_percent",
		"percentUsed",
		"percent_used",
		"usagePercent",
		"usage_percent",
		"used",
	}))
	local remaining = percent(firstValue(raw, {
		"remainingPercent",
		"remaining_percent",
		"percentRemaining",
		"percent_remaining",
		"remaining",
	}))

	if used == nil and remaining ~= nil then
		used = 100 - remaining
	elseif remaining == nil and used ~= nil then
		remaining = 100 - used
	end
	if used == nil or remaining == nil then
		return nil
	end

	return {
		used_percent = used,
		remaining_percent = remaining,
		resets_at = nonEmptyString(firstValue(raw, {
			"resetsAt",
			"resets_at",
			"resetAt",
			"reset_at",
			"nextReset",
			"next_reset",
		})),
		reset_description = nonEmptyString(firstValue(raw, {
			"resetDescription",
			"reset_description",
		})),
		window_minutes = finiteNumber(firstValue(raw, {
			"windowMinutes",
			"window_minutes",
			"minutes",
		})),
	}
end

local function classifyWindows(usage)
	local fiveHour = parseWindow(firstValue(usage, {
		"five_hour",
		"fiveHour",
		"fiveHourLimit",
		"five_hour_limit",
		"5h",
	}))
	local weekly = parseWindow(firstValue(usage, {
		"weekly",
		"week",
		"weeklyLimit",
		"weekly_limit",
	}))
	local primary = parseWindow(firstValue(usage, { "primary", "session", "shortTerm", "short_term" }))
	local secondary = parseWindow(firstValue(usage, { "secondary", "longTerm", "long_term" }))

	local function classifyCandidate(candidate)
		if candidate ~= nil then
			if candidate.window_minutes == 300 and fiveHour == nil then
				fiveHour = candidate
			elseif candidate.window_minutes == 10080 and weekly == nil then
				weekly = candidate
			end
		end
	end
	classifyCandidate(primary)
	classifyCandidate(secondary)

	if fiveHour == nil then
		if primary ~= weekly then
			fiveHour = primary
		elseif secondary ~= weekly then
			fiveHour = secondary
		end
	end
	if weekly == nil then
		if secondary ~= fiveHour then
			weekly = secondary
		elseif primary ~= fiveHour then
			weekly = primary
		end
	end

	return fiveHour, weekly
end

local function rowsFromPayload(decoded)
	if type(decoded) ~= "table" then
		return nil
	end
	if decoded.provider ~= nil or decoded.usage ~= nil or decoded.error ~= nil then
		return { decoded }
	end
	return decoded
end

local function findCodexRow(decoded)
	local rows = rowsFromPayload(decoded)
	if type(rows) ~= "table" then
		return nil, nil
	end

	local successRow = nil
	local errorRow = nil
	local onlyCandidate = nil
	local count = 0
	for _, row in ipairs(rows) do
		if type(row) == "table" then
			count += 1
			onlyCandidate = row
			local provider = nonEmptyString(row.provider)
			if provider ~= nil then
				provider = provider:lower()
			end
			if provider == "codex" then
				if type(row.error) == "table" then
					errorRow = errorRow or row
				elseif type(row.usage) == "table" or row.credits ~= nil then
					successRow = successRow or row
				end
			elseif provider == "cli" and type(row.error) == "table" then
				errorRow = errorRow or row
			end
		end
	end

	if successRow == nil and count == 1 and type(onlyCandidate) == "table" then
		if type(onlyCandidate.usage) == "table" or onlyCandidate.credits ~= nil then
			successRow = onlyCandidate
		end
	end
	return successRow, errorRow
end

local function parseCredits(raw)
	local direct = finiteNumber(raw)
	if direct ~= nil then
		return direct
	end
	if type(raw) ~= "table" then
		return nil
	end

	local remaining = finiteNumber(firstValue(raw, { "remaining", "available", "balance" }))
	if remaining ~= nil then
		return remaining
	end
	local limit = firstValue(raw, { "codexCreditLimit", "codex_credit_limit", "limit" })
	if type(limit) == "table" then
		return finiteNumber(firstValue(limit, { "remaining", "available", "balance" }))
	end
	return nil
end

local function adaptPayload(decoded)
	local row, errorRow = findCodexRow(decoded)
	if row == nil then
		if errorRow ~= nil then
			local errorPayload = errorRow.error
			return nil,
				{
					kind = "codexbar_error",
					code = finiteNumber(errorPayload and errorPayload.code),
					provider_kind = nonEmptyString(errorPayload and errorPayload.kind),
					provider_message = nonEmptyString(errorPayload and errorPayload.message),
				}
		end
		return nil, { kind = "missing_codex_row" }
	end

	local usage = if type(row.usage) == "table" then row.usage else {}
	local identity = if type(usage.identity) == "table" then usage.identity else {}
	local dashboard = if type(row.openaiDashboard) == "table" then row.openaiDashboard else {}
	local fiveHour, weekly = classifyWindows(usage)
	local provider = nonEmptyString(row.provider) or "codex"
	local source = nonEmptyString(row.source) or configuredSource

	return {
		five_hour = fiveHour,
		weekly = weekly,
		account = nonEmptyString(firstValue(row, { "account", "accountEmail", "account_email" }))
			or nonEmptyString(firstValue(usage, { "accountEmail", "account_email" }))
			or nonEmptyString(firstValue(identity, { "accountEmail", "account_email", "email" }))
			or nonEmptyString(firstValue(dashboard, { "signedInEmail", "signed_in_email" })),
		provider = provider,
		source = source,
		auth_method = nonEmptyString(firstValue(usage, { "loginMethod", "login_method", "authMethod" }))
			or nonEmptyString(firstValue(identity, { "loginMethod", "login_method", "authMethod" })),
		credits = parseCredits(row.credits),
		codex_cli_version = nonEmptyString(firstValue(row, { "version", "codexVersion", "codex_version" })),
		updated_at = nonEmptyString(firstValue(usage, { "updatedAt", "updated_at" })),
	},
		nil
end

local function codexbarCompatibilityGuidance(errorPayload)
	if type(errorPayload) ~= "table" then
		return nil
	end
	if
		errorPayload.provider_kind == "provider"
		and errorPayload.provider_message == "Codex returned invalid data: codex app-server closed stdout"
	then
		return {
			kind = "codexbar_codex_cli_compatibility",
			message = "Actualiza CodexBar para que sea compatible con tu Codex CLI.",
			detail = "Actualiza CodexBar a una versión con la corrección de compatibilidad de Codex CLI.",
		}
	end
	return nil
end

local function shellQuote(value)
	return "'" .. tostring(value):gsub("'", "'\\''") .. "'"
end

local function configuredExecutable()
	local value = nonEmptyString(cfg("codexbar_path")) or "codexbar"
	if value:find("/", 1, true) ~= nil then
		return noctalia.expandPath(value)
	end
	return value
end

local function applySettings()
	executable = configuredExecutable()
	local source = nonEmptyString(cfg("source")) or "cli"
	configuredSource = if source == "cli" then source else "cli"
	refreshIntervalSeconds = clamp(math.floor(finiteNumber(cfg("refresh_interval_seconds")) or 300), 30, 3600)
	configKey = noctalia.json.encode({ executable, configuredSource }) or (executable .. ":" .. configuredSource)
	noctalia.setUpdateInterval(refreshIntervalSeconds * 1000)
end

local function scheduleNextRefresh()
	nextRefreshEpoch = nowEpoch() + refreshIntervalSeconds
	nextRefreshLabel = noctalia.formatTime("%Y-%m-%d %H:%M:%S", nextRefreshEpoch)
end

local function validCheckToken(value)
	if type(value) ~= "string" or #value == 0 or #value > 64 then
		return nil
	end
	if value:match("^[%w%-]+$") == nil then
		return nil
	end
	return value
end

local function appendCheckToken(tokens, value)
	local token = validCheckToken(value)
	if token == nil then
		return
	end
	for _, existing in ipairs(tokens) do
		if existing == token then
			return
		end
	end
	table.insert(tokens, token)
end

local function checkTokens(value)
	local tokens = {}
	if type(value) == "table" then
		for _, token in ipairs(value) do
			appendCheckToken(tokens, token)
		end
	else
		appendCheckToken(tokens, value)
	end
	return tokens
end

local function writeRuntimeResult(kind, token, result)
	if token == nil then
		return
	end
	local runtimeDirectory = noctalia.getenv("XDG_RUNTIME_DIR")
	if type(runtimeDirectory) ~= "string" or runtimeDirectory == "" then
		return
	end
	local encoded = noctalia.json.encode(result)
	if encoded ~= nil then
		noctalia.writeFile(runtimeDirectory .. `/noctalia-codex-usage-{kind}-{token}.json`, encoded)
	end
end

local function writeRefreshResults(tokens, success, errorKind, model)
	local result = {
		success = success,
		error_kind = errorKind,
		has_five_hour = type(model) == "table" and model.five_hour ~= nil,
		has_weekly = type(model) == "table" and model.weekly ~= nil,
		checked_at = nowEpoch(),
	}
	for _, token in ipairs(tokens) do
		writeRuntimeResult("refresh", token, result)
	end
end

local function executableAvailable()
	if executable:find("/", 1, true) ~= nil then
		return noctalia.fileExists(executable)
	end
	return noctalia.commandExists(executable)
end

local function publish(phase, errorKind, errorMessage, technicalDetail)
	noctalia.state.set(STATUS_KEY, {
		phase = phase,
		loading = loading,
		stale = phase == "error" and lastData ~= nil,
		error_kind = errorKind,
		error_message = errorMessage,
		technical_detail = technicalDetail,
		last_updated_epoch = lastUpdatedEpoch,
		last_updated_label = lastUpdatedLabel,
		next_refresh_epoch = nextRefreshEpoch,
		next_refresh_label = nextRefreshLabel,
		config_key = configKey,
		data = lastData,
	})
end

local function settleRequest()
	loading = false
	local queued = manualRefreshQueued
	local nextCheckTokens = queuedCheckTokens
	local completedCheckTokens = activeCheckTokens
	manualRefreshQueued = false
	queuedCheckTokens = {}
	activeCheckTokens = {}
	return queued, nextCheckTokens, completedCheckTokens
end

local function runQueuedRefresh(queued, tokens)
	if queued then
		requestRefresh("queued", tokens)
	end
end

local function failRequest(kind, message, detail)
	noctalia.log(`codex_usage: refresh failed ({kind})`)
	local queued, nextCheckTokens, completedCheckTokens = settleRequest()
	writeRefreshResults(completedCheckTokens, false, kind, nil)
	publish("error", kind, message, detail)
	runQueuedRefresh(queued, nextCheckTokens)
end

local function parseCodexbarVersion(stdout)
	local text = nonEmptyString(stdout)
	if text == nil then
		return nil
	end
	return text:match("[Cc]odex[Bb]ar%s+([%w%.%-%+]+)")
end

local function completeSuccess(model)
	model.codexbar_version = codexbarVersion
	lastData = model
	lastUpdatedEpoch = nowEpoch()
	lastUpdatedLabel = noctalia.formatTime("%Y-%m-%d %H:%M:%S")
	local queued, nextCheckTokens, completedCheckTokens = settleRequest()
	writeRefreshResults(completedCheckTokens, true, nil, model)
	publish("ready", nil, nil, nil)
	runQueuedRefresh(queued, nextCheckTokens)
end

local function restartAfterStaleRequest()
	local tokens = {}
	for _, token in ipairs(activeCheckTokens) do
		appendCheckToken(tokens, token)
	end
	for _, token in ipairs(queuedCheckTokens) do
		appendCheckToken(tokens, token)
	end
	loading = false
	manualRefreshQueued = false
	queuedCheckTokens = {}
	activeCheckTokens = {}
	requestRefresh("config", tokens)
end

local function completeWithVersion(model, requestExecutable, requestGeneration)
	if versionChecked then
		completeSuccess(model)
		return
	end

	versionChecked = true
	local accepted = noctalia.runAsync(shellQuote(requestExecutable) .. " --version", function(result)
		if requestGeneration ~= configGeneration then
			restartAfterStaleRequest()
			return
		end
		if type(result) == "table" and not result.timedOut and result.exitCode == 0 then
			codexbarVersion = parseCodexbarVersion(result.stdout)
		end
		completeSuccess(model)
	end, VERSION_TIMEOUT_MS)
	if not accepted then
		completeSuccess(model)
	end
end

local function structuredError(stdout, exitCode)
	local decoded = noctalia.json.decode(stdout or "")
	local _, payloadError = adaptPayload(decoded)
	local guidance = codexbarCompatibilityGuidance(payloadError)
	if guidance ~= nil then
		return guidance.kind, guidance.message, guidance.detail
	end
	local detail = `Código de salida: {exitCode}`
	if type(payloadError) == "table" and payloadError.provider_kind ~= nil then
		detail ..= `; tipo: {payloadError.provider_kind}`
	end
	return "execution", "No fue posible consultar el uso de Codex.", detail
end

requestRefresh = function(reason, checkToken)
	local tokens = checkTokens(checkToken)
	if loading then
		if reason ~= "periodic" then
			manualRefreshQueued = true
			for _, token in ipairs(tokens) do
				appendCheckToken(queuedCheckTokens, token)
			end
		end
		return
	end

	applySettings()
	activeCheckTokens = tokens
	if not executableAvailable() then
		loading = false
		failRequest(
			"not_found",
			"CodexBar no encontrado. Configura su ruta en los ajustes del plugin.",
			"El ejecutable configurado no está disponible."
		)
		return
	end

	loading = true
	publish("loading", nil, nil, nil)
	local requestGeneration = configGeneration
	local requestExecutable = executable
	local requestSource = configuredSource
	local command = table.concat({
		shellQuote(requestExecutable),
		"usage",
		"--provider",
		"codex",
		"--source",
		shellQuote(requestSource),
		"--format",
		"json",
	}, " ")

	local accepted = noctalia.runAsync(command, function(result)
		if requestGeneration ~= configGeneration then
			restartAfterStaleRequest()
			return
		end
		if result.timedOut then
			failRequest("timeout", "No fue posible consultar el uso de Codex.", "La consulta excedió 20 segundos.")
			return
		end
		if result.stdoutTruncated or result.stderrTruncated then
			failRequest(
				"truncated_output",
				"No fue posible consultar el uso de Codex.",
				"La salida de CodexBar superó el límite de captura."
			)
			return
		end
		if result.exitCode ~= 0 then
			local kind, message, detail = structuredError(result.stdout, result.exitCode)
			failRequest(kind, message, detail)
			return
		end

		local decoded, decodeError = noctalia.json.decode(result.stdout)
		if decoded == nil then
			local detail = "No se pudo decodificar la salida JSON."
			if type(decodeError) == "string" and decodeError ~= "" then
				detail ..= " Revisa los logs para ubicar el error de formato."
			end
			failRequest("invalid_json", "CodexBar devolvió JSON inválido.", detail)
			return
		end

		local model, adapterError = adaptPayload(decoded)
		if model == nil then
			local kind = if type(adapterError) == "table" then adapterError.kind else "unknown"
			local guidance = codexbarCompatibilityGuidance(adapterError)
			if guidance ~= nil then
				failRequest(guidance.kind, guidance.message, guidance.detail)
				return
			end
			failRequest(
				"invalid_structure",
				"Los datos de Codex no tienen una estructura reconocible.",
				`Diagnóstico del adaptador: {kind}.`
			)
			return
		end
		completeWithVersion(model, requestExecutable, requestGeneration)
	end, PROCESS_TIMEOUT_MS)

	if not accepted then
		failRequest("launch", "No fue posible consultar el uso de Codex.", "Noctalia rechazó el proceso asíncrono.")
	end
end

local function runFixtureSelfTest(checkToken)
	local pluginDirectory = noctalia.pluginDir()
	local failures = {}
	if type(pluginDirectory) ~= "string" then
		table.insert(failures, "plugin_dir")
	else
		local validText = noctalia.readFile(pluginDirectory .. "/fixtures/codexbar-valid.json")
		local validDecoded = if type(validText) == "string" then noctalia.json.decode(validText) else nil
		local validModel = if validDecoded ~= nil then adaptPayload(validDecoded) else nil
		if
			validModel == nil
			or validModel.five_hour == nil
			or validModel.five_hour.used_percent ~= 32
			or validModel.weekly == nil
			or validModel.weekly.used_percent ~= 47
		then
			table.insert(failures, "valid")
		end

		local minimalText = noctalia.readFile(pluginDirectory .. "/fixtures/codexbar-minimal.json")
		local minimalDecoded = if type(minimalText) == "string" then noctalia.json.decode(minimalText) else nil
		local minimalModel = if minimalDecoded ~= nil then adaptPayload(minimalDecoded) else nil
		if
			minimalModel == nil
			or minimalModel.five_hour == nil
			or minimalModel.five_hour.used_percent ~= 12.5
			or minimalModel.weekly == nil
			or minimalModel.weekly.remaining_percent ~= 54
		then
			table.insert(failures, "minimal")
		end

		local nullText = noctalia.readFile(pluginDirectory .. "/fixtures/codexbar-null-fields.json")
		local nullDecoded = if type(nullText) == "string" then noctalia.json.decode(nullText) else nil
		local nullModel = if nullDecoded ~= nil then adaptPayload(nullDecoded) else nil
		if nullModel == nil or nullModel.five_hour ~= nil or nullModel.weekly ~= nil then
			table.insert(failures, "null_fields")
		end

		local weeklyOnlyText = noctalia.readFile(pluginDirectory .. "/fixtures/codexbar-weekly-only.json")
		local weeklyOnlyDecoded = if type(weeklyOnlyText) == "string" then noctalia.json.decode(weeklyOnlyText) else nil
		local weeklyOnlyModel = if weeklyOnlyDecoded ~= nil then adaptPayload(weeklyOnlyDecoded) else nil
		if
			weeklyOnlyModel == nil
			or weeklyOnlyModel.five_hour ~= nil
			or weeklyOnlyModel.weekly == nil
			or weeklyOnlyModel.weekly.used_percent ~= 1
		then
			table.insert(failures, "weekly_only")
		end

		local compatibilityErrorText =
			noctalia.readFile(pluginDirectory .. "/fixtures/codexbar-provider-compatibility-error.json")
		local compatibilityKind, compatibilityMessage, compatibilityDetail = structuredError(compatibilityErrorText, 1)
		if
			compatibilityKind ~= "codexbar_codex_cli_compatibility"
			or compatibilityMessage ~= "Actualiza CodexBar para que sea compatible con tu Codex CLI."
			or compatibilityDetail
				~= "Actualiza CodexBar a una versión con la corrección de compatibilidad de Codex CLI."
		then
			table.insert(failures, "provider_compatibility")
		end

		local genericProviderErrorText =
			noctalia.readFile(pluginDirectory .. "/fixtures/codexbar-provider-generic-error.json")
		local genericKind, genericMessage, genericDetail = structuredError(genericProviderErrorText, 1)
		if
			genericKind ~= "execution"
			or genericMessage ~= "No fue posible consultar el uso de Codex."
			or genericDetail ~= "Código de salida: 1; tipo: provider"
		then
			table.insert(failures, "provider_generic")
		end

		local invalidText = noctalia.readFile(pluginDirectory .. "/fixtures/codexbar-invalid.json")
		local invalidDecoded = if type(invalidText) == "string" then noctalia.json.decode(invalidText) else nil
		if invalidDecoded ~= nil then
			table.insert(failures, "invalid_json")
		end
	end

	local passed = #failures == 0
	local result = { passed = passed, failures = failures, checked_at = nowEpoch() }
	noctalia.state.set(SELF_TEST_KEY, result)
	writeRuntimeResult("self-test", validCheckToken(checkToken), result)
	if passed then
		noctalia.log("codex_usage: fixture self-test passed (7 cases)")
	else
		noctalia.log(`codex_usage: fixture self-test failed ({table.concat(failures, ",")})`)
	end
end

function update()
	scheduleNextRefresh()
	requestRefresh("periodic")
end

function onConfigChanged()
	local previousConfigKey = configKey
	applySettings()
	local configurationChanged = previousConfigKey ~= configKey
	if configurationChanged then
		configGeneration += 1
		lastData = nil
		lastUpdatedEpoch = nil
		lastUpdatedLabel = nil
		codexbarVersion = nil
		versionChecked = false
	end
	scheduleNextRefresh()
	if configurationChanged and loading then
		publish("loading", nil, nil, nil)
	end
	requestRefresh("config")
end

function onIpc(event, payload)
	if event == "refresh" then
		requestRefresh("ipc", payload)
	elseif event == "self-test" then
		runFixtureSelfTest(payload)
	else
		noctalia.log(`codex_usage: unknown service event '{event}'`)
	end
end

noctalia.state.watch(COMMAND_KEY, function(command)
	local action = if type(command) == "table" then command.action else command
	if action == "refresh" then
		requestRefresh("manual")
	end
end)

applySettings()
scheduleNextRefresh()
local previousStatus = noctalia.state.get(STATUS_KEY)
if type(previousStatus) == "table" and previousStatus.config_key == configKey then
	lastData = previousStatus.data
	lastUpdatedEpoch = previousStatus.last_updated_epoch
	lastUpdatedLabel = previousStatus.last_updated_label
	if type(lastData) == "table" then
		codexbarVersion = lastData.codexbar_version
		versionChecked = codexbarVersion ~= nil
	end
end
requestRefresh("startup")
