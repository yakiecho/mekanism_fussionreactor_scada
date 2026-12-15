local Crypto = {}

local LIB_ROOT = "/SCADA/lib/"

local PRIVATE_PATH = "/SCADA/private/keycard_private.hex"
local PUBLIC_PATH = "/SCADA/private/keycard_public.hex"
local DATABASE_PATH = "/SCADA/keycards.db"

local ed25519
local random

local function loadLibrary()
    if ed25519 and random then return end

    local previousDir
    if shell and type(shell.dir) == "function" and type(shell.setDir) == "function" then
        previousDir = shell.dir()
        shell.setDir(LIB_ROOT)
    end
    local ok, result = pcall(require, "ccryptolib.ed25519")
    if previousDir then shell.setDir(previousDir) end
    if not ok then
        error("CCryptoLib Ed25519 is unavailable: " .. tostring(result))
    end
    ed25519 = result

    previousDir = nil
    if shell and type(shell.dir) == "function" and type(shell.setDir) == "function" then
        previousDir = shell.dir()
        shell.setDir(LIB_ROOT)
    end
    local randomOk, randomResult = pcall(require, "ccryptolib.random")
    if previousDir then shell.setDir(previousDir) end
    if not randomOk then
        error("CCryptoLib random module is unavailable: " .. tostring(randomResult))
    end
    random = randomResult
end

local function ensureRandom()
    loadLibrary()
    if random.isInit and random.isInit() then return true end

    if type(random.initAuto) ~= "function" then
        error("CCryptoLib 1.3.1 or newer is required (random.initAuto missing)")
    end

    local ok, err = pcall(random.initAuto)
    if not ok then
        error("Cannot initialize cryptographic random generator: " .. tostring(err))
    end
    if random.isInit and not random.isInit() then
        error("Cryptographic random generator did not initialize")
    end
    return true
end

local function toHex(value)
    local out = {}
    for i = 1, #value do
        out[i] = string.format("%02x", value:byte(i))
    end
    return table.concat(out)
end

local function fromHex(value)
    if type(value) ~= "string" or #value == 0 or #value % 2 ~= 0
        or value:find("[^%x]") then
        return nil
    end

    local out = {}
    for i = 1, #value, 2 do
        out[#out + 1] = string.char(tonumber(value:sub(i, i + 1), 16))
    end
    return table.concat(out)
end

local function readHex(path, expectedBytes)
    if not fs.exists(path) then return nil, "FILE NOT FOUND: " .. path end
    local file = fs.open(path, "r")
    if not file then return nil, "CANNOT OPEN: " .. path end
    local value = file.readAll()
    file.close()
    value = tostring(value or ""):gsub("%s", "")

    local raw = fromHex(value)
    if not raw or #raw ~= expectedBytes then
        return nil, "INVALID KEY FILE: " .. path
    end
    return raw
end

local function writeHex(path, value)
    local file = fs.open(path, "w")
    if not file then return false, "CANNOT WRITE: " .. path end
    file.write(toHex(value))
    file.write("\n")
    file.close()
    return true
end

local function encodeField(value)
    local text = tostring(value == nil and "" or value)
    return tostring(#text) .. ":" .. text
end

local function integer(value)
    return string.format("%.0f", tonumber(value) or 0)
end

local function cardFields(data)
    return {
        integer(data.version),
        tostring(data.id or ""),
        tostring(data.physicalId or ""),
        tostring(data.holder or ""),
        tostring(data.name or ""),
        tostring(data.role or ""),
        integer(data.issuedAt),
    }
end

local function recordFields(record)
    if tonumber(record.schemaVersion) == 2 then
        return {
            integer(record.schemaVersion),
            integer(record.version),
            tostring(record.id or ""),
            tostring(record.physicalId or ""),
            tostring(record.holder or ""),
            tostring(record.name or ""),
            tostring(record.role or ""),
            integer(record.issuedAt),
            record.active == true and "1" or "0",
            integer(record.revokedAt),
        }
    end

    -- V1 compatibility: the original DB format duplicated the card signature.
    local fields = cardFields(record)
    fields[#fields + 1] = record.active == true and "1" or "0"
    fields[#fields + 1] = integer(record.revokedAt)
    fields[#fields + 1] = tostring(record.cardSignature or "")
    return fields
end

local function joinFields(fields)
    local out = {}
    for i, value in ipairs(fields) do
        out[i] = encodeField(value)
    end
    return table.concat(out)
end

function Crypto.cardMessage(data)
    assert(type(data) == "table", "card data must be a table")
    return "MEKANISM-SCADA-KEYCARD-V1|" .. joinFields(cardFields(data))
end

function Crypto.recordMessage(record)
    assert(type(record) == "table", "database record must be a table")
    local schemaVersion = tonumber(record.schemaVersion) or 1
    if schemaVersion == 2 then
        return "MEKANISM-SCADA-DATABASE-RECORD-V2|" .. joinFields(recordFields(record))
    end
    if schemaVersion ~= 1 then
        error("Unsupported keycard database record version: " .. tostring(schemaVersion))
    end
    return "MEKANISM-SCADA-DATABASE-RECORD-V1|" .. joinFields(recordFields(record))
end

function Crypto.ensureKeyPair()
    loadLibrary()
    ensureRandom()

    local privateExists = fs.exists(PRIVATE_PATH)
    local publicExists = fs.exists(PUBLIC_PATH)

    if privateExists ~= publicExists then
        error("Ed25519 key pair is incomplete. Restore both key files from backup.")
    end

    if not privateExists and fs.exists(DATABASE_PATH) then
        error("Ed25519 keys are missing while a keycard database exists. Do not generate a new pair.")
    end

    local privateKey, publicKey
    if privateExists then
        local private, privateError = readHex(PRIVATE_PATH, 32)
        if not private then error(privateError) end
        local public, publicError = readHex(PUBLIC_PATH, 32)
        if not public then error(publicError) end

        local derived = ed25519.publicKey(private)
        if derived ~= public then
            error("Ed25519 private and public keys do not match.")
        end

        privateKey, publicKey = private, public
    else
        fs.makeDir("/SCADA/private")
        privateKey = random.random(32)
        publicKey = ed25519.publicKey(privateKey)

        local privateOk, privateError = writeHex(PRIVATE_PATH, privateKey)
        if not privateOk then error(privateError) end

        local publicOk, publicError = writeHex(PUBLIC_PATH, publicKey)
        if not publicOk then
            fs.delete(PRIVATE_PATH)
            error(publicError)
        end
    end

    return {
        privateKey = privateKey,
        publicKey = publicKey,
        fingerprint = toHex(publicKey):sub(1, 24),
    }
end

function Crypto.loadPublicKey()
    loadLibrary()
    local publicKey, err = readHex(PUBLIC_PATH, 32)
    if not publicKey then return nil, err end
    return publicKey
end

function Crypto.sign(message, keys)
    assert(type(message) == "string", "message must be a string")
    assert(type(keys) == "table" and type(keys.privateKey) == "string"
        and type(keys.publicKey) == "string", "private key pair is required")
    ensureRandom()
    local signature = ed25519.sign(keys.privateKey, keys.publicKey, message)
    return toHex(signature)
end

function Crypto.verify(message, signatureHex, publicKey)
    if type(message) ~= "string" or type(publicKey) ~= "string" or #publicKey ~= 32 then
        return false
    end
    local signature = fromHex(signatureHex)
    if not signature or #signature ~= 64 then return false end

    loadLibrary()
    local ok, valid = pcall(ed25519.verify, publicKey, message, signature)
    return ok and valid == true
end

function Crypto.toHex(value)
    return toHex(value)
end

function Crypto.fromHex(value)
    return fromHex(value)
end

function Crypto.getPaths()
    return {
        private = PRIVATE_PATH,
        public = PUBLIC_PATH,
        database = DATABASE_PATH,
    }
end

return Crypto
