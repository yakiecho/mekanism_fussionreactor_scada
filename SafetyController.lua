local SafetyController = {}
SafetyController.__index = SafetyController

function SafetyController:new(reactor, logger)
    return setmetatable({ reactor = reactor, logger = logger }, self)
end

function SafetyController:check(data)
    local cfg = self.reactor.config
    if type(data) ~= "table" then return false, "NO TELEMETRY" end
    if data.formed ~= true then return false, "REACTOR NOT FORMED" end

    local required = {
        "temperature", "damage", "fuelPercent", "coolantPercent",
        "wastePercent", "maxBurnRate", "burnRate"
    }
    for _, key in ipairs(required) do
        local value = data[key]
        if type(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
            return false, "INVALID TELEMETRY: " .. key
        end
    end

    if data.temperature >= cfg.maxTemperature then return false, "HIGH TEMPERATURE" end
    if data.damage > cfg.maxDamage then return false, "REACTOR DAMAGE" end
    if data.fuelPercent <= cfg.minFuel then return false, "LOW FUEL" end
    if data.coolantPercent <= cfg.minCoolant then return false, "LOW COOLANT" end
    if data.wastePercent >= cfg.maxWaste then return false, "WASTE FULL" end
    return true
end

function SafetyController:preStart(data)
    local ok, reason = self:check(data)
    if not ok then return false, reason end
    if data.formed == false then return false, "REACTOR NOT FORMED" end
    return true
end

function SafetyController:canReset(data)
    local ok, reason = self:check(data)
    if not ok then return false, reason end
    if data.status == true then return false, "STOP REACTOR BEFORE RESET" end
    return true
end

return SafetyController
