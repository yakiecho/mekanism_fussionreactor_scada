# Mekanism Fission Reactor SCADA

SCADA system for monitoring and controlling a Mekanism Fission Reactor in CC:Tweaked. It combines reactor safety checks, burn-rate automation, Mekanism power telemetry, monitor dashboards, keycard access control, event logging and More Red redstone interlocks.

## Requirements

- Minecraft with CC:Tweaked.
- Mekanism and Mekanism Generators.
- A Fission Reactor Logic Adapter connected to the computer through a wired modem network.
- One or more CC:Tweaked monitors.
- Optional: Mekanism Induction Matrix, Industrial Turbines, Thermoelectric Boilers, energy storage, tanks and machines.
- Optional: More Red for bundled redstone outputs.
- Optional: CC:Keycards and ccryptolib for signed keycard authentication.
- HTTP access enabled in the CC:Tweaked server configuration for installation and updates.

SCADA reads peripherals exposed to the computer's wired network. Multiblock structures must expose the required port or valve peripherals. Connecting a modem to casing does not provide the multiblock telemetry APIs.

## Installation

Run the installer from a CC:Tweaked computer:

```lua
pastebin run <installer>
```

Use the repository's published installer command or download `install.lua` and run it with `lua install.lua`.

The installer downloads the runtime into `/SCADA`, preserves the existing configuration, migrates compatible settings, writes `startup.lua` and reboots the computer. The setup wizard is part of `setup_scenario/`. There is no separate duplicate setup application.

The installer supports GitHub and jsDelivr sources. The GitHub source can be selected with the installer's `--github` argument.

## First launch and setup

The startup script opens the existing setup wizard when setup is incomplete. The wizard configures the reactor adapter, monitors, power devices and optional system integrations.

Monitor roles include:

- **Main SCADA**: reactor state, temperature, burn rate, fuel, coolant, waste, safety state and operator controls.
- **Telemetry Graph**: historical reactor telemetry with configurable graph fields.
- **Sensor Panel**: sensor status and visual status indication.
- **Reactor Status**: detailed reactor status and diagnostic information.
- **Power distribution**: Mekanism generation, turbine output, matrix flow, energy storage, tanks and connected device telemetry.
- **Unused**: monitor is not assigned to a SCADA view.

Monitor assignments and graph fields are stored in `config.lua`. The setup screens are under `/SCADA/setup_scenario/`. Every assigned monitor shows a startup `LOADING...` screen, a blinking display heartbeat and an RFID scan indicator while the operator panel is locked and keycard access is enabled.

## Reactor control and safety

The Fission Reactor module communicates with the configured Fission Reactor Logic Adapter. It reads reactor status, formation, temperature, damage, fuel, waste, coolant, heated coolant, capacities, required coolant amounts and both target and actual burn rates. Fill fractions are also converted into stored amounts when the adapter exposes a capacity.

Operator controls include:

- Start and stop the reactor.
- Increase or decrease burn rate.
- Enable or disable AUTO.
- Reset an emergency latch after the safety conditions recover.
- Lock the control panel and authenticate before using protected controls.

The Safety Controller validates reactor formation and required telemetry. It blocks unsafe starts and reset attempts. Runtime safety checks monitor temperature, damage, fuel, coolant, waste and telemetry validity. Missing or invalid readings are reported by field name and peripheral method, for example `NO TELEMETRY RESPONSE: damage (getDamagePercent: ...)`. Missing required safety telemetry triggers SCRAM. Optional diagnostic failures remain visible without independently tripping the reactor interlock.

SCADA also checks for an unexpected running reactor. If the reactor reports running without a start command recorded by SCADA, automatic control is disabled and the safety logic issues SCRAM.

## AUTO burn-rate control

AUTO adjusts burn rate while the reactor is already running under SCADA control. AUTO does not start the reactor.

AUTO calculates a complete burn-rate target on every control cycle instead of changing the setpoint by a fixed step. Temperature error and the configured gain determine the initial target. Resource buffers then apply proportional limits: low coolant/fuel reserves and nearly full waste or heated-coolant buffers reduce the target continuously. An empty reserve or a completely full reactor output buffer produces a zero target. Turbine steam is treated as working feedstock and does not derate burn rate.

Optional Mekanism power balancing uses measured generation, non-zero machine load and average storage charge. It adjusts the target gradually, by at most 10% of maximum burn rate per control cycle. A 15% maximum-rate floor prevents power balancing from shutting down the reactor. Zero or missing load telemetry does not trigger a shutdown. Temperature and resource safety limits retain priority and can still reduce burn to zero.

Power balancing is optional. Enable it only when the scanned generators, turbines, machines and storage devices belong to the same electrical system. Peripheral discovery does not reveal the physical cable topology. If a required Mekanism reading is missing, AUTO disables power balancing for that cycle instead of calculating demand from incomplete data. Temperature and reactor-resource control remain active. AUTO never starts a stopped reactor.

Common AUTO settings in `config.lua`:

| Setting | Purpose |
| --- | --- |
| `autoTargetTemperature` | Target reactor temperature in °C |
| `autoDeadband` | Temperature range where AUTO does not adjust burn |
| `autoTemperatureGain` | Burn-rate correction per degree of temperature error |
| `autoCoolantWarn` | Reactor coolant threshold |
| `autoEmergencyCoolantWarn` | Emergency reserve coolant threshold |
| `autoFuelWarn` | Fuel reserve threshold |
| `autoWasteWarn` | Waste level threshold |
| `autoHeatedCoolantWarn` | Heated-coolant buffer threshold |
| `autoHighSteamPercent` | Turbine steam-buffer threshold |
| `autoEnergyMargin` | Generation/consumption balancing margin |
| `autoStorageHigh` | Storage level considered high |
| `autoStorageLow` | Storage level considered low |

Percentage settings use values from `0.0` to `1.0`.

## Mekanism power telemetry

The power manager scans supported peripherals in the `mekanism:` and `mekanismgenerators:` namespaces. It classifies and reads the devices according to the methods they expose.

Supported telemetry includes:

- **Industrial Turbines**: production rate, steam amount and percentage, flow rate, energy buffer and dumping mode.
- **Mekanism Generators**: production rate and maximum output.
- **Induction Matrices**: last input, last output, transfer capacity, stored energy, maximum capacity and charge percentage.
- **Energy storage and Universal Cables**: stored energy, capacity and fill percentage when exposed.
- **Thermoelectric Boilers**: boil rate, capacity, temperature, water, heated coolant, cooled coolant, steam and superheater count.
- **Mekanism machines**: energy usage.

Recognized generators, turbines, induction ports, boilers and configured reserve tanks report missing required readings in the telemetry diagnostics. SCADA logs a changed failure list once and records when telemetry recovers.
- **Fluid and chemical tanks**: stored contents, capacity and fill percentage when exposed.

The Power distribution monitor shows a live summary and a paginated device list. Induction Matrix rows include stored energy/capacity and a charge indicator whose color changes from red to green as the matrix fills.

SCADA reports the values returned by peripheral APIs. It does not infer physical cable routes, fluid connections or whether separate networks are connected.

## Turbine steam relief

The power setup lets an operator select turbines that SCADA is allowed to control. When steam relief is enabled, SCADA checks the configured steam threshold and uses Mekanism's dumping-mode API to enable excess-steam dumping.

SCADA records the original dumping mode and restores it when the steam level falls below the threshold or control is disabled. A turbine whose original mode cannot be read is not changed.

Steam relief is separate from reactor SCRAM. It does not stop the reactor. If the computer shuts down while a turbine is in excess-dumping mode, inspect and restore that turbine's mode after restart.

## More Red integration

More Red bundled redstone outputs provide three logical signals:

- `emergencyStop`: active during a latched emergency or telemetry failure.
- `emergencyCoolant`: active during low reactor coolant, low configured reserve or an emergency.
- `steamBypass`: active when a monitored turbine reports a high steam buffer.

Each signal has a configured side, color channel and polarity. SCADA preserves unrelated bundled-redstone channels.

The outputs do not move fluids by themselves. Connect the selected channels to redstone-controlled pumps or valves in your build. For example, connect `emergencyCoolant` to the pump or valve that feeds the reserve coolant loop, and connect `steamBypass` to the valve that routes steam to the destination you designed.

The native reactor adapter remains responsible for SCRAM. More Red is an additional external interlock.

## Keycard authentication

When CC:Keycards and ccryptolib are installed and configured, SCADA supports signed operator cards.

The card configurator issues cards with a holder, display name and role. Credentials are signed with Ed25519 and written to the physical card. The local database stores the signed record and active/revoked state.

Roles:

- `viewer`: read-only access.
- `operator`: normal reactor controls.
- `admin`: administrative card and configuration operations.

The authorization layer checks the card signature, database signature, physical card ID, credential fields, role and active state. Revoked cards are rejected. The public key is used for verification; the private signing key must be kept secure and must not be distributed with the runtime.

See [KEYCARDS.md](KEYCARDS.md) for card setup and key management details.

## Logging and alarms

The Logger records system events, warnings, errors, alarms, operator actions and telemetry failures. The Reactor Status monitor includes a CLEAR button for administrators. It clears the active and rotated logs, then writes a new audit entry recording the action.

The Alarm Manager controls audio alerts through a CC:Tweaked speaker. The project includes DFPWM alarm assets. Alarm playback depends on a connected speaker and supported audio APIs.

## Configuration and files

The main configuration is `/SCADA/config.lua`. It stores the reactor adapter name, monitor assignments, graph fields, power peripheral settings, AUTO thresholds, update preferences and optional integrations.

The installer and updater preserve compatible existing settings when updating. Monitor and graph assignments are retained during configuration migration.

Important runtime files:

| File | Responsibility |
| --- | --- |
| `scada.lua` | Main application, loops, monitor rendering and input handling |
| `FissionReactor.lua` | Reactor adapter communication and commands |
| `SafetyController.lua` | Start, runtime and emergency-reset safety checks |
| `AutoController.lua` | Automatic burn-rate regulation |
| `MekanismPowerManager.lua` | Mekanism peripheral discovery and power telemetry |
| `MoreRedControl.lua` | Bundled redstone outputs |
| `KeycardAuth.lua` | Keycard authorization and role checks |
| `KeycardCrypto.lua` | Signed card and database message handling |
| `KeycardDB.lua` | Local keycard database |
| `cardConfigurator.lua` | Card issue, inspection, migration and revocation UI |
| `Logger.lua` | Event and diagnostic logging |
| `AlarmManager.lua` | Audio alarm playback |
| `ui.lua` | Shared monitor UI helpers |
| `updater.lua` | Startup update check and selective file downloads |
| `version.json` | Release metadata and complete runtime file manifest |

## Automatic updates

The updater runs at startup before `scada.lua`. It checks the remote `version.json` and compares semantic version, numeric version code, build and manifest revision.

When an update is available, it displays the installed and available versions and the release description/changelog. Input options:

- `y`: install the update.
- `n`: skip this update. The next check is scheduled in 24 hours.
- `noupdate`: permanently disable automatic updates in `config.lua`.

Each runtime file is represented by only `path` and `sha256` in `version.json`. The updater compares the hash of the installed file with the remote hash and downloads only missing or changed files. Every downloaded file is verified before it replaces the installed copy. GitHub Actions refreshes the hashes on every push and verifies the manifest on pushes and pull requests.

## Maintaining release metadata

The release metadata and file manifest live together in the root `version.json`. There is no `version/` directory.

Use the version helper after committing the runtime changes:

```bash
python tools/update_version.py --version 1.4.9 --build 16 \
  --description "Short release summary" \
  --changelog "First change" \
  --changelog "Second change"
```

The helper reads the runtime file list from `RUNTIME_FILES` in `install.lua`, fills the global `version`, `version_code`, `build`, date and manifest version, then writes each file entry as `path` plus its SHA-256 hash. `version.json` is excluded from its own file list because a file cannot contain its own stable hash. The build and manifest version default to the current value plus one.

Commit the generated `version.json` together with the code changes. The updater downloads the root `version.json` directly from the selected source.

## Documentation

- [POWER_CONTROL.md](POWER_CONTROL.md): power telemetry, AUTO balancing, turbine relief and More Red wiring.
- [KEYCARDS.md](KEYCARDS.md): card issuance, roles, signatures and database format.
