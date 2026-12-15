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

local function findPeripheral(peripheralType, preferred)
    if preferred and preferred ~= "" and peripheral.isPresent(preferred)
        and peripheral.getType(preferred) == peripheralType then
        return peripheral.wrap(preferred), preferred
    end
    if not preferred or preferred == "" then
        for _, name in ipairs(peripheral.getNames()) do
            if peripheral.getType(name) == peripheralType then
                return peripheral.wrap(name), name
            end
        end
    end
    return nil, nil
end

local pages = {
    {
        id = "ACCESS",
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
        id = "REACTOR",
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
        id = "AUTO",
        title = "AUTOMATIC CONTROL",
        description = "Calculated burn-rate setpoint from temperature, resources and power demand.",
        fields = {
            {label="Auto control enabled on startup", path={"autoEnabled"}, kind="toggle"},
            {label="Target temperature (C)", path={"autoTargetTemperature"}, kind="number", min=0, max=100000, step=10},
            {label="Temperature deadband (C)", path={"autoDeadband"}, kind="number", min=0, max=100000, step=1},
            {label="Temperature control gain", path={"autoTemperatureGain"}, kind="number", min=0.0001, max=1, step=0.001},
            {label="Manual burn-rate step", path={"burnStep"}, kind="number", min=0.001, max=100000, step=0.05},
            {label="Automatic controller interval (s)", path={"autoInterval"}, kind="number", min=0.1, max=60, step=0.1},
        }
    },
    {
        id = "AUDIO",
        title = "ALARM AND AUDIO",
        description = "DFPWM alarm sound and speaker peripheral.",
        fields = {
            {label="Alarm sound file", path={"alarmFile"}, kind="text", maxLength=64},
            {label="Speaker peripheral", path={"speaker"}, kind="peripheral", peripheralType="speaker", autoLabel="AUTO DETECT"},
            {label="Alarm repeat count", path={"alarmRepeats"}, kind="number", min=1, max=20, step=1},
        }
    },
    {
        id = "SYSTEM",
        title = "SYSTEM AND UPDATES",
        description = "Polling intervals, display refresh and logging.",
        fields = {
            {label="Enable automatic updates", path={"update"}, kind="toggle"},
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
    config.infoInterval = tonumber(config.infoInterval) or 5
    config.pinLockoutSeconds = tonumber(config.pinLockoutSeconds) or 30
    config.maxPinAttempts = tonumber(config.maxPinAttempts) or 5
    config.maxTemperature = tonumber(config.maxTemperature) or 950
    config.autoTargetTemperature = tonumber(config.autoTargetTemperature) or 650
    config.minFuel = tonumber(config.minFuel) or 0.1
    config.minCoolant = tonumber(config.minCoolant) or 0.2
    config.maxWaste = tonumber(config.maxWaste) or 0.9
    config.maxDamage = tonumber(config.maxDamage) or 0
    config.burnStep = tonumber(config.burnStep) or 0.1
    config.autoTemperatureGain = tonumber(config.autoTemperatureGain) or 0.01
    config.alarmRepeats = tonumber(config.alarmRepeats) or 2
    config.alarmFile = config.alarmFile or "SCADA/alarm2.dfpwm"
    config.logFile = config.logFile or "SCADA/events.log"
end

normalizeConfig()

local function displayValue(field)
    if field.kind == "pin" then return config.pin and "SET (HASHED)" or "NOT SET" end
    local value = getPath(field.path)
    if field.kind == "toggle" then return value and "ON" or "OFF" end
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
            {numeric=true, maxLength=8, mask=true}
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
    if field.path and field.path[1] == "autoTargetTemperature" then
        maximum = math.min(maximum, tonumber(config.maxTemperature) or maximum)
    end

    local value, accepted = ui.textInput(
        "EDIT SETTING",
        field.label .. "  |  allowed: " .. tostring(field.min or "any") ..
            " .. " .. tostring(maximum or "any"),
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
    ui.label(4, 7, "Keycards, PIN, reactor limits, target temperature,", ui.theme.text)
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
    ui.status("UP/DOWN select  |  ENTER edit  |  LEFT/RIGHT change page", ui.theme.blue)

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
        elseif event == "mouse_click" then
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
                if config.autoTargetTemperature > config.maxTemperature then
                    config.autoTargetTemperature = config.maxTemperature
                end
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
    if event == "mouse_click" then action = ui.getButton(b, d) end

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