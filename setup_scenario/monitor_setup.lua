local ui = dofile("/SCADA/ui.lua")
local config = dofile("/SCADA/config.lua")


local roles = {
    {id="mainscada", label="Main SCADA", description="Reactor metrics and operator controls"},
    {id="graph", label="Telemetry graph", description="Configurable live history charts"},
    {id="sensors", label="Sensor panel", description="Polling, safety, peripheral and alarm LEDs"},
    {id="reactor", label="Reactor status", description="Compact reactor state and diagnostics"},
    {id="power", label="Power distribution", description="Live generator, load, battery, tank and turbine telemetry"},
    {id="unused", label="Unused", description="Do not render a SCADA screen here"},
}

local selectedMonitor, selectedRole = 1, 1
local monitorScroll, roleScroll = 0, 0
local graphFields = {
    "temperature", "burnRate", "actualBurnRate", "fuelPercent", "fuelAmount",
    "fuelCapacity", "coolantPercent", "coolantAmount", "coolantCapacity",
    "coolantNeeded", "wastePercent", "wasteAmount", "wasteCapacity",
    "heatedCoolantPercent", "heatedCoolantAmount", "heatedCoolantCapacity",
    "heatedCoolantNeeded", "damage", "mekProduction", "generatorProduction",
    "turbineProduction", "mekConsumption", "matrixInput", "matrixOutput",
    "matrixStoredEnergy", "matrixCapacity", "storageEnergy", "storageCapacity",
    "totalStoredEnergy", "totalStorageCapacity", "matrixChargePercent",
    "turbineSteamPercent", "boilerWaterPercent", "boilerTemperature",
    "boilerSteamPercent", "storageChargePercent", "reserveCoolantPercent"
}

local function detectMonitors()
    local names = {}
    for _,name in ipairs(peripheral.getNames()) do
        if peripheral.getType(name) == "monitor" then
            names[#names+1] = name
        end
    end
    table.sort(names)
    return names
end

local function assignedRole(name)
    return config.displays and config.displays[name] or "unused"
end

local function roleIndex(id)
    for i,role in ipairs(roles) do if role.id == id then return i end end
    return #roles
end

local function saveConfig()
    local file = fs.open("/SCADA/config.lua","w")
    if not file then error("Cannot write /SCADA/config.lua") end
    file.write("return "..textutils.serialize(config))
    file.close()
end

local function configureGraph(name)
    config.graphs = config.graphs or {}
    local current = config.graphs[name] or {}
    local selected, old = {}, {}
    for _, field in ipairs(current.fields or {"temperature", "burnRate"}) do
        old[field] = true
    end
    for i, field in ipairs(graphFields) do selected[i] = old[field] == true end

    local cursor, scroll = 1, 0
    local history = math.max(30, math.min(600, tonumber(current.history) or 120))
    local interval = math.max(0.2, math.min(60, tonumber(current.sampleInterval) or 1))
    local keyCodes = keys or {}

    local function save()
        local fields = {}
        for i, field in ipairs(graphFields) do
            if selected[i] then fields[#fields + 1] = field end
        end
        if #fields == 0 then fields = {"temperature"} end
        config.graphs[name] = {fields=fields, history=history, sampleInterval=interval}
    end

    while true do
        ui.clear()
        local w, h = term.getSize()
        ui.title("DISPLAY CONFIGURATION  /  GRAPH FIELDS")
        ui.panel(2, 3, w - 2, h - 5, "SELECT TELEMETRY SERIES  :  " .. name)
        local visible = math.max(1, math.min(#graphFields, h - 11))
        if cursor <= scroll then scroll = cursor - 1 end
        if cursor > scroll + visible then scroll = cursor - visible end
        scroll = math.max(0, math.min(math.max(0, #graphFields - visible), scroll))

        for i = 1, math.min(visible, #graphFields - scroll) do
            local index = i + scroll
            local field = graphFields[index]
            local mark = selected[index] and "[X] " or "[ ] "
            local label = (index == cursor and "> " or "  ") .. mark .. field
            ui.button(4, 4 + i, w - 8, label,
                index == cursor and colors.blue or ui.theme.panelDark,
                true, "FIELD:" .. tostring(index))
        end

        ui.label(4, h - 4, "History: " .. history .. " samples", ui.theme.cyan)
        ui.label(27, h - 4, "Interval: " .. string.format("%.1fs", interval), ui.theme.cyan)
        ui.button(2, h - 2, 7, "HIST -", ui.theme.gray, true, "HIST_MINUS")
        ui.button(10, h - 2, 7, "HIST +", ui.theme.gray, true, "HIST_PLUS")
        ui.button(18, h - 2, 7, "RATE -", ui.theme.gray, true, "RATE_MINUS")
        ui.button(26, h - 2, 7, "RATE +", ui.theme.gray, true, "RATE_PLUS")
        ui.button(w - 17, h - 2, 8, "SAVE", ui.theme.green, true, "GRAPH_SAVE")
        ui.button(w - 9, h - 2, 8, "CANCEL", ui.theme.red, true, "GRAPH_CANCEL")
        ui.status("UP/DOWN select  |  SPACE toggles  |  ENTER saves  |  ESC cancels", ui.theme.blue)

        local event, a, b, c = os.pullEvent()
        if event == "key" then
            if a == keyCodes.up then
                cursor = math.max(1, cursor - 1)
            elseif a == keyCodes.down then
                cursor = math.min(#graphFields, cursor + 1)
            elseif a == keyCodes.pageUp then
                cursor = math.max(1, cursor - visible)
            elseif a == keyCodes.pageDown then
                cursor = math.min(#graphFields, cursor + visible)
            elseif a == keyCodes.space then
                selected[cursor] = not selected[cursor]
            elseif a == keyCodes.enter then
                save()
                return
            elseif a == keyCodes.escape then
                return
            end
        elseif event == "char" and a == " " then
            selected[cursor] = not selected[cursor]
        elseif event == "mouse_scroll" then
            if a < 0 then cursor = math.max(1, cursor - 1)
            elseif a > 0 then cursor = math.min(#graphFields, cursor + 1) end
        elseif event == "mouse_click" then
            local action = ui.getButton(b, c)
            if action == "HIST_MINUS" then history = math.max(30, history - 30)
            elseif action == "HIST_PLUS" then history = math.min(600, history + 30)
            elseif action == "RATE_MINUS" then
                interval = math.max(0.2, math.floor((interval - 0.2) * 10 + 0.5) / 10)
            elseif action == "RATE_PLUS" then
                interval = math.min(60, math.floor((interval + 0.2) * 10 + 0.5) / 10)
            elseif action == "GRAPH_SAVE" then
                save()
                return
            elseif action == "GRAPH_CANCEL" then
                return
            elseif action and action:sub(1, 6) == "FIELD:" then
                local index = tonumber(action:sub(7))
                if index and graphFields[index] then
                    cursor = index
                    selected[index] = not selected[index]
                end
            end
        end
    end
end

local function draw(names)
    ui.clear()
    local w,h=term.getSize()
    ui.title("MEKANISM FISSION SCADA  /  DISPLAY CONFIGURATION")
    ui.panel(1,3,math.floor(w*0.48),h-5,"DETECTED MONITORS")
    ui.panel(math.floor(w*0.48)+2,3,w-math.floor(w*0.48)-2,h-5,"DISPLAY ROLE")

    local leftX=3
    local rightX=math.floor(w*0.48)+4
    local visible=math.max(1,h-9)
    for i=1,math.min(visible,#names-monitorScroll) do
        local index=i+monitorScroll
        local name=names[index]
        local current=assignedRole(name)
        local label=name.."  ["..current.."]"
        ui.label(leftX,4+i,label,colors.white,index==selectedMonitor and colors.blue or ui.theme.panelDark)
    end
    for i=1,math.min(visible,#roles-roleScroll) do
        local index=i+roleScroll
        local role=roles[index]
        ui.label(rightX,4+i,role.label,colors.white,index==selectedRole and colors.blue or ui.theme.panelDark)
    end

    local desc=roles[selectedRole].description
    ui.label(3,h-4,desc,ui.theme.textDark,nil)
    ui.button(2,h-2,8,"ASSIGN",ui.theme.green,#names>0,"ASSIGN")
    local selectedName = names[selectedMonitor]
    local configureRole = selectedName and assignedRole(selectedName) or "unused"
    local canConfigure = configureRole == "power" or configureRole == "graph"
    ui.button(10,h-2,10,"CONFIGURE",ui.theme.blue,canConfigure,"CONFIGURE")
    ui.button(w-34,h-2,10,"< MON",ui.theme.gray,monitorScroll>0,"MON_PREV")
    ui.button(w-23,h-2,10,"MON >",ui.theme.gray,monitorScroll+visible<#names,"MON_NEXT")
    ui.button(w-12,h-2,10,"FINISH",ui.theme.green,true,"FINISH")
    ui.status(tostring(#names).." monitor(s) detected  |  "..tostring(selectedMonitor).."/"..tostring(math.max(1,#names)).." selected",ui.theme.blue)
end

local names=detectMonitors()
config.displays=config.displays or {}
config.graphs=config.graphs or {}

if #names==0 then
    ui.clear()
    ui.title("DISPLAY CONFIGURATION")
    local w,h=term.getSize()
    ui.infoBox(2,4,math.max(20,w-2),"NO MONITORS FOUND",{
        "Connect at least one monitor to use the SCADA display.",
        "You can run this setup again after connecting monitors."
    })
    ui.button(math.max(2,w-14),h-2,12,"FINISH",ui.theme.green,true,"FINISH")
    while true do
        local event,a,b,c=os.pullEvent()
        if event=="mouse_click" and ui.getButton(b,c)=="FINISH" then break end
        if event=="key" and a==keys.enter then break end
    end
else
    local focus="roles"

    local function keepVisible()
        local _,h=term.getSize()
        local visible=math.max(1,h-9)
        if selectedMonitor<=monitorScroll then
            monitorScroll=math.max(0,selectedMonitor-1)
        elseif selectedMonitor>monitorScroll+visible then
            monitorScroll=selectedMonitor-visible
        end
        if selectedRole<=roleScroll then
            roleScroll=math.max(0,selectedRole-1)
        elseif selectedRole>roleScroll+visible then
            roleScroll=selectedRole-visible
        end
        monitorScroll=math.max(0,math.min(math.max(0,#names-visible),monitorScroll))
        roleScroll=math.max(0,math.min(math.max(0,#roles-visible),roleScroll))
    end

    local function assignSelected()
        if #names==0 then return end
        local name=names[selectedMonitor]
        local role=roles[selectedRole].id
        if role=="unused" then
            config.displays[name]=nil
        else
            config.displays[name]=role
        end
    end

    local function openPowerConfig()
        dofile("/SCADA/setup_scenario/power_setup.lua")
        local saved=dofile("/SCADA/config.lua")
        -- The power setup child writes these sections to disk. Refresh every
        -- section it owns so the parent monitor setup cannot overwrite them
        -- with stale in-memory values when it saves later.
        config.power = saved.power or config.power
        config.moreRed = saved.moreRed or config.moreRed
        config.remote = saved.remote or config.remote
        config.notifications = saved.notifications or config.notifications
    end

    while true do
        selectedMonitor=math.max(1,math.min(selectedMonitor,#names))
        selectedRole=math.max(1,math.min(selectedRole,#roles))
        keepVisible()
        draw(names)

        local event,a,b,c=os.pullEvent()
        local w,h=term.getSize()
        local visible=math.max(1,h-9)
        local split=math.floor(w*0.48)

        if event=="key" then
            if a==keys.up then
                if focus=="monitors" then
                    selectedMonitor=math.max(1,selectedMonitor-1)
                else
                    selectedRole=math.max(1,selectedRole-1)
                end
            elseif a==keys.down then
                if focus=="monitors" then
                    selectedMonitor=math.min(#names,selectedMonitor+1)
                else
                    selectedRole=math.min(#roles,selectedRole+1)
                end
            elseif a==keys.pageUp then
                if focus=="monitors" then
                    selectedMonitor=math.max(1,selectedMonitor-visible)
                else
                    selectedRole=math.max(1,selectedRole-visible)
                end
            elseif a==keys.pageDown then
                if focus=="monitors" then
                    selectedMonitor=math.min(#names,selectedMonitor+visible)
                else
                    selectedRole=math.min(#roles,selectedRole+visible)
                end
            elseif a==keys.tab then
                focus=focus=="monitors" and "roles" or "monitors"
            elseif a==keys.enter then
                assignSelected()
            elseif a==keys.escape then
                break
            end
        elseif event=="mouse_scroll" then
            local direction,mouseX=a,b
            if mouseX and mouseX<split then
                focus="monitors"
                selectedMonitor=math.max(1,math.min(#names,selectedMonitor+direction))
            else
                focus="roles"
                selectedRole=math.max(1,math.min(#roles,selectedRole+direction))
            end
        elseif event=="mouse_click" then
            local action=ui.getButton(b,c)
            if action=="ASSIGN" then
                assignSelected()
            elseif action=="CONFIGURE" then
                local monitorName = names[selectedMonitor]
                local role = monitorName and assignedRole(monitorName) or "unused"
                if role == "graph" and monitorName then
                    configureGraph(monitorName)
                elseif role == "power" then
                    openPowerConfig()
                end
            elseif action=="MON_PREV" then
                monitorScroll=math.max(0,monitorScroll-1)
                selectedMonitor=math.max(1,selectedMonitor-1)
                focus="monitors"
            elseif action=="MON_NEXT" then
                monitorScroll=math.min(math.max(0,#names-visible),monitorScroll+1)
                selectedMonitor=math.min(#names,selectedMonitor+1)
                focus="monitors"
            elseif action=="FINISH" then
                break
            elseif b<split and c>=5 and c<5+visible then
                focus="monitors"
                selectedMonitor=math.max(1,math.min(#names,c-4+monitorScroll))
            elseif b>=split+2 and c>=5 and c<5+visible then
                focus="roles"
                selectedRole=math.max(1,math.min(#roles,c-4+roleScroll))
            end
        end
    end
end

config.setupComplete=true
saveConfig()
ui.clear()
ui.title("MEKANISM FISSION SCADA  /  CONFIGURATION SAVED")
ui.infoBox(2,4,math.max(20,select(1,term.getSize())-2),"DISPLAY ASSIGNMENTS",{
    "Monitor roles, graph fields and display settings have been saved.",
    "Power telemetry and More Red channels are configured separately.",
    "Restart SCADA to apply the new monitor layout."
})
ui.status("SETUP COMPLETE",ui.theme.green)
sleep(2)
