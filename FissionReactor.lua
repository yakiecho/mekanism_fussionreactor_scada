local FissionReactor = {}
FissionReactor.__index = FissionReactor

local function call(device, method, ...)
    if not device then return false, "REACTOR ADAPTER UNAVAILABLE" end
    local fn = device[method]
    if type(fn) ~= "function" then return false, "MISSING METHOD: " .. method end
    local args = { ... }
    local ok, a, b = pcall(function() return fn(table.unpack(args)) end)
    if not ok then return false, tostring(a) end
    return true, a, b
end

local function finite(value)
    return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

function FissionReactor:new(config, logger, alarmManager)
    assert(type(config) == "table" and config.reactor, "config.reactor is required")
    local obj = setmetatable({}, self)
    obj.name = config.reactor
    obj.device = peripheral.wrap(obj.name)
    if not obj.device then error("Reactor not found: " .. obj.name) end
    obj.config = {
        maxTemperature = config.maxTemperature or 950,
        minFuel = config.minFuel or 0.1,
        minCoolant = config.minCoolant or 0.2,
        maxWaste = config.maxWaste or 0.9,
        maxDamage = config.maxDamage or 0
    }
    obj.logger, obj.alarmManager = logger, alarmManager
    local SafetyController = require("SafetyController")
    obj.safety = SafetyController:new(obj, logger)
    obj.emergency, obj.alarm = false, nil
    obj.lastGoodData = nil
    return obj
end

function FissionReactor:isConnected()
    return peripheral.isPresent(self.name) and peripheral.wrap(self.name) ~= nil
end

function FissionReactor:getData()
    if not self:isConnected() then
        self.device = nil
        return nil, "REACTOR ADAPTER DISCONNECTED: " .. tostring(self.name)
    end

    -- Refresh the wrapper so a peripheral reconnect does not leave a stale handle.
    self.device = peripheral.wrap(self.name)
    if not self.device then
        return nil, "REACTOR ADAPTER UNAVAILABLE: " .. tostring(self.name)
    end

    local methods = {
        {"status", "getStatus"},
        {"temperature", "getTemperature"},
        {"damage", "getDamagePercent"},
        {"coolantCapacity", "getCoolantCapacity"},
        {"coolantNeeded", "getCoolantNeeded"},
        {"heatedCoolantCapacity", "getHeatedCoolantCapacity"},
        {"heatedCoolantNeeded", "getHeatedCoolantNeeded"},
        {"fuelCapacity", "getFuelCapacity"},
        {"wasteCapacity", "getWasteCapacity"},
        {"actualBurnRate", "getActualBurnRate"},
        {"maxBurnRate", "getMaxBurnRate"},
        {"fuelPercent", "getFuelFilledPercentage"},
        {"wastePercent", "getWasteFilledPercentage"},
        {"coolantPercent", "getCoolantFilledPercentage"},
        {"burnRate", "getBurnRate"},
        {"heatedCoolantPercent", "getHeatedCoolantFilledPercentage"}
    }

    local data, telemetryErrors, telemetryMethods = {}, {}, {}
    for _, item in ipairs(methods) do
        local key, method = item[1], item[2]
        telemetryMethods[key] = method
        local ok, value = call(self.device, method)

        if not ok then
            telemetryErrors[key] = method .. ": " .. tostring(value)
        elseif key == "status" then
            if value == true or tostring(value) == "true" then
                data.status = true
            elseif value == false or tostring(value) == "false" then
                data.status = false
            else
                telemetryErrors.status = method .. ": unexpected value"
            end
        elseif not finite(value) then
            telemetryErrors[key] = method .. ": invalid or empty response"
        else
            data[key] = value
        end
    end

    if finite(data.temperature) then
        data.temperature = data.temperature - 273.15
    end

    -- getDamagePercent returns percentage points, while the UI and safety
    -- thresholds use a 0..1 fraction. Never operate on a missing sensor value.
    if finite(data.damage) then
        data.damage = data.damage / 100
    end

    local formedOk, formed = call(self.device, "isFormed")
    telemetryMethods.formed = "isFormed"
    if not formedOk then
        telemetryErrors.formed = "isFormed: " .. tostring(formed)
    elseif formed == true or formed == false then
        data.formed = formed
    else
        telemetryErrors.formed = "isFormed: unexpected value"
    end

    -- Derived amounts are useful for diagnostics and graphs. Keep raw capacity,
    -- required amount and fill fraction as separate fields as well.
    if finite(data.fuelCapacity) and finite(data.fuelPercent) then
        data.fuelAmount = data.fuelCapacity * data.fuelPercent
        data.fuelRemaining = data.fuelAmount
    end
    if finite(data.wasteCapacity) and finite(data.wastePercent) then
        data.wasteAmount = data.wasteCapacity * data.wastePercent
        data.wasteStored = data.wasteAmount
    end
    if finite(data.coolantCapacity) and finite(data.coolantPercent) then
        data.coolantAmount = data.coolantCapacity * data.coolantPercent
        data.coolantFreeCapacity = math.max(0, data.coolantCapacity - data.coolantAmount)
    end
    if finite(data.heatedCoolantCapacity) and finite(data.heatedCoolantPercent) then
        data.heatedCoolantAmount = data.heatedCoolantCapacity * data.heatedCoolantPercent
        data.heatedCoolantFreeCapacity = math.max(
            0, data.heatedCoolantCapacity - data.heatedCoolantAmount)
    end

    data.telemetryMethods = telemetryMethods
    if next(telemetryErrors) ~= nil then
        data.telemetryErrors = telemetryErrors
    else
        self.lastGoodData = data
    end

    return data
end

function FissionReactor:getInfoData()
    local methods = {
        {"boilEfficiency", "getBoilEfficiency"},
        {"fuelAssemblies", "getFuelAssemblies"},
        {"heatCapacity", "getHeatCapacity"},
        {"width", "getWidth"},
        {"length", "getLength"},
        {"height", "getHeight"}
    }

    local result, errors = {}, {}
    if not self:isConnected() then
        return result, {"REACTOR ADAPTER DISCONNECTED"}
    end

    -- Optional readings are diagnostic only. A missing method does not
    -- invalidate the safety telemetry.
    for _, item in ipairs(methods) do
        local key, method = item[1], item[2]
        local ok, value = call(self.device, method)
        if ok and value ~= nil then
            result[key] = value
        else
            errors[#errors + 1] = method
        end
    end

    return result, errors
end

function FissionReactor:scram(reason, force)
    local wasEmergency = self.emergency == true
    if wasEmergency and force ~= true then return true end

    local ok, err = call(self.device, "scram")
    self.emergency = true
    local nextAlarm = tostring(reason or err or self.alarm or "UNKNOWN EMERGENCY")
    local changed = not wasEmergency or nextAlarm ~= self.alarm
    self.alarm = nextAlarm

    if changed and self.logger then self.logger:alarm(self.alarm) end
    if changed and self.alarmManager then self.alarmManager:trigger(self.alarm) end
    return ok, err
end

function FissionReactor:safetyStop(reason)
    self:scram(reason)
end

function FissionReactor:start()
    if self.emergency then return false, "EMERGENCY LOCK" end
    local data, err = self:getData()
    if not data then self:scram(err); return false, err end
    local ok, reason, issues = self.safety:preStart(data)
    if not ok then
        if self.logger then self.logger:warn("Reactor start blocked: " .. tostring(reason)) end
        return false, reason, issues
    end
    if data.status then return true end
    local started, startErr = call(self.device, "activate")
    if not started then self:scram("START COMMAND FAILED: " .. tostring(startErr)); return false, startErr end
    if self.logger then self.logger:info("Reactor start requested") end
    return true
end

function FissionReactor:stop()
    local ok, err = call(self.device, "scram")
    if self.logger then self.logger:info("Reactor stop requested") end
    return ok, err
end

function FissionReactor:resetAlarm()
    if not self.emergency then return true end
    local data, err = self:getData()
    if not data then return false, err end
    local ok, reason, issues = self.safety:canReset(data)
    if not ok then
        if self.logger then self.logger:warn("Emergency reset blocked: " .. tostring(reason)) end
        return false, reason, issues
    end
    self.emergency, self.alarm = false, nil
    if self.logger then self.logger:warn("Emergency latch reset by operator") end
    return true
end

function FissionReactor:setBurnRate(rate)
    if self.emergency then return false, "EMERGENCY LOCK" end
    if not finite(rate) then return false, "INVALID BURN RATE" end
    local ok, max = call(self.device, "getMaxBurnRate")
    if not ok then return false, max end
    if not finite(max) then return false, "INVALID MAX BURN RATE" end
    rate = math.max(0, math.min(max, rate))
    local setOk, err = call(self.device, "setBurnRate", rate)
    if not setOk then return false, err end
    if self.logger then self.logger:info("Burn rate set to " .. tostring(rate)) end
    return true, rate
end

function FissionReactor:changeBurnRate(delta)
    if not finite(delta) then return false, "INVALID DELTA" end
    local ok, current = call(self.device, "getBurnRate")
    if not ok then return false, current end
    return self:setBurnRate(current + delta)
end

function FissionReactor:setLimits(data)
    if type(data) ~= "table" then return false, "LIMITS MUST BE A TABLE" end
    for key, value in pairs(data) do
        if self.config[key] ~= nil then
            if not finite(value) then return false, "INVALID LIMIT: " .. key end
            if key == "maxTemperature" and value <= 0 then return false, "INVALID LIMIT: " .. key end
            if key ~= "maxTemperature" and (value < 0 or value > 1) then
                return false, "LIMIT OUT OF RANGE: " .. key
            end
            self.config[key] = value
        end
    end
    return true
end

return FissionReactor
