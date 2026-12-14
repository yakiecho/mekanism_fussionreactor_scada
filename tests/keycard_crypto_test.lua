package.path = "./?.lua;./lib/?.lua;./lib/?/init.lua;" .. package.path

-- Minimal ComputerCraft shims for ccryptolib's standalone Ed25519 verifier.
package.preload["cc.expect"] = function()
    return {
        expect = function(_, value)
            return value
        end
    }
end

if not os.epoch then
    os.epoch = function()
        return 1700000000000
    end
end

if not os.day then
    os.day = function()
        return 20000
    end
end

-- Deterministic entropy is used only by this test process.
package.preload["ccryptolib.random"] = function()
    return {
        isInit = function() return true end,
        initAuto = function() return true end,
        random = function(length)
            return string.rep(string.char(0x5a), length)
        end
    }
end

local Crypto = require("KeycardCrypto")
local ed25519 = require("ccryptolib.ed25519")

-- RFC 8032 test vector 1.
local secret = assert(Crypto.fromHex(
    "9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60"
))
local public = assert(Crypto.fromHex(
    "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a"
))
local signature = assert(Crypto.fromHex(
    "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e06522490155" ..
    "5fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b"
))

assert(ed25519.publicKey(secret) == public)
assert(Crypto.verify("", Crypto.toHex(signature), public))
assert(not Crypto.verify("tampered", Crypto.toHex(signature), public))

local generatedSignature = Crypto.sign("SCADA test message", {
    privateKey = secret,
    publicKey = public
})
assert(type(generatedSignature) == "string" and #generatedSignature == 128)
assert(Crypto.verify("SCADA test message", generatedSignature, public))
assert(not Crypto.verify("SCADA test message modified", generatedSignature, public))

local record = {
    schemaVersion=2,version=1,id="42",physicalId="42",
    holder="TestPlayer",name="Test Card",role="operator",
    issuedAt=1700000000000,active=true
}
local message = Crypto.recordMessage(record)
assert(not message:find("abcd",1,true))
record.active = false
assert(message ~= Crypto.recordMessage(record))

local legacyRecord = {
    version=1,id="42",physicalId="42",holder="TestPlayer",
    name="Test Card",role="operator",issuedAt=1700000000000,
    active=true,cardSignature="legacy-card-signature"
}
assert(Crypto.recordMessage(legacyRecord):find("legacy%-card%-signature"))

print("KeycardCrypto Ed25519 tests passed")
