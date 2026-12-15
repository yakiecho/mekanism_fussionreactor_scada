local SafetyController = {}
SafetyController.__index = SafetyController

local function isFinite(value)
    return type(value) == "number"
        and value == value
        and value ~= math.huge
        and value ~= -math.huge
end

local function addIssue(issues, message)
    for _, existing in ipairs(issues) do
        if existing == message then return end
    end
    issues[#issues + 1] = message
end

function SafetyController:new(reactor, logger)
    return setmetatable({
        reactor = reactor,
        logger = logger,
        lastFailure = nil
    }, self)
end

-- Returns: ok, one combined message, and the complete issue list.
function SafetyController:precheck(data, mode)
    local issues = {}
    local cfg = self.reactor.config or {}

    if type(data) ~= "table" then
        addIssue(issues, "NO TELEMETRY")
    else
        local telemetryErrors = type(data.telemetryErrors) == "table" and data.telemetryErrors or {}

        if data.formed == false then
            addIssue(issues, "REACTOR NOT FORMED")
        elseif data.formed ~= true then
            local detail = telemetryErrors.formed
            addIssue(issues, "NO TELEMETRY RESPONSE: formed" ..
                (detail and (" (" .. tostring(detail) .. ")") or ""))
        end

        if type(data.status) ~= "boolean" then
            local detail = telemetryErrors.status
            addIssue(issues, "NO TELEMETRY RESPONSE: status" ..
                (detail and (" (" .. tostring(detail) .. ")") or ""))
        end

        local required = {
            "temperature", "damage", "fuelPercent", "coolantPercent",
            "wastePercent", "maxBurnRate", "burnRate"
        }
        local requiredSet = {}
        for _, key in ipairs(required) do requiredSet[key] = true end

        local valid = {}
        for _, key in ipairs(required) do
            if not isFinite(data[key]) then
                local detail = telemetryErrors[key]
                addIssue(issues, "NO TELEMETRY RESPONSE: " .. key ..
                    (detail and (" (" .. tostring(detail) .. ")") or ""))
                valid[key] = false
            else
                valid[key] = true
            end
        end

        -- Report failed optional readings too. They do not trip the reactor
        -- interlock by themselves, but they must never disappear silently.
        local failedKeys = {}
        for key in pairs(telemetryErrors) do failedKeys[#failedKeys + 1] = key end
        table.sort(failedKeys)
        for _, key in ipairs(failedKeys) do
            if not requiredSet[key] and key ~= "status" and key ~= "formed" then
                addIssue(issues, "NO TELEMETRY RESPONSE: " .. tostring(key) ..
                    " (" .. tostring(telemetryErrors[key]) .. ")")
            end
        end

        if valid.temperature and isFinite(cfg.maxTemperature)
            and data.temperature >= cfg.maxTemperature then
            addIssue(issues, "HIGH TEMPERATURE")
        end
        if valid.damage and isFinite(cfg.maxDamage)
            and data.damage > cfg.maxDamage then
            addIssue(issues, "REACTOR DAMAGE")
        end
        if valid.fuelPercent and isFinite(cfg.minFuel)
            and data.fuelPercent <= cfg.minFuel then
            addIssue(issues, "LOW FUEL")
        end
        if valid.coolantPercent and isFinite(cfg.minCoolant)
            and data.coolantPercent <= cfg.minCoolant then
            addIssue(issues, "LOW COOLANT")
        end
        if valid.wastePercent and isFinite(cfg.maxWaste)
            and data.wastePercent >= cfg.maxWaste then
            addIssue(issues, "WASTE FULL")
        end
        if mode == "reset" and data.status == true then
            addIssue(issues, "STOP REACTOR BEFORE RESET")
        end
    end

    local ok = #issues == 0
    local message
    if not ok then
        message = table.concat(issues, "; ")
    end

    if not ok then
        if message ~= self.lastFailure and self.logger then
            self.logger:warn("Safety precheck failed: " .. message)
        end
        self.lastFailure = message
    else
        if self.lastFailure and self.logger then
            self.logger:info("Safety checks recovered")
        end
        self.lastFailure = nil
    end

    return ok, message, issues
end

function SafetyController:check(data)
    return self:precheck(data, "runtime")
end

function SafetyController:preStart(data)
    return self:precheck(data, "start")
end

function SafetyController:canReset(data)
    return self:precheck(data, "reset")
end

return SafetyController
