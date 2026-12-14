local CONFIG_PATH = "/SCADA/config.lua"
local config = dofile(CONFIG_PATH)
dofile("/SCADA/sha256.lua")

local function saveConfig()
    local file = fs.open(CONFIG_PATH, "w")
    if not file then error("Cannot write " .. CONFIG_PATH) end
    file.write("return " .. textutils.serialize(config))
    file.close()
end

local function ask(label, default, mask)
    if default ~= nil and tostring(default) ~= "" then
        write(label .. " [" .. tostring(default) .. "]: ")
    else
        write(label .. ": ")
    end

    local value
    if mask then value = read("*") else value = read() end
    if value == "" or value == nil then return default end
    return value
end

local function askBool(label, default)
    local hint = default and "Y/n" or "y/N"
    while true do
        local value = tostring(ask(label .. " (" .. hint .. ")", "", false) or ""):lower()
        if value == "" then return default end
        if value == "y" or value == "yes" then return true end
        if value == "n" or value == "no" then return false end
        print("Enter y or n.")
    end
end

local function askNumber(label, default, minimum, maximum)
    while true do
        local value = tonumber(ask(label, default))
        if value and value >= minimum and value <= maximum then return value end
        print("Enter a number from " .. tostring(minimum) .. " to " .. tostring(maximum) .. ".")
    end
end

local function listPeripherals(peripheralType)
    local names = {}
    for _, name in ipairs(peripheral.getNames()) do
        if peripheral.getType(name) == peripheralType then
            names[#names + 1] = name
        end
    end
    table.sort(names)
    return names
end

local function showPeripherals(title, names)
    print(title .. ":")
    if #names == 0 then
        print("  none detected")
    else
        for i, name in ipairs(names) do
            print("  " .. tostring(i) .. ". " .. name)
        end
    end
end

local function splitList(value)
    local result = {}
    for item in tostring(value or ""):gmatch("[^,]+") do
        item = item:match("^%s*(.-)%s*$")
        if item ~= "" then result[#result + 1] = item end
    end
    return result
end

local function resolvePeripheral(peripheralType, preferredName)
    if preferredName and preferredName ~= "" and peripheral.isPresent(preferredName)
        and peripheral.getType(preferredName) == peripheralType then
        return peripheral.wrap(preferredName), preferredName
    end

    if not preferredName or preferredName == "" then
        for _, name in ipairs(peripheral.getNames()) do
            if peripheral.getType(name) == peripheralType then
                return peripheral.wrap(name), name
            end
        end
    end
    return nil, nil
end

local function configureKeycards()
    config.keycards = config.keycards or {}
    local kc = config.keycards
    kc.applicationKey = kc.applicationKey or "application"
    kc.applicationValue = kc.applicationValue or "mekanism_scada"
    kc.roleKey = kc.roleKey or "role"
    kc.defaultRole = kc.defaultRole or "operator"
    kc.allowedRoles = kc.allowedRoles or {"operator"}
    kc.accessSeconds = kc.accessSeconds or 3

    print()
    print("=== CC: KEYCARDS ===")
    local encoderNames = listPeripherals("card_encoder")
    local readerNames = listPeripherals("rfid_reader")
    showPeripherals("Card encoders", encoderNames)
    showPeripherals("RFID readers", readerNames)

    kc.enabled = askBool("Enable CC: Keycards login", kc.enabled == true)

    local encoderDefault = kc.encoder
    if (not encoderDefault or encoderDefault == "") and #encoderNames == 1 then
        encoderDefault = encoderNames[1]
    end
    kc.encoder = tostring(ask("Encoder name (blank = auto-detect)", encoderDefault or ""))
    if kc.encoder:lower() == "auto" then kc.encoder = "" end

    local readerDefault = kc.reader
    if (not readerDefault or readerDefault == "") and #readerNames == 1 then
        readerDefault = readerNames[1]
    end
    kc.reader = tostring(ask("Reader name (blank = accept any reader)", readerDefault or ""))
    if kc.reader:lower() == "auto" then kc.reader = "" end

    local encoder, encoderName = resolvePeripheral("card_encoder", kc.encoder)
    if encoder then
        local ok, issuer = pcall(encoder.getIssuer)
        if ok and issuer ~= nil then
            kc.issuer = textutils.serialize(issuer)
            print("Issuer ID: " .. kc.issuer)
        else
            print("Could not read issuer ID: " .. tostring(issuer))
        end

        kc.issuerName = tostring(ask("Issuer display name", kc.issuerName or "Mekanism SCADA"))
        if kc.issuerName ~= "" then
            local setOk, setErr = pcall(encoder.setIssuerName, kc.issuerName)
            if not setOk then print("setIssuerName failed: " .. tostring(setErr)) end
        end

        kc.deviceName = tostring(ask("Encoder device name", kc.deviceName or "SCADA Keycard Encoder"))
        kc.deviceDescription = tostring(ask("Encoder description", kc.deviceDescription or "Operator access card encoder"))

        if kc.deviceName ~= "" then
            local setOk, setErr = pcall(encoder.setDeviceName, kc.deviceName)
            if not setOk then print("setDeviceName failed: " .. tostring(setErr)) end
        end
        if kc.deviceDescription ~= "" then
            local setOk, setErr = pcall(encoder.setDeviceDescription, kc.deviceDescription)
            if not setOk then print("setDeviceDescription failed: " .. tostring(setErr)) end
        end

        print("Using encoder: " .. tostring(encoderName))
    else
        print("No configured card_encoder was found. Set the encoder name after connecting it.")
    end

    kc.issuer = tostring(ask("Trusted issuer ID", kc.issuer or ""))
    kc.applicationKey = tostring(ask("Card data application key", kc.applicationKey))
    kc.applicationValue = tostring(ask("Card data application value", kc.applicationValue))
    kc.roleKey = tostring(ask("Card data role key", kc.roleKey))
    kc.defaultRole = tostring(ask("Default role for new cards", kc.defaultRole))
    local roleText = ask("Allowed roles (comma-separated)", table.concat(kc.allowedRoles, ","))
    kc.allowedRoles = splitList(roleText)
    if #kc.allowedRoles == 0 then kc.allowedRoles = {kc.defaultRole} end
    local defaultRoleAllowed = false
    for _, allowedRole in ipairs(kc.allowedRoles) do
        if allowedRole == kc.defaultRole then defaultRoleAllowed = true break end
    end
    if not defaultRoleAllowed then
        kc.allowedRoles[#kc.allowedRoles + 1] = kc.defaultRole
    end
    kc.bindToPlayer = askBool("Bind newly issued cards to a player by default", kc.bindToPlayer == true)
    kc.accessSeconds = askNumber("Reader redstone pulse duration (1-10 seconds)", kc.accessSeconds, 1, 10)

    if kc.enabled and kc.issuer == "" then
        print("WARNING: keycard login is enabled but no trusted issuer is configured.")
        print("All card scans will be denied until an issuer ID is set.")
    end
end

local function configurePin()
    print()
    print("=== OPERATOR PIN ===")
    if askBool("Change the operator PIN", false) then
        while true do
            local first = tostring(ask("New PIN (4-8 digits)", nil, true) or "")
            if not first:match("^%d%d%d%d%d?%d?%d?%d?$") then
                print("PIN must contain 4 to 8 digits.")
            else
                local second = tostring(ask("Repeat PIN", nil, true) or "")
                if first == second then
                    config.pin = sha256(first)
                    print("PIN hash saved.")
                    break
                end
                print("PINs do not match.")
            end
        end
    else
        print("Existing PIN hash preserved.")
    end

    config.maxPinAttempts = askNumber("Maximum failed PIN attempts", config.maxPinAttempts or 5, 1, 20)
    config.pinLockoutSeconds = askNumber("PIN lockout duration (seconds)", config.pinLockoutSeconds or 30, 1, 3600)
end

local function configureReactor()
    print()
    print("=== REACTOR SAFETY LIMITS ===")
    config.reactor = tostring(ask("Reactor logic adapter peripheral name", config.reactor or "fissionReactorLogicAdapter_0"))
    config.maxTemperature = askNumber("Maximum reactor temperature (C)", config.maxTemperature or 950, 100, 100000)
    config.minFuel = askNumber("Minimum fuel fraction (0-1)", config.minFuel or 0.1, 0, 1)
    config.minCoolant = askNumber("Minimum coolant fraction (0-1)", config.minCoolant or 0.2, 0, 1)
    config.maxWaste = askNumber("Maximum waste fraction (0-1)", config.maxWaste or 0.9, 0, 1)
    config.maxDamage = askNumber("Maximum reactor damage fraction (0-1)", config.maxDamage or 0, 0, 1)

    print()
    print("=== AUTOMATIC TEMPERATURE CONTROL ===")
    config.autoTargetTemperature = askNumber(
        "Target temperature (C)",
        math.min(config.autoTargetTemperature or 650, config.maxTemperature),
        0,
        config.maxTemperature
    )
    config.autoDeadband = askNumber("Temperature deadband (C)", config.autoDeadband or 15, 0, config.maxTemperature)
    config.autoBurnStep = askNumber("Automatic burn-rate step", config.autoBurnStep or 0.1, 0.001, 100000)
    config.burnStep = askNumber("Manual burn-rate step", config.burnStep or 0.1, 0.001, 100000)
end

local function configureAudioAndRuntime()
    print()
    print("=== AUDIO ===")
    config.alarmFile = tostring(ask("Alarm DFPWM file", config.alarmFile or "SCADA/alarm2.dfpwm"))
    config.alarmRepeats = askNumber("Alarm repetitions", config.alarmRepeats or 2, 1, 20)

    print()
    print("=== SYSTEM AND UPDATE ===")
    config.update = askBool("Enable automatic updates", config.update ~= false)
    config.safetyInterval = askNumber("Safety polling interval (seconds)", config.safetyInterval or 0.2, 0.05, 10)
    config.autoInterval = askNumber("Automatic controller interval (seconds)", config.autoInterval or 1, 0.1, 60)
    config.uiRefreshRate = askNumber("Monitor refresh interval (seconds)", config.uiRefreshRate or 0.25, 0.05, 10)
    config.telemetryTimeout = askNumber("Telemetry timeout (seconds)", config.telemetryTimeout or 1, 0.2, 60)
    config.logFile = tostring(ask("Log file path", config.logFile or "SCADA/events.log"))
    config.textScale = askNumber("Monitor text scale", config.textScale or 0.5, 0.5, 5)
    config.maxLogBytes = askNumber("Maximum active log size (bytes)", config.maxLogBytes or 32768, 4096, 1048576)
end

print("=================================================")
print("       MEKANISM SCADA  /  OPTIONAL SETUP")
print("=================================================")
print("You can configure keycards, sounds, PIN, safety")
print("limits, target temperature and update settings.")
print("Press Enter to skip, or type Y to configure.")
print()
write("Configure now? [y/N]: ")
local choice = tostring(read() or ""):lower()

if choice ~= "y" and choice ~= "yes" then
    config.systemSetupPrompted = true
    saveConfig()
    print("Optional setup skipped. Run this later with:")
    print('shell.run("/SCADA/setup_scenario/system_setup.lua")')
    sleep(2)
    return
end

configureKeycards()
configurePin()
configureReactor()
configureAudioAndRuntime()

config.systemSetupPrompted = true
saveConfig()

print()
print("Configuration saved to " .. CONFIG_PATH)
print("You can rerun this wizard at any time:")
print('shell.run("/SCADA/setup_scenario/system_setup.lua")')
sleep(3)