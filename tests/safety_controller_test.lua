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
        temperature = 500, damage = 0, fuelPercent = 0.8,
        coolantPercent = 0.8, wastePercent = 0.1,
        maxBurnRate = 10, burnRate = 1, formed = true, status = false
    }
    for key, value in pairs(overrides or {}) do data[key] = value end
    return data
end

local ok, message = safety:check(sample())
assert(ok == true, tostring(message))

local cases = {
    {temperature=950, expected="HIGH TEMPERATURE"},
    {damage=0.01, expected="REACTOR DAMAGE"},
    {fuelPercent=0.1, expected="LOW FUEL"},
    {coolantPercent=0.2, expected="LOW COOLANT"},
    {wastePercent=0.9, expected="WASTE FULL"},
    {formed=false, expected="REACTOR NOT FORMED"},
    {temperature=0/0, expected="NO TELEMETRY RESPONSE: temperature"},
    {maxBurnRate=math.huge, expected="NO TELEMETRY RESPONSE: maxBurnRate"}
}
for _, case in ipairs(cases) do
    local result, reason = safety:check(sample(case))
    assert(result == false)
    assert(reason:find(case.expected, 1, true), "missing " .. case.expected .. ": " .. tostring(reason))
end

local allBad = sample({
    temperature=1000, damage=0.1, fuelPercent=0.05,
    coolantPercent=0.1, wastePercent=0.95
})
local allOk, allMessage, allIssues = safety:precheck(allBad)
assert(allOk == false and #allIssues == 5)
for _, expected in ipairs({"HIGH TEMPERATURE","REACTOR DAMAGE","LOW FUEL","LOW COOLANT","WASTE FULL"}) do
    assert(allMessage:find(expected, 1, true))
end

local invalid = sample({
    temperature=math.huge, damage=0.2, fuelPercent=0.05,
    coolantPercent=0.1, wastePercent=0.95
})
local invalidOk, invalidMessage, invalidIssues = safety:precheck(invalid)
assert(invalidOk == false and #invalidIssues == 5)
assert(invalidMessage:find("NO TELEMETRY RESPONSE: temperature", 1, true))
local optionalError = sample({
    telemetryErrors = {actualBurnRate = "getActualBurnRate: peripheral call failed"}
})
local optionalOk, optionalMessage = safety:check(optionalError)
assert(optionalOk == true,
    "optional diagnostic telemetry failures must not trip the reactor safety interlock")
assert(optionalMessage == nil)

assert(invalidMessage:find("REACTOR DAMAGE", 1, true))
assert(invalidMessage:find("LOW FUEL", 1, true))
assert(invalidMessage:find("LOW COOLANT", 1, true))
assert(invalidMessage:find("WASTE FULL", 1, true))

assert(safety:preStart(sample()) == true)
local startOk, startReason = safety:preStart(allBad)
assert(startOk == false and startReason:find("HIGH TEMPERATURE", 1, true))

assert(safety:canReset(sample()) == true)
local resetOk, resetReason = safety:canReset(sample({status=true}))
assert(resetOk == false and resetReason == "STOP REACTOR BEFORE RESET")

local combinedReset, combinedReason = safety:canReset(sample({
    status=true, temperature=1000, fuelPercent=0.05
}))
assert(combinedReset == false)
assert(combinedReason:find("HIGH TEMPERATURE", 1, true))
assert(combinedReason:find("LOW FUEL", 1, true))
assert(combinedReason:find("STOP REACTOR BEFORE RESET", 1, true))

print("SafetyController tests passed")
