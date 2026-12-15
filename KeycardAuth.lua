local KeycardAuth = {}
local Crypto = require("KeycardCrypto")

local ROLES = {
    viewer = true,
    operator = true,
    admin = true,
}

local function getPhysicalId(card)
    local value = card.id or card.cardId or card.uuid
    if value == nil then return nil end
    return tostring(value)
end

local function sameField(a, b)
    return tostring(a == nil and "" or a) == tostring(b == nil and "" or b)
end

function KeycardAuth.authorize(card, config, database, publicKey)
    config = type(config) == "table" and config or {}

    if config.enabled ~= true then
        return false, "KEYCARD LOGIN DISABLED"
    end
    if type(card) ~= "table" then
        return false, "NO CARD DATA"
    end
    if card.valid ~= true then
        return false, "INVALID CC: KEYCARDS CARD"
    end
    if type(database) ~= "table" or type(database.cards) ~= "table" then
        return false, "KEYCARD DATABASE UNAVAILABLE"
    end
    if type(publicKey) ~= "string" or #publicKey ~= 32 then
        return false, "ED25519 PUBLIC KEY UNAVAILABLE"
    end

    local cardData = type(card.data) == "table" and card.data or nil
    -- CC:Keycards stores custom card payloads under their namespace key.
    -- Keep accepting flat payloads for cards written by older SCADA builds.
    local data = cardData and (
        type(cardData.mekanism_scada) == "table" and cardData.mekanism_scada or cardData
    ) or nil
    if type(data) ~= "table" or tonumber(data.version) ~= 1 then
        return false, "SCADA CREDENTIAL NOT FOUND"
    end

    local id = tostring(data.id or "")
    if id == "" then return false, "CARD ID MISSING" end

    local record = database.cards[id]
    if type(record) ~= "table" then
        return false, "CARD NOT REGISTERED"
    end

    local recordSignature = record.recordSignature or record.signature
    local recordOk, recordValid = pcall(
        Crypto.verify,
        Crypto.recordMessage(record),
        recordSignature,
        publicKey
    )

    if record.active ~= true then
        return false, "CARD REVOKED"
    end

    local physicalId = getPhysicalId(card)
    if not physicalId or not sameField(physicalId, record.physicalId)
        or not sameField(physicalId, data.physicalId)
        or not sameField(id, record.id) then
        return false, "PHYSICAL CARD ID MISMATCH"
    end

    for _, field in ipairs({"version", "id", "physicalId", "holder", "name", "role", "issuedAt"}) do
        if not sameField(data[field], record[field]) then
            return false, "CARD DATA DOES NOT MATCH DATABASE"
        end
    end

    if not ROLES[record.role] then
        return false, "UNKNOWN CARD ROLE"
    end
    -- V1 rows had a duplicate card signature. V2 stores it only on the RFID card.
    if (tonumber(record.schemaVersion) or 1) == 1
        and not sameField(data.signature, record.cardSignature) then
        return false, "CARD SIGNATURE DOES NOT MATCH LEGACY DATABASE RECORD"
    end

    local cardOk, cardValid = pcall(
        Crypto.verify,
        Crypto.cardMessage(data),
        data.signature,
        publicKey
    )
    if not cardOk or cardValid ~= true then
        return false, "CARD ED25519 SIGNATURE INVALID"
    end

    if not recordOk or recordValid ~= true then
        return false, "DATABASE SIGNATURE INVALID"
    end

    return true, record
end

function KeycardAuth.canPerform(role, action)
    if action == "LOCK" then return true end
    if role == "admin" then return true end

    if role == "operator" then
        return action == "START" or action == "STOP"
            or action == "+" or action == "-" or action == "AUTO"
    end

    return false
end

function KeycardAuth.roles()
    return {
        {value="viewer", label="VIEWER  |  read-only access"},
        {value="operator", label="OPERATOR  |  reactor controls"},
        {value="admin", label="ADMIN  |  full control and alarm reset"},
    }
end

return KeycardAuth
