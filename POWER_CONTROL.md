# Power distribution, AUTO and More Red

This SCADA build adds a live peripheral inventory and a power-distribution monitor. It reads data from peripherals visible to the CC:Tweaked computer through wired modems. It does not inspect the actual cable graph inside Mekanism or Create Power Grid, so the displayed flow is a logical summary, not a physical wiring diagram.

## Configure the power display

1. Run `/SCADA/setup_scenario/monitor_setup.lua`.
2. Assign one monitor the `Power distribution` role.
3. Select `PWR CFG` to open the power/peripheral setup.
4. Press `RESCAN` after connecting or changing peripherals.
5. Assign each Create: Power Grid power gauge as `SOURCE`, `LOAD` or `OBSERVE`.
6. Mark external fluid tanks as `emergency coolant reserve` if they hold coolant intended for the reactor.
7. Save the settings and restart SCADA to apply the new monitor layout.

Mekanism readings are grouped separately from Create: Power Grid readings. Mekanism production and machine usage are reported in J/t. Create: Power Grid gauges retain their own mod-specific readings and are not added to Mekanism J/t totals.

## Supported telemetry

The scanner recognizes the documented Create: Power Grid 0.6.2 ComputerCraft peripherals:

- `powergrid_power_gauge`: `power()`, `rangePercentage()`, `maxRange()`.
- `powergrid_voltage_gauge`: `voltage()`.
- `powergrid_current_gauge`: `current()`.
- `powergrid_energy_meter`: `energy()`.
- `powergrid_battery`: `energy()`, `capacity()`, `chargePercentage()`, `powerDraw()`.
- `powergrid_generator_clutch`: `mode()`, `load()`, `rpm()`.

Mekanism telemetry is read from attached peripherals that expose the corresponding methods. The scanner reads generator and Industrial Turbine production, turbine steam buffer and dumping mode, machine energy use, Induction Matrix input/output/transfer cap, energy storage, Universal Cable energy buffers and fluid tank fill levels. The exact data shown depends on which peripherals your modpack exposes and which devices are attached to the same CC network.

## AUTO behaviour

AUTO changes burn rate only after the reactor has been started through SCADA. It never starts a reactor on its own. If telemetry says the reactor is running while SCADA has no recorded start command, SCADA disables AUTO and repeatedly issues SCRAM until the reactor reports stopped.

Resource checks take priority over temperature and optional power balancing:

- Low emergency coolant reserve or low reactor coolant reduces burn and activates the configured coolant output.
- High heated-coolant buffer, high turbine steam buffer or high waste level reduces burn.
- Low fuel reserve reduces burn.
- Otherwise burn rate follows the configured target temperature and deadband.
- Optional Mekanism power balancing lowers burn when connected generation exceeds connected loads and raises it when loads exceed generation while storage is low.

Mekanism energy balancing is disabled by default. Enable `AUTO BAL` in the power setup only when the attached generators, turbines, machines and storage meters represent the same electrical system. CC:Tweaked can enumerate attached peripherals, but it cannot infer whether separate Mekanism networks are electrically connected.

Key settings in `config.lua`:

| Setting | Default | Meaning |
|---|---:|---|
| `autoTargetTemperature` | 650 | Reactor temperature target in °C |
| `autoDeadband` | 15 | Temperature band where AUTO does not change burn |
| `autoBurnStep` | 0.1 | Burn-rate change per AUTO action |
| `autoCoolantWarn` | 0.35 | Reactor coolant level where AUTO starts reducing burn |
| `autoEmergencyCoolantWarn` | 0.35 | External reserve level that activates coolant signal |
| `autoFuelWarn` | 0.25 | Fuel threshold for reducing burn |
| `autoWasteWarn` | 0.75 | Waste threshold for reducing burn |
| `autoHeatedCoolantWarn` | 0.85 | Heated-coolant buffer threshold |
| `autoHighSteamPercent` | 0.85 | Turbine steam-buffer threshold |
| `autoEnergyMargin` | 0.15 | Required generation/load margin for balancing |
| `autoStorageHigh` | 0.90 | Storage level considered high |
| `autoStorageLow` | 0.20 | Storage level considered low |

Percent thresholds use the range 0.0 to 1.0. AUTO checks them once per configured control interval.

## Industrial Turbine steam relief

The power setup scans Industrial Turbines and lets you mark each turbine that SCADA is allowed to control. The separate `STEAM` option enables automatic relief for those selected devices.

When a selected turbine's steam buffer reaches `autoHighSteamPercent`, SCADA calls the documented Mekanism ComputerCraft method `setDumpingMode("DUMPING_EXCESS")`. When the buffer falls below the threshold, SCADA restores the dumping mode read before the override. Other detected turbines remain telemetry-only unless you explicitly select them.

This is a way to let a configured turbine consume/relieve excess steam. It is not a reactor shutdown command and does not replace SCRAM. The reactor is still stopped through its Fission Reactor Logic Adapter. If the SCADA computer stops while a turbine is in `DUMPING_EXCESS`, the turbine retains that mode until it is changed again; check its mode after an unexpected computer shutdown.

## More Red outputs

The setup wizard can map three logical signals to More Red bundled redstone outputs:

- `emergencyStop`: active while SCADA has an emergency latch or telemetry failure.
- `emergencyCoolant`: active during a reactor coolant warning, low configured reserve or emergency.
- `steamBypass`: active when an attached Industrial Turbine reports a high steam buffer.

Each signal has a side, color channel and active-high/active-low polarity. The controller preserves unrelated bundled-redstone channels and changes only the assigned color.

These signals are control outputs. They do not move fluids by themselves and they do not directly manipulate a Mekanism turbine. Connect the selected More Red channel to a suitable redstone-controlled pump, valve, clutch or other machine in your build. In particular, wire `emergencyCoolant` to the pump or valve that feeds the reserve tank into the reactor coolant loop, and wire `steamBypass` to a valve that routes excess steam to the destination you designed.

A More Red signal is not a substitute for the Fission Reactor Logic Adapter's native `scram()` command. SCADA uses the adapter for reactor SCRAM and uses bundled redstone as an additional external interlock.

## Limits

- The monitor shows a logical summary of detected peripheral readings. It cannot discover cable routes or prove that two blocks share one power/fluid network.
- Only peripherals accessible through CC:Tweaked are measured. A block without a ComputerCraft peripheral or compatible adapter is not directly readable by this program.
- Fluid tanks are monitored, but filling, draining and routing fluids require the corresponding Mekanism/More Red/Create pipes, pumps and valves.
- Turbine steam telemetry is used to decide when to assert the external bypass signal and, when enabled, set selected turbines to `DUMPING_EXCESS`. You must build the physical bypass path and verify its direction in the world.
- Test More Red channel assignments with the reactor off before connecting them to safety-critical pumps or valves.
