local CONFIG_PATH = "config.lua"

local function color(c)
    term.setTextColor(c)
end

local function header(title)
    term.setBackgroundColor(colors.black)
    term.setTextColor(colors.white)
    term.clear()
    term.setCursorPos(2,1)
    term.setTextColor(colors.cyan)
    print("==============================================")
    term.setCursorPos(2,2)
    print("       MEKANISM FISSION REACTOR SCADA")
    term.setCursorPos(2,3)
    print("==============================================")
    term.setCursorPos(2,5)
    term.setTextColor(colors.white)
    print(title)
    print("")
end

local function ask(prompt, default)
    term.setTextColor(colors.lightBlue)
    write(prompt .. (default and (" [" .. tostring(default) .. "]") or "") .. ": ")
    term.setTextColor(colors.white)
    local value = read()
    if value == "" then return default end
    return value
end

local function save(config)
    local file = fs.open(CONFIG_PATH, "w")
    if not file then error("Cannot write config.lua") end
    file.write("return " .. textutils.serialize(config))
    file.close()
end

local config = dofile(CONFIG_PATH)
config.displays = config.displays or {}
config.graphs = config.graphs or {}

header("FIRST START CONFIGURATION")
print("This wizard detects connected monitors and assigns a role.")
print("Existing reactor limits and access credentials are preserved.")
print("")
print("Available roles:")
color(colors.lime); print("  main     Main reactor control")
color(colors.cyan); print("  graph    Configurable history graphs")
color(colors.yellow); print("  sensors  Sensor and alarm indicators")
color(colors.orange); print("  reactor  Reactor status overview")
color(colors.gray); print("  skip     Leave this monitor unused")
color(colors.white)
print("")
print("Press Enter to keep the current role.")
sleep(1.5)

local names = {}
for _, name in ipairs(peripheral.getNames()) do
    if peripheral.getType(name) == "monitor" then
        table.insert(names, name)
    end
end
table.sort(names)

for _, name in ipairs(names) do
    local old = config.displays[name]
    header("MONITOR ASSIGNMENT")
    print("Detected: " .. name)
    print("Current role: " .. tostring(old or "unused"))
    print("")
    local role = ask("Role (main/graph/sensors/reactor/skip)", old)
    role = tostring(role or "skip"):lower()
    if role == "main" then role = "mainscada" end
    if role == "skip" or role == "none" then
        config.displays[name] = nil
    elseif role == "mainscada" or role == "graph" or role == "sensors" or role == "reactor" then
        config.displays[name] = role
    else
        print("Unknown role. Keeping previous assignment.")
    end

    if config.displays[name] == "graph" then
        local current = config.graphs[name] or {}
        local fields = table.concat(current.fields or {"temperature", "burnRate"}, ",")
        header("GRAPH CONFIGURATION")
        print("Monitor: " .. name)
        print("Fields: temperature, burnRate, fuelPercent, coolantPercent,")
        print("        wastePercent, heatedCoolantPercent, damage")
        print("")
        local fieldText = ask("Graph fields, comma-separated", fields)
        local selected = {}
        for field in string.gmatch(fieldText, "[^,%s]+") do
            selected[#selected + 1] = field
        end
        if #selected == 0 then selected = {"temperature"} end
        local history = tonumber(ask("History samples (30-600)", current.history or 120)) or 120
        local interval = tonumber(ask("Sampling interval in seconds", current.sampleInterval or 1)) or 1
        config.graphs[name] = {
            fields = selected,
            history = math.max(30, math.min(600, math.floor(history))),
            sampleInterval = math.max(0.2, math.min(60, interval)),
        }
    end
end

if #names == 0 then
    header("NO MONITORS DETECTED")
    print("No external monitors were found.")
    print("Connect monitors and run setup.lua again.")
    print("")
    print("The main computer terminal will still be used.")
    sleep(2)
end

config.setupComplete = true
config.first_start = true
save(config)

header("CONFIGURATION SAVED")
color(colors.lime)
print("SCADA setup completed.")
color(colors.white)
print("")
print("Assigned displays:")
for name, role in pairs(config.displays) do
    print("  " .. name .. " -> " .. role)
end
print("")
print("Starting SCADA...")
sleep(2)
