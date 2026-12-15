-- SCADA manifest-based updater.
-- The remote manifest is the only metadata request needed to decide whether to update.
local config = dofile("/SCADA/config.lua")
dofile("/SCADA/sha256.lua")

local USER, REPO, BRANCH = "yakiecho", "mekanism_fussionreactor_scada", "main"
local INSTALL_DIR = "/SCADA"
local VERSION_FILE = INSTALL_DIR .. "/version.json"
local CACHE_FILE = INSTALL_DIR .. "/.update"
local CONFIG_FILE = INSTALL_DIR .. "/config.lua"
local CONFIG_BACKUP = "/config_backup.lua"
local RAW_BASE = ("https://raw.githubusercontent.com/%s/%s/%s/"):format(USER, REPO, BRANCH)
local CDN_BASE = ("https://cdn.jsdelivr.net/gh/%s/%s@%s/"):format(USER, REPO, BRANCH)
local DAY_MS = 24 * 60 * 60 * 1000

local function requestBody(url)
    local response, reason = http.get(url)
    if not response then error("HTTP request failed: " .. tostring(reason or url), 0) end
    local ok, body = pcall(response.readAll)
    pcall(response.close)
    if not ok then error("Cannot read HTTP response: " .. tostring(body), 0) end
    return body
end

local function decodeJson(body, label)
    local ok, value = pcall(textutils.unserializeJSON, body)
    if not ok or type(value) ~= "table" then
        error("Invalid JSON: " .. tostring(label), 0)
    end
    return value
end

local function readJson(path)
    if not fs.exists(path) then return nil end
    local file = fs.open(path, "r")
    if not file then return nil end
    local body = file.readAll()
    file.close()
    local ok, value = pcall(textutils.unserializeJSON, body)
    return ok and type(value) == "table" and value or nil
end

local function writeFile(path, body)
    local dir = fs.getDir(path)
    if dir ~= "" and not fs.exists(dir) then fs.makeDir(dir) end
    local file, reason = fs.open(path, "w")
    if not file then error("Cannot write " .. path .. ": " .. tostring(reason), 0) end
    local ok, writeError = pcall(file.write, body)
    pcall(file.close)
    if not ok then error("Cannot write " .. path .. ": " .. tostring(writeError), 0) end
end

local function saveJson(path, value)
    writeFile(path, textutils.serializeJSON(value))
end

local function versionParts(value)
    local a, b, c = tostring(value or "0.0.0"):match("^(%d+)%.(%d+)%.(%d+)")
    return tonumber(a) or 0, tonumber(b) or 0, tonumber(c) or 0
end

local function versionNumber(value)
    local digits = tostring(value or ""):gsub("%.", "")
    return tonumber(digits) or 0
end

local function isNewer(remote, localVersion)
    local ra, rb, rc = versionParts(remote.version)
    local la, lb, lc = versionParts(localVersion.version)
    if ra ~= la then return ra > la end
    if rb ~= lb then return rb > lb end
    if rc ~= lc then return rc > lc end

    local remoteCode = tonumber(remote.version_code) or versionNumber(remote.version)
    local localCode = tonumber(localVersion.version_code) or versionNumber(localVersion.version)
    if remoteCode ~= localCode then return remoteCode > localCode end

    return (tonumber(remote.build) or 0) > (tonumber(localVersion.build) or 0)
end

local function loadLocalVersion()
    local version = readJson(VERSION_FILE) or {}
    version.version = tostring(version.version or "0.0.0")
    version.build = tonumber(version.build) or 0
    version.version_code = tonumber(version.version_code) or versionNumber(version.version)
    return version
end

local function loadCache()
    return readJson(CACHE_FILE) or {}
end

local function saveCache(cache)
    saveJson(CACHE_FILE, cache)
end

local function saveConfig()
    writeFile(CONFIG_FILE, "return " .. textutils.serialize(config))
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
    if not fs.exists(CONFIG_BACKUP) or not fs.exists(CONFIG_FILE) then return end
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

local function validPath(path)
    return type(path) == "string" and path ~= "" and
        not path:find("^/") and not path:find("\\") and
        not path:find("%.%./") and path ~= ".." and
        path:sub(-1) ~= "/"
end


local function validateManifestFiles(files)
    local seen = {}
    for _, item in ipairs(files) do
        if type(item) ~= "table" or not validPath(item.path) then
            error("Manifest contains an invalid file path", 0)
        end
        if seen[item.path] then
            error("Manifest contains a duplicate path: " .. item.path, 0)
        end
        seen[item.path] = true

        if item.path == "version.json" then
            if item.sha256 ~= nil then
                error("version.json must not contain its own SHA-256 hash", 0)
            end
        elseif type(item.sha256) ~= "string"
            or not item.sha256:match("^[%da-fA-F]+$")
            or #item.sha256 ~= 64 then
            error("Manifest has an invalid or missing SHA-256 for " .. item.path, 0)
        end
    end
end


local function showRelease(remote, localVersion)
    term.clear()
    term.setCursorPos(1, 1)
    print("MEKANISM FISSION SCADA UPDATE")
    print("--------------------------------")
    print("Installed : " .. localVersion.version .. " (" ..
        tostring(localVersion.version_code) .. "), build " .. tostring(localVersion.build))
    print("Available : " .. tostring(remote.version) .. " (" ..
        tostring(remote.version_code or versionNumber(remote.version)) ..
        "), build " .. tostring(remote.build))
    print("Manifest  : " .. tostring(remote.manifest_version))
    print("")
    print(tostring(remote.description or "Release notes:"))
    for _, entry in ipairs(remote.changelog or {}) do
        print("- " .. tostring(entry))
    end
    print("")
    print("Install update? [y]es / [n]o / [noupdate] disable auto-updates")
    write("> ")
    return string.lower((read() or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function readLocalHash(path)
    local fullPath = fs.combine(INSTALL_DIR, path)
    if not fs.exists(fullPath) or fs.isDir(fullPath) then return nil end
    local file = fs.open(fullPath, "r")
    if not file then return nil end
    local body = file.readAll()
    file.close()
    return sha256(body)
end

local function hasRuntimeHashChanges(remote)
    if type(remote.files) ~= "table" then return false end
    for _, item in ipairs(remote.files) do
        if type(item) == "table" and type(item.path) == "string"
            and item.path ~= "version.json" then
            local actualHash = readLocalHash(item.path)
            if actualHash == nil or
                (type(item.sha256) == "string" and actualHash ~= item.sha256) then
                return true
            end
        end
    end
    return false
end

local function updateFromManifest(remote, localVersion, source)
    if type(remote.files) ~= "table" then error("version.json has no files list", 0) end
    local changed = {}

    for _, item in ipairs(remote.files) do
        if type(item) ~= "table" or not validPath(item.path) then
            error("Manifest contains an invalid file path", 0)
        end

        -- version.json is already downloaded as the release manifest.
        -- Its own hash is intentionally omitted to avoid a self-referencing digest.
        if item.path ~= "version.json" then
            local actualHash = readLocalHash(item.path)
            local needsUpdate = actualHash == nil
            if type(item.sha256) == "string" then
                needsUpdate = needsUpdate or actualHash ~= item.sha256
            elseif actualHash ~= nil then
                error("Manifest has no SHA-256 for " .. item.path, 0)
            end
            if needsUpdate then changed[#changed + 1] = item end
        end
    end

    if #changed == 0 then
        print("No changed runtime files in the manifest.")
    else
        print(string.format("Files to download: %d", #changed))
        if fs.exists(CONFIG_FILE) then
            if fs.exists(CONFIG_BACKUP) then fs.delete(CONFIG_BACKUP) end
            fs.copy(CONFIG_FILE, CONFIG_BACKUP)
        end

        local baseUrl = source == "github" and RAW_BASE or CDN_BASE
        for index, item in ipairs(changed) do
            local path = item.path
            print(string.format("[%d/%d] %s", index, #changed, path))
            local url = baseUrl .. path .. "?v=" ..
                tostring(remote.manifest_version) .. "-" .. tostring(remote.build)
            local body = requestBody(url)
            if type(item.sha256) == "string" then
                local actualHash = sha256(body)
                if actualHash ~= item.sha256 then
                    error("SHA-256 mismatch for " .. path ..
                        ": expected " .. item.sha256 .. ", received " .. tostring(actualHash), 0)
                end
            end
            writeFile(fs.combine(INSTALL_DIR, path), body)
            sleep(0)
        end
        migrateConfig()
    end

    -- Keep release metadata and the complete file manifest together.
    -- Write version.json last so interrupted downloads are retried next startup.
    remote.version_code = tonumber(remote.version_code) or versionNumber(remote.version)
    remote.build = tonumber(remote.build) or 0
    saveJson(VERSION_FILE, remote)
    local cache = loadCache()
    cache.lastCheck = os.epoch("utc")
    cache.manifestVersion = tonumber(remote.manifest_version) or 0
    cache.version = remote.version
    cache.versionCode = remote.version_code
    cache.build = remote.build
    saveCache(cache)

    local obsolete = INSTALL_DIR .. "/PowerGridManager.lua"
    if fs.exists(obsolete) then fs.delete(obsolete) end
    print("")
    print("SCADA update complete. " .. tostring(#changed) .. " file(s) installed.")
end

local function run()
    if config.update == false then return end
    local now = os.epoch("utc")
    local cache = loadCache()
    if type(cache.lastCheck) == "number" and now - cache.lastCheck < DAY_MS then
        return
    end

    local source = string.lower(tostring(config.updateSource or "jsdelivr"))
    if source ~= "github" and source ~= "jsdelivr" then source = "jsdelivr" end
    local versionUrl = source == "github" and
        (RAW_BASE .. "version.json") or
        (CDN_BASE .. "version.json")
    print("Checking for SCADA updates...")
    local remote = decodeJson(requestBody(versionUrl), "version.json")
    if type(remote.manifest_version) ~= "number" or type(remote.files) ~= "table"
        or type(remote.version) ~= "string" then
        error("Remote manifest is missing required fields", 0)
    end
    remote.version_code = tonumber(remote.version_code) or versionNumber(remote.version)
    remote.build = tonumber(remote.build) or 0
    validateManifestFiles(remote.files)

    local localVersion = loadLocalVersion()
    local hasNewRelease = isNewer(remote, localVersion)
    local manifestChanged = tonumber(remote.manifest_version or 0) ~=
        tonumber(localVersion.manifest_version or 0)
    local runtimeHashesChanged = hasRuntimeHashChanges(remote)

    if not hasNewRelease and not manifestChanged and not runtimeHashesChanged then
        print("SCADA is up to date: " .. localVersion.version ..
            " (" .. tostring(localVersion.version_code) .. "), build " .. localVersion.build)
        cache.lastCheck = now
        cache.manifestVersion = remote.manifest_version
        saveCache(cache)
        return
    end

    local answer = showRelease(remote, localVersion)
    if answer == "noupdate" then
        config.update = false
        saveConfig()
        print("Automatic updates disabled.")
        return
    elseif answer ~= "y" then
        cache.lastCheck = now
        saveCache(cache)
        print("Update skipped. The next check will run in 24 hours.")
        return
    end

    updateFromManifest(remote, localVersion, source)
end

local ok, err = pcall(run)
if not ok then
    print("SCADA updater: " .. tostring(err))
    print("Continuing with the installed version.")
end
