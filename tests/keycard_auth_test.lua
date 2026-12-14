package.path = "./?.lua;" .. package.path

local KeycardAuth = require("KeycardAuth")
local config = {enabled=true}
local validCard = {valid=true,name="Operator"}

local ok, label = KeycardAuth.authorize(validCard, config)
assert(ok == true and label == "Operator")

local cases = {
    {card=nil, config=config, expected="NO CARD DATA"},
    {card="not-a-card", config=config, expected="NO CARD DATA"},
    {card={valid=false}, config=config, expected="INVALID OR REVOKED CARD"},
    {card={}, config=config, expected="INVALID OR REVOKED CARD"},
    {card=validCard, config={enabled=false}, expected="KEYCARD LOGIN DISABLED"}
}
for _, case in ipairs(cases) do
    local allowed, reason = KeycardAuth.authorize(case.card, case.config)
    assert(allowed == false)
    assert(reason == case.expected, "expected " .. case.expected .. ", got " .. tostring(reason))
end

print("KeycardAuth tests passed")
