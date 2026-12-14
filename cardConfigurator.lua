local config = dofile("/SCADA/config.lua")
config.keycards = config.keycards or {}
local keycards = config.keycards

local function call(device, method, ...)
    if not device or type(device[method]) ~= "function" then
        return false, "METHOD UNAVAILABLE: " .. tostring(method)
    end
    local args = {...}
    return pcall(function() return device[method](table.unpack(args)) end)
end

local function saveConfig()
    local file = fs.open("/SCADA/config.lua", "w")
    if not file then error("Cannot write config.lua") end
    file.write("return " .. textutils.serialize(config))
    file.close()
end

local function findByNameOrType(name, peripheralType)
    if name and name ~= "" and peripheral.isPresent(name)
        and peripheral.getType(name) == peripheralType then
        return peripheral.wrap(name), name
    end

    for _, candidate in ipairs(peripheral.getNames()) do
        if peripheral.getType(candidate) == peripheralType then
            return peripheral.wrap(candidate), candidate
        end
    end
    return nil, nil
end

local encoder, encoderName = findByNameOrType(keycards.encoder, "card_encoder")
if not encoder then
    error("CC: Keycards card_encoder not found. Connect an encoder and configure keycards.encoder.")
end

local issuerOk, issuerValue = call(encoder, "getIssuer")
if issuerOk and issuerValue ~= nil then
    keycards.issuer = tostring(issuerValue)
    saveConfig()
end

local function clear()
    term.setBackgroundColor(colors.black)
    term.setTextColor(colors.white)
    term.clear()
    term.setCursorPos(1, 1)
end

local function pause()
    print()
    print("Press any key...")
    os.pullEvent("key")
end

local function input(label, default)
    if default and default ~= "" then
        write(label .. " [" .. tostring(default) .. "]: ")
    else
        write(label .. ": ")
    end
    local value = read()
    if value == "" then return default end
    return value
end

local function askYesNo(label, default)
    local hint = default and "Y/n" or "y/N"
    local value = tostring(input(label .. " (" .. hint .. ")", "") or ""):lower()
    if value == "" then return default end
    return value == "y" or value == "yes"
end

local function getInsertedCard()
    local ok, hasCard = call(encoder, "hasCard")
    if not ok then return nil, hasCard end
    if not hasCard then return nil, "NO CARD INSERTED" end

    local readOk, card = call(encoder, "getCard")
    if not readOk then return nil, card end
    return card
end

local function cardData(role)
    local data = {}
    data[keycards.applicationKey or "application"] = keycards.applicationValue or "mekanism_scada"
    data[keycards.roleKey or "role"] = role or keycards.defaultRole or "operator"
    return data
end

local function showCard()
    local card, err = getInsertedCard()
    if not card then
        print("Card unavailable: " .. tostring(err))
        return
    end
    print("Inserted card:")
    print(textutils.serialize(card))
end

local function reportCall(ok, result)
    if not ok then
        print("Peripheral call failed: " .. tostring(result))
    elseif result == false then
        print("The peripheral rejected the operation.")
    else
        print("Operation completed.")
        if result ~= nil and result ~= true then print(textutils.serialize(result)) end
    end
end

local function waitForCard()
    while true do
        local ok, hasCard = call(encoder, "hasCard")
        if ok and hasCard then return true end
        clear()
        print("CC: KEYCARDS  /  CARD ENCODER")
        print("Encoder: " .. tostring(encoderName))
        print()
        print("Insert a card into the encoder.")
        sleep(0.25)
    end
end

local function issueCard()
    print()
    print("Insert a blank RFID card into the encoder.")
    waitForCard()

    local name = tostring(input("Card name", "SCADA Operator"))
    local description = tostring(input("Card description", "Mekanism SCADA operator access"))
    local role = tostring(input("Access role", keycards.defaultRole or "operator"))
    local bind = askYesNo("Bind this card to the current player", keycards.bindToPlayer == true)
    local data = cardData(role)

    local ok, result = call(encoder, "issue", name, description, bind, data)
    reportCall(ok, result)
end

local function updateCard()
    local card, err = getInsertedCard()
    if not card then
        print("Insert an issued card first: " .. tostring(err))
        return
    end

    local name = tostring(input("New card name", card.name or "SCADA Operator"))
    local description = tostring(input("New description", card.description or "Mekanism SCADA operator access"))
    local role = tostring(input("Access role", keycards.defaultRole or "operator"))
    local ok, result = call(encoder, "write", name, description, cardData(role))
    reportCall(ok, result)
end

local function revokeCard()
    local card, err = getInsertedCard()
    if not card then
        print("Insert the card to inspect it first: " .. tostring(err))
        return
    end

    showCard()
    local cardId = tostring(input("Exact card ID to revoke", ""))
    if cardId == "" then
        print("No card ID entered. Revocation cancelled.")
        return
    end
    if not askYesNo("Revoke card " .. cardId .. " permanently", false) then
        print("Revocation cancelled.")
        return
    end

    local ok, result = call(encoder, "revoke", cardId)
    reportCall(ok, result)
end

local function configureEncoder()
    print()
    local issuerName = tostring(input("Issuer display name", keycards.issuerName or "Mekanism SCADA"))
    local deviceName = tostring(input("Encoder device name", keycards.deviceName or "SCADA Keycard Encoder"))
    local description = tostring(input("Encoder description", keycards.deviceDescription or "Operator access card encoder"))

    local ok, result = call(encoder, "setIssuerName", issuerName)
    reportCall(ok, result)
    ok, result = call(encoder, "setDeviceName", deviceName)
    reportCall(ok, result)
    ok, result = call(encoder, "setDeviceDescription", description)
    reportCall(ok, result)

    keycards.issuerName = issuerName
    keycards.deviceName = deviceName
    keycards.deviceDescription = description

    ok, result = call(encoder, "getIssuer")
    if ok and result ~= nil then
        keycards.issuer = tostring(result)
        print("Trusted issuer ID: " .. keycards.issuer)
        saveConfig()
    else
        print("Could not read issuer ID: " .. tostring(result))
    end

    ok, result = call(encoder, "getDevice")
    if ok then
        print("Device information:")
        print(textutils.serialize(result))
    end
end

local function readerDiagnostics()
    local reader, readerName = findByNameOrType(keycards.reader, "rfid_reader")
    if not reader then
        print("No rfid_reader peripheral found.")
        return
    end

    print("Reader: " .. tostring(readerName))
    local ok, pending = call(reader, "getPendingScans")
    if ok then
        print("Pending scans:")
        print(textutils.serialize(pending))
    else
        print("Cannot read pending scans: " .. tostring(pending))
    end
end

while true do
    clear()
    print("==============================================")
    print("       CC: KEYCARDS  /  SCADA CARD TOOL")
    print("==============================================")
    print("Encoder: " .. tostring(encoderName))
    print("Issuer : " .. tostring( keycards.issuer or "(not saved)"))
    print()
    print("1. Issue new operator card")
    print("2. Update inserted card")
    print("3. Inspect inserted card")
    print("4. Revoke card by ID")
    print("5. Configure encoder identity")
    print("6. Inspect pending reader scans")
    print("7. Eject inserted card")
    print("0. Exit")
    print()
    write("> ")
    local choice = read()

    if choice == "1" then
        issueCard()
        pause()
    elseif choice == "2" then
        updateCard()
        pause()
    elseif choice == "3" then
        showCard()
        pause()
    elseif choice == "4" then
        revokeCard()
        pause()
    elseif choice == "5" then
        configureEncoder()
        pause()
    elseif choice == "6" then
        readerDiagnostics()
        pause()
    elseif choice == "7" then
        local ok, result = call(encoder, "eject")
        reportCall(ok, result)
        pause()
    elseif choice == "0" then
        break
    end
end

clear()
print("Card tool closed.")