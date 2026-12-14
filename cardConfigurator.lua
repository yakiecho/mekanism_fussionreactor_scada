local ui = dofile("/SCADA/ui.lua")
local CONFIG_PATH = "/SCADA/config.lua"
local config = dofile(CONFIG_PATH)
config.keycards = config.keycards or {}
local kc = config.keycards

kc.applicationKey = kc.applicationKey or "application"
kc.applicationValue = kc.applicationValue or "mekanism_scada"
kc.roleKey = kc.roleKey or "role"
kc.defaultRole = kc.defaultRole or "operator"
kc.allowedRoles = kc.allowedRoles or {"operator"}
kc.accessSeconds = tonumber(kc.accessSeconds) or 3

local function saveConfig()
    local file = fs.open(CONFIG_PATH, "w")
    if not file then
        ui.message("SAVE FAILED", "Cannot write " .. CONFIG_PATH, ui.theme.red)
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

        local issuerOk, issuer = call(encoder, "getIssuer")
        if issuerOk and issuer ~= nil and tostring(kc.issuer or "") == "" then
            kc.issuer = tostring(issuer)
        end
    end
end

local function setFeedback(message, color)
    feedback = tostring(message or "")
    feedbackColor = color or ui.theme.textDark
end

local function showResult(title, ok, result)
    if not ok then
        setFeedback(tostring(result), ui.theme.red)
        ui.message(title, tostring(result), ui.theme.red)
    elseif result == false then
        setFeedback("Peripheral rejected the operation", ui.theme.orange)
        ui.message(title, "The peripheral rejected the operation.", ui.theme.orange)
    else
        setFeedback("Operation completed", ui.theme.green)
        ui.message(title, "Operation completed successfully.", ui.theme.green)
    end
    refreshDevices()
end

local function cardData(role)
    local data = {}
    data[kc.applicationKey] = kc.applicationValue
    data[kc.roleKey] = role or kc.defaultRole
    return data
end

local function chooseRole(current)
    local options = {}
    local found = false
    for _, role in ipairs(kc.allowedRoles) do
        options[#options + 1] = {label=tostring(role), value=tostring(role)}
        if tostring(role) == tostring(current) then found = true end
    end
    if not found and current and current ~= "" then
        options[#options + 1] = {label=tostring(current) .. " (custom)", value=tostring(current)}
    end
    if #options == 0 then options = {{label="operator", value="operator"}} end
    local value, accepted = ui.selectList("CARD ROLE", "Select the access role for this card", options, current, true)
    if accepted and value then
        local allowed = false
        for _, role in ipairs(kc.allowedRoles) do
            if tostring(role) == tostring(value) then allowed = true break end
        end
        if not allowed then
            kc.allowedRoles[#kc.allowedRoles + 1] = tostring(value)
            saveConfig()
            setFeedback("New role added to the allowed-role list", ui.theme.green)
        end
        return tostring(value)
    end
    return current
end

local function cardForm(mode)
    if not encoder then
        ui.message("ENCODER NOT FOUND", "Connect a CC: Keycards card_encoder or select one in the device settings.", ui.theme.red)
        return
    end

    refreshDevices()
    if not hasInsertedCard then
        ui.message("NO CARD INSERTED", "Insert an RFID card into the encoder before continuing.", ui.theme.orange)
        return
    end

    local isUpdate = mode == "UPDATE"
    local card = insertedCard or {}
    local name = tostring(isUpdate and card.name or "SCADA Operator")
    local description = tostring(isUpdate and card.description or "Mekanism SCADA operator access")
    local role = tostring(kc.defaultRole)
    if isUpdate and type(card.data) == "table" then
        role = tostring(card.data[kc.roleKey] or role)
    end
    local bind = kc.bindToPlayer == true

    while true do
        ui.clear()
        local w, h = term.getSize()
        ui.title("CC: KEYCARDS  /  " .. (isUpdate and "UPDATE CARD" or "ISSUE CARD"))
        ui.panel(2, 3, w - 2, h - 5, "CARD DETAILS")

        ui.button(4, 5, w - 8, "CARD NAME  :  " .. name, ui.theme.panelDark, true, "EDIT_NAME")
        ui.button(4, 7, w - 8, "DESCRIPTION  :  " .. description, ui.theme.panelDark, true, "EDIT_DESCRIPTION")
        ui.button(4, 9, w - 8, "ACCESS ROLE  :  " .. role, ui.theme.panelDark, true, "EDIT_ROLE")
        ui.button(4, 11, w - 8, "BIND TO PLAYER  :  " .. (bind and "YES" or "NO"), ui.theme.panelDark, true, "TOGGLE_BIND")

        ui.label(4, 13, "Application: " .. tostring(kc.applicationKey) .. " = " .. tostring(kc.applicationValue), ui.theme.textDark)
        ui.label(4, 14, "Role field: " .. tostring(kc.roleKey), ui.theme.textDark)

        ui.button(4, h - 2, 15, isUpdate and "WRITE CARD" or "ISSUE CARD", ui.theme.green, true, "SUBMIT")
        ui.button(w - 13, h - 2, 10, "CANCEL", ui.theme.red, true, "CANCEL")
        ui.status("Select a field, then confirm the card operation.", ui.theme.blue)

        local _, _, x, y = os.pullEvent("mouse_click")
        local action = ui.getButton(x, y)

        if action == "EDIT_NAME" then
            local value, accepted = ui.textInput("CARD NAME", "Enter a card name", name, {maxLength=40})
            if accepted then name = value end
        elseif action == "EDIT_DESCRIPTION" then
            local value, accepted = ui.textInput("CARD DESCRIPTION", "Enter the card description", description, {maxLength=80})
            if accepted then description = value end
        elseif action == "EDIT_ROLE" then
            role = chooseRole(role) or role
        elseif action == "TOGGLE_BIND" then
            bind = not bind
        elseif action == "CANCEL" then
            return
        elseif action == "SUBMIT" then
            if name == "" then
                ui.message("CARD NAME REQUIRED", "Enter a name before issuing the card.", ui.theme.orange)
            elseif isUpdate then
                local ok, result = call(encoder, "write", name, description, cardData(role))
                showResult("UPDATE CARD", ok, result)
                return
            else
                local ok, result = call(encoder, "issue", name, description, bind, cardData(role))
                showResult("ISSUE CARD", ok, result)
                return
            end
        end
    end
end

local function inspectCard()
    refreshDevices()
    if not hasInsertedCard or not insertedCard then
        ui.message("NO CARD DATA", "Insert a readable card into the encoder first.", ui.theme.orange)
        return
    end

    local lines = {
        "Name: " .. tostring(insertedCard.name or "unknown"),
        "Description: " .. tostring(insertedCard.description or "unknown"),
        "Valid: " .. tostring(insertedCard.valid),
        "Issuer: " .. tostring(insertedCard.issuer),
        "Card ID: " .. tostring(insertedCard.id or insertedCard.cardId or insertedCard.uuid or "not exposed"),
        "Data:"
    }

    if type(insertedCard.data) == "table" then
        local keys = {}
        for key in pairs(insertedCard.data) do keys[#keys + 1] = tostring(key) end
        table.sort(keys)
        for _, key in ipairs(keys) do
            lines[#lines + 1] = key .. " = " .. tostring(insertedCard.data[key])
        end
    else
        lines[#lines + 1] = tostring(insertedCard.data)
    end

    local scroll = 0
    while true do
        ui.clear()
        local w, h = term.getSize()
        ui.title("CC: KEYCARDS  /  CARD INSPECTOR")
        ui.panel(2, 3, w - 2, h - 5, "INSERTED RFID CARD")

        local visible = math.max(1, h - 9)
        local maxScroll = math.max(0, #lines - visible)
        scroll = math.max(0, math.min(maxScroll, scroll))
        for i = 1, math.min(visible, #lines - scroll) do
            ui.label(4, 3 + i, lines[i + scroll], ui.theme.text)
        end

        ui.button(2, h - 2, 8, "UP", ui.theme.gray, scroll > 0, "UP")
        ui.button(11, h - 2, 8, "DOWN", ui.theme.gray, scroll < maxScroll, "DOWN")
        ui.button(w - 10, h - 2, 9, "BACK", ui.theme.red, true, "BACK")
        ui.status("Card information is read directly from encoder.getCard().", ui.theme.blue)

        local _, _, x, y = os.pullEvent("mouse_click")
        local action = ui.getButton(x, y)
        if action == "UP" then scroll = math.max(0, scroll - visible)
        elseif action == "DOWN" then scroll = math.min(maxScroll, scroll + visible)
        elseif action == "BACK" then return end
    end
end

local function revokeCard()
    if not encoder then
        ui.message("ENCODER NOT FOUND", "Connect or select a card_encoder first.", ui.theme.red)
        return
    end

    refreshDevices()
    local defaultId = ""
    if insertedCard then
        defaultId = tostring(insertedCard.id or insertedCard.cardId or insertedCard.uuid or "")
    end

    local cardId, accepted = ui.textInput("REVOKE CARD", "Enter the exact card ID to revoke", defaultId, {maxLength=64})
    if not accepted or cardId == "" then return end

    ui.clear()
    local w, h = term.getSize()
    ui.title("CONFIRM CARD REVOCATION")
    ui.panel(3, 5, w - 4, h - 9, "PERMANENT ACTION")
    ui.label(5, 8, "Revoke card ID:", ui.theme.textDark)
    ui.label(5, 10, cardId, colors.white, colors.red)
    ui.label(5, 12, "This card will no longer be valid.", ui.theme.text)
    ui.button(5, h - 2, 12, "REVOKE", ui.theme.red, true, "CONFIRM")
    ui.button(w - 15, h - 2, 10, "CANCEL", ui.theme.gray, true, "CANCEL")
    ui.status("Confirm only after checking the card ID.", ui.theme.orange)

    local _, _, x, y = os.pullEvent("mouse_click")
    if ui.getButton(x, y) ~= "CONFIRM" then return end

    local ok, result = call(encoder, "revoke", cardId)
    showResult("REVOKE CARD", ok, result)
end

local function configureEncoder()
    if not encoder then
        ui.message("ENCODER NOT FOUND", "Select a connected card_encoder first.", ui.theme.red)
        return
    end

    local issuerName = tostring(kc.issuerName or "Mekanism SCADA")
    local deviceName = tostring(kc.deviceName or "SCADA Keycard Encoder")
    local description = tostring(kc.deviceDescription or "Operator access card encoder")

    while true do
        ui.clear()
        local w, h = term.getSize()
        ui.title("CC: KEYCARDS  /  ENCODER SETTINGS")
        ui.panel(2, 3, w - 2, h - 5, tostring(encoderName))

        ui.button(4, 5, w - 8, "ISSUER NAME  :  " .. issuerName, ui.theme.panelDark, true, "ISSUER_NAME")
        ui.button(4, 7, w - 8, "DEVICE NAME  :  " .. deviceName, ui.theme.panelDark, true, "DEVICE_NAME")
        ui.button(4, 9, w - 8, "DESCRIPTION  :  " .. description, ui.theme.panelDark, true, "DESCRIPTION")
        ui.button(4, 11, 18, "READ ISSUER ID", ui.theme.blue, true, "READ_ISSUER")
        ui.button(w - 20, 11, 16, "DEVICE INFO", ui.theme.gray, true, "DEVICE_INFO")

        ui.button(4, h - 2, 12, "APPLY", ui.theme.green, true, "APPLY")
        ui.button(w - 13, h - 2, 10, "CANCEL", ui.theme.red, true, "CANCEL")
        ui.status("Changes are applied to the connected card encoder.", ui.theme.blue)

        local _, _, x, y = os.pullEvent("mouse_click")
        local action = ui.getButton(x, y)

        if action == "ISSUER_NAME" then
            local value, ok = ui.textInput("ISSUER NAME", "Name shown by issued cards", issuerName, {maxLength=40})
            if ok then issuerName = value end
        elseif action == "DEVICE_NAME" then
            local value, ok = ui.textInput("DEVICE NAME", "Name for this encoder", deviceName, {maxLength=40})
            if ok then deviceName = value end
        elseif action == "DESCRIPTION" then
            local value, ok = ui.textInput("ENCODER DESCRIPTION", "Description for this encoder", description, {maxLength=64})
            if ok then description = value end
        elseif action == "READ_ISSUER" then
            local ok, result = call(encoder, "getIssuer")
            if ok and result ~= nil then
                kc.issuer = tostring(result)
                setFeedback("Issuer ID read", ui.theme.green)
                ui.message("ISSUER ID", kc.issuer, ui.theme.green)
            else
                ui.message("ISSUER READ FAILED", tostring(result), ui.theme.red)
            end
        elseif action == "DEVICE_INFO" then
            local ok, result = call(encoder, "getDevice")
            ui.message("ENCODER DEVICE INFO", ok and textutils.serialize(result) or tostring(result),
                ok and ui.theme.text or ui.theme.red)
        elseif action == "APPLY" then
            local calls = {
                {"setIssuerName", issuerName},
                {"setDeviceName", deviceName},
                {"setDeviceDescription", description}
            }
            local failed = {}
            for _, item in ipairs(calls) do
                local ok, result = call(encoder, item[1], item[2])
                if not ok or result == false then
                    failed[#failed + 1] = item[1] .. ": " .. tostring(result)
                end
            end

            kc.issuerName = issuerName
            kc.deviceName = deviceName
            kc.deviceDescription = description
            local ok, issuer = call(encoder, "getIssuer")
            if ok and issuer ~= nil then kc.issuer = tostring(issuer) end
            saveConfig()

            if #failed > 0 then
                ui.message("ENCODER PARTIALLY CONFIGURED", table.concat(failed, "\n"), ui.theme.orange)
            else
                ui.message("ENCODER CONFIGURED", "Encoder identity and description were updated.", ui.theme.green)
            end
            return
        elseif action == "CANCEL" then
            return
        end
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
    for line in tostring(serialized):gmatch("[^\r\n]+") do lines[#lines + 1] = line end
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

local function chooseDevice(peripheralType, label, current)
    local options = {{label="AUTO DETECT", value=""}}
    for _, name in ipairs(detect(peripheralType)) do
        options[#options + 1] = {label=name, value=name}
    end
    local value, accepted = ui.selectList("SELECT " .. label, "Detected " .. label .. " peripherals", options, current, true)
    if accepted then return value or "" end
    return current
end

local function clearInsertedCard()
    refreshDevices()
    if not encoder or not hasInsertedCard then
        ui.message("NO INSERTED CARD", "Insert a card into the encoder before clearing it.", ui.theme.orange)
        return
    end

    ui.clear()
    local w, h = term.getSize()
    ui.title("CONFIRM ENCODER CLEAR")
    ui.panel(3, 5, w - 4, h - 9, "CLEAR INSERTED CARD")
    ui.label(5, 8, "The encoder clear() operation will be called.", ui.theme.text)
    ui.label(5, 10, "This operation may erase data stored on the card.", ui.theme.orange)
    ui.button(5, h - 2, 12, "CLEAR CARD", ui.theme.red, true, "CONFIRM_CLEAR")
    ui.button(w - 15, h - 2, 10, "CANCEL", ui.theme.gray, true, "CANCEL_CLEAR")
    ui.status("Confirm only when the inserted card is the intended target.", ui.theme.orange)

    local _, _, x, y = os.pullEvent("mouse_click")
    if ui.getButton(x, y) ~= "CONFIRM_CLEAR" then return end

    local ok, result = call(encoder, "clear")
    showResult("CLEAR CARD", ok, result)
end

local function drawMain()
    refreshDevices()
    ui.clear()
    local w, h = term.getSize()
    ui.title("MEKANISM FISSION SCADA  /  KEYCARD MANAGER")
    ui.panel(2, 3, w - 2, h - 5, "CC: KEYCARDS DEVICES")

    ui.label(4, 4, "ENCODER", ui.theme.textDark)
    ui.label(18, 4, encoderName or "NOT CONNECTED", encoder and ui.theme.green or ui.theme.red)
    ui.label(4, 5, "ISSUER ID", ui.theme.textDark)
    ui.label(18, 5, tostring(kc.issuer or "not configured"), ui.theme.cyan)
    ui.label(4, 6, "RFID READER", ui.theme.textDark)
    ui.label(18, 6, readerName or "NOT CONNECTED", reader and ui.theme.green or ui.theme.orange)

    local cardText = hasInsertedCard and
        ("CARD INSERTED  |  " .. tostring(insertedCard and insertedCard.name or "unread details")) or
        "NO CARD IN ENCODER"
    ui.label(4, 8, cardText, hasInsertedCard and ui.theme.green or ui.theme.textDark)
    ui.label(4, 9, "Card login: " .. (kc.enabled and "ENABLED" or "DISABLED") ..
        "  |  Allowed roles: " .. table.concat(kc.allowedRoles, ", "), ui.theme.textDark)

    local bw = math.max(10, math.floor((w - 10) / 3))
    local x1, x2, x3 = 3, 4 + bw, 5 + bw * 2
    ui.button(x1, 11, bw, "ISSUE CARD", ui.theme.green, encoder ~= nil, "ISSUE")
    ui.button(x2, 11, bw, "UPDATE CARD", ui.theme.blue, encoder ~= nil and hasInsertedCard, "UPDATE")
    ui.button(x3, 11, bw, "INSPECT", ui.theme.gray, encoder ~= nil and hasInsertedCard, "INSPECT")

    ui.button(x1, 13, bw, "REVOKE", ui.theme.red, encoder ~= nil, "REVOKE")
    ui.button(x2, 13, bw, "ENCODER SETUP", ui.theme.orange, encoder ~= nil, "ENCODER_SETUP")
    ui.button(x3, 13, bw, "PENDING SCANS", ui.theme.gray, reader ~= nil, "PENDING")

    local smallW = math.max(8, math.floor((w - 10) / 4))
    ui.button(2, 15, smallW, "EJECT", ui.theme.gray, encoder ~= nil and hasInsertedCard, "EJECT")
    ui.button(3 + smallW, 15, smallW, "CLEAR", ui.theme.red, encoder ~= nil and hasInsertedCard, "CLEAR")
    ui.button(4 + smallW * 2, 15, smallW, "ENCODER", ui.theme.blue, true, "SELECT_ENCODER")
    ui.button(5 + smallW * 3, 15, smallW, "READER", ui.theme.blue, true, "SELECT_READER")

    ui.button(2, h - 2, 12, "SAVE CONFIG", ui.theme.green, true, "SAVE")
    ui.button(16, h - 2, 10, "REFRESH", ui.theme.gray, true, "REFRESH")
    ui.button(w - 10, h - 2, 9, "EXIT", ui.theme.red, true, "EXIT")
    ui.status(feedback, feedbackColor)
end

while true do
    drawMain()
    local _, _, x, y = os.pullEvent("mouse_click")
    local action = ui.getButton(x, y)

    if action == "ISSUE" then
        cardForm("ISSUE")
    elseif action == "UPDATE" then
        cardForm("UPDATE")
    elseif action == "INSPECT" then
        inspectCard()
    elseif action == "REVOKE" then
        revokeCard()
    elseif action == "ENCODER_SETUP" then
        configureEncoder()
    elseif action == "PENDING" then
        showPendingScans()
    elseif action == "EJECT" then
        local ok, result = call(encoder, "eject")
        showResult("EJECT CARD", ok, result)
    elseif action == "CLEAR" then
        clearInsertedCard()
    elseif action == "SELECT_ENCODER" then
        kc.encoder = chooseDevice("card_encoder", "CARD ENCODER", kc.encoder)
        refreshDevices()
    elseif action == "SELECT_READER" then
        kc.reader = chooseDevice("rfid_reader", "RFID READER", kc.reader)
        refreshDevices()
    elseif action == "SAVE" then
        if saveConfig() then
            setFeedback("Configuration saved", ui.theme.green)
        end
    elseif action == "REFRESH" then
        refreshDevices()
        setFeedback("Devices refreshed", ui.theme.green)
    elseif action == "EXIT" then
        break
    end
end

ui.clear()
ui.title("KEYCARD MANAGER CLOSED")
ui.status("SCADA configuration remains unchanged unless saved.", ui.theme.blue)