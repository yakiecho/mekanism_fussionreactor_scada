local USER = "yakiecho"
local REPO = "mekanism_fussionreactor_scada"

local INSTALL_DIR = "SCADA"
local STAGING_DIR = "SCADA.installing"
local PREVIOUS_DIR = "SCADA.previous"

local CONFIG_FILE = fs.combine(INSTALL_DIR, "config.lua")
local STAGING_CONFIG = fs.combine(STAGING_DIR, "config.lua")
local CONFIG_BACKUP = "config_backup.lua"
local API_BASE = ("https://api.github.com/repos/%s/%s"):format(USER, REPO)
local RAW_BASE = ("https://raw.githubusercontent.com/%s/%s/"):format(USER, REPO)
local CDN_BASE = ("https://cdn.jsdelivr.net/gh/%s/%s@"):format(USER, REPO)
local arguments = {...}
local useGithub = false
for _, argument in ipairs(arguments) do
    if argument == "--github" then useGithub = true end
end

local files = {}

local function setColors(fg, bg)
    term.setTextColor(fg or colors.white)
    term.setBackgroundColor(bg or colors.black)
end

local function writeAt(x, y, value, fg, bg, maxWidth)
    local screenW, screenH = term.getSize()
    if y < 1 or y > screenH or x > screenW then return end

    local text = tostring(value or "")
    local width = math.max(0, math.min(maxWidth or (screenW - x + 1), screenW - x + 1))
    setColors(fg, bg)
    term.setCursorPos(math.max(1, x), y)
    write(text:sub(1, width))
end

local function drawProgress(stage, detail, current, total, message)
    local screenW, screenH = term.getSize()
    local panelW = math.max(1, math.min(46, screenW - 2))
    local panelH = math.max(7, math.min(11, screenH - 2))
    local x = math.max(1, math.floor((screenW - panelW) / 2) + 1)
    local y = math.max(1, math.floor((screenH - panelH) / 2) + 1)
    local barW = math.max(1, panelW - 4)
    local barY = y + math.min(6, math.max(4, panelH - 3))

    term.setBackgroundColor(colors.black)
    term.setTextColor(colors.white)
    term.clear()

    for row = y, y + panelH - 1 do
        writeAt(x, row, string.rep(" ", panelW), colors.white, colors.gray, panelW)
    end

    writeAt(x, y, "+" .. string.rep("-", math.max(0, panelW - 2)) .. "+",
        colors.cyan, colors.black, panelW)
    for row = y + 1, y + panelH - 2 do
        writeAt(x, row, "|", colors.cyan, colors.gray, 1)
        writeAt(x + panelW - 1, row, "|", colors.cyan, colors.gray, 1)
    end
    writeAt(x, y + panelH - 1,
        "+" .. string.rep("-", math.max(0, panelW - 2)) .. "+",
        colors.cyan, colors.black, panelW)

    writeAt(x + 2, y + 1, "MEKANISM FISSION SCADA", colors.cyan, colors.gray, panelW - 4)
    writeAt(x + 2, y + 2, tostring(stage or "INSTALLING"),
        colors.white, colors.gray, panelW - 4)
    writeAt(x + 2, y + 3, tostring(detail or ""),
        colors.lightGray, colors.gray, panelW - 4)
    if panelH >= 9 then
        writeAt(x + 2, y + panelH - 3, "CDN  /  jsDelivr",
            colors.lightGray, colors.gray, panelW - 4)
    end

    local percent = total > 0 and math.max(0, math.min(1, current / total)) or 0
    local filled = math.floor(barW * percent)
    writeAt(x + 2, barY, string.rep(" ", barW), colors.white, colors.gray, barW)
    if filled > 0 then
        writeAt(x + 2, barY, string.rep(" ", filled),
            colors.white, colors.lime, filled)
    end
    writeAt(x + 2, barY + 1,
        string.format("%d/%d files  %d%%", current or 0, total or 0, math.floor(percent * 100)),
        colors.white, colors.gray, barW)

    if message then
        writeAt(x + 2, y + panelH - 2, message, colors.lightGray, colors.gray, panelW - 4)
    end
end

local function requestBody(url, label)
    local response, reason = http.get(url)
    if not response then
        error((label or "HTTP request failed") .. ": " .. tostring(reason or url), 0)
    end

    local ok, body = pcall(response.readAll)
    pcall(response.close)
    if not ok then
        error("Cannot read response: " .. tostring(body), 0)
    end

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
        if seen[item.path] then
            error("Duplicate file in CDN manifest: " .. item.path, 0)
        end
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

local function writeFile(path, value)
    local directory = fs.getDir(path)
    if directory ~= "" and not fs.exists(directory) then
        fs.makeDir(directory)
    end

    local file, reason = fs.open(path, "w")
    if not file then
        error("Cannot write " .. path .. ": " .. tostring(reason), 0)
    end

    local ok, writeError = pcall(file.write, value)
    pcall(file.close)
    if not ok then
        error("Cannot save " .. path .. ": " .. tostring(writeError), 0)
    end
end

local function downloadFile(item, index, total)
    drawProgress("DOWNLOADING FILES", item.path, index - 1, total)
    local body = requestBody(baseUrl .. item.path, "CDN download failed: " .. item.path)

    if #body ~= item.size then
        error("Size mismatch for " .. item.path, 0)
    end
    if type(sha256) ~= "function" or sha256(body) ~= string.lower(item.sha256) then
        error("SHA-256 mismatch for " .. item.path, 0)
    end

    writeFile(fs.combine(STAGING_DIR, item.path), body)
    drawProgress("DOWNLOADING FILES", item.path, index, total)
end

local function backupConfig()
    if fs.exists(CONFIG_BACKUP) then fs.delete(CONFIG_BACKUP) end
    if fs.exists(CONFIG_FILE) then
        drawProgress("BACKING UP SETTINGS", "Preserving your current config.lua",
            #files, #files)
        fs.copy(CONFIG_FILE, CONFIG_BACKUP)
    end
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
    if not fs.exists(CONFIG_BACKUP) or not fs.exists(STAGING_CONFIG) then return end

    drawProgress("MIGRATING SETTINGS", "Keeping compatible options and monitor assignments",
        #files, #files)
    local oldOk, oldConfig = pcall(dofile, CONFIG_BACKUP)
    local newOk, newConfig = pcall(dofile, STAGING_CONFIG)

    if not oldOk or type(oldConfig) ~= "table" then
        error("Cannot read the previous config backup.", 0)
    end
    if not newOk or type(newConfig) ~= "table" then
        error("The downloaded config.lua is invalid.", 0)
    end

    mergeKnownConfig(newConfig, oldConfig)
    writeFile(STAGING_CONFIG, "return " .. textutils.serialize(newConfig))
end

local function swapInstallation()
    if fs.exists(PREVIOUS_DIR) then fs.delete(PREVIOUS_DIR) end

    local movedOld = false
    if fs.exists(INSTALL_DIR) then
        fs.move(INSTALL_DIR, PREVIOUS_DIR)
        movedOld = true
    end

    local ok, reason = pcall(fs.move, STAGING_DIR, INSTALL_DIR)
    if not ok then
        if movedOld and fs.exists(PREVIOUS_DIR) then
            local restoreOk, restoreError = pcall(fs.move, PREVIOUS_DIR, INSTALL_DIR)
            if not restoreOk then
                error("Install failed and the previous folder could not be restored: " ..
                    tostring(restoreError), 0)
            end
        end
        error("Cannot activate downloaded SCADA folder: " .. tostring(reason), 0)
    end

    if fs.exists(PREVIOUS_DIR) then fs.delete(PREVIOUS_DIR) end
end

local function installStartup()
    local startupCode = [[
package.path = "/SCADA/?.lua;" .. package.path
print("Starting SCADA...")

local config = dofile("/SCADA/config.lua")
if config.setupComplete ~= true or config.systemSetupPrompted ~= true then
    shell.run("/SCADA/setup_scenario/welcome.lua")
end

shell.run("/SCADA/updater.lua")
shell.run("/SCADA/scada.lua")
]]
    drawProgress("FINALIZING", "Installing startup.lua", #files, #files)
    writeFile("startup.lua", startupCode)
end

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

local function collectRepositoryFiles()
    drawProgress("READING REPOSITORY", "Reading GitHub tree", 0, 0)
    local commit = requestJson(API_BASE .. "/commits/main", "GitHub commit")
    if type(commit.sha) ~= "string" or type(commit.commit) ~= "table"
        or type(commit.commit.tree) ~= "table" or type(commit.commit.tree.sha) ~= "string" then
        error("GitHub returned an invalid commit/tree response", 0)
    end
    local tree = requestJson(API_BASE .. "/git/trees/" .. commit.commit.tree.sha .. "?recursive=1",
        "GitHub recursive tree")
    if type(tree.tree) ~= "table" then error("GitHub tree response has no file list", 0) end
    local result = {}
    for _, entry in ipairs(tree.tree) do
        if entry.type == "blob" and RUNTIME_FILES[entry.path] then
            result[#result + 1] = {path = entry.path, sha = entry.sha, size = tonumber(entry.size) or 0}
        end
    end
    if #result == 0 then error("GitHub returned no SCADA runtime files", 0) end
    table.sort(result, function(a, b)
        if a.path == "config.lua" then return true end
        if b.path == "config.lua" then return false end
        return a.path < b.path
    end)
    return commit.sha, result
end

local function downloadRepositoryFiles(source)
    local sourceRef, entries = collectRepositoryFiles()
    files = entries
    local total = #entries
    local baseUrl = source == "github" and (RAW_BASE .. sourceRef .. "/")
        or (CDN_BASE .. sourceRef .. "/")
    for index, item in ipairs(entries) do
        drawProgress(source == "github" and "GITHUB DOWNLOAD" or "CDN DOWNLOAD",
            item.path, index - 1, total, string.format("%d/%d files", index - 1, total))
        local url = baseUrl .. item.path
        if source == "github" then url = url .. "?v=" .. item.sha end
        local body = requestBody(url, source .. " download failed: " .. item.path)
        if item.size > 0 and #body ~= item.size then error("Size mismatch for " .. item.path, 0) end
        writeFile(fs.combine(STAGING_DIR, item.path), body)
        drawProgress(source == "github" and "GITHUB DOWNLOAD" or "CDN DOWNLOAD",
            item.path, index, total, string.format("%d/%d files", index, total))
        sleep(0)
    end
    return sourceRef
end

local function installFromGithub()
    if fs.exists(STAGING_DIR) then fs.delete(STAGING_DIR) end
    fs.makeDir(STAGING_DIR)
    backupConfig()
    downloadRepositoryFiles("github")
    migrateConfig()
    installStartup()
    swapInstallation()
    if fs.exists(CONFIG_BACKUP) then fs.delete(CONFIG_BACKUP) end
    drawProgress("INSTALLATION COMPLETE", "GitHub source", #files, #files, "Installed into /SCADA")
    sleep(2)
end

local function installFromCdn()
    if fs.exists(STAGING_DIR) then fs.delete(STAGING_DIR) end
    fs.makeDir(STAGING_DIR)
    backupConfig()
    local sourceRef = downloadRepositoryFiles("jsdelivr")
    migrateConfig()
    installStartup()
    swapInstallation()
    if fs.exists(CONFIG_BACKUP) then fs.delete(CONFIG_BACKUP) end
    drawProgress("INSTALLATION COMPLETE", "jsDelivr / " .. sourceRef:sub(1, 7),
        #files, #files, "Installed into /SCADA")
    sleep(2)
end

local function install()
    if useGithub then return installFromGithub() end
    return installFromCdn()
end

local ok, reason = pcall(install)
if not ok then
    if fs.exists(STAGING_DIR) then pcall(fs.delete, STAGING_DIR) end
    drawProgress("INSTALLATION FAILED", tostring(reason or "Unknown error"),
        0, 0, "Previous SCADA files were kept when possible.")
end
