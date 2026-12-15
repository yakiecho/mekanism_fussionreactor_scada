local config = require("config")

local USER = "yakiecho"
local REPO = "mekanism_fussionreactor_scada"

local INSTALL_DIR = "SCADA"
local STAGING_DIR = "SCADA.update_staging"
local CONFIG_FILE = fs.combine(INSTALL_DIR, "config.lua")
local CONFIG_BACKUP = "config_backup.lua"
local VERSION_FILE = fs.combine(INSTALL_DIR, "version.json")
local CACHE_FILE = fs.combine(INSTALL_DIR, ".update")
local MANIFEST_URL = ("https://cdn.jsdelivr.net/gh/%s/%s@main/manifest.json"):format(USER, REPO)
local CDN_FILE_BASE = ("https://cdn.jsdelivr.net/gh/%s/%s@"):format(USER, REPO)
local SHA256_TEST = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"

local function requestBody(url, label)
    local response, reason = http.get(url)
    if not response then
        error((label or "HTTP request failed") .. ": " .. tostring(reason or url), 0)
    end
    local ok, body = pcall(response.readAll)
    pcall(response.close)
    if not ok then error("Cannot read response: " .. tostring(body), 0) end
    return body
end

local function requestJson(url, label)
    local body = requestBody(url, label)
    local ok, data = pcall(textutils.unserializeJSON, body)
    if not ok or type(data) ~= "table" then
        error("Invalid JSON from " .. tostring(label or url), 0)
    end
    return data
end

local function safeRelativePath(path)
    if type(path) ~= "string" or path == "" then return false end
    if path:sub(1, 1) == "/" or path:find("\\", 1, true) or path:find(":", 1, true) then
        return false
    end
    for part in path:gmatch("[^/]+") do
        if part == "" or part == "." or part == ".." then return false end
    end
    return true
end

local function validateManifest(data)
    if type(data) ~= "table" or tonumber(data.schemaVersion) ~= 1 then
        error("Unsupported CDN manifest schema", 0)
    end
    if type(data.version) ~= "string" or type(data.build) ~= "number" then
        error("CDN manifest has no valid version/build", 0)
    end
    if type(data.sourceRef) ~= "string" or not data.sourceRef:match("^[%da-fA-F]+$") or #data.sourceRef ~= 40 then
        error("CDN manifest has an invalid source commit", 0)
    end
    if type(data.files) ~= "table" or #data.files == 0 then
        error("CDN manifest contains no files", 0)
    end

    local seen, foundSha = {}, false
    for _, item in ipairs(data.files) do
        if type(item) ~= "table" or not safeRelativePath(item.path) then
            error("CDN manifest contains an unsafe file path", 0)
        end
        if seen[item.path] then error("Duplicate manifest path: " .. item.path, 0) end
        if type(item.sha256) ~= "string" or not item.sha256:match("^[%da-fA-F]+$") or #item.sha256 ~= 64 then
            error("Invalid SHA-256 for " .. item.path, 0)
        end
        if type(item.size) ~= "number" or item.size < 0 then
            error("Invalid file size for " .. item.path, 0)
        end
        seen[item.path] = true
        if item.path == "sha256.lua" then foundSha = true end
    end
    if not foundSha then error("CDN manifest is missing sha256.lua", 0) end
end

local function loadCache()
    if not fs.exists(CACHE_FILE) then return {} end
    local file = fs.open(CACHE_FILE, "r")
    if not file then return {} end
    local body = file.readAll()
    file.close()
    local ok, data = pcall(textutils.unserializeJSON, body)
    return ok and type(data) == "table" and data or {}
end

local function saveCache(data)
    local file, reason = fs.open(CACHE_FILE, "w")
    if not file then error("Cannot save update cache: " .. tostring(reason), 0) end
    local ok, writeError = pcall(file.write, textutils.serializeJSON(data))
    pcall(file.close)
    if not ok then error("Cannot save update cache: " .. tostring(writeError), 0) end
end

local function readFile(path)
    if not fs.exists(path) then return nil end
    local file = fs.open(path, "r")
    if not file then return nil end
    local body = file.readAll()
    file.close()
    return body
end

local function writeFile(path, body)
    local directory = fs.getDir(path)
    if directory ~= "" and not fs.exists(directory) then fs.makeDir(directory) end
    local file, reason = fs.open(path, "w")
    if not file then error("Cannot write " .. path .. ": " .. tostring(reason), 0) end
    local ok, writeError = pcall(file.write, body)
    pcall(file.close)
    if not ok then error("Cannot write " .. path .. ": " .. tostring(writeError), 0) end
end

local function mergeKnownConfig(newConfig, oldConfig, parentKey)
    for key, oldValue in pairs(oldConfig) do
        local newValue = newConfig[key]
        if newValue ~= nil then
            if parentKey == nil and (key == "displays" or key == "graphs")
                and type(oldValue) == "table" then
                newConfig[key] = oldValue
            elseif type(newValue) == "table" and type(oldValue) == "table" then
                mergeKnownConfig(newValue, oldValue, key)
            else
                newConfig[key] = oldValue
            end
        end
    end
end

local function migrateConfig()
    if not fs.exists(CONFIG_BACKUP) then return end
    local oldOk, oldConfig = pcall(dofile, CONFIG_BACKUP)
    local newOk, newConfig = pcall(dofile, CONFIG_FILE)
    if not oldOk or type(oldConfig) ~= "table" then
        error("Cannot read previous config backup", 0)
    end
    if not newOk or type(newConfig) ~= "table" then
        error("Downloaded config.lua is invalid", 0)
    end

    mergeKnownConfig(newConfig, oldConfig)
    writeFile(CONFIG_FILE, "return " .. textutils.serialize(newConfig))
    fs.delete(CONFIG_BACKUP)
end

local function findManifestFile(manifest, path)
    for _, item in ipairs(manifest.files) do
        if item.path == path then return item end
    end
    return nil
end

local function loadSha256(manifest, baseUrl)
    local localPath = fs.combine(INSTALL_DIR, "sha256.lua")
    local loaded = false

    if fs.exists(localPath) then
        local ok = pcall(dofile, localPath)
        if ok and type(sha256) == "function" then
            local testOk, result = pcall(sha256, "abc")
            loaded = testOk and result == SHA256_TEST
        end
    end

    if loaded then return end

    local item = findManifestFile(manifest, "sha256.lua")
    if not item then error("Manifest has no sha256.lua", 0) end

    print("Repairing local SHA-256 module...")
    local body = requestBody(baseUrl .. item.path, "CDN download failed: sha256.lua")
    if #body ~= item.size then error("Size mismatch for sha256.lua", 0) end

    writeFile(fs.combine(STAGING_DIR, item.path), body)
    local ok, reason = pcall(dofile, fs.combine(STAGING_DIR, item.path))
    if not ok or type(sha256) ~= "function" then
        error("Cannot initialize SHA-256 verifier: " .. tostring(reason), 0)
    end
    if sha256("abc") ~= SHA256_TEST or sha256(body) ~= string.lower(item.sha256) then
        error("Downloaded SHA-256 module failed verification", 0)
    end
end

local function download(item, baseUrl)
    local body = requestBody(baseUrl .. item.path, "CDN download failed: " .. item.path)
    if #body ~= item.size then error("Size mismatch for " .. item.path, 0) end
    if sha256(body) ~= string.lower(item.sha256) then
        error("SHA-256 mismatch for " .. item.path, 0)
    end
    writeFile(fs.combine(STAGING_DIR, item.path), body)
end

local function update()
    print("Checking jsDelivr manifest...")
    local manifest = requestJson(MANIFEST_URL, "jsDelivr manifest")
    validateManifest(manifest)
    local baseUrl = CDN_FILE_BASE .. manifest.sourceRef .. "/"

    if fs.exists(STAGING_DIR) then fs.delete(STAGING_DIR) end
    fs.makeDir(STAGING_DIR)

    loadSha256(manifest, baseUrl)

    local oldVersion = {}
    local oldBody = readFile(VERSION_FILE)
    if oldBody then
        local ok, data = pcall(textutils.unserializeJSON, oldBody)
        if ok and type(data) == "table" then oldVersion = data end
    end

    local changed, fileSet = {}, {}
    for _, item in ipairs(manifest.files) do
        fileSet[item.path] = true
        local localBody = readFile(fs.combine(INSTALL_DIR, item.path))
        local localHash = localBody and sha256(localBody) or nil
        if localHash ~= string.lower(item.sha256) then
            changed[#changed + 1] = item
        end
    end

    local newerVersion = tonumber(manifest.build) > (tonumber(oldVersion.build) or 0)
        or tostring(manifest.version) ~= tostring(oldVersion.version or "")
    if #changed == 0 and not newerVersion then
        fs.delete(STAGING_DIR)
        print("SCADA is up to date.")
        return false
    end

    print(string.format("Updating to %s / build %d", manifest.version, manifest.build))

    -- Download and verify everything before replacing installed files.
    for index, item in ipairs(changed) do
        print(string.format("[%d/%d] %s", index, #changed, item.path))
        download(item, baseUrl)
    end

    if fs.exists(CONFIG_FILE) then
        if fs.exists(CONFIG_BACKUP) then fs.delete(CONFIG_BACKUP) end
        fs.copy(CONFIG_FILE, CONFIG_BACKUP)
    end

    for _, item in ipairs(changed) do
        local source = fs.combine(STAGING_DIR, item.path)
        local destination = fs.combine(INSTALL_DIR, item.path)
        local directory = fs.getDir(destination)
        if directory ~= "" and not fs.exists(directory) then fs.makeDir(directory) end
        if fs.exists(destination) then fs.delete(destination) end
        fs.move(source, destination)
    end

    migrateConfig()

    -- Remove the obsolete module left by installations made before the Mekanism-only switch.
    local obsolete = fs.combine(INSTALL_DIR, "PowerGridManager.lua")
    if fs.exists(obsolete) then fs.delete(obsolete) end

    local cacheFiles = {}
    for _, item in ipairs(manifest.files) do
        cacheFiles[item.path] = string.lower(item.sha256)
    end
    saveCache({
        version = manifest.version,
        build = manifest.build,
        sourceRef = manifest.sourceRef,
        files = cacheFiles
    })

    if fs.exists(STAGING_DIR) then fs.delete(STAGING_DIR) end
    print("SCADA update complete.")
    return true
end

if config.update then
    local ok, result = pcall(update)
    if not ok then
        if fs.exists(STAGING_DIR) then pcall(fs.delete, STAGING_DIR) end
        print("SCADA update failed: " .. tostring(result))
        print("Continuing with the installed version.")
    end
end
