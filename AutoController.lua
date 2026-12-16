local AutoController = {}
AutoController.__index = AutoController

local EPSILON = 0.000001

local function finite(value)
    return type(value) == "number"
        and value == value
        and value ~= math.huge
        and value ~= -math.huge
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

local function getStorageState(mek, cfg)
    local highThreshold = clamp(number(cfg.autoStorageHigh, 0.90), 0, 1)
    local lowThreshold = clamp(number(cfg.autoStorageLow, 0.20), 0, 1)
    local total, count = 0, 0

    for _, storage in ipairs(mek.storage or {}) do
        if type(storage) == "table" and finite(storage.chargePercent) then
            total = total + clamp(storage.chargePercent, 0, 1)
            count = count + 1
        end
    end

    if count == 0 then return false, false, 0, nil end
    local average = total / count
    return average >= highThreshold, average <= lowThreshold, count, average
end


local function getTurbineSteam(energy)
    if type(energy) ~= "table" or type(energy.devices) ~= "table" then
        return nil, 0
    end

    local totalSteam, totalWeight, count = 0, 0, 0
    for _, device in ipairs(energy.devices) do
        if type(device) == "table"
            and device.kind == "mekanism_turbine"
            and finite(device.steamPercent) then
            local capacity = number(device.steamCapacity)
            local weight = capacity and capacity > 0 and capacity or 1
            totalSteam = totalSteam + clamp(device.steamPercent, 0, 1) * weight
            totalWeight = totalWeight + weight
            count = count + 1
        end
    end

    if totalWeight == 0 then return nil, 0 end
    return totalSteam / totalWeight, count
end

function AutoController:new(config, reactor, logger, moreRed)
    config = type(config) == "table" and config or {}
    return setmetatable({
        config = config,
        reactor = reactor,
        logger = logger,
        moreRed = moreRed,
        enabled = config.autoEnabled == true,
        lastAction = 0,
        lastReason = "IDLE",
        lastDecision = "IDLE",
        lastTargetRate = nil,
        lastCalculation = nil
    }, self)
end

function AutoController:setEnabled(value)
    local nextValue = value == true
    if self.enabled == nextValue then return self.enabled end
    self.enabled = nextValue
    self.lastReason = self.enabled and "WAITING FOR TELEMETRY" or "DISABLED"
    self.lastTargetRate = nil
    self.lastCalculation = nil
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
    local current = number(data.burnRate)
    local maxRate = number(data.maxBurnRate)
    if not finite(current) or not finite(maxRate) or maxRate < 0 then
        self.lastReason = "INVALID REACTOR TELEMETRY"
        return false, self.lastReason
    end

    local now = os.clock and os.clock() or 0
    local minInterval = math.max(0, number(cfg.autoActionInterval,
        number(cfg.autoInterval, 1)))

    local coolantWarn = clamp(number(cfg.autoCoolantWarn, 0.35), 0.01, 0.99)
    local fuelWarn = clamp(number(cfg.autoFuelWarn, 0.25), 0.01, 0.99)
    local wasteWarn = clamp(number(cfg.autoWasteWarn, 0.75), 0.01, 0.99)
    local heatedWarn = clamp(number(cfg.autoHeatedCoolantWarn, 0.85), 0.01, 0.99)
    local steamWarn = clamp(number(cfg.autoHighSteamPercent, 0.85), 0.01, 0.99)
    local reserveWarn = clamp(number(cfg.autoEmergencyCoolantWarn, 0.35), 0.01, 0.99)

    local coolant = number(data.coolantPercent)
    local fuel = number(data.fuelPercent)
    local waste = number(data.wastePercent)
    local heated = number(data.heatedCoolantPercent)
    local reserve = type(energy) == "table"
        and number(energy.reserveCoolantMinimumPercent) or nil

    local steam, turbineCount = getTurbineSteam(energy)
    local steamFactor = steam and highBufferFactor(steam, steamWarn) or 1
    local steamLimited = steam ~= nil and steam > steamWarn

    local reserveLow = reserve ~= nil and reserve <= reserveWarn
    local coolantLow = coolant ~= nil and coolant <= coolantWarn
    self:setOutput("emergencyCoolant", reserveLow or coolantLow)
    self:setOutput("steamBypass", steamLimited)

    -- Hold the current output unless a measured demand or resource limit
    -- provides a reason to change it. Reactor temperature is handled by SafetyController.
    local targetRate = current
    local reason = steamLimited and "TURBINE STEAM BUFFER HIGH" or "OUTPUT DEMAND SATISFIED"

    -- Optional balancing against measured Mekanism generation, consumer load
    -- and induction-matrix/storage charge. Steam capacity remains the hard cap.
    local mek = type(energy) == "table" and energy.mek or nil
    local powerTelemetryHealthy = type(energy) == "table"
        and (type(energy.telemetryErrors) ~= "table" or #energy.telemetryErrors == 0)
    local powerConfig = type(cfg.power) == "table" and cfg.power or {}
    local useBalance = powerTelemetryHealthy
        and powerConfig.autoBalanceMekanism == true
        and type(mek) == "table"
        and (number(mek.generatorCount, 0) + number(mek.turbineCount, 0)) > 0
        and number(mek.consumerCount, 0) > 0
        and finite(mek.production) and finite(mek.consumption)

    if useBalance then
        local production = math.max(0, mek.production)
        local consumption = math.max(0, mek.consumption)
        local margin = math.max(1, consumption * math.max(0, number(cfg.autoEnergyMargin, 0.15)))
        local storageHigh, storageLow, storageCount = getStorageState(mek, cfg)

        if consumption > EPSILON and storageCount > 0 then
            local desiredRate
            if production > consumption + margin and storageHigh then
                desiredRate = current * clamp(consumption / math.max(production, EPSILON), 0, 1)
                reason = "MEKANISM GENERATION EXCEEDS LOAD"
            elseif consumption > production + margin and storageLow then
                desiredRate = current * clamp(consumption / math.max(production, EPSILON), 1, 2)
                reason = "MEKANISM LOAD EXCEEDS GENERATION"
            end

            if desiredRate ~= nil then
                local minimumPowerRate = math.min(current, maxRate * 0.15)
                desiredRate = math.max(minimumPowerRate, math.min(maxRate, desiredRate))
                local maxPowerChange = math.max(0.01, maxRate * 0.10)
                targetRate = current + clamp(desiredRate - current,
                    -maxPowerChange, maxPowerChange)
            end
        end
    end

    -- Average turbine steam is the primary production-demand signal.
    -- Above the configured threshold, burn rate is reduced continuously.
    -- At a full steam buffer, the target becomes zero.
    if steam ~= nil then
        local steamTargetRate = maxRate * steamFactor
        local maxSteamChange = math.max(0.01, maxRate * 0.10)
        targetRate = targetRate + clamp(steamTargetRate - targetRate,
            -maxSteamChange, maxSteamChange)
        if steamLimited then reason = "TURBINE STEAM BUFFER HIGH" end
    end

    local limits = {}
    if reserve ~= nil then
        limits[#limits + 1] = {
            factor = lowResourceFactor(reserve, reserveWarn),
            reason = "EMERGENCY COOLANT RESERVE LOW"
        }
    end
    if coolant ~= nil then
        limits[#limits + 1] = {
            factor = lowResourceFactor(coolant, coolantWarn),
            reason = "REACTOR COOLANT LOW"
        }
    end
    if fuel ~= nil then
        limits[#limits + 1] = {
            factor = lowResourceFactor(fuel, fuelWarn),
            reason = "FUEL RESERVE LOW"
        }
    end
    if waste ~= nil then
        limits[#limits + 1] = {
            factor = highBufferFactor(waste, wasteWarn),
            reason = "WASTE BUFFER HIGH"
        }
    end
    if heated ~= nil then
        limits[#limits + 1] = {
            factor = highBufferFactor(heated, heatedWarn),
            reason = "HEATED COOLANT BUFFER HIGH"
        }
    end

    local limitingFactor, limitingReason = 1, nil
    for _, limit in ipairs(limits) do
        if limit.factor < limitingFactor then
            limitingFactor = limit.factor
            limitingReason = limit.reason
        end
    end

    if limitingFactor < 1 then
        targetRate = math.min(targetRate, maxRate * limitingFactor)
        reason = limitingReason or reason
    end

    targetRate = clamp(targetRate, 0, maxRate)
    self.lastReason = reason
    self.lastDecision = reason
    self.lastTargetRate = targetRate
    self.lastCalculation = {
        currentRate = current,
        targetRate = targetRate,
        steamPercent = steam,
        steamFactor = steamFactor,
        turbineCount = turbineCount,
        resourceFactor = limitingFactor,
        reason = reason
    }

    if math.abs(targetRate - current) < EPSILON then
        return true, reason
    end

    if now - self.lastAction < minInterval then
        return true, "RATE LIMITED: " .. reason
    end

    local ok, result = self.reactor:setBurnRate(targetRate)
    if ok then
        self.lastAction = now
        if self.logger then
            self.logger:info(string.format(
                "AUTO burn rate %.3f -> %.3f (steam %.1f%%, steam factor %.3f, resource factor %.3f): %s",
                current, targetRate, (steam or 0) * 100, steamFactor,
                limitingFactor, reason))
        end
        return true, reason
    end

    if self.logger then
        self.logger:warn("AUTO burn-rate change failed: " .. tostring(result))
    end
    return false, result
end

return AutoController
