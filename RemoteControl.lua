local RemoteControl = {}
RemoteControl.__index = RemoteControl

local function modemSides()
    local sides = {}
    if not peripheral or type(peripheral.getNames) ~= "function" then return sides end
    for _, name in ipairs(peripheral.getNames()) do
        local ok, kind = pcall(peripheral.getType, name)
        if ok and (kind == "modem" or
            (type(kind) == "table" and (kind[1] == "modem" or kind.modem))) then
            sides[#sides + 1] = name
        end
    end
    table.sort(sides)
    return sides
end

function RemoteControl:new(config, logger)
    local cfg = type(config) == "table" and config.remote or {}
    cfg = type(cfg) == "table" and cfg or {}
    return setmetatable({
        config = cfg,
        logger = logger,
        protocol = tostring(cfg.protocol or "mekanism_scada_remote"),
        opened = false,
        lastRequest = {},
        pending = {},
        nonceCounter = 0
    }, self)
end

function RemoteControl:open()
    if self.config.enabled ~= true then return false, "REMOTE CONTROL DISABLED" end
    if type(self.config.token) ~= "string" or #self.config.token < 24 then
        return false, "REMOTE TOKEN MUST CONTAIN AT LEAST 24 CHARACTERS"
    end
    if not rednet or type(rednet.open) ~= "function" then
        return false, "REDNET API UNAVAILABLE"
    end

    local opened = 0
    for _, side in ipairs(modemSides()) do
        local ok, err = pcall(rednet.open, side)
        if ok then opened = opened + 1
        elseif self.logger then self.logger:warn("Remote modem open failed [" .. side .. "]: " .. tostring(err)) end
    end
    self.opened = opened > 0
    if self.logger then
        self.logger:info(self.opened and
            ("Remote control listening on " .. self.protocol) or
            "Remote control has no available modem")
    end
    return self.opened, self.opened and "LISTENING" or "NO MODEM"
end

function RemoteControl:run(handler)
    local ok, reason = self:open()
    if not ok and self.logger and self.config.enabled == true then
        self.logger:warn("Remote control unavailable: " .. tostring(reason))
    end

    local function newNonce(sender)
        self.nonceCounter = self.nonceCounter + 1
        local epoch = os.epoch and os.epoch("utc") or math.floor((os.clock and os.clock() or 0) * 1000)
        local random = math.random(1, 2147483646)
        return table.concat({
            tostring(epoch), tostring(os.clock and os.clock() or 0),
            tostring(random), tostring(os.getComputerID and os.getComputerID() or 0),
            tostring(sender), tostring(self.nonceCounter)
        }, ":")
    end

    local function send(sender, payload)
        pcall(rednet.send, sender, payload, self.protocol)
    end

    while true do
        if not self.opened then
            sleep(5)
            if self.config.enabled == true then self:open() end
        else
            local receiveOk, sender, message = pcall(rednet.receive, self.protocol, 1)
            if not receiveOk then
                self.opened = false
                if self.logger then self.logger:warn("Remote listener disconnected: " .. tostring(sender)) end
            elseif sender and type(message) == "table" then
                local now = os.clock and os.clock() or 0
                if message.type == "hello" then
                    local clientNonce = tostring(message.clientNonce or "")
                    if #clientNonce < 16 or #clientNonce > 128 then
                        send(sender, {type="error", error="INVALID CLIENT NONCE"})
                    else
                        local serverNonce = newNonce(sender)
                        self.pending[sender] = {
                            clientNonce=clientNonce,
                            serverNonce=serverNonce,
                            expires=now + 5
                        }
                        send(sender, {
                            type="challenge",
                            clientNonce=clientNonce,
                            serverNonce=serverNonce
                        })
                    end
                elseif message.type == "auth" then
                    local challenge = self.pending[sender]
                    self.pending[sender] = nil
                    local validChallenge = challenge
                        and now <= challenge.expires
                        and message.clientNonce == challenge.clientNonce
                        and message.serverNonce == challenge.serverNonce
                    local expected
                    local command = tostring(message.command or ""):lower()
                    local args = type(message.args) == "table" and message.args or {}
                    local argsOk, argsPayload = pcall(textutils.serializeJSON, args)
                    if validChallenge and type(sha256) == "function" and argsOk then
                        expected = sha256(self.config.token .. "|" ..
                            challenge.serverNonce .. "|" .. challenge.clientNonce .. "|" ..
                            command .. "|" .. argsPayload)
                    end
                    if not expected or type(message.proof) ~= "string"
                        or message.proof ~= expected then
                        send(sender, {type="result", ok=false, error="AUTHENTICATION FAILED"})
                        if self.logger then self.logger:warn("Rejected remote authentication from computer " .. tostring(sender)) end
                    elseif now - (self.lastRequest[sender] or -math.huge) < 0.25 then
                        send(sender, {type="result", ok=false, error="RATE LIMITED"})
                    else
                        self.lastRequest[sender] = now
                        local callOk, result, detail = pcall(handler, command, args, sender)
                        if callOk then
                            send(sender, {type="result", ok=result == true, result=detail or result})
                        else
                            send(sender, {type="result", ok=false, error=tostring(result)})
                            if self.logger then self.logger:error("Remote command failed: " .. tostring(result)) end
                        end
                    end
                end
            end
        end
    end
end

return RemoteControl
