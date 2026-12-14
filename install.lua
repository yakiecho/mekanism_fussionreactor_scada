local USER = "yakiecho"
local REPO = "mekanism_fussionreactor_scada"

local INSTALL_DIR = "SCADA"
local STAGING_DIR = "SCADA.installing"
local PREVIOUS_DIR = "SCADA.previous"

local CONFIG_FILE = fs.combine(INSTALL_DIR, "config.lua")
local STAGING_CONFIG = fs.combine(STAGING_DIR, "config.lua")
local CONFIG_BACKUP = "config_backup.lua"

local API = ("https://api.github.com/repos/%s/%s/contents"):format(USER, REPO)

-- Do not copy the installer into the installed SCADA folder.
local ignore = {
    ["install.lua"] = true,
    [".update"] = true,
}

local files = {}
local scanCount = 0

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

local function drawProgress(stage, detail, current, total, indeterminate, message)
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

    -- Compact framed panel. Only standard ComputerCraft terminal methods are used.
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
        writeAt(x + 2, y + panelH - 3, "GITHUB  /  " .. USER .. "/" .. REPO,
            colors.lightGray, colors.gray, panelW - 4)
    end

    -- Progress bar: determinate during download, moving segment while indexing.
    writeAt(x + 2, barY, string.rep(" ", barW), colors.white, colors.gray, barW)
    if indeterminate then
        local segment = math.min(5, barW)
        local travel = math.max(1, barW - segment + 1)
        local position = (scanCount % travel) + 1
        writeAt(x + 2 + position - 1, barY, string.rep(" ", segment),
            colors.white, colors.blue, segment)
    else
        local percent = total > 0 and math.max(0, math.min(1, current / total)) or 0
        local filled = math.floor(barW * percent)
        if filled > 0 then
            writeAt(x + 2, barY, string.rep(" ", filled),
                colors.white, colors.lime, filled)
        end
        local countText = string.format("%d/%d files  %d%%",
            current or 0, total or 0, math.floor(percent * 100))
        writeAt(x + 2, barY + 1, countText, colors.white, colors.gray, barW)
    end

    if message then
        writeAt(x + 2, y + panelH - 2, message, colors.lightGray, colors.gray, panelW - 4)
    elseif indeterminate then
        writeAt(x + 2, barY + 1, tostring(current or 0) .. " folders checked",
            colors.lightGray, colors.gray, barW)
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
        error("Invalid GitHub API response: " .. tostring(label or url), 0)
    end
    if data.message then
        error("GitHub API: " .. tostring(data.message), 0)
    end

    return data
end

local function shouldIgnore(item)
    local path = tostring(item.path or item.name or "")
    local baseName = path:match("([^/]+)$") or path
    return ignore[path] == true or ignore[baseName] == true
end

local function collectFiles(apiUrl, currentPath)
    scanCount = scanCount + 1
    drawProgress("READING REPOSITORY", currentPath == "" and "Repository root" or currentPath,
        #files, 0, true)

    local entries = requestJson(apiUrl, currentPath)
    for _, item in ipairs(entries) do
        if item.type == "dir" then
            collectFiles(item.url, item.path or currentPath)
        elseif item.type == "file" and not shouldIgnore(item) then
            files[#files + 1] = item
        end
    end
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
    local relativePath = tostring(item.path or item.name)
    drawProgress("DOWNLOADING FILES", relativePath, index - 1, total, false)

    if type(item.download_url) ~= "string" or item.download_url == "" then
        error("Missing download URL for " .. relativePath, 0)
    end

    local url = item.download_url .. "?v=" .. tostring(item.sha or "")
    local body = requestBody(url, "Download failed: " .. relativePath)
    local destination = fs.combine(STAGING_DIR, relativePath)
    writeFile(destination, body)

    drawProgress("DOWNLOADING FILES", relativePath, index, total, false)
end

local function backupConfig()
    if fs.exists(CONFIG_BACKUP) then
        fs.delete(CONFIG_BACKUP)
    end

    if fs.exists(CONFIG_FILE) then
        drawProgress("BACKING UP SETTINGS", "Preserving your current config.lua",
            #files, #files, false)
        fs.copy(CONFIG_FILE, CONFIG_BACKUP)
    end
end

local function mergeKnownConfig(newConfig, oldConfig, parentKey)
    for key, oldValue in pairs(oldConfig) do
        local newValue = newConfig[key]

        if newValue ~= nil then
            if (parentKey == nil and (key == "displays" or key == "graphs"))
                and type(oldValue) == "table" then
                -- These are user-defined maps. Keep monitor names and custom graph entries.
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
    if not fs.exists(CONFIG_BACKUP) or not fs.exists(STAGING_CONFIG) then
        return
    end

    drawProgress("MIGRATING SETTINGS", "Keeping compatible options and monitor assignments",
        #files, #files, false)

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
    if fs.exists(PREVIOUS_DIR) then
        fs.delete(PREVIOUS_DIR)
    end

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
        error("Cannot activate the downloaded SCADA folder: " .. tostring(reason), 0)
    end

    if fs.exists(PREVIOUS_DIR) then
        fs.delete(PREVIOUS_DIR)
    end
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

    drawProgress("FINALIZING", "Installing startup.lua", #files, #files, false)
    writeFile("startup.lua", startupCode)
end

local function install()
    drawProgress("PREPARING INSTALLATION", "Connecting to GitHub", 0, 0, true)

    if fs.exists(STAGING_DIR) then
        fs.delete(STAGING_DIR)
    end
    fs.makeDir(STAGING_DIR)

    collectFiles(API, "")
    table.sort(files, function(a, b)
        return tostring(a.path) < tostring(b.path)
    end)

    if #files == 0 then
        error("GitHub returned no installable files.", 0)
    end

    backupConfig()

    for index, item in ipairs(files) do
        downloadFile(item, index, #files)
    end

    migrateConfig()
    installStartup()
    swapInstallation()

    if fs.exists(CONFIG_BACKUP) then
        fs.delete(CONFIG_BACKUP)
    end

    drawProgress("INSTALLATION COMPLETE", "SCADA is ready to start",
        #files, #files, false, "Installed into /SCADA")
    sleep(2)
end

local ok, reason = pcall(install)
if not ok then
    if fs.exists(STAGING_DIR) then
        pcall(fs.delete, STAGING_DIR)
    end

    local message = tostring(reason or "Unknown error")
    drawProgress("INSTALLATION FAILED", message, 0, 0, false,
        "Previous SCADA files were kept when possible.")
end
