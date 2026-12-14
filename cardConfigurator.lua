local ui = dofile("/SCADA/ui.lua")
local codec = require("cc.base64")

package.path = "/SCADA/?.lua;" .. package.path
local CONFIG_PATH = "/SCADA/config.lua"

local Base64 = require("Base64")

local encoder_lib = Base64:new(codec)

local config = dofile(CONFIG_PATH)
config.keycards = config.keycards or {}
local kc = config.keycards

local Crypto = require("KeycardCrypto")
local DB = require("KeycardDB")
local Auth = require("KeycardAuth")

local function showFatal(title, message)
    ui.message(title, tostring(message or "Unknown error"), ui.theme.red)
end

local function trim(value)
    return tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function saveConfig()
    local file = fs.open(CONFIG_PATH, "w")
    if not file then
        showFatal("SAVE FAILED", "Cannot write " .. CONFIG_PATH)
        return false
    end
    file.write("return " .. textutils.serialize(config))
    file.close()
    return true
end

local function call(device, method, ...)
    if not device or type(device[method]) ~= "function" then
        return false, "METHOD UNAVAILABLE: " .. tostring(method)
    end

    local args = {...}
    local ok, a, b = pcall(function()
        return device[method](table.unpack(args))
    end)
    if not ok then return false, tostring(a) end
    return true, a, b
end

local function detect(peripheralType)
    local names = {}
    for _, name in ipairs(peripheral.getNames()) do
        if peripheral.getType(name) == peripheralType then
            names[#names + 1] = name
        end
    end
    table.sort(names)
    return names
end

local function getDevice(peripheralType, preferred)
    if preferred and preferred ~= "" then
        if peripheral.isPresent(preferred) and peripheral.getType(preferred) == peripheralType then
            return peripheral.wrap(preferred), preferred
        end
        return nil, preferred
    end

    local names = detect(peripheralType)
    if #names > 0 then return peripheral.wrap(names[1]), names[1] end
    return nil, nil
end

local encoder, encoderName = getDevice("card_encoder", kc.encoder)
local reader, readerName = getDevice("rfid_reader", kc.reader)
local insertedCard, hasInsertedCard = nil, false
local feedback = "Ready"
local feedbackColor = ui.theme.textDark
local keys

local function refreshDevices()
    encoder, encoderName = getDevice("card_encoder", kc.encoder)
    reader, readerName = getDevice("rfid_reader", kc.reader)

    insertedCard, hasInsertedCard = nil, false
    if encoder then
        local ok, present = call(encoder, "hasCard")
        hasInsertedCard = ok and present == true
        if hasInsertedCard then
            local cardOk, card = call(encoder, "getCard")
            if cardOk and type(card) == "table" then insertedCard = card end
        end
    end
end

local function getCardId(card)
    if type(card) ~= "table" then return nil end
    local id = card.id or card.cardId or card.uuid
    if id == nil then return nil end
    return tostring(id)
end

local function setFeedback(message, color)
    feedback = tostring(message or "")
    feedbackColor = color or ui.theme.textDark
end

local function verifyRecordSignature(record)
    if type(record) ~= "table" then return false end
    local signature = record.recordSignature or record.signature
    return Crypto.verify(Crypto.recordMessage(record), signature, keys.publicKey)
end

local function signDatabaseRecord(record)
    local ok, signature = pcall(Crypto.sign, Crypto.recordMessage(record), keys)
    if not ok then return false, signature end
    record.recordSignature = signature
    record.signature = nil
    return true
end

local function migrateLegacyRecords(database)
    local changed = false

    for id, record in pairs(database.cards or {}) do
        if type(record) == "table" and (tonumber(record.schemaVersion) or 1) == 1 then
            local oldRecordValid = Crypto.verify(
                Crypto.recordMessage(record), record.signature, keys.publicKey
            )
            local oldCardValid = Crypto.verify(
                Crypto.cardMessage(record), record.cardSignature, keys.publicKey
            )

            if not oldRecordValid or not oldCardValid then
                return false, "Legacy signatures are invalid for card " .. tostring(id) ..
                    ". The database was not changed."
            end

            record.schemaVersion = 2
            record.cardSignature = nil
            record.signature = nil

            local signed, signatureError = signDatabaseRecord(record)
            if not signed then return false, signatureError end
            changed = true
        end
    end

    if changed then
        local saveOk, saveError = pcall(DB.save, database)
        if not saveOk then return false, saveError end
    end

    return true, changed
end

local function loadDatabase()
    local ok, database = pcall(DB.load, true)
    if not ok then
        setFeedback("DATABASE ERROR: " .. tostring(database), ui.theme.red)
        showFatal("DATABASE ERROR", database)
        return nil
    end

    if keys then
        local migrationOk, migrationResult = migrateLegacyRecords(database)
        if not migrationOk then
            setFeedback("DATABASE MIGRATION FAILED", ui.theme.red)
            showFatal("DATABASE MIGRATION FAILED", migrationResult)
            return nil
        end
        if migrationResult then
            setFeedback("Legacy records migrated. Card signatures removed from DB.",
                ui.theme.green)
        end
    end

    return database
end

local function showResult(title, ok, result)
    if not ok then
        setFeedback(tostring(result), ui.theme.red)
        showFatal(title, result)
    elseif result == false then
        setFeedback("Peripheral rejected the operation", ui.theme.orange)
        ui.message(title, "The peripheral rejected the operation.", ui.theme.orange)
    else
        setFeedback("Operation completed", ui.theme.green)
        ui.message(title, "Operation completed successfully.", ui.theme.green)
    end
    refreshDevices()
end

local function formatDate(timestamp)
    local value = tonumber(timestamp)
    if not value then return "unknown" end
    if value > 100000000000 then value = value / 1000 end
    return os.date("%Y-%m-%d %H:%M:%S", math.floor(value))
end

local function formatSignature(value)
    value = tostring(value or "")
    if #value <= 32 then return value end
    return value:sub(1, 32) .. "..."
end

local function rollbackIssuedCard(id)
    if id and encoder then
        call(encoder, "revoke", id)
    end
end

local function issueCard()
    refreshDevices()
    if not encoder then
        ui.message("ENCODER NOT FOUND", "Connect a CC: Keycards card_encoder or select one in device settings.", ui.theme.red)
        return
    end
    if not hasInsertedCard then
        ui.message("NO CARD INSERTED", "Insert a blank RFID card into the encoder first.", ui.theme.orange)
        return
    end
    if insertedCard and insertedCard.valid == true then
        ui.message("CARD ALREADY ISSUED", "This RFID card already contains a valid CC: Keycards credential. Insert a blank card.", ui.theme.orange)
        return
    end

    local holder, accepted = ui.textInput(
        "ISSUE KEYCARD  /  HOLDER",
        "Minecraft player name or account",
        "",
        {maxLength=40}
    )
    if not accepted then return end
    holder = trim(holder)
    if holder == "" then
        ui.message("HOLDER REQUIRED", "Enter who will receive this keycard.", ui.theme.orange)
        return
    end

    local name, nameAccepted = ui.textInput(
        "ISSUE KEYCARD  /  NAME",
        "Displayed keycard name",
        "SCADA Access Card",
        {maxLength=40}
    )
    if not nameAccepted then return end
    name = trim(name)
    if name == "" then
        ui.message("NAME REQUIRED", "Enter a keycard name.", ui.theme.orange)
        return
    end

    local role, roleAccepted = ui.selectList(
        "SELECT KEYCARD ROLE",
        "Role controls which SCADA actions are available.",
        Auth.roles(),
        "operator",
        false
    )
    if not roleAccepted then return end

    local bind = kc.bindToPlayer == true
    local description = "Mekanism SCADA " .. tostring(role) .. " access for " .. holder

    local issueOk, issueResult = call(encoder, "issue", name, description, bind)
    if not issueOk or issueResult == false then
        showResult("CARD ISSUE FAILED", issueOk, issueResult)
        return
    end

    refreshDevices()
    local physicalId = getCardId(insertedCard)
    if not physicalId then
        ui.message(
            "CARD ID UNAVAILABLE",
            "The encoder issued the card but did not expose its ID. It was not added to the SCADA database. Clear this card before reusing it.",
            ui.theme.red
        )
        return
    end

    local database = loadDatabase()
    if not database then
        rollbackIssuedCard(physicalId)
        return
    end
    if database.cards[physicalId] then
        rollbackIssuedCard(physicalId)
        ui.message("DUPLICATE CARD ID", "This physical card ID already exists in the SCADA database.", ui.theme.red)
        return
    end

    local issuedAt = os.epoch("utc")
    local cardData = {
        version = 1,
        id = physicalId,
        physicalId = physicalId,
        holder = holder,
        name = name,
        role = role,
        issuedAt = issuedAt,
    }

    local signOk, cardSignature = pcall(
        Crypto.sign,
        Crypto.cardMessage(cardData),
        keys
    )
    if not signOk then
        rollbackIssuedCard(physicalId)
        ui.message("SIGNING FAILED", cardSignature, ui.theme.red)
        return
    end
    cardData.signature = cardSignature

    local writeOk, writeResult = call(
        encoder,
        "write",
        name,
        description,
        encoder_lib:encodeBase64(cardData)
    )
    if not writeOk or writeResult == false then
        rollbackIssuedCard(physicalId)
        showResult("CARD SIGNING FAILED", writeOk, writeResult)
        return
    end

    refreshDevices()
    local writtenData = insertedCard and insertedCard.data
        and insertedCard.data.mekanism_scada or nil
    if getCardId(insertedCard) ~= physicalId or type(writtenData) ~= "table"
        or writtenData.signature ~= cardSignature then
        rollbackIssuedCard(physicalId)
        ui.message("CARD WRITE VERIFICATION FAILED", "The encoder did not return the signed data that SCADA expected. The card was revoked.", ui.theme.red)
        return
    end

    local record = {
        schemaVersion = 2,
        version = 1,
        id = physicalId,
        physicalId = physicalId,
        holder = holder,
        name = name,
        role = role,
        active = true,
        issuedAt = issuedAt,
    }

    local dbSignOk, dbSignResult = signDatabaseRecord(record)
    if not dbSignOk then
        rollbackIssuedCard(physicalId)
        ui.message("DATABASE RECORD SIGNING FAILED", dbSignResult, ui.theme.red)
        return
    end

    database.cards[physicalId] = record
    local saveOk, saveError = pcall(DB.save, database)
    if not saveOk then
        rollbackIssuedCard(physicalId)
        ui.message("DATABASE SAVE FAILED", saveError, ui.theme.red)
        return
    end

    setFeedback("Issued " .. name .. " to " .. holder, ui.theme.green)
    ui.message(
        "KEYCARD ISSUED",
        "Holder: " .. holder .. "  Role: " .. string.upper(role) ..
            "  ID: " .. physicalId .. "  Ed25519: signed",
        ui.theme.green
    )
    refreshDevices()
end

local function toggleCardActive(id)
    local database = loadDatabase()
    if not database then return end

    local record = database.cards[id]
    if type(record) ~= "table" then
        ui.message("CARD NOT FOUND", "No database record exists for ID " .. tostring(id), ui.theme.red)
        return
    end
    if not verifyRecordSignature(record) then
        ui.message("DATABASE RECORD SIGNATURE INVALID",
            "This record was modified outside the keycard manager. It will not be re-signed.",
            ui.theme.red)
        return
    end

    record.active = record.active ~= true
    if record.active then
        record.revokedAt = nil
    else
        record.revokedAt = os.epoch("utc")
    end

    local signOk, signatureError = signDatabaseRecord(record)
    if not signOk then
        ui.message("DATABASE RECORD SIGNING FAILED", signatureError, ui.theme.red)
        return
    end

    local saveOk, saveError = pcall(DB.save, database)
    if not saveOk then
        ui.message("DATABASE SAVE FAILED", saveError, ui.theme.red)
        return
    end

    setFeedback(record.active and "Card activated" or "Card revoked", record.active and ui.theme.green or ui.theme.orange)
end

local function showCardDetails(id)
    while true do
        local database = loadDatabase()
        if not database then return end
        local record = database.cards[id]
        if not record then
            ui.message("CARD NOT FOUND", "This record was removed from the database.", ui.theme.orange)
            return
        end

        ui.clear()
        local w, h = term.getSize()
        ui.title("MEKANISM SCADA  /  KEYCARD RECORD")
        ui.panel(2, 3, w - 2, h - 5, tostring(record.name or id))

        ui.label(4, 5, "HOLDER      : " .. tostring(record.holder), ui.theme.text)
        ui.label(4, 6, "NAME        : " .. tostring(record.name), ui.theme.text)
        ui.label(4, 7, "ROLE        : " .. string.upper(tostring(record.role)), ui.theme.cyan)
        ui.label(4, 8, "ID          : " .. tostring(record.id), ui.theme.text)
        ui.label(4, 9, "ACTIVE      : " .. (record.active and "YES" or "NO"),
            record.active and ui.theme.green or ui.theme.red)
        ui.label(4, 10, "ISSUED      : " .. formatDate(record.issuedAt), ui.theme.text)
        ui.label(4, 11, "REVOKED     : " .. formatDate(record.revokedAt), ui.theme.textDark)
        ui.label(4, 13, "CARD SIG    : STORED ON RFID CARD", ui.theme.textDark)
        ui.label(4, 14, "DB SIG      : " ..
            formatSignature(record.recordSignature or record.signature), ui.theme.textDark)

        local recordSignatureValid = verifyRecordSignature(record)
        ui.label(4, 16, "DB RECORD   : " ..
            (recordSignatureValid and "VALID" or "INVALID"),
            recordSignatureValid and ui.theme.green or ui.theme.red)

        local action = record.active and "REVOKE CARD" or "ACTIVATE CARD"
        ui.button(3, h - 2, 18, action,
            record.active and ui.theme.red or ui.theme.green,
            recordSignatureValid, "TOGGLE")
        ui.button(w - 13, h - 2, 10, "BACK", ui.theme.gray, true, "BACK")
        ui.status("Card signature stays on RFID card. DB signature protects this record.", ui.theme.blue)

        local _, _, x, y = os.pullEvent("mouse_click")
        local selected = ui.getButton(x, y)
        if selected == "TOGGLE" then
            toggleCardActive(id)
        elseif selected == "BACK" then
            return
        end
    end
end

local function openDatabase()
    local database = loadDatabase()
    if not database then return end

    local ids = DB.sortedIds(database)
    if #ids == 0 then
        ui.message("KEYCARD DATABASE", "No cards have been issued yet.", ui.theme.orange)
        return
    end

    local options = {}
    for _, id in ipairs(ids) do
        local record = database.cards[id]
        local recordValid = verifyRecordSignature(record)
        local state = recordValid and
            (record.active and "ACTIVE" or "REVOKED") or "TAMPERED"
        options[#options + 1] = {
            value = id,
            label = string.format(
                "[%s] %s  |  %s  |  %s  |  %s",
                state,
                tostring(record.name or "unnamed"),
                tostring(record.holder or "unknown"),
                string.upper(tostring(record.role or "unknown")),
                id
            )
        }
    end

    local id, accepted = ui.selectList(
        "KEYCARD DATABASE",
        "Select a record to inspect or change its status.",
        options,
        nil,
        false
    )
    if accepted and id then showCardDetails(id) end
end

local function inspectInsertedCard()
    refreshDevices()
    if not hasInsertedCard or not insertedCard then
        ui.message("NO CARD DATA", "Insert a readable card into the encoder first.", ui.theme.orange)
        return
    end

    local id = getCardId(insertedCard)
    local database = loadDatabase()
    if not database then return end
    local record = id and database.cards[id] or nil
    local payload = insertedCard.data and insertedCard.data.mekanism_scada or nil

    local cardSignatureValid = false
    if type(payload) == "table" and type(keys.publicKey) == "string" then
        cardSignatureValid = Crypto.verify(
            Crypto.cardMessage(payload),
            payload.signature,
            keys.publicKey
        )
    end

    local dbSignatureValid = type(record) == "table"
        and verifyRecordSignature(record)

    ui.clear()
    local w, h = term.getSize()
    ui.title("MEKANISM SCADA  /  CARD INSPECTOR")
    ui.panel(2, 3, w - 2, h - 5, "INSERTED RFID CARD")

    local lines = {
        "Physical ID : " .. tostring(id or "not exposed"),
        "CC validity : " .. tostring(insertedCard.valid),
        "SCADA record: " .. (record and "FOUND" or "NOT REGISTERED"),
        "Name        : " .. tostring(payload and payload.name or insertedCard.name or "unknown"),
        "Holder      : " .. tostring(record and record.holder or payload and payload.holder or "unknown"),
        "Role        : " .. tostring(record and record.role or payload and payload.role or "unknown"),
        "DB active   : " .. tostring(record and record.active or false),
        "Issued      : " .. tostring(payload and formatDate(payload.issuedAt) or "unknown"),
        "Card sig    : " .. (cardSignatureValid and "VALID" or "INVALID"),
        "DB record   : " .. (dbSignatureValid and "VALID" or "INVALID"),
    }

    for i, line in ipairs(lines) do
        ui.label(4, 4 + i, line, ui.theme.text)
    end

    ui.button(w - 10, h - 2, 9, "BACK", ui.theme.red, true, "BACK")
    ui.status("Card signature is read from RFID card. DB signature is checked separately.", ui.theme.blue)

    while true do
        local _, _, x, y = os.pullEvent("mouse_click")
        if ui.getButton(x, y) == "BACK" then return end
    end
end

local function chooseDevice(peripheralType, label, current)
    local options = {{label="AUTO DETECT", value=""}}
    for _, name in ipairs(detect(peripheralType)) do
        options[#options + 1] = {label=name, value=name}
    end
    local value, accepted = ui.selectList(
        "SELECT " .. label,
        "Detected " .. label .. " peripherals",
        options,
        current,
        true
    )
    if accepted then return value or "" end
    return current
end

local function clearInsertedCard()
    refreshDevices()
    if not encoder or not hasInsertedCard then
        ui.message("NO INSERTED CARD", "Insert a card into the encoder before clearing it.", ui.theme.orange)
        return
    end

    local id = getCardId(insertedCard)
    if id then
        local database = loadDatabase()
        local record = database and database.cards[id]
        if record and record.active then
            ui.message("ACTIVE CARD", "Revoke this card in the database before clearing it.", ui.theme.orange)
            return
        end
    end

    local choice, accepted = ui.selectList(
        "CLEAR INSERTED CARD",
        "This erases the physical card data. Continue?",
        {
            {label="CANCEL", value="cancel"},
            {label="CLEAR CARD", value="clear"},
        },
        "cancel",
        false
    )
    if accepted and choice == "clear" then
        local ok, result = call(encoder, "clear")
        showResult("CLEAR CARD", ok, result)
    end
end

local function showPendingScans()
    if not reader then
        ui.message("READER NOT FOUND", "Connect or select an rfid_reader first.", ui.theme.red)
        return
    end

    local ok, pending = call(reader, "getPendingScans")
    if not ok then
        ui.message("READER DIAGNOSTICS FAILED", tostring(pending), ui.theme.red)
        return
    end

    local serialized = textutils.serialize(pending)
    local lines = {}
    for line in tostring(serialized):gmatch("[^\r\n]+") do
        lines[#lines + 1] = line
    end
    if #lines == 0 then lines = {"No pending scans"} end

    local scroll = 0
    while true do
        ui.clear()
        local w, h = term.getSize()
        ui.title("CC: KEYCARDS  /  READER DIAGNOSTICS")
        ui.panel(2, 3, w - 2, h - 5, tostring(readerName or "RFID reader"))

        local visible = math.max(1, h - 9)
        local maxScroll = math.max(0, #lines - visible)
        scroll = math.max(0, math.min(maxScroll, scroll))
        for i = 1, math.min(visible, #lines - scroll) do
            ui.label(4, 3 + i, lines[i + scroll], ui.theme.text)
        end

        ui.button(2, h - 2, 8, "UP", ui.theme.gray, scroll > 0, "UP")
        ui.button(11, h - 2, 8, "DOWN", ui.theme.gray, scroll < maxScroll, "DOWN")
        ui.button(w - 10, h - 2, 9, "BACK", ui.theme.red, true, "BACK")
        ui.status("Pending scans returned by getPendingScans().", ui.theme.blue)

        local _, _, x, y = os.pullEvent("mouse_click")
        local action = ui.getButton(x, y)
        if action == "UP" then scroll = math.max(0, scroll - visible)
        elseif action == "DOWN" then scroll = math.min(maxScroll, scroll + visible)
        elseif action == "BACK" then return end
    end
end

local function drawMain(database)
    refreshDevices()
    ui.clear()
    local w, h = term.getSize()
    ui.title("MEKANISM FISSION SCADA  /  KEYCARD MANAGER")
    ui.panel(2, 3, w - 2, h - 5, "ED25519 ACCESS CREDENTIALS")

    local total, active = DB.count(database)
    ui.label(4, 4, "ENCODER    : " .. tostring(encoderName or "NOT CONNECTED"),
        encoder and ui.theme.green or ui.theme.red)
    ui.label(4, 5, "RFID READER: " .. tostring(readerName or "NOT CONNECTED"),
        reader and ui.theme.green or ui.theme.orange)
    ui.label(4, 7, "DATABASE   : " .. tostring(active) .. " active / " .. tostring(total) .. " total", ui.theme.cyan)
    ui.label(4, 8, "KEY FINGER : " .. tostring(keys.fingerprint), ui.theme.textDark)
    ui.label(4, 9, "CARD SLOT  : " .. (hasInsertedCard and
        tostring(insertedCard and insertedCard.name or "CARD INSERTED") or "EMPTY"),
        hasInsertedCard and ui.theme.green or ui.theme.textDark)

    local bw = math.max(10, math.floor((w - 10) / 3))
    local x1, x2, x3 = 3, 4 + bw, 5 + bw * 2
    ui.button(x1, 11, bw, "ISSUE CARD", ui.theme.green, encoder ~= nil, "ISSUE")
    ui.button(x2, 11, bw, "DATABASE", ui.theme.blue, total > 0, "DATABASE")
    ui.button(x3, 11, bw, "INSPECT", ui.theme.gray, encoder ~= nil and hasInsertedCard, "INSPECT")

    ui.button(x1, 13, bw, "CLEAR", ui.theme.red, encoder ~= nil and hasInsertedCard, "CLEAR")
    ui.button(x2, 13, bw, "PENDING SCANS", ui.theme.gray, reader ~= nil, "PENDING")
    ui.button(x3, 13, bw, "REFRESH", ui.theme.blue, true, "REFRESH")

    local smallW = math.max(8, math.floor((w - 10) / 4))
    ui.button(2, 15, smallW, "EJECT", ui.theme.gray, encoder ~= nil and hasInsertedCard, "EJECT")
    ui.button(3 + smallW, 15, smallW, "ENCODER", ui.theme.blue, true, "SELECT_ENCODER")
    ui.button(4 + smallW * 2, 15, smallW, "READER", ui.theme.blue, true, "SELECT_READER")
    ui.button(5 + smallW * 3, 15, smallW, "SAVE", ui.theme.green, true, "SAVE")

    ui.button(w - 10, h - 2, 9, "EXIT", ui.theme.red, true, "EXIT")
    ui.status(feedback, feedbackColor)
end

local hadKeys = fs.exists("/SCADA/private/keycard_private.hex")
local keyOk, keyResult = pcall(Crypto.ensureKeyPair)
if not keyOk then
    showFatal("ED25519 INITIALIZATION FAILED", keyResult)
    return
end
keys = keyResult

local database = loadDatabase()
if not database then return end

if not hadKeys then
    ui.message(
        "ED25519 KEYPAIR CREATED",
        "A new signing identity was generated. Back up /SCADA/private/keycard_private.hex and never share it.",
        ui.theme.orange
    )
end

while true do
    database = loadDatabase()
    if not database then break end

    drawMain(database)
    local _, _, x, y = os.pullEvent("mouse_click")
    local action = ui.getButton(x, y)

    if action == "ISSUE" then
        issueCard()
    elseif action == "DATABASE" then
        openDatabase()
    elseif action == "INSPECT" then
        inspectInsertedCard()
    elseif action == "CLEAR" then
        clearInsertedCard()
    elseif action == "PENDING" then
        showPendingScans()
    elseif action == "REFRESH" then
        refreshDevices()
        setFeedback("Devices refreshed", ui.theme.green)
    elseif action == "EJECT" then
        local ok, result = call(encoder, "eject")
        showResult("EJECT CARD", ok, result)
    elseif action == "SELECT_ENCODER" then
        kc.encoder = chooseDevice("card_encoder", "CARD ENCODER", kc.encoder)
        refreshDevices()
    elseif action == "SELECT_READER" then
        kc.reader = chooseDevice("rfid_reader", "RFID READER", kc.reader)
        refreshDevices()
    elseif action == "SAVE" then
        if saveConfig() then setFeedback("Configuration saved", ui.theme.green) end
    elseif action == "EXIT" then
        break
    end
end

ui.clear()
ui.title("KEYCARD MANAGER CLOSED")
ui.status("Keycard records remain in /SCADA/keycards.db.", ui.theme.blue)
