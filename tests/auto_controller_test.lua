package.path = "./?.lua;" .. package.path

local originalClock = os.clock
os.clock = function() return 5 end

local AutoController = require("AutoController")

local function makeController(extraConfig, extraData, energy)
    local config = {
        autoEnabled = true,
        autoTargetTemperature = 650,
        autoDeadband = 15,
        autoTemperatureGain = 0.01,
        autoActionInterval = 1,
        minCoolant = 0.2,
        minFuel = 0.1,
        maxWaste = 0.9,
        autoCoolantWarn = 0.35,
        autoFuelWarn = 0.25,
        autoWasteWarn = 0.75,
        autoHeatedCoolantWarn = 0.85,
        autoHighSteamPercent = 0.85,
        autoEmergencyCoolantWarn = 0.35,
        autoEnergyMargin = 0.15,
        autoStorageHigh = 0.9,
        autoStorageLow = 0.2,
        power = {autoBalanceMekanism=false}
    }
    for key, value in pairs(extraConfig or {}) do
        if key == "power" then
            for powerKey, powerValue in pairs(value) do
                config.power[powerKey] = powerValue
            end
        else
            config[key] = value
        end
    end

    local reactor = {
        emergency = false,
        rate = 5,
        setBurnRate = function(self, rate)
            self.rate = rate
            return true, rate
        end
    }

    local outputs = {}
    local moreRed = {
        configured = function() return true end,
        setSignal = function(_, name, active)
            outputs[name] = active
            return true
        end
    }

    local controller = AutoController:new(config, reactor, nil, moreRed)
    local data = {
        status=true, formed=true, burnRate=5, maxBurnRate=10,
        temperature=650, coolantPercent=0.8, fuelPercent=0.8,
        wastePercent=0.2, heatedCoolantPercent=0.2
    }
    for key, value in pairs(extraData or {}) do data[key] = value end
    local ok, reason = controller:step(data, energy)
    return controller, reactor, outputs, ok, reason
end

-- Temperature error is converted directly into a calculated setpoint.
local tempDown, hotReactor, _, hotOk, hotReason = makeController({}, {temperature=700})
assert(hotOk and hotReason=="TEMPERATURE ABOVE TARGET")
assert(math.abs(hotReactor.rate-4.65)<0.000001)
assert(math.abs(tempDown.lastTargetRate-4.65)<0.000001)

local _, coldReactor, _, coldOk, coldReason = makeController({}, {temperature=600})
assert(coldOk and coldReason=="TEMPERATURE BELOW TARGET")
assert(math.abs(coldReactor.rate-5.35)<0.000001)

-- Low resource reserves proportionally derate the calculated target.
local _, coolantReactor, coolantOutputs, coolantOk, coolantReason =
    makeController({}, {coolantPercent=0.175})
assert(coolantOk and coolantReason=="REACTOR COOLANT LOW")
assert(math.abs(coolantReactor.rate-2.5)<0.000001)
assert(coolantOutputs.emergencyCoolant==true)

local _, reserveReactor, reserveOutputs, reserveOk, reserveReason =
    makeController({}, {}, {reserveCoolantMinimumPercent=0.175})
assert(reserveOk and reserveReason=="EMERGENCY COOLANT RESERVE LOW")
assert(math.abs(reserveReactor.rate-2.5)<0.000001)
assert(reserveOutputs.emergencyCoolant==true)

local _, fuelReactor, _, fuelOk, fuelReason =
    makeController({}, {fuelPercent=0.125})
assert(fuelOk and fuelReason=="FUEL RESERVE LOW")
assert(math.abs(fuelReactor.rate-2.5)<0.000001)

-- Reactor output buffers derate burn. Turbine steam is a working feed buffer, not reactor waste.
local _, wasteReactor, _, wasteOk, wasteReason =
    makeController({}, {wastePercent=0.875})
assert(wasteOk and wasteReason=="WASTE BUFFER HIGH")
assert(math.abs(wasteReactor.rate-2.5)<0.000001)

local _, heatedReactor, _, heatedOk, heatedReason =
    makeController({}, {heatedCoolantPercent=0.925})
assert(heatedOk and heatedReason=="HEATED COOLANT BUFFER HIGH")
assert(math.abs(heatedReactor.rate-2.5)<0.000001)

local _, steamReactor, steamOutputs, steamOk, steamReason =
    makeController({}, {}, {devices={{kind="mekanism_turbine",steamPercent=0.925}}})
assert(steamOk and steamReason=="WITHIN CONTROL BAND")
assert(math.abs(steamReactor.rate-5)<0.000001,
    "A filling turbine steam buffer must not reduce reactor burn rate")
assert(steamOutputs.steamBypass==true)

local _, fullWasteReactor, _, fullWasteOk =
    makeController({}, {wastePercent=1})
assert(fullWasteOk and fullWasteReactor.rate==0,
    "A completely full waste buffer must calculate a zero burn target")

local _, emptyCoolantReactor, _, emptyCoolantOk =
    makeController({}, {coolantPercent=0})
assert(emptyCoolantOk and emptyCoolantReactor.rate==0,
    "An empty coolant reserve must calculate a zero burn target")

-- Power balance calculates a setpoint from the measured generation/load ratio.
local _, surplusReactor, _, surplusOk, surplusReason = makeController({
    power={autoBalanceMekanism=true}
}, {}, {
    mek={
        turbineCount=1, generatorCount=1, consumerCount=1,
        production=200, consumption=100,
        storage={{chargePercent=0.95}}
    }
})
assert(surplusOk and surplusReason=="MEKANISM GENERATION EXCEEDS LOAD")
assert(math.abs(surplusReactor.rate-4)<0.000001,
    "Power surplus must ramp down gradually instead of applying the full generation/load ratio")

local _, deficitReactor, _, deficitOk, deficitReason = makeController({
    power={autoBalanceMekanism=true}
}, {}, {
    mek={
        turbineCount=1, generatorCount=1, consumerCount=1,
        production=20, consumption=100,
        storage={{chargePercent=0.1}}
    }
})
assert(deficitOk and deficitReason=="MEKANISM LOAD EXCEEDS GENERATION")
assert(deficitReactor.rate==6,
    "Power deficit must ramp up gradually instead of jumping to maximum burn rate")

local _, generatorOnlyReactor, _, generatorOnlyOk, generatorOnlyReason =
    makeController({power={autoBalanceMekanism=true}}, {}, {
        mek={
            turbineCount=0, generatorCount=1, consumerCount=1,
            production=200, consumption=100,
            storage={{chargePercent=0.95}}
        }
    })
assert(generatorOnlyOk and generatorOnlyReason=="MEKANISM GENERATION EXCEEDS LOAD")
assert(math.abs(generatorOnlyReactor.rate-4)<0.000001)

local _, idleLoadReactor, _, idleLoadOk, idleLoadReason =
    makeController({power={autoBalanceMekanism=true}}, {}, {
        mek={
            turbineCount=1, generatorCount=0, consumerCount=1,
            production=100, consumption=0,
            storage={{chargePercent=0.95}}
        }
    })
assert(idleLoadOk and idleLoadReason=="WITHIN CONTROL BAND")
assert(idleLoadReactor.rate==5,
    "Zero measured load must not force a running reactor to zero burn")

local _, unmeteredReactor, _, unmeteredOk, unmeteredReason =
    makeController({power={autoBalanceMekanism=true}}, {}, {
        mek={
            turbineCount=1, generatorCount=1,
            production=200, consumption=0
        }
    })
assert(unmeteredOk and unmeteredReason=="WITHIN CONTROL BAND")
assert(unmeteredReactor.rate==5,
    "AUTO must not infer load when there is no consumer telemetry")

local _, incompletePowerReactor, _, incompletePowerOk, incompletePowerReason =
    makeController({power={autoBalanceMekanism=true}}, {}, {
        telemetryErrors={{device="mekanism_generator",field="production",method="getProductionRate"}},
        mek={
            turbineCount=1, generatorCount=1, consumerCount=1,
            production=20, consumption=100,
            storage={{chargePercent=0.1}}
        }
    })
assert(incompletePowerOk and incompletePowerReason=="WITHIN CONTROL BAND")
assert(incompletePowerReactor.rate==5,
    "AUTO must ignore power balancing when any required Mekanism telemetry is missing")

-- Resource constraints must override a power deficit.
local _, constrainedReactor, _, constrainedOk, constrainedReason =
    makeController({power={autoBalanceMekanism=true}}, {coolantPercent=0.175}, {
        mek={
            turbineCount=1, generatorCount=1, consumerCount=1,
            production=20, consumption=100,
            storage={{chargePercent=0.1}}
        }
    })
assert(constrainedOk and constrainedReason=="REACTOR COOLANT LOW")
assert(math.abs(constrainedReactor.rate-2.5)<0.000001)

local _, stoppedReactor, _, stoppedOk, stoppedReason =
    makeController({}, {status=false})
assert(not stoppedOk and stoppedReason=="REACTOR NOT RUNNING")
assert(stoppedReactor.rate==5, "AUTO must never start or alter a stopped reactor")

os.clock = originalClock
print("AutoController tests passed")
