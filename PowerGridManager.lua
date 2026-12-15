local PowerGridManager = {}
PowerGridManager.__index = PowerGridManager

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

local function sortedNames()
    local names = {}
    local ok, found = pcall(peripheral.getNames)
    if not ok or type(found) ~= "table" then return names end
    for _, name in ipairs(found) do names[#names + 1] = name end
    table.sort(names)
    return names
end

function PowerGridManager:new(config, logger)
    config = type(config) == "table" and config or {}
    config.power = type(config.power) == "table" and config.power or {}
    config.power.gauges = type(config.power.gauges) == "table" and config.power.gauges or {}
    config.power.emergencyTanks = type(config.power.emergencyTanks) == "table"
        and config.power.emergencyTanks or {}
    config.power.controlledTurbines = type(config.power.controlledTurbines) == "table"
        and config.power.controlledTurbines or {}

    return setmetatable({
        config = config,
        logger = logger,
        turbineBaseModes = {},
        turbineLastModes = {},
        steamReliefActive = false,
        snapshot = {
            updatedAt = 0,
            devices = {},
            mek = {
                production = 0, consumption = 0,
                generatorCount = 0, turbineCount = 0, consumerCount = 0,
                turbineProduction = 0,
                matrices = {}, storage = {}
            },
            powerGrid = {
                source = 0, load = 0, sourceCount = 0, loadCount = 0,
                batteries = {}, voltage = {}, current = {}, energyMeters = {},
                generatorClutches = {}
            },
            tanks = {},
            reserveCoolantPercent = nil,
            reserveCoolantCount = 0
        }
    }, self)
end

function PowerGridManager:poll()
    local snapshot = {
        updatedAt = os.clock and os.clock() or 0,
        devices = {},
        mek = {
            production = 0, consumption = 0,
            generatorCount = 0, turbineCount = 0, consumerCount = 0,
            turbineProduction = 0,
            matrices = {}, storage = {}
        },
        powerGrid = {
            source = 0, load = 0, sourceCount = 0, loadCount = 0,
            batteries = {}, voltage = {}, current = {}, energyMeters = {},
            generatorClutches = {}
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

            -- Create: Power Grid 0.6.2 peripherals exposed by its CC bridge.
            if peripheralType == "powergrid_power_gauge" then
                kind = "power_gauge"
                local value = readNumber(device, "power") or readNumber(device, "getValue")
                local range = percent(readNumber(device, "rangePercentage"))
                local maxRange = readNumber(device, "maxRange")
                local role = mapValue(self.config.power.gauges, name)
                if role ~= "source" and role ~= "load" then role = "observe" end
                record.value, record.rangePercent, record.maxRange, record.role =
                    value, range, maxRange, role
                if value and role == "source" then
                    snapshot.powerGrid.source = snapshot.powerGrid.source + math.max(0, value)
                    snapshot.powerGrid.sourceCount = snapshot.powerGrid.sourceCount + 1
                elseif value and role == "load" then
                    snapshot.powerGrid.load = snapshot.powerGrid.load + math.max(0, value)
                    snapshot.powerGrid.loadCount = snapshot.powerGrid.loadCount + 1
                end

            elseif peripheralType == "powergrid_voltage_gauge" then
                kind = "voltage_gauge"
                record.value = readNumber(device, "voltage") or readNumber(device, "getValue")
                record.maxRange = readNumber(device, "maxRange")
                snapshot.powerGrid.voltage[#snapshot.powerGrid.voltage + 1] = record

            elseif peripheralType == "powergrid_current_gauge" then
                kind = "current_gauge"
                record.value = readNumber(device, "current") or readNumber(device, "getValue")
                record.maxRange = readNumber(device, "maxRange")
                snapshot.powerGrid.current[#snapshot.powerGrid.current + 1] = record

            elseif peripheralType == "powergrid_energy_meter" then
                kind = "energy_meter"
                record.value = readNumber(device, "energy") or readNumber(device, "getValue")
                record.maxRange = readNumber(device, "maxRange")
                snapshot.powerGrid.energyMeters[#snapshot.powerGrid.energyMeters + 1] = record

            elseif peripheralType == "powergrid_battery" then
                kind = "powergrid_battery"
                record.energy = readNumber(device, "energy")
                record.capacity = readNumber(device, "capacity")
                record.chargePercent = percent(readNumber(device, "chargePercentage"))
                record.powerDraw = readNumber(device, "powerDraw")
                snapshot.powerGrid.batteries[#snapshot.powerGrid.batteries + 1] = record

            elseif peripheralType == "powergrid_generator_clutch" then
                kind = "generator_clutch"
                local okMode, mode = call(device, "mode")
                record.mode = okMode and tostring(mode) or nil
                record.load = readNumber(device, "load")
                record.rpm = readNumber(device, "rpm")
                snapshot.powerGrid.generatorClutches[#snapshot.powerGrid.generatorClutches + 1] = record
            end

            -- Mekanism generators and Industrial Turbines expose production in J/t.
            local production = readNumber(device, "getProductionRate")
            local maxOutput = readNumber(device, "getMaxOutput") or readNumber(device, "getMaxProduction")
            local steamPercent = percent(readNumber(device, "getSteamFilledPercentage"))
            local steamInput = readNumber(device, "getLastSteamInputRate")
            local flowRate = readNumber(device, "getFlowRate")
            local isTurbine = steamPercent ~= nil or steamInput ~= nil or flowRate ~= nil

            if production ~= nil then
                record.kind = isTurbine and "mekanism_turbine" or "mekanism_generator"
                record.production = production
                record.maxProduction = maxOutput
                if isTurbine then
                    record.steamPercent = steamPercent
                    record.steamInputRate = steamInput
                    record.flowRate = flowRate
                    local modeOk, mode = call(device, "getDumpingMode")
                    record.dumpingMode = modeOk and tostring(mode) or nil
                    snapshot.mek.turbineCount = snapshot.mek.turbineCount + 1
                    snapshot.mek.turbineProduction = snapshot.mek.turbineProduction + math.max(0, production)
                else
                    snapshot.mek.generatorCount = snapshot.mek.generatorCount + 1
                end
                snapshot.mek.production = snapshot.mek.production + math.max(0, production)
                kind = record.kind
            end

            -- Mekanism machines expose last-tick energy consumption as J/t.
            local usage = readNumber(device, "getEnergyUsage")
            if usage ~= nil and production == nil then
                record.energyUsage = usage
                record.kind = record.kind or "mekanism_consumer"
                kind = kind or record.kind
                snapshot.mek.consumption = snapshot.mek.consumption + math.max(0, usage)
                snapshot.mek.consumerCount = snapshot.mek.consumerCount + 1
            end

            -- Induction Matrix telemetry is separate from generator output totals.
            local matrixInput = readNumber(device, "getLastInput")
            local matrixOutput = readNumber(device, "getLastOutput")
            local transferCap = readNumber(device, "getTransferCap")
            if matrixInput ~= nil or matrixOutput ~= nil or transferCap ~= nil then
                record.kind = "induction_matrix"
                record.lastInput, record.lastOutput, record.transferCap =
                    matrixInput, matrixOutput, transferCap
                snapshot.mek.matrices[#snapshot.mek.matrices + 1] = record
                kind = "induction_matrix"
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

            if storedEnergy ~= nil or storedPercent ~= nil
                or (cableBuffer ~= nil and cableCapacity ~= nil) then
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

            if (hasFluidAPI or genericTank) and
                (tankPercent ~= nil or tankCapacity ~= nil or tankStoredOk) then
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

                if tank.emergency and tankPercent ~= nil then
                    reserveTotal = reserveTotal + tankPercent
                    reserveCapacity = reserveCapacity + 1
                    reserveMinimum = reserveMinimum and math.min(reserveMinimum, tankPercent) or tankPercent
                    snapshot.reserveCoolantCount = snapshot.reserveCoolantCount + 1
                end
            end

            record.kind = record.kind or kind or "peripheral"
            snapshot.devices[#snapshot.devices + 1] = record
        end
    end

    if reserveCapacity > 0 then
        snapshot.reserveCoolantPercent = reserveTotal / reserveCapacity
        snapshot.reserveCoolantMinimumPercent = reserveMinimum
    end

    if self.logger then
        local old = self.snapshot
        if old and old.devices and #old.devices ~= #snapshot.devices then
            self.logger:info("Power inventory changed: " .. tostring(#snapshot.devices) .. " peripheral(s)")
        end
    end

    self.snapshot = snapshot
    return snapshot
end

function PowerGridManager:setTurbineSteamRelief(active)
    active = active == true
    if not active and not self.steamReliefActive then
        return true, "STEAM RELIEF INACTIVE"
    end

    local found, changed, errors = 0, 0, {}
    for _, record in ipairs(self.snapshot.devices or {}) do
        if record.kind == "mekanism_turbine"
            and mapValue(self.config.power.controlledTurbines, record.name) == true then
            found = found + 1
            local ok, device = pcall(peripheral.wrap, record.name)
            if ok and type(device) == "table" then
                if self.turbineBaseModes[record.name] == nil then
                    local modeOk, current = call(device, "getDumpingMode")
                    self.turbineBaseModes[record.name] = modeOk and tostring(current) or "IDLE"
                end

                local target = active and "DUMPING_EXCESS" or self.turbineBaseModes[record.name]
                if self.turbineLastModes[record.name] ~= target then
                    local setOk, setError = pcall(function()
                        if type(device.setDumpingMode) ~= "function" then
                            error("setDumpingMode is not exposed")
                        end
                        device.setDumpingMode(target)
                    end)
                    if setOk then
                        self.turbineLastModes[record.name] = target
                        changed = changed + 1
                    else
                        errors[#errors + 1] = record.name .. ": " .. tostring(setError)
                    end
                end
            else
                errors[#errors + 1] = record.name .. ": peripheral unavailable"
            end
        end
    end

    if found == 0 then
        return false, "NO TURBINES SELECTED FOR STEAM RELIEF"
    end

    self.steamReliefActive = active
    if #errors > 0 then
        return changed > 0, table.concat(errors, " | ")
    end
    return true, (active and "DUMPING_EXCESS" or "ORIGINAL MODE RESTORED") ..
        "  (" .. tostring(found) .. " turbine(s))"
end

function PowerGridManager:getSnapshot()
    return self.snapshot
end

return PowerGridManager
