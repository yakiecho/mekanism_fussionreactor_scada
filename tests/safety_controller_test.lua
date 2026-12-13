package.path = "./?.lua;" .. package.path

local SafetyController = require("SafetyController")

local reactor = {
    config = {
        maxTemperature = 950,
        maxDamage = 0,
        minFuel = 0.1,
        minCoolant = 0.2,
        maxWaste = 0.9
    }
}
local safety = SafetyController:new(reactor)

local function sample(overrides)
    local data = {
        temperature = 500,
        damage = 0,
        fuelPercent = 0.8,
        coolantPercent = 0.8,
        wastePercent = 0.1,
        maxBurnRate = 10,
        burnRate = 1,
        formed = true,
        status = false
    }
    for key, value in pairs(overrides or {}) do data[key] = value end
    return data
end

local ok, reason = safety:check(sample())
assert(ok == true, tostring(reason))

local cases = {
    { temperature = 950, expected = "HIGH TEMPERATURE" },
    { damage = 0.01, expected = "REACTOR DAMAGE" },
    { fuelPercent = 0.1, expected = "LOW FUEL" },
    { coolantPercent = 0.2, expected = "LOW COOLANT" },
    { wastePercent = 0.9, expected = "WASTE FULL" },
    { formed = false, expected = "REACTOR NOT FORMED" },
    { temperature = 0/0, expected = "INVALID TELEMETRY: temperature" },
    { maxBurnRate = math.huge, expected = "INVALID TELEMETRY: maxBurnRate" }
}

for _, case in ipairs(cases) do
    local result, message = safety:check(sample(case))
    assert(result == false, "expected safety trip")
    assert(message == case.expected, "expected " .. case.expected .. ", got " .. tostring(message))
end

local valid = sample()
local startOk = safety:preStart(valid)
assert(startOk == true)

local invalidStart, invalidReason = safety:preStart(sample({ formed = false }))
assert(invalidStart == false and invalidReason == "REACTOR NOT FORMED")

local resetOk = safety:canReset(sample())
assert(resetOk == true)

local runningReset, runningReason = safety:canReset(sample({ status = true }))
assert(runningReset == false and runningReason == "STOP REACTOR BEFORE RESET")

print("SafetyController tests passed")
