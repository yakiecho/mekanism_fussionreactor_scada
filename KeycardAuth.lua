local KeycardAuth = {}

local function contains(list, value)
    if type(list) ~= "table" then return false end
    for _, item in ipairs(list) do
        if tostring(item) == tostring(value) then return true end
    end
    return false
end

function KeycardAuth.authorize(card, config)
    config = type(config) == "table" and config or {}

    if config.enabled ~= true then
        return false, "KEYCARD AUTHENTICATION DISABLED"
    end

    if type(card) ~= "table" then
        return false, "INVALID CARD DATA"
    end

    if card.valid ~= true then
        return false, "CARD INVALID OR REVOKED"
    end

    local expectedIssuer = tostring(config.issuer or "")
    if expectedIssuer == "" then
        return false, "CARD ISSUER NOT CONFIGURED"
    end

    if tostring(card.issuer or "") ~= expectedIssuer then
        return false, "UNTRUSTED CARD ISSUER"
    end

    if type(card.data) ~= "table" then
        return false, "CARD HAS NO ACCESS DATA"
    end

    local applicationKey = tostring(config.applicationKey or "application")
    local applicationValue = tostring(config.applicationValue or "mekanism_scada")
    if tostring(card.data[applicationKey] or "") ~= applicationValue then
        return false, "CARD NOT ISSUED FOR THIS SCADA"
    end

    local roleKey = tostring(config.roleKey or "role")
    local role = tostring(card.data[roleKey] or "")
    local allowedRoles = config.allowedRoles or {"operator"}
    if role == "" or not contains(allowedRoles, role) then
        return false, "ROLE NOT AUTHORIZED"
    end

    return true, role
end

return KeycardAuth