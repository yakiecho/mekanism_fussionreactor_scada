return {
    reactor = "fissionReactorLogicAdapter_0",

    maxTemperature = 950,
    maxDamage = 0,
    minFuel = 0.10,
    minCoolant = 0.20,
    maxWaste = 0.90,

    safetyInterval = 0.2,
    telemetryTimeout = 1.0,
    uiRefreshRate = 0.25,
    textScale = 0.5,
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

    -- Existing setup_scenario wizard handles first-run display assignment.
    first_start = false,
    setupComplete = false,

    -- Assign roles in setup_scenario. Supported: mainscada, graph, sensors, reactor.
    displays = {
        monitor_0 = "mainscada",
        top = "graph",
        right = "sensors",
    },

    -- Per-monitor graph options. Fields are independently configurable.
    graphs = {
        top = {
            fields = {"temperature", "burnRate"},
            history = 120,
            sampleInterval = 1,
        },
    },

    cardKey = "35a4be93635897d8338e3f3e995499c5a6b564e8c8829725ecb6459ae6671a9e",
    pin = "0ffe1abd1a08215353c233d6e009613e95eec4253832a761af28ff37ac5a150c",
}
