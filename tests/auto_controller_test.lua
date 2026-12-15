package.path = "./?.lua;" .. package.path

local originalClock = os.clock
os.clock = function() return 5 end

local AutoController = require("AutoController")

local function makeController(extraConfig, extraData, energy)
    local config = {
        autoEnabled = true,
        autoTargetTemperature = 650,
        autoDeadband = 15,
        autoBurnStep = 0.1,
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
    for key,value in pairs(extraConfig or {}) do config[key] = value end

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
        configured = function(_, name) return true end,
        setSignal = function(_, name, active)
            outputs[name] = active
            return true
        end
    }

    local controller = AutoController:new(config, reactor, nil, moreRed)
    local data = {
        status=true,formed=true,burnRate=5,maxBurnRate=10,
        temperature=650,coolantPercent=0.8,fuelPercent=0.8,
        wastePercent=0.2,heatedCoolantPercent=0.2
    }
    for key,value in pairs(extraData or {}) do data[key] = value end
    local ok,reason = controller:step(data, energy)
    return controller,reactor,outputs,ok,reason
end

local _,reactor,_,ok,reason = makeController({}, {coolantPercent=0.2})
assert(ok and reason=="REACTOR COOLANT LOW")
assert(math.abs(reactor.rate-4.9)<0.000001)

local _,steamReactor,steamOutputs,steamOk,steamReason = makeController({}, {}, {
    devices={{kind="mekanism_turbine",steamPercent=0.95}}
})
assert(steamOk and steamReason=="TURBINE STEAM BUFFER HIGH")
assert(math.abs(steamReactor.rate-4.9)<0.000001)
assert(steamOutputs.steamBypass==true)

local _,reserveReactor,reserveOutputs,reserveOk,reserveReason = makeController({}, {}, {
    reserveCoolantMinimumPercent=0.2
})
assert(reserveOk and reserveReason=="EMERGENCY COOLANT RESERVE LOW")
assert(math.abs(reserveReactor.rate-4.9)<0.000001)
assert(reserveOutputs.emergencyCoolant==true)

local _,surplusReactor,_,surplusOk,surplusReason = makeController({
    power={autoBalanceMekanism=true}
}, {}, {
    mek={
        turbineCount=1,generatorCount=1,consumerCount=1,
        production=200,consumption=100,
        storage={{chargePercent=0.95}}
    }
})
assert(surplusOk and surplusReason=="MEKANISM GENERATION EXCEEDS LOAD")
assert(math.abs(surplusReactor.rate-4.9)<0.000001)

local _,deficitReactor,_,deficitOk,deficitReason = makeController({
    power={autoBalanceMekanism=true}
}, {}, {
    mek={
        turbineCount=1,generatorCount=1,consumerCount=1,
        production=20,consumption=100,
        storage={{chargePercent=0.1}}
    }
})
assert(deficitOk and deficitReason=="MEKANISM LOAD EXCEEDS GENERATION")
assert(math.abs(deficitReactor.rate-5.1)<0.000001)

local _,generatorOnlyReactor,_,generatorOnlyOk,generatorOnlyReason = makeController({
    power={autoBalanceMekanism=true}
}, {}, {
    mek={
        turbineCount=0,generatorCount=1,consumerCount=1,
        production=200,consumption=100,
        storage={{chargePercent=0.95}}
    }
})
assert(generatorOnlyOk and generatorOnlyReason=="MEKANISM GENERATION EXCEEDS LOAD",
    "Mekanism generators must support balancing even without an Industrial Turbine")
assert(math.abs(generatorOnlyReactor.rate-4.9)<0.000001)

local _,unmeteredReactor,_,unmeteredOk,unmeteredReason = makeController({
    power={autoBalanceMekanism=true}
}, {}, {
    mek={
        turbineCount=1,generatorCount=1,
        production=200,consumption=0,
        storage={{chargePercent=0.95}}
    }
})
assert(unmeteredOk and unmeteredReason=="WITHIN CONTROL BAND",
    "AUTO must not infer excess generation when no machine-load telemetry is available")
assert(unmeteredReactor.rate==5)

local _,hotReactor,_,hotOk,hotReason = makeController({}, {temperature=700})
assert(hotOk and hotReason=="TEMPERATURE ABOVE TARGET")
assert(math.abs(hotReactor.rate-4.9)<0.000001)

local _,stoppedReactor,_,stoppedOk,stoppedReason = makeController({}, {status=false})
assert(not stoppedOk and stoppedReason=="REACTOR NOT RUNNING")
assert(stoppedReactor.rate==5,"AUTO must never start or alter a stopped reactor")

os.clock = originalClock
print("AutoController tests passed")
