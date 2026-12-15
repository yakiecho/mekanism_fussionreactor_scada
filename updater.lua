local config = require("config")
local USER, REPO, BRANCH = "yakiecho", "mekanism_fussionreactor_scada", "main"
local INSTALL_DIR, STAGING_DIR = "SCADA", "SCADA.update_staging"
local CONFIG_FILE = fs.combine(INSTALL_DIR, "config.lua")
local CONFIG_BACKUP = "config_backup.lua"
local VERSION_FILE = fs.combine(INSTALL_DIR, "version.json")
local CACHE_FILE = fs.combine(INSTALL_DIR, ".update")
local API_BASE = ("https://api.github.com/repos/%s/%s"):format(USER, REPO)
local RAW_BASE = ("https://raw.githubusercontent.com/%s/%s/"):format(USER, REPO)
local CDN_BASE = ("https://cdn.jsdelivr.net/gh/%s/%s@"):format(USER, REPO)
local RUNTIME_FILES = {
    ["AlarmManager.lua"] = true,
    ["AutoController.lua"] = true,
    ["Base64.lua"] = true,
    ["FissionReactor.lua"] = true,
    ["KeycardAuth.lua"] = true,
    ["KeycardCrypto.lua"] = true,
    ["KeycardDB.lua"] = true,
    ["Logger.lua"] = true,
    ["MekanismPowerManager.lua"] = true,
    ["MoreRedControl.lua"] = true,
    ["SafetyController.lua"] = true,
    ["alarm.dfpwm"] = true,
    ["alarm2.dfpwm"] = true,
    ["cardConfigurator.lua"] = true,
    ["config.lua"] = true,
    ["lib/ccryptolib/LICENSE"] = true,
    ["lib/ccryptolib/README.md"] = true,
    ["lib/ccryptolib/blake3.lua"] = true,
    ["lib/ccryptolib/chacha20.lua"] = true,
    ["lib/ccryptolib/config.lua"] = true,
    ["lib/ccryptolib/ed25519.lua"] = true,
    ["lib/ccryptolib/internal/edwards25519.lua"] = true,
    ["lib/ccryptolib/internal/fp.lua"] = true,
    ["lib/ccryptolib/internal/fq.lua"] = true,
    ["lib/ccryptolib/internal/hw.lua"] = true,
    ["lib/ccryptolib/internal/mp.lua"] = true,
    ["lib/ccryptolib/internal/packing.lua"] = true,
    ["lib/ccryptolib/internal/sha512.lua"] = true,
    ["lib/ccryptolib/internal/util.lua"] = true,
    ["lib/ccryptolib/random.lua"] = true,
    ["scada.lua"] = true,
    ["setup_scenario/monitor_setup.lua"] = true,
    ["setup_scenario/power_setup.lua"] = true,
    ["setup_scenario/system_setup.lua"] = true,
    ["setup_scenario/welcome.lua"] = true,
    ["sha256.lua"] = true,
    ["ui.lua"] = true,
    ["updater.lua"] = true,
    ["version.json"] = true,
}

local function requestBody(url, label)
    local response, reason = http.get(url)
    if not response then error((label or "HTTP request failed") .. ": " .. tostring(reason or url), 0) end
    local ok, body = pcall(response.readAll)
    pcall(response.close)
    if not ok then error("Cannot read response: " .. tostring(body), 0) end
    return body
end

local function requestJson(url, label)
    local body = requestBody(url, label)
    local ok, data = pcall(textutils.unserializeJSON, body)
    if not ok or type(data) ~= "table" then error("Invalid JSON from " .. tostring(label or url), 0) end
    return data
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

local function loadCache()
    local body = readFile(CACHE_FILE)
    if not body then return {} end
    local ok, data = pcall(textutils.unserializeJSON, body)
    return ok and type(data) == "table" and data or {}
end

local function mergeKnownConfig(newConfig, oldConfig, parentKey)
    for key, oldValue in pairs(oldConfig) do
        local newValue = newConfig[key]
        if newValue ~= nil then
            if parentKey == nil and (key == "displays" or key == "graphs") and type(oldValue) == "table" then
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
    if not oldOk or type(oldConfig) ~= "table" then error("Cannot read previous config backup", 0) end
    if not newOk or type(newConfig) ~= "table" then error("Downloaded config.lua is invalid", 0) end
    mergeKnownConfig(newConfig, oldConfig)
    writeFile(CONFIG_FILE, "return " .. textutils.serialize(newConfig))
    fs.delete(CONFIG_BACKUP)
end

local function getRemoteTree()
    print("Reading GitHub repository tree...")
    local commit = requestJson(API_BASE .. "/commits/" .. BRANCH, "GitHub commit")
    if type(commit.sha) ~= "string" or type(commit.commit) ~= "table"
        or type(commit.commit.tree) ~= "table" or type(commit.commit.tree.sha) ~= "string" then
        error("GitHub returned an invalid commit/tree response", 0)
    end
    local tree = requestJson(API_BASE .. "/git/trees/" .. commit.commit.tree.sha .. "?recursive=1", "GitHub recursive tree")
    if type(tree.tree) ~= "table" then error("GitHub tree response has no file list", 0) end
    local files = {}
    for _, entry in ipairs(tree.tree) do
        if entry.type == "blob" and RUNTIME_FILES[entry.path] then
            files[#files + 1] = {path = entry.path, sha = entry.sha, size = tonumber(entry.size) or 0}
        end
    end
    if #files == 0 then error("Repository tree contains no SCADA runtime files", 0) end
    table.sort(files, function(a, b)
        if a.path == "config.lua" then return true end
        if b.path == "config.lua" then return false end
        return a.path < b.path
    end)
    return commit.sha, files
end

local function showProgress(index, total, path)
    local width = term.getSize()
    local percent = total > 0 and math.floor(index * 100 / total) or 0
    print(string.format("[%d/%d] %d%%  %s", index, total, percent, path or ""):sub(1, width))
end

local function update()
    local source = string.lower(tostring(config.updateSource or "jsdelivr"))
    if source ~= "github" and source ~= "jsdelivr" then
        error("config.updateSource must be 'github' or 'jsdelivr'", 0)
    end
    local sourceRef, remoteFiles = getRemoteTree()
    local cache = loadCache()
    local cachedFiles = type(cache.files) == "table" and cache.files or {}
    local changed = {}
    for _, item in ipairs(remoteFiles) do
        if cachedFiles[item.path] ~= item.sha or not fs.exists(fs.combine(INSTALL_DIR, item.path)) then
            changed[#changed + 1] = item
        end
    end
    if #changed == 0 then print("SCADA is up to date."); return false end

    print("Update source: " .. (source == "github" and "GitHub" or "jsDelivr"))
    print(string.format("Changed files: %d / %d", #changed, #remoteFiles))
    if fs.exists(STAGING_DIR) then fs.delete(STAGING_DIR) end
    fs.makeDir(STAGING_DIR)
    local baseUrl = source == "github" and (RAW_BASE .. sourceRef .. "/") or (CDN_BASE .. sourceRef .. "/")

    for index, item in ipairs(changed) do
        showProgress(index - 1, #changed, item.path)
        local url = baseUrl .. item.path
        if source == "github" then url = url .. "?v=" .. item.sha end
        local body = requestBody(url, source .. " download failed: " .. item.path)
        if item.size > 0 and #body ~= item.size then error("Size mismatch for " .. item.path, 0) end
        writeFile(fs.combine(STAGING_DIR, item.path), body)
        showProgress(index, #changed, item.path)
        sleep(0)
    end

    if fs.exists(CONFIG_FILE) then
        if fs.exists(CONFIG_BACKUP) then fs.delete(CONFIG_BACKUP) end
        fs.copy(CONFIG_FILE, CONFIG_BACKUP)
    end
    for _, item in ipairs(changed) do
        local sourcePath = fs.combine(STAGING_DIR, item.path)
        local destination = fs.combine(INSTALL_DIR, item.path)
        local directory = fs.getDir(destination)
        if directory ~= "" and not fs.exists(directory) then fs.makeDir(directory) end
        if fs.exists(destination) then fs.delete(destination) end
        fs.move(sourcePath, destination)
    end
    migrateConfig()
    local obsolete = fs.combine(INSTALL_DIR, "PowerGridManager.lua")
    if fs.exists(obsolete) then fs.delete(obsolete) end

    local fileCache = {}
    for _, item in ipairs(remoteFiles) do fileCache[item.path] = item.sha end
    local version = {}
    local versionBody = readFile(VERSION_FILE)
    if versionBody then
        local ok, data = pcall(textutils.unserializeJSON, versionBody)
        if ok and type(data) == "table" then version = data end
    end
    writeFile(CACHE_FILE, textutils.serializeJSON({
        sourceRef = sourceRef, source = source, version = version.version,
        build = version.build, files = fileCache
    }))
    if fs.exists(STAGING_DIR) then fs.delete(STAGING_DIR) end
    print(string.format("SCADA update complete. %d files installed.", #changed))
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
