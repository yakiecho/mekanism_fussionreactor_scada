# CC: Keycards integration

SCADA uses CC: Keycards through its `card_encoder` and `rfid_reader` peripherals.

## Simple card authorization

SCADA checks only:
1. Keycard login is enabled.
2. The scan payload contains `card.valid == true`.

CC: Keycards verifies the card's validity. SCADA does not require custom application data, roles, issuer strings, or an extra card password.

Every scan receives a response:

```lua
local _, readerName, scanId, card = os.pullEvent("keycard_scan")
local allowed = type(card) == "table" and card.valid == true
local reader = peripheral.wrap(readerName)
reader.respond(scanId, allowed, allowed and 3 or 0)
```

Rejected cards receive a zero-second access pulse.

## Configure

Open the graphical system settings:

```lua
shell.run("/SCADA/setup_scenario/system_setup.lua")
```

The Access page contains:
- Enable or disable card login.
- Select the card encoder.
- Select the RFID reader.
- Enable player binding for newly issued cards.
- Set the allowed access pulse duration.

## Manage cards

Open the graphical card manager:

```lua
shell.run("/SCADA/cardConfigurator.lua")
```

The manager supports:
- Issue cards with a name, description and optional player binding.
- Update the name and description of an inserted card.
- Inspect validity and card metadata.
- Revoke a card by its ID.
- Clear or eject an inserted card.
- Configure encoder identity and inspect pending reader scans.

SCADA writes no custom application or role data to cards. The card manager passes an empty data table to the encoder.

The PIN remains available as a fallback login.
