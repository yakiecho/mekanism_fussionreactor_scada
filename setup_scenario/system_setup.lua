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
        description = "PIN login and CC: Keycards permissions.",
        fields = {
            {label="Enable CC: Keycards", path={"keycards","enabled"}, kind="toggle"},
            {label="Card encoder", path={"keycards","encoder"}, kind="peripheral", peripheralType="card_encoder"},
            {label="RFID reader", path={"keycards","reader"}, kind="peripheral", peripheralType="rfid_reader", autoLabel="ANY READER"},
            {label="Trusted issuer ID", path={"keycards","issuer"}, kind="issuer"},
            {label="Issuer display name", path={"keycards","issuerName"}, kind="text", maxLength=40},
            {label="Encoder device name", path={"keycards","deviceName"}, kind="text", maxLength=40},
            {label="Encoder description", path={"keycards","deviceDescription"}, kind="text", maxLength=64},
            {label="Application data key", path={"keycards","applicationKey"}, kind="text", maxLength=32},
            {label="Application value", path={"keycards","applicationValue"}, kind="text", maxLength=40},
            {label="Role data key", path={"keycards","roleKey"}, kind="text", maxLength=32},
            {label="Default card role", path={"keycards","defaultRole"}, kind="text", maxLength=24},
            {label="Allowed card roles", path={"keycards","allowedRoles"}, kind="roles"},
            {label="Bind cards to a player", path={"keycards","bindToPlayer"}, kind="toggle"},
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
        description = "Target temperature and burn-rate adjustment steps.",
        fields = {
            {label="Auto control enabled on startup", path={"autoEnabled"}, kind="toggle"},
            {label="Target temperature (C)", path={"autoTargetTemperature"}, kind="number", min=0, max=100000, step=10},
            {label="Temperature deadband (C)", path={"autoDeadband"}, kind="number", min=0, max=100000, step=1},
            {label="Automatic burn-rate step", path={"autoBurnStep"}, kind="number", min=0.001, max=100000, step=0.05},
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
    kc.issuer = kc.issuer or ""
    kc.issuerName = kc.issuerName or "Mekanism SCADA"
    kc.deviceName = kc.deviceName or "SCADA Keycard Encoder"
    kc.deviceDescription = kc.deviceDescription or "Operator access card encoder"
    kc.applicationKey = kc.applicationKey or "application"
    kc.applicationValue = kc.applicationValue or "mekanism_scada"
    kc.roleKey = kc.roleKey or "role"
    kc.defaultRole = kc.defaultRole or "operator"
    kc.allowedRoles = kc.allowedRoles or {"operator"}
    kc.bindToPlayer = kc.bindToPlayer == true
    kc.accessSeconds = tonumber(kc.accessSeconds) or 3

    config.pinLockoutSeconds = tonumber(config.pinLockoutSeconds) or 30
    config.maxPinAttempts = tonumber(config.maxPinAttempts) or 5
    config.maxTemperature = tonumber(config.maxTemperature) or 950
    config.autoTargetTemperature = tonumber(config.autoTargetTemperature) or 650
    config.minFuel = tonumber(config.minFuel) or 0.1
    config.minCoolant = tonumber(config.minCoolant) or 0.2
    config.maxWaste = tonumber(config.maxWaste) or 0.9
    config.maxDamage = tonumber(config.maxDamage) or 0
    config.burnStep = tonumber(config.burnStep) or 0.1
    config.autoBurnStep = tonumber(config.autoBurnStep) or 0.1
    config.alarmRepeats = tonumber(config.alarmRepeats) or 2
    config.alarmFile = config.alarmFile or "SCADA/alarm2.dfpwm"
    config.logFile = config.logFile or "SCADA/events.log"
end

normalizeConfig()

local function formatValue(field)
    if field.kind == "pin" then return config.pin and "SET (HASHED)" or "NOT SET" end
    local value = getPath(field.path)
    if field.kind == "toggle" then return value and "ON" or "OFF" end
    if field.kind == "peripheral" or field.kind == "peripheral_any" then
        if value == nil or value == "" then return field.autoLabel or "AUTO DETECT" end
    end
    if field.kind == "roles" then
        return table.concat(value or {}, ", ")
    end
    if type(value) == "number" then
        if value < 1 then return string.format("%.3f", value) end
        return tostring(value)
    end
    return tostring(value or "")
end

local function editPin()
    local first, accepted = ui.textInput("OPERATOR PIN", "Enter a new PIN (4-8 digits)", "", {
        numeric = true,
        maxLength = 8,
        mask = true
    })
    if not accepted then return end
    if not first:match("^%d%d%d%d%d?%d?%d?%d?$") then
        ui.message("INVALID PIN", "PIN must contain 4 to 8 digits.", ui.theme.red)
        return
    end

    local second, confirmed = ui.textInput("CONFIRM PIN", "Enter the same PIN again", "", {
        numeric = true,
        maxLength = 8,
        mask = true
    })
    if not confirmed then return end
    if first ~= second then
        ui.message("PIN MISMATCH", "The two PIN entries do not match.", ui.theme.red)
        return
    end

    config.pin = sha256(first)
    ui.message("PIN UPDATED", "The operator PIN hash has been saved in the staged configuration.", ui.theme.green)
end

local function editIssuer()
    local kc = config.keycards
    local encoder = findPeripheral("card_encoder", kc.encoder)
    if encoder then
        local ok, issuer = pcall(encoder.getIssuer)
        if ok and issuer ~= nil then
            kc.issuer = tostring(issuer)
            ui.message("ISSUER READ", "Trusted issuer ID updated from the connected encoder.", ui.theme.green)
            return
        end
    end

    local value, accepted = ui.textInput("TRUSTED ISSUER", "Enter the issuer ID manually", kc.issuer, {
        maxLength = 64
    })
    if accepted then kc.issuer = value end
end

local function editField(field)
    if field.kind == "toggle" then
        setPath(field.path, not getPath(field.path))
        return
    end

    if field.kind == "pin" then
        editPin()
        return
    end

    if field.kind == "issuer" then
        editIssuer()
        return
    end

    if field.kind == "roles" then
        local options = {"operator", "administrator", "engineer", "maintenance", "supervisor"}
        for _, role in ipairs(getPath(field.path) or {}) do
            local exists = false
            for _, item in ipairs(options) do if item == role then exists = true break end end
            if not exists then options[#options + 1] = role end
        end
        local selected, accepted = ui.multiSelect(
            "CARD ROLES",
            "Select roles allowed to unlock the operator panel",
            options,
            getPath(field.path)
        )
        if accepted then
            if #selected == 0 then
                ui.message("NO ROLES SELECTED", "At least one card role must be allowed.", ui.theme.orange)
            else
                setPath(field.path, selected)
            end
        end
        return
    end

    if field.kind == "peripheral" or field.kind == "peripheral_any" then
        local options = {
            {label=field.autoLabel or "AUTO DETECT", value=""}
        }
        local detected = listPeripherals(field.peripheralType)
        if field.kind == "peripheral_any" then detected = listPeripherals(nil) end
        for _, item in ipairs(detected) do options[#options + 1] = item end

        local current = tostring(getPath(field.path) or "")
        local found = current == ""
        for _, item in ipairs(options) do
            if tostring(item.value) == current then found = true break end
        end
        if not found then
            options[#options + 1] = {label="Current: " .. current .. " (not detected)", value=current}
        end

        local value, accepted = ui.selectList(
            "SELECT PERIPHERAL",
            field.label .. "  |  detected devices",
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
            numeric = numeric,
            maxLength = field.maxLength or (numeric and 12 or 64)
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

local function applyEncoderSettings()
    local kc = config.keycards
    local encoder = findPeripheral("card_encoder", kc.encoder)
    if not encoder then return end

    local calls = {
        {"setIssuerName", kc.issuerName},
        {"setDeviceName", kc.deviceName},
        {"setDeviceDescription", kc.deviceDescription}
    }

    for _, item in ipairs(calls) do
        if type(encoder[item[1]]) == "function" then
            local ok, err = pcall(encoder[item[1]], item[2])
            if not ok then
                ui.message("ENCODER SETTING FAILED", item[1] .. ": " .. tostring(err), ui.theme.orange)
            end
        end
    end

    if type(encoder.getIssuer) == "function" then
        local ok, issuer = pcall(encoder.getIssuer)
        if ok and issuer ~= nil then kc.issuer = tostring(issuer) end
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

local function drawSettings(pageIndex, scroll)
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

    for i = 1, math.min(visible, #page.fields - scroll) do
        local index = i + scroll
        local field = page.fields[index]
        local line = field.label .. "  :  " .. formatValue(field)
        ui.button(4, 4 + i, w - 8, line, ui.theme.panelDark, true, "FIELD:" .. tostring(index))
    end

    ui.button(2, h - 4, 8, "UP", ui.theme.gray, scroll > 0, "SCROLL_UP")
    ui.button(11, h - 4, 8, "DOWN", ui.theme.gray, scroll < maxScroll, "SCROLL_DOWN")
    ui.label(22, h - 4, "Page " .. tostring(pageIndex) .. "/" .. tostring(#pages) ..
        "  |  " .. tostring(#page.fields) .. " settings", ui.theme.textDark)

    ui.button(2, h - 2, 10, "CARD TOOL", ui.theme.orange, true, "CARD_TOOL")
    ui.button(13, h - 2, 10, "DISPLAYS", ui.theme.blue, true, "DISPLAYS")
    ui.button(w - 19, h - 2, 8, "CANCEL", ui.theme.red, true, "CANCEL")
    ui.button(w - 10, h - 2, 9, "SAVE", ui.theme.green, true, "SAVE")
    ui.status("Select a setting to edit it. Changes are staged until SAVE.", ui.theme.blue)

    return visible, maxScroll
end

local function editSettings()
    local pageIndex = 1
    local scroll = 0

    while true do
        local visible, maxScroll = drawSettings(pageIndex, scroll)
        local _, _, x, y = os.pullEvent("mouse_click")
        local action = ui.getButton(x, y)

        if action and action:sub(1, 4) == "TAB:" then
            pageIndex = tonumber(action:sub(5)) or 1
            scroll = 0
        elseif action == "SCROLL_UP" then
            scroll = math.max(0, scroll - visible)
        elseif action == "SCROLL_DOWN" then
            scroll = math.min(maxScroll, scroll + visible)
        elseif action == "CARD_TOOL" then
            shell.run("/SCADA/cardConfigurator.lua")
            config = dofile(CONFIG_PATH)
            normalizeConfig()
        elseif action == "DISPLAYS" then
            shell.run("/SCADA/setup_scenario/monitor_setup.lua")
            config = dofile(CONFIG_PATH)
            normalizeConfig()
        elseif action == "CANCEL" then
            config = dofile(CONFIG_PATH)
            normalizeConfig()
            return false
        elseif action == "SAVE" then
            local roles = config.keycards.allowedRoles or {}
            local roleAllowed = false
            for _, role in ipairs(roles) do
                if tostring(role) == tostring(config.keycards.defaultRole) then roleAllowed = true break end
            end
            if not roleAllowed then roles[#roles + 1] = config.keycards.defaultRole end
            if config.keycards.enabled and tostring(config.keycards.issuer or "") == "" then
                ui.message("KEYCARD LOGIN NOT READY",
                    "Keycard authentication is enabled, but the trusted issuer ID is empty. Scans will be denied until it is configured.",
                    ui.theme.orange)
            end

            if config.autoTargetTemperature > config.maxTemperature then
                config.autoTargetTemperature = config.maxTemperature
            end
            applyEncoderSettings()
            config.systemSetupPrompted = true
            saveConfig()
            ui.message("CONFIGURATION SAVED", "System settings were saved to /SCADA/config.lua.", ui.theme.green)
            return true
        elseif action and action:sub(1, 6) == "FIELD:" then
            local index = tonumber(action:sub(7))
            local field = index and pages[pageIndex].fields[index]
            if field then editField(field) end
        end
    end
end

while true do
    drawLanding()
    local _, _, x, y = os.pullEvent("mouse_click")
    local action = ui.getButton(x, y)

    if action == "OPEN" then
        if editSettings() then return end
    elseif action == "SKIP" then
        config.systemSetupPrompted = true
        saveConfig()
        ui.message("SETUP SKIPPED", "Defaults were preserved. Run system_setup.lua later to configure the installation.", ui.theme.green)
        return
    elseif action == "EXIT" then
        return
    end
end