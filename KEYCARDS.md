# SCADA control center and CC: Keycards

All configuration and card operations are available through click-driven screens. No console prompts are used in the setup flow or keycard manager.

## Control center

Open the main setup interface:

```lua
shell.run("/SCADA/setup_scenario/welcome.lua")
```

The control center contains:
- **Display Setup**: assign monitors and configure graph fields.
- **System Settings**: configure access, reactor safety, automation, alarms, updates and runtime.
- **Keycard Manager**: issue, update, inspect and revoke cards.
- **Start SCADA**: leave the setup screens and continue startup.

## System settings

Run the system settings screen directly:

```lua
shell.run("/SCADA/setup_scenario/system_setup.lua")
```

The first-start screen is optional. Choose Configure Now or Skip Setup. Settings are staged until Save.

The screens include:
- CC: Keycards reader and encoder selection, trusted issuer, application fields, allowed roles, player binding and access pulse duration.
- Operator PIN, attempt limit and lockout duration.
- Reactor adapter, maximum temperature, minimum fuel/coolant and maximum waste/damage.
- Automatic target temperature, deadband and burn-rate steps.
- DFPWM alarm file, speaker peripheral and repeat count.
- Automatic update policy, polling intervals, UI refresh, telemetry timeout and log limits.

Text fields use an on-screen keyboard. Peripheral fields use detected-device lists. Boolean settings use clickable toggles and roles use a multi-select list.

## CC: Keycards manager

Open the visual card manager:

```lua
shell.run("/SCADA/cardConfigurator.lua")
```

Connect an RFID card to the `card_encoder` block. Use the interface to:
- Issue a blank card with a name, description, role and optional player binding.
- Update the inserted card without changing its identity.
- Inspect validity, issuer, card ID and custom data.
- Revoke a card by its exact ID.
- Set issuer name, encoder device name and description.
- Inspect pending scans from the configured `rfid_reader`.
- Select or refresh the connected encoder and reader.

By default, cards receive these data values:
- `application = "mekanism_scada"`
- `role = "operator"`

## Authentication

The SCADA accepts a scan only when:
1. `card.valid == true`.
2. `card.issuer` matches the configured trusted issuer.
3. The card application data matches the configured application key and value.
4. The card role is in the allowed-role list.

Every scan is answered using `reader.respond(scanId, allow, seconds)`. The PIN remains available as a fallback login method.

For the mod's peripheral methods and scan event, see the <https://www.curseforge.com/minecraft/mc-mods/cc-keycards> project page.