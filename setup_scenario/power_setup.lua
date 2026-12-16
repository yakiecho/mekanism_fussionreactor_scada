local ui = dofile("/SCADA/ui.lua")
local config = dofile("/SCADA/config.lua")
local MekanismPowerManager = dofile("/SCADA/MekanismPowerManager.lua")

config.power = type(config.power) == "table" and config.power or {}
config.power.gauges = nil
config.power.peripherals = type(config.power.peripherals) == "table"
    and config.power.peripherals or {}
config.power.emergencyTanks = type(config.power.emergencyTanks) == "table"
    and config.power.emergencyTanks or {}
config.power.controlledTurbines = type(config.power.controlledTurbines) == "table"
    and config.power.controlledTurbines or {}
config.moreRed = type(config.moreRed) == "table" and config.moreRed or {}
config.moreRed.outputs = type(config.moreRed.outputs) == "table"
    and config.moreRed.outputs or {}

local manager = MekanismPowerManager:new(config)
local snapshot = manager:poll()
local devices = snapshot.devices or {}
local selected, scroll = 1, 0
local feedback = "Attach wired modems to Mekanism ports/valves, then rescan."
local feedbackColor = ui.theme.blue

local function isEmergencyTank(name)
    local value = config.power.emergencyTanks[name]
    if value ~= nil then return value == true end
    for _, item in ipairs(config.power.emergencyTanks) do
        if item == name then return true end
    end
    return false
end

local function saveConfig()
    local file, err = fs.open("/SCADA/config.lua", "w")
    if not file then error("Cannot save /SCADA/config.lua: " .. tostring(err)) end
    local ok, writeError = pcall(file.write, "return " .. textutils.serialize(config))
    pcall(file.close)
    if not ok then error("Cannot save configuration: " .. tostring(writeError)) end
end

local function scan()
    snapshot = manager:poll()
    devices = snapshot.devices or {}
    selected, scroll = 1, 0
    feedback = "Mekanism scan completed: " .. tostring(#devices) .. " device(s)."
    feedbackColor = ui.theme.green
end

local function deviceSettings(device)
    local settings = config.power.peripherals[device.name]
    if type(settings) ~= "table" then
        settings = {show = device.kind ~= "peripheral", displayName = ""}
        config.power.peripherals[device.name] = settings
    end
    if settings.show == nil then settings.show = device.kind ~= "peripheral" end
    settings.displayName = tostring(settings.displayName or "")
    return settings
end

local function configureDevice(device)
    local settings = deviceSettings(device)
    local show, showAccepted = ui.selectList(
        "POWER MONITOR VISIBILITY",
        device.name .. "  |  Show this peripheral in the Power monitor?",
        {
            {label="SHOW IN MONITOR", value="yes"},
            {label="HIDE FROM MONITOR", value="no"}
        },
        settings.show and "yes" or "no",
        false
    )
    if not showAccepted then return end

    local displayName, nameAccepted = ui.textInput(
        "POWER MONITOR DISPLAY NAME",
        "Leave blank to use the peripheral name.",
        settings.displayName,
        {maxLength=32}
    )
    if not nameAccepted then return end

    local colorOptions = {
        {label="WHITE", value="white"},
        {label="CYAN", value="cyan"},
        {label="LIME", value="lime"},
        {label="GREEN", value="green"},
        {label="YELLOW", value="yellow"},
        {label="ORANGE", value="orange"},
        {label="RED", value="red"},
        {label="PINK", value="pink"},
        {label="PURPLE", value="purple"},
        {label="BLUE", value="blue"},
        {label="LIGHT BLUE", value="lightBlue"},
        {label="GRAY", value="gray"}
    }
    local nameColor, colorAccepted = ui.selectList(
        "POWER DEVICE NAME COLOR",
        "Choose the color used for this device name on the Power monitor.",
        colorOptions,
        settings.nameColor or "white",
        false
    )
    if not colorAccepted then return end

    settings.show = show == "yes"
    settings.displayName = displayName or ""
    settings.nameColor = nameColor

    if device.kind == "mekanism_turbine" then
        local current = config.power.controlledTurbines[device.name] == true and "yes" or "no"
        local choice, accepted = ui.selectList(
            "INDUSTRIAL TURBINE CONTROL",
            "Allow SCADA to switch this turbine to DUMPING_EXCESS during high steam buffer?",
            {
                {label="YES  |  allow automatic steam relief", value="yes"},
                {label="NO  |  telemetry only", value="no"}
            },
            current,
            false
        )
        if accepted then
            config.power.controlledTurbines[device.name] = choice == "yes" and true or nil
        end
    elseif device.kind == "fluid_tank" then
        local current = isEmergencyTank(device.name) and "yes" or "no"
        local choice, accepted = ui.selectList(
            "EMERGENCY COOLANT RESERVE",
            "Include this tank in the reserve coolant safety check?",
            {
                {label="YES  |  emergency reserve", value="yes"},
                {label="NO  |  monitor only", value="no"}
            },
            current,
            false
        )
        if accepted then
            config.power.emergencyTanks[device.name] = choice == "yes" and true or nil
        end
    end

    feedback = device.name .. " settings updated."
    feedbackColor = ui.theme.green
end

local function configureRemote()
    config.remote = type(config.remote) == "table" and config.remote or {}
    local enabled, accepted = ui.selectList(
        "REMOTE CONTROL",
        "Remote commands use authenticated CC:Tweaked rednet messages over a modem network.",
        {
            {label="ENABLE REMOTE CONTROL", value="yes"},
            {label="DISABLE REMOTE CONTROL", value="no"}
        },
        config.remote.enabled and "yes" or "no",
        false
    )
    if not accepted then return end
    config.remote.enabled = enabled == "yes"
    if config.remote.enabled then
        local protocol, protocolAccepted = ui.textInput(
            "REMOTE PROTOCOL",
            "Use the same protocol name on the trusted remote computer.",
            tostring(config.remote.protocol or "mekanism_scada_remote"),
            {maxLength=48}
        )
        if not protocolAccepted or not protocol or protocol == "" then return end
        local token, tokenAccepted = ui.textInput(
            "REMOTE SHARED TOKEN",
            "Set a random secret of at least 24 characters. Use the same token on the remote computer.",
            tostring(config.remote.token or ""),
            {maxLength=96}
        )
        if not tokenAccepted then return end
        if #token < 24 then
            feedback = "Remote token must contain at least 24 characters."
            feedbackColor = ui.theme.orange
            config.remote.enabled = false
            return
        end
        config.remote.protocol = protocol
        config.remote.token = token
    end
    feedback = config.remote.enabled and "Authenticated rednet remote control enabled." or
        "Remote control disabled."
    feedbackColor = ui.theme.green
end

local function configureNotifications()
    config.notifications = type(config.notifications) == "table" and config.notifications or {}
    local enabled, accepted = ui.selectList(
        "WEBHOOK NOTIFICATIONS",
        "Send alarms and buffer-fill warnings to a Discord-compatible webhook.",
        {
            {label="ENABLE WEBHOOK NOTIFICATIONS", value="yes"},
            {label="DISABLE WEBHOOK NOTIFICATIONS", value="no"}
        },
        config.notifications.enabled and "yes" or "no",
        false
    )
    if not accepted then return end
    config.notifications.enabled = enabled == "yes"
    if config.notifications.enabled then
        local url, urlAccepted = ui.textInput(
            "WEBHOOK URL",
            "Paste a Discord webhook URL. Keep it private.",
            tostring(config.notifications.webhookUrl or ""),
            {maxLength=256}
        )
        if not urlAccepted or not url or url == "" then return end
        local interval, intervalAccepted = ui.selectList(
            "NOTIFICATION RATE LIMIT",
            "Minimum time between repeated notifications for the same event.",
            {
                {label="10 SECONDS", value="10"},
                {label="30 SECONDS", value="30"},
                {label="60 SECONDS", value="60"}
            },
            tostring(config.notifications.minInterval or 10),
            false
        )
        if not intervalAccepted then return end
        local eta, etaAccepted = ui.selectList(
            "BUFFER FILL WARNING",
            "Notify when a monitored buffer is predicted to become full within:",
            {
                {label="1 MINUTE", value="60"},
                {label="5 MINUTES", value="300"},
                {label="10 MINUTES", value="600"},
                {label="30 MINUTES", value="1800"}
            },
            tostring(config.notifications.etaWarningSeconds or 300),
            false
        )
        if not etaAccepted then return end
        config.notifications.webhookUrl = url
        config.notifications.minInterval = tonumber(interval) or 10
        config.notifications.etaWarningSeconds = tonumber(eta) or 300
    end
    feedback = config.notifications.enabled and "Webhook notifications configured." or
        "Webhook notifications disabled."
    feedbackColor = ui.theme.green
end

local function configureSignal(name, title, defaultColor)
    local old = config.moreRed.outputs[name] or {}
    local sides = {
        {label="DISABLED", value="disabled"},
        {label="TOP", value="top"},
        {label="BOTTOM", value="bottom"},
        {label="LEFT", value="left"},
        {label="RIGHT", value="right"},
        {label="FRONT", value="front"},
        {label="BACK", value="back"}
    }
    local side, sideAccepted = ui.selectList(
        title .. "  /  SIDE",
        "Choose the bundled redstone output side.",
        sides,
        old.side or "back",
        false
    )
    if not sideAccepted then return end
    if side == "disabled" then
        config.moreRed.outputs[name] = nil
        return
    end

    local colorOptions = {
        {label="RED", value="red"},
        {label="ORANGE", value="orange"},
        {label="YELLOW", value="yellow"},
        {label="LIME", value="lime"},
        {label="GREEN", value="green"},
        {label="CYAN", value="cyan"},
        {label="LIGHT BLUE", value="lightBlue"},
        {label="BLUE", value="blue"},
        {label="PURPLE", value="purple"},
        {label="MAGENTA", value="magenta"},
        {label="PINK", value="pink"},
        {label="WHITE", value="white"},
        {label="LIGHT GRAY", value="lightGray"},
        {label="GRAY", value="gray"},
        {label="BROWN", value="brown"},
        {label="BLACK", value="black"}
    }
    local color, colorAccepted = ui.selectList(
        title .. "  /  CHANNEL",
        "Choose the More Red cable color.",
        colorOptions,
        old.color or defaultColor,
        false
    )
    if not colorAccepted then return end

    local active, activeAccepted = ui.selectList(
        title .. "  /  POLARITY",
        "Choose whether an active condition emits a high or low output.",
        {
            {label="HIGH WHEN ACTIVE", value="high"},
            {label="LOW WHEN ACTIVE", value="low"}
        },
        old.activeHigh == false and "low" or "high",
        false
    )
    if not activeAccepted then return end

    config.moreRed.outputs[name] = {
        side = side,
        color = color,
        activeHigh = active == "high"
    }
end

local function configureMoreRed()
    local selectedSignal = 1
    local signals = {
        {name="emergencyStop", label="Emergency stop", color="red"},
        {name="emergencyCoolant", label="Emergency coolant pump", color="blue"},
        {name="steamBypass", label="Steam bypass / dump", color="green"}
    }
    while true do
        local options = {}
        for _, signal in ipairs(signals) do
            local output = config.moreRed.outputs[signal.name]
            local route = output and
                (string.upper(output.side or "?") .. " / " .. string.upper(output.color or "?")) or
                "NOT CONFIGURED"
            options[#options + 1] = {
                label = signal.label .. "  [" .. route .. "]",
                value = signal.name
            }
        end
        local name, accepted = ui.selectList(
            "MORE RED  /  BUNDLED OUTPUTS",
            "Configure external redstone interlocks. Pumps and valves must be wired to these channels.",
            options,
            signals[selectedSignal].name,
            false
        )
        if not accepted then return end

        local chosen
        for i, signal in ipairs(signals) do
            if signal.name == name then chosen = signal; selectedSignal = i; break end
        end
        if chosen then configureSignal(chosen.name, chosen.label, chosen.color) end
    end
end

local function configureIntegrations()
    local choice, accepted = ui.selectList(
        "POWER / EXTERNAL INTEGRATIONS",
        "Choose which integration to configure.",
        {
            {label="REMOTE CONTROL  |  rednet", value="remote"},
            {label="WEBHOOK ALERTS  |  Discord", value="notifications"},
            {label="MORE RED  |  bundled outputs", value="more_red"}
        },
        "remote",
        false
    )
    if not accepted then return end
    if choice == "remote" then configureRemote()
    elseif choice == "notifications" then configureNotifications()
    elseif choice == "more_red" then configureMoreRed() end
end

local function toggleAutoBalance()
    if config.power.autoBalanceMekanism ~= true then
        local choice, accepted = ui.selectList(
            "ENABLE MEKANISM ENERGY BALANCING",
            "AUTO compares generator and turbine output with machine load sensors and Induction Matrix output. " ..
                "Matrix output is used as a load estimate when individual machine sensors are unavailable. " ..
                "Disable this only when the scanned peripherals belong to separate electrical networks.",
            {
                {label="ENABLE AUTO BALANCE", value="yes"},
                {label="KEEP DISABLED", value="no"}
            },
            "no",
            false
        )
        if not accepted or choice ~= "yes" then return end
        config.power.autoBalanceMekanism = true
    else
        config.power.autoBalanceMekanism = false
    end

    feedback = "Mekanism generation/load balancing " ..
        (config.power.autoBalanceMekanism and "enabled" or "disabled")
    feedbackColor = config.power.autoBalanceMekanism and ui.theme.green or ui.theme.orange
end

local function toggleAutoSteamRelief()
    if config.power.autoSteamRelief ~= true then
        local controlled = 0
        for _, value in pairs(config.power.controlledTurbines) do
            if value == true then controlled = controlled + 1 end
        end
        if controlled == 0 then
            feedback = "Select at least one Industrial Turbine for control first."
            feedbackColor = ui.theme.orange
            return
        end

        local choice, accepted = ui.selectList(
            "ENABLE TURBINE STEAM RELIEF",
            "When selected turbines reach the steam threshold, SCADA sets DUMPING_EXCESS. " ..
                "Their original mode is restored when the buffer falls.",
            {
                {label="ENABLE AUTOMATIC STEAM RELIEF", value="yes"},
                {label="KEEP DISABLED", value="no"}
            },
            "no",
            false
        )
        if not accepted or choice ~= "yes" then return end
        config.power.autoSteamRelief = true
    else
        local ok, reason = manager:setTurbineSteamRelief(false)
        config.power.autoSteamRelief = false
        feedback = "Steam relief disabled. " .. tostring(reason or "")
        feedbackColor = ok and ui.theme.green or ui.theme.orange
        return
    end

    feedback = "Automatic Industrial Turbine steam relief enabled."
    feedbackColor = ui.theme.green
end



while true do
    ui.clear()
    local w, h = term.getSize()
    ui.title("SCADA  /  POWER PERIPHERAL CONFIGURATION")
    ui.panel(2, 3, w - 2, h - 5, "DETECTED PERIPHERALS  |  SELECT A ROW TO EDIT")

    local visible = math.max(1, h - 12)
    local maxScroll = math.max(0, #devices - visible)
    selected = math.max(1, math.min(math.max(1, #devices), selected))
    if selected <= scroll then scroll = selected - 1 end
    if selected > scroll + visible then scroll = selected - visible end
    scroll = math.max(0, math.min(maxScroll, scroll))

    local nameX, typeX = 5, 21
    local showX, displayX = 33, 38
    ui.label(nameX, 4, "PERIPHERAL", ui.theme.cyan)
    ui.label(typeX, 4, "TYPE", ui.theme.cyan)
    ui.label(showX, 4, "MON", ui.theme.cyan)
    ui.label(displayX, 4, "DISPLAY NAME", ui.theme.cyan)

    if #devices == 0 then
        ui.label(4, 7, "No peripherals detected. Connect modems and press RESCAN.", ui.theme.orange)
    else
        for i = 1, math.min(visible, #devices - scroll) do
            local index = i + scroll
            local device = devices[index]
            local settings = deviceSettings(device)
            local typeLabel = tostring(device.kind or "peripheral"):gsub("mekanism_", ""):gsub("_", " ")
            local shown = settings.show and "YES" or "NO"
            local displayName = settings.displayName ~= "" and settings.displayName or device.name
            local y = 4 + i
            local background = index == selected and colors.blue or ui.theme.panelDark
            ui.button(4, y, w - 8, "", background, true, "DEVICE:" .. tostring(index))
            ui.label(nameX, y, tostring(device.name):sub(1, 15), colors.white, background)
            ui.label(typeX, y, typeLabel:sub(1, 11), ui.theme.cyan, background)
            ui.label(showX, y, shown, settings.show and ui.theme.green or ui.theme.orange, background)
            ui.label(displayX, y, tostring(displayName):sub(1, math.max(1, w - displayX - 2)),
                colors.white, background)
        end
    end

    ui.label(4, h - 4, "SHOW controls visibility. DISPLAY NAME and NAME COLOR customize each Power row.", ui.theme.textDark)
    ui.button(2, h - 2, 7, "SCAN", ui.theme.gray, true, "RESCAN")
    ui.button(10, h - 2, 6, "BAL", ui.theme.blue, true, "AUTO_BALANCE")
    ui.button(17, h - 2, 7, "STEAM", ui.theme.cyan, true, "AUTO_STEAM")
    ui.button(25, h - 2, 8, "LINKS", ui.theme.orange, true, "INTEGRATIONS")
    ui.button(w - 15, h - 2, 7, "SAVE", ui.theme.green, true, "SAVE")
    ui.button(w - 7, h - 2, 6, "EXIT", ui.theme.red, true, "EXIT")
    ui.status(feedback, feedbackColor)

    local event, a, b, c = os.pullEvent()
    if event == "key" then
        if a == keys.up then
            selected = math.max(1, selected - 1)
        elseif a == keys.down then
            selected = math.min(math.max(1, #devices), selected + 1)
        elseif a == keys.pageUp then
            selected = math.max(1, selected - visible)
        elseif a == keys.pageDown then
            selected = math.min(math.max(1, #devices), selected + visible)
        elseif a == keys.enter then
            if devices[selected] then configureDevice(devices[selected]) end
        elseif a == keys.escape then
            return
        end
    elseif event == "mouse_scroll" then
        if a < 0 then selected = math.max(1, selected - 1)
        elseif a > 0 then selected = math.min(math.max(1, #devices), selected + 1) end
    elseif event == "mouse_click" then
        local action = ui.getButton(b, c)
        if action == "RESCAN" then
            scan()
        elseif action == "AUTO_BALANCE" then
            toggleAutoBalance()
        elseif action == "AUTO_STEAM" then
            toggleAutoSteamRelief()
        elseif action == "INTEGRATIONS" then
            configureIntegrations()
        elseif action == "SAVE" then
            saveConfig()
            ui.message("POWER CONFIGURATION SAVED",
                "Peripheral assignments and More Red output channels have been saved.",
                ui.theme.green)
            return
        elseif action == "EXIT" then
            return
        elseif action and action:sub(1, 7) == "DEVICE:" then
            local index = tonumber(action:sub(8))
            if index and devices[index] then
                selected = index
                configureDevice(devices[index])
            end
        end
    end
end
