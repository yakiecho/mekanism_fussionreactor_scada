package.path = "./?.lua;" .. package.path

colors = setmetatable({}, {
    __index = function(_, key) return key end
})
term = {
    getSize=function() return 51,19 end,
    setBackgroundColor=function() end,
    setTextColor=function() end,
    setCursorPos=function() end,
    setCursorBlink=function() end,
    clear=function() end,
}
paintutils = {drawBox=function() end}
keys = {
    enter=1,escape=2,backspace=3,delete=4,
    left=5,right=6,home=7,["end"]=8,
    up=9,down=10,pageUp=11,pageDown=12,space=13,numPadEnter=14,
}
write = function() end

local ui = dofile("ui.lua")
ui.clear()
ui.button(5,7,10,"TEST",ui.theme.green,true,"TEST")
assert(ui.getButton(5,7)=="TEST","button must match rendered row")
assert(ui.getButton(5,6)==nil,"row above must not activate")
assert(ui.getButton(5,8)==nil,"row below must not activate")
assert(ui.getButton(4,7)==nil,"column before must not activate")
assert(ui.getButton(15,7)==nil,"column after must not activate")

ui.clear()
ui.button(48,9,10,"EDGE",ui.theme.green,true,"EDGE")
assert(ui.getButton(48,9)=="EDGE","clipped button must remain clickable at its first column")
assert(ui.getButton(51,9)=="EDGE","clipped button must remain clickable at the screen edge")
assert(ui.getButton(52,9)==nil,"clipped button must not extend past the screen")

local originalPullEvent = os.pullEvent
local queue = {
    {"char","X"},
    {"key",keys.left},
    {"paste","12"},
    {"paste","789"},
    {"key",keys.enter},
}
os.pullEvent = function()
    local event = table.remove(queue,1)
    assert(event,"keyboard input loop consumed too many events")
    return table.unpack(event)
end

local value, accepted = ui.textInput("TEST INPUT","Enter a value","abc",{maxLength=8})
os.pullEvent = originalPullEvent
assert(accepted==true)
assert(value=="abc1278X","editor must support insertion, cursor movement and max length")

local listQueue = {
    {"key",keys.down},
    {"key",keys.enter},
}
os.pullEvent = function()
    local event = table.remove(listQueue,1)
    assert(event,"list selector consumed too many events")
    return table.unpack(event)
end

local selected, listAccepted = ui.selectList(
    "ROLE TEST",
    "Select a role",
    {
        {label="VIEWER",value="viewer"},
        {label="OPERATOR",value="operator"},
        {label="ADMIN",value="admin"},
    },
    "viewer",
    false
)
os.pullEvent = originalPullEvent
assert(listAccepted==true and selected=="operator",
    "UP/DOWN and ENTER must select a role without mouse input")

print("UI tests passed")
