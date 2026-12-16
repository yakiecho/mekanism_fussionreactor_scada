local ui = dofile("/SCADA/ui.lua")
local VERSION_PATH = "/SCADA/version.json"

local function loadVersion()
    if not fs.exists(VERSION_PATH) then
        return nil
    end
    local file = fs.open(VERSION_PATH, "r")
    if not file then return nil end
    local body = file.readAll()
    file.close()
    local ok, value = pcall(textutils.unserializeJSON, body)
    if not ok or type(value) ~= "table" then return nil end
    return value
end

local function draw(version, errorText)
    ui.clear()
    local w, h = term.getSize()
    ui.title("MEKANISM FISSION SCADA  /  ABOUT")
    ui.panel(2, 3, w - 2, h - 5, "ABOUT THE PROGRAM")

    local name = "MEKANISM FISSION SCADA"
    local versionText = version and tostring(version.version or "unknown") or "UNKNOWN"
    local buildText = version and tostring(version.build or 0) or "UNKNOWN"
    local manifestText = version and tostring(version.manifest_version or 0) or "UNKNOWN"
    local dateText = version and tostring(version.date or "unknown") or "UNKNOWN"

    ui.label(4, 5, name, ui.theme.cyan)
    ui.label(4, 7, "Version        : " .. versionText, ui.theme.text)
    ui.label(4, 8, "Build          : " .. buildText, ui.theme.text)
    ui.label(4, 9, "Manifest       : " .. manifestText, ui.theme.text)
    ui.label(4, 10, "Build date     : " .. dateText, ui.theme.text)

    if errorText then
        ui.label(4, 12, errorText, ui.theme.red)
    else
        ui.label(4, 12, "SCADA control and monitoring software for Mekanism.", ui.theme.textDark)
    end

    ui.button(4, h - 5, 22, "CHECK FOR UPDATES", ui.theme.green, true, "UPDATE")
    ui.button(w - 18, h - 5, 14, "BACK", ui.theme.blue, true, "BACK")
    ui.status("Check the installed release or launch the update checker.", ui.theme.blue)
end

while true do
    local version = loadVersion()
    draw(version)
    local event, _, x, y = os.pullEvent()
    local action
    if event == "mouse_click" or event == "monitor_touch" then
        action = ui.getButton(x, y)
    end

    if action == "UPDATE" then
        term.clear()
        term.setCursorPos(1, 1)
        shell.run("/SCADA/updater.lua", "--force")
        print("")
        print("Press any key to return to About.")
        os.pullEvent("key")
    elseif action == "BACK" or (event == "key" and x == (keys or {}).escape) then
        return
    end
end
