# CC: Keycards integration

The SCADA accepts RFID cards from the CC: Keycards `rfid_reader` peripheral and manages cards through `card_encoder`.

## First start

When SCADA starts after this update, it offers the optional system setup wizard. Enter `Y` to configure the installation, or press Enter to skip it.

Run the wizard later with:

```lua
shell.run("/SCADA/setup_scenario/system_setup.lua")
```

The wizard can configure:
- Card encoder and reader peripheral names.
- Trusted issuer ID, read from `card_encoder.getIssuer()`.
- Issuer and encoder display names.
- Card application tag and allowed roles.
- PIN, failed-attempt limit and lockout duration.
- Reactor safety thresholds and automatic target temperature.
- Alarm DFPWM file and repeat count.
- Automatic update setting and timing intervals.

## Issue operator cards

Connect a blank card to the card encoder and run:

```lua
shell.run("/SCADA/cardConfigurator.lua")
```

Choose `1` to issue a card. By default, the tool writes the application tag `application = "mekanism_scada"` and role `role = "operator"`. The card is accepted only when:
1. The server reports `card.valid == true`.
2. `card.issuer` matches the configured trusted issuer.
3. `card.data.application` matches `keycards.applicationValue`.
4. `card.data.role` is present in `keycards.allowedRoles`.

The scan handler answers every event with `reader.respond(scanId, allow, seconds)`. Accepted cards unlock the operator panel. The PIN remains available as a fallback.

Set `keycards.bindToPlayer = true` in the wizard to request player binding when issuing new cards. CC: Keycards verifies the binding as part of card validity.

## Manual configuration

The relevant settings live under `config.keycards` in `/SCADA/config.lua`:

```lua
keycards = {
    enabled = true,
    encoder = "", -- blank: auto-detect
    reader = "",  -- blank: accept scans from any reader
    issuer = "<issuer ID from getIssuer>",
    applicationKey = "application",
    applicationValue = "mekanism_scada",
    roleKey = "role",
    defaultRole = "operator",
    allowedRoles = {"operator"},
    bindToPlayer = false,
    accessSeconds = 3,
}
```

Use the reader's `keycard_scan` event. Do not approve scans by trusting the card name alone.