local ui = {}

local buttons = {}


ui.theme = {
    bg = colors.black,
    panel = colors.gray,
    panelDark = colors.lightGray,
    border = colors.white,

    text = colors.white,
    textDark = colors.lightGray,

    green = colors.green,
    red = colors.red,
    orange = colors.orange,
    blue = colors.blue,
    cyan = colors.cyan,
    gray = colors.gray
}


function ui.init(target)

    if target then
        term.redirect(target)
    end

    term.setBackgroundColor(ui.theme.bg)
    term.setTextColor(ui.theme.text)
    term.clear()

end


function ui.clear()

    term.setBackgroundColor(ui.theme.bg)
    term.setTextColor(ui.theme.text)
    term.clear()
    term.setCursorPos(1,1)

    buttons = {}

end


function ui.background()

    local w,h = term.getSize()

    term.setBackgroundColor(ui.theme.bg)

    for y=1,h do
        term.setCursorPos(1,y)
        write(string.rep(" ",w))
    end

end


function ui.title(text)

    local w = term.getSize()

    term.setBackgroundColor(ui.theme.panel)
    term.setTextColor(ui.theme.text)

    term.setCursorPos(1,1)
    write(string.rep(" ",w))

    term.setCursorPos(
        math.floor((w-#text)/2)+1,
        1
    )

    write(text)

    term.setBackgroundColor(ui.theme.bg)

end


function ui.status(text,color)

    local w,h = term.getSize()

    term.setBackgroundColor(color or ui.theme.panel)
    term.setTextColor(colors.white)

    term.setCursorPos(1,h)
    write(string.rep(" ",w))

    term.setCursorPos(1,h)
    write(text)

    term.setBackgroundColor(ui.theme.bg)
    term.setTextColor(ui.theme.text)

end


function ui.panel(x,y,w,h,title)

    term.setBackgroundColor(ui.theme.panelDark)

    for yy=y,y+h-1 do
        term.setCursorPos(x,yy)
        write(string.rep(" ",w))
    end

    paintutils.drawBox(
        x,
        y,
        x+w-1,
        y+h-1,
        ui.theme.border
    )

    if title then

        term.setCursorPos(
            x+2,
            y
        )

        term.setBackgroundColor(ui.theme.panel)

        if title ~= "" then 
            write(" "..title.." ")
        end

        term.setBackgroundColor(ui.theme.panelDark)

    end

end


function ui.label(x, y, text, color, bgcolor)

    term.setCursorPos(x, y)

    if color then
        term.setTextColor(color)
    else
        term.setTextColor(ui.theme.text)
    end

    if bgcolor then
        term.setBackgroundColor(bgcolor)
    end

    write(text)

    term.setTextColor(ui.theme.text)
end


function ui.progress(x,y,w,value,color)

    color = color or ui.theme.green

    local fill = math.floor(w*value)

    term.setCursorPos(x,y)

    for i=1,w do

        if i<=fill then
            term.setBackgroundColor(color)
        else
            term.setBackgroundColor(colors.gray)
        end

        write(" ")

    end

    term.setBackgroundColor(ui.theme.bg)

end


function ui.separator(y)

    local w = term.getSize()

    term.setCursorPos(2, y)
    term.setBackgroundColor(ui.theme.bg)
    term.setTextColor(ui.theme.border)

    write(string.rep("-", w - 2))

    term.setTextColor(ui.theme.text)

end


function ui.value(x, y, name, value)

    ui.label(x, y, name)
    ui.label(x + 18, y, tostring(value), ui.theme.cyan)

end


function ui.list(x, y, w, h, items, selected)

    ui.panel(x, y, w, h, "Detected displays")

    for i = 1, h - 2 do

        local index = i

        if items[index] then

            local bg = ui.theme.panelDark

            if index == selected then
                bg = colors.blue
            end

            term.setCursorPos(x + 1, y + i)
            term.setBackgroundColor(bg)

            write(string.rep(" ", w - 2))

            ui.label(
                x + 2,
                y + i,
                items[index],
                colors.white,
                bg
            )

        end

    end

    term.setBackgroundColor(ui.theme.bg)

end


function ui.button(x,y,w,text,color,enabled,action)

    enabled = enabled ~= false

    local bg = enabled and color or colors.gray

    paintutils.drawBox(
        x,
        y,
        x+w-1,
        y,
        color
    )

    term.setBackgroundColor(bg)

    term.setCursorPos(x,y)
    write(string.rep(" ",w))

    local displayText = tostring(text):sub(1, math.max(1, w))
    local textX = x + math.max(0, math.floor((w - #displayText) / 2))
    term.setCursorPos(textX, y)

    term.setTextColor(ui.theme.text)
    write(displayText)

    table.insert(buttons,{
        x=x,
        y=y,
        w=w,
        h=1,
        text=action or text,
        label=text,
        enabled=enabled
    })

end


function ui.getButton(x,y)

    -- Normalize the click row to the row used when drawing the button.
    -- The input coordinate is one character row above the rendered target.
    local hitY = y + 1

    for _,b in ipairs(buttons) do

        if b.enabled
        and x>=b.x
        and x<b.x+b.w
        and hitY==b.y then

            return b.text

        end
    end
end


function ui.overlay()

    local w,h = term.getSize()

    term.setBackgroundColor(colors.gray)

    for y=1,h do
        term.setCursorPos(1,y)
        write(string.rep(" ",w))
    end

    term.setBackgroundColor(ui.theme.bg)

end


function ui.centerWindow(w,h)

    local tw,th = term.getSize()

    return
        math.floor((tw-w)/2)+1,
        math.floor((th-h)/2)+1

end


function ui.dialog(title,message)

    local x,y = ui.centerWindow(40,8)

    ui.overlay()

    ui.panel(
        x,
        y,
        40,
        8,
        title
    )

    ui.label(
        x+2,
        y+2,
        message
    )

    ui.button(
        x+15,
        y+6,
        10,
        "OK",
        ui.theme.green
    )

end


function ui.infoBox(x,y,w,title,lines)

    ui.panel(x,y,w,#lines+3,title)

    for i,v in ipairs(lines) do
        ui.label(
            x+2,
            y+1+i,
            v
        )
    end

end



local function addVirtualKeys(characters, y, uppercase, prefix)
    local w = term.getSize()
    local keyWidth = 3
    local gap = 1
    local count = #characters
    local total = count * keyWidth + math.max(0, count - 1) * gap
    if total > w - 2 then
        keyWidth = math.max(1, math.floor((w - 2 - (count - 1) * gap) / count))
        total = count * keyWidth + math.max(0, count - 1) * gap
    end
    local x = math.max(1, math.floor((w - total) / 2) + 1)

    for i = 1, count do
        local char = characters:sub(i, i)
        local displayed = uppercase and char:upper() or char
        ui.button(
            x + (i - 1) * (keyWidth + gap),
            y,
            keyWidth,
            displayed,
            ui.theme.gray,
            true,
            prefix .. displayed
        )
    end
end

function ui.textInput(title, prompt, initial, options)
    options = options or {}
    local value = tostring(initial or "")
    local maxLength = tonumber(options.maxLength) or 48
    local masked = options.mask == true
    local numeric = options.numeric == true
    local uppercase = false

    while true do
        ui.clear()
        local w, h = term.getSize()
        ui.title(title or "EDIT VALUE")
        ui.panel(2, 3, math.max(1, w - 2), math.max(8, h - 5), "VIRTUAL KEYBOARD")
        ui.label(4, 4, tostring(prompt or "Enter value"), ui.theme.cyan)

        local shown = masked and string.rep("*", #value) or value
        local maxShown = math.max(1, w - 8)
        if #shown > maxShown then shown = shown:sub(#shown - maxShown + 1) end
        ui.label(4, 6, "[" .. shown .. "]", colors.white, colors.blue)
        ui.label(4, 7, tostring(#value) .. "/" .. tostring(maxLength), ui.theme.textDark)

        local rowStart = math.max(8, h - 11)
        if numeric then
            addVirtualKeys("1234567890", rowStart, false, "INPUT_CHAR:")
            addVirtualKeys("-. ", rowStart + 2, false, "INPUT_CHAR:")
        else
            addVirtualKeys("1234567890", rowStart, false, "INPUT_CHAR:")
            addVirtualKeys("qwertyuiop", rowStart + 2, uppercase, "INPUT_CHAR:")
            addVirtualKeys("asdfghjkl", rowStart + 4, uppercase, "INPUT_CHAR:")
            addVirtualKeys("zxcvbnm-_.", rowStart + 6, uppercase, "INPUT_CHAR:")
            addVirtualKeys("/", rowStart + 8, false, "INPUT_CHAR:")
        end

        local actionY = h - 2
        local actions = numeric
            and {
                {"BACK", 7, "INPUT_BACK"},
                {"CLEAR", 7, "INPUT_CLEAR"},
                {"SAVE", 8, "INPUT_SAVE"},
                {"CANCEL", 9, "INPUT_CANCEL"}
            }
            or {
                {"SPACE", 7, "INPUT_SPACE"},
                {"BACK", 7, "INPUT_BACK"},
                {"CLEAR", 7, "INPUT_CLEAR"},
                {"SHIFT", 7, "INPUT_SHIFT"},
                {"SAVE", 7, "INPUT_SAVE"},
                {"CANCEL", 8, "INPUT_CANCEL"}
            }

        local totalWidth = 0
        for _, item in ipairs(actions) do totalWidth = totalWidth + item[2] end
        totalWidth = totalWidth + (#actions - 1)
        local startX = math.max(1, math.floor((w - totalWidth) / 2) + 1)

        for _, item in ipairs(actions) do
            ui.button(startX, actionY, item[2], item[1], ui.theme.blue, true, item[3])
            startX = startX + item[2] + 1
        end

        ui.status("Click the keys to edit. Save or cancel when finished.", ui.theme.blue)

        local _, _, x, y = os.pullEvent("mouse_click")
        local action = ui.getButton(x, y)

        if action and action:sub(1, 11) == "INPUT_CHAR:" then
            local char = action:sub(12)
            if #value < maxLength and (not numeric or char:match("^[%d%.%-]$")) then
                value = value .. char
            end
        elseif action == "INPUT_SPACE" then
            if #value < maxLength then value = value .. " " end
        elseif action == "INPUT_BACK" then
            value = value:sub(1, math.max(0, #value - 1))
        elseif action == "INPUT_CLEAR" then
            value = ""
        elseif action == "INPUT_SHIFT" then
            uppercase = not uppercase
        elseif action == "INPUT_SAVE" then
            return value, true
        elseif action == "INPUT_CANCEL" then
            return nil, false
        end
    end
end

function ui.selectList(title, prompt, options, selectedValue, allowCustom)
    options = options or {}
    local scroll = 0

    while true do
        ui.clear()
        local w, h = term.getSize()
        ui.title(title or "SELECT")
        ui.panel(2, 3, math.max(1, w - 2), math.max(8, h - 5), prompt or "Choose an option")

        local visible = math.max(1, h - 9)
        local maxScroll = math.max(0, #options - visible)
        scroll = math.max(0, math.min(maxScroll, scroll))

        for i = 1, math.min(visible, #options - scroll) do
            local index = i + scroll
            local item = options[index]
            local label = type(item) == "table" and tostring(item.label or item.value) or tostring(item)
            local value = type(item) == "table" and item.value or item
            local mark = tostring(value) == tostring(selectedValue) and " > " or "   "
            ui.button(4, 3 + i, w - 8, mark .. label, ui.theme.panelDark, true, "SELECT:" .. tostring(index))
        end

        if #options == 0 then
            ui.label(5, 6, "No available options.", ui.theme.textDark)
        end

        ui.button(2, h - 2, 8, "UP", ui.theme.gray, scroll > 0, "LIST_UP")
        ui.button(11, h - 2, 8, "DOWN", ui.theme.gray, scroll < maxScroll, "LIST_DOWN")
        local nextX = 21
        if allowCustom then
            ui.button(nextX, h - 2, 12, "CUSTOM", ui.theme.orange, true, "LIST_CUSTOM")
            nextX = nextX + 13
        end
        ui.button(w - 10, h - 2, 9, "CANCEL", ui.theme.red, true, "LIST_CANCEL")
        ui.status(tostring(#options) .. " option(s)  |  selected: " .. tostring(selectedValue or "none"), ui.theme.blue)

        local _, _, x, y = os.pullEvent("mouse_click")
        local action = ui.getButton(x, y)

        if action == "LIST_UP" then
            scroll = math.max(0, scroll - visible)
        elseif action == "LIST_DOWN" then
            scroll = math.min(maxScroll, scroll + visible)
        elseif action == "LIST_CUSTOM" then
            local custom, accepted = ui.textInput("CUSTOM VALUE", "Enter a custom value", tostring(selectedValue or ""), {
                maxLength = 64
            })
            if accepted and custom and custom ~= "" then return custom, true end
        elseif action == "LIST_CANCEL" then
            return nil, false
        elseif action and action:sub(1, 7) == "SELECT:" then
            local index = tonumber(action:sub(8))
            local item = index and options[index]
            if item ~= nil then
                if type(item) == "table" then return item.value, true end
                return item, true
            end
        end
    end
end

function ui.multiSelect(title, prompt, options, selectedValues)
    local selected = {}
    local values = {}
    for _, value in ipairs(selectedValues or {}) do selected[tostring(value)] = true end
    for _, value in ipairs(options or {}) do values[#values + 1] = tostring(value) end

    local scroll = 0
    while true do
        ui.clear()
        local w, h = term.getSize()
        ui.title(title or "SELECT ITEMS")
        ui.panel(2, 3, math.max(1, w - 2), math.max(8, h - 5), prompt or "Choose one or more items")

        local visible = math.max(1, h - 9)
        local maxScroll = math.max(0, #values - visible)
        scroll = math.max(0, math.min(maxScroll, scroll))

        for i = 1, math.min(visible, #values - scroll) do
            local index = i + scroll
            local value = values[index]
            local mark = selected[value] and "[X] " or "[ ] "
            ui.button(4, 3 + i, w - 8, mark .. value, ui.theme.panelDark, true, "MULTI:" .. tostring(index))
        end

        ui.button(2, h - 2, 7, "UP", ui.theme.gray, scroll > 0, "MULTI_UP")
        ui.button(10, h - 2, 7, "DOWN", ui.theme.gray, scroll < maxScroll, "MULTI_DOWN")
        ui.button(18, h - 2, 9, "ADD", ui.theme.orange, true, "MULTI_ADD")
        ui.button(w - 19, h - 2, 8, "SAVE", ui.theme.green, true, "MULTI_SAVE")
        ui.button(w - 10, h - 2, 9, "CANCEL", ui.theme.red, true, "MULTI_CANCEL")
        ui.status(tostring(#values) .. " available role(s)", ui.theme.blue)

        local _, _, x, y = os.pullEvent("mouse_click")
        local action = ui.getButton(x, y)

        if action == "MULTI_UP" then
            scroll = math.max(0, scroll - visible)
        elseif action == "MULTI_DOWN" then
            scroll = math.min(maxScroll, scroll + visible)
        elseif action == "MULTI_ADD" then
            local custom, accepted = ui.textInput("ADD ITEM", "Enter a role name", "", {maxLength = 32})
            if accepted and custom and custom ~= "" then
                local exists = false
                for _, value in ipairs(values) do if value == custom then exists = true break end end
                if not exists then values[#values + 1] = custom end
                selected[custom] = true
            end
        elseif action == "MULTI_SAVE" then
            local result = {}
            for _, value in ipairs(values) do
                if selected[value] then result[#result + 1] = value end
            end
            return result, true
        elseif action == "MULTI_CANCEL" then
            return nil, false
        elseif action and action:sub(1, 6) == "MULTI:" then
            local index = tonumber(action:sub(7))
            local value = index and values[index]
            if value then selected[value] = not selected[value] end
        end
    end
end

function ui.message(title, message, color)
    while true do
        ui.clear()
        local w, h = term.getSize()
        ui.title(title or "NOTICE")
        local boxW = math.max(20, math.min(w - 2, 48))
        local boxH = math.max(7, math.min(h - 4, 10))
        local x = math.floor((w - boxW) / 2) + 1
        local y = math.floor((h - boxH) / 2) + 1
        ui.panel(x, y, boxW, boxH, title or "NOTICE")

        local line = tostring(message or "")
        local maxWidth = math.max(1, boxW - 4)
        local row = y + 2
        while #line > 0 and row < y + boxH - 2 do
            ui.label(x + 2, row, line:sub(1, maxWidth), color or ui.theme.text)
            line = line:sub(maxWidth + 1)
            row = row + 1
        end

        ui.button(math.floor((w - 10) / 2) + 1, y + boxH - 2, 10, "OK", ui.theme.green, true, "MESSAGE_OK")
        ui.status("Click OK to continue", ui.theme.blue)
        local _, _, cx, cy = os.pullEvent("mouse_click")
        if ui.getButton(cx, cy) == "MESSAGE_OK" then return end
    end
end

return ui