local ui = dofile("/SCADA/ui.lua")
local CONFIG_PATH = "/SCADA/config.lua"
local config = dofile(CONFIG_PATH)
dofile("/SCADA/sha256.lua")

local function saveConfig()
    local file = fs.open(CONFIG_PATH, "w")
    if not file then error("Cannot write " .. CONFIG_PATH) end
    file.write("return " .. textutils.serialize(config))
    file.close()
end

local function getPath(path)
    local value = config
    for _, key in ipairs(path) do
        if type(value) ~= "table" then return nil end
        value = value[key]
    end
    return value
end

local function setPath(path, value)
    local target = config
    for i = 1, #path - 1 do
        local key = path[i]
        target[key] = target[key] or {}
        target = target[key]
    end
    target[path[#path]] = value
end

local function listPeripherals(peripheralType)
    local result = {}
    for _, name in ipairs(peripheral.getNames()) do
        local kind = peripheral.getType(name)
        if not peripheralType or kind == peripheralType then
            result[#result + 1] = {
                label = name .. "  [" .. tostring(kind or "unknown") .. "]",
                value = name
            }
        end
    end
    table.sort(result, function(a, b) return a.value < b.value end)
    return result
end

local pages = {
    {
        title = "ACCESS CONTROL",
        description = "Ed25519-signed keycards, role-based control and operator PIN.",
        fields = {
            {label="Enable CC: Keycards", path={"keycards","enabled"}, kind="toggle"},
            {label="Card encoder", path={"keycards","encoder"}, kind="peripheral", peripheralType="card_encoder"},
            {label="RFID reader", path={"keycards","reader"}, kind="peripheral", peripheralType="rfid_reader", autoLabel="ANY READER"},
            {label="Bind new cards to a player", path={"keycards","bindToPlayer"}, kind="toggle"},
            {label="Reader pulse duration (s)", path={"keycards","accessSeconds"}, kind="number", min=1, max=10, step=1},
            {label="Change operator PIN", kind="pin"},
            {label="Maximum failed PIN attempts", path={"maxPinAttempts"}, kind="number", min=1, max=20, step=1},
            {label="PIN lockout duration (s)", path={"pinLockoutSeconds"}, kind="number", min=1, max=3600, step=5},
        }
    },
    {
        title = "REACTOR SAFETY",
        description = "Logic adapter and automatic SCRAM thresholds.",
        fields = {
            {label="Reactor logic adapter", path={"reactor"}, kind="peripheral_any"},
            {label="Maximum temperature (C)", path={"maxTemperature"}, kind="number", min=100, max=100000, step=25},
            {label="Minimum fuel fraction", path={"minFuel"}, kind="number", min=0, max=1, step=0.01},
            {label="Minimum coolant fraction", path={"minCoolant"}, kind="number", min=0, max=1, step=0.01},
            {label="Maximum waste fraction", path={"maxWaste"}, kind="number", min=0, max=1, step=0.01},
            {label="Maximum damage fraction", path={"maxDamage"}, kind="number", min=0, max=1, step=0.01},
        }
    },
    {
        title = "AUTOMATIC CONTROL",
        description = "Demand balancing, steam buffers and independent resource derating.",
        fields = {
            {label="Auto control enabled on startup", path={"autoEnabled"}, kind="toggle"},
            {label="AUTO loop interval (s)", path={"autoInterval"}, kind="number", min=0.1, max=60, step=0.1},
            {label="Minimum time between burn changes (s)", path={"autoActionInterval"}, kind="number", min=0.1, max=60, step=0.1},
            {label="Input smoothing factor", path={"autoFilterAlpha"}, kind="number", min=0.05, max=1, step=0.01},
            {label="Maximum burn change per cycle", path={"autoMaxChangePercent"}, kind="number", min=0.002, max=0.2, step=0.001},
            {label="Burn-rate deadband", path={"autoDeadbandPercent"}, kind="number", min=0, max=0.1, step=0.001},
            {label="Minimum normal burn rate", path={"autoMinimumBurnPercent"}, kind="number", min=0, max=0.5, step=0.01},
            {label="Manual burn-rate adjustment step", path={"burnStep"}, kind="choice",
                options={{label="1 mB/t",value=1},{label="2 mB/t",value=2},{label="5 mB/t",value=5},
                    {label="10 mB/t",value=10},{label="20 mB/t",value=20},{label="50 mB/t",value=50}}},
            {label="Steam buffer high threshold", path={"autoSteamBufferHigh"}, kind="number", min=0.01, max=0.99, step=0.01},
            {label="Steam buffer low threshold", path={"autoSteamBufferLow"}, kind="number", min=0, max=0.98, step=0.01},
            {label="Steam buffer target", path={"autoSteamBufferTarget"}, kind="number", min=0, max=0.99, step=0.01},
            {label="Steam production reserve", path={"autoSteamMargin"}, kind="number", min=0, max=1, step=0.01},
            {label="Electrical generation reserve", path={"autoEnergyMargin"}, kind="number", min=0, max=1, step=0.01},
            {label="Target storage charge", path={"autoStorageTarget"}, kind="number", min=0.05, max=0.95, step=0.01},
            {label="Storage influence gain", path={"autoStorageGain"}, kind="number", min=0, max=1, step=0.01},
            {label="Coolant derating threshold", path={"autoCoolantWarn"}, kind="number", min=0.01, max=0.99, step=0.01},
            {label="Fuel derating threshold", path={"autoFuelWarn"}, kind="number", min=0.01, max=0.99, step=0.01},
            {label="Waste derating threshold", path={"autoWasteWarn"}, kind="number", min=0.01, max=0.99, step=0.01},
            {label="Heated coolant derating threshold", path={"autoHeatedCoolantWarn"}, kind="number", min=0.01, max=0.99, step=0.01},
            {label="Emergency coolant reserve threshold", path={"autoEmergencyCoolantWarn"}, kind="number", min=0.01, max=0.99, step=0.01},
            {label="Turbine steam relief threshold", path={"autoHighSteamPercent"}, kind="number", min=0.01, max=0.99, step=0.01},
        }
    },
    {
        title = "ALARM AND AUDIO",
        description = "DFPWM alarm sound and speaker peripheral.",
        fields = {
            {label="Alarm sound file", path={"alarmFile"}, kind="text", maxLength=64},
            {label="Speaker peripheral", path={"speaker"}, kind="peripheral", peripheralType="speaker", autoLabel="AUTO DETECT"},
            {label="Alarm repeat count", path={"alarmRepeats"}, kind="number", min=1, max=20, step=1},
        }
    },
    {
        title = "SYSTEM AND UPDATES",
        description = "Polling intervals, display refresh and logging.",
        fields = {
            {label="Enable automatic updates", path={"update"}, kind="toggle"},
            {label="Update source", path={"updateSource"}, kind="choice",
                options={{label="GitHub",value="github"},{label="jsDelivr",value="jsdelivr"}}},
            {label="Startup power profile", path={"powerMode"}, kind="choice",
                options={{label="AUTO",value="AUTO"},{label="ECONOMY",value="ECONOMY"},{label="PEAK",value="PEAK"}}},
            {label="Safety polling interval (s)", path={"safetyInterval"}, kind="number", min=0.05, max=10, step=0.05},
            {label="Monitor refresh interval (s)", path={"uiRefreshRate"}, kind="number", min=0.05, max=10, step=0.05},
            {label="Telemetry timeout (s)", path={"telemetryTimeout"}, kind="number", min=0.2, max=60, step=0.1},
            {label="Extended sensor refresh (s)", path={"infoInterval"}, kind="number", min=1, max=60, step=1},
            {label="Monitor text scale", path={"textScale"}, kind="number", min=0.5, max=5, step=0.1},
            {label="Log file path", path={"logFile"}, kind="text", maxLength=64},
            {label="Maximum active log size (bytes)", path={"maxLogBytes"}, kind="number", min=4096, max=1048576, step=4096},
        }
    }
}

local function normalizeConfig()
    config.keycards = config.keycards or {}
    local kc = config.keycards
    kc.enabled = kc.enabled == true
    kc.encoder = kc.encoder or ""
    kc.reader = kc.reader or ""
    kc.bindToPlayer = kc.bindToPlayer == true
    kc.accessSeconds = tonumber(kc.accessSeconds) or 3

    config.autoEnabled = config.autoEnabled == true
    config.speaker = config.speaker or ""
    config.update = config.update ~= false
    config.safetyInterval = tonumber(config.safetyInterval) or 0.2
    config.telemetryTimeout = tonumber(config.telemetryTimeout) or 2
    config.uiRefreshRate = tonumber(config.uiRefreshRate) or 0.25
    config.textScale = tonumber(config.textScale) or 0.5
    config.maxLogBytes = tonumber(config.maxLogBytes) or 32768
    config.infoInterval = tonumber(config.infoInterval) or 5
    config.pinLockoutSeconds = tonumber(config.pinLockoutSeconds) or 30
    config.maxPinAttempts = tonumber(config.maxPinAttempts) or 5
    config.maxTemperature = tonumber(config.maxTemperature) or 950
    config.minFuel = tonumber(config.minFuel) or 0.1
    config.minCoolant = tonumber(config.minCoolant) or 0.2
    config.maxWaste = tonumber(config.maxWaste) or 0.9
    config.maxDamage = tonumber(config.maxDamage) or 0
    local burnSteps = {1, 2, 5, 10, 20, 50}
    local configuredBurnStep = tonumber(config.burnStep) or 1
    local nearestBurnStep, nearestDistance = burnSteps[1], math.huge
    for _, step in ipairs(burnSteps) do
        local distance = math.abs(configuredBurnStep - step)
        if distance < nearestDistance then
            nearestBurnStep, nearestDistance = step, distance
        end
    end
    config.burnStep = nearestBurnStep
    config.autoInterval = tonumber(config.autoInterval) or 1
    config.autoActionInterval = tonumber(config.autoActionInterval) or 2
    config.autoFilterAlpha = tonumber(config.autoFilterAlpha) or 0.35
    config.autoMaxChangePercent = tonumber(config.autoMaxChangePercent) or 0.02
    config.autoDeadbandPercent = tonumber(config.autoDeadbandPercent) or 0.02
    config.autoMinimumBurnPercent = tonumber(config.autoMinimumBurnPercent) or 0.10
    config.autoSteamBufferHigh = math.max(0.01, math.min(0.99, tonumber(config.autoSteamBufferHigh) or 0.85))
    config.autoSteamBufferLow = math.max(0, math.min(config.autoSteamBufferHigh - 0.01,
        tonumber(config.autoSteamBufferLow) or 0.25))
    config.autoSteamBufferTarget = math.max(config.autoSteamBufferLow, math.min(config.autoSteamBufferHigh,
        tonumber(config.autoSteamBufferTarget) or 0.55))
    config.autoSteamMargin = tonumber(config.autoSteamMargin) or 0.08
    config.autoEnergyMargin = tonumber(config.autoEnergyMargin) or 0.12
    config.autoStorageTarget = tonumber(config.autoStorageTarget) or 0.70
    config.autoStorageGain = tonumber(config.autoStorageGain) or 0.35
    config.autoCoolantWarn = tonumber(config.autoCoolantWarn) or 0.35
    config.autoFuelWarn = tonumber(config.autoFuelWarn) or 0.25
    config.autoWasteWarn = tonumber(config.autoWasteWarn) or 0.75
    config.autoHeatedCoolantWarn = tonumber(config.autoHeatedCoolantWarn) or 0.85
    config.autoEmergencyCoolantWarn = tonumber(config.autoEmergencyCoolantWarn) or 0.35
    config.autoHighSteamPercent = tonumber(config.autoHighSteamPercent) or 0.85
    config.updateSource = config.updateSource == "github" and "github" or "jsdelivr"
    config.powerMode = string.upper(tostring(config.powerMode or "AUTO"))
    if config.powerMode ~= "AUTO" and config.powerMode ~= "ECONOMY" and config.powerMode ~= "PEAK" then
        config.powerMode = "AUTO"
    end
    config.autoTargetTemperature = nil
    config.autoDeadband = nil
    config.autoTemperatureGain = nil
    config.autoStorageHigh = nil
    config.autoStorageLow = nil
    config.alarmRepeats = tonumber(config.alarmRepeats) or 2
    config.alarmFile = config.alarmFile or "SCADA/alarm2.dfpwm"
    config.logFile = config.logFile or "SCADA/events.log"
end

normalizeConfig()

local function displayValue(field)
    if field.kind == "pin" then return config.pin and "SET (HASHED)" or "NOT SET" end
    local value = getPath(field.path)
    if field.kind == "toggle" then return value and "ON" or "OFF" end
    if field.kind == "choice" then
        for _, option in ipairs(field.options or {}) do
            if tostring(option.value) == tostring(value) then return option.label end
        end
        return tostring(value or "NOT SET")
    end
    if field.kind == "peripheral" or field.kind == "peripheral_any" then
        if value == nil or value == "" then return field.autoLabel or "AUTO DETECT" end
        return tostring(value)
    end
    if value == nil then return "NOT SET" end
    return tostring(value)
end

local function editField(field)
    if field.kind == "pin" then
        local value, accepted = ui.textInput(
            "CHANGE OPERATOR PIN",
            "Enter a new numeric PIN (4-8 digits).",
            "",
            {numeric=true, integer=true, maxLength=8, mask=true}
        )
        if accepted then
            if #value < 4 then
                ui.message("INVALID PIN", "The PIN must contain at least 4 digits.", ui.theme.red)
                return
            end
            config.pin = sha256(value)
        end
        return
    end

    if field.kind == "choice" then
        local value, accepted = ui.selectList("CHANGE SETTING", field.label,
            field.options or {}, getPath(field.path), false)
        if accepted then setPath(field.path, value) end
        return
    end

    if field.kind == "toggle" then
        local current = getPath(field.path) == true and "on" or "off"
        local value, accepted = ui.selectList(
            "CHANGE SETTING",
            field.label,
            {
                {label="ENABLED", value="on"},
                {label="DISABLED", value="off"}
            },
            current,
            false
        )
        if accepted then setPath(field.path, value == "on") end
        return
    end

    if field.kind == "peripheral" or field.kind == "peripheral_any" then
        local options = {
            {label=field.autoLabel or "AUTO DETECT", value=""}
        }
        local detected = listPeripherals(field.kind == "peripheral_any" and nil or field.peripheralType)
        for _, item in ipairs(detected) do options[#options + 1] = item end

        local current = tostring(getPath(field.path) or "")
        local found = current == ""
        for _, item in ipairs(options) do
            if tostring(item.value) == current then found = true break end
        end
        if not found then
            options[#options + 1] = {label="CURRENT: " .. current .. " (NOT DETECTED)", value=current}
        end

        local value, accepted = ui.selectList(
            "SELECT PERIPHERAL",
            field.label .. "  |  " .. tostring(#detected) .. " detected",
            options,
            current,
            true
        )
        if accepted then setPath(field.path, value or "") end
        return
    end

    local current = getPath(field.path)
    local numeric = field.kind == "number"
    local maximum = field.max

    local value, accepted = ui.textInput(
        "EDIT SETTING",
        field.label .. "  |  allowed: " .. tostring(field.min or "any") ..
            " .. " .. tostring(maximum or "any") ..
            (numeric and field.step and ("  |  step: " .. tostring(field.step)) or ""),
        tostring(current or ""),
        {
            numeric=numeric,
            maxLength=field.maxLength or (numeric and 12 or 64)
        }
    )
    if not accepted then return end

    if numeric then
        local number = tonumber(value)
        if not number or number < field.min or number > maximum then
            ui.message("INVALID VALUE", "Value must be between " ..
                tostring(field.min) .. " and " .. tostring(maximum) .. ".", ui.theme.red)
            return
        end
        if field.step and field.step > 0 then
            local base = tonumber(field.min) or 0
            number = base + math.floor((number - base) / field.step + 0.5) * field.step
            number = math.max(field.min, math.min(maximum, tonumber(string.format("%.6f", number))))
        end
        local key = field.path and field.path[#field.path]
        if key == "safetyInterval" and number >= config.telemetryTimeout then
            ui.message("INVALID INTERVAL", "Safety polling interval must be shorter than telemetry timeout.", ui.theme.red)
            return
        elseif key == "telemetryTimeout" and number <= config.safetyInterval then
            ui.message("INVALID INTERVAL", "Telemetry timeout must be longer than the safety polling interval.", ui.theme.red)
            return
        elseif key == "autoSteamBufferHigh" and number <= config.autoSteamBufferLow then
            ui.message("INVALID THRESHOLD", "Steam high threshold must be above the low threshold.", ui.theme.red)
            return
        elseif key == "autoSteamBufferLow" and number >= config.autoSteamBufferHigh then
            ui.message("INVALID THRESHOLD", "Steam low threshold must be below the high threshold.", ui.theme.red)
            return
        elseif key == "autoSteamBufferTarget"
            and (number < config.autoSteamBufferLow or number > config.autoSteamBufferHigh) then
            ui.message("INVALID THRESHOLD", "Steam target must stay between low and high thresholds.", ui.theme.red)
            return
        elseif key == "autoSteamBufferLow" and config.autoSteamBufferTarget < number then
            ui.message("INVALID THRESHOLD", "Low threshold cannot exceed the current steam target.", ui.theme.red)
            return
        elseif key == "autoSteamBufferHigh" and config.autoSteamBufferTarget > number then
            ui.message("INVALID THRESHOLD", "High threshold cannot be below the current steam target.", ui.theme.red)
            return
        end
        setPath(field.path, number)
    else
        setPath(field.path, value)
    end
end

local function drawLanding()
    ui.clear()
    local w, h = term.getSize()
    ui.title("MEKANISM FISSION SCADA  /  SYSTEM CONFIGURATION")
    ui.panel(2, 3, w - 2, h - 5, "OPTIONAL COMMISSIONING")

    ui.label(4, 5, "Configure the entire SCADA system from this interface.", ui.theme.cyan)
    ui.label(4, 7, "Keycards, reactor safety, AUTO demand control,", ui.theme.text)
    ui.label(4, 8, "alarms, update policy, polling and logging.", ui.theme.text)
    ui.label(4, 10, "No changes are applied until you press SAVE.", ui.theme.textDark)

    if config.systemSetupPrompted == true then
        ui.button(4, h - 3, 18, "OPEN SETTINGS", ui.theme.green, true, "OPEN")
        ui.button(w - 18, h - 3, 14, "EXIT", ui.theme.red, true, "EXIT")
        ui.status("Manual configuration  |  current values loaded", ui.theme.blue)
    else
        ui.button(4, h - 3, 18, "CONFIGURE NOW", ui.theme.green, true, "OPEN")
        ui.button(w - 22, h - 3, 18, "SKIP SETUP", ui.theme.gray, true, "SKIP")
        ui.status("First start  |  setup is optional", ui.theme.blue)
    end
end

local function drawSettings(pageIndex, scroll, selectedField)
    local page = pages[pageIndex]
    local w, h = term.getSize()
    ui.clear()
    ui.title("MEKANISM FISSION SCADA  /  SYSTEM SETUP")

    local tabs = {
        {"ACCESS", 8, "TAB:1"},
        {"REACTOR", 9, "TAB:2"},
        {"AUTO", 7, "TAB:3"},
        {"AUDIO", 7, "TAB:4"},
        {"SYSTEM", 8, "TAB:5"}
    }
    local x = 2
    for i, tab in ipairs(tabs) do
        ui.button(x, 2, tab[2], tab[1], i == pageIndex and ui.theme.blue or ui.theme.gray, true, tab[3])
        x = x + tab[2] + 1
    end

    ui.panel(2, 3, w - 2, h - 5, page.title)
    ui.label(4, 4, page.description, ui.theme.textDark)

    local visible = math.max(1, h - 11)
    local maxScroll = math.max(0, #page.fields - visible)
    scroll = math.max(0, math.min(maxScroll, scroll))
    selectedField = math.max(1, math.min(#page.fields, selectedField or 1))

    for i = 1, math.min(visible, #page.fields - scroll) do
        local index = i + scroll
        local field = page.fields[index]
        local line = field.label .. "  :  " .. displayValue(field)
        ui.button(4, 4 + i, w - 8, line,
            index == selectedField and colors.blue or ui.theme.panelDark,
            true, "FIELD:" .. tostring(index))
    end

    ui.button(2, h - 4, 7, "UP", ui.theme.gray, scroll > 0, "SCROLL_UP")
    ui.button(10, h - 4, 7, "DOWN", ui.theme.gray, scroll < maxScroll, "SCROLL_DOWN")
    ui.label(19, h - 4, "PAGE " .. tostring(pageIndex) .. "/" .. tostring(#pages), ui.theme.textDark)

    ui.button(2, h - 2, 7, "PREV", ui.theme.gray, pageIndex > 1, "PAGE_PREV")
    ui.button(10, h - 2, 7, "NEXT", ui.theme.blue, pageIndex < #pages, "PAGE_NEXT")
    ui.button(18, h - 2, 7, "CARD", ui.theme.orange, true, "CARD_TOOL")
    ui.button(26, h - 2, 7, "MON", ui.theme.blue, true, "DISPLAYS")
    ui.button(w - 19, h - 2, 8, "CANCEL", ui.theme.red, true, "CANCEL")
    ui.button(w - 10, h - 2, 9, "SAVE", ui.theme.green, true, "SAVE")
    ui.status("Touch/click selects  |  ENTER edits  |  arrows navigate", ui.theme.blue)

    return visible, maxScroll, selectedField
end

local function runChild(path, title)
    local ok, result = pcall(shell.run, path)
    if not ok or result == false then
        ui.message(title or "SETUP ERROR", tostring(ok and "Child setup returned an error." or result), ui.theme.red)
    end
    config = dofile(CONFIG_PATH)
    normalizeConfig()
end

local function editSettings()
    local pageIndex, scroll, selectedField = 1, 0, 1
    local keyCodes = keys or {}

    while true do
        local visible, maxScroll
        visible, maxScroll, selectedField = drawSettings(pageIndex, scroll, selectedField)
        local event, a, b, d = os.pullEvent()

        if event == "key" then
            if a == keyCodes.up then
                selectedField = math.max(1, selectedField - 1)
                if selectedField <= scroll then scroll = selectedField - 1 end
            elseif a == keyCodes.down then
                selectedField = math.min(#pages[pageIndex].fields, selectedField + 1)
                if selectedField > scroll + visible then scroll = selectedField - visible end
            elseif a == keyCodes.pageUp then
                selectedField = math.max(1, selectedField - visible)
                scroll = math.max(0, scroll - visible)
            elseif a == keyCodes.pageDown then
                selectedField = math.min(#pages[pageIndex].fields, selectedField + visible)
                scroll = math.min(maxScroll, scroll + visible)
            elseif a == keyCodes.enter then
                editField(pages[pageIndex].fields[selectedField])
            elseif a == keyCodes.left then
                pageIndex = math.max(1, pageIndex - 1)
                scroll, selectedField = 0, 1
            elseif a == keyCodes.right then
                pageIndex = math.min(#pages, pageIndex + 1)
                scroll, selectedField = 0, 1
            elseif a == keyCodes.escape then
                config = dofile(CONFIG_PATH)
                normalizeConfig()
                return false
            end
        elseif event == "mouse_click" or event == "monitor_touch" then
            local action = ui.getButton(b, d)
            if action and action:sub(1, 4) == "TAB:" then
                pageIndex = math.max(1, math.min(#pages, tonumber(action:sub(5)) or 1))
                scroll, selectedField = 0, 1
            elseif action == "PAGE_PREV" then
                pageIndex = math.max(1, pageIndex - 1)
                scroll, selectedField = 0, 1
            elseif action == "PAGE_NEXT" then
                pageIndex = math.min(#pages, pageIndex + 1)
                scroll, selectedField = 0, 1
            elseif action == "SCROLL_UP" then
                scroll = math.max(0, scroll - visible)
                selectedField = math.max(1, math.min(#pages[pageIndex].fields, scroll + 1))
            elseif action == "SCROLL_DOWN" then
                scroll = math.min(maxScroll, scroll + visible)
                selectedField = math.max(1, math.min(#pages[pageIndex].fields, scroll + 1))
            elseif action == "CARD_TOOL" then
                runChild("/SCADA/cardConfigurator.lua", "CARD CONFIGURATION ERROR")
            elseif action == "DISPLAYS" then
                runChild("/SCADA/setup_scenario/monitor_setup.lua", "MONITOR SETUP ERROR")
            elseif action == "CANCEL" then
                config = dofile(CONFIG_PATH)
                normalizeConfig()
                return false
            elseif action == "SAVE" then
                config.systemSetupPrompted = true
                saveConfig()
                ui.message("CONFIGURATION SAVED", "System settings were saved to /SCADA/config.lua.", ui.theme.green)
                return true
            elseif action and action:sub(1, 6) == "FIELD:" then
                local index = tonumber(action:sub(7))
                if index and pages[pageIndex].fields[index] then
                    selectedField = index
                    editField(pages[pageIndex].fields[index])
                end
            end
        end
    end
end

while true do
    drawLanding()
    local event, a, b, d = os.pullEvent()
    local action
    if event == "mouse_click" or event == "monitor_touch" then action = ui.getButton(b, d) end

    if (action == "OPEN") or (event == "key" and a == (keys or {}).enter) then
        if editSettings() then return end
    elseif action == "SKIP" then
        config.systemSetupPrompted = true
        saveConfig()
        ui.message("SETUP SKIPPED", "Defaults were preserved. Run system_setup.lua later to configure the installation.", ui.theme.green)
        return
    elseif action == "EXIT" or (event == "key" and a == (keys or {}).escape) then
        return
    end
end