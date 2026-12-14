local DB = {}

DB.PATH = "/SCADA/keycards.db"
local TEMP_PATH = DB.PATH .. ".tmp"
local BACKUP_PATH = DB.PATH .. ".bak"

local function emptyDatabase()
    return {
        version = 1,
        cards = {},
    }
end

function DB.load(createIfMissing)
    if not fs.exists(DB.PATH) then
        local database = emptyDatabase()
        if createIfMissing then DB.save(database) end
        return database
    end

    local file = fs.open(DB.PATH, "r")
    if not file then error("Cannot open keycard database: " .. DB.PATH) end
    local raw = file.readAll()
    file.close()

    local ok, database = pcall(textutils.unserialize, raw)
    if not ok or type(database) ~= "table" then
        error("Keycard database is corrupt or has an invalid format.")
    end
    if tonumber(database.version) ~= 1 or type(database.cards) ~= "table" then
        error("Unsupported keycard database version.")
    end
    return database
end

function DB.save(database)
    if type(database) ~= "table" or type(database.cards) ~= "table" then
        error("Invalid keycard database.")
    end
    database.version = 1

    local serialized = textutils.serialize(database)
    local file = fs.open(TEMP_PATH, "w")
    if not file then error("Cannot create temporary keycard database.") end
    file.write(serialized)
    file.close()

    if fs.exists(BACKUP_PATH) then fs.delete(BACKUP_PATH) end

    local hadOld = fs.exists(DB.PATH)
    if hadOld then fs.move(DB.PATH, BACKUP_PATH) end

    local moved, moveError = pcall(fs.move, TEMP_PATH, DB.PATH)
    if not moved then
        if hadOld and fs.exists(BACKUP_PATH) then
            pcall(fs.move, BACKUP_PATH, DB.PATH)
        end
        error("Cannot replace keycard database: " .. tostring(moveError))
    end

    if fs.exists(BACKUP_PATH) then fs.delete(BACKUP_PATH) end
    return true
end

function DB.count(database)
    local total, active = 0, 0
    for _, record in pairs(database.cards or {}) do
        if type(record) == "table" then
            total = total + 1
            if record.active == true then active = active + 1 end
        end
    end
    return total, active
end

function DB.sortedIds(database)
    local ids = {}
    for id, record in pairs(database.cards or {}) do
        if type(record) == "table" then ids[#ids + 1] = tostring(id) end
    end
    table.sort(ids, function(a, b)
        local left = database.cards[a]
        local right = database.cards[b]
        local leftTime = tonumber(left and left.issuedAt) or 0
        local rightTime = tonumber(right and right.issuedAt) or 0
        if leftTime == rightTime then return a < b end
        return leftTime > rightTime
    end)
    return ids
end

return DB
