package.path = "./?.lua;" .. package.path

colors = {
    red=1,blue=2,white=4,green=8,
    combine=function(a,b)
        if math.floor(a/b)%2==0 then return a+b end
        return a
    end,
    subtract=function(a,b)
        if math.floor(a/b)%2==1 then return a-b end
        return a
    end
}

local bundled = {back=colors.white}
local writes = 0
redstone = {
    getBundledOutput=function(side) return bundled[side] or 0 end,
    setBundledOutput=function(side,value)
        bundled[side]=value
        writes=writes+1
    end
}

local MoreRedControl = require("MoreRedControl")
local controller = MoreRedControl:new({
    moreRed = {
        outputs = {
            emergencyCoolant={side="back",color="blue",activeHigh=true},
            steamBypass={side="back",color="green",activeHigh=false}
        }
    }
})

local ok = controller:setSignal("emergencyCoolant",true)
assert(ok and bundled.back==colors.white+colors.blue,
    "activating a channel must preserve other bundled colors")
local before = writes
ok = controller:setSignal("emergencyCoolant",true)
assert(ok and writes==before,"same logical state must not rewrite the bundle")
ok = controller:setSignal("emergencyCoolant",false)
assert(ok and bundled.back==colors.white,
    "deactivating a channel must leave unrelated colors active")

ok = controller:setSignal("steamBypass",true)
assert(ok and bundled.back==colors.white,
    "active-low signal must clear its color when logically active")
ok = controller:setSignal("steamBypass",false)
assert(ok and bundled.back==colors.white+colors.green,
    "active-low signal must restore its color when logically inactive")

print("MoreRedControl tests passed")
