local Logger = {}
Logger.__index = Logger

function Logger:new(path, maxBytes)
    return setmetatable({ path = path or "SCADA/events.log", maxBytes = maxBytes or 32768 }, self)
end

local function timestamp()
    if os.date then return os.date("%Y-%m-%d %H:%M:%S") end
    return tostring(os.epoch and os.epoch("utc") or 0)
end

function Logger:write(level, message)
    local line = string.format("[%s] [%s] %s\n", timestamp(), tostring(level), tostring(message))
    local ok, err = pcall(function()
        if fs.exists(self.path) and fs.getSize(self.path) > self.maxBytes then
            local old = fs.open(self.path, "r")
            local content = old.readAll()
            old.close()
            local keep = math.floor(self.maxBytes * 0.65)
            content = content:sub(math.max(1, #content - keep + 1))
            local rotated = fs.open(self.path .. ".1", "w")
            if not rotated then error("cannot rotate log") end
            rotated.write(content)
            rotated.close()

            -- Start a fresh active log; otherwise the original file keeps growing forever.
            local reset = fs.open(self.path, "w")
            if not reset then error("cannot reset active log") end
            reset.close()
        end
        local file = fs.open(self.path, "a")
        if not file then error("cannot open log") end
        file.write(line)
        file.close()
    end)
    return ok, err
end

function Logger:clear()
    local paths = {self.path, self.path .. ".1"}
    for _, path in ipairs(paths) do
        if fs.exists(path) then
            local ok, err = pcall(fs.delete, path)
            if not ok then return false, tostring(err) end
        end
    end
    return self:info("Log cleared by operator")
end

function Logger:info(message) return self:write("INFO", message) end
function Logger:warn(message) return self:write("WARN", message) end
function Logger:error(message) return self:write("ERROR", message) end
function Logger:alarm(message) return self:write("ALARM", message) end

return Logger
