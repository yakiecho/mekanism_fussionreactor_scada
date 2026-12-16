return {
  -- Peripheral name of the Mekanism Fission Reactor Logic Adapter.
  reactor = "fissionReactorLogicAdapter_0",

  -- Enable calculated AUTO control immediately after SCADA starts.
  -- true = AUTO starts enabled, false = operator enables it from the monitor.
  autoEnabled = false,
  -- Coolant fill fraction at which AUTO starts reducing burn rate. Range: 0..1.
  autoCoolantWarn = 0.35,
  -- Fuel fill fraction at which AUTO starts reducing burn rate. Range: 0..1.
  autoFuelWarn = 0.25,
  -- Waste fill fraction at which AUTO starts reducing burn rate. Range: 0..1.
  autoWasteWarn = 0.75,
  -- Heated-coolant fill fraction at which AUTO starts reducing burn rate. Range: 0..1.
  autoHeatedCoolantWarn = 0.85,
  -- Turbine steam-buffer high threshold. It is evaluated with measured flow and buffer trend.
  autoHighSteamPercent = 0.85,
  autoSteamBufferHigh = 0.85,
  autoSteamBufferLow = 0.25,
  autoSteamBufferTarget = 0.55,
  autoSteamMargin = 0.08,
  -- Input smoothing, per-cycle slew limit and control deadband as fractions of max burn.
  autoFilterAlpha = 0.35,
  autoMaxChangePercent = 0.02,
  autoDeadbandPercent = 0.02,
  autoMinimumBurnPercent = 0.10,
  -- Preferred induction-matrix charge and strength of its influence on requested generation.
  autoStorageTarget = 0.70,
  autoStorageGain = 0.35,
  -- Emergency coolant tank fill fraction that activates the low-reserve interlock. Range: 0..1.
  autoEmergencyCoolantWarn = 0.35,
  -- Minimum time in seconds between AUTO setpoint changes. Range: 0.1..60.
  autoActionInterval = 2,
  -- Generation reserve above measured electrical load. Range: 0..1.
  autoEnergyMargin = 0.12,
  -- Average energy-storage charge fraction treated as high. Range: 0..1.
  autoStorageHigh = 0.90,
  -- Average energy-storage charge fraction treated as low. Range: 0..1.
  autoStorageLow = 0.20,

  -- Set true after the first-run installation wizard has completed.
  setupComplete = false,
  -- Enable the startup updater. true = check for updates, false = skip update checks.
  update = true,
  -- Update source: "jsdelivr" or "github".
  updateSource = "jsdelivr",

  -- Maximum failed PIN attempts before a temporary lockout. Range: 1..20.
  maxPinAttempts = 3,
  -- Set true after the optional system commissioning wizard has been shown.
  systemSetupPrompted = false,

  -- Safety telemetry polling interval in seconds. Smaller values react faster but poll more often.
  safetyInterval = 0.2,
  -- Maximum allowed reactor temperature in Celsius. Reaching it triggers SCRAM.
  maxTemperature = 950,
  -- Minimum allowed reactor fuel fraction. Range: 0..1.
  minFuel = 0.1,
  -- Minimum allowed reactor coolant fraction. Range: 0..1.
  minCoolant = 0.2,
  -- Monitor redraw interval in seconds. Lower values make the UI smoother and use more CPU.
  uiRefreshRate = 0.25,
  -- Maximum age of the last successful reactor poll in seconds before telemetry timeout SCRAM.
  telemetryTimeout = 2,
  -- Interval in seconds between optional reactor information polls.
  infoInterval = 5,
  -- Maximum allowed waste fill fraction. Range: 0..1.
  maxWaste = 0.9,
  -- Maximum allowed reactor damage fraction. Range: 0..1. Zero means any detected damage trips safety.
  maxDamage = 0,

  -- Per-monitor graph configuration. The table key must match a monitor peripheral name.
  graphs = {
    top = {
      -- Telemetry field names to plot. Fields are selected in the monitor setup wizard.
      fields = {
        "temperature",
        "actualBurnRate",
      },
      -- Number of historical samples to keep. Runtime limit: 30..600.
      history = 120,
      -- Time in seconds between graph samples. Minimum runtime value: 0.2.
      sampleInterval = 1,
    },
  },

  -- Monitor text scale. CC:Tweaked accepts values from 0.5 to 5.
  textScale = 0.5,
  -- Map monitor peripheral names to screen roles:
  -- "mainscada" = reactor controls, "graph" = history graphs,
  -- "sensors" = diagnostics, "reactor" = event log, "power" = Mekanism power.
  -- Omit a monitor or set its role to "unused" to leave it unassigned.
  displays = {
    top = "graph",
    monitor_0 = "mainscada",
    monitor_1 = "graph",
    monitor_3 = "sensors",
    right = "sensors",
    monitor_2 = "reactor",
    monitor_4 = "power",
  },

  -- Number of times to repeat the alarm sound. Positive integer.
  alarmRepeats = 2,
  -- Path to the DFPWM alarm sound file, relative to the computer root.
  alarmFile = "SCADA/alarm.dfpwm",
  -- Speaker peripheral name. Empty string = automatically detect a speaker.
  speaker = "",

  -- Maximum size of the active log file in bytes before rotation to logFile .. ".1".
  maxLogBytes = 32768,
  -- Path to the active event log file, relative to the computer root.
  logFile = "SCADA/events.log",

  -- AUTO control loop interval in seconds. The controller also respects autoActionInterval.
  autoInterval = 1,
  -- MainSCADA manual burn-rate adjustment step in mB/t. Cycle it from the monitor.
  -- Supported UI steps: 1, 2, 5, 10, 20 and 50. Must be positive.
  burnStep = 1,

  -- SHA-256 digest of the operator PIN. Change it through the system setup UI, not as plain text.
  pin = "c4876de490dcf38b74d6c0d4f120cf01126c3d6a3a49b93ec81caae38ea1497e",
  -- Global power profile: AUTO, ECONOMY or PEAK.
  powerMode = "AUTO",

  -- Optional authenticated CC:Tweaked rednet remote control.
  -- Use the same random token on the SCADA and trusted remote computers.
  remote = {
    enabled = false,
    protocol = "mekanism_scada_remote",
    token = "",
  },

  -- Optional Discord-compatible webhook notifications.
  notifications = {
    enabled = false,
    webhookUrl = "",
    minInterval = 10,
    etaWarningSeconds = 300,
  },

  -- Mekanism power network and reserve configuration.
  power = {
    -- Mekanism peripheral scan interval in seconds.
    sampleInterval = 1,
    -- Map of emergency coolant tank peripheral names to true/false.
    -- Only entries set to true contribute to the emergency coolant reserve.
    emergencyTanks = {},
    -- Map of Mekanism turbine peripheral names to true/false.
    -- Only selected turbines are controlled by automatic steam relief.
    controlledTurbines = {},
    -- Enable AUTO balancing from measured Mekanism generation, load and storage.
    autoBalanceMekanism = true,
    -- Enable automatic turbine steam relief when a selected turbine exceeds autoHighSteamPercent.
    autoSteamRelief = false,
  },

  -- More Red redstone output mapping. Keys are SCADA signal names; values identify configured output channels.
  moreRed = {
    outputs = {},
  },

  -- CC: Keycards access configuration.
  keycards = {
    -- Enable RFID card authentication alongside the operator PIN. true/false.
    enabled = true,
    -- CC: Keycards encoder peripheral name.
    encoder = "card_encoder_0",
    -- RFID reader peripheral name. Empty string = accept scans from any reader.
    reader = "front",
    -- Bind issued credentials to a player identity when supported. true/false.
    bindToPlayer = false,
    -- RFID reader access pulse duration in seconds. Runtime range: 1..10.
    accessSeconds = 3,
  },

  -- Temporary PIN lockout duration in seconds after maxPinAttempts failures.
  pinLockoutSeconds = 30,

  -- Duration of the startup LOADING screen on every configured monitor, in seconds.
  loadingScreenSeconds = 1.5,
}