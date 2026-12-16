local MekanismPowerManager = {}
MekanismPowerManager.__index = MekanismPowerManager

local function finite(value)
    return type(value) == "number"
        and value == value
        and value ~= math.huge
        and value ~= -math.huge
end

local function call(device, method)
    if not device then return false, nil end
    local ok, value = pcall(function()
        local fn = device[method]
        if type(fn) ~= "function" then return nil end
        return fn()
    end)
    if not ok then return false, tostring(value) end
    return value ~= nil, value
end

local function readNumber(device, method)
    local ok, value = call(device, method)
    if ok and finite(value) then return value end
    return nil
end

local function hasMethod(device, method)
    local ok, value = pcall(function()
        return type(device[method]) == "function"
    end)
    return ok and value == true
end

local function readStackAmount(device, method)
    local ok, stack = call(device, method)
    if not ok then return nil end
    if finite(stack) then return stack end
    if type(stack) ~= "table" then return nil end
    local amount = tonumber(stack.amount or stack.count or stack.stored)
    if finite(amount) then return amount end
    return nil
end

local function percent(value)
    if not finite(value) then return nil end
    if value > 1 then value = value / 100 end
    return math.max(0, math.min(1, value))
end

local function mapValue(map, key)
    if type(map) ~= "table" then return nil end
    local value = map[key]
    if value ~= nil then return value end
    for _, item in ipairs(map) do
        if item == key then return true end
    end
    return nil
end

local function addTelemetryError(snapshot, record, field, method)
    record.telemetryErrors = record.telemetryErrors or {}
    local message = tostring(method) .. ": no valid response"
    record.telemetryErrors[field] = message
    snapshot.telemetryErrors[#snapshot.telemetryErrors + 1] = {
        device = record.name,
        field = field,
        method = method,
        message = message
    }
end

local function sortedNames()
    local names = {}
    local ok, found = pcall(peripheral.getNames)
    if not ok or type(found) ~= "table" then return names end
    for _, name in ipairs(found) do names[#names + 1] = name end
    table.sort(names)
    return names
end

function MekanismPowerManager:new(config, logger)
    config = type(config) == "table" and config or {}
    config.power = type(config.power) == "table" and config.power or {}
    config.power.emergencyTanks = type(config.power.emergencyTanks) == "table"
        and config.power.emergencyTanks or {}
    config.power.controlledTurbines = type(config.power.controlledTurbines) == "table"
        and config.power.controlledTurbines or {}

    return setmetatable({
        config = config,
        logger = logger,
        turbineBaseModes = {},
        turbineLastModes = {},
        turbineDevices = {},
        bufferHistory = {},
        steamReliefActive = false,
        snapshot = {
            updatedAt = 0,
            devices = {},
            telemetryErrors = {},
            mek = {
                production = 0, generatorProduction = 0, consumption = 0,
                generatorCount = 0, turbineCount = 0, consumerCount = 0,
                consumerValidCount = 0, consumerErrorCount = 0,
                turbineProduction = 0, steamProduction = 0, steamProductionCount = 0,
                turbineSteamDemand = 0, turbineSteamDemandCount = 0,
                turbineSteamBufferPercent = nil, powerTelemetryValid = false,
                steamTelemetryValid = false,
                matrixInput = 0, matrixOutput = 0, matrixTransferCap = 0, matrixCount = 0,
                matrices = {}, boilers = {}, boilerCount = 0, storage = {}
            },
            tanks = {},
            reserveCoolantPercent = nil,
            reserveCoolantCount = 0
        }
    }, self)
end

function MekanismPowerManager:poll()
    local snapshot = {
        updatedAt = os.clock and os.clock() or 0,
        devices = {},
        telemetryErrors = {},
        mek = {
            production = 0, generatorProduction = 0, consumption = 0,
            generatorCount = 0, turbineCount = 0, consumerCount = 0,
            consumerValidCount = 0, consumerErrorCount = 0,
                turbineProduction = 0, steamProduction = 0, steamProductionCount = 0,
                turbineSteamDemand = 0, turbineSteamDemandCount = 0,
                turbineSteamBufferPercent = nil, powerTelemetryValid = false,
                steamTelemetryValid = false,
            matrixInput = 0, matrixOutput = 0, matrixTransferCap = 0, matrixCount = 0,
            matrices = {}, boilers = {}, boilerCount = 0, storage = {}
        },
        tanks = {},
        reserveCoolantPercent = nil,
        reserveCoolantCount = 0
    }

    local reserveTotal, reserveCapacity = 0, 0
    local reserveMinimum

    for _, name in ipairs(sortedNames()) do
        local typeOk, peripheralType = pcall(peripheral.getType, name)
        local wrapOk, device = pcall(peripheral.wrap, name)
        if typeOk and wrapOk and type(device) == "table" then
            local record = {name = name, peripheralType = peripheralType or "unknown"}
            local kind
            local lowerName = string.lower(name)
            local lowerType = string.lower(tostring(peripheralType or ""))
            local isInductionPort = lowerName:find("inductionport", 1, true) ~= nil
                or lowerType:find("induction_port", 1, true) ~= nil
            local isTurbineValve = lowerName:find("turbinevalve", 1, true) ~= nil
                or lowerType:find("turbine_valve", 1, true) ~= nil
            local isReactorAdapter = lowerName:find("fissionreactorlogicadapter", 1, true) ~= nil
                or lowerType:find("fission_reactor_logic_adapter", 1, true) ~= nil
            local isBoilerValve = not isReactorAdapter and (
                lowerName:find("boilervalve", 1, true) ~= nil
                or lowerType:find("boiler_valve", 1, true) ~= nil
            )
            local isMekanismPeripheral = lowerType:match("^mekanism:") ~= nil
                or lowerType:match("^mekanismgenerators:") ~= nil

            -- Multiblock telemetry is exposed through functional ports and valves.
            local production = readNumber(device, "getProductionRate")
            local maxOutput = readNumber(device, "getMaxOutput") or readNumber(device, "getMaxProduction")
            local steamPercent = percent(readNumber(device, "getSteamFilledPercentage"))
            local steamAmount = readStackAmount(device, "getSteam")
            local steamCapacity = readNumber(device, "getSteamCapacity")
            if steamAmount == nil and steamCapacity and steamPercent then
                steamAmount = steamCapacity * steamPercent
            end
            local steamInput = readNumber(device, "getLastSteamInputRate")
            local flowRate = readNumber(device, "getFlowRate")
            -- Advanced Peripherals and native Mekanism expose the same turbine methods
            -- under different peripheral namespaces. Identify turbines by their API
            -- signature, not namespace alone (which also excludes valid wrappers).
            local isTurbine = not isBoilerValve and (
                isTurbineValve
                or lowerType:find("mekanism_turbine", 1, true) ~= nil
                or (steamPercent ~= nil and steamInput ~= nil
                    and hasMethod(device, "getDumpingMode"))
                or (steamPercent ~= nil and flowRate ~= nil
                    and hasMethod(device, "getMaxFlowRate")
                    and hasMethod(device, "getProductionRate"))
            )

            if isInductionPort then
                record.isInductionPort = true
                local modeOk, mode = call(device, "getMode")
                record.portMode = modeOk and mode or nil
                if not modeOk then
                    addTelemetryError(snapshot, record, "portMode", "getMode")
                end
            end

            if isTurbine then
                record.kind = "mekanism_turbine"
                record.production = production
                record.maxProduction = maxOutput
                record.steamPercent = steamPercent
                record.steamAmount = steamAmount
                record.steamCapacity = steamCapacity
                record.energy = readNumber(device, "getEnergy")
                record.energyCapacity = readNumber(device, "getEnergyCapacity")
                    or readNumber(device, "getMaxEnergy")
                record.energyPercent = percent(readNumber(device, "getEnergyFilledPercentage"))
                if record.energyPercent == nil and record.energy ~= nil
                    and record.energyCapacity and record.energyCapacity > 0 then
                    record.energyPercent = record.energy / record.energyCapacity
                end
                record.steamInputRate = steamInput
                record.flowRate = flowRate
                local turbineSteamRate = finite(steamInput) and steamInput or flowRate
                if finite(turbineSteamRate) then
                    snapshot.mek.turbineSteamDemand = snapshot.mek.turbineSteamDemand + math.max(0, turbineSteamRate)
                    snapshot.mek.turbineSteamDemandCount = snapshot.mek.turbineSteamDemandCount + 1
                end
                record.maxFlowRate = readNumber(device, "getMaxFlowRate")
                local modeOk, mode = call(device, "getDumpingMode")
                record.dumpingMode = modeOk and tostring(mode) or nil
                if steamPercent == nil then
                    addTelemetryError(snapshot, record, "steamPercent", "getSteamFilledPercentage")
                end
                if production == nil then
                    addTelemetryError(snapshot, record, "production", "getProductionRate")
                end
                if not modeOk then
                    addTelemetryError(snapshot, record, "dumpingMode", "getDumpingMode")
                end
                snapshot.mek.turbineCount = snapshot.mek.turbineCount + 1
                if production ~= nil then
                    snapshot.mek.turbineProduction = snapshot.mek.turbineProduction + math.max(0, production)
                    snapshot.mek.production = snapshot.mek.production + math.max(0, production)
                end
                kind = record.kind
            elseif (isMekanismPeripheral and lowerType:find("generator", 1, true) ~= nil)
                or (production ~= nil and hasMethod(device, "getMaxProduction")
                    and (hasMethod(device, "getFuel") or hasMethod(device, "getFuelFilledPercentage"))) then
                record.kind = "mekanism_generator"
                record.production = production
                record.maxProduction = maxOutput
                snapshot.mek.generatorCount = snapshot.mek.generatorCount + 1
                if production ~= nil then
                    snapshot.mek.generatorProduction = snapshot.mek.generatorProduction + math.max(0, production)
                    snapshot.mek.production = snapshot.mek.production + math.max(0, production)
                else
                    addTelemetryError(snapshot, record, "production", "getProductionRate")
                end
                kind = record.kind
            end

            -- Mekanism machines expose last-tick energy consumption as J/t.
            local hasUsageApi = hasMethod(device, "getEnergyUsage")
            local usage = readNumber(device, "getEnergyUsage")
            if hasUsageApi and production == nil then
                record.energyUsage = usage
                record.kind = record.kind or "mekanism_consumer"
                kind = kind or record.kind
                snapshot.mek.consumerCount = snapshot.mek.consumerCount + 1
                if usage ~= nil then
                    snapshot.mek.consumption = snapshot.mek.consumption + math.max(0, usage)
                    snapshot.mek.consumerValidCount = snapshot.mek.consumerValidCount + 1
                else
                    snapshot.mek.consumerErrorCount = snapshot.mek.consumerErrorCount + 1
                    addTelemetryError(snapshot, record, "energyUsage", "getEnergyUsage")
                end
            end

            -- Induction Matrix telemetry is separate from generator output totals.
            local matrixInput = readNumber(device, "getLastInput")
            local matrixOutput = readNumber(device, "getLastOutput")
            local transferCap = readNumber(device, "getTransferCap")
            if matrixInput ~= nil or matrixOutput ~= nil or transferCap ~= nil then
                record.kind = "induction_matrix"
                record.isInductionPort = true
                record.lastInput, record.lastOutput, record.transferCap =
                    matrixInput, matrixOutput, transferCap
                record.energy = readNumber(device, "getEnergy")
                record.capacity = readNumber(device, "getMaxEnergy")
                record.chargePercent = percent(readNumber(device, "getEnergyFilledPercentage"))
                if record.chargePercent == nil and record.energy ~= nil
                    and record.capacity and record.capacity > 0 then
                    record.chargePercent = record.energy / record.capacity
                end
                snapshot.mek.matrices[#snapshot.mek.matrices + 1] = record
                snapshot.mek.matrixInput = snapshot.mek.matrixInput + math.max(0, matrixInput or 0)
                snapshot.mek.matrixOutput = snapshot.mek.matrixOutput + math.max(0, matrixOutput or 0)
                snapshot.mek.matrixTransferCap = snapshot.mek.matrixTransferCap + math.max(0, transferCap or 0)
                snapshot.mek.matrixCount = snapshot.mek.matrixCount + 1
                if matrixInput == nil then addTelemetryError(snapshot, record, "lastInput", "getLastInput") end
                if matrixOutput == nil then addTelemetryError(snapshot, record, "lastOutput", "getLastOutput") end
                if transferCap == nil then addTelemetryError(snapshot, record, "transferCap", "getTransferCap") end
                kind = "induction_matrix"
            end

            -- Boiler Valve exposes formed Thermoelectric Boiler telemetry.
            local boilRate = readNumber(device, "getBoilRate")
            local boilCapacity = readNumber(device, "getBoilCapacity")
            -- A reactor adapter can expose coolant percentage methods too.
            -- Boiler classification requires a Boiler Valve identity or its core
            -- boil-rate + boil-capacity API; coolant methods alone are not enough.
            local isBoiler = not isReactorAdapter and (
                isBoilerValve
                or (hasMethod(device, "getBoilRate")
                    and hasMethod(device, "getBoilCapacity"))
            )
            if isBoiler then
                record.kind = "mekanism_boiler"
                record.boilRate = boilRate
                record.boilCapacity = boilCapacity
                record.temperature = readNumber(device, "getTemperature")
                record.waterPercent = percent(readNumber(device, "getWaterFilledPercentage"))
                record.heatedCoolantPercent = percent(readNumber(device, "getHeatedCoolantFilledPercentage"))
                record.cooledCoolantPercent = percent(readNumber(device, "getCooledCoolantFilledPercentage"))
                record.steamPercent = percent(readNumber(device, "getSteamFilledPercentage"))
                record.maxBoilRate = readNumber(device, "getMaxBoilRate")
                record.superheaters = readNumber(device, "getSuperheaters")
                snapshot.mek.boilers[#snapshot.mek.boilers + 1] = record
                snapshot.mek.boilerCount = snapshot.mek.boilerCount + 1
                if finite(boilRate) then
                    snapshot.mek.steamProduction = snapshot.mek.steamProduction + math.max(0, boilRate)
                    snapshot.mek.steamProductionCount = snapshot.mek.steamProductionCount + 1
                end
                if boilRate == nil then addTelemetryError(snapshot, record, "boilRate", "getBoilRate") end
                if boilCapacity == nil then addTelemetryError(snapshot, record, "boilCapacity", "getBoilCapacity") end
                if record.temperature == nil then addTelemetryError(snapshot, record, "temperature", "getTemperature") end
                if record.waterPercent == nil then addTelemetryError(snapshot, record, "waterPercent", "getWaterFilledPercentage") end
                kind = record.kind
            end

            -- Mekanism energy storage blocks and Universal Cables expose energy buffers.
            local storedEnergy = readNumber(device, "getEnergy")
            local maxEnergy = readNumber(device, "getMaxEnergy")
            local storedPercent = percent(readNumber(device, "getEnergyFilledPercentage"))
            local cableBuffer = readNumber(device, "getBuffer")
            local cableCapacity = cableBuffer ~= nil and readNumber(device, "getCapacity") or nil
            local cablePercent = cableBuffer ~= nil and
                (percent(readNumber(device, "getFilledPercentage")) or
                    (cableCapacity and cableCapacity > 0 and cableBuffer / cableCapacity or nil)) or nil

            if record.kind ~= "mekanism_turbine" and record.kind ~= "induction_matrix"
                and (storedEnergy ~= nil or storedPercent ~= nil
                    or (cableBuffer ~= nil and cableCapacity ~= nil)) then
                record.kind = record.kind or "mekanism_energy_storage"
                record.energy = storedEnergy or cableBuffer
                record.capacity = maxEnergy or cableCapacity
                record.chargePercent = storedPercent or percent(cablePercent)
                snapshot.mek.storage[#snapshot.mek.storage + 1] = record
                kind = kind or record.kind
            end

            -- Detect fluid/chemical tanks from their stored stack or explicit fluid methods.
            -- Universal Cables have getFilledPercentage/getCapacity too, but a numeric
            -- getBuffer means energy and must never be treated as an emergency coolant tank.
            local tankStoredOk, tankStored = call(device, "getFluid")
            if not tankStoredOk then
                tankStoredOk, tankStored = call(device, "getStored")
            end
            if not tankStoredOk then
                local bufferOk, buffer = call(device, "getBuffer")
                if bufferOk and type(buffer) == "table" then
                    tankStoredOk, tankStored = true, buffer
                end
            end

            local tankPercent = percent(readNumber(device, "getFluidFilledPercentage"))
            local tankCapacity = readNumber(device, "getFluidCapacity")
            local hasFluidAPI = hasMethod(device, "getFluid")
                or hasMethod(device, "getFluidFilledPercentage")
                or hasMethod(device, "getFluidCapacity")
            if tankPercent == nil and hasFluidAPI then
                tankPercent = percent(readNumber(device, "getFilledPercentage"))
            end
            if tankCapacity == nil and hasFluidAPI then
                tankCapacity = readNumber(device, "getCapacity")
            end

            local storedStack = tankStoredOk and type(tankStored) == "table"
            local genericTank = storedStack
                and hasMethod(device, "getFilledPercentage")
                and hasMethod(device, "getCapacity")
            if genericTank then
                tankPercent = tankPercent or percent(readNumber(device, "getFilledPercentage"))
                tankCapacity = tankCapacity or readNumber(device, "getCapacity")
            end

            local explicitlySelectedReserve = mapValue(self.config.power.emergencyTanks, name) == true
            if (isMekanismPeripheral or explicitlySelectedReserve)
                and (hasFluidAPI or genericTank)
                and (tankPercent ~= nil or tankCapacity ~= nil or tankStoredOk) then
                local tank = {
                    name = name,
                    peripheralType = peripheralType or "unknown",
                    filledPercent = tankPercent,
                    capacity = tankCapacity,
                    stored = tankStoredOk and tankStored or nil,
                    emergency = mapValue(self.config.power.emergencyTanks, name) == true
                }
                snapshot.tanks[#snapshot.tanks + 1] = tank
                record.kind = "fluid_tank"
                record.filledPercent, record.capacity = tankPercent, tankCapacity
                kind = kind or "fluid_tank"

                if tank.emergency and tankPercent == nil then
                    addTelemetryError(snapshot, record, "filledPercent",
                        hasFluidAPI and "getFluidFilledPercentage" or "getFilledPercentage")
                end
                if tank.emergency and tankPercent ~= nil then
                    reserveTotal = reserveTotal + tankPercent
                    reserveCapacity = reserveCapacity + 1
                    reserveMinimum = reserveMinimum and math.min(reserveMinimum, tankPercent) or tankPercent
                    snapshot.reserveCoolantCount = snapshot.reserveCoolantCount + 1
                end
            end

            record.kind = record.kind or kind or "peripheral"
            -- Keep the power inventory scoped to Mekanism devices and recognized
            -- Advanced Peripherals turbine wrappers. Unrelated mod peripherals may
            -- expose similarly named methods but must not pollute the power monitor.
            if isMekanismPeripheral or isTurbine or isInductionPort or isBoilerValve
                or explicitlySelectedReserve then
                snapshot.devices[#snapshot.devices + 1] = record
            end
        end
    end

    -- Estimate time to full from the observed fill-rate trend. A single sample
    -- never produces an ETA; two or more increasing samples are required.
    local now = snapshot.updatedAt
    snapshot.bufferEstimates = {}
    local function estimateBuffer(device, key, percentValue, amount, capacity)
        if not finite(percentValue) then return nil end
        percentValue = math.max(0, math.min(1, percentValue))
        local historyKey = tostring(device.name) .. ":" .. key
        local previous = self.bufferHistory[historyKey]
        local eta, rate
        if previous and finite(previous.percent) and finite(previous.time) then
            local elapsed = now - previous.time
            if elapsed > 0.05 and elapsed <= 120 then
                rate = (percentValue - previous.percent) / elapsed
                local oldRate = previous.rate
                if oldRate then rate = oldRate * 0.65 + rate * 0.35 end
                if percentValue >= 0.999 then
                    eta = 0
                elseif rate > 0.00001 then
                    eta = (1 - percentValue) / rate
                end
            end
        end
        self.bufferHistory[historyKey] = {
            percent = percentValue, time = now, rate = rate
        }
        if eta and eta >= 0 and eta < 864000 then
            local estimate = {
                device = device.name, kind = key, percent = percentValue,
                etaSeconds = eta, fillRatePerSecond = rate,
                amount = amount, capacity = capacity
            }
            snapshot.bufferEstimates[#snapshot.bufferEstimates + 1] = estimate
            return eta
        end
        return nil
    end

    for _, device in ipairs(snapshot.devices) do
        local estimates = {}
        local function addEstimate(kind, percentValue, amount, capacity)
            local eta = estimateBuffer(device, kind, percentValue, amount, capacity)
            if finite(eta) then
                estimates[#estimates + 1] = {kind=kind, eta=eta}
            end
        end
        if device.kind == "mekanism_turbine" then
            -- Turbine steam is a working buffer, not a user-facing storage
            -- target. Do not display misleading FULL IN STEAM predictions.
            addEstimate("energy", device.energyPercent, device.energy, device.energyCapacity)
        elseif device.kind == "induction_matrix" then
            addEstimate("matrix", device.chargePercent, device.energy, device.capacity)
        elseif device.kind == "mekanism_energy_storage" then
            addEstimate("energy", device.chargePercent, device.energy, device.capacity)
        elseif device.kind == "mekanism_boiler" then
            addEstimate("steam", device.steamPercent)
            addEstimate("heated_coolant", device.heatedCoolantPercent)
            addEstimate("water", device.waterPercent)
        elseif device.kind == "fluid_tank" then
            addEstimate("fluid", device.filledPercent, device.stored, device.capacity)
        end
        local shortest, shortestKind
        for _, estimate in ipairs(estimates) do
            if not shortest or estimate.eta < shortest then
                shortest, shortestKind = estimate.eta, estimate.kind
            end
        end
        device.fillEtaSeconds, device.fillEtaKind = shortest, shortestKind
    end

    local turbineBufferTotal, turbineBufferWeight = 0, 0
    for _, device in ipairs(snapshot.devices) do
        if device.kind == "mekanism_turbine" and finite(device.steamPercent) then
            local weight = finite(device.steamCapacity) and device.steamCapacity > 0
                and device.steamCapacity or 1
            turbineBufferTotal = turbineBufferTotal + device.steamPercent * weight
            turbineBufferWeight = turbineBufferWeight + weight
        end
    end
    if turbineBufferWeight > 0 then
        snapshot.mek.turbineSteamBufferPercent = turbineBufferTotal / turbineBufferWeight
    end
    snapshot.mek.steamTelemetryValid = snapshot.mek.steamProductionCount > 0
        and snapshot.mek.turbineSteamDemandCount > 0
    snapshot.mek.powerTelemetryValid = (snapshot.mek.generatorCount + snapshot.mek.turbineCount) > 0
        and (snapshot.mek.consumerValidCount > 0 or snapshot.mek.matrixCount > 0)

    if reserveCapacity > 0 then
        snapshot.reserveCoolantPercent = reserveTotal / reserveCapacity
        snapshot.reserveCoolantMinimumPercent = reserveMinimum
    end

    if self.logger then
        local old = self.snapshot
        if old and old.devices and #old.devices ~= #snapshot.devices then
            self.logger:info("Mekanism inventory changed: " .. tostring(#snapshot.devices) .. " peripheral(s)")
        end
    end

    self.snapshot = snapshot
    return snapshot
end

function MekanismPowerManager:setTurbineSteamRelief(active)
    active = active == true

    local selected, found = {}, 0
    if active then
        for _, record in ipairs(self.snapshot.devices or {}) do
            if record.kind == "mekanism_turbine"
                and mapValue(self.config.power.controlledTurbines, record.name) == true then
                selected[record.name] = true
                found = found + 1
            end
        end
    end

    local changed, errors = 0, {}

    local function setMode(name, device, target)
        if self.turbineLastModes[name] == target then return true end
        if not hasMethod(device, "setDumpingMode") then
            errors[#errors + 1] = name .. ": setDumpingMode is not exposed"
            return false
        end

        local ok, result = pcall(function()
            return device.setDumpingMode(target)
        end)
        if not ok or result == false then
            errors[#errors + 1] = name .. ": " .. tostring(ok and "setDumpingMode rejected the mode" or result)
            return false
        end

        self.turbineLastModes[name] = target
        changed = changed + 1
        return true
    end

    local function restore(name, device)
        local baseMode = self.turbineBaseModes[name]
        if baseMode == nil then
            self.turbineDevices[name] = nil
            self.turbineLastModes[name] = nil
            return true
        end
        if type(device) ~= "table" then
            errors[#errors + 1] = name .. ": peripheral unavailable while restoring mode"
            return false
        end

        if self.turbineLastModes[name] ~= baseMode then
            if not setMode(name, device, baseMode) then return false end
        end

        self.turbineBaseModes[name] = nil
        self.turbineLastModes[name] = nil
        self.turbineDevices[name] = nil
        return true
    end

    if active then
        for name in pairs(selected) do
            local ok, device = pcall(peripheral.wrap, name)
            if not ok or type(device) ~= "table" then
                errors[#errors + 1] = name .. ": peripheral unavailable"
            else
                self.turbineDevices[name] = device

                if self.turbineBaseModes[name] == nil then
                    local modeOk, current = call(device, "getDumpingMode")
                    if not modeOk or type(current) ~= "string" then
                        errors[#errors + 1] = name .. ": cannot read the original dumping mode; control skipped"
                    else
                        self.turbineBaseModes[name] = current
                    end
                end

                if self.turbineBaseModes[name] ~= nil then
                    setMode(name, device, "DUMPING_EXCESS")
                end
            end
        end
    end

    -- Restore turbines that were deselected or when steam relief is switched off.
    -- The tracked list is independent from the current configuration so changing
    -- selections cannot leave a turbine stuck in DUMPING_EXCESS.
    for name, device in pairs(self.turbineDevices) do
        if not selected[name] then
            restore(name, device)
        end
    end

    local stillOverridden = false
    for _, mode in pairs(self.turbineLastModes) do
        if mode == "DUMPING_EXCESS" then
            stillOverridden = true
            break
        end
    end
    self.steamReliefActive = stillOverridden

    if active and found == 0 then
        return false, "NO MEKANISM TURBINES SELECTED FOR STEAM RELIEF"
    end
    if #errors > 0 then
        return false, table.concat(errors, " | ")
    end
    if not active and not stillOverridden then
        return true, "ORIGINAL MEKANISM TURBINE MODES RESTORED"
    end

    return true, (active and "DUMPING_EXCESS" or "ORIGINAL MODE RESTORED") ..
        " (" .. tostring(found) .. " Mekanism turbine(s))"
end

function MekanismPowerManager:getSnapshot()
    return self.snapshot
end

return MekanismPowerManager
