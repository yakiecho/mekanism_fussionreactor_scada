package.path = "./?.lua;" .. package.path

local device = {
    getStatus = function() return true end,
    getTemperature = function() return 373.15 end,
    -- getDamagePercent intentionally absent to simulate a disconnected telemetry method.
    getCoolantCapacity = function() return 1000 end,
    getCoolantNeeded = function() return 250 end,
    getHeatedCoolantCapacity = function() return 1000 end,
    getHeatedCoolantNeeded = function() return 750 end,
    getFuelCapacity = function() return 500 end,
    getWasteCapacity = function() return 600 end,
    getActualBurnRate = function() return 2.5 end,
    getMaxBurnRate = function() return 10 end,
    getFuelFilledPercentage = function() return 0.8 end,
    getWasteFilledPercentage = function() return 0.25 end,
    getCoolantFilledPercentage = function() return 0.75 end,
    getBurnRate = function() return 3 end,
    getHeatedCoolantFilledPercentage = function() return 0.25 end,
    isFormed = function() return true end,
}

peripheral = {
    isPresent = function(name) return name == "reactor_adapter" end,
    wrap = function(name) if name == "reactor_adapter" then return device end end,
}

local FissionReactor = require("FissionReactor")
local reactor = FissionReactor:new({reactor="reactor_adapter"})
local data, err = reactor:getData()
assert(type(data) == "table", tostring(err))
assert(data.temperature == 100)
assert(data.status == true and data.formed == true)
assert(data.damage == nil, "missing damage telemetry must remain nil")
assert(data.telemetryErrors.damage:find("getDamagePercent", 1, true),
    "the error must name the missing peripheral method")
assert(data.fuelAmount == 400)
assert(data.wasteAmount == 150)
assert(data.coolantAmount == 750)
assert(data.heatedCoolantAmount == 250)
assert(data.coolantFreeCapacity == 250)
assert(data.heatedCoolantFreeCapacity == 750)

local SafetyController = require("SafetyController")
local safety = SafetyController:new(reactor)
local ok, reason = safety:check(data)
assert(ok == false)
assert(reason:find("damage", 1, true))
assert(reason:find("getDamagePercent", 1, true))

print("Reactor telemetry tests passed")
