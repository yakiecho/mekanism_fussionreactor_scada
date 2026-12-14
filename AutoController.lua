local AutoController = {}
AutoController.__index = AutoController

function AutoController:new(config, reactor, logger)
    return setmetatable({
        config = config,
        reactor = reactor,
        logger = logger,
        enabled = config.autoEnabled == true,
        lastAction = 0
    }, self)
end

function AutoController:setEnabled(value)
    self.enabled = value == true
    if self.logger then self.logger:info("Automatic burn control " .. (self.enabled and "enabled" or "disabled")) end
    return self.enabled
end

function AutoController:step(data)
    if not self.enabled or self.reactor.emergency then return false, "AUTO DISABLED" end
    if type(data) ~= "table" or data.status ~= true or data.formed ~= true then
        return false, "REACTOR NOT RUNNING"
    end

    local target = self.config.autoTargetTemperature or 650
    local deadband = self.config.autoDeadband or 15
    local step = self.config.autoBurnStep or 0.1
    if type(data.temperature) ~= "number" or type(data.burnRate) ~= "number" then
        return false, "INVALID TELEMETRY"
    end

    local delta = 0
    if data.temperature > target + deadband then
        delta = -step
    elseif data.temperature < target - deadband then
        delta = step
    end
    if delta == 0 then return true, "WITHIN DEADBAND" end

    local ok, result = self.reactor:changeBurnRate(delta)
    if ok and self.logger then
        self.logger:info(string.format("AUTO adjusted burn rate by %.3f; temperature %.1f C", delta, data.temperature))
    end
    return ok, result
end

return AutoController
