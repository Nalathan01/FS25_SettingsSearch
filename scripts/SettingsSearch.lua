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

    if self.searchBar == nil then
        local ok, err = pcall(function()
            self:createSearchBar(settingsFrame)
        end)
        if not ok then
            Logging.error("%s Suchleiste konnte nicht erstellt werden: %s", SettingsSearch.LOG_PREFIX, tostring(err))
        end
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
    self.searchBar = bar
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
        local ok, text = pcall(element.getText, element)
        if ok and text ~= nil and text ~= "" then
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
    local headerHasVisibleRow = {}

    local function walk(container)
        if container.elements == nil then
            return
        end
        for _, child in pairs(container.elements) do
            if child.name == "sectionHeader" then
                currentHeader = child
                if headerHasVisibleRow[child] == nil then
                    headerHasVisibleRow[child] = false
                end
            elseif isRowCandidate(child) then
                local matches = true
                if search ~= "" then
                    local parts = {}
                    collectRowText(child, parts)
                    matches = string.find(string.lower(table.concat(parts, " ")), search, 1, true) ~= nil
                end

                child:setVisible(matches)

                if matches and currentHeader ~= nil then
                    headerHasVisibleRow[currentHeader] = true
                end
                if child.parent ~= nil then
                    layoutsToInvalidate[child.parent] = true
                end
            else
                walk(child)
            end
        end
    end

    walk(page)

    for header, hasVisibleRow in pairs(headerHasVisibleRow) do
        header:setVisible(search == "" or hasVisibleRow)
    end

    for layout in pairs(layoutsToInvalidate) do
        if layout.invalidateLayout ~= nil then
            pcall(function() layout:invalidateLayout() end)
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
    end

    if page ~= self.controlsPage then
        return false
    end

    local dataSource = self.controlsList.dataSource
    local search = string.lower(self.searchText or "")

    if search == "" then
        if dataSource.controlsData ~= self.controlsOriginalData then
            dataSource.controlsData = self.controlsOriginalData
            self.controlsList:reloadData()
        end
        return true
    end

    local filtered = {}
    for _, group in ipairs(self.controlsOriginalData) do
        local matchedActions = {}
        for _, action in ipairs(group) do
            local name = string.lower(tostring(action.displayName or ""))
            if string.find(name, search, 1, true) ~= nil then
                table.insert(matchedActions, action)
            end
        end
        if #matchedActions > 0 then
            matchedActions.name = group.name
            table.insert(filtered, matchedActions)
        end
    end

    dataSource.controlsData = filtered
    self.controlsList:reloadData()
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

    local ok, err = pcall(function()
        for _, page in ipairs(settingsFrame.subCategoryPages) do
            if not self:filterControlsPage(page) then
                self:filterPage(page)
            end
        end
    end)
    if not ok then
        Logging.error("%s Filtern der Einstellungen fehlgeschlagen: %s", SettingsSearch.LOG_PREFIX, tostring(err))
    end
end


local settingsSearchInstance = SettingsSearch.new()
g_settingsSearch = settingsSearchInstance
addModEventListener(settingsSearchInstance)
