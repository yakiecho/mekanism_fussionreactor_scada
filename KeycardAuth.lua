local KeycardAuth = {}

-- CC: Keycards supplies card.valid after its own signature, revocation
-- and optional player-binding validation.
function KeycardAuth.authorize(card, config)
    config = type(config) == "table" and config or {}

    if config.enabled ~= true then
        return false, "KEYCARD LOGIN DISABLED"
    end
    if type(card) ~= "table" then
        return false, "NO CARD DATA"
    end
    if card.valid ~= true then
        return false, "INVALID OR REVOKED CARD"
    end

    return true, tostring(card.name or "VALID KEYCARD")
end

return KeycardAuth
