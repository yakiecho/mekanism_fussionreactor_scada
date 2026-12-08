local config = require("config")
local Logger = require("Logger")
local AlarmManager = require("AlarmManager")
local ReactorClass = require("FissionReactor")
local SafetyController = require("SafetyController")
local AutoController = require("AutoController")

local logger = Logger:new(config.logFile, config.maxLogBytes)
local alarm = AlarmManager:new(config.alarmFile, config.alarmRepeats)
local reactor = ReactorClass:new(config, logger, alarm)
local safety = SafetyController:new(reactor, logger)
local auto = AutoController:new(config, reactor, logger)

local shaFile = fs.exists("/SCADA/sha256.lua") and "/SCADA/sha256.lua" or "sha256.lua"
dofile(shaFile)

local panelLocked, pinBuffer = true, ""
local failedPins, lockoutUntil = 0, 0
local buttons, monitors = {}, {}

for name, role in pairs(config.displays or {}) do
    if role == "mainscada" then
        local monitor = peripheral.wrap(name)
        if monitor then table.insert(monitors, {name=name, object=monitor}) end
    end
end
if #monitors == 0 then
    local monitor = peripheral.find("monitor")
    if monitor then
        local name = peripheral.getName(monitor) or "monitor"
        table.insert(monitors, {name=name, object=monitor})
    end
end
if #monitors == 0 then error("No SCADA monitors found") end
for _, entry in ipairs(monitors) do pcall(entry.object.setTextScale, config.textScale or 1) end

local function logResult(ok, value, action)
    if ok then logger:info(action .. ": " .. tostring(value or "OK"))
    else logger:warn(action .. " rejected: " .. tostring(value)) end
end

local function unlockPanel()
    panelLocked, pinBuffer, failedPins = false, "", 0
    logger:info("Operator panel unlocked")
end
local function lockPanel()
    panelLocked, pinBuffer = true, ""
    logger:info("Operator panel locked")
end

local function authenticatePin()
    if os.clock() < lockoutUntil then return false end
    if sha256(pinBuffer) == config.pin then unlockPanel(); return true end
    failedPins, pinBuffer = failedPins + 1, ""
    logger:warn("Invalid PIN attempt")
    if failedPins >= (config.maxPinAttempts or 5) then
        lockoutUntil = os.clock() + (config.pinLockoutSeconds or 30)
        failedPins = 0
        logger:warn("PIN lockout activated")
    end
    return false
end

local function cardHandler()
    while true do
        local reader = peripheral.find("magnetic_card_manipulator")
        if reader then
            local ok, hasCard = pcall(reader.hasCard)
            if ok and hasCard then
                local readOk, key = pcall(reader.readCard)
                if readOk and key and config.cardKey and sha256(key) == config.cardKey then
                    unlockPanel()
                end
                while true do
                    local presentOk, present = pcall(reader.hasCard)
                    if not presentOk or not present then break end
                    sleep(0.1)
                end
            end
        end
        sleep(0.1)
    end
end

local function addButton(side, x, y, w, label, action, enabled)
    buttons[side] = buttons[side] or {}
    table.insert(buttons[side], {x=x, y=y, w=w, label=label, action=action, enabled=enabled ~= false})
end

local function drawButton(m, side, x, y, w, label, action, color, enabled)
    if y < 1 then return end
    m.setCursorPos(x,y)
    m.setBackgroundColor(enabled == false and colors.gray or color)
    m.write(string.rep(" ", w))
    local tx = x + math.max(0, math.floor((w - #label) / 2))
    m.setCursorPos(tx,y)
    m.setTextColor(colors.white)
    m.write(label)
    addButton(side,x,y,w,label,action,enabled)
end

local function bar(m, x, y, width, value)
    value = math.max(0, math.min(1, value or 0))
    local filled = math.floor(width * value)
    m.setCursorPos(x,y)
    for i=1,width do
        m.setBackgroundColor(i <= filled and colors.lime or colors.gray)
        m.write(" ")
    end
    m.setBackgroundColor(colors.black)
end

local function render(entry, data)
    local m, side = entry.object, entry.name
    local w,h = m.getSize()
    buttons[side] = {}
    m.setBackgroundColor(colors.black); m.setTextColor(colors.white); m.clear()
    local function line(y, text, color)
        if y >= 1 and y <= h then
            m.setCursorPos(2,y); m.setTextColor(color or colors.white)
            m.write(tostring(text):sub(1, math.max(0,w-2)))
        end
    end
    line(1,"FISSION REACTOR SCADA",colors.cyan)
    if not data then
        line(3,"TELEMETRY FAILURE",colors.red)
        line(4,reactor.alarm or "Waiting for adapter...")
        line(h,"Safety system: SCRAM",colors.red)
        return
    end
    line(2,"STATUS: " .. (reactor.emergency and "SCRAM" or (data.status and "ONLINE" or "OFFLINE")),
        reactor.emergency and colors.red or (data.status and colors.lime or colors.orange))
    line(4,string.format("Temperature: %.1f C / %.1f C",data.temperature,reactor.config.maxTemperature))
    line(5,string.format("Damage: %.2f%%",data.damage*100))
    line(6,string.format("Burn: %.2f / %.2f",data.actualBurnRate,data.maxBurnRate))
    local bw = math.max(1, math.min(24,w-14))
    local metrics = {
        {"Fuel",data.fuelPercent,7},{"Coolant",data.coolantPercent,9},
        {"Waste",data.wastePercent,11},{"Heated",data.heatedCoolantPercent,13}
    }
    for _, item in ipairs(metrics) do
        if item[3] <= h-4 then
            line(item[3],item[1])
            bar(m,10,item[3],bw,item[2])
            m.setCursorPos(11+bw,item[3]); m.setTextColor(colors.white)
            m.write(string.format("%3.0f%%",item[2]*100))
        end
    end
    local bottom = h
    if panelLocked then
        line(math.max(2,h-10),"PANEL LOCKED. Enter PIN",colors.orange)
        line(math.max(3,h-9),string.rep("*",#pinBuffer))
        local labels = {"1","2","3","4","5","6","7","8","9","CLR","0","OK"}
        local keyWidth = math.max(3, math.min(5, math.floor((w-4)/3)))
        local gap = 1
        local total = keyWidth*3 + gap*2
        local startX = math.max(1, math.floor((w-total)/2)+1)
        local startY = math.max(1,h-7)
        for i,label in ipairs(labels) do
            local col,row = (i-1)%3,math.floor((i-1)/3)
            drawButton(m,side,startX+col*(keyWidth+gap),startY+row*2,keyWidth,label,label,colors.gray,true)
        end
    else
        local y = math.max(1,bottom-1)
        local actions = {}
        table.insert(actions, {data.status and "STOP" or "START", data.status and "STOP" or "START",
            data.status and colors.red or colors.green})
        table.insert(actions, {"-","-",colors.orange})
        table.insert(actions, {"+","+",colors.green})
        table.insert(actions, {auto.enabled and "AUTO ON" or "AUTO", "AUTO", auto.enabled and colors.lime or colors.blue})
        table.insert(actions, {"LOCK","LOCK",colors.orange})
        if reactor.emergency then table.insert(actions, {"RESET","RESET",colors.red}) end
        local gap = 1
        local buttonWidth = math.max(3, math.floor((w-gap*(#actions+1))/#actions))
        local x = 1 + gap
        for _, action in ipairs(actions) do
            drawButton(m,side,x,y,buttonWidth,action[1],action[2],action[3],true)
            x = x + buttonWidth + gap
        end
    end
    m.setBackgroundColor(colors.black); m.setTextColor(colors.white)
end

local function touchHandler()
    while true do
        local _, side, x, y = os.pullEvent("monitor_touch")
        for _, b in ipairs(buttons[side] or {}) do
            if b.enabled and x >= b.x and x < b.x+b.w and y == b.y then
                local action = b.action
                if panelLocked then
                    if action == "CLR" then pinBuffer = ""
                    elseif action == "OK" then authenticatePin()
                    elseif tonumber(action) and #pinBuffer < 8 and os.clock() >= lockoutUntil then
                        pinBuffer = pinBuffer .. action
                    end
                else
                    if action == "LOCK" then lockPanel()
                    elseif action == "START" then local ok,msg=reactor:start(); logResult(ok,msg,"START")
                    elseif action == "STOP" then auto:setEnabled(false); local ok,msg=reactor:stop(); logResult(ok,msg,"STOP")
                    elseif action == "+" then auto:setEnabled(false); local ok,msg=reactor:changeBurnRate(config.burnStep or 0.1); logResult(ok,msg,"BURN RATE")
                    elseif action == "-" then auto:setEnabled(false); local ok,msg=reactor:changeBurnRate(-(config.burnStep or 0.1)); logResult(ok,msg,"BURN RATE")
                    elseif action == "RESET" then auto:setEnabled(false); local ok,msg=reactor:resetAlarm(); logResult(ok,msg,"ALARM RESET")
                    elseif action == "AUTO" then auto:setEnabled(not auto.enabled) end
                end
                break
            end
        end
    end
end

local latestData, lastTelemetry = nil, 0
local function safetyLoop()
    while true do
        local data, err = reactor:getData()
        if not data then
            latestData = nil
            reactor:scram(err or "TELEMETRY FAILURE")
        else
            latestData, lastTelemetry = data, os.clock()
            local ok, reason = safety:check(data)
            if not ok then reactor:scram(reason) end
        end
        sleep(config.safetyInterval or 0.2)
    end
end

local function autoLoop()
    while true do
        if latestData and auto.enabled then
            local ok, err = auto:step(latestData)
            if not ok and err ~= "AUTO DISABLED" then logger:warn("AUTO: " .. tostring(err)) end
        end
        sleep(config.autoInterval or 1)
    end
end

local function displayLoop()
    while true do
        if latestData and os.clock()-lastTelemetry > (config.telemetryTimeout or 1) then
            latestData = nil
            reactor:scram("TELEMETRY TIMEOUT")
        end
        for _, entry in ipairs(monitors) do
            local ok, err = pcall(render,entry,latestData)
            if not ok then logger:error("Monitor render failed: "..tostring(err)) end
        end
        sleep(config.uiRefreshRate or 0.5)
    end
end

logger:info("SCADA started")
parallel.waitForAll(safetyLoop, autoLoop, displayLoop, touchHandler, cardHandler, function() alarm:run() end)
