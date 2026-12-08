return {
    reactor = "fissionReactorLogicAdapter_0",

    maxTemperature = 950,
    maxDamage = 0,
    minFuel = 0.10,
    minCoolant = 0.20,
    maxWaste = 0.90,

    safetyInterval = 0.2,
    telemetryTimeout = 1.0,
    uiRefreshRate = 0.5,
    textScale = 1,
    burnStep = 0.1,

    autoTargetTemperature = 650,
    autoDeadband = 15,
    autoBurnStep = 0.1,
    autoInterval = 1.0,

    maxPinAttempts = 5,
    pinLockoutSeconds = 30,

    logFile = "SCADA/events.log",
    maxLogBytes = 32768,
    alarmFile = "SCADA/alarm2.dfpwm",
    alarmRepeats = 2,

    first_start = false,
    update = true,
    monitor = "monitor_1",
    debug_mode = false,
    refreshRate = 0.5,
    displays = {
        monitor_0 = "mainscada",
        top = "mainscada",
    },

    -- Replace these hashes before deploying to a public/shared computer.
    cardKey = "35a4be93635897d8338e3f3e995499c5a6b564e8c8829725ecb6459ae6671a9e",
    pin = "0ffe1abd1a08215353c233d6e009613e95eec4253832a761af28ff37ac5a150c",
}
