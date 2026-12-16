-- Authenticated CC:Tweaked client for SCADA rednet remote control.
-- Copy this file to a trusted computer with a modem and run it.
local protocol = "mekanism_scada_remote"

if not fs.exists("/SCADA/sha256.lua") then
    error("Run this client from an installed SCADA computer. /SCADA/sha256.lua is required.")
end
dofile("/SCADA/sha256.lua")

local modemCount = 0
for _, name in ipairs(peripheral.getNames()) do
    local kind = peripheral.getType(name)
    if kind == "modem" then
        rednet.open(name)
        modemCount = modemCount + 1
    end
end
if modemCount == 0 then error("No modem peripheral found") end

term.clear()
term.setCursorPos(1, 1)
print("MEKANISM SCADA REMOTE")
print("Protocol: " .. protocol)
write("Shared token: ")
local token = read("*")
if #token < 24 then error("Token must contain at least 24 characters") end

local function request(command, args)
    local nonceSeed = table.concat({
        tostring(os.epoch and os.epoch("utc") or os.clock()),
        tostring(os.getComputerID()),
        tostring(math.random(1, 2147483646)),
        tostring(command)
    }, ":")
    local clientNonce = sha256(nonceSeed)
    rednet.broadcast({type="hello", clientNonce=clientNonce}, protocol)

    local sender, challenge = rednet.receive(protocol, 5)
    if not sender or type(challenge) ~= "table"
        or challenge.type ~= "challenge"
        or challenge.clientNonce ~= clientNonce
        or type(challenge.serverNonce) ~= "string" then
        print("No valid SCADA challenge. Check modem range and protocol.")
        return
    end

    args = args or {}
    local commandPayload = string.lower(tostring(command))
    local argsPayload = textutils.serializeJSON(args)
    local proof = sha256(token .. "|" .. challenge.serverNonce .. "|" ..
        clientNonce .. "|" .. commandPayload .. "|" .. argsPayload)
    rednet.send(sender, {
        type="auth",
        clientNonce=clientNonce,
        serverNonce=challenge.serverNonce,
        proof=proof,
        command=commandPayload,
        args=args
    }, protocol)

    local responseSender, response = rednet.receive(protocol, 5)
    if responseSender ~= sender or type(response) ~= "table" or response.type ~= "result" then
        print("No authenticated response from SCADA.")
        return
    end
    print("SCADA computer #" .. tostring(sender))
    if response.ok then
        print(textutils.serialize(response.result))
    else
        print("ERROR: " .. tostring(response.error))
    end
end

print("")
print("Commands:")
print("  status")
print("  mode auto|economy|peak")
print("  auto on|off")
print("  start")
print("  stop")
print("  scram")
print("  burn +N|-N")
print("  exit")

while true do
    write("> ")
    local line = read()
    local command, argument = line:match("^%s*(%S+)%s*(.-)%s*$")
    command = string.lower(command or "")
    argument = argument or ""

    if command == "exit" or command == "quit" then
        break
    elseif command == "status" then
        request("status")
    elseif command == "mode" then
        request("mode", {mode=string.upper(argument)})
    elseif command == "auto" then
        request("auto", {enabled=string.lower(argument) == "on"})
    elseif command == "start" or command == "stop" or command == "scram" then
        request(command)
    elseif command == "burn" then
        local delta = tonumber(argument)
        if not delta or delta == 0 then
            print("Usage: burn +N or burn -N")
        else
            request("burn", {delta=delta})
        end
    elseif command ~= "" then
        print("Unknown command.")
    end
end

print("Remote client closed.")
