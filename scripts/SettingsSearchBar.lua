SettingsSearchBar = {}
local SettingsSearchBar_mt = Class(SettingsSearchBar, FrameElement)
local baseDir = g_currentModDirectory


function SettingsSearchBar.new(subclass_mt)
    local self = FrameElement.new(nil, subclass_mt or SettingsSearchBar_mt)
    return self
end


function SettingsSearchBar.register()
    local bar = SettingsSearchBar.new()
    g_gui:loadGui(Utils.getFilename("gui/SettingsSearchBar.xml", baseDir), "SettingsSearchBar", bar)
    return bar
end


function SettingsSearchBar:setSearchText(text)
    if self.searchInput ~= nil then
        self.searchInput:setText(text or "")
    end
end


function SettingsSearchBar:onSearchTextChanged(element, text)
    if g_settingsSearch ~= nil then
        g_settingsSearch:onSearchTextChanged(text)
    end
end


function SettingsSearchBar:onSearchEnterPressed(element)
end


function SettingsSearchBar:onClickClear(element)
    if g_settingsSearch ~= nil then
        g_settingsSearch:clearSearch()
    end
end
