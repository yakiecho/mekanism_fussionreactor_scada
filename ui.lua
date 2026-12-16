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
    text = tostring(text or ""):sub(1, w)

    term.setBackgroundColor(ui.theme.panel)
    term.setTextColor(ui.theme.text)
    term.setCursorPos(1, 1)
    write(string.rep(" ", w))

    local x = math.max(1, math.floor((w - #text) / 2) + 1)
    term.setCursorPos(x, 1)
    write(text)

    term.setBackgroundColor(ui.theme.bg)
    term.setTextColor(ui.theme.text)
end


function ui.status(text, color)
    local w, h = term.getSize()
    text = tostring(text or ""):sub(1, w)

    term.setBackgroundColor(color or ui.theme.panel)
    term.setTextColor(colors.white)
    term.setCursorPos(1, h)
    write(string.rep(" ", w))
    term.setCursorPos(1, h)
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
    local w, h = term.getSize()
    x, y = math.floor(tonumber(x) or 1), math.floor(tonumber(y) or 1)
    if y < 1 or y > h or x > w then return end
    x = math.max(1, x)
    text = tostring(text or ""):sub(1, math.max(0, w - x + 1))

    term.setCursorPos(x, y)
    term.setTextColor(color or ui.theme.text)
    if bgcolor then term.setBackgroundColor(bgcolor) end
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


function ui.button(x, y, w, text, color, enabled, action)
    local screenW, screenH = term.getSize()
    x = math.floor(tonumber(x) or 1)
    y = math.floor(tonumber(y) or 1)
    w = math.floor(tonumber(w) or 0)
    if w < 1 or y < 1 or y > screenH or x > screenW then return nil end

    local drawX = math.max(1, x)
    local clippedLeft = drawX - x
    local drawW = math.min(w - clippedLeft, screenW - drawX + 1)
    if drawW < 1 then return nil end

    enabled = enabled ~= false
    local bg = enabled and (color or ui.theme.panel) or colors.gray
    term.setBackgroundColor(bg)
    term.setTextColor(ui.theme.text)
    term.setCursorPos(drawX, y)
    write(string.rep(" ", drawW))

    local displayText = tostring(text or ""):sub(clippedLeft + 1, clippedLeft + drawW)
    local textX = drawX + math.max(0, math.floor((drawW - #displayText) / 2))
    if displayText ~= "" then
        term.setCursorPos(textX, y)
        write(displayText)
    end

    buttons[#buttons + 1] = {
        x = drawX,
        y = y,
        w = drawW,
        h = 1,
        text = action or text,
        label = text,
        enabled = enabled
    }
    term.setBackgroundColor(ui.theme.bg)
    term.setTextColor(ui.theme.text)
    return action or text
end

function ui.getButton(x, y)
    x = tonumber(x)
    y = tonumber(y)
    if not x or not y then return nil end

    for _, button in ipairs(buttons) do
        if button.enabled
            and x >= button.x
            and x < button.x + button.w
            and y >= button.y
            and y < button.y + (button.h or 1) then
            return button.text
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



function ui.textInput(title, prompt, initial, options)
    options = options or {}
    local value = tostring(initial or "")
    local maxLength = math.max(1, math.floor(tonumber(options.maxLength) or 48))
    local masked = options.mask == true
    local numeric = options.numeric == true
    local integer = options.integer == true
    local keyCodes = keys or {}
    if #value > maxLength then value = value:sub(1, maxLength) end

    local cursor = #value + 1

    local function finish(result, accepted)
        if term.setCursorBlink then term.setCursorBlink(false) end
        term.setBackgroundColor(ui.theme.bg)
        term.setTextColor(ui.theme.text)
        return result, accepted
    end

    local function insertText(text)
        text = tostring(text or ""):gsub("[\r\n]", "")
        if numeric then
            text = text:gsub(integer and "[^%d]" or "[^%d%.%-]", "")
        end
        local remaining = maxLength - #value
        if remaining <= 0 then return end
        text = text:sub(1, remaining)
        if text == "" then return end
        value = value:sub(1, cursor - 1) .. text .. value:sub(cursor)
        cursor = cursor + #text
    end

    local function draw()
        ui.clear()
        local w, h = term.getSize()
        local fieldX = 4
        local fieldY = math.min(8, h - 4)
        local fieldWidth = math.max(1, w - fieldX - 3)
        local buttonY = h - 2
        local saveX = math.max(1, math.floor((w - 19) / 2) + 1)
        local cancelX = saveX + 10

        ui.title(title or "EDIT VALUE")
        ui.panel(2, 3, math.max(1, w - 2), math.max(8, h - 5), "KEYBOARD INPUT")
        ui.label(4, 4, tostring(prompt or "Enter value"), ui.theme.cyan)
        ui.label(4, 6, "Type normally. ENTER saves, ESC cancels.", ui.theme.textDark)
        ui.label(4, 7, "VALUE  (" .. tostring(#value) .. "/" .. tostring(maxLength) .. ")", ui.theme.text)

        local display = masked and string.rep("*", #value) or value
        local viewStart = math.max(1, cursor - fieldWidth + 1)
        local visible = display:sub(viewStart, viewStart + fieldWidth - 1)

        term.setCursorPos(fieldX, fieldY)
        term.setBackgroundColor(colors.blue)
        term.setTextColor(colors.white)
        write(string.rep(" ", fieldWidth))
        term.setCursorPos(fieldX, fieldY)
        write(visible)

        if numeric and h >= 19 then
            ui.label(4, 9, "TOUCH KEYPAD", ui.theme.textDark)
            local keypad
            if integer then
                keypad = {
                    {"1", "2", "3"},
                    {"4", "5", "6"},
                    {"7", "8", "9"},
                    {"0", "BACK"}
                }
            else
                keypad = {
                    {"1", "2", "3"},
                    {"4", "5", "6"},
                    {"7", "8", "9"},
                    {"-", "0", ".", "BACK"}
                }
            end
            for row = 1, #keypad do
                for column = 1, #keypad[row] do
                    local key = keypad[row][column]
                    ui.button(4 + (column - 1) * 7, 8 + row * 2, 6, key,
                        ui.theme.panel, true, "NUM:" .. key)
                end
            end
        end

        ui.button(saveX, buttonY, 8, "SAVE", ui.theme.green, true, "INPUT_SAVE")
        ui.button(cancelX, buttonY, 9, "CANCEL", ui.theme.red, true, "INPUT_CANCEL")
        ui.status("Keyboard input  |  arrows move cursor  |  Backspace/Delete edit", ui.theme.blue)

        local cursorOffset = math.max(0, math.min(fieldWidth - 1, cursor - viewStart))
        term.setCursorPos(fieldX + cursorOffset, fieldY)
        if term.setCursorBlink then term.setCursorBlink(true) end
    end

    while true do
        draw()
        local event, a, b, c = os.pullEvent()
        if event == "char" or event == "paste" then
            insertText(a)
        elseif event == "key" then
            if a == keyCodes.enter then
                return finish(value, true)
            elseif a == keyCodes.escape or a == keyCodes.esc then
                return finish(nil, false)
            elseif a == keyCodes.backspace and cursor > 1 then
                value = value:sub(1, cursor - 2) .. value:sub(cursor)
                cursor = cursor - 1
            elseif a == keyCodes.delete and cursor <= #value then
                value = value:sub(1, cursor - 1) .. value:sub(cursor + 1)
            elseif a == keyCodes.left then
                cursor = math.max(1, cursor - 1)
            elseif a == keyCodes.right then
                cursor = math.min(#value + 1, cursor + 1)
            elseif a == keyCodes.home then
                cursor = 1
            elseif a == keyCodes["end"] then
                cursor = #value + 1
            end
        elseif event == "mouse_click" or event == "monitor_touch" then
            local action = ui.getButton(b, c)
            if action == "INPUT_SAVE" then
                return finish(value, true)
            elseif action == "INPUT_CANCEL" then
                return finish(nil, false)
            elseif action and action:sub(1, 4) == "NUM:" then
                local pressed = action:sub(5)
                if pressed == "BACK" then
                    if cursor > 1 then
                        value = value:sub(1, cursor - 2) .. value:sub(cursor)
                        cursor = cursor - 1
                    end
                else
                    insertText(pressed)
                end
            end
        end
    end
end

function ui.selectList(title, prompt, options, selectedValue, allowCustom)
    options = options or {}
    local keyCodes = keys or {}
    local selectedIndex = 1
    local scroll = 0

    local function optionValue(item)
        return type(item) == "table" and item.value or item
    end

    local function optionLabel(item)
        return type(item) == "table"
            and tostring(item.label or item.value)
            or tostring(item)
    end

    if selectedValue ~= nil then
        for i, item in ipairs(options) do
            if tostring(optionValue(item)) == tostring(selectedValue) then
                selectedIndex = i
                break
            end
        end
    end

    local function moveSelection(delta, visible)
        if #options == 0 then return end
        selectedIndex = math.max(1, math.min(#options, selectedIndex + delta))
        if selectedIndex <= scroll then
            scroll = selectedIndex - 1
        elseif selectedIndex > scroll + visible then
            scroll = selectedIndex - visible
        end
    end

    local function accept(index)
        local item = options[index]
        if item == nil then return nil, false end
        return optionValue(item), true
    end

    while true do
        ui.clear()
        local w, h = term.getSize()
        ui.title(title or "SELECT")
        ui.panel(2, 3, math.max(1, w - 2), math.max(8, h - 5), prompt or "Choose an option")

        local visible = math.max(1, h - 9)
        local maxScroll = math.max(0, #options - visible)
        scroll = math.max(0, math.min(maxScroll, scroll))
        if #options > 0 then
            selectedIndex = math.max(1, math.min(#options, selectedIndex))
            if selectedIndex <= scroll then
                scroll = selectedIndex - 1
            elseif selectedIndex > scroll + visible then
                scroll = selectedIndex - visible
            end
        end

        local shown = math.min(visible, #options - scroll)
        for i = 1, shown do
            local index = i + scroll
            local item = options[index]
            local mark = index == selectedIndex and " > " or "   "
            local bg = index == selectedIndex and colors.blue or ui.theme.panelDark
            ui.button(4, 3 + i, math.max(1, w - 8), mark .. optionLabel(item),
                bg, true, "SELECT:" .. tostring(index))
        end

        if #options == 0 then
            ui.label(5, 6, "No available options.", ui.theme.textDark)
        end

        ui.button(2, h - 2, 8, "UP", ui.theme.gray, selectedIndex > 1, "LIST_UP")
        ui.button(11, h - 2, 8, "DOWN", ui.theme.gray, selectedIndex < #options, "LIST_DOWN")
        local nextX = 21
        if allowCustom then
            ui.button(nextX, h - 2, 12, "CUSTOM", ui.theme.orange, true, "LIST_CUSTOM")
        end
        ui.button(w - 10, h - 2, 9, "CANCEL", ui.theme.red, true, "LIST_CANCEL")
        ui.status(tostring(#options) .. " option(s)  |  selected: " ..
            tostring(options[selectedIndex] and optionValue(options[selectedIndex]) or "none"), ui.theme.blue)

        local event, a, b, c = os.pullEvent()
        if event == "key" then
            if a == keyCodes.up then
                moveSelection(-1, visible)
            elseif a == keyCodes.down then
                moveSelection(1, visible)
            elseif a == keyCodes.pageUp then
                moveSelection(-visible, visible)
            elseif a == keyCodes.pageDown then
                moveSelection(visible, visible)
            elseif a == keyCodes.home then
                selectedIndex = 1
                scroll = 0
            elseif a == keyCodes["end"] then
                selectedIndex = #options
                scroll = math.max(0, #options - visible)
            elseif a == keyCodes.enter or a == keyCodes.numPadEnter then
                if #options > 0 then return accept(selectedIndex) end
            elseif a == keyCodes.escape or a == keyCodes.esc then
                return nil, false
            end
        elseif event == "mouse_scroll" then
            if a < 0 then
                moveSelection(-1, visible)
            elseif a > 0 then
                moveSelection(1, visible)
            end
        elseif event == "mouse_click" or event == "monitor_touch" then
            local x, y = b, c
            local action = ui.getButton(x, y)
            if action == "LIST_UP" then
                moveSelection(-1, visible)
            elseif action == "LIST_DOWN" then
                moveSelection(1, visible)
            elseif action == "LIST_CUSTOM" then
                local custom, accepted = ui.textInput("CUSTOM VALUE", "Enter a custom value",
                    tostring(selectedValue or ""), {maxLength = 64})
                if accepted and custom and custom ~= "" then return custom, true end
            elseif action == "LIST_CANCEL" then
                return nil, false
            elseif action and action:sub(1, 7) == "SELECT:" then
                local index = tonumber(action:sub(8))
                if index and options[index] ~= nil then
                    selectedIndex = index
                    return accept(index)
                end
            end
        end
    end
end


function ui.multiSelect(title, prompt, options, selectedValues)
    local selected = {}
    local values = {}
    local keyCodes = keys or {}
    for _, value in ipairs(selectedValues or {}) do selected[tostring(value)] = true end
    for _, value in ipairs(options or {}) do values[#values + 1] = tostring(value) end

    local selectedIndex, scroll = 1, 0
    local function moveSelection(delta, visible)
        if #values == 0 then return end
        selectedIndex = math.max(1, math.min(#values, selectedIndex + delta))
        if selectedIndex <= scroll then
            scroll = selectedIndex - 1
        elseif selectedIndex > scroll + visible then
            scroll = selectedIndex - visible
        end
    end
    local function toggleSelected()
        local value = values[selectedIndex]
        if value then selected[value] = not selected[value] end
    end
    local function save()
        local result = {}
        for _, value in ipairs(values) do
            if selected[value] then result[#result + 1] = value end
        end
        return result, true
    end

    while true do
        ui.clear()
        local w, h = term.getSize()
        ui.title(title or "SELECT ITEMS")
        ui.panel(2, 3, math.max(1, w - 2), math.max(8, h - 5), prompt or "Choose one or more items")

        local visible = math.max(1, h - 9)
        local maxScroll = math.max(0, #values - visible)
        scroll = math.max(0, math.min(maxScroll, scroll))
        if #values > 0 then
            selectedIndex = math.max(1, math.min(#values, selectedIndex))
            if selectedIndex <= scroll then
                scroll = selectedIndex - 1
            elseif selectedIndex > scroll + visible then
                scroll = selectedIndex - visible
            end
        end

        for i = 1, math.min(visible, #values - scroll) do
            local index = i + scroll
            local value = values[index]
            local mark = selected[value] and "[X] " or "[ ] "
            local prefix = index == selectedIndex and "> " or "  "
            local bg = index == selectedIndex and colors.blue or ui.theme.panelDark
            ui.button(4, 3 + i, math.max(1, w - 8), prefix .. mark .. value,
                bg, true, "MULTI:" .. tostring(index))
        end

        ui.button(2, h - 2, 7, "UP", ui.theme.gray, selectedIndex > 1, "MULTI_UP")
        ui.button(10, h - 2, 7, "DOWN", ui.theme.gray, selectedIndex < #values, "MULTI_DOWN")
        ui.button(18, h - 2, 9, "ADD", ui.theme.orange, true, "MULTI_ADD")
        ui.button(w - 19, h - 2, 8, "SAVE", ui.theme.green, true, "MULTI_SAVE")
        ui.button(w - 10, h - 2, 9, "CANCEL", ui.theme.red, true, "MULTI_CANCEL")
        ui.status(tostring(#values) .. " available role(s)  |  SPACE toggles  |  ENTER saves", ui.theme.blue)

        local event, a, b, c = os.pullEvent()
        if event == "key" then
            if a == keyCodes.up then
                moveSelection(-1, visible)
            elseif a == keyCodes.down then
                moveSelection(1, visible)
            elseif a == keyCodes.pageUp then
                moveSelection(-visible, visible)
            elseif a == keyCodes.pageDown then
                moveSelection(visible, visible)
            elseif a == keyCodes.space then
                toggleSelected()
            elseif a == keyCodes.enter or a == keyCodes.numPadEnter then
                return save()
            elseif a == keyCodes.escape or a == keyCodes.esc then
                return nil, false
            end
        elseif event == "char" and a == " " then
            toggleSelected()
        elseif event == "mouse_scroll" then
            if a < 0 then moveSelection(-1, visible)
            elseif a > 0 then moveSelection(1, visible) end
        elseif event == "mouse_click" or event == "monitor_touch" then
            local action = ui.getButton(b, c)
            if action == "MULTI_UP" then
                moveSelection(-1, visible)
            elseif action == "MULTI_DOWN" then
                moveSelection(1, visible)
            elseif action == "MULTI_ADD" then
                local custom, accepted = ui.textInput("ADD ITEM", "Enter a role name", "",
                    {maxLength = 32})
                if accepted and custom and custom ~= "" then
                    local exists = false
                    for _, value in ipairs(values) do
                        if value == custom then exists = true break end
                    end
                    if not exists then values[#values + 1] = custom end
                    selected[custom] = true
                    selectedIndex = #values
                end
            elseif action == "MULTI_SAVE" then
                return save()
            elseif action == "MULTI_CANCEL" then
                return nil, false
            elseif action and action:sub(1, 6) == "MULTI:" then
                local index = tonumber(action:sub(7))
                if index and values[index] then
                    selectedIndex = index
                    toggleSelected()
                end
            end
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
        ui.status("ENTER or click OK to continue", ui.theme.blue)
        local event, key, cx, cy = os.pullEvent()
        if (event == "mouse_click" or event == "monitor_touch") and ui.getButton(cx, cy) == "MESSAGE_OK" then return end
        if event == "key" and keys and (key == keys.enter or key == keys.numPadEnter or key == keys.space) then
            return
        end
    end
end

return ui