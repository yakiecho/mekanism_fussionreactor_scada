package.path = "./?.lua;" .. package.path

local devices = {
    pg_source = {
        power = function() return 100 end,
        rangePercentage = function() return 0.5 end,
        maxRange = function() return 200 end,
    },
    pg_load = {
        power = function() return 30 end,
        rangePercentage = function() return 0.3 end,
        maxRange = function() return 100 end,
    },
    battery = {
        energy = function() return 750 end,
        capacity = function() return 1000 end,
        chargePercentage = function() return 0.75 end,
        powerDraw = function() return 12 end,
    },
    voltage = {
        voltage = function() return 120 end,
        maxRange = function() return 240 end,
    },
    current = {
        current = function() return 4 end,
        maxRange = function() return 10 end,
    },
    meter = {
        energy = function() return 5000 end,
        maxRange = function() return 99999 end,
    },
    clutch = {
        mode = function() return "CLUTCH" end,
        load = function() return 0.65 end,
        rpm = function() return 120 end,
    },
    mek_generator = {
        getProductionRate = function() return 120 end,
        getMaxOutput = function() return 200 end,
    },
    mek_turbine = {
        dumpingMode = "IDLE",
        getProductionRate = function() return 80 end,
        getMaxProduction = function() return 100 end,
        getSteamFilledPercentage = function() return 0.92 end,
        getLastSteamInputRate = function() return 500 end,
        getFlowRate = function() return 540 end,
        getDumpingMode = function() return devices.mek_turbine.dumpingMode end,
        setDumpingMode = function(mode) devices.mek_turbine.dumpingMode = mode end,
    },
    mek_machine = {
        getEnergyUsage = function() return 60 end,
    },
    induction_matrix = {
        getLastInput = function() return 50 end,
        getLastOutput = function() return 40 end,
        getTransferCap = function() return 200 end,
    },
    mek_storage = {
        getEnergy = function() return 900 end,
        getMaxEnergy = function() return 1000 end,
        getEnergyFilledPercentage = function() return 0.9 end,
    },
    emergency_tank = {
        getFilledPercentage = function() return 0.25 end,
        getCapacity = function() return 4000 end,
        getStored = function() return {name="mekanism:water", amount=1000} end,
    },
    mek_universal_cable = {
        getBuffer = function() return 500 end,
        getCapacity = function() return 1000 end,
        getFilledPercentage = function() return 0.5 end,
    },
}

local types = {
    pg_source="powergrid_power_gauge",
    pg_load="powergrid_power_gauge",
    battery="powergrid_battery",
    voltage="powergrid_voltage_gauge",
    current="powergrid_current_gauge",
    meter="powergrid_energy_meter",
    clutch="powergrid_generator_clutch",
    mek_generator="mekanism:generators",
    mek_turbine="mekanism:industrial_turbine",
    mek_machine="mekanism:machine",
    induction_matrix="mekanism:induction_matrix",
    mek_storage="mekanism:energy_storage",
    emergency_tank="mekanism:dynamic_tank",
    mek_universal_cable="mekanism:universal_cable",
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

local PowerGridManager = require("PowerGridManager")
local manager = PowerGridManager:new({
    power = {
        gauges = {pg_source="source",pg_load="load"},
        emergencyTanks = {emergency_tank=true},
        controlledTurbines = {mek_turbine=true}
    }
})

local snapshot = manager:poll()
assert(snapshot.mek.production == 200,"Mekanism generation must include generators and turbines")
assert(snapshot.mek.generatorCount == 1)
assert(snapshot.mek.turbineCount == 1)
assert(snapshot.mek.turbineProduction == 80)
assert(snapshot.mek.consumption == 60)
local reliefOk = manager:setTurbineSteamRelief(true)
assert(reliefOk == true and devices.mek_turbine.dumpingMode == "DUMPING_EXCESS")
reliefOk = manager:setTurbineSteamRelief(false)
assert(reliefOk == true and devices.mek_turbine.dumpingMode == "IDLE",
    "steam relief must restore the turbine's original dumping mode")
assert(snapshot.mek.consumerCount == 1)
assert(#snapshot.mek.matrices == 1)
assert(#snapshot.mek.storage == 2,"Mekanism energy storage must include Universal Cable buffers")
assert(snapshot.mek.storage[1].chargePercent == 0.9 or
    snapshot.mek.storage[2].chargePercent == 0.9)
local cableStorage
for _, storage in ipairs(snapshot.mek.storage) do
    if storage.name == "mek_universal_cable" then cableStorage = storage end
end
assert(cableStorage and cableStorage.chargePercent == 0.5)

assert(snapshot.powerGrid.source == 100 and snapshot.powerGrid.sourceCount == 1)
assert(snapshot.powerGrid.load == 30 and snapshot.powerGrid.loadCount == 1)
assert(#snapshot.powerGrid.batteries == 1)
assert(snapshot.powerGrid.batteries[1].chargePercent == 0.75)
assert(snapshot.powerGrid.voltage[1].value == 120)
assert(snapshot.powerGrid.current[1].value == 4)
assert(snapshot.powerGrid.energyMeters[1].value == 5000)
assert(snapshot.powerGrid.generatorClutches[1].rpm == 120)
assert(snapshot.reserveCoolantCount == 1)
assert(snapshot.reserveCoolantMinimumPercent == 0.25)
assert(snapshot.tanks[1].emergency == true)
assert(#snapshot.devices == 14)

print("PowerGridManager tests passed")
