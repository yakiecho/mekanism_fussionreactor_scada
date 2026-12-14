package.path = "./?.lua;" .. package.path

local KeycardAuth = require("KeycardAuth")

local config = {
    enabled = true,
    issuer = "issuer-123",
    applicationKey = "application",
    applicationValue = "mekanism_scada",
    roleKey = "role",
    allowedRoles = {"operator", "administrator"}
}

local validCard = {
    valid = true,
    issuer = "issuer-123",
    data = {
        application = "mekanism_scada",
        role = "operator"
    }
}

local allowed, role = KeycardAuth.authorize(validCard, config)
assert(allowed == true and role == "operator")

local cases = {
    {
        name = "disabled",
        card = validCard,
        config = {enabled = false},
        expected = "KEYCARD AUTHENTICATION DISABLED"
    },
    {
        name = "revoked",
        card = {valid = false, issuer = "issuer-123", data = validCard.data},
        config = config,
        expected = "CARD INVALID OR REVOKED"
    },
    {
        name = "wrong issuer",
        card = {valid = true, issuer = "other", data = validCard.data},
        config = config,
        expected = "UNTRUSTED CARD ISSUER"
    },
    {
        name = "wrong application",
        card = {valid = true, issuer = "issuer-123", data = {application = "other", role = "operator"}},
        config = config,
        expected = "CARD NOT ISSUED FOR THIS SCADA"
    },
    {
        name = "wrong role",
        card = {valid = true, issuer = "issuer-123", data = {application = "mekanism_scada", role = "visitor"}},
        config = config,
        expected = "ROLE NOT AUTHORIZED"
    },
    {
        name = "missing issuer configuration",
        card = validCard,
        config = {enabled = true},
        expected = "CARD ISSUER NOT CONFIGURED"
    }
}

for _, case in ipairs(cases) do
    local ok, reason = KeycardAuth.authorize(case.card, case.config)
    assert(ok == false, case.name .. " should be rejected")
    assert(reason == case.expected,
        case.name .. ": expected " .. case.expected .. ", got " .. tostring(reason))
end

print("KeycardAuth tests passed")