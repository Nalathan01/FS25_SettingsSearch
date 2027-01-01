SettingsSearch = {}
SettingsSearch.MOD_NAME = g_currentModName or "FS25_SettingsSearch"
SettingsSearch.MOD_DIRECTORY = g_currentModDirectory or ""
SettingsSearch.LOG_PREFIX = "[Settings Search]"

local SettingsSearch_mt = Class(SettingsSearch)


function SettingsSearch.new()
    local self = setmetatable({}, SettingsSearch_mt)

    self.installed = false
    self.searchBar = nil
    self.searchText = ""

    self.controlsList = nil
    self.controlsPage = nil
    self.controlsOriginalData = nil
    self.controlsFilteredData = nil
    self.controlsOriginalReloadData = nil
    self.controlsReloadHooked = false
    self.isReloadingControls = false
    self.isSyncingSearchText = false
    self.controlsShapeLogged = false
    self.cellDiagLogged = 0
    self.controlsSearchedPages = nil

    self.baselineGeneration = 0

    return self
end


function SettingsSearch:loadMap(name)
    self:install()
end


function SettingsSearch:install()
    if self.installed then
        return
    end
    if InGameMenuSettingsFrame == nil or Utils == nil or Utils.appendedFunction == nil then
        Logging.error("%s InGameMenuSettingsFrame nicht verfuegbar, Suchleiste wird nicht installiert", SettingsSearch.LOG_PREFIX)
        return
    end

    InGameMenuSettingsFrame.onFrameOpen = Utils.appendedFunction(InGameMenuSettingsFrame.onFrameOpen, function(settingsFrame)
        self:onSettingsFrameOpen(settingsFrame)
    end)

    if InGameMenuSettingsFrame.onFrameClose ~= nil then
        InGameMenuSettingsFrame.onFrameClose = Utils.appendedFunction(InGameMenuSettingsFrame.onFrameClose, function(settingsFrame)
            self:onSettingsFrameClose(settingsFrame)
        end)
    end

    if InGameMenu ~= nil and InGameMenu.onClose ~= nil then
        InGameMenu.onClose = Utils.appendedFunction(InGameMenu.onClose, function()
            self:clearSearch()
        end)
    end

    self.installed = true
end


function SettingsSearch:onSettingsFrameOpen(settingsFrame)
    if g_inGameMenu == nil or g_inGameMenu.pageSettings ~= settingsFrame then
        return
    end

    if self.searchText == "" then
        self.baselineGeneration = self.baselineGeneration + 1
    end

    if self.searchBar == nil then
        self:createSearchBar(settingsFrame)
    end

    if self.searchBar ~= nil then
        self:installEscOverride(self.searchBar)
    end

    if self.searchText ~= "" then
        if self.searchBar ~= nil then
            self.isSyncingSearchText = true
            self.searchBar:setSearchText(self.searchText)
            self.isSyncingSearchText = false
        end
        self:applyFilter(true)
    else
        self:applyFilter(false)
    end
end


function SettingsSearch:onSettingsFrameClose(settingsFrame)
    if g_inGameMenu == nil or g_inGameMenu.pageSettings ~= settingsFrame then
        return
    end

    local dialogOpen = g_gui ~= nil and g_gui.getIsDialogVisible ~= nil and g_gui:getIsDialogVisible()
    local menuOpen = g_inGameMenu ~= nil and g_inGameMenu.isOpen
    if dialogOpen or menuOpen then
        return
    end

    self:clearSearch()
end


function SettingsSearch:createSearchBar(settingsFrame)
    if g_gui.loadProfiles ~= nil then
        g_gui:loadProfiles(Utils.getFilename("gui/guiProfiles.xml", SettingsSearch.MOD_DIRECTORY))
    end

    local bar = SettingsSearchBar.register()
    if bar == nil or bar.searchInput == nil then
        Logging.error("%s SettingsSearchBar.xml konnte nicht geladen werden", SettingsSearch.LOG_PREFIX)
        return
    end

    bar.searchInput.forceFocus = false

    self:attachSearchBar(settingsFrame, bar)
    self:installEscOverride(bar)
    self.searchBar = bar
end


function SettingsSearch:installEscOverride(bar)
    local searchInput = bar.searchInput
    if searchInput == nil or searchInput.ssEscOverrideInstalled then
        return
    end
    searchInput.ssEscOverrideInstalled = true

    local mod = self

    local function handleEsc(input)
        if input.ssEscConsumedForThisPress then
            return
        end
        input.ssEscConsumedForThisPress = true

        if mod.searchText ~= "" then
            mod:clearSearch()
            return
        end
        if input.isCapturingInput then
            input:setCaptureInput(false)
        end
        if input.forcePressed then
            input:setForcePressed(false)
        end
        g_gui:showGui("")
    end

    if searchInput.inputEvent ~= nil then
        local originalInputEvent = searchInput.inputEvent
        searchInput.inputEvent = function(input, action, value, eventUsed)
            if action == InputAction.MENU_BACK or action == InputAction.MENU_CANCEL then
                handleEsc(input)
                return true
            end
            return originalInputEvent(input, action, value, eventUsed)
        end
    end

    if searchInput.keyEvent ~= nil then
        local originalKeyEvent = searchInput.keyEvent
        searchInput.keyEvent = function(input, unicode, sym, modifier, isDown, eventUsed)
            if sym == Input.KEY_esc then
                if isDown then
                    input.ssEscConsumedForThisPress = false
                else
                    handleEsc(input)
                    return true
                end
            end
            return originalKeyEvent(input, unicode, sym, modifier, isDown, eventUsed)
        end
    end
end


function SettingsSearch:attachSearchBar(settingsFrame, bar)
    if bar.parent ~= nil then
        bar.parent:removeElement(bar)
    end

    table.insert(settingsFrame.elements, bar)
    bar.parent = settingsFrame

    settingsFrame:updateAbsolutePosition()

    local currentGui = FocusManager.currentGui
    FocusManager:setGui(settingsFrame.name)
    FocusManager:removeElement(bar)
    FocusManager:loadElementFromCustomValues(bar)
    FocusManager:setGui(currentGui)
end


function SettingsSearch:onSearchTextChanged(text)
    if self.isSyncingSearchText then
        return
    end
    self.searchText = tostring(text or "")
    self:applyFilter(false)
end


function SettingsSearch:clearSearch()
    self.searchText = ""
    if self.searchBar ~= nil then
        self.isSyncingSearchText = true
        self.searchBar:setSearchText("")
        self.isSyncingSearchText = false
    end
    self:applyFilter(false)
end


local function isRowCandidate(element)
    if element == nil or element.name == "sectionHeader" then
        return false
    end
    if element.typeName ~= "Bitmap" and element.typeName ~= "GuiElement" then
        return false
    end
    if element.elements == nil then
        return false
    end
    for _, child in pairs(element.elements) do
        if child.typeName == "Text" then
            return true
        end
    end
    return false
end


local function getElementText(element)
    if element.getText ~= nil then
        local text = element:getText()
        if text ~= nil and text ~= "" then
            return text
        end
    end
    return element.text
end


local function collectRowText(element, parts)
    if element.typeName == "Text" then
        local text = getElementText(element)
        if text ~= nil and text ~= "" then
            table.insert(parts, text)
        end
    end
    if element.elements ~= nil then
        for _, child in pairs(element.elements) do
            collectRowText(child, parts)
        end
    end
end


function SettingsSearch:filterPage(page)
    if page == nil or page.elements == nil then
        return
    end

    local search = string.lower(self.searchText or "")
    local layoutsToInvalidate = {}
    local currentHeader = nil
    local currentHeaderMatches = false
    local headerHasVisibleRow = {}
    local unrecognizedByHeader = {}
    local generation = self.baselineGeneration

    local function getBaselineVisible(child)
        if child.ssBaselineGeneration ~= generation then
            child.ssBaselineVisible = child.visible
            child.ssBaselineGeneration = generation
        end
        return child.ssBaselineVisible
    end

    local function walk(container)
        if container.elements == nil then
            return false
        end
        local foundRecognized = false
        for _, child in pairs(container.elements) do
            if child.name == "sectionHeader" then
                currentHeader = child
                currentHeaderMatches = false
                if search ~= "" then
                    local headerText = getElementText(child)
                    currentHeaderMatches = headerText ~= nil and string.find(string.lower(headerText), search, 1, true) ~= nil
                end
                if headerHasVisibleRow[child] == nil then
                    headerHasVisibleRow[child] = false
                end
                foundRecognized = true
            elseif isRowCandidate(child) then
                local wasVisible = getBaselineVisible(child)

                local matches = true
                if search ~= "" and not currentHeaderMatches then
                    local parts = {}
                    collectRowText(child, parts)
                    matches = string.find(string.lower(table.concat(parts, " ")), search, 1, true) ~= nil
                end

                child:setVisible(matches and wasVisible)

                if matches and currentHeader ~= nil then
                    headerHasVisibleRow[currentHeader] = true
                end
                if child.parent ~= nil then
                    layoutsToInvalidate[child.parent] = true
                end
                foundRecognized = true
            else
                local childHadRecognized = walk(child)
                if childHadRecognized then
                    foundRecognized = true
                elseif currentHeader ~= nil then
                    local list = unrecognizedByHeader[currentHeader]
                    if list == nil then
                        list = {}
                        unrecognizedByHeader[currentHeader] = list
                    end
                    table.insert(list, child)
                end
            end
        end
        return foundRecognized
    end

    walk(page)

    for header, hasVisibleRow in pairs(headerHasVisibleRow) do
        local headerVisible = search == "" or hasVisibleRow
        header:setVisible(headerVisible)

        local unrecognized = unrecognizedByHeader[header]
        if unrecognized ~= nil then
            for _, child in ipairs(unrecognized) do
                local wasVisible = getBaselineVisible(child)
                child:setVisible(headerVisible and wasVisible)
                if child.parent ~= nil then
                    layoutsToInvalidate[child.parent] = true
                end
            end
        end
    end

    for layout in pairs(layoutsToInvalidate) do
        if layout.invalidateLayout ~= nil then
            layout:invalidateLayout()
        end
    end
end


local function findControlsList(container)
    if container == nil or container.elements == nil then
        return nil
    end
    for _, child in pairs(container.elements) do
        if child.cellCache ~= nil and child.dataSource ~= nil and child.dataSource.controlsData ~= nil then
            return child
        end
        local found = findControlsList(child)
        if found ~= nil then
            return found
        end
    end
    return nil
end


local function getGroupSearchNames(group)
    local displayName = tostring(group.name or "")
    if string.sub(displayName, 1, 6) == "$l10n_" and g_i18n ~= nil then
        displayName = g_i18n:convertText(displayName)
    end

    local acronym = string.gsub(displayName, "[^%u]", "")
    return string.lower(displayName), string.lower(acronym)
end


local function buildTemplateSet(list)
    local templates = {}
    if list ~= nil and type(list.cellDatabase) == "table" then
        for _, v in pairs(list.cellDatabase) do
            if type(v) == "table" then
                templates[v] = true
            end
        end
    end
    return templates
end


local function isManagedListCell(cell, templates)
    if type(cell) ~= "table" then
        return false
    end
    if templates ~= nil and templates[cell] then
        return false
    end
    return cell.sectionIndex ~= nil
        or cell.indexInSection ~= nil
        or cell.isHeader == true
        or cell.isEmptyCell == true
        or (cell.reusableName ~= nil and cell.visible ~= false)
end


local function logCellDiag(mod, label, cell)
    if mod == nil then
        return
    end
    local count = mod.cellDiagLogged or 0
    if count >= 5 then
        return
    end
    mod.cellDiagLogged = count + 1
    Logging.info(
        "%s %s section=%s index=%s reusable=%s header=%s empty=%s visible=%s name=%s type=%s",
        SettingsSearch.LOG_PREFIX,
        tostring(label),
        tostring(cell.sectionIndex),
        tostring(cell.indexInSection),
        tostring(cell.reusableName),
        tostring(cell.isHeader),
        tostring(cell.isEmptyCell),
        tostring(cell.visible),
        tostring(cell.name),
        tostring(cell.typeName)
    )
end


local function forceDetachCell(list, cell)
    if list.removeElement ~= nil then
        list:removeElement(cell)
    end
    if list.elements ~= nil then
        for i = #list.elements, 1, -1 do
            if list.elements[i] == cell then
                table.remove(list.elements, i)
            end
        end
        for k, v in pairs(list.elements) do
            if v == cell then
                list.elements[k] = nil
            end
        end
    end
    if cell.parent == list then
        cell.parent = nil
    end
    cell.ssHidden = true
    if cell.setVisible ~= nil then
        cell:setVisible(false)
    end
    cell.sectionIndex = nil
    cell.indexInSection = nil
    if cell.setSelected ~= nil then
        cell:setSelected(false)
    end
    if cell.setHighlighted ~= nil then
        cell:setHighlighted(false)
    end
end


local function guardCellPositions(list)
    if list == nil or list.ssPositionGuard or list.updateCellPosition == nil then
        return
    end
    list.ssPositionGuard = true
    local original = list.updateCellPosition

    list.updateCellPosition = function(self, cell)
        local section = self.sections ~= nil and cell.sectionIndex ~= nil and self.sections[cell.sectionIndex] or nil
        if section == nil or (cell.indexInSection ~= nil and section.itemOffsets ~= nil and section.itemOffsets[cell.indexInSection] == nil) then
            cell.ssHidden = true
            if cell.setVisible ~= nil then
                cell:setVisible(false)
            end
            return
        end
        if cell.ssHidden then
            cell.ssHidden = false
            if cell.setVisible ~= nil then
                cell:setVisible(true)
            end
        end
        return original(self, cell)
    end
end


local function releaseListCells(mod, list)
    local templates = buildTemplateSet(list)
    list.selectedSectionIndex = 0
    list.selectedIndex = 0

    if list.dataSource ~= nil then
        list.dataSource.nextFocusSection = nil
        list.dataSource.nextFocusCell = nil
    end

    local cells = {}
    for _, cell in pairs(list.elements) do
        if isManagedListCell(cell, templates) then
            table.insert(cells, cell)
        end
    end
    for _, cell in ipairs(cells) do
        if cell.getAttribute ~= nil then
            for i = 1, 3 do
                local btn = cell:getAttribute("actionButton" .. i)
                if btn ~= nil and btn.getIsFocused ~= nil and btn:getIsFocused() then
                    if FocusManager ~= nil and FocusManager.unsetFocus ~= nil then
                        FocusManager:unsetFocus(btn)
                    end
                end
            end
        end
        if list.dataSource ~= nil and list.dataSource.currentFocusCell == cell then
            list.dataSource.currentFocusCell = nil
        end
        if cell.setSelected ~= nil then
            cell:setSelected(false)
        end
        if cell.setHighlighted ~= nil then
            cell:setHighlighted(false)
        end
        if list.selectedElement == cell then
            list.selectedElement = nil
        end
        if SmoothListElement ~= nil and SmoothListElement.queueReusableCell ~= nil and cell.reusableName ~= nil and list.cellCache ~= nil and list.cellCache[cell.reusableName] ~= nil then
            SmoothListElement.queueReusableCell(list, cell)
        else
            list:queueReusableCell(cell)
        end
    end

    local lingering = {}
    for _, cell in pairs(list.elements) do
        if isManagedListCell(cell, templates) then
            table.insert(lingering, cell)
        end
    end
    for _, cell in ipairs(lingering) do
        logCellDiag(mod, "post-queue lingering cell", cell)
        forceDetachCell(list, cell)
    end

    list.sections = {}
end


local function cleanupReloadedListCells(mod, list)
    if list == nil or list.elements == nil then
        return
    end
    local templates = buildTemplateSet(list)
    local staleCells = {}
    local staleSet = {}
    local seenSlots = {}
    local checkDuplicates = (list.numLateralItems == nil or list.numLateralItems == 1)

    local function markStale(cell)
        if not staleSet[cell] then
            staleSet[cell] = true
            table.insert(staleCells, cell)
        end
    end

    for _, cell in ipairs(list.elements) do
        if isManagedListCell(cell, templates) then
            local sec = cell.sectionIndex ~= nil and list.sections ~= nil and list.sections[cell.sectionIndex] or nil
            if cell.sectionIndex == nil then
                markStale(cell)
            elseif sec == nil or (cell.indexInSection ~= nil and sec.itemOffsets ~= nil and sec.itemOffsets[cell.indexInSection] == nil) then
                markStale(cell)
            elseif checkDuplicates then
                local slotKey = tostring(cell.sectionIndex) .. ":" .. tostring(cell.indexInSection) .. ":" .. tostring(cell.isHeader == true) .. ":" .. tostring(cell.isEmptyCell == true)
                local prevCell = seenSlots[slotKey]
                if prevCell ~= nil and prevCell ~= cell then
                    markStale(prevCell)
                end
                seenSlots[slotKey] = cell
            end
        end
    end

    for _, cell in ipairs(staleCells) do
        logCellDiag(mod, "post-reload stale cell", cell)
        forceDetachCell(list, cell)
    end
end


local KEY_ALIASES = {
    lctrl = { "ctrl", "strg", "control", "lctrl", "lstrg" },
    rctrl = { "ctrl", "strg", "control", "rctrl", "rstrg" },
    ctrl = { "ctrl", "strg", "control" },
    strg = { "ctrl", "strg", "control" },
    lshift = { "shift", "umschalt", "lshift" },
    rshift = { "shift", "umschalt", "rshift" },
    shift = { "shift", "umschalt" },
    umschalt = { "shift", "umschalt" },
    lalt = { "alt", "lalt" },
    ralt = { "alt", "ralt", "altgr" },
    alt = { "alt" },
    space = { "space", "leertaste" },
    ["return"] = { "enter", "return" },
    kp_enter = { "enter", "return", "numenter", "kpenter" },
    delete = { "del", "delete", "entf" },
    backspace = { "backspace", "ruecktaste", "back" },
    escape = { "esc", "escape" },
    insert = { "ins", "insert", "einfg" },
    home = { "home", "pos1" },
    ["end"] = { "end", "ende" },
    pageup = { "pgup", "pageup", "bildauf" },
    pagedown = { "pgdn", "pagedown", "bildab" },
    print = { "print", "printscreen", "druck" },
    mouse_button_left = { "lmb", "mouse1", "leftmouse", "mouseleft", "mauslinks", "mouse", "maus" },
    mouse_button_right = { "rmb", "mouse2", "rightmouse", "mouseright", "mausrechts", "mouse", "maus" },
    mouse_button_middle = { "mmb", "mouse3", "middlemouse", "mausmitte", "mouse", "maus" },
    mouse_button_4 = { "mouse4", "mb4", "mouse", "maus" },
    mouse_button_5 = { "mouse5", "mb5", "mouse", "maus" },
    mouse_button_wheel_up = { "wheelup", "scrollup", "mausrad", "mouse", "maus" },
    mouse_button_wheel_down = { "wheeldown", "scrolldown", "mausrad", "mouse", "maus" },
    kp_0 = { "num0", "kp0" },
    kp_1 = { "num1", "kp1" },
    kp_2 = { "num2", "kp2" },
    kp_3 = { "num3", "kp3" },
    kp_4 = { "num4", "kp4" },
    kp_5 = { "num5", "kp5" },
    kp_6 = { "num6", "kp6" },
    kp_7 = { "num7", "kp7" },
    kp_8 = { "num8", "kp8" },
    kp_9 = { "num9", "kp9" },
    kp_plus = { "numplus", "kpplus", "plus" },
    kp_minus = { "numminus", "kpminus", "minus" },
    kp_multiply = { "nummul", "kpmultiply", "mul" },
    kp_divide = { "numdiv", "kpdivide", "div" },
    kp_period = { "numdot", "kpperiod" }
}

local KNOWN_SINGLE_KEY_TOKENS = {
    f1 = true, f2 = true, f3 = true, f4 = true, f5 = true, f6 = true,
    f7 = true, f8 = true, f9 = true, f10 = true, f11 = true, f12 = true,
    ctrl = true, lctrl = true, rctrl = true, strg = true, control = true,
    shift = true, lshift = true, rshift = true, umschalt = true,
    alt = true, lalt = true, ralt = true, altgr = true,
    tab = true, space = true, leertaste = true, enter = true, ["return"] = true,
    esc = true, escape = true, backspace = true, ruecktaste = true,
    del = true, delete = true, entf = true, ins = true, insert = true, einfg = true,
    home = true, pos1 = true, ende = true, pgup = true, pageup = true, bildauf = true,
    pgdn = true, pagedown = true, bildab = true,
    print = true, printscreen = true, druck = true,
    lmb = true, rmb = true, mmb = true, mouse = true, maus = true,
    mouse1 = true, mouse2 = true, mouse3 = true, mouse4 = true, mouse5 = true,
    wheelup = true, wheeldown = true, scrollup = true, scrolldown = true, mausrad = true,
    num0 = true, num1 = true, num2 = true, num3 = true, num4 = true,
    num5 = true, num6 = true, num7 = true, num8 = true, num9 = true,
    kp0 = true, kp1 = true, kp2 = true, kp3 = true, kp4 = true,
    kp5 = true, kp6 = true, kp7 = true, kp8 = true, kp9 = true,
    pause = true, capslock = true
}


local function trimString(s)
    return (string.gsub(tostring(s or ""), "^%s*(.-)%s*$", "%1"))
end


local function normalizeKeyName(raw)
    local s = string.lower(trimString(raw))
    if s == "" then
        return ""
    end
    s = string.gsub(s, "^input_key_", "")
    s = string.gsub(s, "^key_", "")
    s = string.gsub(s, "^axis_", "")
    return s
end


local function addKeyAliases(aliasSet, raw)
    local norm = normalizeKeyName(raw)
    if norm == "" then
        return
    end
    aliasSet[norm] = true
    local compact = string.gsub(norm, "_", "")
    if compact ~= norm then
        aliasSet[compact] = true
    end
    local aliases = KEY_ALIASES[norm]
    if aliases ~= nil then
        for _, a in ipairs(aliases) do
            aliasSet[a] = true
        end
    end
end


local function addTextAliases(aliasSet, text)
    local lower = string.lower(trimString(text))
    if lower == "" then
        return
    end
    for tok in string.gmatch(lower, "[^%+%-%s/]+") do
        if tok ~= "" then
            aliasSet[tok] = true
            local aliases = KEY_ALIASES[tok]
            if aliases ~= nil then
                for _, a in ipairs(aliases) do
                    aliasSet[a] = true
                end
            end
        end
    end
end


local function parseKeyQuery(search)
    local q = trimString(string.lower(search or ""))
    if q == "" then
        return nil
    end

    local explicit = false
    local prefixed = string.match(q, "^key:%s*(.+)$") or string.match(q, "^bind:%s*(.+)$")
    if prefixed ~= nil then
        explicit = true
        q = trimString(prefixed)
    end
    if q == "" then
        return nil
    end

    local tokens = {}
    for tok in string.gmatch(q, "[^%+%-%s/]+") do
        if tok ~= "" then
            table.insert(tokens, tok)
        end
    end
    if #tokens == 0 then
        return nil
    end
    if #tokens == 1 and not explicit and not KNOWN_SINGLE_KEY_TOKENS[tokens[1]] then
        return nil
    end

    return { tokens = tokens, explicit = explicit }
end


local function collectBindingTable(tbl, entries, seen, depth)
    if type(tbl) ~= "table" or depth > 4 or seen[tbl] then
        return
    end
    seen[tbl] = true

    if tbl.axisNames ~= nil and type(tbl.axisNames) == "table" and #tbl.axisNames > 0 then
        local aliasSet = {}
        local parts = {}
        for _, axis in ipairs(tbl.axisNames) do
            addKeyAliases(aliasSet, axis)
            table.insert(parts, normalizeKeyName(axis))
        end
        local displayText = table.concat(parts, " ")
        table.insert(entries, { aliases = aliasSet, text = displayText })
        return
    end

    if type(tbl.axisName) == "string" and tbl.axisName ~= "" then
        local aliasSet = {}
        addKeyAliases(aliasSet, tbl.axisName)
        table.insert(entries, { aliases = aliasSet, text = normalizeKeyName(tbl.axisName) })
        return
    end

    for _, v in pairs(tbl) do
        if type(v) == "table" then
            collectBindingTable(v, entries, seen, depth + 1)
        end
    end
end


local function addStringFieldEntry(entries, val)
    if type(val) ~= "string" then
        return
    end
    local lower = string.lower(trimString(val))
    if lower == "" then
        return
    end
    local aliasSet = {}
    addTextAliases(aliasSet, lower)
    table.insert(entries, { aliases = aliasSet, text = lower })
end


local function extractActionBindings(action)
    local entries = {}
    if type(action) ~= "table" then
        return entries
    end

    if type(action.columnBindings) == "table" or type(action.columnTexts) == "table" then
        local columns = {}
        if type(action.columnBindings) == "table" then
            for col in pairs(action.columnBindings) do
                columns[col] = true
            end
        end
        if type(action.columnTexts) == "table" then
            for col in pairs(action.columnTexts) do
                columns[col] = true
            end
        end

        for col in pairs(columns) do
            local aliasSet = {}
            local parts = {}
            local binding = type(action.columnBindings) == "table" and action.columnBindings[col] or nil
            if type(binding) == "table" then
                if type(binding.axisNames) == "table" then
                    for _, axis in ipairs(binding.axisNames) do
                        addKeyAliases(aliasSet, axis)
                        table.insert(parts, normalizeKeyName(axis))
                    end
                elseif type(binding.axisName) == "string" and binding.axisName ~= "" then
                    addKeyAliases(aliasSet, binding.axisName)
                    table.insert(parts, normalizeKeyName(binding.axisName))
                end
            end
            local colText = type(action.columnTexts) == "table" and action.columnTexts[col] or nil
            if type(colText) == "string" then
                local trimmed = trimString(colText)
                if trimmed ~= "" then
                    addTextAliases(aliasSet, trimmed)
                    table.insert(parts, string.lower(trimmed))
                end
            end
            if #parts > 0 then
                table.insert(entries, { aliases = aliasSet, text = table.concat(parts, " ") })
            end
        end

        return entries
    end

    local seen = {}
    if action.bindings ~= nil then
        collectBindingTable(action.bindings, entries, seen, 0)
    end
    if type(action.action) == "table" and action.action.bindings ~= nil then
        collectBindingTable(action.action.bindings, entries, seen, 0)
    end

    for _, field in ipairs({ "column1", "column2", "primary", "secondary", "displayString", "inputText", "bindingText", "keyNames", "mouse", "gamepad" }) do
        addStringFieldEntry(entries, action[field])
    end

    if #entries == 0 and g_inputBinding ~= nil then
        local actionName = action.name or action.actionName or (type(action.action) == "table" and action.action.name)
        if type(actionName) == "string" and actionName ~= "" and g_inputBinding.nameActions ~= nil then
            local ok, inputAction = pcall(function()
                return g_inputBinding.nameActions[actionName]
            end)
            if ok and type(inputAction) == "table" and inputAction.bindings ~= nil then
                collectBindingTable(inputAction.bindings, entries, seen, 0)
            end
        end
    end

    return entries
end


local function textContainsToken(text, tok)
    if text == nil or text == "" then
        return false
    end
    if string.len(tok) <= 1 then
        local escaped = string.gsub(tok, "([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")
        return string.find(text, "^" .. escaped .. "[^%w]") ~= nil
            or string.find(text, "[^%w]" .. escaped .. "$") ~= nil
            or string.find(text, "[^%w]" .. escaped .. "[^%w]") ~= nil
            or text == tok
    end
    return string.find(text, tok, 1, true) ~= nil
end


local function actionMatchesKeybind(action, keyQuery)
    if keyQuery == nil then
        return false
    end
    local entries = extractActionBindings(action)
    for _, entry in ipairs(entries) do
        local allMatched = true
        for _, tok in ipairs(keyQuery.tokens) do
            if not entry.aliases[tok] and not textContainsToken(entry.text, tok) then
                allMatched = false
                break
            end
        end
        if allMatched then
            return true
        end
    end
    return false
end


local function logActionShapeOnce(self, data)
    if self.controlsShapeLogged or type(data) ~= "table" then
        return
    end
    local firstGroup = data[1]
    if type(firstGroup) ~= "table" then
        return
    end
    local firstAction = firstGroup[1]
    if type(firstAction) ~= "table" then
        return
    end
    self.controlsShapeLogged = true
    local keys = {}
    for k, v in pairs(firstAction) do
        table.insert(keys, tostring(k) .. ":" .. type(v))
    end
    table.sort(keys)
    Logging.info("%s Controls action shape (no bindings extracted): %s", SettingsSearch.LOG_PREFIX, table.concat(keys, ", "))
end


function SettingsSearch:reloadControlsList(targetSection, targetIndex, targetOffset, targetViewOffset)
    if self.controlsList == nil then
        return
    end
    local list = self.controlsList
    local reloadFn = self.controlsOriginalReloadData or list.reloadData
    local sec = targetSection ~= nil and targetSection or list.selectedSectionIndex
    local idx = targetIndex ~= nil and targetIndex or list.selectedIndex
    local offset = targetOffset ~= nil and targetOffset or list.viewOffset
    local target = targetViewOffset ~= nil and targetViewOffset or list.targetViewOffset

    self.isReloadingControls = true
    local ok, err = pcall(function()
        releaseListCells(self, list)
        list.viewOffset = offset
        list.targetViewOffset = target
        list.selectedSectionIndex = sec
        list.selectedIndex = idx
        reloadFn(list, true)
        cleanupReloadedListCells(self, list)
    end)
    self.isReloadingControls = false
    if not ok then
        Logging.error("%s Fehler beim Aktualisieren der Steuerungsliste: %s", SettingsSearch.LOG_PREFIX, tostring(err))
    end
end


function SettingsSearch:installControlsReloadHook(list)
    if self.controlsReloadHooked or list == nil or list.reloadData == nil then
        return
    end
    self.controlsReloadHooked = true
    local mod = self
    local originalReloadData = list.reloadData
    self.controlsOriginalReloadData = originalReloadData

    list.reloadData = function(lst, ...)
        if mod.isReloadingControls then
            return originalReloadData(lst, ...)
        end
        if lst.dataSource ~= nil and lst.dataSource.controlsData ~= nil and lst.dataSource.controlsData ~= mod.controlsFilteredData then
            mod.controlsOriginalData = lst.dataSource.controlsData
        end
        if mod.searchText ~= "" and mod.controlsPage ~= nil then
            mod:filterControlsPage(mod.controlsPage, true)
            return
        end
        return originalReloadData(lst, ...)
    end
end


function SettingsSearch:filterControlsPage(page, preservePosition)
    if self.controlsList == nil then
        self.controlsSearchedPages = self.controlsSearchedPages or {}
        if self.controlsSearchedPages[page] then
            return false
        end
        self.controlsSearchedPages[page] = true

        local list = findControlsList(page)
        if list == nil then
            return false
        end

        self.controlsList = list
        self.controlsPage = page
        self.controlsOriginalData = list.dataSource.controlsData
        self:installControlsReloadHook(list)
        guardCellPositions(list)
    end

    if page ~= self.controlsPage then
        return false
    end

    local dataSource = self.controlsList.dataSource
    if dataSource == nil then
        return true
    end
    if dataSource.controlsData ~= nil and dataSource.controlsData ~= self.controlsFilteredData then
        self.controlsOriginalData = dataSource.controlsData
    end
    if self.controlsOriginalData == nil then
        return true
    end

    local search = string.lower(self.searchText or "")

    local function applyControlsData(newData, isFiltered)
        local prevSection = self.controlsList.selectedSectionIndex or 1
        local prevIndex = self.controlsList.selectedIndex or 1
        local prevOffset = self.controlsList.viewOffset or 0
        local prevTarget = self.controlsList.targetViewOffset or 0

        local targetSection = 1
        local targetIndex = 1
        local targetOffset = 0
        local targetViewOffset = 0

        if preservePosition and #newData > 0 then
            local sec = math.min(math.max(prevSection, 1), #newData)
            local secData = newData[sec]
            local maxIdx = type(secData) == "table" and math.max(#secData, 1) or 1
            targetSection = sec
            targetIndex = math.min(math.max(prevIndex, 1), maxIdx)
            targetOffset = prevOffset
            targetViewOffset = prevTarget
        end

        self.controlsFilteredData = isFiltered and newData or nil
        dataSource.controlsData = newData
        self:reloadControlsList(targetSection, targetIndex, targetOffset, targetViewOffset)
    end

    if search == "" then
        if dataSource.controlsData ~= self.controlsOriginalData then
            applyControlsData(self.controlsOriginalData, false)
        else
            self.controlsFilteredData = nil
        end
        return true
    end

    local keyQuery = parseKeyQuery(search)
    local anyBindingsSeen = false
    local filtered = {}
    for _, group in ipairs(self.controlsOriginalData) do
        local groupName, groupAcronym = getGroupSearchNames(group)
        local groupMatches = string.find(groupName, search, 1, true) ~= nil or (string.len(groupAcronym) >= 2 and groupAcronym == search)

        local matchedActions = {}
        for _, action in ipairs(group) do
            if keyQuery ~= nil and not anyBindingsSeen and #extractActionBindings(action) > 0 then
                anyBindingsSeen = true
            end
            if groupMatches then
                table.insert(matchedActions, action)
            else
                local name = string.lower(tostring(action.displayName or ""))
                if string.find(name, search, 1, true) ~= nil or actionMatchesKeybind(action, keyQuery) then
                    table.insert(matchedActions, action)
                end
            end
        end
        if #matchedActions > 0 then
            matchedActions.name = group.name
            table.insert(filtered, matchedActions)
        end
    end

    if keyQuery ~= nil and not anyBindingsSeen then
        logActionShapeOnce(self, self.controlsOriginalData)
    end

    applyControlsData(filtered, true)
    return true
end


function SettingsSearch:applyFilter(preservePosition)
    if g_inGameMenu == nil or g_inGameMenu.pageSettings == nil then
        return
    end

    local settingsFrame = g_inGameMenu.pageSettings
    if settingsFrame.subCategoryPages == nil then
        return
    end

    for _, page in ipairs(settingsFrame.subCategoryPages) do
        if not self:filterControlsPage(page, preservePosition) then
            self:filterPage(page)
        end
    end
end


local settingsSearchInstance = SettingsSearch.new()
g_settingsSearch = settingsSearchInstance
addModEventListener(settingsSearchInstance)
