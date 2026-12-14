# SCADA keycard system

SCADA uses CC: Keycards for the physical RFID card and reader, and CCryptoLib 1.3.1 for Ed25519 signatures.

## Database

Every SCADA keycard has a record in `/SCADA/keycards.db`. The physical card ID is the database key. A record stores:

- `holder`: player or account the card was issued to.
- `name`: card display name.
- `role`: `viewer`, `operator`, or `admin`.
- `id` and `physicalId`: the physical CC: Keycards ID.
- `active`: whether SCADA accepts the credential.
- `issuedAt`: UTC Unix timestamp in milliseconds.
- `recordSignature`: Ed25519 signature over the local database record, including its active state.

The RFID credential's Ed25519 signature is stored only in the card's custom data. It is not copied into new database records. The separate `recordSignature` protects the local holder/role/active record from undetected edits.

The database is serialized separately from `config.lua`. Do not edit it manually. A missing, malformed, or incorrectly signed record is rejected.

## Signatures and key storage

SCADA vendors CCryptoLib v1.3.1 under `/SCADA/lib/ccryptolib`. It uses:

- `ed25519.publicKey(secretKey)` to derive the public key.
- `ed25519.sign(secretKey, publicKey, message)` to sign data.
- `ed25519.verify(publicKey, message, signature)` to verify it.

The private key is stored locally in `/SCADA/private/keycard_private.hex`. The public key is stored in `/SCADA/private/keycard_public.hex`. The private key is never written to an RFID card or the database.

Back up the private and public key files together and keep the private key secret. If the private key is lost, existing signatures remain verifiable only while the matching public key is preserved. SCADA refuses to silently generate a replacement key pair when a database already exists.

CCryptoLib's `random.initAuto()` selects an available entropy source and falls back to VM timing noise when no supported hardware source is available. That fallback has weaker entropy assumptions. For higher assurance, run on a trusted host with a supported entropy peripheral and protect the computer's filesystem.

## Issue a card

1. Install or update SCADA so that `lib/ccryptolib` is present.
2. Run `shell.run("/SCADA/cardConfigurator.lua")`.
3. Insert a blank RFID card into the configured encoder.
4. Select `ISSUE CARD`.
5. Enter the holder and display name, then choose a role.
6. SCADA issues the physical card, reads its physical ID, signs the credential, writes the signed payload to the card, verifies the write, signs the separate database record, and saves it.

The signed card payload is stored under `card.data.mekanism_scada`. It contains the version, physical ID, holder, name, role, issue time, and card signature. The card signature is verified directly from this payload during every scan.

## Roles

- `viewer`: can unlock the panel and view telemetry. No reactor controls.
- `operator`: can start, stop, adjust burn rate, and toggle automatic control.
- `admin`: all operator actions plus alarm reset.

The local operator PIN is treated as an administrator credential.

## Revoke and reactivate

Open `DATABASE` in the keycard manager and select a record. `REVOKE CARD` sets `active=false` and signs the updated database record. The physical card does not need to be rewritten. A revoked credential is denied even when CC: Keycards still reports the physical card as valid.

An administrator can reactivate a record from the same screen. Reactivation also creates a new database-record signature.

When the updated keycard manager first opens an older database, it validates legacy database and card signatures, removes the duplicated card-signature value from each old row, and writes the new V2 database-record signature. If a legacy signature fails validation, the manager leaves the database unchanged.

Do not use the encoder's own revoke operation for routine SCADA revocation. SCADA maintains its own active state so reactivation remains possible.

## Authorization

A scan is accepted only when all checks pass:

1. CC: Keycards reports `card.valid == true`.
2. The card contains a SCADA credential.
3. Its physical ID and signed fields match the database record.
4. The Ed25519 signature read from the physical card is valid.
5. The local database-record signature is valid.
6. The record is active and contains a known role.

Old cards issued before this system have no SCADA signature and are rejected. Issue new cards for those users.

## Configure

Open `shell.run("/SCADA/setup_scenario/system_setup.lua")` to enable or disable keycard login, select the encoder and reader, set player binding for new cards, and configure the reader pulse duration. The PIN remains available as a fallback.
