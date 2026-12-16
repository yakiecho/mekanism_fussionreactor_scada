local AutoController = {}
AutoController.__index = AutoController

local EPSILON = 0.000001

local function finite(value)
    return type(value) == "number" and value == value
        and value ~= math.huge and value ~= -math.huge
end

local function number(value, fallback)
    value = tonumber(value)
    if finite(value) then return value end
    return fallback
end

local function clamp(value, minimum, maximum)
    return math.max(minimum, math.min(maximum, value))
end

local function lowResourceFactor(value, threshold)
    if not finite(value) then return 1 end
    if threshold <= 0 then return value > 0 and 1 or 0 end
    return clamp(value / threshold, 0, 1)
end

local function highBufferFactor(value, threshold)
    if not finite(value) then return 1 end
    if value <= threshold then return 1 end
    if threshold >= 1 then return 0 end
    return clamp((1 - value) / (1 - threshold), 0, 1)
end

local function averageStorage(mek)
    local total, count = 0, 0
    local function collect(list)
        for _, item in ipairs(list or {}) do
            if type(item) == "table" and finite(item.chargePercent) then
                total = total + clamp(item.chargePercent, 0, 1)
                count = count + 1
            end
        end
    end
    if type(mek) == "table" then
        collect(mek.storage)
        collect(mek.matrices)
    end
    if count == 0 then return nil, 0 end
    return total / count, count
end

local function averageTurbineSteam(energy)
    local mek = type(energy) == "table" and energy.mek or nil
    if type(mek) == "table" and finite(mek.turbineSteamBufferPercent) then
        return clamp(mek.turbineSteamBufferPercent, 0, 1), number(mek.turbineCount, 0)
    end
    local devices = type(energy) == "table" and energy.devices or nil
    if type(devices) ~= "table" then return nil, 0 end
    local total, weightTotal, count = 0, 0, 0
    for _, device in ipairs(devices) do
        if type(device) == "table" and device.kind == "mekanism_turbine"
            and finite(device.steamPercent) then
            local weight = number(device.steamCapacity, 0)
            if weight <= 0 then weight = 1 end
            total = total + clamp(device.steamPercent, 0, 1) * weight
            weightTotal = weightTotal + weight
            count = count + 1
        end
    end
    if weightTotal <= 0 then return nil, 0 end
    return total / weightTotal, count
end

local function smooth(self, key, value, alpha)
    if not finite(value) then return self[key] end
    local previous = self[key]
    if not finite(previous) then
        self[key] = value
    else
        self[key] = previous + (value - previous) * alpha
    end
    return self[key]
end

function AutoController:new(config, reactor, logger, moreRed)
    config = type(config) == "table" and config or {}
    local initialMode = string.upper(tostring(config.powerMode or "AUTO"))
    if initialMode ~= "AUTO" and initialMode ~= "ECONOMY" and initialMode ~= "PEAK" then
        initialMode = "AUTO"
    end
    return setmetatable({
        config = config, reactor = reactor, logger = logger, moreRed = moreRed,
        enabled = config.autoEnabled == true, mode = initialMode,
        lastAction = 0,
        lastReason = "IDLE", lastDecision = "IDLE",
        lastTargetRate = nil, lastCalculation = nil,
        filteredLoad = nil, filteredGeneration = nil,
        filteredSteamProduction = nil, filteredSteamDemand = nil,
        filteredSteamBuffer = nil,
        previousSteamBuffer = nil
    }, self)
end

function AutoController:setMode(mode)
    mode = string.upper(tostring(mode or "AUTO"))
    if mode ~= "AUTO" and mode ~= "ECONOMY" and mode ~= "PEAK" then
        return false, "UNKNOWN POWER MODE"
    end
    self.mode = mode
    self.config.powerMode = mode
    self.lastReason = "POWER MODE " .. mode
    if self.logger then self.logger:info("Power mode changed to " .. mode) end
    return true, mode
end

function AutoController:setEnabled(value)
    local nextValue = value == true
    if self.enabled == nextValue then return self.enabled end
    self.enabled = nextValue
    self.lastReason = self.enabled and "WAITING FOR TELEMETRY" or "DISABLED"
    self.lastTargetRate, self.lastCalculation = nil, nil
    self.filteredLoad, self.filteredGeneration = nil, nil
    self.filteredSteamProduction, self.filteredSteamDemand = nil, nil
    self.filteredSteamBuffer = nil
    self.previousSteamBuffer = nil
    if self.logger then
        self.logger:info("Automatic burn control " .. (self.enabled and "enabled" or "disabled"))
    end
    return self.enabled
end

function AutoController:setOutput(name, active)
    if self.moreRed and self.moreRed:configured(name) then
        local ok, err = self.moreRed:setSignal(name, active)
        if not ok and self.logger then
            self.logger:warn("AUTO output " .. name .. ": " .. tostring(err))
        end
    end
end

function AutoController:step(data, energy)
    if not self.enabled or self.reactor.emergency then return false, "AUTO DISABLED" end
    if type(data) ~= "table" or data.status ~= true or data.formed ~= true then
        self.lastReason = "REACTOR NOT RUNNING"
        return false, self.lastReason
    end

    local cfg = self.config
    local current, maxRate = number(data.burnRate), number(data.maxBurnRate)
    if not finite(current) or not finite(maxRate) or maxRate <= 0 then
        self.lastReason = "INVALID REACTOR TELEMETRY"
        return false, self.lastReason
    end

    local now = os.clock and os.clock() or 0
    local minInterval = math.max(0, number(cfg.autoActionInterval, 2))
    local alpha = clamp(number(cfg.autoFilterAlpha, 0.25), 0.05, 1)
    local maxStep = maxRate * clamp(number(cfg.autoMaxChangePercent, 0.03), 0.002, 0.20)
    local deadband = maxRate * clamp(number(cfg.autoDeadbandPercent, 0.02), 0, 0.10)
    local minimumRate = maxRate * clamp(number(cfg.autoMinimumBurnPercent, 0.10), 0, 0.50)

    local coolantWarn = clamp(number(cfg.autoCoolantWarn, 0.35), 0.01, 0.99)
    local fuelWarn = clamp(number(cfg.autoFuelWarn, 0.25), 0.01, 0.99)
    local wasteWarn = clamp(number(cfg.autoWasteWarn, 0.75), 0.01, 0.99)
    local heatedWarn = clamp(number(cfg.autoHeatedCoolantWarn, 0.85), 0.01, 0.99)
    local steamHigh = clamp(number(cfg.autoSteamBufferHigh, number(cfg.autoHighSteamPercent, 0.85)), 0.01, 0.99)
    local steamLow = clamp(number(cfg.autoSteamBufferLow, 0.25), 0, steamHigh - 0.01)
    local steamTarget = clamp(number(cfg.autoSteamBufferTarget, 0.55), steamLow, steamHigh)
    local reserveWarn = clamp(number(cfg.autoEmergencyCoolantWarn, 0.35), 0.01, 0.99)

    -- Mode tuning changes the requested reserve, never the independent safety limits.
    local steamMargin = math.max(0, number(cfg.autoSteamMargin, 0.08))
    local energyMargin = math.max(0, number(cfg.autoEnergyMargin, 0.12))
    local storageTarget = clamp(number(cfg.autoStorageTarget, 0.70), 0.05, 0.95)
    local minimumBurnPercent = clamp(number(cfg.autoMinimumBurnPercent, 0.10), 0, 0.50)
    if self.mode == "ECONOMY" then
        steamMargin = math.min(steamMargin, 0.02)
        energyMargin = math.min(energyMargin, 0.03)
        storageTarget = math.min(storageTarget, 0.45)
        minimumBurnPercent = math.min(minimumBurnPercent, 0.05)
    elseif self.mode == "PEAK" then
        steamMargin = math.max(steamMargin, 0.15)
        energyMargin = math.max(energyMargin, 0.25)
        storageTarget = math.max(storageTarget, 0.90)
        minimumBurnPercent = math.max(minimumBurnPercent, 0.20)
    end
    minimumRate = maxRate * minimumBurnPercent

    local coolant, fuel = number(data.coolantPercent), number(data.fuelPercent)
    local waste, heated = number(data.wastePercent), number(data.heatedCoolantPercent)
    local reserve = type(energy) == "table" and number(energy.reserveCoolantMinimumPercent) or nil
    local mek = type(energy) == "table" and energy.mek or nil

    local steamBuffer, turbineCount = averageTurbineSteam(energy)
    local reserveLow = reserve ~= nil and reserve <= reserveWarn
    local coolantLow = coolant ~= nil and coolant <= coolantWarn
    self:setOutput("emergencyCoolant", reserveLow or coolantLow)
    self:setOutput("steamBypass", steamBuffer ~= nil and steamBuffer >= steamHigh)

    local candidates, reasons = {}, {}

    -- Steam demand is calculated from boiler output and actual turbine intake.
    -- Buffer fill only trims or boosts this balance; it never commands a hard stop.
    local steamProduction = type(mek) == "table" and number(mek.steamProduction) or nil
    local steamDemand = type(mek) == "table" and number(mek.turbineSteamDemand) or nil
    local steamValid = type(mek) == "table" and
        (mek.steamTelemetryValid == true or
            (steamProduction ~= nil and steamDemand ~= nil
                and number(mek.steamProductionCount, 0) > 0
                and number(mek.turbineSteamDemandCount, 0) > 0))

    if steamValid and steamProduction ~= nil and steamDemand ~= nil then
        local p = smooth(self, "filteredSteamProduction", math.max(0, steamProduction), alpha)
        local d = smooth(self, "filteredSteamDemand", math.max(0, steamDemand), alpha)
        if p > EPSILON then
            local correction = 0
            if steamBuffer ~= nil then
                local b = smooth(self, "filteredSteamBuffer", steamBuffer, alpha)
                local span = math.max(0.05, steamHigh - steamLow)
                correction = clamp((steamTarget - b) / span * 0.12, -0.12, 0.12)
            end
            local ratio = d * (1 + steamMargin) / p
            candidates[#candidates + 1] = clamp(current * ratio * (1 + correction), minimumRate, maxRate)
            reasons[#reasons + 1] = "STEAM SUPPLY/DEMAND"
        end
    elseif steamBuffer ~= nil then
        -- Fallback when the installed peripheral API reports buffer levels only.
        local b = smooth(self, "filteredSteamBuffer", steamBuffer, alpha)
        if self.previousSteamBuffer ~= nil then
            local delta = b - self.previousSteamBuffer
            if b >= steamHigh and delta > 0.003 then
                candidates[#candidates + 1] = math.max(minimumRate, current * (1 - clamp(delta * 4, 0.01, 0.08)))
                reasons[#reasons + 1] = "TURBINE BUFFER RISING"
            elseif b <= steamLow and delta < -0.003 then
                candidates[#candidates + 1] = math.min(maxRate, current * (1 + clamp(-delta * 4, 0.01, 0.08)))
                reasons[#reasons + 1] = "TURBINE BUFFER FALLING"
            end
        end
        self.previousSteamBuffer = b
    end

    -- Estimate electrical load from machine sensors and matrix output.
    -- Matrix output is a floor, not an additive value, to avoid double counting.
    local powerConfig = type(cfg.power) == "table" and cfg.power or {}
    if powerConfig.autoBalanceMekanism == true and type(mek) == "table"
        and mek.powerTelemetryValid ~= false then
        local validConsumers = number(mek.consumerValidCount, number(mek.consumerCount, 0))
        local hasConsumers = validConsumers > 0 and finite(mek.consumption)
        local hasMatrix = number(mek.matrixCount, 0) > 0 and finite(mek.matrixOutput)
        local load
        if hasConsumers then load = math.max(0, mek.consumption) end
        if hasMatrix then
            load = load and math.max(load, math.max(0, mek.matrixOutput))
                or math.max(0, mek.matrixOutput)
        end

        local generatorOutput = number(mek.generatorProduction, 0)
        local turbineOutput = number(mek.turbineProduction, 0)
        if load ~= nil and turbineOutput > EPSILON
            and (number(mek.generatorCount, 0) + number(mek.turbineCount, 0)) > 0 then
            local filteredLoad = smooth(self, "filteredLoad", load, alpha)
            local filteredGenerators = smooth(self, "filteredGeneration", generatorOutput, alpha)
            local required = filteredLoad * (1 + energyMargin)
            local storage, storageCount = averageStorage(mek)
            if storage ~= nil and storageCount > 0 then
                local targetStorage = storageTarget
                local gain = clamp(number(cfg.autoStorageGain, 0.35), 0, 1)
                required = required * (1 + clamp((targetStorage - storage) * gain, -0.20, 0.20))
            end
            local requiredTurbine = math.max(0, required - filteredGenerators)
            local target = current * requiredTurbine / turbineOutput
            candidates[#candidates + 1] = clamp(target, minimumRate, maxRate)
            reasons[#reasons + 1] = load > filteredGenerators + turbineOutput
                and "ELECTRICAL LOAD HIGH" or "ELECTRICAL DEMAND BALANCED"
        end
    end

    local targetRate, reason = current, "NO VALID DEMAND SIGNAL"
    if #candidates > 0 then
        -- Steam and electrical demand are independent consumers. The reactor
        -- must satisfy the larger requested setpoint, not the smaller one.
        -- The previous minimum selected the most restrictive demand and could
        -- leave PEAK output at roughly half of the available turbine capacity.
        targetRate = candidates[1]
        for i = 2, #candidates do targetRate = math.max(targetRate, candidates[i]) end
        reason = table.concat(reasons, " + ")
    end

    -- Resource limits are independent safety derates and always override demand.
    local limits = {
        {value=reserve, factor=lowResourceFactor(reserve, reserveWarn), reason="EMERGENCY COOLANT RESERVE LOW"},
        {value=coolant, factor=lowResourceFactor(coolant, coolantWarn), reason="REACTOR COOLANT LOW"},
        {value=fuel, factor=lowResourceFactor(fuel, fuelWarn), reason="FUEL RESERVE LOW"},
        {value=waste, factor=highBufferFactor(waste, wasteWarn), reason="WASTE BUFFER HIGH"},
        {value=heated, factor=highBufferFactor(heated, heatedWarn), reason="HEATED COOLANT BUFFER HIGH"}
    }
    local limitingFactor, limitingReason = 1, nil
    for _, limit in ipairs(limits) do
        if limit.value ~= nil and limit.factor < limitingFactor then
            limitingFactor, limitingReason = limit.factor, limit.reason
        end
    end
    if limitingFactor < 1 then
        targetRate = math.min(targetRate, maxRate * limitingFactor)
        reason = limitingReason or reason
    elseif #candidates > 0 then
        targetRate = math.max(minimumRate, targetRate)
    end

    targetRate = clamp(targetRate, 0, maxRate)
    -- Input signals are already filtered. Do not smooth the final setpoint again:
    -- a second lagging filter would keep pushing after the measured system has caught up.
    local filteredTarget = targetRate

    self.lastReason, self.lastDecision = reason, reason
    self.lastTargetRate = targetRate
    self.lastCalculation = {
        currentRate=current, targetRate=targetRate, filteredTargetRate=filteredTarget,
        steamProduction=steamProduction, steamDemand=steamDemand,
        steamBufferPercent=steamBuffer, turbineCount=turbineCount,
        measuredLoad=type(mek) == "table" and mek.consumption or nil,
        matrixOutput=type(mek) == "table" and mek.matrixOutput or nil,
        generatorProduction=type(mek) == "table" and mek.generatorProduction or nil,
        turbineProduction=type(mek) == "table" and mek.turbineProduction or nil,
        resourceFactor=limitingFactor, reason=reason, mode=self.mode
    }

    local difference = filteredTarget - current
    if math.abs(difference) <= deadband then return true, reason end
    if now - self.lastAction < minInterval then return true, "RATE LIMITED: " .. reason end

    local nextRate = current + clamp(difference, -maxStep, maxStep)
    if limitingFactor < 1 then nextRate = math.min(nextRate, targetRate)
    else nextRate = math.max(minimumRate, nextRate) end
    nextRate = clamp(nextRate, 0, maxRate)
    if math.abs(nextRate - current) <= EPSILON then return true, reason end

    local ok, result = self.reactor:setBurnRate(nextRate)
    if ok then
        self.lastAction = now
        if self.logger then
            self.logger:info(string.format(
                "AUTO %.3f -> %.3f, target %.3f, steam %.1f/%.1f mB/t, load %s J/t: %s",
                current, nextRate, targetRate, number(steamProduction, 0),
                number(steamDemand, 0),
                type(mek) == "table" and tostring(mek.consumption or "N/A") or "N/A", reason))
        end
        return true, reason
    end
    if self.logger then self.logger:warn("AUTO burn-rate change failed: " .. tostring(result)) end
    return false, result
end

return AutoController
