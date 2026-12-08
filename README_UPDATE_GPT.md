# SCADA update_gpt

This branch contains a multi-monitor CC:Tweaked interface for the Mekanism Fission Reactor.

## First launch

The first-run wizard uses the existing `setup_scenario/welcome.lua` and `setup_scenario/monitor_setup.lua` screens, styled through `ui.lua`. Run `scada.lua`; when `setupComplete` is false, SCADA opens the welcome screen and then the monitor assignment screen. The same wizard can be run again to reconfigure displays. Existing reactor limits, PIN hash, and card hash are preserved.

## Monitor roles

- `mainscada`: reactor metrics, PIN keypad, START/STOP, burn-rate controls, AUTO, LOCK and emergency RESET.
- `graph`: live history charts. Configure each monitor in `config.lua` under `graphs[monitorName]`.
- `sensors`: heartbeat indicators for adapter, telemetry polling, safety interlocks, alarm playback, speaker, and card reader.
- `reactor`: compact reactor and controller state overview.

Example graph configuration:

```lua
graphs = {
    top = {
        fields = {"temperature", "burnRate", "fuelPercent", "coolantPercent"},
        history = 180,
        sampleInterval = 1,
    },
},
```

Supported graph fields: `temperature`, `burnRate`, `actualBurnRate`, `fuelPercent`, `coolantPercent`, `wastePercent`, `heatedCoolantPercent`, and `damage`. Values are scaled automatically from the retained samples. Each graph monitor has its own fields, sample interval, and history length.

The sensor panel heartbeat changes state after each adapter polling cycle. A failed telemetry poll is shown as a fault rather than a healthy heartbeat. The alarm indicator flashes while DFPWM playback is active.

## Timing

Defaults: 200 ms safety polling, 250 ms display refresh, and 1 s telemetry timeout. Graph sample intervals are configured per graph monitor. The safety loop does not wait for monitor rendering.

## Deployment and credentials

Keep `sha256.lua` and `alarm2.dfpwm` in the SCADA directory. The PIN and card values in `config.lua` are legacy SHA-256 digests and remain publicly visible in this repository. Replace both credentials before using this branch on a shared or public computer. SHA-256 alone is not a password hashing scheme; attempt throttling does not make a public verifier secret.

## Validation

The new UI and monitor roles require validation in the target CC:Tweaked world. Run `lua tests/safety_controller_test.lua` for the standalone safety-controller test. Hardware integration, monitor dimensions, speaker playback, and peripheral event behavior are not validated by that test.

This is an in-game automation interface, not a certified safety instrumented system. Validate method names and behavior against the exact Mekanism/CC:Tweaked versions in the world before operating a live reactor.
