local NotificationManager = {}
NotificationManager.__index = NotificationManager

function NotificationManager:new(config, logger)
    local notifications = type(config) == "table" and config.notifications or {}
    notifications = type(notifications) == "table" and notifications or {}
    return setmetatable({
        config = notifications,
        logger = logger,
        lastSent = {},
        lastMessage = {},
        lastAttempt = 0
    }, self)
end

function NotificationManager:send(event, message, force)
    local cfg = self.config
    if cfg.enabled ~= true or type(cfg.webhookUrl) ~= "string"
        or cfg.webhookUrl == "" then
        return false, "NOTIFICATIONS DISABLED"
    end

    event = tostring(event or "event")
    message = tostring(message or event)
    if not force and self.lastMessage[event] == message then
        return true, "UNCHANGED"
    end

    local now = os.clock and os.clock() or 0
    local interval = math.max(1, tonumber(cfg.minInterval) or 10)
    if not force and now - (self.lastSent[event] or -math.huge) < interval then
        return false, "RATE LIMITED"
    end

    if not http or type(http.post) ~= "function" then
        return false, "HTTP API UNAVAILABLE"
    end

    local content = "[SCADA] " .. event .. ": " .. message
    if #content > 1900 then content = content:sub(1, 1897) .. "..." end
    local encodeOk, body = pcall(textutils.serializeJSON, {content = content})
    if not encodeOk then return false, "JSON ENCODING FAILED: " .. tostring(body) end
    local ok, response = pcall(http.post, cfg.webhookUrl, body, {
        ["Content-Type"] = "application/json",
        ["User-Agent"] = "CC-Tweaked-Mekanism-SCADA"
    })
    if not ok or not response then
        local reason = tostring(response or "HTTP request failed")
        if self.logger then self.logger:warn("Notification failed: " .. reason) end
        return false, reason
    end

    local responseCode = 200
    if response.getResponseCode then
        local codeOk, code = pcall(response.getResponseCode)
        if not codeOk then
            if response.close then pcall(response.close) end
            return false, "HTTP RESPONSE CODE FAILED: " .. tostring(code)
        end
        responseCode = tonumber(code) or 0
    end
    if response.close then pcall(response.close) end
    if responseCode < 200 or responseCode >= 300 then
        local reason = "WEBHOOK HTTP " .. tostring(responseCode)
        if self.logger then self.logger:warn("Notification failed: " .. reason) end
        return false, reason
    end

    self.lastSent[event] = now
    self.lastMessage[event] = message
    if self.logger then self.logger:info("Notification sent: " .. event) end
    return true, "SENT"
end

return NotificationManager
