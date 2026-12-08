# SCADA update_gpt

This branch introduces a fail-closed safety loop and separates reactor access, safety checks, event logging, and alarm playback.

## Files
- `scada.lua`: UI, operator input, and independent safety polling.
- `FissionReactor.lua`: guarded adapter calls and reactor commands.
- `SafetyController.lua`: telemetry validation, trip limits, start interlocks, and alarm-reset interlocks.
- `AlarmManager.lua`: asynchronous DFPWM alarm playback.
- `Logger.lua`: bounded event log with a rotated previous log.
- `AutoController.lua`: optional temperature-based burn-rate control. AUTO is disabled by default; manual burn-rate changes disable it.
- `config.lua`: thresholds and polling intervals.

## Timing
Defaults are 200 ms safety polling, 500 ms UI refresh, and a 1 s telemetry timeout. The safety loop does not wait for monitor rendering. A failed adapter call, missing telemetry method, invalid numeric value, or unformed reactor trips SCRAM.

## Deployment
Keep the existing `sha256.lua` and `SCADA/alarm2.dfpwm` assets in place. The code accepts the legacy `/SCADA/sha256.lua` path and a local `sha256.lua` fallback. Configure monitor names in `displays`.

The PIN and card values in `config.lua` are legacy SHA-256 digests and remain publicly visible in this repository. Replace both credentials before using this branch on a shared or public computer. SHA-256 alone is not a password hashing scheme; this implementation adds attempt throttling but does not make a public verifier secret.

## Important limits
This is a CC:Tweaked automation script, not a certified safety instrumented system. Mekanism's reactor adapter and the Minecraft server remain dependencies. Validate method names and behavior against the exact Mekanism/CC:Tweaked versions in the world before operating a live reactor. Do not treat software SCRAM as a substitute for independent in-game safeguards.

## Tests
Run `lua tests/safety_controller_test.lua` in a Lua 5.2+ environment. Hardware integration still requires a CC:Tweaked world.
