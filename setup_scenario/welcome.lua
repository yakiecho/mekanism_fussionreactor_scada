local ui = dofile("/SCADA/ui.lua")
local CONFIG_PATH = "/SCADA/config.lua"
local config = dofile(CONFIG_PATH)

local function refreshConfig()
    config = dofile(CONFIG_PATH)
end

local function draw()
    ui.clear()
    local w, h = term.getSize()
    ui.title("MEKANISM FISSION SCADA  /  CONTROL CENTER")
    ui.panel(2, 3, w - 2, h - 5, "SYSTEM COMMISSIONING")

    ui.label(4, 5, "Configure and manage SCADA from this interface.", ui.theme.cyan)
    ui.label(4, 7, "Displays   : " .. (config.setupComplete and "CONFIGURED" or "NEEDS SETUP"),
        config.setupComplete and ui.theme.green or ui.theme.orange)
    ui.label(4, 8, "System     : " .. (config.systemSetupPrompted and "CONFIGURED" or "OPTIONAL SETUP"),
        config.systemSetupPrompted and ui.theme.green or ui.theme.orange)
    ui.label(4, 9, "Keycards   : " .. (config.keycards and config.keycards.enabled and "ENABLED" or "DISABLED"),
        config.keycards and config.keycards.enabled and ui.theme.green or ui.theme.textDark)

    ui.button(4, 11, 18, "DISPLAY SETUP", ui.theme.blue, true, "DISPLAYS")
    ui.button(w - 22, 11, 18, "SYSTEM SETTINGS", ui.theme.green, true, "SYSTEM")
    ui.button(4, 14, 18, "KEYCARD MANAGER", ui.theme.orange, true, "CARDS")
    ui.button(w - 22, 14, 18, "START SCADA", ui.theme.green, config.setupComplete == true, "START")
    ui.button(4, 17, 18, "ABOUT / UPDATES", ui.theme.cyan, true, "ABOUT")

    ui.status("Touch or mouse controls  |  each setup screen saves its own changes.", ui.theme.blue)
end

while true do
    draw()
    local event, _, x, y = os.pullEvent()
    local action
    if event == "mouse_click" or event == "monitor_touch" then
        action = ui.getButton(x, y)
    end

    if action == "DISPLAYS" then
        shell.run("/SCADA/setup_scenario/monitor_setup.lua")
        refreshConfig()
    elseif action == "SYSTEM" then
        shell.run("/SCADA/setup_scenario/system_setup.lua")
        refreshConfig()
    elseif action == "CARDS" then
        shell.run("/SCADA/cardConfigurator.lua")
        refreshConfig()
    elseif action == "ABOUT" then
        shell.run("/SCADA/setup_scenario/about.lua")
    elseif action == "START" and config.setupComplete == true then
        if config.systemSetupPrompted ~= true then
            shell.run("/SCADA/setup_scenario/system_setup.lua")
            refreshConfig()
        end
        return
    end
end