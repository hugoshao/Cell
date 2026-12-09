local _, Cell = ...
local L = Cell.L
local F = Cell.funcs
local P = Cell.pixelPerfectFuncs

local aboutTab = Cell.CreateFrame("CellOptionsFrame_AboutTab", Cell.frames.optionsFrame, nil, nil, true)
Cell.frames.aboutTab = aboutTab
aboutTab:SetAllPoints(Cell.frames.optionsFrame)
aboutTab:Hide()

local authorText, specialThanksText, infinityFixText
local translatorsTextCN, translatorsTextKR, translatorsTextPT, translatorsTextDE, translatorsTextRU, translatorsTextFR, translatorsTextES, translatorsTextIT
local UpdateFont

-------------------------------------------------
-- description
-------------------------------------------------
local descriptionPane
local function CreateDescriptionPane()
    descriptionPane = Cell.CreateTitledPane(aboutTab, "Cell", 422, 120)
    descriptionPane:SetPoint("TOPLEFT", aboutTab, "TOPLEFT", 5, -5)

    local changelogsBtn = Cell.CreateButton(descriptionPane, L["Changelogs"], "accent", {100, 17})
    changelogsBtn:SetPoint("TOPRIGHT")
    changelogsBtn:SetScript("OnClick", function()
        F.CheckWhatsNew(true)
    end)

    local snippetsBtn = Cell.CreateButton(descriptionPane, L["Code Snippets"], "accent", {120, 17})
    snippetsBtn:SetPoint("TOPRIGHT", changelogsBtn, "TOPLEFT", 1, 0)
    snippetsBtn:SetScript("OnClick", function()
        F.ShowCodeSnippets()
    end)

    local descText = descriptionPane:CreateFontString(nil, "OVERLAY", "CELL_FONT_WIDGET")
    descText:SetPoint("TOPLEFT", 5, -27)
    descText:SetPoint("RIGHT", -10, 0)
    descText:SetJustifyH("LEFT")
    descText:SetSpacing(5)
    descText:SetText(L["ABOUT"])
end


-------------------------------------------------
-- author
-------------------------------------------------
local function CreateAuthorPane()
    local authorPane = Cell.CreateTitledPane(aboutTab, L["Author"], 205, 50)
    authorPane:SetPoint("TOPLEFT", aboutTab, "TOPLEFT", 5, -185)

    authorText = authorPane:CreateFontString(nil, "OVERLAY")
    authorText:SetPoint("TOPLEFT", 5, -27)
    authorText.font = "Interface\\AddOns\\Cell\\Media\\Fonts\\font.ttf"
    authorText.size = 12
    UpdateFont(authorText)

    authorText:SetText("篠崎-影之哀伤 (CN)")
end

-------------------------------------------------
-- slash
-------------------------------------------------
local function CreateSlashPane()
    local slashPane = Cell.CreateTitledPane(aboutTab, L["Slash Commands"], 205, 50)
    slashPane:SetPoint("TOPLEFT", aboutTab, "TOPLEFT", 222, -185)

    local commandText = slashPane:CreateFontString(nil, "OVERLAY", "CELL_FONT_WIDGET")
    commandText:SetPoint("TOPLEFT", 5, -27)
    commandText:SetText("/cell")
end

-------------------------------------------------
-- translators
-------------------------------------------------
local function CreateTranslatorsPane()
    local translatorsPane = Cell.CreateTitledPane(aboutTab, L["Translators"], 422, 120)
    translatorsPane:SetPoint("TOPLEFT", aboutTab, "TOPLEFT", 5, -240)

    -- zhTW
    translatorsTextCN = translatorsPane:CreateFontString(nil, "OVERLAY")
    translatorsTextCN.font = UNIT_NAME_FONT_CHINESE
    translatorsTextCN.size = 13
    UpdateFont(translatorsTextCN)

    translatorsTextCN:SetPoint("TOPLEFT", 5, -27)
    translatorsTextCN:SetSpacing(5)
    translatorsTextCN:SetJustifyH("LEFT")
    translatorsTextCN:SetText("|cff999999zhTW:|r RainbowUI, BNS333, Mili")

    -- koKR
    translatorsTextKR = translatorsPane:CreateFontString(nil, "OVERLAY")
    translatorsTextKR.font = UNIT_NAME_FONT_KOREAN
    translatorsTextKR.size = 12
    UpdateFont(translatorsTextKR)

    translatorsTextKR:SetPoint("TOPLEFT", translatorsTextCN, 215, 0)
    translatorsTextKR:SetSpacing(5)
    translatorsTextKR:SetJustifyH("LEFT")
    translatorsTextKR:SetText("|cff999999koKR:|r 007bb, netaras")

    -- ptBR
    translatorsTextPT = translatorsPane:CreateFontString(nil, "OVERLAY")
    translatorsTextPT.font = UNIT_NAME_FONT_ROMAN
    translatorsTextPT.size = 12
    UpdateFont(translatorsTextPT)

    translatorsTextPT:SetPoint("TOPLEFT", translatorsTextCN, "BOTTOMLEFT", 0, -6)
    translatorsTextPT:SetSpacing(5)
    translatorsTextPT:SetJustifyH("LEFT")
    translatorsTextPT:SetText("|cff999999ptBR:|r cathtail")

    -- deDE
    translatorsTextDE = translatorsPane:CreateFontString(nil, "OVERLAY")
    translatorsTextDE.font = UNIT_NAME_FONT_ROMAN
    translatorsTextDE.size = 12
    UpdateFont(translatorsTextDE)

    translatorsTextDE:SetPoint("TOPLEFT", translatorsTextPT, 215, 0)
    translatorsTextDE:SetSpacing(5)
    translatorsTextDE:SetJustifyH("LEFT")
    translatorsTextDE:SetText("|cff999999deDE:|r CheersItsJulian")

    -- ruRU
    translatorsTextRU = translatorsPane:CreateFontString(nil, "OVERLAY")
    translatorsTextRU.font = UNIT_NAME_FONT_ROMAN
    translatorsTextRU.size = 12
    UpdateFont(translatorsTextRU)

    translatorsTextRU:SetPoint("TOPLEFT", translatorsTextPT, "BOTTOMLEFT", 0, -6)
    translatorsTextRU:SetSpacing(5)
    translatorsTextRU:SetJustifyH("LEFT")
    translatorsTextRU:SetText("|cff999999ruRU:|r KnewOne, Lucenn, MORROSION")

    -- frFR
    translatorsTextFR = translatorsPane:CreateFontString(nil, "OVERLAY")
    translatorsTextFR.font = UNIT_NAME_FONT_ROMAN
    translatorsTextFR.size = 12
    UpdateFont(translatorsTextFR)

    translatorsTextFR:SetPoint("TOPLEFT", translatorsTextRU, "BOTTOMLEFT", 0, -6)
    translatorsTextFR:SetSpacing(5)
    translatorsTextFR:SetJustifyH("LEFT")
    translatorsTextFR:SetText("|cff999999frFR:|r epino46, elated_kalam86")

    -- itIT
    translatorsTextIT = translatorsPane:CreateFontString(nil, "OVERLAY")
    translatorsTextIT.font = UNIT_NAME_FONT_ROMAN
    translatorsTextIT.size = 12
    UpdateFont(translatorsTextIT)

    translatorsTextIT:SetPoint("TOPLEFT", translatorsTextFR, 215, 0)
    translatorsTextIT:SetSpacing(5)
    translatorsTextIT:SetJustifyH("LEFT")
    translatorsTextIT:SetText("|cff999999itIT:|r CeleDev")

    -- esES / esMX
    translatorsTextES = translatorsPane:CreateFontString(nil, "OVERLAY")
    translatorsTextES.font = UNIT_NAME_FONT_ROMAN
    translatorsTextES.size = 12
    UpdateFont(translatorsTextES)

    translatorsTextES:SetPoint("TOPLEFT", translatorsTextFR, "BOTTOMLEFT", 0, -6)
    translatorsTextES:SetSpacing(5)
    translatorsTextES:SetJustifyH("LEFT")
    translatorsTextES:SetText("|cff999999esES:|r Zurent, maylisdalan, F3R_Lv72    |cff999999esMX:|r maylisdalan")
end

-------------------------------------------------
-- 无限服修复
-------------------------------------------------
local infinityFixText
local function CreateInfinityFixPane()
    local infinityFixPane = Cell.CreateTitledPane(aboutTab, L["Infinity Realm Fixes"], 422, 68)
    infinityFixPane:SetPoint("TOPLEFT", aboutTab, "TOPLEFT", 5, -368)

    infinityFixText = infinityFixPane:CreateFontString(nil, "OVERLAY")
    infinityFixText.font = UNIT_NAME_FONT_CHINESE
    infinityFixText.size = 13
    UpdateFont(infinityFixText)

    infinityFixText:SetPoint("TOPLEFT", 5, -27)
    infinityFixText:SetPoint("RIGHT", -5, 0)
    infinityFixText:SetSpacing(5)
    infinityFixText:SetJustifyH("LEFT")
    infinityFixText:SetText(
        "|cfffb6f92zlyon 伽罗|r\n"..
        "无限服的问题请通过右下方三个按钮反馈，尽量修复。"
    )
end

-------------------------------------------------
-- special thanks
-------------------------------------------------
local function CreateSpecialThanksPane()
    local specialThanksPane = Cell.CreateTitledPane(aboutTab, L["Special Thanks"], 422, 120)
    specialThanksPane:SetPoint("TOPLEFT", aboutTab, "TOPLEFT", 5, -444)

    specialThanksText = specialThanksPane:CreateFontString(nil, "OVERLAY")
    specialThanksText.font = UNIT_NAME_FONT_CHINESE
    specialThanksText.size = 13
    UpdateFont(specialThanksText)

    specialThanksText:SetPoint("TOPLEFT", 5, -27)
    specialThanksText:SetPoint("RIGHT", -5, 0)
    specialThanksText:SetSpacing(5)
    specialThanksText:SetJustifyH("LEFT")
    specialThanksText:SetText(
        "|cfffb6f92露露缇娅, Reat TV, 钛锬, Floofe, warbaby, zlyon 伽罗|r\n"..
        "|cffff0000Wago:|r Ora\n"..
        "|cffff3333YouTube:|r AutomaticJak, JFunkGaming, yumytv\n"..
        "|cff5662f6Discord:|r |cff7fff00clankz.|r, |cff7fff00DreadMesh|r, |cff7fff00Missgunst|r, |cff00ffffVollmerino|r, aba, BinarySunshine, Bruds, Gharr, honeyhoney, leaKsi, Serghei, swirl, Xepheris"
    )
end

-------------------------------------------------
-- links
-------------------------------------------------
local links = {}
local function CreateLink(parent, id, icon, onEnter)
    local f = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    P.Size(f, 34, 34)
    f:SetBackdrop({bgFile = Cell.vars.whiteTexture})
    f:SetBackdropColor(0, 0, 0, 1)

    links[id] = f

    f.icon = f:CreateTexture(nil, "ARTWORK")
    P.Point(f.icon, "TOPLEFT", 1, -1)
    P.Point(f.icon, "BOTTOMRIGHT", -1, 1)
    f.icon:SetTexture(icon)

    f:SetScript("OnEnter", function()
        f:SetBackdropColor(Cell.GetAccentColorRGB())
        for  _id, _f in pairs(links) do
            if _id ~= id then
                _f:SetBackdropColor(0, 0, 0, 1)
            end
        end
        if onEnter then onEnter() end
    end)

    f:SetScript("OnHide", function()
        f:SetBackdropColor(0, 0, 0, 1)
    end)

    return f
end

local function CreateLinksPane()
    local linksPane = Cell.CreateTitledPane(aboutTab, L["Links"], 422, 100)
    linksPane:SetPoint("TOPLEFT", aboutTab, "TOPLEFT", 5, -572)

    local current

    local linksEB = Cell.CreateEditBox(linksPane, 412, 20)
    linksEB:SetPoint("TOPLEFT", 5, -27)
    linksEB:SetText("https://github.com/zlyon/Cell")
    linksEB:SetScript("OnTextChanged", function(self, userChanged)
        if userChanged then
            linksEB:SetText(current)
            linksEB:HighlightText()
        end
        linksEB:SetCursorPosition(0)
    end)
    linksEB:SetScript("OnMouseUp", function(self)
        linksEB:HighlightText()
    end)

    --! github
    local github = CreateLink(linksPane, "github", "Interface\\AddOns\\Cell\\Media\\Links\\github.tga", function()
        current = "https://github.com/zlyon/Cell"
        linksEB:SetText(current)
        linksEB:ClearFocus()
    end)
    github:SetPoint("TOPLEFT", linksEB, "BOTTOMLEFT", 0, -7)

    linksEB:SetScript("OnShow", function()
        github:GetScript("OnEnter")()
    end)

    --! curseforge
    local curseforge = CreateLink(linksPane, "curseforge", "Interface\\AddOns\\Cell\\Media\\Links\\curseforge.tga", function()
        current = "https://www.curseforge.com/wow/addons/cell"
        linksEB:SetText(current)
        linksEB:ClearFocus()
    end)
    curseforge:SetPoint("TOPLEFT", github, "TOPRIGHT", 7, 0)

    --! wago
    local wago = CreateLink(linksPane, "wago", "Interface\\AddOns\\Cell\\Media\\Links\\wago.tga", function()
        current = "https://addons.wago.io/addons/cell"
        linksEB:SetText(current)
        linksEB:ClearFocus()
    end)
    wago:SetPoint("TOPLEFT", curseforge, "TOPRIGHT", 7, 0)

    --! discord
    local discord = CreateLink(linksPane, "discord", "Interface\\AddOns\\Cell\\Media\\Links\\discord.tga", function()
        current = "https://discord.gg/9PSe3fKQGJ"
        linksEB:SetText(current)
        linksEB:ClearFocus()
    end)
    discord:SetPoint("TOPLEFT", wago, "TOPRIGHT", 7, 0)

    --! kook
    local kook = CreateLink(linksPane, "kook", "Interface\\AddOns\\Cell\\Media\\Links\\kook.tga", function()
        current = "https://kook.top/q4T7yp"
        linksEB:SetText(current)
        linksEB:ClearFocus()
    end)
    kook:SetPoint("TOPLEFT", discord, "TOPRIGHT", 7, 0)

    --! 网易DD
    local dd = CreateLink(linksPane, "dd", "Interface\\AddOns\\Cell\\Media\\Links\\dd.png", function()
        current = "https://dd.163.com/i/8PRkYzhnAE"
        linksEB:SetText(current)
        linksEB:ClearFocus()
    end)
    local wclbox = CreateLink(linksPane, "wclbox", "Interface\\AddOns\\Cell\\Media\\Links\\wclbox.png", function()
        current = "https://www.wclbox.com/share/AMy47t4htw5"
        linksEB:SetText(current)
        linksEB:ClearFocus()
    end)

    --! 联系作者
    local wowBtn = CreateLink(linksPane, "wow", "Interface\\AddOns\\Cell\\Media\\Links\\wow.png", function()
        current = "/who 圣教军 伽罗"
        linksEB:SetText(current)
        linksEB:ClearFocus()
    end)

    --! 网易DD / 新手盒子 / 联系作者 —— right-aligned, away from the international links
    wowBtn:SetPoint("TOPRIGHT", linksEB, "BOTTOMRIGHT", 0, -7)
    wclbox:SetPoint("TOPRIGHT", wowBtn, "TOPLEFT", -7, 0)
    dd:SetPoint("TOPRIGHT", wclbox, "TOPLEFT", -7, 0)

end

-------------------------------------------------
-- import & export
-------------------------------------------------
local resetConfirmFrame

local function CreateResetConfirmFrame(iePane)
    resetConfirmFrame = CreateFrame("Frame", nil, aboutTab, "BackdropTemplate")
    resetConfirmFrame:SetSize(422, 96)
    Cell.StylizeFrame(resetConfirmFrame, {0.1, 0.1, 0.1, 0.95}, Cell.GetAccentColorTable())
    resetConfirmFrame:EnableMouse(true)
    resetConfirmFrame:SetFrameLevel(aboutTab:GetFrameLevel() + 300)
    resetConfirmFrame:SetPoint("TOPLEFT", iePane, "BOTTOMLEFT", 0, -6)
    resetConfirmFrame:Hide()

    local text1 = resetConfirmFrame:CreateFontString(nil, "OVERLAY", "CELL_FONT_WIDGET_TITLE")
    text1:SetPoint("TOPLEFT", 10, -8)
    text1:SetPoint("TOPRIGHT", -10, -8)
    text1:SetJustifyH("LEFT")
    text1:SetSpacing(4)
    text1:SetText("|cFFFF7070" .. (L["Reset all settings to default?"] or "Reset all settings to default?"))

    local text2 = resetConfirmFrame:CreateFontString(nil, "OVERLAY", "CELL_FONT_WIDGET_SMALL")
    text2:SetPoint("TOPLEFT", text1, "BOTTOMLEFT", 0, -4)
    text2:SetPoint("RIGHT", -10, 0)
    text2:SetJustifyH("LEFT")
    text2:SetSpacing(3)
    text2:SetText("|cFFB7B7B7" .. (L["Layouts, indicator positions, appearance and auto switch will be restored to defaults. Click-casting, blacklists and backups are kept. A backup is created automatically first."]
        or "Layouts, indicator positions, appearance and auto switch will be restored to defaults. Click-casting, blacklists and backups are kept. A backup is created automatically first."))

    local cancelBtn = Cell.CreateButton(resetConfirmFrame, L["Cancel"], "accent-hover", {60, 18})
    cancelBtn:SetPoint("BOTTOMRIGHT", -8, 8)
    cancelBtn:SetScript("OnClick", function() resetConfirmFrame:Hide() end)

    local okBtn = Cell.CreateButton(resetConfirmFrame, L["Reset"], "red", {60, 18})
    okBtn:SetPoint("BOTTOMRIGHT", cancelBtn, "BOTTOMLEFT", -4, 0)
    okBtn:SetScript("OnClick", function()
        resetConfirmFrame:Hide()
        if not F.ResetProfile then return end
        local ok, structural = F.ResetProfile()
        if not ok then return end
        -- 没清干净就别自动重载：留在原地，玩家能直接看到还剩几项、去跑 /cell diag。
        if type(structural) == "number" and structural > 0 then return end
        -- 玩家自己点的按钮、确认过弹窗，这里 reload 是经过同意的；留 1.5 秒让上面那行
        -- 结果读得完。万一被服务端拦下（战斗中），退化成聊天提示。
        local reloaded = pcall(function()
            if InCombatLockdown() then
                F.Print("|cffff6b6bCell|r " .. (L["Settings reset. Please type /reload to apply."] or "Settings reset. Please type /reload to apply."))
            else
                C_Timer.After(1.5, ReloadUI)
            end
        end)
        if not reloaded then
            F.Print("|cffff6b6bCell|r " .. (L["Settings reset. Please type /reload to apply."] or "Settings reset. Please type /reload to apply."))
        end
    end)
end

local function CreateImportExportPane()
    -- placed near the top so profile import is easy to find (was too far down / easy to miss)
    local iePane = Cell.CreateTitledPane(aboutTab, L["Import & Export All Settings"], 422, 50)
    iePane:SetPoint("TOPLEFT", aboutTab, "TOPLEFT", 5, -130)

    -- 四个按钮挤在一行：134*3 会把 422 撑满，加「重置」必须缩到 100
    local btnWidth = 100

    local importBtn = Cell.CreateButton(iePane, L["Import"], "accent-hover", {btnWidth, 20})
    importBtn:SetPoint("TOPLEFT", 5, -27)
    importBtn:SetScript("OnClick", F.ShowImportFrame)
    importBtn:SetTexture("Interface\\AddOns\\Cell\\Media\\Icons\\import", {16, 16}, {"LEFT", 2, 0})

    local exportBtn = Cell.CreateButton(iePane, L["Export"], "accent-hover", {btnWidth, 20})
    exportBtn:SetPoint("TOPLEFT", importBtn, "TOPRIGHT", 5, 0)
    exportBtn:SetScript("OnClick", F.ShowExportFrame)
    exportBtn:SetTexture("Interface\\AddOns\\Cell\\Media\\Icons\\export", {16, 16}, {"LEFT", 2, 0})

    local backupBtn = Cell.CreateButton(iePane, L["Backups"], "accent-hover", {btnWidth, 20})
    backupBtn:SetPoint("TOPLEFT", exportBtn, "TOPRIGHT", 5, 0)
    backupBtn:SetScript("OnClick", F.ShowBackupFrame)
    backupBtn:SetTexture("Interface\\AddOns\\Cell\\Media\\Icons\\backup", {16, 16}, {"LEFT", 2, 0})

    --! 重置：强制把布局 / 指示器 / 外观 / 自动切换写回默认值。
    --! 给"加载期自愈修不了"的死档一个玩家自己能走的出口（以前只能删 SavedVariables）。
    local resetBtn = Cell.CreateButton(iePane, L["Reset"], "accent-hover", {btnWidth, 20})
    resetBtn:SetPoint("TOPLEFT", backupBtn, "TOPRIGHT", 5, 0)
    resetBtn:SetScript("OnClick", function()
        if not resetConfirmFrame then CreateResetConfirmFrame(iePane) end
        resetConfirmFrame:Show()
    end)
    resetBtn:SetTexture("Interface\\AddOns\\Cell\\Media\\Icons\\reset", {16, 16}, {"LEFT", 2, 0})
end

-------------------------------------------------
-- functions
-------------------------------------------------
local builtPanes = {}

--! 每块面板单独 pcall，建成功才记下来：以前是 init = true 写在建面板之前，
--! 任一 builder 抛错（老存档缺键、控件重名）就永远不再重建，整页空白且不报错。
local function EnsurePane(name, builder)
    if builtPanes[name] then return true end
    local ok, err = pcall(builder)
    if ok then
        builtPanes[name] = true
        return true
    end
    F.Debug("|cffff7777About pane failed:|r", name, err)
    return false
end

local function ShowTab(tab)
    if tab == "about" then
        EnsurePane("description", CreateDescriptionPane)
        EnsurePane("author", CreateAuthorPane)
        EnsurePane("slash", CreateSlashPane)
        EnsurePane("infinityFix", CreateInfinityFixPane)
        EnsurePane("specialThanks", CreateSpecialThanksPane)
        EnsurePane("translators", CreateTranslatorsPane)
        EnsurePane("links", CreateLinksPane)
        EnsurePane("importExport", CreateImportExportPane)
        aboutTab:Show()
        if descriptionPane then descriptionPane:SetTitle("Cell "..(Cell.version or "?")) end
    else
        aboutTab:Hide()
    end
end
Cell.RegisterCallback("ShowOptionsTab", "AboutTab_ShowTab", ShowTab)

UpdateFont = function(fs)
    if not fs then return end

    fs:SetFont(fs.font, fs.size + CellDB["appearance"]["optionsFontSizeOffset"], "")
    fs:SetTextColor(1, 1, 1, 1)
    fs:SetShadowColor(0, 0, 0)
    fs:SetShadowOffset(1, -1)
end

function Cell.UpdateAboutFont()
    UpdateFont(authorText)
    UpdateFont(translatorsTextCN)
    UpdateFont(translatorsTextKR)
    UpdateFont(translatorsTextPT)
    UpdateFont(translatorsTextDE)
    UpdateFont(translatorsTextRU)
    UpdateFont(translatorsTextFR)
    UpdateFont(translatorsTextES)
    UpdateFont(infinityFixText)
    UpdateFont(specialThanksText)
end