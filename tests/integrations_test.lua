package.path = "./?.lua;" .. package.path

local clock = 100
local originalClock = os.clock
os.clock = function() return clock end

local NotificationManager = require("NotificationManager")
local RemoteControl = require("RemoteControl")

textutils = {
    serializeJSON = function(value)
        return "{\"content\":" .. string.format("%q", tostring(value.content or "")) .. "}"
    end
}

local posted = {}
http = {
    post = function(url, body, headers)
        posted[#posted + 1] = {url=url, body=body, headers=headers}
        return {
            getResponseCode = function() return 204 end,
            close = function() end
        }
    end
}

local notification = NotificationManager:new({
    notifications={
        enabled=true,
        webhookUrl="https://example.invalid/webhook",
        minInterval=10
    }
})
local sent, result = notification:send("ALARM", "Test alarm", true)
assert(sent and result=="SENT" and #posted==1)
assert(posted[1].body:find("ALARM: Test alarm", 1, true))
local repeated = notification:send("ALARM", "Test alarm", false)
assert(repeated and #posted==1, "unchanged notification must be deduplicated")
clock = clock + 11
local changed = notification:send("ALARM", "Second alarm", false)
assert(changed and #posted==2, "changed alarm must be delivered after rate limit")

local opened = {}
peripheral = {
    getNames = function() return {"left", "right"} end,
    getType = function(name) return name=="left" and "modem" or "monitor" end
}
rednet = {
    open = function(side) opened[#opened + 1] = side end
}
local remote = RemoteControl:new({
    remote={
        enabled=true,
        protocol="mekanism_scada_remote",
        token="0123456789abcdef01234567"
    }
})
local ok, state = remote:open()
assert(ok and state=="LISTENING" and #opened==1 and opened[1]=="left")

local invalid = RemoteControl:new({
    remote={enabled=true,protocol="test",token="short"}
})
local invalidOk, invalidReason = invalid:open()
assert(not invalidOk and invalidReason:find("24 CHARACTERS", 1, true))

os.clock = originalClock
print("Remote and notification integration tests passed")
