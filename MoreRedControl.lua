local MoreRedControl = {}
MoreRedControl.__index = MoreRedControl

local function validColor(name)
    if type(name) ~= "string" or type(colors) ~= "table" then return nil end
    local value = colors[name]
    if type(value) ~= "number" then return nil end
    return value
end

function MoreRedControl:new(config, logger)
    config = type(config) == "table" and config or {}
    config.moreRed = type(config.moreRed) == "table" and config.moreRed or {}
    config.moreRed.outputs = type(config.moreRed.outputs) == "table" and config.moreRed.outputs or {}

    return setmetatable({
        config = config,
        logger = logger,
        states = {}
    }, self)
end

function MoreRedControl:setSignal(name, active)
    local outputs = self.config.moreRed and self.config.moreRed.outputs or {}
    local output = outputs[name]
    if type(output) ~= "table" then
        return false, "SIGNAL NOT CONFIGURED: " .. tostring(name)
    end

    local side = tostring(output.side or "")
    local colorMask = validColor(output.color)
    if side == "" or not colorMask then
        return false, "INVALID BUNDLED OUTPUT CONFIGURATION: " .. tostring(name)
    end
    if type(redstone) ~= "table"
        or type(redstone.getBundledOutput) ~= "function"
        or type(redstone.setBundledOutput) ~= "function" then
        return false, "BUNDLED REDSTONE API UNAVAILABLE"
    end

    local logicalActive = active == true
    if self.states[name] == logicalActive then
        return true, "UNCHANGED"
    end
    local electricalActive = output.activeHigh == false and not logicalActive or
        output.activeHigh ~= false and logicalActive

    local ok, current = pcall(redstone.getBundledOutput, side)
    if not ok then return false, tostring(current) end
    current = tonumber(current) or 0

    local nextValue
    if electricalActive then
        nextValue = colors.combine(current, colorMask)
    else
        nextValue = colors.subtract(current, colorMask)
    end

    local writeOk, err = pcall(redstone.setBundledOutput, side, nextValue)
    if not writeOk then return false, tostring(err) end

    self.states[name] = logicalActive
    return true, nextValue
end

function MoreRedControl:getSignal(name)
    return self.states[name]
end

function MoreRedControl:configured(name)
    local outputs = self.config.moreRed and self.config.moreRed.outputs or {}
    return type(outputs[name]) == "table"
end

return MoreRedControl
