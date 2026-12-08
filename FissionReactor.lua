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
    obj.emergency, obj.alarm = false, nil
    obj.lastGoodData = nil
    return obj
end

function FissionReactor:isConnected()
    return peripheral.isPresent(self.name) and peripheral.wrap(self.name) ~= nil
end

function FissionReactor:getData()
    if not self:isConnected() then return nil, "REACTOR ADAPTER DISCONNECTED" end
    local methods = {
        status = "getStatus", temperature = "getTemperature", damage = "getDamagePercent",
        actualBurnRate = "getActualBurnRate", maxBurnRate = "getMaxBurnRate",
        fuelPercent = "getFuelFilledPercentage", wastePercent = "getWasteFilledPercentage",
        coolantPercent = "getCoolantFilledPercentage", burnRate = "getBurnRate",
        heatedCoolantPercent = "getHeatedCoolantFilledPercentage"
    }
    local data = {}
    for key, method in pairs(methods) do
        local ok, value = call(self.device, method)
        if not ok then return nil, value end
        if key == "status" then
            data.status = value == true or tostring(value) == "true"
        elseif not finite(value) then
            return nil, "INVALID VALUE FROM " .. method
        else
            data[key] = value
        end
    end
    data.temperature = data.temperature - 273.15
    local formedOk, formed = call(self.device, "isFormed")
    if not formedOk then return nil, formed end
    data.formed = formed == true
    self.lastGoodData = data
    return data
end

function FissionReactor:getInfoData()
    local result = {}
    for _, method in ipairs({"getBoilEfficiency", "getFuelAssemblies", "getWidth", "getLength", "getHeight"}) do
        local ok, value = call(self.device, method)
        if not ok then return nil, value end
        result[method] = value
    end
    return result
end

function FissionReactor:scram(reason)
    if self.emergency then return true end
    local ok, err = call(self.device, "scram")
    self.emergency = true
    self.alarm = tostring(reason or err or "UNKNOWN EMERGENCY")
    if self.logger then self.logger:alarm(self.alarm) end
    if self.alarmManager then self.alarmManager:trigger(self.alarm) end
    return ok, err
end

function FissionReactor:safetyStop(reason)
    self:scram(reason)
end

function FissionReactor:start()
    if self.emergency then return false, "EMERGENCY LOCK" end
    local data, err = self:getData()
    if not data then self:scram(err); return false, err end
    local SafetyController = require("SafetyController")
    local safety = SafetyController:new(self, self.logger)
    local ok, reason = safety:preStart(data)
    if not ok then return false, reason end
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
    local SafetyController = require("SafetyController")
    local safety = SafetyController:new(self, self.logger)
    local ok, reason = safety:canReset(data)
    if not ok then return false, reason end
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
