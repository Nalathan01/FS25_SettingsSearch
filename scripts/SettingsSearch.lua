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

    self.installed = true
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
        return originalReloadData(lst, ...)
    end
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
        self.controlsFilteredData = isFiltered and newData or nil
        dataSource.controlsData = newData
        self:reloadControlsList(1, 1, 0, 0)
    end

    if search == "" then
        if dataSource.controlsData ~= self.controlsOriginalData then
            applyControlsData(self.controlsOriginalData, false)
        else
            self.controlsFilteredData = nil
        end
        return true
    end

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
                end
            end
        end
        if #matchedActions > 0 then
            matchedActions.name = group.name
            table.insert(filtered, matchedActions)
        end
    end

    applyControlsData(filtered, true)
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
