local ui = dofile("/SCADA/ui.lua")
local config = dofile("/SCADA/config.lua")

local roles = {
    {id="mainscada", label="Main SCADA", description="Reactor metrics and operator controls"},
    {id="graph", label="Telemetry graph", description="Configurable live history charts"},
    {id="sensors", label="Sensor panel", description="Polling, safety, peripheral and alarm LEDs"},
    {id="reactor", label="Reactor status", description="Compact reactor state and diagnostics"},
    {id="unused", label="Unused", description="Do not render a SCADA screen here"},
}

local selectedMonitor, selectedRole = 1, 1
local monitorScroll, roleScroll = 0, 0
local graphFields = {
    "temperature", "burnRate", "actualBurnRate", "fuelPercent",
    "coolantPercent", "wastePercent", "heatedCoolantPercent", "damage"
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
    local selected = {}
    local old = {}
    for _,field in ipairs(current.fields or {"temperature","burnRate"}) do old[field]=true end
    for i,field in ipairs(graphFields) do selected[i]=old[field] == true end

    local cursor = 1
    local history = math.max(30, math.min(600, tonumber(current.history) or 120))
    local interval = math.max(0.2, math.min(60, tonumber(current.sampleInterval) or 1))

    while true do
        ui.clear()
        local w,h=term.getSize()
        ui.title("DISPLAY CONFIGURATION  /  GRAPH FIELDS")
        ui.panel(2,3,w-2,h-5,"SELECT TELEMETRY SERIES  :  "..name)
        local visible=math.max(1,math.min(#graphFields,h-12))
        for i=1,visible do
            local index=i
            local y=4+i
            local mark=selected[index] and "[X]" or "[ ]"
            local bg=cursor==index and colors.blue or ui.theme.panelDark
            ui.label(5,y,mark.."  "..graphFields[index],colors.white,bg)
        end
        ui.label(4,h-4,"History: "..history.." samples",ui.theme.cyan)
        ui.label(27,h-4,"Interval: "..string.format("%.1fs",interval),ui.theme.cyan)
        ui.button(2,h-2,7,"HIST -",ui.theme.gray,true)
        ui.button(10,h-2,7,"HIST +",ui.theme.gray,true)
        ui.button(18,h-2,7,"RATE -",ui.theme.gray,true)
        ui.button(26,h-2,7,"RATE +",ui.theme.gray,true)
        ui.button(w-17,h-2,8,"SAVE",ui.theme.green,true)
        ui.button(w-9,h-2,8,"CANCEL",ui.theme.red,true)
        ui.status("Select series and tune history depth / sample interval",ui.theme.blue)
        local _,_,x,y=os.pullEvent("mouse_click")
        local b=ui.getButton(x,y)
        if b=="HIST -" then history=math.max(30,history-30)
        elseif b=="HIST +" then history=math.min(600,history+30)
        elseif b=="RATE -" then interval=math.max(0.2,math.floor((interval-0.2)*10+0.5)/10)
        elseif b=="RATE +" then interval=math.min(60,math.floor((interval+0.2)*10+0.5)/10)
        elseif b=="SAVE" then
            local fields={}
            for i,field in ipairs(graphFields) do if selected[i] then fields[#fields+1]=field end end
            if #fields==0 then fields={"temperature"} end
            config.graphs[name]={fields=fields,history=history,sampleInterval=interval}
            return
        elseif b=="CANCEL" then return
        else
            local index=y-5
            if index>=1 and index<=visible then
                cursor=index
                selected[index]=not selected[index]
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
    ui.button(2,h-2,8,"ASSIGN",ui.theme.green,#names>0)
    ui.button(11,h-2,8,"GRAPH",ui.theme.cyan,#names>0 and roles[selectedRole].id=="graph")
    ui.button(20,h-2,8,"REMOVE",ui.theme.red,#names>0)
    ui.button(w-34,h-2,10,"< MON",ui.theme.gray,monitorScroll>0)
    ui.button(w-23,h-2,10,"MON >",ui.theme.gray,monitorScroll+visible<#names)
    ui.button(w-12,h-2,10,"FINISH",ui.theme.green,true)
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
    ui.button(math.max(2,w-14),h-2,12,"FINISH",ui.theme.green,true)
    while true do
        local _,_,x,y=os.pullEvent("mouse_click")
        if ui.getButton(x,y)=="FINISH" then break end
    end
else
    while true do
        selectedMonitor=math.max(1,math.min(selectedMonitor,#names))
        selectedRole=math.max(1,math.min(selectedRole,#roles))
        draw(names)
        local _,_,x,y=os.pullEvent("mouse_click")
        local b=ui.getButton(x,y)
        local visible=math.max(1,select(2,term.getSize())-9)
        if b=="ASSIGN" then
            local name=names[selectedMonitor]
            local role=roles[selectedRole].id
            if role=="unused" then config.displays[name]=nil else config.displays[name]=role end
        elseif b=="GRAPH" then
            configureGraph(names[selectedMonitor])
        elseif b=="REMOVE" then
            config.displays[names[selectedMonitor]]=nil
        elseif b=="< MON" then monitorScroll=math.max(0,monitorScroll-1)
        elseif b=="MON >" then monitorScroll=math.min(math.max(0,#names-visible),monitorScroll+1)
        elseif b=="FINISH" then break
        else
            if x<math.floor(select(1,term.getSize())*0.48) and y>=5 and y<5+visible then
                selectedMonitor=math.max(1,math.min(#names,y-4+monitorScroll))
            elseif x>=math.floor(select(1,term.getSize())*0.48)+2 and y>=5 and y<5+visible then
                selectedRole=math.max(1,math.min(#roles,y-4+roleScroll))
            end
        end
    end
end

config.setupComplete=true
config.first_start=true
saveConfig()
ui.clear()
ui.title("MEKANISM FISSION SCADA  /  CONFIGURATION SAVED")
ui.infoBox(2,4,math.max(20,select(1,term.getSize())-2),"DISPLAY ASSIGNMENTS",{
    "Monitor roles and graph fields have been saved.",
    "Reactor limits and access credentials were preserved.",
    "Start SCADA again to apply the new layout."
})
ui.status("SETUP COMPLETE",ui.theme.green)
sleep(2)
