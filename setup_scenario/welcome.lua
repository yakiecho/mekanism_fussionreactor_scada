local ui = dofile("/SCADA/ui.lua")
local config = dofile("/SCADA/config.lua")

local function waitClick()
    while true do
        local _,_,x,y = os.pullEvent("mouse_click")
        local button = ui.getButton(x,y)
        if button then return button end
    end
end

local function draw()
    ui.clear()
    local w,h = term.getSize()
    ui.title("MEKANISM FISSION SCADA  /  COMMISSIONING")

    local px,py = 2,3
    ui.panel(px,py,w-2,h-5,"FIRST START WIZARD")

    ui.label(px+3,py+2,"Welcome to Mekanism Fission Reactor SCADA",ui.theme.cyan)
    ui.label(px+3,py+4,"This wizard configures the displays connected to this computer.")
    ui.label(px+3,py+5,"You can assign a main panel, telemetry graphs and diagnostics.")
    ui.separator(py+7)

    ui.label(px+3,py+9,"Version",ui.theme.textDark)
    ui.label(px+20,py+9,tostring(config.version or "1.1.0"),ui.theme.cyan)
    ui.label(px+3,py+10,"Build",ui.theme.textDark)
    ui.label(px+20,py+10,tostring(config.build or "13"),ui.theme.cyan)
    ui.label(px+3,py+11,"Developer",ui.theme.textDark)
    ui.label(px+20,py+11,"yakiecho",ui.theme.cyan)

    local status = config.setupComplete and "Existing display configuration will be edited." or "Initial configuration is required."
    ui.infoBox(px+3,py+13,w-10,"CONFIGURATION",{
        status,
        "Reactor limits and access credentials will be preserved."
    })

    ui.button(w-19,h-2,16,config.setupComplete and "EDIT DISPLAYS" or "CONTINUE",ui.theme.green,true)
    ui.status("SCADA SETUP  |  "..(config.setupComplete and "RECONFIGURATION" or "FIRST RUN"),ui.theme.blue)
end

draw()
while waitClick() ~= (config.setupComplete and "EDIT DISPLAYS" or "CONTINUE") do end
shell.run("/SCADA/setup_scenario/monitor_setup.lua")
