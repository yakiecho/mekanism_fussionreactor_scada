local ui = dofile("/SCADA/ui.lua")
package.path = "/SCADA/?.lua;" .. package.path

local config = dofile("/SCADA/config.lua")
local MekanismPowerManager = require("MekanismPowerManager")

config.power = type(config.power) == "table" and config.power or {}
config.power.gauges = nil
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

local function configureDevice(device)
    if device.kind == "mekanism_turbine" then
        local current = config.power.controlledTurbines[device.name] == true and "yes" or "no"
        local choice, accepted = ui.selectList(
            "INDUSTRIAL TURBINE CONTROL",
            device.name .. "  |  Turbine Valve. Allow SCADA to switch this formed turbine to DUMPING_EXCESS during high steam buffer?",
            {
                {label="YES  |  allow automatic excess-steam relief", value="yes"},
                {label="NO  |  telemetry only", value="no"}
            },
            current,
            false
        )
        if accepted then
            config.power.controlledTurbines[device.name] = choice == "yes" and true or nil
            feedback = device.name .. (choice == "yes" and " added to turbine controls" or " set to telemetry only")
            feedbackColor = ui.theme.green
        end
    elseif device.kind == "fluid_tank" then
        local current = isEmergencyTank(device.name) and "yes" or "no"
        local choice, accepted = ui.selectList(
            "EMERGENCY COOLANT RESERVE",
            device.name .. "  |  Include this tank in the reserve coolant check?",
            {
                {label="YES  |  use as emergency reserve", value="yes"},
                {label="NO  |  monitor only", value="no"}
            },
            current,
            false
        )
        if accepted then
            config.power.emergencyTanks[device.name] = choice == "yes" and true or nil
            feedback = device.name .. (choice == "yes" and " added to coolant reserves" or " removed from coolant reserves")
            feedbackColor = ui.theme.green
        end
    else
        local details = "Peripheral type: " .. tostring(device.peripheralType) ..
            "\nDetected as: " .. tostring(device.kind)
        if device.kind == "mekanism_turbine" then
            details = details .. "\nProduction: " .. tostring(device.production or "N/A") ..
                " J/t\nSteam: " .. (device.steamPercent and
                    string.format("%.1f%%", device.steamPercent * 100) or "N/A")
        elseif device.kind == "mekanism_generator" then
            details = details .. "\nProduction: " .. tostring(device.production or "N/A") .. " J/t"
        elseif device.kind == "mekanism_consumer" then
            details = details .. "\nConsumption: " .. tostring(device.energyUsage or "N/A") .. " J/t"
        elseif device.kind == "induction_matrix" then
            details = details .. "\nInput: " .. tostring(device.lastInput or "N/A") ..
                " J/t\nOutput: " .. tostring(device.lastOutput or "N/A") ..
                " J/t\nTransfer cap: " .. tostring(device.transferCap or "N/A") .. " J/t"
        elseif device.kind == "mekanism_boiler" then
            details = details .. "\nBoil rate: " .. tostring(device.boilRate or "N/A") ..
                " mB/t\nWater: " .. (device.waterPercent and
                    string.format("%.1f%%", device.waterPercent * 100) or "N/A") ..
                "\nSteam: " .. (device.steamPercent and
                    string.format("%.1f%%", device.steamPercent * 100) or "N/A") ..
                "\nHeated coolant: " .. (device.heatedCoolantPercent and
                    string.format("%.1f%%", device.heatedCoolantPercent * 100) or "N/A")
        end
        ui.message("DEVICE DETAILS", details, ui.theme.cyan)
    end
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

local function toggleAutoBalance()
    if config.power.autoBalanceMekanism ~= true then
        local choice, accepted = ui.selectList(
            "ENABLE MEKANISM ENERGY BALANCING",
            "AUTO compares Mekanism generator/turbine output with machine load sensors that expose getEnergyUsage. " ..
                "The native Mekanism machine API does not expose a universal load method, so balancing stays inactive without valid load readings. " ..
                "Use this only when these peripherals belong to the same electrical system.",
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
    ui.title("MEKANISM FISSION SCADA  /  MEKANISM DEVICE MANAGER")
    ui.panel(2, 3, w - 2, h - 5, "CONNECTED MEKANISM POWER / FLUID PERIPHERALS")

    local visible = math.max(1, h - 9)
    local maxScroll = math.max(0, #devices - visible)
    selected = math.max(1, math.min(math.max(1, #devices), selected))
    if selected <= scroll then scroll = selected - 1 end
    if selected > scroll + visible then scroll = selected - visible end
    scroll = math.max(0, math.min(maxScroll, scroll))

    ui.label(4, 4, "MEKANISM GENERATORS / PORTS / VALVES / STORAGE", ui.theme.cyan)
    if #devices == 0 then
        ui.label(4, 6, "No supported Mekanism ports / valves detected.", ui.theme.orange)
        ui.label(4, 7, "Use Induction Port, Turbine Valve or Boiler Valve, not casing.", ui.theme.textDark)
        ui.label(4, 8, "Attach wired modems to those blocks, then rescan.", ui.theme.textDark)
    else
        for i = 1, math.min(visible, #devices - scroll) do
            local index = i + scroll
            local device = devices[index]
            local extra = ""
            if device.kind == "fluid_tank" then
                extra = isEmergencyTank(device.name) and "  [COOLANT RESERVE]" or "  [TANK]"
            elseif device.kind == "mekanism_turbine" then
                local controlled = config.power.controlledTurbines[device.name] == true
                extra = "  [" .. (device.steamPercent and
                    string.format("STEAM %.0f%%", device.steamPercent * 100) or "STEAM N/A") ..
                    " / " .. tostring(device.dumpingMode or "N/A") ..
                    (controlled and " / CONTROL" or " / MONITOR") .. "]"
            elseif device.kind == "mekanism_generator" then
                extra = "  [" .. tostring(device.production or "N/A") .. " J/t]"
            elseif device.kind == "mekanism_consumer" then
                extra = "  [" .. tostring(device.energyUsage or "N/A") .. " J/t]"
            elseif device.kind == "mekanism_energy_storage" then
                extra = "  [" .. (device.chargePercent and
                    string.format("%.0f%%", device.chargePercent * 100) or "N/A") .. "]"
            elseif device.kind == "induction_matrix" then
                extra = "  [IN " .. tostring(device.lastInput or "N/A") ..
                    " / OUT " .. tostring(device.lastOutput or "N/A") .. " J/t]"
            elseif device.kind == "mekanism_boiler" then
                extra = "  [BOIL " .. tostring(device.boilRate or "N/A") .. " mB/t" ..
                    (device.steamPercent and string.format(" / STEAM %.0f%%", device.steamPercent * 100) or "") .. "]"
            elseif device.isInductionPort then
                extra = "  [INDUCTION PORT / TELEMETRY N/A]"
            end
            local label = tostring(device.name) .. "  /  " ..
                tostring(device.kind) .. extra
            ui.button(4, 4 + i, w - 8, label,
                index == selected and colors.blue or ui.theme.panelDark,
                true, "DEVICE:" .. tostring(index))
        end
    end

    ui.label(4, h - 4,
        "Mek balance uses connected generators, turbines and machine loads only.",
        ui.theme.textDark)
    ui.button(2, h - 2, 7, "RESCAN", ui.theme.gray, true, "RESCAN")
    ui.button(10, h - 2, 8, config.power.autoBalanceMekanism and "BAL ON" or "BALANCE",
        ui.theme.blue, true, "AUTO_BALANCE")
    ui.button(19, h - 2, 8, config.power.autoSteamRelief and "STM ON" or "STEAM",
        ui.theme.cyan, true, "AUTO_STEAM")
    ui.button(28, h - 2, 9, "MORE RED", ui.theme.orange, true, "MORE_RED")
    ui.button(w - 13, h - 2, 6, "SAVE", ui.theme.green, true, "SAVE")
    ui.button(w - 6, h - 2, 6, "EXIT", ui.theme.red, true, "EXIT")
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
        elseif action == "MORE_RED" then
            configureMoreRed()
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
