local AutoController = {}
AutoController.__index = AutoController

local function finite(value)
    return type(value) == "number"
        and value == value
        and value ~= math.huge
        and value ~= -math.huge
end

local function clamp(value, minimum, maximum)
    return math.max(minimum, math.min(maximum, value))
end

function AutoController:new(config, reactor, logger, moreRed)
    return setmetatable({
        config = config or {},
        reactor = reactor,
        logger = logger,
        moreRed = moreRed,
        enabled = config and config.autoEnabled == true or false,
        lastAction = 0,
        lastReason = "IDLE",
        lastDecision = "IDLE"
    }, self)
end

function AutoController:setEnabled(value)
    local nextValue = value == true
    if self.enabled == nextValue then return self.enabled end
    self.enabled = nextValue
    self.lastReason = self.enabled and "WAITING FOR TELEMETRY" or "DISABLED"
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
    local current = tonumber(data.burnRate)
    local temperature = tonumber(data.temperature)
    local maxRate = tonumber(data.maxBurnRate)
    if not finite(current) or not finite(temperature) or not finite(maxRate) then
        self.lastReason = "INVALID REACTOR TELEMETRY"
        return false, self.lastReason
    end

    local step = math.max(0.01, tonumber(cfg.autoBurnStep) or 0.1)
    local minCoolant = tonumber(cfg.minCoolant) or 0.2
    local maxWaste = tonumber(cfg.maxWaste) or 0.9
    local minFuel = tonumber(cfg.minFuel) or 0.1

    local coolantWarn = clamp(
        tonumber(cfg.autoCoolantWarn) or math.max(minCoolant + 0.15, 0.35), 0.05, 0.95)
    local fuelWarn = clamp(
        tonumber(cfg.autoFuelWarn) or math.min(minFuel + 0.15, 0.25), 0.01, 0.95)
    local wasteWarn = clamp(
        tonumber(cfg.autoWasteWarn) or math.min(maxWaste - 0.12, 0.75), 0.05, 0.99)
    local heatedWarn = clamp(tonumber(cfg.autoHeatedCoolantWarn) or 0.85, 0.05, 0.99)
    local steamWarn = clamp(tonumber(cfg.autoHighSteamPercent) or 0.85, 0.05, 0.99)
    local reserveWarn = clamp(tonumber(cfg.autoEmergencyCoolantWarn) or 0.35, 0.05, 0.99)

    local direction, reason = 0, "TEMPERATURE CONTROL"
    local reserveLow = type(energy) == "table"
        and finite(energy.reserveCoolantMinimumPercent)
        and energy.reserveCoolantMinimumPercent <= reserveWarn
    local coolantLow = finite(tonumber(data.coolantPercent))
        and data.coolantPercent <= coolantWarn
    local fuelLow = finite(tonumber(data.fuelPercent))
        and data.fuelPercent <= fuelWarn
    local wasteHigh = finite(tonumber(data.wastePercent))
        and data.wastePercent >= wasteWarn
    local heatedHigh = finite(tonumber(data.heatedCoolantPercent))
        and data.heatedCoolantPercent >= heatedWarn

    local steamHigh = false
    if type(energy) == "table" and type(energy.devices) == "table" then
        for _, device in ipairs(energy.devices) do
            if device.kind == "mekanism_turbine"
                and finite(device.steamPercent)
                and device.steamPercent >= steamWarn then
                steamHigh = true
                break
            end
        end
    end

    self:setOutput("emergencyCoolant", reserveLow or coolantLow)
    self:setOutput("steamBypass", steamHigh)

    -- Resource and waste warnings take priority over production targets.
    if reserveLow then
        direction, reason = -1, "EMERGENCY COOLANT RESERVE LOW"
    elseif coolantLow then
        direction, reason = -1, "REACTOR COOLANT LOW"
    elseif heatedHigh then
        direction, reason = -1, "HEATED COOLANT BUFFER HIGH"
    elseif steamHigh then
        direction, reason = -1, "TURBINE STEAM BUFFER HIGH"
    elseif wasteHigh then
        direction, reason = -1, "WASTE BUFFER HIGH"
    elseif fuelLow then
        direction, reason = -1, "FUEL RESERVE LOW"
    else
        local target = tonumber(cfg.autoTargetTemperature) or 650
        local deadband = math.max(1, tonumber(cfg.autoDeadband) or 15)

        -- The operator explicitly enables this only after checking that the attached
        -- Mekanism generators, turbines and consumers belong to one electrical system.
        local mek = type(energy) == "table" and energy.mek or nil
        local useBalance = cfg.power and cfg.power.autoBalanceMekanism == true
            and type(mek) == "table"
            and (tonumber(mek.turbineCount) or 0) > 0
            and (tonumber(mek.generatorCount) or 0) + (tonumber(mek.turbineCount) or 0) > 0
            and (tonumber(mek.consumerCount) or 0) > 0
            and finite(mek.production) and finite(mek.consumption)

        if useBalance then
            local balance = mek.production - mek.consumption
            local margin = math.max(1, mek.consumption * (tonumber(cfg.autoEnergyMargin) or 0.15))
            local storageHigh, storageLow = false, false
            local storageCount = 0

            for _, storage in ipairs(mek.storage or {}) do
                if finite(storage.chargePercent) then
                    storageCount = storageCount + 1
                    storageHigh = storageHigh or storage.chargePercent >=
                        (tonumber(cfg.autoStorageHigh) or 0.9)
                    storageLow = storageLow or storage.chargePercent <=
                        (tonumber(cfg.autoStorageLow) or 0.2)
                end
            end

            if balance > margin and (storageHigh or storageCount == 0) then
                direction, reason = -1, "MEKANISM GENERATION EXCEEDS LOAD"
            elseif balance < -margin and (storageLow or storageCount == 0) then
                direction, reason = 1, "MEKANISM LOAD EXCEEDS GENERATION"
            end
        end

        if direction == 0 then
            if temperature > target + deadband then
                direction, reason = -1, "TEMPERATURE ABOVE TARGET"
            elseif temperature < target - deadband then
                direction, reason = 1, "TEMPERATURE BELOW TARGET"
            else
                reason = "WITHIN CONTROL BAND"
            end
        end
    end

    self.lastReason = reason
    self.lastDecision = reason
    if direction == 0 then return true, reason end

    local now = os.clock and os.clock() or 0
    local minInterval = math.max(0, tonumber(cfg.autoActionInterval) or 1)
    if now - self.lastAction < minInterval then
        return true, "RATE LIMITED: " .. reason
    end

    local targetRate = clamp(current + direction * step, 0, maxRate)
    if math.abs(targetRate - current) < 0.000001 then
        return true, "BURN LIMIT REACHED: " .. reason
    end

    local ok, result = self.reactor:setBurnRate(targetRate)
    if ok then
        self.lastAction = now
        if self.logger then
            self.logger:info(string.format(
                "AUTO set burn rate %.3f -> %.3f: %s", current, targetRate, reason))
        end
        return true, reason
    end

    if self.logger then self.logger:warn("AUTO burn-rate change failed: " .. tostring(result)) end
    return false, result
end

return AutoController
