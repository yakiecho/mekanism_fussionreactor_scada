package.path = "./?.lua;" .. package.path

local turbineMode = "IDLE"
local turbineSteamFill = 0.92
local matrixCharge = 0.50
local testClock = 0
local originalClock = os.clock
os.clock = function() return testClock end

local devices = {
    mekanism_generator = {
        getProductionRate = function() return 120 end,
        getMaxOutput = function() return 200 end,
    },
    mekanism_gas_generator = {
        getProductionRate = function() return 40 end,
        getMaxOutput = function() return 80 end,
    },
    mekanism_turbine = {
        getProductionRate = function() return 80 end,
        getMaxProduction = function() return 100 end,
        getSteam = function() return 920 end,
        getSteamCapacity = function() return 1000 end,
        getSteamFilledPercentage = function() return turbineSteamFill end,
        getEnergy = function() return 200 end,
        getMaxEnergy = function() return 1000 end,
        getEnergyFilledPercentage = function() return 0.2 end,
        getLastSteamInputRate = function() return 500 end,
        getFlowRate = function() return 540 end,
        getDumpingMode = function() return turbineMode end,
        setDumpingMode = function(mode) turbineMode = mode end,
    },
    mekanism_machine = {
        getEnergyUsage = function() return 60 end,
    },
    mekanism_machine_without_usage_api = {
        getComparatorLevel = function() return 7 end,
    },
    inductionPort_0 = {
        getLastInput = function() return 50 end,
        getLastOutput = function() return 40 end,
        getTransferCap = function() return 200 end,
        getEnergy = function() return matrixCharge * 1000 end,
        getMaxEnergy = function() return 1000 end,
        getEnergyFilledPercentage = function() return matrixCharge end,
        getMode = function() return false end,
    },
    reinforcedInductionPort_0 = { getMode = function() return true end },
    turbineValve_0 = {
        getProductionRate = function() return 80 end,
        getMaxProduction = function() return 100 end,
        getSteamFilledPercentage = function() return 0.92 end,
        getLastSteamInputRate = function() return 500 end,
        getFlowRate = function() return 540 end,
        getMaxFlowRate = function() return 600 end,
        getDumpingMode = function() return turbineMode end,
        setDumpingMode = function(mode) turbineMode = mode end,
    },
    fissionReactorLogicAdapter_0 = {
        getHeatedCoolantFilledPercentage = function() return 0.35 end,
        getCooledCoolantFilledPercentage = function() return 0.65 end,
        getTemperature = function() return 850 end,
        getBurnRate = function() return 5 end,
    },
    boilerValve_0 = {
        getBoilRate = function() return 120 end,
        getBoilCapacity = function() return 200 end,
        getWaterFilledPercentage = function() return 0.75 end,
        getHeatedCoolantFilledPercentage = function() return 0.4 end,
        getCooledCoolantFilledPercentage = function() return 0.8 end,
        getSteamFilledPercentage = function() return 0.6 end,
        getTemperature = function() return 420 end,
        getMaxBoilRate = function() return 150 end,
        getSuperheaters = function() return 4 end,
    },
    mekanism_storage = {
        getEnergy = function() return 900 end,
        getMaxEnergy = function() return 1000 end,
        getEnergyFilledPercentage = function() return 0.9 end,
    },
    emergency_tank = {
        getFilledPercentage = function() return 0.25 end,
        getCapacity = function() return 4000 end,
        getStored = function() return {name="mekanism:water", amount=1000} end,
    },
    mekanism_universal_cable = {
        getBuffer = function() return 500 end,
        getCapacity = function() return 1000 end,
        getFilledPercentage = function() return 0.5 end,
    },

    -- These expose similar method names but belong to other mods and must be ignored.
    create_turbine = {
        getProductionRate = function() return 9999 end,
        getSteamFilledPercentage = function() return 0.99 end,
        getDumpingMode = function() return "IDLE" end,
        setDumpingMode = function() error("Create turbine must never be controlled") end,
    },
    other_mod_tank = {
        getFilledPercentage = function() return 0.01 end,
        getCapacity = function() return 100 end,
        getStored = function() return {name="other:fluid", amount=1} end,
    },
}

local types = {
    mekanism_generator = "mekanism:generator",
    mekanism_gas_generator = "mekanismgenerators:gas_generator",
    mekanism_turbine = "advancedperipherals:mekanism_turbine",
    mekanism_machine = "mekanism:combiner",
    mekanism_machine_without_usage_api = "mekanism:machine",
    inductionPort_0 = "mekanism:induction_port",
    reinforcedInductionPort_0 = "mekanism:reinforced_induction_port",
    turbineValve_0 = "mekanismgenerators:turbine_valve",
    boilerValve_0 = "mekanism:boiler_valve",
    fissionReactorLogicAdapter_0 = "mekanism:fission_reactor_logic_adapter",
    mekanism_storage = "mekanism:energy_storage",
    emergency_tank = "mekanism:dynamic_tank",
    mekanism_universal_cable = "mekanism:universal_cable",
    create_turbine = "create:steam_engine",
    other_mod_tank = "othermod:fluid_tank",
}

peripheral = {
    getNames = function()
        local names = {}
        for name in pairs(devices) do names[#names + 1] = name end
        table.sort(names)
        return names
    end,
    getType = function(name) return types[name] end,
    wrap = function(name) return devices[name] end,
}

local MekanismPowerManager = require("MekanismPowerManager")
local config = {
    power = {
        emergencyTanks = {emergency_tank=true},
        controlledTurbines = {mekanism_turbine=true},
    }
}
local manager = MekanismPowerManager:new(config)

local snapshot = manager:poll()
assert(snapshot.mek.production == 320,
    "only Mekanism generators and turbines must contribute to production")
assert(snapshot.mek.generatorCount == 2)
assert(snapshot.mek.turbineCount == 2)
assert(snapshot.mek.turbineProduction == 160)
assert(snapshot.devices[1] ~= nil)
local turbine
for _, device in ipairs(snapshot.devices) do
    if device.name == "mekanism_turbine" then turbine = device break end
end
assert(turbine and turbine.kind == "mekanism_turbine",
    "Advanced Peripherals turbine wrappers must be detected by their method signature")
assert(turbine.steamAmount == 920 and turbine.steamCapacity == 1000)
assert(turbine.energy == 200 and turbine.energyCapacity == 1000 and turbine.energyPercent == 0.2)
assert(snapshot.mek.consumption == 60)
assert(snapshot.mek.consumerCount == 1)
assert(snapshot.mek.consumerValidCount == 1)
assert(snapshot.mek.steamProduction == 120)
assert(snapshot.mek.steamProductionCount == 1)
assert(snapshot.mek.turbineSteamDemand == 1000)
assert(snapshot.mek.turbineSteamDemandCount == 2)
assert(snapshot.mek.steamTelemetryValid == true)
assert(snapshot.mek.powerTelemetryValid == true)
assert(#snapshot.mek.matrices == 1)
assert(snapshot.mek.matrices[1].name == "inductionPort_0")
assert(snapshot.mek.boilerCount == 1,
    "reactor adapters must not be misclassified as thermoelectric boilers")
assert(snapshot.mek.boilers[1].name == "boilerValve_0")
for _, issue in ipairs(snapshot.telemetryErrors or {}) do
    assert(issue.device ~= "fissionReactorLogicAdapter_0",
        "reactor adapter coolant telemetry must not trigger boiler API errors")
end
assert(snapshot.mek.boilers[1].boilRate == 120)
assert(snapshot.mek.boilers[1].waterPercent == 0.75)
assert(snapshot.mek.matrixInput == 50)
assert(snapshot.mek.matrixOutput == 40)
assert(snapshot.mek.matrixTransferCap == 200)
assert(snapshot.mek.matrixCount == 1)
assert(#snapshot.mek.storage == 2,
    "Mekanism energy storage must include Universal Cable buffers")

local storagePercentages = {}
for _, storage in ipairs(snapshot.mek.storage) do
    storagePercentages[storage.name] = storage.chargePercent
end
assert(storagePercentages.mekanism_storage == 0.9)
assert(storagePercentages.mekanism_universal_cable == 0.5)

assert(snapshot.reserveCoolantCount == 1)
assert(snapshot.reserveCoolantMinimumPercent == 0.25)
assert(#snapshot.tanks == 1 and snapshot.tanks[1].emergency == true)
assert(#snapshot.devices == 13,
    "non-Mekanism peripherals must not appear in the Mekanism inventory")
assert(snapshot.powerGrid == nil,
    "the snapshot must not expose the removed Create Power Grid subsystem")
assert(#(snapshot.bufferEstimates or {}) == 0,
    "first telemetry sample must not invent a fill ETA")

testClock = 10
turbineSteamFill = 0.94
matrixCharge = 0.60
snapshot = manager:poll()
local turbineSteamEta, matrixEta
for _, estimate in ipairs(snapshot.bufferEstimates or {}) do
    if estimate.device == "mekanism_turbine" and estimate.kind == "steam" then
        turbineSteamEta = estimate.etaSeconds
    elseif estimate.device == "inductionPort_0" and estimate.kind == "matrix" then
        matrixEta = estimate.etaSeconds
    end
end
assert(turbineSteamEta == nil,
    "turbine steam ETA must not be exposed as a FULL IN STEAM prediction")
assert(matrixEta and math.abs(matrixEta - 40) < 0.1,
    "induction matrix ETA must use the observed charge increase")
local currentTurbine, currentMatrix
for _, device in ipairs(snapshot.devices) do
    if device.name == "mekanism_turbine" then currentTurbine = device end
    if device.name == "inductionPort_0" then currentMatrix = device end
end
assert(currentTurbine and currentTurbine.fillEtaSeconds == nil,
    "turbine records must not expose a steam fill ETA")
assert(currentMatrix and currentMatrix.fillEtaSeconds
    and math.abs(currentMatrix.fillEtaSeconds - 40) < 0.1,
    "matrix record must expose its charge ETA")

local reliefOk = manager:setTurbineSteamRelief(true)
assert(reliefOk == true and turbineMode == "DUMPING_EXCESS")
assert(manager.steamReliefActive == true)

-- A deselected turbine must still be restored from its tracked original mode.
config.power.controlledTurbines.mekanism_turbine = nil
reliefOk = manager:setTurbineSteamRelief(false)
assert(reliefOk == true and turbineMode == "IDLE",
    "steam relief must restore the original mode even after deselection")
assert(manager.steamReliefActive == false)

-- A known generator with a failed production API must report the exact device and field.
devices.mekanism_generator.getProductionRate = nil
snapshot = manager:poll()
local foundGeneratorError = false
for _, issue in ipairs(snapshot.telemetryErrors or {}) do
    if issue.device == "mekanism_generator" and issue.field == "production"
        and issue.method == "getProductionRate" then
        foundGeneratorError = true
    end
end
assert(foundGeneratorError, "missing generator telemetry must identify the peripheral and method")

os.clock = originalClock
print("MekanismPowerManager tests passed")
