local _, Cell = ...
if not Cell.isMidnight then return end

local L = Cell.L
local F = Cell.funcs

-------------------------------------------------
-- 错误收集入口
-- 真正的收集在独立的附属插件 Cell_debug 里（单独存档 CellDebugDB，
-- 单独开关，不和 Cell 的设置混在一起）。这里只放一个入口：
-- 工具 > 错误收集 > 打开 Cell_debug。
-------------------------------------------------

local pane, statusText

local function GetDebugAddon()
    return _G.CellDebug
end

local function StatusString()
    local dbg = GetDebugAddon()
    if not dbg then
        return L["Cell_debug is not installed. Install the Cell_debug addon to collect error logs."]
    end
    if type(dbg.GetStatusText) == "function" then
        local ok, text = pcall(dbg.GetStatusText)
        if ok and type(text) == "string" and text ~= "" then
            return text
        end
    end
    return L["Cell_debug is running."]
end

local function UpdateStatus()
    if not statusText then return end
    statusText:SetText(StatusString() .. "\n\n" .. L["The error log lives in Cell_debug. Enable it to see the records."])
end

F.ShowErrorLog = function()
    local dbg = GetDebugAddon()
    if dbg and type(dbg.Open) == "function" then
        dbg:Open()
    else
        F.Print(L["Cell_debug is not installed. Install the Cell_debug addon to collect error logs."])
    end
end

F.ClearErrorLog = function()
    local dbg = GetDebugAddon()
    if dbg and type(dbg.Reset) == "function" then
        dbg:Reset()
        UpdateStatus()
    end
end

local function CreatePane()
    pane = Cell.CreateTitledPane(Cell.frames.utilitiesTab, L["Error Log"], 422, 180)
    pane:SetPoint("TOPLEFT", 5, -5)
    pane:SetPoint("BOTTOMRIGHT", -5, 5)

    statusText = pane:CreateFontString(nil, "OVERLAY", "CELL_FONT_WIDGET")
    statusText:SetJustifyH("LEFT")
    statusText:SetJustifyV("TOP")
    statusText:SetSpacing(3)
    statusText:SetWordWrap(true)
    statusText:SetPoint("TOPLEFT", 5, -25)
    statusText:SetPoint("TOPRIGHT", -5, -25)

    local openBtn = Cell.CreateButton(pane, L["Open Cell_debug"], "accent", {120, 20})
    openBtn:SetPoint("BOTTOMLEFT", 5, 5)
    openBtn:SetScript("OnClick", function()
        F.ShowErrorLog()
    end)

    local clearBtn = Cell.CreateButton(pane, L["Clear"], "accent", {80, 20})
    clearBtn:SetPoint("LEFT", openBtn, "RIGHT", 6, 0)
    clearBtn:SetScript("OnClick", function()
        F.ClearErrorLog()
    end)

    UpdateStatus()
end

local init
local function ShowUtilitySettings(which)
    if which == "errorCollector" then
        if not init then
            init = true
            CreatePane()
        end
        pane:Show()
        UpdateStatus()
    elseif init then
        pane:Hide()
    end
end
Cell.RegisterCallback("ShowUtilitySettings", "ErrorLogLink_ShowUtilitySettings", ShowUtilitySettings)

Cell.RegisterCallback("AddonLoaded", "ErrorLogLink_Init", function()
    UpdateStatus()
end)
