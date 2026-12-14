package.path = "./?.lua;" .. package.path

-- Keep authorization tests independent from file I/O and ccryptolib runtime setup.
package.preload["KeycardCrypto"] = function()
    local Crypto = {}

    local function fields(values)
        local out = {}
        for i, value in ipairs(values) do
            local text = tostring(value == nil and "" or value)
            out[i] = tostring(#text) .. ":" .. text
        end
        return table.concat(out)
    end

    function Crypto.cardMessage(data)
        return "CARD|" .. fields({
            data.version, data.id, data.physicalId, data.holder,
            data.name, data.role, data.issuedAt
        })
    end

    function Crypto.recordMessage(record)
        return "DB|" .. fields({
            record.version, record.id, record.physicalId, record.holder,
            record.name, record.role, record.issuedAt,
            record.active and "1" or "0", record.revokedAt or "",
            record.cardSignature
        })
    end

    function Crypto.verify(message, signature, publicKey)
        return publicKey == string.rep("P", 32)
            and signature == "SIG:" .. message
    end

    return Crypto
end

local KeycardAuth = require("KeycardAuth")
local config = {enabled=true}
local publicKey = string.rep("P", 32)

local payload = {
    version=1,
    id="card-001",
    physicalId="card-001",
    holder="PlayerOne",
    name="Main Operator",
    role="operator",
    issuedAt=1700000000000,
}
payload.signature = "SIG:" .. require("KeycardCrypto").cardMessage(payload)

local record = {
    version=1,
    id=payload.id,
    physicalId=payload.physicalId,
    holder=payload.holder,
    name=payload.name,
    role=payload.role,
    active=true,
    issuedAt=payload.issuedAt,
    cardSignature=payload.signature,
}
record.signature = "SIG:" .. require("KeycardCrypto").recordMessage(record)

local card = {
    id="card-001",
    valid=true,
    name=payload.name,
    data={mekanism_scada=payload},
}
local database = {version=1,cards={["card-001"]=record}}

local ok, acceptedRecord = KeycardAuth.authorize(card, config, database, publicKey)
assert(ok == true and acceptedRecord.holder == "PlayerOne")

local cases = {
    {card=nil, database=database, config=config, expected="NO CARD DATA"},
    {card="not-a-card", database=database, config=config, expected="NO CARD DATA"},
    {card={valid=false}, database=database, config=config, expected="INVALID CC: KEYCARDS CARD"},
    {card=card, database=database, config={enabled=false}, expected="KEYCARD LOGIN DISABLED"},
    {card=card, database=nil, config=config, expected="KEYCARD DATABASE UNAVAILABLE"},
    {card=card, database=database, config=config, publicKey=false, expected="ED25519 PUBLIC KEY UNAVAILABLE"},
}
for _, case in ipairs(cases) do
    local allowed, reason = KeycardAuth.authorize(
        case.card, case.config, case.database,
        case.publicKey == nil and publicKey or case.publicKey
    )
    assert(allowed == false)
    assert(reason == case.expected, "expected " .. case.expected .. ", got " .. tostring(reason))
end

local wrongIdCard = {
    id="different-physical-id",
    valid=true,
    data={mekanism_scada=payload},
}
local denied, reason = KeycardAuth.authorize(wrongIdCard, config, database, publicKey)
assert(not denied and reason == "PHYSICAL CARD ID MISMATCH")

local tampered = {}
for k,v in pairs(payload) do tampered[k] = v end
tampered.role = "admin"
local tamperedCard = {id="card-001", valid=true, data={mekanism_scada=tampered}}
denied, reason = KeycardAuth.authorize(tamperedCard, config, database, publicKey)
assert(not denied and reason == "CARD DATA DOES NOT MATCH DATABASE")

local revokedRecord = {}
for k,v in pairs(record) do revokedRecord[k] = v end
revokedRecord.active = false
revokedRecord.revokedAt = 1700000001000
revokedRecord.signature = "SIG:" .. require("KeycardCrypto").recordMessage(revokedRecord)
local revokedDb = {version=1,cards={["card-001"]=revokedRecord}}
denied, reason = KeycardAuth.authorize(card, config, revokedDb, publicKey)
assert(not denied and reason == "CARD REVOKED")

local badDb = {version=1,cards={["card-001"]={
    version=1,id="card-001",physicalId="card-001",holder="PlayerOne",
    name="Main Operator",role="operator",active=true,issuedAt=payload.issuedAt,
    cardSignature=payload.signature,signature="corrupted"
}}}
denied, reason = KeycardAuth.authorize(card, config, badDb, publicKey)
assert(not denied and reason == "DATABASE SIGNATURE INVALID")

assert(KeycardAuth.canPerform("viewer", "LOCK"))
assert(not KeycardAuth.canPerform("viewer", "START"))
assert(KeycardAuth.canPerform("operator", "START"))
assert(KeycardAuth.canPerform("operator", "AUTO"))
assert(not KeycardAuth.canPerform("operator", "RESET"))
assert(KeycardAuth.canPerform("admin", "RESET"))

print("KeycardAuth tests passed")
