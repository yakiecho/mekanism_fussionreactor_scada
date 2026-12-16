# Mekanism power telemetry, AUTO and More Red

The power monitor and peripheral inventory read Mekanism and Mekanism Generators devices exposed to CC:Tweaked through wired modems. Other mod namespaces are ignored, even when their peripherals expose methods with similar names. The display is a logical summary of reported values. It does not map physical cable routes or prove that two blocks share the same network.

## Physical connection points\n\nFor multiblock structures, attach the CC:Tweaked wired modem to a functional port or valve, not to casing: use an Induction Port (`inductionPort_0`), Industrial Turbine Valve (`turbineValve_0`) or Thermoelectric Boiler Valve (`boilerValve_0`). The exact peripheral name receives a numeric suffix on the wired network. `reinforcedInductionPort_0` is also recognized as an induction port. Its telemetry depends on the Mekanism/Mekanism Extras version. If it exposes only `getMode` and `setMode`, SCADA lists the port but does not invent matrix readings.\n\n## Configure the Mekanism power display

1. Run `/SCADA/setup_scenario/monitor_setup.lua`.
2. Assign one monitor the `Power distribution` role.
3. Open `PWR CFG` to scan connected Mekanism peripherals.
4. Select an Industrial Turbine to allow or deny SCADA steam-relief control.
5. Mark Mekanism tanks as emergency coolant reserves when they feed the reserve loop.
6. Save the configuration.

The scanner accepts the `mekanism:` and `mekanismgenerators:` peripheral namespaces. It reads the exposed ComputerCraft methods from formed multiblocks through their ports and valves, including:

- Mekanism Generators: `getProductionRate()` and `getMaxOutput()`.
- Industrial Turbine Valve: `getProductionRate()`, `getSteamFilledPercentage()`, `getLastSteamInputRate()`, `getFlowRate()`, `getMaxFlowRate()`, `getDumpingMode()` and `setDumpingMode()`.\n- Thermoelectric Boiler Valve: `getBoilRate()`, `getBoilCapacity()`, `getWaterFilledPercentage()`, `getHeatedCoolantFilledPercentage()`, `getCooledCoolantFilledPercentage()`, `getSteamFilledPercentage()`, `getTemperature()`, `getMaxBoilRate()` and `getSuperheaters()`.\n- Induction Port: formed-matrix telemetry such as `getLastInput()`, `getLastOutput()` and `getTransferCap()` when exposed by the installed Mekanism version.
- Mekanism machines: `getEnergyUsage()`.
- Induction Matrix: `getLastInput()`, `getLastOutput()` and `getTransferCap()`.
- Mekanism energy storage and Universal Cable: `getEnergy()`, `getMaxEnergy()`, `getEnergyFilledPercentage()`, or the cable buffer methods when exposed.
- Mekanism fluid and chemical tanks/pipes: `getFluid()`, `getStored()`, `getFilledPercentage()` and `getCapacity()` when exposed.

The exact devices and readings depend on the block's ComputerCraft peripheral methods and whether it is attached to the computer's wired network. An attached Mekanism port/valve without supported telemetry methods still appears in the inventory with its detected role. Casing blocks are not valid connection points for these multiblock APIs.

## AUTO behaviour

AUTO controls the running reactor from measured production and demand across the Reactor -> Boiler -> Turbine -> Induction Matrix -> Consumers chain. It does not use reactor temperature as its normal setpoint controller. Temperature remains a separate safety interlock in SafetyController.

Each control cycle builds a demand estimate from:

- Boiler steam production, summed from `getBoilRate()`.
- Turbine steam intake, using `getLastSteamInputRate()` or `getFlowRate()` when exposed.
- Turbine steam-buffer fill, weighted by buffer capacity. Fill is a trim signal, not a command to stop the reactor.
- Electrical generation from Mekanism Generators and turbines.
- Machine load from peripherals that expose `getEnergyUsage()`.
- Induction Matrix output as a measured load floor when machine-level sensors are unavailable.
- Matrix and storage charge, used to bias the desired generation toward the configured charge target.
- Reactor fuel, coolant, heated-coolant and waste reserves.

The controller filters measured values with an exponential moving average. It uses a deadband, a minimum interval between setpoint changes and a configurable slew limit. A single telemetry fluctuation therefore cannot cause a large Burn Rate jump. Steam and electrical demand produce separate candidate setpoints. The more restrictive valid production-chain demand wins. Resource constraints are applied last and always override demand.

AUTO does not interpret a full turbine steam buffer as a zero-burn command. It compares steam production with turbine intake and uses buffer level to trim the calculated target. If flow APIs are unavailable, it only reacts to a sustained buffer trend. Missing demand telemetry causes AUTO to hold its current setpoint rather than assume that demand is zero.

Electrical balancing estimates the required turbine output after subtracting other generator output. It uses the greater of valid machine load and Induction Matrix output to avoid double counting. Matrix charge adjusts the target toward `autoStorageTarget`. When electrical or steam telemetry is unavailable, that subsystem is excluded from the calculation.

The normal demand target respects `autoMinimumBurnPercent`. A resource limit can reduce the target below this floor, including to zero when a monitored resource is exhausted. AUTO never starts a stopped reactor. It only changes the burn-rate setpoint of a reactor already running under SCADA control.

Key settings in `config.lua`:

| Setting | Default | Meaning |
|---|---:|---|
| `autoSteamBufferHigh` | 0.85 | High turbine steam-buffer threshold |
| `autoSteamBufferLow` | 0.25 | Low turbine steam-buffer threshold |
| `autoSteamBufferTarget` | 0.55 | Preferred turbine steam-buffer fill |
| `autoSteamMargin` | 0.08 | Steam production reserve above measured intake |
| `autoEnergyMargin` | 0.12 | Electrical generation reserve above measured load |
| `autoStorageTarget` | 0.70 | Preferred average matrix/storage charge |
| `autoStorageGain` | 0.35 | Influence of storage charge on requested generation |
| `autoFilterAlpha` | 0.25 | Input smoothing factor. Higher values react faster |
| `autoMaxChangePercent` | 0.03 | Maximum Burn Rate change per control cycle, as a fraction of max rate |
| `autoDeadbandPercent` | 0.02 | Ignore target differences smaller than this fraction of max rate |
| `autoMinimumBurnPercent` | 0.10 | Minimum normal demand target as a fraction of max rate |
| `autoActionInterval` | 2 | Minimum seconds between setpoint changes |
| `autoCoolantWarn` | 0.35 | Coolant threshold for proportional derating |
| `autoFuelWarn` | 0.25 | Fuel threshold for proportional derating |
| `autoWasteWarn` | 0.75 | Waste threshold for proportional derating |
| `autoHeatedCoolantWarn` | 0.85 | Heated-coolant threshold for proportional derating |
| `autoEmergencyCoolantWarn` | 0.35 | External reserve threshold |

Percent settings use the range 0.0 to 1.0. AUTO checks demand once per `autoInterval`. It changes the setpoint no faster than the configured action interval and slew limit.

## Mekanism Industrial Turbine steam relief

The power setup scans Mekanism Industrial Turbines and lets you mark each turbine that SCADA is allowed to control. The separate `STEAM` option enables automatic relief for those selected devices.

When a selected turbine's steam buffer reaches `autoHighSteamPercent`, SCADA calls the Mekanism ComputerCraft method `setDumpingMode("DUMPING_EXCESS")`. When the buffer falls below the threshold, SCADA restores the dumping mode read before the override. If the original mode cannot be read, SCADA refuses to change that turbine. Previously controlled turbines are tracked so changing their selection does not leave them in `DUMPING_EXCESS`.

This lets a configured Mekanism turbine relieve excess steam. It is not a reactor shutdown command and does not replace SCRAM. The reactor is still stopped through its Fission Reactor Logic Adapter. If the SCADA computer stops while a turbine is in `DUMPING_EXCESS`, the turbine retains that mode until it is changed again; check its mode after an unexpected computer shutdown.

## More Red outputs

The setup wizard can map three logical signals to More Red bundled redstone outputs:

- `emergencyStop`: active while SCADA has an emergency latch or telemetry failure.
- `emergencyCoolant`: active during a reactor coolant warning, low configured reserve or emergency.
- `steamBypass`: active when an attached Mekanism Industrial Turbine reports a high steam buffer.

Each signal has a side, color channel and active-high/active-low polarity. The controller preserves unrelated bundled-redstone channels and changes only the assigned color. More Red is used only as a redstone output bridge; it is not scanned as a generator, turbine or power network.

These signals do not move fluids by themselves. Connect the selected More Red channel to a Mekanism redstone-controlled pump or valve in your build. In particular, wire `emergencyCoolant` to the pump or valve that feeds the reserve tank into the reactor coolant loop, and wire `steamBypass` to a valve that routes excess steam to the destination you designed.

A More Red signal is not a substitute for the Fission Reactor Logic Adapter's native `scram()` command. SCADA uses the adapter for reactor SCRAM and uses bundled redstone as an additional external interlock.

## Limits

- Only peripherals in the `mekanism:` and `mekanismgenerators:` namespaces are scanned for power, generation, tanks and machine telemetry.
- The monitor shows reported Mekanism readings. It cannot discover cable routes or prove that two blocks share one power or fluid network.
- A block without a ComputerCraft peripheral or compatible adapter is not directly readable by this program.
- Fluid and chemical tanks are monitored. Filling, draining and routing them still require Mekanism pipes, pumps and valves.
- Turbine steam telemetry is used to decide when to assert the external bypass signal and, when enabled, set selected turbines to `DUMPING_EXCESS`. Build the physical bypass path and verify its direction in the world.
- Test More Red channel assignments with the reactor off before connecting them to safety-critical pumps or valves.


## Telemetry units and limitations

Native Mekanism ComputerCraft energy readings are expressed in Mekanism Joules per tick (J/t). They remain Joule values even when the in-game energy display is configured to Forge Energy. Do not apply the FE/J conversion to these native peripheral readings.

Induction Matrix input and output are recorded separately as `matrixInput` and `matrixOutput`. They describe the matrix port's last-tick transfer rates, not a complete measurement of every machine's consumption. The native Generic Mekanism Machine computer API exposes stored energy and capacity, but does not provide a universal per-machine `getEnergyUsage` method. SCADA counts a machine as a consumer only when the attached peripheral actually exposes that method. Automatic generation/load balancing therefore remains inactive unless usable consumption telemetry is available.

The default burn-rate graph uses `actualBurnRate`, which is the reactor's measured burn rate. `burnRate` remains available for graphing the configured target/setpoint. Power-only graph fields continue sampling while reactor telemetry is unavailable.
