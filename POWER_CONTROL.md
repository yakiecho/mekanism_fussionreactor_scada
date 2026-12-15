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

AUTO changes burn rate only after the reactor has been started through SCADA. It never starts a reactor on its own. If telemetry says the reactor is running while SCADA has no recorded start command, SCADA disables AUTO and issues SCRAM until the reactor reports stopped.

AUTO calculates a complete target burn rate on every control cycle. It no longer adds or subtracts a fixed step.

Temperature control uses the error between target and measured temperature. Outside the deadband, the controller calculates:

`targetRate = currentRate + (temperatureError - deadband) * autoTemperatureGain`

The sign of the correction follows the temperature error. The result is clamped to the reactor's range from zero to `getMaxBurnRate()`. The gain controls how much burn rate changes per degree of temperature error. Start with the default `0.01` and tune it carefully in the world. A higher gain reacts more aggressively.

Resource limits are then applied to that calculated rate:

- Low reactor coolant, emergency reserve coolant and fuel each scale the target down in proportion to the remaining reserve. At zero reserve, the target becomes zero.
- High waste and heated-coolant buffers scale the target down as they fill. At 100% full, the target becomes zero.
- Turbine steam is a working feed buffer for the turbine. Its fill percentage activates the configured steam-bypass signal/relief only. It does not reduce reactor burn by itself.
- When several limits apply, the most restrictive factor wins.
- Resource limits override a power deficit. AUTO will not increase burn to satisfy electrical demand while coolant, fuel or output buffers are constrained.

Optional Mekanism power balancing uses measured generation, machine load and average storage charge. It is active only when valid consumer and storage telemetry are available and measured load is non-zero. A surplus with high storage gradually reduces the temperature-derived target. A deficit with low storage gradually raises it. Each control cycle changes the setpoint by at most 10% of maximum reactor burn rate. Power balancing has a 15% maximum-rate floor, unless temperature control or a resource safety limit requires a lower rate. A zero or missing load reading never stops the reactor. Only explicit reactor safety/resource constraints can reduce burn to zero.

AUTO never starts a stopped reactor. It only changes the burn-rate setpoint of a reactor already running under SCADA control.

Mekanism energy balancing is disabled by default. Enable `AUTO BAL` in the power setup only when the attached generators, turbines, machines and storage meters represent the same electrical system. CC:Tweaked can enumerate attached peripherals, but it cannot infer whether separate Mekanism networks are electrically connected.

Key settings in `config.lua`:

| Setting | Default | Meaning |
|---|---:|---|
| `autoTargetTemperature` | 650 | Reactor temperature target in °C |
| `autoDeadband` | 15 | Temperature band where AUTO does not change burn |
| `autoTemperatureGain` | 0.01 | Burn-rate correction per degree of temperature error |
| `autoCoolantWarn` | 0.35 | Reactor coolant level where AUTO starts reducing burn |
| `autoEmergencyCoolantWarn` | 0.35 | External reserve level that activates coolant signal |
| `autoFuelWarn` | 0.25 | Fuel threshold for reducing burn |
| `autoWasteWarn` | 0.75 | Waste threshold for reducing burn |
| `autoHeatedCoolantWarn` | 0.85 | Heated-coolant buffer threshold |
| `autoHighSteamPercent` | 0.85 | Turbine steam threshold for bypass/steam relief. It does not derate AUTO burn rate |
| `autoEnergyMargin` | 0.15 | Required generation/load margin for balancing |
| `autoStorageHigh` | 0.90 | Storage level considered high |
| `autoStorageLow` | 0.20 | Storage level considered low |

Percent thresholds use the range 0.0 to 1.0. AUTO checks them once per configured control interval. The control interval is `autoInterval`. The old `autoBurnStep` setting is no longer used.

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
