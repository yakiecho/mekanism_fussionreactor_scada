package.path = "./?.lua;" .. package.path

local clock = 10
local originalClock = os.clock
os.clock = function() return clock end

local AutoController = require("AutoController")

local function makeController(extraConfig, extraData, energy)
    local config = {
        autoEnabled=true,
        autoActionInterval=0,
        autoFilterAlpha=1,
        autoMaxChangePercent=0.20,
        autoDeadbandPercent=0,
        autoMinimumBurnPercent=0.10,
        autoCoolantWarn=0.35,
        autoFuelWarn=0.25,
        autoWasteWarn=0.75,
        autoHeatedCoolantWarn=0.85,
        autoEmergencyCoolantWarn=0.35,
        autoSteamBufferHigh=0.85,
        autoSteamBufferLow=0.25,
        autoSteamBufferTarget=0.55,
        autoSteamMargin=0.08,
        autoEnergyMargin=0.12,
        autoStorageTarget=0.70,
        autoStorageGain=0.35,
        power={autoBalanceMekanism=false}
    }
    for key, value in pairs(extraConfig or {}) do
        if key == "power" then
            for k, v in pairs(value) do config.power[k] = v end
        else
            config[key] = value
        end
    end

    local reactor = {
        emergency=false,
        rate=5,
        setBurnRate=function(self, rate)
            self.rate=rate
            return true, rate
        end
    }
    local outputs={}
    local red={
        configured=function() return true end,
        setSignal=function(_, name, active) outputs[name]=active; return true end
    }
    local controller=AutoController:new(config, reactor, nil, red)
    local data={
        status=true, formed=true, burnRate=5, maxBurnRate=10,
        coolantPercent=0.8, fuelPercent=0.8,
        wastePercent=0.2, heatedCoolantPercent=0.2
    }
    for key,value in pairs(extraData or {}) do data[key]=value end
    local ok,reason=controller:step(data,energy)
    return controller,reactor,outputs,ok,reason,data
end

-- Steam production and turbine intake determine the first demand target.
local steamController,steamReactor,_,steamOk,steamReason=makeController({}, {}, {
    mek={
        steamProduction=100,steamProductionCount=1,
        turbineSteamDemand=80,turbineSteamDemandCount=1,
        steamTelemetryValid=true,turbineCount=1,
        turbineSteamBufferPercent=0.55
    }
})
assert(steamOk and steamReason=="STEAM SUPPLY/DEMAND")
assert(math.abs(steamReactor.rate-4.32)<0.000001,
    "Steam supply surplus should reduce burn to the measured demand plus reserve margin")
assert(steamController.lastCalculation.steamProduction==100)
assert(steamController.lastCalculation.steamDemand==80)

-- A full turbine buffer must trim the setpoint, not force burn to zero.
local _,fullSteamReactor,_,fullSteamOk=makeController({}, {}, {
    mek={
        steamProduction=100,steamProductionCount=1,
        turbineSteamDemand=100,turbineSteamDemandCount=1,
        steamTelemetryValid=true,turbineCount=1,
        turbineSteamBufferPercent=1
    }
})
assert(fullSteamOk and fullSteamReactor.rate>0,
    "A full turbine buffer must never become an unconditional zero-burn command")

-- Electrical demand accounts for other generators and matrix state.
local _,powerReactor,_,powerOk,powerReason=makeController({
    power={autoBalanceMekanism=true}
}, {}, {
    mek={
        powerTelemetryValid=true,
        generatorCount=1,generatorProduction=20,
        turbineCount=1,turbineProduction=80,
        consumerCount=1,consumerValidCount=1,consumption=100,
        matrixCount=1,matrixOutput=90,
        matrices={{chargePercent=0.70}}
    }
})
assert(powerOk and powerReason=="ELECTRICAL DEMAND BALANCED")
assert(math.abs(powerReactor.rate-5.75)<0.000001,
    "AUTO should request the turbine output needed after accounting for other generators")

-- ECONOMY and PEAK must produce distinct, ordered electrical reserve targets.
local function targetForMode(mode)
    local controller=makeController({
        powerMode=mode,
        autoFilterAlpha=1,
        autoMaxChangePercent=0.20,
        power={autoBalanceMekanism=true}
    }, {}, {
        mek={
            powerTelemetryValid=true,
            generatorCount=0,generatorProduction=0,
            turbineCount=1,turbineProduction=100,
            consumerCount=1,consumerValidCount=1,consumption=100,
            matrixCount=1,matrixOutput=0,
            matrices={{chargePercent=0.70}}
        }
    })
    return controller.lastCalculation.targetRate
end
local economyTarget=targetForMode("ECONOMY")
local autoTarget=targetForMode("AUTO")
local peakTarget=targetForMode("PEAK")
assert(economyTarget < autoTarget and autoTarget < peakTarget,
    "ECONOMY must reduce the requested reserve and PEAK must increase it")

-- When steam and electrical demand disagree, AUTO must satisfy the higher
-- required setpoint. Selecting the lower candidate caps available PEAK output.
local combinedController=makeController({
    powerMode="PEAK",
    autoFilterAlpha=1,
    autoMaxChangePercent=0.20,
    autoMinimumBurnPercent=0.10,
    power={autoBalanceMekanism=true}
}, {burnRate=2,maxBurnRate=4}, {
    mek={
        steamProduction=100,steamProductionCount=1,
        turbineSteamDemand=20,turbineSteamDemandCount=1,
        steamTelemetryValid=true,turbineCount=1,
        turbineSteamBufferPercent=0.55,
        powerTelemetryValid=true,
        generatorCount=0,generatorProduction=0,
        turbineProduction=2,
        consumerCount=1,consumerValidCount=1,consumption=3.2,
        matrixCount=0,matrixOutput=0
    }
})
assert(math.abs(combinedController.lastCalculation.targetRate-4)<0.000001,
    "PEAK must raise the 2 MJ/t operating point to the 4 MJ/t electrical demand instead of accepting the lower steam target")
local modeController=AutoController:new({powerMode="AUTO"}, {
    emergency=false, setBurnRate=function() return true end
})
assert(modeController:setMode("PEAK") == true and modeController.mode=="PEAK")
assert(modeController:setMode("INVALID") == false,
    "Unknown power modes must be rejected")

-- A matrix discharge is used as a load floor when machine sensors are absent.
local _,matrixReactor,_,matrixOk=makeController({
    power={autoBalanceMekanism=true}
}, {}, {
    mek={
        powerTelemetryValid=true,
        generatorCount=0,generatorProduction=0,
        turbineCount=1,turbineProduction=100,
        consumerCount=0,consumerValidCount=0,consumption=0,
        matrixCount=1,matrixOutput=120,
        matrices={{chargePercent=0.25}}
    }
})
assert(matrixOk and matrixReactor.rate>5,
    "Matrix output and low charge must increase the requested generation")

-- Missing demand telemetry must hold the setpoint rather than invent a zero load.
local _,noDataReactor,_,noDataOk,noDataReason=makeController({
    power={autoBalanceMekanism=true}
}, {}, {
    mek={powerTelemetryValid=false,generatorCount=1,turbineCount=1}
})
assert(noDataOk and noDataReactor.rate==5)
assert(noDataReason=="NO VALID DEMAND SIGNAL")

-- Resource constraints override the calculated demand target.
local _,wasteReactor,_,wasteOk,wasteReason=makeController({}, {wastePercent=1})
assert(wasteOk and wasteReason=="WASTE BUFFER HIGH" and wasteReactor.rate==0)

local _,coolantReactor,_,coolantOk,coolantReason=makeController({}, {coolantPercent=0})
assert(coolantOk and coolantReason=="REACTOR COOLANT LOW" and coolantReactor.rate==0)

-- The slew-rate limit prevents large jumps when demand changes abruptly.
local _,limitedReactor,_,limitedOk=makeController({
    autoMaxChangePercent=0.03,
    autoFilterAlpha=1,
    power={autoBalanceMekanism=true}
}, {}, {
    mek={
        powerTelemetryValid=true,
        generatorCount=0,generatorProduction=0,
        turbineCount=1,turbineProduction=10,
        consumerCount=1,consumerValidCount=1,consumption=100,
        matrixCount=0,matrixOutput=0
    }
})
assert(limitedOk and math.abs(limitedReactor.rate-5.3)<0.000001,
    "One AUTO cycle must not change burn by more than the configured slew limit")

-- Alternating small load changes must not reverse the controller on every sample.
local jitterController,jitterReactor,_,jitterOk,_,jitterData=makeController({
    autoFilterAlpha=0.35,
    autoMaxChangePercent=0.02,
    autoDeadbandPercent=0.01,
    power={autoBalanceMekanism=true}
}, {}, {
    mek={
        powerTelemetryValid=true,
        generatorCount=0,generatorProduction=0,
        turbineCount=1,turbineProduction=100,
        consumerCount=1,consumerValidCount=1,consumption=100,
        matrixCount=0,matrixOutput=0
    }
})
assert(jitterOk)
local previousDelta=jitterReactor.rate-5
for i=1,8 do
    clock=clock+1
    jitterData.burnRate=jitterReactor.rate
    local energy={
        mek={
            powerTelemetryValid=true,
            generatorCount=0,generatorProduction=0,
            turbineCount=1,turbineProduction=100*(jitterReactor.rate/5),
            consumerCount=1,consumerValidCount=1,
            consumption=(i%2==0) and 101 or 99,
            matrixCount=0,matrixOutput=0
        }
    }
    local before=jitterReactor.rate
    local ok= jitterController:step(jitterData,energy)
    assert(ok)
    local delta=jitterReactor.rate-before
    assert(math.abs(delta)<=0.200001,
        "Filtered demand must respect the per-cycle slew limit")
    assert(not (previousDelta>0 and delta<0),
        "Small alternating load noise must not reverse the Burn Rate direction")
    if math.abs(delta)>0.000001 then previousDelta=delta end
end

os.clock=originalClock
print("Demand-based AUTO tests passed")
