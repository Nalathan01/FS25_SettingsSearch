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

    if InGameMenuSettingsFrame.assignDeviceTableData ~= nil then
        InGameMenuSettingsFrame.assignDeviceTableData = Utils.overwrittenFunction(InGameMenuSettingsFrame.assignDeviceTableData, function(settingsFrame, superFunc, ...)
            local position = self:getListPosition()
            superFunc(settingsFrame, ...)
            self:onControlsDataAssigned(settingsFrame, position)
        end)
    end

    self.installed = true
end


function SettingsSearch:getListPosition()
    local list = self.controlsList
    if list == nil then
        return nil
    end
    return {
        offset = list.viewOffset,
        section = list.selectedSectionIndex,
        index = list.selectedIndex
    }
end


function SettingsSearch:onControlsDataAssigned(settingsFrame, position)
    local list = self.controlsList
    if list == nil or list.dataSource ~= settingsFrame then
        return
    end

    self.controlsOriginalData = settingsFrame.controlsData

    if self.searchText ~= "" then
        self.restorePosition = position
        self:filterControlsPage(self.controlsPage)
        self.restorePosition = nil
    end
end


function SettingsSearch:onSettingsFrameOpen(settingsFrame)
    if g_inGameMenu == nil or g_inGameMenu.pageSettings ~= settingsFrame then
        return
    end

    self.baselineGeneration = self.baselineGeneration + 1

    if self.searchBar == nil then
        self:createSearchBar(settingsFrame)
    end

    if self.searchBar ~= nil then
        self:installEscOverride(self.searchBar)
    end

    self:clearSearch()
end


function SettingsSearch:onSettingsFrameClose(settingsFrame)
    if g_inGameMenu == nil or g_inGameMenu.pageSettings ~= settingsFrame then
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
    self.searchText = tostring(text or "")
    self:applyFilter()
end


function SettingsSearch:clearSearch()
    self.searchText = ""
    if self.searchBar ~= nil then
        self.searchBar:setSearchText("")
    end
    self:applyFilter()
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


local MODIFIERS = { ctrl = true, shift = true, alt = true }

local KEY_ALIASES = {
    strg = "ctrl", control = "ctrl", steuerung = "ctrl", lctrl = "ctrl", rctrl = "ctrl",
    umschalt = "shift", maj = "shift", lshift = "shift", rshift = "shift",
    altgr = "alt", lalt = "alt", ralt = "alt",
    leertaste = "space", leer = "space", espace = "space",
    enter = "return", eingabe = "return",
    entf = "delete", del = "delete", einfg = "insert", ins = "insert",
    pos1 = "home", ende = "end",
    bildauf = "pageup", bildab = "pagedown",
    escape = "esc"
}


local function normalizeKey(name)
    name = string.gsub(string.lower(name), "%s", "")
    return KEY_ALIASES[name] or name
end


local function getKeyQuery(search)
    local tokens = {}
    for part in string.gmatch(search, "[^%+%-]+") do
        local token = normalizeKey(part)
        if token ~= "" then
            table.insert(tokens, token)
        end
    end
    if #tokens == 0 then
        return nil
    end
    if MODIFIERS[tokens[1]] or (#tokens == 1 and string.match(tokens[1], "^f%d%d?$") ~= nil) then
        return tokens
    end
    return nil
end


local function bindingHasKeys(binding, text, tokens)
    local keys = {}
    local hasText = text ~= nil and text ~= ""
    if hasText then
        for part in string.gmatch(tostring(text), "[^%+]+") do
            keys[normalizeKey(part)] = true
        end
    end
    for _, axisName in pairs(binding.axisNames or {}) do
        local name = string.match(tostring(axisName), "^KEY_(.+)$")
        if name ~= nil and (not hasText or string.len(name) > 1) then
            keys[normalizeKey(name)] = true
        end
    end
    for _, token in ipairs(tokens) do
        if not keys[token] then
            return false
        end
    end
    return true
end


local function actionMatchesKeys(action, search, tokens)
    for _, text in pairs(action.columnTexts or {}) do
        if string.lower(tostring(text)) == search then
            return true
        end
    end
    if tokens ~= nil then
        local texts = action.columnTexts or {}
        for column, binding in pairs(action.columnBindings or {}) do
            if bindingHasKeys(binding, texts[column], tokens) then
                return true
            end
        end
    end
    return false
end


local function guardCellPositions(list)
    if list.ssPositionGuard then
        return
    end
    list.ssPositionGuard = true

    local original = list.updateCellPosition

    list.updateCellPosition = function(self, cell)
        local section = self.sections[cell.sectionIndex]
        if section == nil or section.itemOffsets[cell.indexInSection] == nil then
            cell.ssSkipped = true
            cell:setVisible(false)
            return
        end
        if cell.ssSkipped then
            cell.ssSkipped = false
            cell:setVisible(true)
        end
        return original(self, cell)
    end
end


local function clearCellFocus(list, cell)
    if cell.getAttribute ~= nil then
        for i = 1, 3 do
            local button = cell:getAttribute("actionButton" .. i)
            if button ~= nil and button.getIsFocused ~= nil and button:getIsFocused() then
                FocusManager:unsetFocus(button)
            end
        end
    end
    if list.dataSource ~= nil and list.dataSource.currentFocusCell == cell then
        list.dataSource.currentFocusCell = nil
    end
end


local function releaseListCells(list)
    if list.dataSource ~= nil then
        list.dataSource.nextFocusSection = nil
        list.dataSource.nextFocusCell = nil
    end

    local cells = {}
    for _, cell in pairs(list.elements) do
        if cell.sectionIndex ~= nil then
            table.insert(cells, cell)
        end
    end
    for _, cell in ipairs(cells) do
        clearCellFocus(list, cell)
        SmoothListElement.queueReusableCell(list, cell)
    end

    list.sections = {}
end


function SettingsSearch:reloadControlsList()
    releaseListCells(self.controlsList)
    self.controlsList:reloadData()
end


function SettingsSearch:filterControlsPage(page)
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
        guardCellPositions(list)
        self.controlsPage = page
        self.controlsOriginalData = list.dataSource.controlsData
    end

    if page ~= self.controlsPage then
        return false
    end

    local dataSource = self.controlsList.dataSource
    local search = string.lower(self.searchText or "")

    local function resetListPosition()
        self.controlsList.viewOffset = 0
        self.controlsList.targetViewOffset = 0
        self.controlsList.selectedSectionIndex = 1
        self.controlsList.selectedIndex = 1
    end

    local function applyControlsData(newData)
        local position = self.restorePosition
        resetListPosition()
        if position ~= nil then
            local group = newData[position.section]
            if group ~= nil and group[position.index] ~= nil then
                self.controlsList.selectedSectionIndex = position.section
                self.controlsList.selectedIndex = position.index
            end
        end
        dataSource.controlsData = newData
        self:reloadControlsList()
        if position ~= nil then
            local list = self.controlsList
            local maxOffset = list.contentSize - list.absSize[list.lengthAxis]
            list:scrollTo(math.max(math.min(position.offset, maxOffset), 0))
        end
    end

    if search == "" then
        if dataSource.controlsData ~= self.controlsOriginalData then
            applyControlsData(self.controlsOriginalData)
        end
        return true
    end

    local keyQuery = getKeyQuery(search)
    local filtered = {}
    for _, group in ipairs(self.controlsOriginalData) do
        local groupName, groupAcronym = getGroupSearchNames(group)
        local groupMatches = string.find(groupName, search, 1, true) ~= nil or (string.len(groupAcronym) >= 2 and groupAcronym == search)

        local matchedActions = {}
        for _, action in ipairs(group) do
            if groupMatches then
                table.insert(matchedActions, action)
            else
                local name = string.lower(tostring(action.displayName or ""))
                if string.find(name, search, 1, true) ~= nil then
                    table.insert(matchedActions, action)
                elseif actionMatchesKeys(action, search, keyQuery) then
                    table.insert(matchedActions, action)
                end
            end
        end
        if #matchedActions > 0 then
            matchedActions.name = group.name
            table.insert(filtered, matchedActions)
        end
    end

    applyControlsData(filtered)
    return true
end


function SettingsSearch:applyFilter()
    if g_inGameMenu == nil or g_inGameMenu.pageSettings == nil then
        return
    end

    local settingsFrame = g_inGameMenu.pageSettings
    if settingsFrame.subCategoryPages == nil then
        return
    end

    for _, page in ipairs(settingsFrame.subCategoryPages) do
        if not self:filterControlsPage(page) then
            self:filterPage(page)
        end
    end
end


local settingsSearchInstance = SettingsSearch.new()
g_settingsSearch = settingsSearchInstance
addModEventListener(settingsSearchInstance)
