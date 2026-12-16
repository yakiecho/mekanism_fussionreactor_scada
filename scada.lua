local config = dofile("/SCADA/config.lua")
shell.setDir("/SCADA")

if config.setupComplete ~= true then
    shell.run("/SCADA/setup_scenario/welcome.lua")
    config = dofile("/SCADA/config.lua")
end

-- Run the optional commissioning wizard once. It can also be started manually later.
if config.systemSetupPrompted ~= true then
    shell.run("/SCADA/setup_scenario/system_setup.lua")
    config = dofile("/SCADA/config.lua")
end

-- Existing installations used false as the old default for optional power
-- balancing. Upgrade them to the new demand-aware AUTO behaviour once.
if config.autoDemandControlVersion ~= 3 then
    config.power = type(config.power) == "table" and config.power or {}
    config.power.autoBalanceMekanism = true
    local autoDefaults = {
        autoFilterAlpha = 0.35,
        autoMaxChangePercent = 0.02,
        autoDeadbandPercent = 0.02,
        autoMinimumBurnPercent = 0.10,
        autoSteamBufferHigh = 0.85,
        autoSteamBufferLow = 0.25,
        autoSteamBufferTarget = 0.55,
        autoSteamMargin = 0.08,
        autoStorageTarget = 0.70,
        autoStorageGain = 0.35,
        autoEnergyMargin = 0.12,
        autoActionInterval = 2
    }
    for key, value in pairs(autoDefaults) do
        if config[key] == nil then config[key] = value end
    end
    if config.powerMode ~= "AUTO" and config.powerMode ~= "ECONOMY"
        and config.powerMode ~= "PEAK" then
        config.powerMode = "AUTO"
    end
    config.remote = type(config.remote) == "table" and config.remote or {}
    if config.remote.enabled == nil then config.remote.enabled = false end
    config.remote.protocol = tostring(config.remote.protocol or "mekanism_scada_remote")
    config.remote.token = tostring(config.remote.token or "")
    config.notifications = type(config.notifications) == "table" and config.notifications or {}
    if config.notifications.enabled == nil then config.notifications.enabled = false end
    config.notifications.webhookUrl = tostring(config.notifications.webhookUrl or "")
    config.notifications.minInterval = tonumber(config.notifications.minInterval) or 10
    config.notifications.etaWarningSeconds = tonumber(config.notifications.etaWarningSeconds) or 300
    config.power.peripherals = type(config.power.peripherals) == "table"
        and config.power.peripherals or {}
    for _, settings in pairs(config.power.peripherals) do
        if type(settings) == "table" and settings.nameColor == nil then
            settings.nameColor = "white"
        end
    end
    config.autoDemandControlVersion = 3
    local configFile = fs.open("/SCADA/config.lua", "w")
    if configFile then
        configFile.write("return " .. textutils.serialize(config))
        configFile.close()
    end
end

local codec = require("cc.base64")
local Base64 = require("Base64")

local encoder_lib = Base64:new(codec)

local Logger = require("Logger")
local AlarmManager = require("AlarmManager")
local ReactorClass = require("FissionReactor")
local SafetyController = require("SafetyController")
local AutoController = require("AutoController")
local MekanismPowerManager = require("MekanismPowerManager")
local MoreRedControl = require("MoreRedControl")
local RemoteControl = require("RemoteControl")
local NotificationManager = require("NotificationManager")
local KeycardAuth = require("KeycardAuth")
local KeycardDB = require("KeycardDB")
local KeycardCrypto = require("KeycardCrypto")

local keycardPublicKey, keycardCryptoError
local cryptoLoadOk, cryptoLoadResult = pcall(KeycardCrypto.loadPublicKey)
if cryptoLoadOk then
    keycardPublicKey = cryptoLoadResult
else
    keycardCryptoError = tostring(cryptoLoadResult)
end

local logger = Logger:new(config.logFile, config.maxLogBytes)
local alarm = AlarmManager:new(config.alarmFile, config.alarmRepeats, config.speaker)
local reactor = ReactorClass:new(config, logger, alarm)
local safety = SafetyController:new(reactor, logger)
local mekPower = MekanismPowerManager:new(config, logger)
local moreRed = MoreRedControl:new(config, logger)
local auto = AutoController:new(config, reactor, logger, moreRed)
local remote = RemoteControl:new(config, logger)
local notifications = NotificationManager:new(config, logger)
local systemLoaded = false

local shaFile = fs.exists("/SCADA/sha256.lua") and "/SCADA/sha256.lua" or "sha256.lua"
dofile(shaFile)

local panelLocked, pinBuffer = true, ""
local panelRole, panelIdentity = nil, nil
local pinChangeMode, pinChangeFirst = false, nil
local pendingSystemAction = nil
local failedPins, lockoutUntil = 0, 0
local buttons, monitors = {}, {}
local latestData, lastTelemetry = nil, 0
local latestEnergy = mekPower:getSnapshot()
local pollHealthy, pollReason, safetyHealthy = false, "WAITING FOR FIRST POLL", false
local pollBeat, pollCount = false, 0
local history, graphLastSample = {}, {}
local logOffsets, logPageSizes = {}, {}
local powerPages, powerPageCounts = {}, {}
local latestInfo, infoErrors = {}, {}
local alarmActive = false
local installedVersion = {version = "0.0.0", build = 0}
local updateState = {label = "?", color = colors.gray, message = "UPDATE NOT CHECKED"}

local FIELD_INFO = {
    temperature = {label="Temperature", unit="C", min=0, max="reactor"},
    burnRate = {label="Burn target", unit="mB/t", min=0},
    actualBurnRate = {label="Actual burn", unit="mB/t", min=0},
    fuelPercent = {label="Fuel", unit="%", min=0, max=1, multiplier=100},
    coolantPercent = {label="Coolant", unit="%", min=0, max=1, multiplier=100},
    wastePercent = {label="Waste", unit="%", min=0, max=1, multiplier=100},
    heatedCoolantPercent = {label="Heated coolant", unit="%", min=0, max=1, multiplier=100},
    damage = {label="Damage", unit="%", min=0, max=1, multiplier=100},
    mekProduction = {label="Mek generation", unit="J/t", min=0},
    generatorProduction = {label="Generator output", unit="J/t", min=0},
    turbineProduction = {label="Turbine output", unit="J/t", min=0},
    mekConsumption = {label="Mek load", unit="J/t", min=0},
    matrixInput = {label="Matrix input", unit="J/t", min=0},
    matrixOutput = {label="Matrix output", unit="J/t", min=0},
    matrixStoredEnergy = {label="Matrix stored", unit="J", min=0},
    matrixCapacity = {label="Matrix capacity", unit="J", min=0},
    storageEnergy = {label="Energy stored", unit="J", min=0},
    storageCapacity = {label="Energy capacity", unit="J", min=0},
    totalStoredEnergy = {label="Total stored", unit="J", min=0},
    totalStorageCapacity = {label="Total capacity", unit="J", min=0},
    reserveCoolantPercent = {label="Reserve coolant", unit="%", min=0, max=1, multiplier=100},
    fuelAmount = {label="Fuel amount", unit="mB", min=0},
    fuelCapacity = {label="Fuel capacity", unit="mB", min=0},
    wasteAmount = {label="Waste amount", unit="mB", min=0},
    wasteCapacity = {label="Waste capacity", unit="mB", min=0},
    coolantAmount = {label="Coolant amount", unit="mB", min=0},
    coolantCapacity = {label="Coolant capacity", unit="mB", min=0},
    coolantNeeded = {label="Coolant needed", unit="mB", min=0},
    heatedCoolantAmount = {label="Heated coolant amount", unit="mB", min=0},
    heatedCoolantCapacity = {label="Heated coolant capacity", unit="mB", min=0},
    heatedCoolantNeeded = {label="Heated coolant needed", unit="mB", min=0},
    turbineSteamPercent = {label="Turbine steam", unit="%", min=0, max=1, multiplier=100},
    matrixChargePercent = {label="Matrix charge", unit="%", min=0, max=1, multiplier=100},
    boilerWaterPercent = {label="Boiler water", unit="%", min=0, max=1, multiplier=100},
    boilerTemperature = {label="Boiler temperature", unit="K", min=0},
    boilerSteamPercent = {label="Boiler steam", unit="%", min=0, max=1, multiplier=100},
    storageChargePercent = {label="Energy storage", unit="%", min=0, max=1, multiplier=100},
}



local function addMonitor(name, role, object)
    if object then
        table.insert(monitors, {name=name, role=role, object=object})
        pcall(object.setTextScale, config.textScale or 0.5)
    end
end

for name, role in pairs(config.displays or {}) do
    if role == "mainscada" or role == "graph" or role == "sensors"
        or role == "reactor" or role == "power" then
        addMonitor(name, role, peripheral.wrap(name))
    end
end

if #monitors == 0 then
    local m = peripheral.find("monitor")
    if m then addMonitor(peripheral.getName(m) or "monitor", "mainscada", m) end
end
if #monitors == 0 then error("No SCADA monitors found. Run setup.lua and assign a monitor.") end

local function saveRuntimeConfig()
    local file, err = fs.open("/SCADA/config.lua", "w")
    if not file then
        logger:error("Cannot save configuration: " .. tostring(err))
        return false
    end
    local ok, writeError = pcall(file.write, "return " .. textutils.serialize(config))
    pcall(file.close)
    if not ok then
        logger:error("Cannot save configuration: " .. tostring(writeError))
        return false
    end
    return true
end

local function readJsonFile(path)
    if not fs.exists(path) then return nil end
    local file = fs.open(path, "r")
    if not file then return nil end
    local body = file.readAll()
    file.close()
    local ok, value = pcall(textutils.unserializeJSON, body)
    return ok and type(value) == "table" and value or nil
end

local function versionParts(value)
    local a, b, c = tostring(value or "0.0.0"):match("^(%d+)%.(%d+)%.(%d+)")
    return tonumber(a) or 0, tonumber(b) or 0, tonumber(c) or 0
end

local function isVersionNewer(remote, localValue)
    local ra, rb, rc = versionParts(remote.version)
    local la, lb, lc = versionParts(localValue.version)
    if ra ~= la then return ra > la end
    if rb ~= lb then return rb > lb end
    if rc ~= lc then return rc > lc end
    local remoteCode = tonumber(remote.version_code) or 0
    local localCode = tonumber(localValue.version_code) or 0
    if remoteCode ~= localCode then return remoteCode > localCode end
    return (tonumber(remote.build) or 0) > (tonumber(localValue.build) or 0)
end

local function loadUpdateIndicator()
    installedVersion = readJsonFile("/SCADA/version.json") or installedVersion
    local cache = readJsonFile("/SCADA/.update") or {}
    local dismissedRelease = type(cache.dismissedVersion) == "string"
        and cache.dismissedVersion ~= ""
        and isVersionNewer({
            version = cache.dismissedVersion,
            version_code = cache.dismissedVersionCode,
            build = cache.dismissedBuild
        }, installedVersion)
    local dismissedManifest = tonumber(cache.dismissedManifestVersion or 0) >
        tonumber(installedVersion.manifest_version or 0)
    local dismissed = dismissedRelease or dismissedManifest
    if dismissed then
        updateState = {
            label = "!",
            color = colors.orange,
            dismissed = true,
            message = cache.dismissedVersion and ("UPDATE " .. tostring(cache.dismissedVersion) .. " WAS DISMISSED")
                or ("MANIFEST UPDATE " .. tostring(cache.dismissedManifestVersion) .. " WAS DISMISSED")
        }
    end
end

local function checkForUpdate()
    if not http or type(http.get) ~= "function" then
        updateState = {label = "?", color = colors.orange, message = "HTTP API UNAVAILABLE"}
        return false, updateState.message
    end
    local source = string.lower(tostring(config.updateSource or "jsdelivr"))
    if source ~= "github" and source ~= "jsdelivr" then source = "jsdelivr" end
    local url = source == "github"
        and "https://raw.githubusercontent.com/yakiecho/mekanism_fussionreactor_scada/main/version.json"
        or "https://cdn.jsdelivr.net/gh/yakiecho/mekanism_fussionreactor_scada@main/version.json"
    local ok, remote, newer = pcall(function()
        local response, reason = http.get(url)
        if not response then error(tostring(reason or "HTTP REQUEST FAILED"), 0) end
        local readOk, body = pcall(response.readAll)
        pcall(response.close)
        if not readOk then error(tostring(body), 0) end
        local decodeOk, value = pcall(textutils.unserializeJSON, body)
        if not decodeOk or type(value) ~= "table" or type(value.version) ~= "string" then
            error("INVALID REMOTE VERSION MANIFEST", 0)
        end
        value.version_code = tonumber(value.version_code) or 0
        value.build = tonumber(value.build) or 0
        local available = isVersionNewer(value, installedVersion)
        if not available and tonumber(value.manifest_version or 0) >
            tonumber(installedVersion.manifest_version or 0) then
            available = true
        end
        if not available and type(value.files) == "table" then
            local hashes = {}
            for _, item in ipairs(installedVersion.files or {}) do
                if type(item) == "table" and type(item.path) == "string" then
                    hashes[item.path] = tostring(item.sha256 or ""):lower()
                end
            end
            for _, item in ipairs(value.files) do
                if type(item) == "table" and type(item.path) == "string"
                    and tostring(hashes[item.path] or ""):lower() ~=
                        tostring(item.sha256 or ""):lower() then
                    available = true
                    break
                end
            end
        end
        return value, available
    end)
    if not ok then
        updateState = {label = "?", color = colors.orange, message = "UPDATE CHECK FAILED: " .. tostring(remote)}
        logger:warn(updateState.message)
        return false, updateState.message
    end
    if newer then
        updateState = {
            label = updateState.dismissed and "!" or "?",
            color = updateState.dismissed and colors.orange or colors.gray,
            dismissed = updateState.dismissed == true,
            available = true,
            message = "UPDATE AVAILABLE: " .. tostring(remote.version) ..
                " BUILD " .. tostring(remote.build)
        }
        logger:info(updateState.message .. " via " .. source)
        return true, updateState.message
    end
    updateState = {label = "?", color = colors.gray, message = "SCADA IS UP TO DATE", available = false}
    logger:info(updateState.message .. " via " .. source)
    return false, updateState.message
end

loadUpdateIndicator()

-- Check the configured release source on every startup unless updates are disabled.
-- Report the result in the computer terminal as well as the event log.
if config.update ~= false then
    print("[SCADA] Checking for updates via " ..
        tostring(config.updateSource or "jsdelivr") .. "...")
    local found, message = checkForUpdate()
    print("[SCADA] " .. tostring(message))
    if found then logger:warn(message) else logger:info(message) end
else
    print("[SCADA] Startup update check disabled in config.")
end

local function logResult(ok, value, action)
    if ok then logger:info(action .. ": " .. tostring(value or "OK"))
    else logger:warn(action .. " rejected: " .. tostring(value)) end
end

local function unlockPanel(role, identity)
    panelLocked, pinBuffer, failedPins = false, "", 0
    panelRole = role or "admin"
    panelIdentity = identity or "PIN"
    logger:info("Operator panel unlocked (" .. tostring(panelRole) .. ")")
end

local function lockPanel()
    panelLocked, pinBuffer = true, ""
    panelRole, panelIdentity = nil, nil
    logger:info("Operator panel locked")
end

local function authenticatePin()
    if os.clock() < lockoutUntil then return false end
    if sha256(pinBuffer) == config.pin then unlockPanel("admin", "PIN"); return true end
    failedPins, pinBuffer = failedPins + 1, ""
    logger:warn("Invalid PIN attempt")
    if failedPins >= (config.maxPinAttempts or 5) then
        lockoutUntil = os.clock() + (config.pinLockoutSeconds or 30)
        failedPins = 0
        logger:warn("PIN lockout activated")
    end
    return false
end

local function cardHandler()
    while true do
        local _, readerName, scanId, card = os.pullEvent("keycard_scan")
        local keycardConfig = config.keycards or {}

        local reader = type(readerName) == "string" and peripheral.wrap(readerName) or nil

        local decodeOk, card_data = pcall(encoder_lib.decodeBase64, encoder_lib, card.data)
        local allowed, result = false, "INVALID KEYCARD PAYLOAD"

        card.data = card_data

        if decodeOk and type(card) == "table" then
            result = "ED25519 PUBLIC KEY UNAVAILABLE"
            if keycardPublicKey then
                local dbOk, database = pcall(KeycardDB.load, false)
                if dbOk then
                    allowed, result = KeycardAuth.authorize(
                        card,
                        keycardConfig,
                        database,
                        keycardPublicKey
                    )
                else
                    result = "KEYCARD DATABASE ERROR: " .. tostring(database)
                end
            elseif keycardCryptoError then
                result = "KEYCARD CRYPTO ERROR: " .. keycardCryptoError
            end
        elseif not decodeOk then
            result = "INVALID KEYCARD PAYLOAD: " .. tostring(card)
        end

        local configuredReader = tostring(keycardConfig.reader or "")
        if configuredReader ~= "" and configuredReader ~= tostring(readerName or "") then
            allowed, result = false, "UNAUTHORIZED READER"
        end

        if not reader or type(reader.respond) ~= "function" then
            logger:error("Keycard scan could not be answered: reader unavailable [" ..
                tostring(readerName) .. "]")
        else
            local accessSeconds = math.max(1, math.min(10,
                tonumber(keycardConfig.accessSeconds) or 3))
            local responseOk, responseResult = pcall(
                reader.respond,
                scanId,
                allowed == true,
                allowed and accessSeconds or 3
            )

            if not responseOk or responseResult == false then
                logger:error("Keycard response failed: " .. tostring(responseResult) .. " " .. result)
            elseif allowed then
                local record = result
                local identity = tostring(record.holder or "unknown") ..
                    " / " .. tostring(record.name or record.id)
                if panelLocked then
                    unlockPanel(record.role, identity)
                end
                logger:info("Keycard accepted: holder=" .. tostring(record.holder))
            else
                logger:warn("Keycard denied from " .. tostring(readerName) ..
                    ": " .. tostring(result))
            end
        end
    end
end

local function setColors(m, fg, bg)
    m.setTextColor(fg or colors.white)
    m.setBackgroundColor(bg or colors.black)
end

local function writeAt(m, x, y, value, fg, bg, maxWidth)
    local w, h = m.getSize()
    if y < 1 or y > h or x > w then return end
    setColors(m, fg, bg)
    m.setCursorPos(math.max(1,x), y)
    local text = tostring(value or "")
    local limit = maxWidth or (w - x + 1)
    m.write(text:sub(1, math.max(0, math.min(limit, w-x+1))))
end

local function fillRow(m, y, bg)
    local w = m.getSize()
    setColors(m, colors.white, bg)
    m.setCursorPos(1,y)
    m.write(string.rep(" ",w))
end

local function drawHeader(m, title, subtitle)
    local w = m.getSize()
    fillRow(m,1,colors.blue)
    writeAt(m,2,1,title,colors.white,colors.blue,w-3)
    if subtitle then
        fillRow(m,2,colors.gray)
        writeAt(m,2,2,subtitle,colors.white,colors.gray,w-3)
    end
end

local function drawLoading(entry)
    local m = entry.object
    local w, h = m.getSize()
    m.setBackgroundColor(colors.black)
    m.setTextColor(colors.white)
    m.clear()
    local title = "MEKANISM FISSION SCADA"
    local loading = "LOADING..."
    writeAt(m, math.max(1, math.floor((w - #title) / 2) + 1),
        math.max(1, math.floor(h / 2) - 2), title, colors.cyan, nil, w)
    writeAt(m, math.max(1, math.floor((w - #loading) / 2) + 1),
        math.max(1, math.floor(h / 2)), loading, colors.white, nil, w)
    writeAt(m, w, 1, math.floor(os.clock() * 2) % 2 == 0 and "*" or ".",
        colors.lime, nil, 1)
end

local startupResults = {}

local function drawStartupReport(entry)
    local m = entry.object
    local w, h = m.getSize()
    m.setBackgroundColor(colors.black)
    m.setTextColor(colors.white)
    m.clear()
    drawHeader(m, "MEKANISM FISSION SCADA", "STARTUP DIAGNOSTICS")
    writeAt(m, 2, 4, "SYSTEM INITIALIZATION", colors.cyan, nil, w - 2)

    local maxRows = math.max(1, h - 7)
    for index = 1, math.min(#startupResults, maxRows) do
        local item = startupResults[index]
        local color = item.status == "OK" and colors.lime
            or (item.status == "WARN" and colors.orange or colors.red)
        writeAt(m, 2, 4 + index, "[" .. item.status .. "] " .. item.label,
            color, nil, w - 3)
    end

    local footerY = h - 1
    writeAt(m, 2, footerY, "STARTUP CHECK COMPLETE", colors.lime, nil, w - 2)
end

local function addStartupResult(label, status, detail)
    startupResults[#startupResults + 1] = {
        label = tostring(label) .. (detail and (": " .. tostring(detail)) or ""),
        status = status
    }
end

local function runStartupChecks()
    startupResults = {}

    local monitorOk, monitorCount = pcall(function()
        for _, entry in ipairs(monitors) do
            local width, height = entry.object.getSize()
            if type(width) ~= "number" or type(height) ~= "number"
                or width < 20 or height < 10 then
                error(entry.name .. " has invalid dimensions")
            end
        end
        return #monitors
    end)
    addStartupResult("DISPLAYS", monitorOk and "OK" or "FAIL",
        monitorOk and (tostring(monitorCount) .. " connected") or tostring(monitorCount))

    local reactorOk, reactorDetail = pcall(function()
        if not reactor:isConnected() then error("REACTOR ADAPTER DISCONNECTED") end
        local data, err = reactor:getData()
        if type(data) ~= "table" then error(err or "NO REACTOR TELEMETRY") end
        local safe, reason = safety:precheck(data)
        if not safe then error(reason or "SAFETY PRECHECK FAILED") end
        return "adapter and safety telemetry OK"
    end)
    addStartupResult("REACTOR", reactorOk and "OK" or "FAIL",
        reactorOk and reactorDetail or tostring(reactorDetail))

    local powerOk, powerResult = pcall(function()
        local snapshot = mekPower:poll()
        if type(snapshot) ~= "table" then error("NO POWER SNAPSHOT") end
        local errors = snapshot.telemetryErrors or {}
        if #errors > 0 then
            return {
                status = "WARN",
                detail = tostring(#errors) .. " telemetry issue(s)"
            }
        end
        return {
            status = "OK",
            detail = tostring(#(snapshot.devices or {})) .. " device(s) detected"
        }
    end)
    if powerOk then
        addStartupResult("MEKANISM POWER", powerResult.status, powerResult.detail)
    else
        addStartupResult("MEKANISM POWER", "WARN", tostring(powerResult))
    end

    local redstoneConfigured = config.moreRed and config.moreRed.outputs
        and next(config.moreRed.outputs) ~= nil
    if redstoneConfigured then
        local redstoneOk = type(redstone) == "table"
            and type(redstone.getBundledOutput) == "function"
            and type(redstone.setBundledOutput) == "function"
        addStartupResult("MORE RED", redstoneOk and "OK" or "WARN",
            redstoneOk and "bundled redstone API available" or "bundled redstone API unavailable")
    else
        addStartupResult("MORE RED", "WARN", "no bundled outputs configured")
    end

    local keycards = config.keycards or {}
    if keycards.enabled == true then
        local readerName = keycards.reader
        local readerOk = type(readerName) == "string" and readerName ~= ""
            and peripheral.isPresent(readerName)
            and peripheral.getType(readerName) == "rfid_reader"
        addStartupResult("KEYCARD READER", readerOk and "OK" or "WARN",
            readerOk and readerName or "configured reader unavailable")
        addStartupResult("KEYCARD CRYPTO", keycardPublicKey and "OK" or "WARN",
            keycardPublicKey and "public key loaded" or tostring(keycardCryptoError or "public key unavailable"))
    else
        addStartupResult("KEYCARD", "WARN", "access control disabled")
    end

    for _, entry in ipairs(monitors) do
        local ok, err = pcall(drawStartupReport, entry)
        if not ok then logger:error("Startup report failed [" .. entry.name .. "]: " .. tostring(err)) end
    end
end

local function drawTurnOff(entry)
    local m = entry.object
    local w, h = m.getSize()
    m.setBackgroundColor(colors.black)
    m.setTextColor(colors.white)
    m.clear()
    local title = "MEKANISM FISSION SCADA"
    local shutdown = "SYSTEM IS OFFLINE"
    writeAt(m, math.max(1, math.floor((w - #title) / 2) + 1),
        math.max(1, math.floor(h / 2) - 2), title, colors.cyan, nil, w)
    writeAt(m, math.max(1, math.floor((w - #shutdown) / 2) + 1),
        math.max(1, math.floor(h / 2)), shutdown, colors.red, nil, w)
end

local function drawMonitorOverlay(entry, data)
    local m = entry.object
    local w, h = m.getSize()
    local blink = math.floor(os.clock() * 2) % 2 == 0

    -- The heartbeat is independent of reactor telemetry and stays visible on
    -- every assigned monitor, including graph and diagnostics screens.
    writeAt(m, w, 1, blink and "*" or ".", blink and colors.lime or colors.gray, nil, 1)

    -- RFID scan status belongs to the operator-facing main SCADA display.
    -- Graph, sensor, reactor and power monitors keep their own telemetry layouts.
    if entry.role == "mainscada" then
        local keycards = config.keycards or {}
        if panelLocked and keycards.enabled == true then
            local readerName = keycards.reader
            local readerReady = false
            if type(readerName) == "string" and readerName ~= "" then
                readerReady = peripheral.isPresent(readerName)
                    and peripheral.getType(readerName) == "rfid_reader"
            else
                readerReady = peripheral.find("rfid_reader") ~= nil
            end
            local accessText = not readerReady and "RFID [OFFLINE]" or
                (blink and "RFID [SCAN]" or "RFID [WAIT]")
            writeAt(m, math.max(1, w - #accessText + 1), math.min(2, h),
                accessText, readerReady and colors.lime or colors.red, nil, #accessText)
        end
    end

    local failed = {}
    if type(data) == "table" and type(data.telemetryErrors) == "table" then
        for key, detail in pairs(data.telemetryErrors) do
            local method = tostring(detail):match("^([^:]+):")
            failed[#failed + 1] = tostring(key) ..
                (method and (" [" .. method .. "]") or "")
        end
    elseif type(data) ~= "table" and pollReason ~= "WAITING FOR FIRST POLL" then
        failed[#failed + 1] = tostring(pollReason)
    end
    for _, issue in ipairs((latestEnergy and latestEnergy.telemetryErrors) or {}) do
        failed[#failed + 1] = tostring(issue.device) .. "." .. tostring(issue.field) ..
            " [" .. tostring(issue.method) .. "]"
    end
    table.sort(failed)
    if #failed > 0 then
        local message = "TELEMETRY ERROR: " .. table.concat(failed, ", ")
        local maxWidth = math.max(1, w - 14)
        writeAt(m, 2, math.min(2, h), message, colors.red, nil, maxWidth)
    end
end

local function drawBar(m, x, y, width, value, fg)
    value = tonumber(value) or 0
    value = math.max(0, math.min(1, value))
    local filled = math.floor(width * value + 0.5)
    for i=0,width-1 do
        writeAt(m,x+i,y," ",colors.white,i < filled and (fg or colors.lime) or colors.gray,1)
    end
end

local function drawButton(m, side, x, y, width, label, action, bg)
    local w,h = m.getSize()
    if y < 1 or y > h or x > w then return end
    width = math.min(width, w-x+1)
    if width < 1 then return end
    setColors(m,colors.white,bg)
    m.setCursorPos(x,y)
    m.write(string.rep(" ",width))
    local text = tostring(label)
    local tx = x + math.max(0,math.floor((width-#text)/2))
    m.setCursorPos(tx,y)
    m.write(text:sub(1,width))
    buttons[side] = buttons[side] or {}
    table.insert(buttons[side],{x=x,y=y,w=width,action=action})
end

local function drawMetric(m, label, value, y, color, percent, compactWidth)
    local w = m.getSize()
    local limit = compactWidth or w
    writeAt(m,2,y,label,colors.lightGray,nil,math.min(12,limit-3))
    if percent then
        local barX = 15
        -- Keep the percentage value visible before the right-side control panel,
        -- while using all remaining space for the progress bar.
        local barWidth
        if compactWidth then
            barWidth = math.max(2, math.min(18, limit - 19))
        else
            barWidth = math.max(5, math.min(18, w - 24))
        end
        drawBar(m,barX,y,barWidth,value,color)
        writeAt(m,barX+barWidth,y,string.format("%3.0f%%",value*100),colors.white,nil,
            compactWidth and 3 or 5)
    else
        local valueX = compactWidth and 15 or math.max(15,math.floor(w*0.48))
        writeAt(m,valueX,y,value,colors.cyan,nil,
            compactWidth and math.max(1,limit-valueX+2) or math.max(1,w-valueX+1))
    end
end

local function renderMain(entry,data)
    local m,side=entry.object,entry.name
    local w,h=m.getSize()
    buttons[side]={}
    m.setBackgroundColor(colors.black);m.setTextColor(colors.white);m.clear()
    drawHeader(m,"FISSION REACTOR  /  CONTROL","MEKANISM SCADA  |  "..(os.date and os.date("%H:%M:%S") or "LIVE"))
    local versionLabel = "v" .. tostring(installedVersion.version or "0.0.0") ..
        " b" .. tostring(installedVersion.build or 0)
    -- Keep the release label below the two-line header and make it the
    -- manual update-check target. This avoids overwriting "MEKANISM SCADA".
    local updateLabel = versionLabel .. " " .. tostring(updateState.label or "?")
    drawButton(m,side,2,3,math.min(w-2,#updateLabel),updateLabel,
        "UPDATE_CHECK",updateState.color or colors.gray)
    if updateState.dismissed or updateState.available then
        writeAt(m,2,5,updateState.message,colors.orange,nil,math.max(1,w-2))
    end
    local status = not data and "NO TELEMETRY" or (reactor.emergency and "SCRAM" or (data.status and "RUNNING" or "STANDBY"))
    local statusColor = (reactor.emergency or not data) and colors.red or (data.status and colors.lime or colors.orange)
    fillRow(m,4,statusColor)
    writeAt(m,2,4,"SYSTEM STATUS: "..status,colors.white,statusColor,w-2)

    local compact = h >= 19 and w >= 38
    local metricWidth = compact and math.max(17,w-20) or w
    if data then
        drawMetric(m,"TEMPERATURE",string.format("%.1f / %.0f C",data.temperature,reactor.config.maxTemperature),6,nil,false,metricWidth)
        drawMetric(m,"BURN RATE",string.format("%.2f / %.2f",data.actualBurnRate,data.maxBurnRate),7,nil,false,metricWidth)
        drawMetric(m,"FUEL",data.fuelPercent,9,colors.lime,true,metricWidth)
        drawMetric(m,"COOLANT",data.coolantPercent,10,colors.cyan,true,metricWidth)
        drawMetric(m,"WASTE",data.wastePercent,11,colors.orange,true,metricWidth)
        drawMetric(m,"HEATED",data.heatedCoolantPercent,12,colors.blue,true,metricWidth)
        drawMetric(m,"DAMAGE",data.damage,13,colors.red,true,metricWidth)
    else
        writeAt(m,2,6,"TELEMETRY UNAVAILABLE",colors.red,nil,metricWidth)
        writeAt(m,2,7,pollReason,colors.orange,nil,metricWidth)
    end

    local rightX = math.max(1,w-17)
    if panelLocked then
        writeAt(m,rightX,6,"ACCESS LOCKED",colors.orange,nil,17)
        writeAt(m,rightX,7,"PIN: "..string.rep("*",#pinBuffer),colors.white,nil,17)
        local labels={"1","2","3","4","5","6","7","8","9","CLR","0","OK"}
        for i,label in ipairs(labels) do
            local col=(i-1)%3
            local row=math.floor((i-1)/3)
            drawButton(m,side,rightX+col*4,9+row*2,4,label,label,colors.gray)
        end
    elseif pinChangeMode then
        writeAt(m,rightX,6,"CHANGE PIN",colors.cyan,nil,17)
        writeAt(m,rightX,7,pinChangeFirst and "CONFIRM NEW PIN" or "ENTER NEW PIN",colors.white,nil,17)
        writeAt(m,rightX,8,string.rep("*",#pinBuffer),colors.lime,nil,17)
        local labels={"1","2","3","4","5","6","7","8","9","CLR","0","OK"}
        for i,label in ipairs(labels) do
            local col=(i-1)%3
            local row=math.floor((i-1)/3)
            local action=label=="CLR" and "PIN_CLR" or (label=="OK" and "PIN_OK" or label)
            drawButton(m,side,rightX+col*4,10+row*2,4,label,action,colors.gray)
        end
        writeAt(m,2,math.max(15,h-5),"4-8 DIGITS  |  ENTER TWICE",colors.orange,nil,math.max(1,w-20))
        drawButton(m,side,2,h-3,9,"CANCEL","PIN_CANCEL",colors.red)
    else
        writeAt(m,rightX,6,"ROLE: "..string.upper(tostring(panelRole or "UNKNOWN")),colors.cyan,nil,17)
        writeAt(m,rightX,7,tostring(panelIdentity or ""):sub(1,17),colors.white,nil,17)

        if compact then
            -- A dedicated right rail separates security and burn-rate controls
            -- from reactor telemetry and the system power actions.
            for y=5,h-2 do writeAt(m,rightX-2,y,"|",colors.gray) end

            writeAt(m,rightX,8,"SECURITY",colors.lightBlue,nil,17)
            if panelRole=="viewer" then
                drawButton(m,side,rightX,9,17,"LOCK PANEL","LOCK",colors.gray)
            else
                drawButton(m,side,rightX,9,17,"LOCK","LOCK",colors.gray)
                if panelRole=="admin" then
                    drawButton(m,side,rightX,10,17,"CHANGE PIN","CHANGE_PASSWORD",colors.purple)
                    drawButton(m,side,rightX,11,17,"MODE "..tostring(auto.mode or "AUTO"),
                        "POWER_MODE",auto.mode=="PEAK" and colors.orange or
                            (auto.mode=="ECONOMY" and colors.lime or colors.blue))
                end
            end

            if panelRole~="viewer" then
                writeAt(m,rightX,12,"BURN RATE CONTROL",colors.orange,nil,17)
                local step = math.max(1, math.floor(tonumber(config.burnStep) or 1))
                drawButton(m,side,rightX,13,8,"-"..step,"BURN:-"..step,colors.orange)
                drawButton(m,side,rightX+9,13,8,"+"..step,"BURN:"..step,colors.lime)
                drawButton(m,side,rightX,14,17,"STEP: "..step.." mB/t","BURN_STEP",colors.gray)
                drawButton(m,side,rightX,17,17,auto.enabled and "AUTO: ON" or "AUTO MODE",
                    "AUTO",auto.enabled and colors.lime or colors.blue)
            end
        else
            if panelRole=="viewer" then
                drawButton(m,side,rightX,8,17,"LOCK PANEL","LOCK",colors.gray)
            else
                drawButton(m,side,rightX,8,17,"LOCK PANEL","LOCK",colors.gray)
                if panelRole=="admin" then
                    drawButton(m,side,rightX,9,17,"CHANGE PASSWORD","CHANGE_PASSWORD",colors.purple)
                    drawButton(m,side,rightX,10,17,"MODE "..tostring(auto.mode or "AUTO"),
                        "POWER_MODE",auto.mode=="PEAK" and colors.orange or
                            (auto.mode=="ECONOMY" and colors.lime or colors.blue))
                end
            end
        end

        if panelRole=="viewer" then
            writeAt(m,2,math.max(15,h-5),"VIEW ONLY",colors.orange)
        elseif panelRole=="admin" then
            writeAt(m,2,math.max(15,h-5),"OPERATOR CONSOLE  /  ADMIN",colors.cyan)
        else
            writeAt(m,2,math.max(15,h-5),"OPERATOR CONSOLE",colors.cyan)
        end

        if compact and panelRole~="viewer" then
            -- Keep reactor start/stop, computer reboot and shutdown in one group.
            local systemControls={
                {data and data.status and "STOP" or "START",
                    data and data.status and "STOP" or "START",
                    data and data.status and colors.red or colors.green}
            }
            if panelRole=="admin" then
                systemControls[#systemControls+1]={"REBOOT","REBOOT",colors.orange}
                if pendingSystemAction then
                    systemControls[#systemControls+1]={"CONFIRM "..string.upper(pendingSystemAction),
                        "CONFIRM_SYSTEM",colors.red}
                    systemControls[#systemControls+1]={"CANCEL","CANCEL_SYSTEM",colors.gray}
                else
                    systemControls[#systemControls+1]={"SHUTDOWN","SHUTDOWN",colors.red}
                end
            end
            if reactor.emergency then
                systemControls[#systemControls+1]={"RESET","RESET",colors.red}
            end
            local gap=1
            local left=2
            local available=w-3
            local bw=math.max(4,math.floor((available-gap*(#systemControls-1))/#systemControls))
            local x=left
            for index,item in ipairs(systemControls) do
                local width=index==#systemControls and math.min(bw,w-x) or bw
                drawButton(m,side,x,h-1,width,item[1],item[2],item[3])
                x=x+width+gap
            end
        elseif compact and panelRole=="viewer" then
            writeAt(m,2,h-1,"VIEWER ACCESS",colors.orange,nil,w-3)
        elseif not compact and h>=19 and w>=38 then
            drawButton(m,side,2,h-1,math.max(8,math.floor(w/3)),"START / STOP",
                data and data.status and "STOP" or "START",data and data.status and colors.red or colors.green)
            if panelRole=="admin" then
                drawButton(m,side,math.floor(w/3)+3,h-1,math.max(8,math.floor(w/3)),"REBOOT","REBOOT",colors.orange)
                drawButton(m,side,2*math.floor(w/3)+3,h-1,math.max(8,math.floor(w/3)),"SHUTDOWN","SHUTDOWN",colors.red)
            end
        elseif not compact then
            writeAt(m,2,math.max(15,h-3),"MAINSCADA REQUIRES 38x19 FOR FULL CONTROLS",
                colors.orange,nil,w-2)
        end
    end
    writeAt(m,2,h,"POLL "..(pollHealthy and "OK" or "FAULT").."  |  SAFETY "..(safetyHealthy and "ARMED" or "TRIPPED"),
        pollHealthy and colors.lime or colors.red,nil,w-2)
end

local function getGraphValue(field, data, energy)
    if type(data) == "table" and type(data[field]) == "number" then
        return data[field]
    end
    if type(energy) ~= "table" then return nil end
    local mek = energy.mek or {}
    if field == "mekProduction" then return mek.production end
    if field == "generatorProduction" then return mek.generatorProduction end
    if field == "turbineProduction" then return mek.turbineProduction end
    if field == "mekConsumption" and (tonumber(mek.consumerCount) or 0) > 0 then
        return mek.consumption
    end
    if field == "matrixInput" then return mek.matrixInput end
    if field == "matrixOutput" then return mek.matrixOutput end
    if field == "reserveCoolantPercent" then return energy.reserveCoolantPercent end

    local function aggregate(list, key)
        local total, count = 0, 0
        for _, item in ipairs(list or {}) do
            local value = tonumber(item[key])
            if value then total, count = total + value, count + 1 end
        end
        return count > 0 and total or nil
    end
    if field == "matrixStoredEnergy" then return aggregate(mek.matrices, "energy") end
    if field == "matrixCapacity" then return aggregate(mek.matrices, "capacity") end
    if field == "storageEnergy" then return aggregate(mek.storage, "energy") end
    if field == "storageCapacity" then return aggregate(mek.storage, "capacity") end
    if field == "totalStoredEnergy" then
        local matrix = aggregate(mek.matrices, "energy")
        local storage = aggregate(mek.storage, "energy")
        if matrix == nil and storage == nil then return nil end
        return (matrix or 0) + (storage or 0)
    end
    if field == "totalStorageCapacity" then
        local matrix = aggregate(mek.matrices, "capacity")
        local storage = aggregate(mek.storage, "capacity")
        if matrix == nil and storage == nil then return nil end
        return (matrix or 0) + (storage or 0)
    end

    local function average(list, key)
        local total, count = 0, 0
        for _, item in ipairs(list or {}) do
            local value = tonumber(item[key])
            if value then total, count = total + value, count + 1 end
        end
        return count > 0 and total / count or nil
    end
    if field == "matrixChargePercent" then return average(mek.matrices, "chargePercent") end
    if field == "boilerWaterPercent" then return average(mek.boilers, "waterPercent") end
    if field == "boilerTemperature" then return average(mek.boilers, "temperature") end
    if field == "boilerSteamPercent" then return average(mek.boilers, "steamPercent") end
    if field == "storageChargePercent" then return average(mek.storage, "chargePercent") end
    if field == "turbineSteamPercent" then
        local maximum
        for _, device in ipairs(energy.devices or {}) do
            if device.kind == "mekanism_turbine" and type(device.steamPercent) == "number" then
                maximum = maximum and math.max(maximum, device.steamPercent) or device.steamPercent
            end
        end
        return maximum
    end
    return nil
end

local function appendHistory(data, energy)
    for _,entry in ipairs(monitors) do
        if entry.role=="graph" then
            local cfg=config.graphs and config.graphs[entry.name] or {}
            local interval=math.max(0.2,tonumber(cfg.sampleInterval) or 1)
            if os.clock()-(graphLastSample[entry.name] or -100) >= interval then
                graphLastSample[entry.name]=os.clock()
                history[entry.name]=history[entry.name] or {}
                local maxCount=math.max(30,math.min(600,tonumber(cfg.history) or 120))
                for _,field in ipairs(cfg.fields or {"temperature"}) do
                    local value = getGraphValue(field, data, energy)
                    if type(value) == "number" then
                        local list=history[entry.name][field] or {}
                        list[#list+1]=value
                        while #list>maxCount do table.remove(list,1) end
                        history[entry.name][field]=list
                    end
                end
            end
        end
    end
end

local function drawGraphLine(m, x0, y0, x1, y1)
    local dx = math.abs(x1 - x0)
    local sx = x0 < x1 and 1 or -1
    local dy = -math.abs(y1 - y0)
    local sy = y0 < y1 and 1 or -1
    local err = dx + dy

    while true do
        writeAt(m, x0, y0, "*", colors.lime, nil, 1)
        if x0 == x1 and y0 == y1 then break end

        local e2 = 2 * err
        if e2 >= dy then
            err = err + dy
            x0 = x0 + sx
        end
        if e2 <= dx then
            err = err + dx
            y0 = y0 + sy
        end
    end
end

local function getGraphRange(field, values, cfg)
    local custom = cfg.ranges and cfg.ranges[field]
    local info = FIELD_INFO[field] or {}
    local minValue = custom and tonumber(custom.min) or info.min
    local maxValue = custom and tonumber(custom.max) or info.max

    if maxValue == "reactor" then
        maxValue = tonumber(reactor.config.maxTemperature) or 950
    elseif maxValue == nil and (field == "burnRate" or field == "actualBurnRate") then
        maxValue = latestData and tonumber(latestData.maxBurnRate) or nil
    end

    if type(minValue) == "number" and type(maxValue) == "number" and maxValue > minValue then
        return minValue, maxValue
    end

    local low = values[1] or 0
    local high = low
    for _, value in ipairs(values) do
        low = math.min(low, value)
        high = math.max(high, value)
    end

    local span = high - low
    local padding = math.max(span * 0.08, math.abs(high) * 0.05, 0.5)
    return math.max(0, low - padding), high + padding
end

local function renderGraph(entry)
    local m, side = entry.object, entry.name
    local w, h = m.getSize()
    buttons[side] = {}
    m.setBackgroundColor(colors.black)
    m.setTextColor(colors.white)
    m.clear()

    drawHeader(m, "TELEMETRY TREND  /  " .. side, "LIVE HISTORY  |  LINEAR / INTERPOLATED")
    local cfg = config.graphs and config.graphs[side] or {}
    local fields = cfg.fields or {"temperature", "burnRate"}
    if #fields == 0 then fields = {"temperature"} end

    local top, bottom = 4, h - 1
    local available = math.max(1, bottom - top + 1)
    local slot = math.max(3, math.floor(available / #fields))

    for index, field in ipairs(fields) do
        local info = FIELD_INFO[field] or {label=field, unit=""}
        local values = history[side] and history[side][field] or {}
        local y0 = top + (index - 1) * slot
        local plotTop = y0 + 1
        local plotBottom = math.min(bottom, y0 + slot - 1)
        local plotHeight = math.max(1, plotBottom - plotTop)
        local multiplier = info.multiplier or 1
        local current = values[#values]
        local currentText = current and string.format("%.1f %s", current * multiplier, info.unit or "") or "--"

        writeAt(m, 2, y0, (info.label or field) .. "  " .. currentText, colors.cyan, nil, w - 2)

        local showAxis = w >= 28
        local plotLeft = 2
        local plotRight = showAxis and (w - 12) or (w - 1)
        local plotWidth = math.max(2, plotRight - plotLeft + 1)

        if #values > 1 and plotHeight >= 1 and plotWidth > 1 then
            local minValue, maxValue = getGraphRange(field, values, cfg)
            local range = math.max(0.000001, maxValue - minValue)

            -- Horizontal guide lines make small movements easier to read.
            if plotHeight >= 4 then
                for level = 1, 3 do
                    local gridY = plotBottom - math.floor(plotHeight * level / 4 + 0.5)
                    for x = plotLeft, plotRight do
                        writeAt(m, x, gridY, ".", colors.gray, nil, 1)
                    end
                end
            end

            local previousX, previousY
            for column = 0, plotWidth - 1 do
                -- Resample the history linearly to the available monitor width.
                local position = 1 + (column / (plotWidth - 1)) * (#values - 1)
                local leftIndex = math.floor(position)
                local rightIndex = math.min(#values, leftIndex + 1)
                local fraction = position - leftIndex
                local value = values[leftIndex] + (values[rightIndex] - values[leftIndex]) * fraction
                local ratio = math.max(0, math.min(1, (value - minValue) / range))
                local y = plotBottom - math.floor(ratio * plotHeight + 0.5)
                local x = plotLeft + column

                if previousX then
                    drawGraphLine(m, previousX, previousY, x, y)
                else
                    writeAt(m, x, y, "*", colors.lime, nil, 1)
                end
                previousX, previousY = x, y
            end

            if showAxis then
                writeAt(m, plotRight + 2, plotTop,
                    string.format("%g", maxValue * multiplier), colors.gray, nil, w - plotRight - 1)
                writeAt(m, plotRight + 2, plotBottom,
                    string.format("%g", minValue * multiplier), colors.gray, nil, w - plotRight - 1)
            end
        else
            writeAt(m, 2, plotTop, "Collecting samples...", colors.gray, nil, math.max(1, plotRight - 1))
            if current then
                writeAt(m, 2, plotBottom, string.format("Current: %.1f %s", current * multiplier, info.unit or ""),
                    colors.lightGray, nil, w - 2)
            end
        end
    end

    writeAt(m, 2, h, "Samples: " .. tostring(cfg.history or 120) ..
        "  Interval: " .. tostring(cfg.sampleInterval or 1) .. "s", colors.lightGray, nil, w - 2)
end

local function led(m,x,y,label,state,color,blink,maxWidth)
    local on=state and (not blink or pollBeat)
    writeAt(m,x,y,on and "[*]" or "[ ]",on and color or colors.gray,nil,3)
    local width = maxWidth or math.max(1,m.getSize()-x-3)
    writeAt(m,x+4,y,label,colors.white,nil,math.max(1,width))
end

local function renderSensors(entry, data)
    local m, side = entry.object, entry.name
    local w, h = m.getSize()
    buttons[side] = {}
    m.setBackgroundColor(colors.black)
    m.setTextColor(colors.white)
    m.clear()
    drawHeader(m, "SENSOR / I-O DIAGNOSTICS",
        "POLL " .. tostring(pollCount) .. "  |  EXTRA INFO " ..
        (#infoErrors == 0 and "OK" or "PARTIAL"))

    local adapter = reactor:isConnected()
    local formed = data and data.formed == true
    local running = data and data.status == true
    local speaker = false
    if config.speaker and config.speaker ~= "" then
        speaker = peripheral.isPresent(config.speaker)
            and peripheral.getType(config.speaker) == "speaker"
    else
        speaker = peripheral.find("speaker") ~= nil
    end

    local keycards = config.keycards or {}
    local readerName = keycards.reader
    local encoderName = keycards.encoder
    local readerPresent
    if readerName and readerName ~= "" then
        readerPresent = peripheral.isPresent(readerName)
            and peripheral.getType(readerName) == "rfid_reader"
    else
        readerPresent = peripheral.find("rfid_reader") ~= nil
    end
    local encoderPresent
    if encoderName and encoderName ~= "" then
        encoderPresent = peripheral.isPresent(encoderName)
            and peripheral.getType(encoderName) == "card_encoder"
    else
        encoderPresent = peripheral.find("card_encoder") ~= nil
    end

    local logAvailable = fs.exists(logger.path)
    local alarmAvailable = fs.exists(alarm.path)

    local function metric(x, y, width, label, value, color)
        local labelWidth = math.min(13, math.max(7, math.floor(width * 0.46)))
        writeAt(m, x, y, label, colors.lightGray, nil, labelWidth)
        writeAt(m, x + labelWidth + 1, y, value == nil and "N/A" or tostring(value),
            color or colors.cyan, nil, math.max(1, width - labelWidth - 1))
    end

    local function pct(value)
        if type(value) ~= "number" then return "N/A" end
        return string.format("%.1f%%", value * 100)
    end

    local function number(value, suffix)
        if type(value) ~= "number" then return "N/A" end
        return string.format("%.2f%s", value, suffix or "")
    end

    if w >= 52 and h >= 18 then
        local split = math.floor(w * 0.48)
        local leftWidth = split - 3
        local rightX = split + 2
        local rightWidth = w - rightX

        local statusItems = {
            {"REACTOR ADAPTER", adapter, colors.lime},
            {"STRUCTURE FORMED", formed, colors.lime},
            {"REACTOR RUNNING", running, colors.lime},
            {"TELEMETRY POLL", pollHealthy, colors.lime},
            {"MEKANISM TELEMETRY", #(latestEnergy.telemetryErrors or {}) == 0, colors.cyan},
            {"SAFETY CHECKS", safetyHealthy, colors.lime},
            {"EMERGENCY LATCH", reactor.emergency, colors.red},
            {"AUTO CONTROL", auto.enabled, colors.blue},
            {"ALARM PLAYBACK", alarm:isPlaying(), colors.orange},
            {"SPEAKER DEVICE", speaker, colors.lime},
            {"RFID CARD READER", readerPresent, colors.lime},
            {"CARD ENCODER", encoderPresent, colors.lime},
            {"EVENT LOG FILE", logAvailable, colors.lime},
            {"ALARM AUDIO FILE", alarmAvailable, colors.lime},
            {"EXTRA INFO API", #infoErrors == 0 and next(latestInfo) ~= nil, colors.cyan}
        }

        local statusRows = math.min(#statusItems, h - 5)
        for i = 1, statusRows do
            local item = statusItems[i]
            led(m, 2, 3 + i, item[1], item[2], item[3],
                item[1] == "TELEMETRY POLL", leftWidth - 4)
        end

        local dimensions = "N/A"
        if latestInfo.width and latestInfo.length and latestInfo.height then
            dimensions = tostring(latestInfo.width) .. "x" ..
                tostring(latestInfo.length) .. "x" .. tostring(latestInfo.height)
        end

        local metrics = {
            {"TEMPERATURE", data and number(data.temperature, " C") or nil, colors.cyan},
            {"DAMAGE", data and pct(data.damage) or nil, colors.orange},
            {"FUEL", data and pct(data.fuelPercent) or nil, colors.lime},
            {"FUEL AMOUNT", data and number(data.fuelAmount, " mB") or nil, colors.cyan},
            {"FUEL CAPACITY", data and number(data.fuelCapacity, " mB") or nil, colors.cyan},
            {"COOLANT", data and pct(data.coolantPercent) or nil, colors.cyan},
            {"COOLANT AMOUNT", data and number(data.coolantAmount, " mB") or nil, colors.cyan},
            {"COOLANT CAPACITY", data and number(data.coolantCapacity, " mB") or nil, colors.cyan},
            {"COOLANT NEEDED", data and number(data.coolantNeeded, " mB") or nil, colors.cyan},
            {"HEATED COOLANT", data and pct(data.heatedCoolantPercent) or nil, colors.cyan},
            {"HEATED AMOUNT", data and number(data.heatedCoolantAmount, " mB") or nil, colors.cyan},
            {"HEATED CAPACITY", data and number(data.heatedCoolantCapacity, " mB") or nil, colors.cyan},
            {"HEATED NEEDED", data and number(data.heatedCoolantNeeded, " mB") or nil, colors.cyan},
            {"WASTE", data and pct(data.wastePercent) or nil, colors.orange},
            {"WASTE AMOUNT", data and number(data.wasteAmount, " mB") or nil, colors.orange},
            {"WASTE CAPACITY", data and number(data.wasteCapacity, " mB") or nil, colors.orange},
            {"BURN TARGET", data and number(data.burnRate, " mB/t") or nil, colors.cyan},
            {"ACTUAL BURN", data and number(data.actualBurnRate, " mB/t") or nil, colors.cyan},
            {"MAX BURN", data and number(data.maxBurnRate, " mB/t") or nil, colors.cyan},
            {"HEAT CAPACITY", number(latestInfo.heatCapacity), colors.cyan},
            {"BOIL EFFICIENCY", number(latestInfo.boilEfficiency), colors.cyan},
            {"FUEL ASSEMBLIES", latestInfo.fuelAssemblies, colors.cyan},
            {"DIMENSIONS", dimensions, colors.cyan}
        }

        local metricRows = math.min(#metrics, h - 5)
        for i = 1, metricRows do
            local item = metrics[i]
            metric(rightX, 3 + i, rightWidth, item[1], item[2], item[3])
        end
    else
        local compact = {
            {label="ADAPTER", value=adapter, color=colors.lime, kind="led"},
            {label="FORMED", value=formed, color=colors.lime, kind="led"},
            {label="RUNNING", value=running, color=colors.lime, kind="led"},
            {label="TELEMETRY", value=pollHealthy, color=colors.lime, kind="led"},
            {label="SAFETY", value=safetyHealthy, color=colors.lime, kind="led"},
            {label="EMERGENCY", value=reactor.emergency, color=colors.red, kind="led"},
            {label="TEMP", value=data and number(data.temperature, " C") or "N/A"},
            {label="FUEL", value=data and pct(data.fuelPercent) or "N/A"},
            {label="COOLANT", value=data and pct(data.coolantPercent) or "N/A"},
            {label="WASTE", value=data and pct(data.wastePercent) or "N/A"},
            {label="DAMAGE", value=data and pct(data.damage) or "N/A"},
            {label="BURN", value=data and number(data.burnRate, " mB/t") or "N/A"},
            {label="AUTO", value=auto.enabled and "ON" or "OFF"},
            {label="AUDIO", value=(alarm:isPlaying() and "PLAYING" or (speaker and "READY" or "NO SPEAKER"))},
            {label="KEYCARDS", value=(readerPresent and encoderPresent) and "READER + ENCODER" or "DEVICE MISSING"},
            {label="LOG / ALARM", value=(logAvailable and "LOG OK" or "LOG MISSING") ..
                " / " .. (alarmAvailable and "AUDIO OK" or "AUDIO MISSING")}
        }

        local visible = math.min(#compact, math.max(1, h - 6))
        for i = 1, visible do
            local item = compact[i]
            local y = 3 + i
            if item.kind == "led" then
                led(m, 2, y, item.label, item.value, item.color, item.label == "TELEMETRY")
            else
                metric(2, y, w - 3, item.label, item.value, colors.cyan)
            end
        end
    end

    writeAt(m, 2, h - 1, "POLL: " .. (pollHealthy and "OK" or "FAULT") ..
        "  |  SAFETY: " .. (safetyHealthy and "OK" or "TRIPPED"),
        safetyHealthy and colors.lime or colors.red, nil, w - 2)
    if not safetyHealthy then
        writeAt(m, 2, h, "CHECK: " .. tostring(pollReason), colors.orange, nil, w - 2)
    elseif alarm.lastError then
        writeAt(m, 2, h, "ALARM: " .. tostring(alarm.lastError), colors.orange, nil, w - 2)
    else
        writeAt(m, 2, h, "EXTRA SENSOR POLL: " .. tostring(config.infoInterval or 5) .. "s",
            colors.gray, nil, w - 2)
    end
end



local cachedLogEntries, cachedLogKey, cachedLogReadAt = {}, nil, 0

local function readRecentLogs(limit, offset)
    local currentSize = fs.exists(logger.path) and fs.getSize(logger.path) or 0
    local rotatedPath = logger.path .. ".1"
    local rotatedSize = fs.exists(rotatedPath) and fs.getSize(rotatedPath) or 0
    local cacheKey = tostring(currentSize) .. ":" .. tostring(rotatedSize)

    if cacheKey ~= cachedLogKey or os.clock() - cachedLogReadAt >= 1 then
        local entries = {}

        local function readFile(path)
            if not fs.exists(path) then return end
            local ok, handle = pcall(fs.open, path, "r")
            if not ok or not handle then return end

            local readOk, content = pcall(handle.readAll)
            pcall(handle.close)
            if not readOk or type(content) ~= "string" then return end

            for line in content:gmatch("[^\r\n]+") do
                local timestamp, level, message =
                    line:match("^%[([^%]]+)%]%s*%[([^%]]+)%]%s*(.*)$")
                if timestamp then
                    entries[#entries + 1] = {
                        timestamp = timestamp,
                        level = string.upper(level),
                        message = message
                    }
                end
            end
        end

        -- The rotated file contains older entries, so load it before the active log.
        readFile(rotatedPath)
        readFile(logger.path)

        cachedLogEntries = entries
        cachedLogKey = cacheKey
        cachedLogReadAt = os.clock()
    end

    local total = #cachedLogEntries
    local last = math.max(0, total - math.max(0, tonumber(offset) or 0))
    local first = math.max(1, last - math.max(1, tonumber(limit) or 1) + 1)
    local result = {}

    for i = first, last do
        result[#result + 1] = cachedLogEntries[i]
    end

    return result, total
end

local function renderReactor(entry, data)
    local m, side = entry.object, entry.name
    local w, h = m.getSize()
    buttons[side] = {}
    m.setBackgroundColor(colors.black)
    m.setTextColor(colors.white)
    m.clear()

    drawHeader(m, "REACTOR STATUS", "ADAPTER: " .. tostring(config.reactor))

    local state = not data and "NO TELEMETRY" or
        (reactor.emergency and "SCRAM" or (data.status and "RUNNING" or "STANDBY"))
    local stateColor = (reactor.emergency or not data) and colors.red or
        (data and data.status and colors.lime or colors.orange)
    writeAt(m, 2, 4, "REACTOR: " .. state ..
        "  |  " .. (data and data.formed and "FORMED" or "NOT FORMED"),
        stateColor, nil, w - 2)

    local _, totalEntries = readRecentLogs(1, 0)
    local summaryEntries = readRecentLogs(math.max(1, totalEntries), 0)
    local counts = {INFO=0, WARN=0, ERROR=0, ALARM=0}
    for _, logEntry in ipairs(summaryEntries) do
        if counts[logEntry.level] ~= nil then
            counts[logEntry.level] = counts[logEntry.level] + 1
        end
    end

    writeAt(m, 2, 5, string.format(
        "LOG SUMMARY: INFO %d  WARN %d  ERROR %d  ALARM %d",
        counts.INFO, counts.WARN, counts.ERROR, counts.ALARM
    ), colors.lightGray, nil, w - 2)
    writeAt(m, 2, 6, "RECENT EVENTS", colors.cyan, nil, w - 2)

    -- Use all available monitor rows instead of imposing an arbitrary 8-line limit.
    local firstY = 7
    local visible = math.max(1, h - 8)
    logPageSizes[side] = visible

    -- Offset is counted from the newest entry; the oldest page may contain fewer rows.
    local maxOffset = math.max(0, totalEntries - 1)
    local offset = math.max(0, math.min(maxOffset, tonumber(logOffsets[side]) or 0))
    logOffsets[side] = offset

    local entries = readRecentLogs(visible, offset)
    local shown = 0

    for _, logEntry in ipairs(entries) do
        local y = firstY + shown
        if y >= h - 1 then break end

        local time = logEntry.timestamp:match("(%d%d:%d%d:%d%d)$") or logEntry.timestamp
        local color = colors.lightGray
        if logEntry.level == "WARN" then color = colors.orange
        elseif logEntry.level == "ERROR" or logEntry.level == "ALARM" then color = colors.red
        elseif logEntry.level == "INFO" then color = colors.lime end

        local line = time .. " [" .. logEntry.level .. "] " .. logEntry.message
        writeAt(m, 2, y, line, color, nil, w - 2)
        shown = shown + 1
    end

    if #entries == 0 then
        writeAt(m, 2, firstY, "No log entries yet", colors.gray, nil, w - 2)
    end

    writeAt(m, 2, h - 1, "ALARM: " .. tostring(reactor.alarm or "NONE"),
        reactor.emergency and colors.red or colors.gray, nil, w - 2)

    -- Navigation stays available even while the operator panel is PIN-locked.
    if totalEntries > visible and w >= 28 then
        if offset > 0 then
            drawButton(m, side, 2, h, 9, "NEWER", "LOG_NEWER", colors.blue)
        end
        if offset < maxOffset then
            drawButton(m, side, w - 8, h, 9, "OLDER", "LOG_OLDER", colors.blue)
        end

        local firstShown = totalEntries - offset - #entries + 1
        local lastShown = totalEntries - offset
        local pageText = string.format("%d-%d / %d", firstShown, lastShown, totalEntries)
        writeAt(m, 13, h, pageText, colors.lightGray, nil, math.max(1, w - 22))
    elseif totalEntries > 0 then
        writeAt(m, 2, h, string.format("LOGS %d / %d", #entries, totalEntries),
            colors.lightGray, nil, w - 2)
    end

    if not panelLocked and panelRole == "admin" and w >= 36 then
        drawButton(m, side, math.floor((w - 8) / 2) + 1, h, 8,
            "CLEAR", "CLEAR_LOG", colors.red)
    end
end

local function renderPower(entry, data)
    local m, side = entry.object, entry.name
    local w, h = m.getSize()
    buttons[side] = {}
    m.setBackgroundColor(colors.black)
    m.setTextColor(colors.white)
    m.clear()

    drawHeader(m, "MEKANISM POWER / LIVE TELEMETRY",
        "GENERATION  |  CONSUMPTION  |  STEAM  |  STORAGE")

    local energy = latestEnergy or {}
    local mek = energy.mek or {}
    local devices = energy.devices or {}
    local peripheralConfig = (config.power and config.power.peripherals) or {}

    local function compact(value, unit)
        if type(value) ~= "number" then return "N/A" end
        local absolute = math.abs(value)
        local suffixes = {"", "K", "M", "G", "T", "P", "E"}
        local index = 1
        while absolute >= 1000 and index < #suffixes do
            value = value / 1000
            absolute = absolute / 1000
            index = index + 1
        end
        local number
        if index == 1 or absolute >= 100 then
            number = string.format("%.0f", value)
        elseif absolute >= 10 then
            number = string.format("%.1f", value)
        else
            number = string.format("%.2f", value)
        end
        return number .. suffixes[index] .. (unit or "")
    end

    local function line(y, value, color)
        if y >= 3 and y < h - 1 then
            writeAt(m, 2, y, value, color or colors.lightGray, nil, w - 2)
        end
    end

    local function formatEta(seconds)
        if type(seconds) ~= "number" or seconds < 0 then return nil end
        seconds = math.floor(seconds)
        local days = math.floor(seconds / 86400)
        local hours = math.floor((seconds % 86400) / 3600)
        local minutes = math.floor((seconds % 3600) / 60)
        if days > 0 then return string.format("%dd %dh %dm", days, hours, minutes) end
        if hours > 0 then return string.format("%dh %dm", hours, minutes) end
        if minutes > 0 then return string.format("%dm %ds", minutes, seconds % 60) end
        return string.format("%ds", seconds)
    end

    local nameColors = {
        white=colors.white, cyan=colors.cyan, lime=colors.lime, green=colors.green,
        yellow=colors.yellow, orange=colors.orange, red=colors.red, pink=colors.pink,
        purple=colors.purple, blue=colors.blue, lightBlue=colors.lightBlue, gray=colors.gray
    }

    local function chargeColor(value)
        if type(value) ~= "number" then return colors.gray end
        if value < 0.20 then return colors.red end
        if value < 0.40 then return colors.orange end
        if value < 0.60 then return colors.yellow end
        if value < 0.80 then return colors.lime end
        return colors.green
    end

    local state = not data and "NO TELEMETRY" or
        (reactor.emergency and "SCRAM" or (data.status and "RUNNING" or "STANDBY"))
    line(3, "[REACTOR] " .. state .. "  TEMP " ..
        (data and string.format("%.1f", data.temperature or 0) or "N/A") .. " C  BURN " ..
        (data and string.format("%.2f", data.actualBurnRate or 0) or "N/A") .. " mB/t",
        reactor.emergency and colors.red or (data and data.status and colors.lime or colors.orange))

    line(4, "POWER BALANCE  |  MEKANISM PERIPHERAL TELEMETRY", colors.cyan)
    local turbinePrefix = "TURBINES  " .. tostring(mek.turbineCount or 0) .. "  "
    line(5, turbinePrefix .. "+ " .. compact(mek.turbineProduction, " J/t"), colors.lightGray)
    writeAt(m, 2 + #turbinePrefix, 5, "+", colors.lime)

    local matrixPrefix = "MATRIX  " .. tostring(mek.matrixCount or 0) .. "  "
    local matrixEnergyNow, matrixEnergyCount = 0, 0
    for _, matrix in ipairs(mek.matrices or {}) do
        if type(matrix.energy) == "number" then
            matrixEnergyNow = matrixEnergyNow + matrix.energy
            matrixEnergyCount = matrixEnergyCount + 1
        end
    end
    local matrixInText = "+ " .. compact(mek.matrixInput, " J/t")
    local matrixOutText = "  - " .. compact(mek.matrixOutput, " J/t")
    local matrixNowText = "  NOW " ..
        (matrixEnergyCount > 0 and compact(matrixEnergyNow, " J") or "N/A")
    line(6, matrixPrefix .. matrixInText .. matrixOutText .. matrixNowText, colors.lightGray)
    writeAt(m, 2 + #matrixPrefix, 6, "+", colors.lime)
    local matrixOutX = 2 + #matrixPrefix + #matrixInText + 2
    writeAt(m, matrixOutX, 6, "-", colors.red)
    local matrixNowX = 2 + #matrixPrefix + #matrixInText + #matrixOutText + 2
    writeAt(m, matrixNowX, 6, "NOW", colors.cyan)
    line(7, "ENERGY STORAGE  " .. tostring(#(mek.storage or {})) ..
        "  |  RESERVE TANKS  " .. tostring(energy.reserveCoolantCount or 0), colors.lightGray)

    local boilerRate, boilerCapacity, boilerWater, boilerCount = 0, 0, 0, 0
    local boilerWaterCount = 0
    for _, boiler in ipairs(mek.boilers or {}) do
        boilerCount = boilerCount + 1
        boilerRate = boilerRate + (tonumber(boiler.boilRate) or 0)
        boilerCapacity = boilerCapacity + (tonumber(boiler.boilCapacity) or 0)
        if type(boiler.waterPercent) == "number" then
            boilerWater = boilerWater + boiler.waterPercent
            boilerWaterCount = boilerWaterCount + 1
        end
    end
    local averageBoilerWater = boilerWaterCount > 0
        and string.format("%.0f%%", boilerWater / boilerWaterCount * 100) or "N/A"
    line(8, "BOILERS " .. tostring(boilerCount) ..
        " RATE " .. compact(boilerRate, " mB/t") ..
        "/" .. compact(boilerCapacity, " mB/t") ..
        " WATER " .. averageBoilerWater ..
        " | STEAM " .. compact(mek.steamProduction, " mB/t") ..
        " -> " .. compact(mek.turbineSteamDemand, " mB/t"), colors.cyan)
    local validLoadCount = tonumber(mek.consumerValidCount) or 0
    local loadText
    if validLoadCount > 0 then
        loadText = "LOAD " .. tostring(validLoadCount) .. " DEV " .. compact(mek.consumption, " J/t")
    elseif (tonumber(mek.matrixCount) or 0) > 0 then
        loadText = "MATRIX - " .. compact(mek.matrixOutput, " J/t")
    else
        loadText = "LOAD N/A"
    end
    local generatorPrefix = "GEN " .. tostring(mek.generatorCount or 0) .. "  "
    line(9, generatorPrefix .. "+ " .. compact(mek.generatorProduction, " J/t") ..
        " | " .. loadText, colors.lightGray)
    writeAt(m, 2 + #generatorPrefix, 9, "+", colors.lime)

    local moreRedStatus = {}
    for _, name in ipairs({"emergencyStop", "emergencyCoolant", "steamBypass"}) do
        if moreRed:configured(name) then
            local stateValue = moreRed:getSignal(name)
            moreRedStatus[#moreRedStatus + 1] = name .. "=" ..
                (stateValue == nil and "IDLE" or (stateValue and "ON" or "OFF"))
        end
    end
    line(10, "MORE RED  " .. (#moreRedStatus > 0 and table.concat(moreRedStatus, "  ") or "NOT CONFIGURED"),
        colors.orange)

    local entries = {}
    for _, device in ipairs(devices) do
        local settings = peripheralConfig[device.name]
        local visibleByDefault = device.kind ~= "peripheral"
        local showDevice = type(settings) == "table" and settings.show ~= false
            or settings == nil and visibleByDefault
        if showDevice then
            local displayName = type(settings) == "table" and
                tostring(settings.displayName or "") or ""
            if displayName == "" then displayName = tostring(device.name) end

            local kind = tostring(device.kind or "peripheral")
            local shortKind, metric, buffer = "OTHER", "", ""
            local metricSign, metricNow, matrixInput, matrixOutput
            if kind == "mekanism_turbine" then
                shortKind = "TURB"
                metric = compact(device.production, " J/t")
                metricSign, metricSignColor = "+", colors.lime
                buffer = "STM " .. (type(device.steamPercent) == "number" and
                    string.format("%.0f%%", device.steamPercent * 100) or "N/A")
                if type(device.steamAmount) == "number" and type(device.steamCapacity) == "number" then
                    buffer = buffer .. " " .. compact(device.steamAmount) .. "/" ..
                        compact(device.steamCapacity) .. "B"
                end
                if type(device.energyPercent) == "number" then
                    buffer = buffer .. " E " .. string.format("%.0f%%", device.energyPercent * 100)
                end
            elseif kind == "induction_matrix" then
                shortKind = "MATRIX"
                metric = ""
                matrixInput = device.lastInput
                matrixOutput = device.lastOutput
                buffer = ""
            elseif kind == "mekanism_generator" then
                shortKind = "GEN"
                metric = compact(device.production, " J/t")
                metricSign, metricSignColor = "+", colors.lime
                buffer = ""
            elseif kind == "mekanism_consumer" then
                shortKind = "LOAD"
                metric = compact(device.energyUsage, " J/t")
                metricSign, metricSignColor = "-", colors.red
                buffer = ""
            elseif kind == "mekanism_energy_storage" then
                shortKind = "STORE"
                metric = compact(device.energy) .. "/" .. compact(device.capacity)
                metricNow = true
                buffer = type(device.chargePercent) == "number" and
                    string.format("%.0f%%", device.chargePercent * 100) or ""
            elseif kind == "mekanism_boiler" then
                shortKind = "BOILER"
                metric = "BOIL " .. compact(device.boilRate, " mB/t") ..
                    " / " .. compact(device.boilCapacity, " mB/t")
                local boilerParts = {}
                if type(device.waterPercent) == "number" then
                    boilerParts[#boilerParts + 1] = string.format("W %.0f%%", device.waterPercent * 100)
                end
                if type(device.heatedCoolantPercent) == "number" then
                    boilerParts[#boilerParts + 1] = string.format("HOT %.0f%%", device.heatedCoolantPercent * 100)
                end
                if type(device.cooledCoolantPercent) == "number" then
                    boilerParts[#boilerParts + 1] = string.format("COLD %.0f%%", device.cooledCoolantPercent * 100)
                end
                if type(device.steamPercent) == "number" then
                    boilerParts[#boilerParts + 1] = string.format("STM %.0f%%", device.steamPercent * 100)
                end
                if type(device.temperature) == "number" then
                    boilerParts[#boilerParts + 1] = string.format("%.0fK", device.temperature)
                end
                buffer = table.concat(boilerParts, "  ")
            elseif kind == "fluid_tank" then
                shortKind = "TANK"
                metric = "FLUID " .. (type(device.filledPercent) == "number" and
                    string.format("%.0f%%", device.filledPercent * 100) or "N/A")
                buffer = device.emergency and "RESERVE" or ""
            end
            if shortKind then
                entries[#entries + 1] = {
                    name = displayName,
                    kind = shortKind,
                    metric = metric,
                    buffer = buffer,
                    chargePercent = kind == "induction_matrix" and device.chargePercent or nil,
                    matrixEnergy = kind == "induction_matrix" and device.energy or nil,
                    matrixCapacity = kind == "induction_matrix" and device.capacity or nil,
                    matrixInput = kind == "induction_matrix" and device.lastInput or nil,
                    matrixOutput = kind == "induction_matrix" and device.lastOutput or nil,
                    metricSign = metricSign,
                    metricSignColor = metricSignColor,
                    metricNow = metricNow,
                    nameColor = nameColors[type(settings) == "table" and settings.nameColor or "white"]
                        or colors.white,
                    fillEtaSeconds = kind == "induction_matrix"
                        and device.fillEtaSeconds or nil,
                    fillEtaKind = kind == "induction_matrix" and "matrix" or nil
                }
            end
        end
    end

    local firstY = 12
    local visibleRows = math.max(1, h - firstY - 2)
    local pageCount = math.max(1, math.ceil(#entries / visibleRows))
    local page = math.max(1, math.min(pageCount, tonumber(powerPages[side]) or 1))
    powerPages[side], powerPageCounts[side] = page, pageCount

    local nameWidth = math.max(9, math.min(16, math.floor(w * 0.32)))
    local typeX = nameWidth + 3
    local metricX = typeX + 8
    line(11, "DEVICE" .. string.rep(" ", math.max(1, nameWidth - 6)) ..
        "TYPE     TELEMETRY / BUFFER", colors.white)

    if #entries == 0 then
        line(firstY, "NO POWER PERIPHERALS DETECTED", colors.orange)
    else
        local firstIndex = (page - 1) * visibleRows + 1
        local lastIndex = math.min(#entries, firstIndex + visibleRows - 1)
        for index = firstIndex, lastIndex do
            local item = entries[index]
            local y = firstY + index - firstIndex
            writeAt(m, 2, y, item.name, item.nameColor, nil, nameWidth)
            writeAt(m, typeX, y, item.kind, colors.cyan, nil, 7)
            if item.kind == "MATRIX" then
                local x = metricX
                local parts = {
                    {"+", colors.lime},
                    {" " .. compact(item.matrixInput, " J/t"), colors.lightGray},
                    {"  -", colors.red},
                    {" " .. compact(item.matrixOutput, " J/t"), colors.lightGray},
                    {"  NOW", colors.cyan},
                    {" " .. compact(item.matrixEnergy) .. "/" ..
                        compact(item.matrixCapacity) .. " J", colors.lightGray}
                }
                local etaText = formatEta(item.fillEtaSeconds)
                if etaText then parts[#parts + 1] = {"  ETA " .. etaText, colors.cyan} end
                for _, part in ipairs(parts) do
                    local available = math.max(0, w - 13 - x + 1)
                    writeAt(m, x, y, part[1], part[2], nil, available)
                    x = x + #part[1]
                end
            else
                local rest = item.metric
                if item.metricSign then
                    writeAt(m, metricX, y, item.metricSign, item.metricSignColor or colors.red)
                    writeAt(m, metricX + 2, y, rest, colors.lightGray,
                        nil, math.max(1, w - metricX - 1))
                elseif item.metricNow then
                    writeAt(m, metricX, y, "NOW", colors.cyan)
                    writeAt(m, metricX + 4, y, rest, colors.lightGray,
                        nil, math.max(1, w - metricX - 3))
                else
                    writeAt(m, metricX, y, rest, colors.lightGray, nil, math.max(1, w - metricX))
                end
            end
            if item.buffer ~= "" then
                local bufferX = math.min(w, metricX + #tostring(item.metric or "") + 3)
                writeAt(m, bufferX, y, item.buffer, colors.lightGray, nil,
                    math.max(1, w - bufferX + 1))
            end
            if item.kind == "MATRIX" and type(item.chargePercent) == "number" then
                local pct = math.max(0, math.min(1, item.chargePercent))
                local color = chargeColor(pct)
                local percentText = string.format("%3.0f%%", pct * 100)
                local barX = math.max(metricX, w - 13)
                writeAt(m, barX, y, percentText, color, nil, 4)
                drawBar(m, math.min(w - 7, barX + 5), y, 6, pct, color)
            end
        end
    end

    if pageCount > 1 then
        drawButton(m, side, 2, h - 1, 8, "PREV", "POWER_PREV", colors.gray)
        drawButton(m, side, 11, h - 1, 8, "NEXT", "POWER_NEXT", colors.gray)
    end
    if w >= 40 then
        writeAt(m, math.max(35, w - 12), h - 1,
            "P" .. tostring(page) .. "/" .. tostring(pageCount),
            colors.lightGray, nil, math.max(1, w - math.max(35, w - 12) + 1))
    else
        writeAt(m, math.max(1, w - 12), h - 1,
            "P" .. tostring(page) .. "/" .. tostring(pageCount),
            colors.lightGray, nil, 12)
    end
    writeAt(m, 2, h, "DEVICES " .. tostring(#entries) ..
        "  |  AUTO " .. (auto.enabled and "ON" or "OFF") ..
        "  |  " .. tostring(auto.lastReason or "IDLE"), colors.lightGray, nil, w - 2)
end

local function render(entry,data)
    if entry.role=="graph" then renderGraph(entry)
    elseif entry.role=="sensors" then renderSensors(entry,data)
    elseif entry.role=="reactor" then renderReactor(entry,data)
    elseif entry.role=="power" then renderPower(entry,data)
    else renderMain(entry,data) end
    drawMonitorOverlay(entry, data)
end

local function touchHandler()
    while true do
        local _,side,x,y=os.pullEvent("monitor_touch")
        for _,b in ipairs(buttons[side] or {}) do
            if x>=b.x and x<b.x+b.w and y==b.y then
                local action=b.action
                if action=="UPDATE_CHECK" then
                    print("[SCADA] Checking for updates via " ..
                        tostring(config.updateSource or "jsdelivr") .. "...")
                    local found, message = checkForUpdate()
                    print("[SCADA] " .. tostring(message))
                    if found then logger:warn(message) else logger:info(message) end
                elseif action=="POWER_PREV" then
                    powerPages[side] = math.max(1, (powerPages[side] or 1) - 1)
                elseif action=="POWER_NEXT" then
                    powerPages[side] = math.min(powerPageCounts[side] or 1, (powerPages[side] or 1) + 1)
                elseif action=="LOG_OLDER" then
                    local _, total = readRecentLogs(1, 0)
                    local pageSize = logPageSizes[side] or 1
                    local maxOffset = math.max(0, total - 1)
                    logOffsets[side] = math.min(maxOffset, (logOffsets[side] or 0) + pageSize)
                elseif action=="LOG_NEWER" then
                    local pageSize = logPageSizes[side] or 1
                    logOffsets[side] = math.max(0, (logOffsets[side] or 0) - pageSize)
                elseif action=="CLEAR_LOG" then
                    if not panelLocked and panelRole == "admin"
                        and KeycardAuth.canPerform(panelRole, "CLEAR_LOG") then
                        local cleared, clearError = logger:clear()
                        if cleared then
                            for name in pairs(logOffsets) do logOffsets[name] = 0 end
                            cachedLogKey = nil
                        else
                            logger:error("Log clear failed: " .. tostring(clearError))
                        end
                    else
                        logger:warn("Log clear denied: administrator access required")
                    end
                elseif panelLocked then
                    if action=="CLR" then pinBuffer=""
                    elseif action=="OK" then authenticatePin()
                    elseif tonumber(action) and #pinBuffer<8 and os.clock()>=lockoutUntil then pinBuffer=pinBuffer..action end
                elseif pinChangeMode then
                    if action=="PIN_CANCEL" then
                        pinChangeMode,pinChangeFirst,pinBuffer=false,nil,""
                    elseif action=="PIN_CLR" then
                        pinBuffer=""
                    elseif tonumber(action) and #pinBuffer<8 then
                        pinBuffer=pinBuffer..action
                    elseif action=="PIN_OK" then
                        if #pinBuffer<4 then
                            logger:warn("PIN change rejected: PIN must contain 4-8 digits")
                            pinBuffer=""
                        elseif not pinChangeFirst then
                            pinChangeFirst=pinBuffer
                            pinBuffer=""
                        elseif pinBuffer==pinChangeFirst then
                            local previousPin=config.pin
                            config.pin=sha256(pinBuffer)
                            local file=fs.open("/SCADA/config.lua","w")
                            if file then
                                file.write("return "..textutils.serialize(config))
                                file.close()
                                logger:info("Administrator PIN changed")
                            else
                                config.pin=previousPin
                                logger:error("Cannot save changed administrator PIN")
                            end
                            pinChangeMode,pinChangeFirst,pinBuffer=false,nil,""
                        else
                            logger:warn("PIN change rejected: confirmation does not match")
                            pinChangeFirst,pinBuffer=nil,""
                        end
                    end
                else
                    if action=="LOCK" then
                        lockPanel()
                    elseif action=="POWER_MODE" and panelRole=="admin" then
                        local modes = {AUTO="ECONOMY", ECONOMY="PEAK", PEAK="AUTO"}
                        local nextMode = modes[auto.mode or "AUTO"] or "AUTO"
                        local ok, result = auto:setMode(nextMode)
                        if ok then
                            config.powerMode = nextMode
                            saveRuntimeConfig()
                            logger:info("Power mode set to " .. nextMode .. " from MainSCADA")
                            notifications:send("POWER MODE", "Operator selected " .. nextMode, true)
                        else
                            logger:warn("Power mode change failed: " .. tostring(result))
                        end
                    elseif action=="BURN_STEP" and panelRole=="admin" then
                        local steps = {1, 2, 5, 10, 20, 50}
                        local currentStep = math.max(1, math.floor(tonumber(config.burnStep) or 1))
                        local nextStep = steps[1]
                        for index, value in ipairs(steps) do
                            if value == currentStep then
                                nextStep = steps[index % #steps + 1]
                                break
                            elseif value > currentStep then
                                nextStep = value
                                break
                            end
                        end
                        config.burnStep = nextStep
                        saveRuntimeConfig()
                        logger:info("Manual burn-rate step set to " .. tostring(nextStep) .. " mB/t")
                    elseif action=="CHANGE_PASSWORD" and panelRole=="admin" then
                        pinChangeMode,pinChangeFirst,pinBuffer=true,nil,""
                    elseif action=="CANCEL_SYSTEM" then
                        pendingSystemAction=nil
                    elseif action=="REBOOT" and panelRole=="admin" then
                        pendingSystemAction="reboot"
                    elseif action=="SHUTDOWN" and panelRole=="admin" then
                        pendingSystemAction="shutdown"
                    elseif action=="CONFIRM_SYSTEM" and panelRole=="admin" then
                        local requested=pendingSystemAction
                        pendingSystemAction=nil
                        logger:warn("System "..tostring(requested).." requested from MainSCADA")
                        if requested=="reboot" or requested=="shutdown" then
                            -- Stop the reactor before disabling its safety and telemetry loops.
                            auto:setEnabled(false)
                            reactor:scram("SCADA SYSTEM "..string.upper(requested), true)
                            moreRed:setSignal("emergencyStop", true)
                            moreRed:setSignal("emergencyCoolant", true)
                            if requested=="reboot" then os.reboot()
                            else
                                for _, entry in ipairs(monitors) do
                                    local __, ok = pcall(drawTurnOff, entry)
                                    end
                                os.shutdown()
                            end
                        end
                    elseif not KeycardAuth.canPerform(panelRole,
                        (action:match("^BURN:") and "+" or action)) then
                        logger:warn("Access denied for role " .. tostring(panelRole) ..
                            " on action " .. tostring(action))
                    elseif action=="START" then
                        auto:setEnabled(false)
                        local ok,msg=reactor:start()
                        if ok then
                            moreRed:setSignal("emergencyStop", false)
                            moreRed:setSignal("emergencyCoolant", false)
                        end
                        logResult(ok,msg,"START")
                        if ok then notifications:send("REACTOR", "Started from MainSCADA", true) end
                    elseif action=="STOP" then
                        auto:setEnabled(false)
                        local ok,msg=reactor:stop()
                        if not reactor.emergency then moreRed:setSignal("emergencyStop", false) end
                        logResult(ok,msg,"STOP")
                        if ok then notifications:send("REACTOR", "Stopped from MainSCADA", true) end
                    elseif action:match("^BURN:") then
                        local delta=tonumber(action:match("^BURN:(%-?%d+)$"))
                        if delta then
                            auto:setEnabled(false)
                            local ok,msg=reactor:changeBurnRate(delta)
                            logResult(ok,msg,"BURN RATE "..(delta>0 and "+" or "")..tostring(delta))
                        end
                    elseif action=="RESET" then
                        auto:setEnabled(false)
                        local ok,msg=reactor:resetAlarm()
                        if ok then
                            moreRed:setSignal("emergencyStop", false)
                            moreRed:setSignal("emergencyCoolant", false)
                            moreRed:setSignal("steamBypass", false)
                        end
                        logResult(ok,msg,"ALARM RESET")
                    elseif action=="AUTO" then
                        if auto.enabled then
                            auto:setEnabled(false)
                        elseif latestData and latestData.status == true
                            and reactor.emergency ~= true then
                            auto:setEnabled(true)
                        else
                            logger:warn("AUTO requires a reactor started through SCADA")
                        end
                    end
                end
                break
            end
        end
    end
end

local function updateRedstoneInterlocks(data)
    local powerConfig = config.power or {}
    local emergencyThreshold = tonumber(config.autoEmergencyCoolantWarn) or 0.35
    local coolantThreshold = tonumber(config.autoCoolantWarn)
        or math.max((reactor.config.minCoolant or 0.2) + 0.15, 0.35)
    local steamThreshold = tonumber(config.autoHighSteamPercent) or 0.85

    local reserveLow = type(latestEnergy) == "table"
        and type(latestEnergy.reserveCoolantMinimumPercent) == "number"
        and latestEnergy.reserveCoolantMinimumPercent <= emergencyThreshold
    local reactorCoolantLow = type(data) == "table"
        and type(data.coolantPercent) == "number"
        and data.coolantPercent <= coolantThreshold
    local emergency = reactor.emergency == true

    local steamHigh = false
    for _, device in ipairs((latestEnergy and latestEnergy.devices) or {}) do
        if device.kind == "mekanism_turbine"
            and type(device.steamPercent) == "number"
            and device.steamPercent >= steamThreshold then
            steamHigh = true
            break
        end
    end

    moreRed:setSignal("emergencyStop", emergency)
    moreRed:setSignal("emergencyCoolant", emergency or reserveLow or reactorCoolantLow)
    moreRed:setSignal("steamBypass", steamHigh)
end

local function safetyLoop()
    local lastNotifiedAlarm
    local lastNotifiedHealthy = true
    while true do
        local data, err = reactor:getData()
        pollCount = pollCount + 1
        pollBeat = not pollBeat

        if not data then
            pollHealthy = false
            pollReason = tostring(err or "NO TELEMETRY")
            latestData = nil
            desiredRunning = false
            safetyHealthy = false
            auto:setEnabled(false)
            reactor:scram(pollReason, true)
            moreRed:setSignal("emergencyStop", true)
            moreRed:setSignal("emergencyCoolant", true)
        else
            latestData = data
            lastTelemetry = os.clock()
            local telemetryErrors = type(data.telemetryErrors) == "table"
                and data.telemetryErrors or {}
            pollHealthy = next(telemetryErrors) == nil

            local failedNames = {}
            for key in pairs(telemetryErrors) do failedNames[#failedNames + 1] = tostring(key) end
            table.sort(failedNames)
            if #failedNames > 0 then
                pollReason = "NO RESPONSE: " .. table.concat(failedNames, ", ")
            else
                pollReason = "OK"
            end

            local ok, reason = safety:precheck(data)
            if not ok then
                pollReason = reason
                safetyHealthy = false
                desiredRunning = false
                auto:setEnabled(false)
                reactor:scram(reason, true)
            else
                safetyHealthy = true
            end

            updateRedstoneInterlocks(data)
        end

        local alarmMessage = (not pollHealthy or reactor.emergency) and
            tostring(reactor.alarm or pollReason or "SAFETY INTERLOCK") or nil
        if alarmMessage and alarmMessage ~= lastNotifiedAlarm then
            notifications:send("ALARM", alarmMessage, true)
            lastNotifiedAlarm = alarmMessage
            lastNotifiedHealthy = false
        elseif not alarmMessage and not lastNotifiedHealthy then
            notifications:send("RECOVERY", "Reactor telemetry and safety checks recovered", true)
            lastNotifiedAlarm = nil
            lastNotifiedHealthy = true
        end

        sleep(config.safetyInterval or 0.2)
    end
end

local function infoLoop()
    while true do
        if reactor:isConnected() then
            local info, errors = reactor:getInfoData()
            latestInfo = info or {}
            infoErrors = errors or {}
        else
            latestInfo = {}
            infoErrors = {"REACTOR ADAPTER DISCONNECTED"}
        end
        sleep(math.max(1, tonumber(config.infoInterval) or 5))
    end
end

local function powerLoop()
    local lastError
    local lastTelemetryFailure
    while true do
        local ok, result = pcall(mekPower.poll, mekPower)
        if ok and type(result) == "table" then
            latestEnergy = result
            lastError = nil
            local failures = {}
            for _, issue in ipairs(result.telemetryErrors or {}) do
                failures[#failures + 1] = tostring(issue.device) .. "." ..
                    tostring(issue.field) .. " (" .. tostring(issue.method) .. ")"
            end
            table.sort(failures)
            local failureMessage = #failures > 0 and table.concat(failures, "; ") or nil
            if failureMessage and failureMessage ~= lastTelemetryFailure then
                logger:warn("Mekanism telemetry failure: " .. failureMessage)
            elseif not failureMessage and lastTelemetryFailure then
                logger:info("Mekanism telemetry recovered")
            end
            lastTelemetryFailure = failureMessage
        elseif not ok then
            local message = tostring(result)
            if message ~= lastError then
                logger:warn("Mekanism telemetry unavailable: " .. message)
                lastError = message
            end
        end
        local powerConfig = config.power or {}
        if powerConfig.autoSteamRelief == true then
            local steamHigh = false
            local steamThreshold = tonumber(config.autoHighSteamPercent) or 0.85
            for _, device in ipairs(latestEnergy.devices or {}) do
                if device.kind == "mekanism_turbine"
                    and type(device.steamPercent) == "number"
                    and device.steamPercent >= steamThreshold then
                    steamHigh = true
                    break
                end
            end

            local ok, applied, reason = pcall(
                mekPower.setTurbineSteamRelief, mekPower, steamHigh)
            if not ok then
                if lastError ~= tostring(applied) then
                    logger:warn("Mekanism turbine steam relief failed: " .. tostring(applied))
                    lastError = tostring(applied)
                end
            elseif not applied then
                if lastError ~= tostring(reason) then
                    logger:warn("Mekanism turbine steam relief: " .. tostring(reason))
                    lastError = tostring(reason)
                end
            else
                lastError = nil
            end
        elseif mekPower.steamReliefActive then
            local ok, applied, reason = pcall(
                mekPower.setTurbineSteamRelief, mekPower, false)
            if not ok or not applied then
                logger:warn("Cannot restore original Mekanism turbine mode: " ..
                    tostring(ok and reason or applied))
            end
            lastError = nil
        end
        local notificationConfig = config.notifications or {}
        local etaThreshold = math.max(30, tonumber(notificationConfig.etaWarningSeconds) or 300)
        for _, estimate in ipairs(latestEnergy.bufferEstimates or {}) do
            if type(estimate.etaSeconds) == "number" and estimate.etaSeconds <= etaThreshold then
                notifications:send("BUFFER ETA " .. tostring(estimate.device) .. " " .. tostring(estimate.kind),
                    tostring(estimate.device) .. " " .. tostring(estimate.kind) ..
                    " may fill in " .. tostring(math.ceil(estimate.etaSeconds)) .. " seconds", false)
            end
        end
        sleep(math.max(0.5, tonumber(powerConfig.sampleInterval) or 1))
    end
end

local function handleRemoteCommand(command, args, sender)
    if command == "status" then
        return true, {
            reactor = latestData and (latestData.status and "RUNNING" or "STANDBY") or "NO TELEMETRY",
            emergency = reactor.emergency == true,
            burnRate = latestData and latestData.actualBurnRate or nil,
            auto = auto.enabled,
            powerMode = auto.mode,
            reason = auto.lastReason,
            matrixCharge = latestEnergy and latestEnergy.mek and
                latestEnergy.mek.matrices and latestEnergy.mek.matrices[1]
                    and latestEnergy.mek.matrices[1].chargePercent or nil
        }
    elseif command == "mode" then
        local mode = string.upper(tostring(args.mode or ""))
        local ok, result = auto:setMode(mode)
        if not ok then return false, result end
        config.powerMode = mode
        saveRuntimeConfig()
        notifications:send("POWER MODE", "Remote computer " .. tostring(sender) .. " selected " .. mode, true)
        return true, "POWER MODE " .. mode
    elseif command == "auto" then
        local enabled = args.enabled == true
        if enabled and (not latestData or latestData.status ~= true or reactor.emergency) then
            return false, "AUTO REQUIRES A RUNNING REACTOR"
        end
        auto:setEnabled(enabled)
        return true, enabled and "AUTO ENABLED" or "AUTO DISABLED"
    elseif command == "start" then
        if not safetyHealthy or not latestData or reactor.emergency then
            return false, "SAFETY CHECKS ARE NOT CLEAR"
        end
        auto:setEnabled(false)
        local ok, result = reactor:start()
        if ok then
            moreRed:setSignal("emergencyStop", false)
            moreRed:setSignal("emergencyCoolant", false)
            notifications:send("REACTOR", "Remote START command accepted", true)
        end
        return ok, result
    elseif command == "stop" then
        auto:setEnabled(false)
        local ok, result = reactor:stop()
        if ok then notifications:send("REACTOR", "Remote STOP command accepted", true) end
        return ok, result
    elseif command == "scram" then
        auto:setEnabled(false)
        local ok, result = reactor:scram("REMOTE SCRAM FROM COMPUTER " .. tostring(sender), true)
        notifications:send("SCRAM", "Remote emergency stop from computer " .. tostring(sender), true)
        return ok ~= false, result or "SCRAM REQUESTED"
    elseif command == "burn" then
        local delta = tonumber(args.delta)
        if not delta or delta == 0 or math.abs(delta) > 100000 then
            return false, "BURN COMMAND REQUIRES A NONZERO DELTA"
        end
        auto:setEnabled(false)
        local ok, result = reactor:changeBurnRate(delta)
        return ok, result
    end
    return false, "UNKNOWN COMMAND"
end

local function remoteLoop()
    remote:run(handleRemoteCommand)
end

local function autoLoop()
    while true do
        if latestData and auto.enabled then
            local ok,err=auto:step(latestData, latestEnergy)
            if not ok and err~="AUTO DISABLED" then logger:warn("AUTO: "..tostring(err)) end
        end
        sleep(config.autoInterval or 1)
    end
end

for _, entry in ipairs(monitors) do
    local ok, err = pcall(drawLoading, entry)
    if not ok then logger:warn("Loading screen failed [" .. entry.name .. "]: " .. tostring(err)) end
end

local function displayLoop()
    while true do
        if not systemLoaded then
            for _, entry in ipairs(monitors) do
                local ok, err = pcall(drawStartupReport, entry)
                if not ok then logger:error("Startup report failed [" .. entry.name .. "]: " .. tostring(err)) end
            end
        else
            if latestData and os.clock()-lastTelemetry>(config.telemetryTimeout or 1) then
                latestData=nil;pollHealthy=false;pollReason="TELEMETRY TIMEOUT";safetyHealthy=false
                desiredRunning=false
                auto:setEnabled(false)
                reactor:scram(pollReason, true)
                moreRed:setSignal("emergencyStop", true)
                moreRed:setSignal("emergencyCoolant", true)
            end
            appendHistory(latestData, latestEnergy)
            alarmActive=alarm:isPlaying()
            for _,entry in ipairs(monitors) do
                local ok,err=pcall(render,entry,latestData)
                if not ok then logger:error("Monitor render failed ["..entry.name.."]: "..tostring(err)) end
            end
        end
        sleep(config.uiRefreshRate or 0.25)
    end
end

runStartupChecks()
logger:info("SCADA startup checks finished with "..#startupResults.." result(s)")
systemLoaded = true
notifications:send("STARTUP", "SCADA started. Remote control " ..
    (config.remote and config.remote.enabled == true and "enabled" or "disabled"), true)
parallel.waitForAll(safetyLoop,infoLoop,powerLoop,autoLoop,displayLoop,
touchHandler,cardHandler,remoteLoop,function() alarm:run() end)