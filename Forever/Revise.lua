local addonName, Cell = ...
local L = Cell.L
local F = Cell.funcs
local I = Cell.iFuncs
local U = Cell.uFuncs

local function GetRevisionNumber(db)
    return db and db["revise"] and tonumber(string.match(db["revise"], "%d+")) or 0
end

local function GetCompatibilityDB()
    if type(CellDB["compatibility"]) ~= "table" then
        CellDB["compatibility"] = {}
    end
    return CellDB["compatibility"]
end

local function GetIndicatorDisplayName(indicator)
    if not indicator then return UNKNOWNOBJECT end

    if indicator["type"] == "built-in" and indicator["name"] and L[indicator["name"]] then
        return L[indicator["name"]]
    end

    return indicator["name"] or indicator["indicatorName"] or UNKNOWNOBJECT
end

local function GetDefaultIndicatorDisplayName(indicatorName)
    local index = Cell.defaults.indicatorIndices and Cell.defaults.indicatorIndices[indicatorName]
    local indicator = index and Cell.defaults.layout and Cell.defaults.layout.indicators and Cell.defaults.layout.indicators[index]
    if indicator and indicator["name"] and L[indicator["name"]] then
        return L[indicator["name"]]
    end
    return indicator and indicator["name"] or indicatorName
end

local function SortStrings(a, b)
    return tostring(a) < tostring(b)
end

local function SortNumbers(a, b)
    return tonumber(a) < tonumber(b)
end

local function GetInvalidAuraSpellIds(indicator)
    local invalid = {}
    if type(indicator) ~= "table" or type(indicator["auras"]) ~= "table" then
        return invalid
    end

    for _, aura in ipairs(indicator["auras"]) do
        local spellId
        if type(aura) == "number" then
            spellId = aura
        elseif type(aura) == "table" then
            spellId = aura[1]
        end

        if spellId and not F.GetSpellInfo(spellId) then
            tinsert(invalid, tostring(spellId))
        end
    end

    return invalid
end

local function BuildCompatibilityReportData()
    local report = {
        dbRevision = GetRevisionNumber(CellDB),
        charaDbRevision = GetRevisionNumber(CellCharacterDB),
        globalResetRecommended = false,
        characterResetRecommended = false,
        layouts = {},
        layoutOrder = {},
        indicatorIssueCount = 0,
        layoutIssueCount = 0,
        structuralIssueCount = 0,
        issueCount = 0,
        hasWarnings = false,
        text = "",
    }

    report.globalResetRecommended = CellDB["revise"] and report.dbRevision < Cell.MIN_VERSION
    report.characterResetRecommended = CellCharacterDB and CellCharacterDB["revise"] and report.charaDbRevision < Cell.MIN_VERSION

    if type(CellDB["layouts"]) == "table" then
        for layoutName in pairs(CellDB["layouts"]) do
            tinsert(report.layoutOrder, layoutName)
        end
        table.sort(report.layoutOrder, SortStrings)

        for _, layoutName in ipairs(report.layoutOrder) do
            local layout = CellDB["layouts"][layoutName]
            local layoutReport = {
                name = layoutName,
                issueCount = 0,
                --! 结构性问题 = 布局里的内置指示器本身对不上（缺失 / 不认识 / 重复）。
                --! 这一类修不好就是坏的，值得在标签上挂叹号；而"某个自定义指示器填了已
                --! 删除的法术 ID"属于用户自己的内容，只写进 关于>兼容性 的正文，不挂叹号
                --! （否则一个死法术 ID 就能让叹号永远消不掉，玩家只会以为插件坏了）。
                structuralCount = 0,
                lines = {},
                indicatorIssuesByIndex = {},
            }

            local builtInCounts = {}
            local builtInIndices = {}

            if type(layout) == "table" and type(layout["indicators"]) == "table" then
                for index, indicator in ipairs(layout["indicators"]) do
                    local indicatorIssue = {
                        name = GetIndicatorDisplayName(indicator),
                        lines = {},
                    }

                    if type(indicator) ~= "table" then
                        -- 条目本身不是 table（老存档里可能是 true / 字符串）：算结构性问题，
                        -- 这种条目列表画不出来
                        tinsert(indicatorIssue.lines, "Entry is not a table")
                        layoutReport.structuralCount = layoutReport.structuralCount + 1
                    elseif indicator["type"] == "built-in" then
                        local indicatorName = indicator["indicatorName"] or indicator["name"] or ("built-in-" .. index)
                        builtInCounts[indicatorName] = (builtInCounts[indicatorName] or 0) + 1
                        builtInIndices[indicatorName] = builtInIndices[indicatorName] or {}
                        tinsert(builtInIndices[indicatorName], index)

                        if not Cell.defaults.indicatorIndices[indicatorName] then
                            tinsert(indicatorIssue.lines, ("Unsupported built-in indicator: %s"):format(indicatorName))
                            layoutReport.structuralCount = layoutReport.structuralCount + 1
                        end
                    else
                        local invalidSpellIds = GetInvalidAuraSpellIds(indicator)
                        if #invalidSpellIds > 0 then
                            tinsert(indicatorIssue.lines, ("Invalid spell IDs: %s"):format(table.concat(invalidSpellIds, ", ")))
                        end
                    end

                    if #indicatorIssue.lines > 0 then
                        layoutReport.indicatorIssuesByIndex[index] = indicatorIssue
                        layoutReport.issueCount = layoutReport.issueCount + #indicatorIssue.lines
                    end
                end
            end

            for indicatorName, indices in pairs(builtInIndices) do
                if #indices > 1 then
                    for _, index in ipairs(indices) do
                        local indicatorIssue = layoutReport.indicatorIssuesByIndex[index]
                        if not indicatorIssue then
                            indicatorIssue = {
                                name = GetIndicatorDisplayName(layout["indicators"][index]),
                                lines = {},
                            }
                            layoutReport.indicatorIssuesByIndex[index] = indicatorIssue
                        end
                        tinsert(indicatorIssue.lines, ("Duplicate built-in indicator: %s"):format(GetDefaultIndicatorDisplayName(indicatorName)))
                        layoutReport.issueCount = layoutReport.issueCount + 1
                        layoutReport.structuralCount = layoutReport.structuralCount + 1
                    end
                end
            end

            local missingBuiltIns = {}
            for indicatorName in pairs(Cell.defaults.indicatorIndices or {}) do
                if not builtInCounts[indicatorName] then
                    tinsert(missingBuiltIns, GetDefaultIndicatorDisplayName(indicatorName))
                end
            end

            if #missingBuiltIns > 0 then
                table.sort(missingBuiltIns, SortStrings)
                tinsert(layoutReport.lines, ("Missing built-in indicators: %s"):format(table.concat(missingBuiltIns, ", ")))
                layoutReport.issueCount = layoutReport.issueCount + 1
                layoutReport.structuralCount = layoutReport.structuralCount + 1
            end

            if layoutReport.issueCount > 0 then
                report.layouts[layoutName] = layoutReport
                report.issueCount = report.issueCount + layoutReport.issueCount
                report.structuralIssueCount = report.structuralIssueCount + layoutReport.structuralCount
                report.layoutIssueCount = report.layoutIssueCount + 1
                for _ in pairs(layoutReport.indicatorIssuesByIndex) do
                    report.indicatorIssueCount = report.indicatorIssueCount + 1
                end
            end
        end
    end

    --! 叹号只代表"插件自己修不好的数据问题"（结构性）。
    --! 老版本号属于建议：用户点过"否"（不想重置存档）之后，以前这个叹号会永远亮着，
    --! 而数据早被 RepairProfile 补齐了 —— 玩家只会以为插件坏了。版本号提示仍然写在
    --! 关于>兼容性 的正文里，一条都没少（9.9.16）。
    report.hasWarnings = report.structuralIssueCount > 0

    local lines = {}
    if report.globalResetRecommended then
        tinsert(lines, ("Global profile revision r%d is older than the supported minimum r%d."):format(report.dbRevision, Cell.MIN_VERSION))
    end
    if report.characterResetRecommended then
        tinsert(lines, ("Character profile revision r%d is older than the supported minimum r%d. Review Click-Castings and Layout Auto Switch carefully."):format(report.charaDbRevision, Cell.MIN_VERSION))
    end

    for _, layoutName in ipairs(report.layoutOrder) do
        local layoutReport = report.layouts[layoutName]
        if layoutReport then
            tinsert(lines, "")
            tinsert(lines, ("[%s]"):format(layoutName == "default" and _G.DEFAULT or layoutName))

            for _, line in ipairs(layoutReport.lines) do
                tinsert(lines, "- " .. line)
            end

            local indicatorIndices = {}
            for index in pairs(layoutReport.indicatorIssuesByIndex) do
                tinsert(indicatorIndices, index)
            end
            table.sort(indicatorIndices, SortNumbers)

            for _, index in ipairs(indicatorIndices) do
                local indicatorIssue = layoutReport.indicatorIssuesByIndex[index]
                tinsert(lines, ("- %s: %s"):format(indicatorIssue.name or ("Indicator " .. index), table.concat(indicatorIssue.lines, "; ")))
            end
        end
    end

    if #lines == 0 then
        tinsert(lines, "No compatibility issues detected.")
    end

    report.text = table.concat(lines, "\n")
    return report
end

function F.GetCompatibilityReport()
    return BuildCompatibilityReportData()
end

function F.GetCompatibilityLayoutIssues(layoutName)
    local report = BuildCompatibilityReportData()
    return report.layouts[layoutName], report
end

function F.HasCompatibilityWarnings()
    return BuildCompatibilityReportData().hasWarnings
end

local function DismissCompatibilityReset(kind)
    GetCompatibilityDB()[kind] = true

    if F.AddAddonNotification then
        F.AddAddonNotification("warning", "Compatibility warning saved", "Cell will stop asking for a reset for this profile. Type /cell diag to review what still needs attention.")
    end

    Cell.Fire("UpdateCompatibilityReport")
end

function F.Revise()
    local dbRevision = GetRevisionNumber(CellDB)
    F.Debug("DBRevision:", dbRevision)

    local charaDbRevision
    if CellCharacterDB then
        charaDbRevision = GetRevisionNumber(CellCharacterDB)
        F.Debug("CharaDBRevision:", charaDbRevision)
    end

    --! 旧版这里会弹「从过旧的版本更新，需要重置 Cell」，玩家点「是」执行
    --! CellDB = nil / CellCharacterDB = nil（整档清空）。从 URF / CellForever 接过来的
    --! 老存档（revise 形如 "vB0.2"，GetRevisionNumber 取首个数字得 0）必然命中这条，
    --! 等于逼老用户清档 —— Healers 等自建指示器随之消失，玩家只能手动重建。
    --! 现在改为只记录状态，不再阻断：让下面的迁移链按 dbRevision 守卫逐级跑完，
    --! 跑完由 F.RepairProfile / F.RepairLayouts 补全缺失字段与布局。
    local legacyGlobalRevise = CellDB["revise"] ~= nil and dbRevision < Cell.MIN_VERSION
    local legacyCharacterRevise = CellCharacterDB ~= nil
        and CellCharacterDB["revise"] ~= nil
        and charaDbRevision < Cell.MIN_VERSION
    if legacyGlobalRevise or legacyCharacterRevise then
        local compat = GetCompatibilityDB()
        compat.legacyRevision = tostring(CellDB["revise"] or "")
        compat.legacyMigrated = true
        F.Debug("legacy profile migrated silently:", compat.legacyRevision)
    end

    --[=[
    -- r4-alpha add "castByMe"
    if not(CellDB["revise"]) or CellDB["revise"] < "r4-alpha" then
        for _, layout in pairs(CellDB["layouts"]) do
            for _, indicator in pairs(layout["indicators"]) do
                if indicator["auraType"] == "buff" then
                    if indicator["castByMe"] == nil then
                        indicator["castByMe"] = true
                    end
                elseif indicator["indicatorName"] == "dispels" then
                    if indicator["checkbutton"] then
                        indicator["dispellableByMe"] = indicator["checkbutton"][2]
                        indicator["checkbutton"] = nil
                    end
                end
            end
        end
    end

    -- r6-alpha
    if not(CellDB["revise"]) or CellDB["revise"] < "r6-alpha" then
        -- add "textWidth"
        for _, layout in pairs(CellDB["layouts"]) do
            if not layout["textWidth"] then
                layout["textWidth"] = 0.75
            end
        end
        -- remove old raid tools related
        if CellDB["showRaidSetup"] then CellDB["showRaidSetup"] = nil end
        if CellDB["pullTimer"] then CellDB["pullTimer"] = nil end
    end

    -- r13-release: fix all
    if not(CellDB["revise"]) or dbRevision < 13 then
        -- r8-beta: add "centralDebuff"
        for _, layout in pairs(CellDB["layouts"]) do
            if not layout["indicators"][8] or layout["indicators"][8]["indicatorName"] ~= "centralDebuff" then
                tinsert(layout["indicators"], 8, {
                    ["name"] = "Central Debuff",
                    ["indicatorName"] = "centralDebuff",
                    ["type"] = "built-in",
                    ["enabled"] = true,
                    ["position"] = {"CENTER", "CENTER", 0, 3},
                    ["size"] = {20, 20},
                    ["font"] = {"Cell ".._G.DEFAULT, 11, "Outline", 2},
                })
            end
        end

        -- r9-beta: fix raidtool db
        if type(CellDB["raidTools"]["showBattleRes"]) ~= "boolean" then CellDB["raidTools"]["showBattleRes"] = true end
        if not CellDB["raidTools"]["buttonsPosition"] then CellDB["raidTools"]["buttonsPosition"] = {"TOPRIGHT", "CENTER", 0, 0} end
        if not CellDB["raidTools"]["marksPosition"] then CellDB["raidTools"]["marksPosition"] = {"BOTTOMRIGHT", "CENTER", 0, 0} end

        -- r11-release: add horizontal layout
        for _, layout in pairs(CellDB["layouts"]) do
            if type(layout["orientation"]) ~= "string" then
                layout["orientation"] = "vertical"
            end
        end

        -- r13 release: CellDB["appearance"]
        if CellDB["texture"] then CellDB["appearance"]["texture"] = CellDB["texture"] end
        if CellDB["scale"] then CellDB["appearance"]["scale"] = CellDB["scale"] end
        if CellDB["font"] then CellDB["appearance"]["font"] = CellDB["font"] end
        if CellDB["outline"] then CellDB["appearance"]["outline"] = CellDB["outline"] end
        CellDB["texture"] = nil
        CellDB["scale"] = nil
        CellDB["font"] = nil
        CellDB["outline"] = nil
    end

    -- r14-release: CellDB["general"]
    if not(CellDB["revise"]) or dbRevision < 14 then
        if CellDB["hideBlizzard"] then CellDB["general"]["hideBlizzard"] = CellDB["hideBlizzard"] end
        if CellDB["disableTooltips"] then CellDB["general"]["disableTooltips"] = CellDB["disableTooltips"] end
        if CellDB["showSolo"] then CellDB["general"]["showSolo"] = CellDB["showSolo"] end
        CellDB["hideBlizzard"] = nil
        CellDB["disableTooltips"] = nil
        CellDB["showSolo"] = nil
    end

    -- r15-release
    if not(CellDB["revise"]) or dbRevision < 15 then
        for _, layout in pairs(CellDB["layouts"]) do
            -- add powerHeight
            if type(layout["powerHeight"]) ~= "number" then
                layout["powerHeight"] = 2
            end
            -- add dispel highlight
            if layout["indicators"][6] and layout["indicators"][6]["indicatorName"] == "dispels" then
                if type(layout["indicators"][6]["enableHighlight"]) ~= "boolean" then
                    layout["indicators"][6]["enableHighlight"] = true
                end
            end
        end
        -- change showPets to showPartyPets
        if type(CellDB["general"]["showPartyPets"]) ~= "boolean" then
            CellDB["general"]["showPartyPets"] = CellDB["general"]["showPets"]
            CellDB["general"]["showPets"] = nil
        end
    end

    -- r22-release
    if not(CellDB["revise"]) or dbRevision < 22 then
        -- highlight color
        if not CellDB["appearance"]["targetColor"] then CellDB["appearance"]["targetColor"] = {1, 0.19, 0.19, 0.5} end
        if not CellDB["appearance"]["mouseoverColor"] then CellDB["appearance"]["mouseoverColor"] = {1, 1, 1, 0.5} end
        for _, layout in pairs(CellDB["layouts"]) do
            -- columns/rows
            if type(layout["columns"]) ~= "number" then layout["columns"] = 8 end
            if type(layout["rows"]) ~= "number" then layout["rows"] = 8 end
            if type(layout["groupSpacing"]) ~= "number" then layout["groupSpacing"] = 0 end
            -- targetMarker
            -- if layout["indicators"][1] and layout["indicators"][1]["indicatorName"] ~= "targetMarker" then
            -- 	tinsert(layout["indicators"], 1, {
            -- 		["name"] = "Target Marker",
            -- 		["indicatorName"] = "targetMarker",
            -- 		["type"] = "built-in",
            -- 		["enabled"] = true,
            -- 		["position"] = {"TOP", "TOP", 0, 3},
            -- 		["size"] = {14, 14},
            -- 		["alpha"] = 0.77,
            -- 	})
            -- end
        end
    end

    -- r23-release
    if not(CellDB["revise"]) or dbRevision < 23 then
        for _, layout in pairs(CellDB["layouts"]) do
            -- rename targetMarker to playerRaidIcon
            if layout["indicators"][1] then
                if layout["indicators"][1]["indicatorName"] == "targetMarker" then -- r22
                    layout["indicators"][1]["name"] = "Raid Icon (player)"
                    layout["indicators"][1]["indicatorName"] = "playerRaidIcon"
                elseif layout["indicators"][1]["indicatorName"] == "aggroBar" then
                    tinsert(layout["indicators"], 1, {
                        ["name"] = "Raid Icon (player)",
                        ["indicatorName"] = "playerRaidIcon",
                        ["type"] = "built-in",
                        ["enabled"] = true,
                        ["position"] = {"TOP", "TOP", 0, 3},
                        ["size"] = {14, 14},
                        ["alpha"] = 0.77,
                    })
                end
            end
            if layout["indicators"][2] and layout["indicators"][2]["indicatorName"] ~= "targetRaidIcon" then
                tinsert(layout["indicators"], 2, {
                    ["name"] = "Raid Icon (target)",
                    ["indicatorName"] = "targetRaidIcon",
                    ["type"] = "built-in",
                    ["enabled"] = false,
                    ["position"] = {"TOP", "TOP", -14, 3},
                    ["size"] = {14, 14},
                    ["alpha"] = 0.77,
                })
            end
        end
    end

    -- r25-release
    if not(CellDB["revise"]) or dbRevision < 25 then
        -- position for raidTools
        if #CellDB["raidTools"]["marksPosition"] == 4 then CellDB["raidTools"]["marksPosition"] = {} end
        if #CellDB["raidTools"]["buttonsPosition"] == 4 then CellDB["raidTools"]["buttonsPosition"] = {} end
        -- position & anchor for layouts
        for _, layout in pairs(CellDB["layouts"]) do
            if type(layout["position"]) ~= "table" then
                layout["position"] = {}
            end
            if type(layout["anchor"]) ~= "string" then
                layout["anchor"] = "TOPLEFT"
            end
        end
        -- reset CellDB["debuffBlacklist"]
        CellDB["debuffBlacklist"] = I.GetDefaultDebuffBlacklist()
        -- update click-castings
        -- self:SetBindingClick(true, "MOUSEWHEELUP", self, "Button6")
        -- self:SetBindingClick(true, "SHIFT-MOUSEWHEELUP", self, "Button7")
        -- self:SetBindingClick(true, "CTRL-MOUSEWHEELUP", self, "Button8")
        -- self:SetBindingClick(true, "ALT-MOUSEWHEELUP", self, "Button9")
        -- self:SetBindingClick(true, "CTRL-SHIFT-MOUSEWHEELUP", self, "Button10")
        -- self:SetBindingClick(true, "ALT-SHIFT-MOUSEWHEELUP", self, "Button11")
        -- self:SetBindingClick(true, "ALT-CTRL-MOUSEWHEELUP", self, "Button12")
        -- self:SetBindingClick(true, "ALT-CTRL-SHIFT-MOUSEWHEELUP", self, "Button13")

        -- self:SetBindingClick(true, "MOUSEWHEELDOWN", self, "Button14")
        -- self:SetBindingClick(true, "SHIFT-MOUSEWHEELDOWN", self, "Button15")
        -- self:SetBindingClick(true, "CTRL-MOUSEWHEELDOWN", self, "Button16")
        -- self:SetBindingClick(true, "ALT-MOUSEWHEELDOWN", self, "Button17")
        -- self:SetBindingClick(true, "CTRL-SHIFT-MOUSEWHEELDOWN", self, "Button18")
        -- self:SetBindingClick(true, "ALT-SHIFT-MOUSEWHEELDOWN", self, "Button19")
        -- self:SetBindingClick(true, "ALT-CTRL-MOUSEWHEELDOWN", self, "Button20")
        -- self:SetBindingClick(true, "ALT-CTRL-SHIFT-MOUSEWHEELDOWN", self, "Button21")
        local replacements = {
            [6] = "type-SCROLLUP",
            [7] = "shift-type-SCROLLUP",
            [8] = "ctrl-type-SCROLLUP",
            [9] = "alt-type-SCROLLUP",
            [10] = "ctrl-shift-type-SCROLLUP",
            [11] = "alt-shift-type-SCROLLUP",
            [12] = "alt-ctrl-type-SCROLLUP",
            [13] = "alt-ctrl-shift-type-SCROLLUP",

            [14] = "type-SCROLLDOWN",
            [15] = "shift-type-SCROLLDOWN",
            [16] = "ctrl-type-SCROLLDOWN",
            [17] = "alt-type-SCROLLDOWN",
            [18] = "ctrl-shift-type-SCROLLDOWN",
            [19] = "alt-shift-type-SCROLLDOWN",
            [20] = "alt-ctrl-type-SCROLLDOWN",
            [21] = "alt-ctrl-shift-type-SCROLLDOWN",
        }
        for class, classTable in pairs(CellDB["clickCastings"]) do
            for spec, specTable in pairs(classTable) do
                if type(specTable) == "table" then -- not "useCommon"
                    for _, clickCastingTable in pairs(specTable) do
                        local keyID = tonumber(strmatch(clickCastingTable[1], "%d+"))
                        if keyID and keyID > 5 then
                            clickCastingTable[1] = replacements[keyID]
                        end
                    end
                end
            end
        end
    end

    -- r29-release
    if not(CellDB["revise"]) or dbRevision < 29 then
        for _, layout in pairs(CellDB["layouts"]) do
            for _, indicator in pairs(layout["indicators"]) do
                if indicator["type"] == "built-in" then
                    if indicator["indicatorName"] == "playerRaidIcon" then
                        indicator["frameLevel"] = 1
                    elseif indicator["indicatorName"] == "targetRaidIcon" then
                        indicator["frameLevel"] = 1
                    elseif indicator["indicatorName"] == "aggroBar" then
                        indicator["frameLevel"] = 1
                    elseif indicator["indicatorName"] == "externalCooldowns" then
                        indicator["frameLevel"] = 10
                    elseif indicator["indicatorName"] == "defensiveCooldowns" then
                        indicator["frameLevel"] = 10
                    elseif indicator["indicatorName"] == "tankActiveMitigation" then
                        indicator["frameLevel"] = 1
                    elseif indicator["indicatorName"] == "dispels" then
                        indicator["frameLevel"] = 15
                    elseif indicator["indicatorName"] == "debuffs" then
                        indicator["frameLevel"] = 1
                    elseif indicator["indicatorName"] == "centralDebuff" then
                        indicator["frameLevel"] = 20
                    end
                else
                    indicator["frameLevel"] = 5
                end
            end
        end
    end

    -- r33-release
    if CellDB["revise"] and dbRevision < 33 then
        for _, layout in pairs(CellDB["layouts"]) do
            -- move health text
            local healthTextIndicator
            if layout["indicators"][11] and layout["indicators"][11]["indicatorName"] == "healthText" then
                healthTextIndicator = F.Copy(layout["indicators"][11])
                layout["indicators"][11] = nil
            else
                healthTextIndicator = {
                    ["name"] = "Health Text",
                    ["indicatorName"] = "healthText",
                    ["type"] = "built-in",
                    ["enabled"] = false,
                    ["position"] = {"TOP", "CENTER", 0, -5},
                    ["frameLevel"] = 1,
                    ["font"] = {"Cell ".._G.DEFAULT, 10, "Shadow", 0},
                    ["color"] = {1, 1, 1},
                    ["format"] = "percentage",
                    ["hideFull"] = true,
                }
            end

            -- add new
            if layout["indicators"][1]["indicatorName"] ~= "healthText" then
                tinsert(layout["indicators"], 1, healthTextIndicator)
                tinsert(layout["indicators"], 2, {
                    ["name"] = "Role Icon",
                    ["indicatorName"] = "roleIcon",
                    ["type"] = "built-in",
                    ["enabled"] = true,
                    ["position"] = {"TOPLEFT", "TOPLEFT", 0, 0},
                    ["size"] = {11, 11},
                })
                tinsert(layout["indicators"], 3, {
                    ["name"] = "Leader Icon",
                    ["indicatorName"] = "leaderIcon",
                    ["type"] = "built-in",
                    ["enabled"] = true,
                    ["position"] = {"TOPLEFT", "TOPLEFT", 0, -11},
                    ["size"] = {11, 11},
                })
                tinsert(layout["indicators"], 4, {
                    ["name"] = "Ready Check Icon",
                    ["indicatorName"] = "readyCheckIcon",
                    ["type"] = "built-in",
                    ["enabled"] = true,
                    ["frameLevel"] = 100,
                    ["size"] = {16, 16},
                })
                tinsert(layout["indicators"], 7, {
                    ["name"] = "Aggro Indicator",
                    ["indicatorName"] = "aggroIndicator",
                    ["type"] = "built-in",
                    ["enabled"] = true,
                    ["position"] = {"TOPLEFT", "TOPLEFT", 0, 0},
                    ["frameLevel"] = 2,
                    ["size"] = {10, 10},
                })
            end

            -- update centralDebuff border
            if layout["indicators"][15] and layout["indicators"][15]["indicatorName"] == "centralDebuff" then
                if not layout["indicators"][15]["border"] then
                    layout["indicators"][15]["border"] = 2
                    if layout["indicators"][15]["size"][1] == 20 then
                        layout["indicators"][15]["size"] = {22, 22}
                    end
                end
                if type(layout["indicators"][15]["onlyShowTopGlow"]) ~= "boolean" then
                    layout["indicators"][15]["onlyShowTopGlow"] = true
                end
            end
        end

        if Cell.isRetail then
            if not CellDB["auraBlacklist"]["debuffs"][160029] then
                CellDB["auraBlacklist"]["debuffs"][160029] = { combat = true, ooc = true }
            end
        else
            if not F.TContains(CellDB["debuffBlacklist"], 160029) then
                tinsert(CellDB["debuffBlacklist"], 2, 160029)
            end
        end

        -- glow options for raidDebuffs
        for instance, iTable in pairs(CellDB["raidDebuffs"]) do
            for boss, bTable in pairs(iTable) do
                for spell, sTable in pairs(bTable) do
                    if type(sTable[2]) ~= "boolean" then
                        tinsert(sTable, 2, false)
                    end
                    if sTable[3] and sTable[4] and type(sTable[4][1]) == "number" then
                        local color = {sTable[4][1], sTable[4][2], sTable[4][3], 1}
                        if sTable[3] == "None" or sTable[3] == "Normal" then
                            sTable[4] = {color}
                        elseif sTable[3] == "Pixel" then
                            sTable[4] = {color, 9, 0.25, 8, 2}
                        elseif sTable[3] == "Shine" then
                            sTable[4] = {color, 9, 0.5, 1}
                        end
                    end
                end
            end
        end

        -- options ui font size
        if not CellDB["appearance"]["optionsFontSizeOffset"] then
            CellDB["appearance"]["optionsFontSizeOffset"] = 0
        end

        -- tooltips
        if type(CellDB["general"]["disableTooltips"]) == "boolean" then
            CellDB["general"]["enableTooltips"] = not CellDB["general"]["disableTooltips"]
            CellDB["general"]["disableTooltips"] = nil
        end
    end

    -- r36-release
    if CellDB["revise"] and dbRevision < 36 then
        for _, layout in pairs(CellDB["layouts"]) do
            -- rename Central Debuff
            if layout["indicators"][15] and layout["indicators"][15]["indicatorName"] == "centralDebuff" then
                layout["indicators"][15]["indicatorName"] = "raidDebuffs"
                layout["indicators"][15]["name"] = "Raid Debuffs"
            end

            -- add Name Text
            if layout["indicators"][1]["indicatorName"] ~= "nameText" then
                tinsert(layout["indicators"], 1, {
                    ["name"] = "Name Text",
                    ["indicatorName"] = "nameText",
                    ["type"] = "built-in",
                    ["enabled"] = true,
                    ["position"] = {"CENTER", "CENTER", 0, 0},
                    ["font"] = {"Cell ".._G.DEFAULT, 13, "Shadow"},
                    ["nameColor"] = {"Custom Color", {1, 1, 1}},
                    ["vehicleNamePosition"] = {"TOP", 0},
                    ["textWidth"] = 0.75,
                })
            end

            -- add Status Text
            if layout["indicators"][2]["indicatorName"] ~= "statusText" then
                tinsert(layout["indicators"], 2, {
                    ["name"] = "Status Text",
                    ["indicatorName"] = "statusText",
                    ["type"] = "built-in",
                    ["enabled"] = true,
                    ["position"] = {"BOTTOM", 0},
                    ["frameLevel"] = 30,
                    ["font"] = {"Cell ".._G.DEFAULT, 11, "Shadow"},
                })
            end

            -- add Shiled Bar
            if layout["indicators"][11]["indicatorName"] ~= "shieldBar" then
                tinsert(layout["indicators"], 11, {
                    ["name"] = "Shield Bar",
                    ["indicatorName"] = "shieldBar",
                    ["type"] = "built-in",
                    ["enabled"] = false,
                    ["position"] = {"BOTTOMLEFT", "BOTTOMLEFT", 0, 0},
                    ["frameLevel"] = 1,
                    ["height"] = 4,
                    ["color"] = {1, 1, 0, 1},
                })
            end
        end
    end

    -- r37-release
    if CellDB["revise"] and dbRevision < 37 then
        for _, layout in pairs(CellDB["layouts"]) do
            -- useCustomTexture
            if layout["indicators"][4] and layout["indicators"][4]["indicatorName"] == "roleIcon" then
                if type(layout["indicators"][4]["customTextures"]) ~= "table" then
                    layout["indicators"][4]["customTextures"] = {false, "Interface\\AddOns\\ElvUI\\Media\\Textures\\Tank.tga", "Interface\\AddOns\\ElvUI\\Media\\Textures\\Healer.tga", "Interface\\AddOns\\ElvUI\\Media\\Textures\\DPS.tga"}
                end
            end
        end
    end

    -- r38-release
    if CellDB["revise"] and dbRevision < 38 then
        if CellDB["raidTools"]["pullTimer"][1] == "ERT" then
            CellDB["raidTools"]["pullTimer"][1] = "ExRT"
        end

        for _, layout in pairs(CellDB["layouts"]) do
            if not layout["indicators"][19] or layout["indicators"][19]["indicatorName"] ~= "targetedSpells" then
                tinsert(layout["indicators"], 19, {
                    ["name"] = "Targeted Spells",
                    ["indicatorName"] = "targetedSpells",
                    ["type"] = "built-in",
                    ["enabled"] = false,
                    ["position"] = {"CENTER", "TOPLEFT", 7, -7},
                    ["frameLevel"] = 50,
                    ["size"] = {20, 20},
                    ["border"] = 2,
                    ["spells"] = {},
                    ["glow"] = {"Pixel", {0.95,0.95,0.32,1}, 9, 0.25, 8, 2},
                    ["font"] = {"Cell ".._G.DEFAULT, 12, "Outline", 2},
                })
            end
        end
    end

    -- r41-release
    if CellDB["revise"] and dbRevision < 41 then
        for _, layout in pairs(CellDB["layouts"]) do
            if layout["indicators"][19] and layout["indicators"][19]["indicatorName"] == "targetedSpells" then
                if #layout["indicators"][19]["spells"] == 0 then
                    layout["indicators"][19]["enabled"] = true
                    layout["indicators"][19]["spells"] = {320788, 344496, 319941}
                end
            end
        end
    end

    -- r44-release
    if CellDB["revise"] and dbRevision < 44 then
        for _, layout in pairs(CellDB["layouts"]) do
            if layout["indicators"][19] and layout["indicators"][19]["indicatorName"] == "targetedSpells" then
                if not F.TContains(layout["indicators"][19]["spells"], 320132) then -- 暗影之怒
                    tinsert(layout["indicators"][19]["spells"], 320132)
                end
                if not F.TContains(layout["indicators"][19]["spells"], 322614) then -- 心灵连接
                    tinsert(layout["indicators"][19]["spells"], 322614)
                end
            end
        end
    end

    -- r46-release
    if CellDB["revise"] and dbRevision < 46 then
        for _, layout in pairs(CellDB["layouts"]) do
            if layout["indicators"][13] and layout["indicators"][13]["indicatorName"] == "externalCooldowns" then
                layout["indicators"][13]["orientation"] = "right-to-left"
            end
            if layout["indicators"][14] and layout["indicators"][14]["indicatorName"] == "defensiveCooldowns" then
                layout["indicators"][14]["orientation"] = "left-to-right"
            end
            if layout["indicators"][17] and layout["indicators"][17]["indicatorName"] == "debuffs" then
                layout["indicators"][17]["orientation"] = "left-to-right"
            end
        end

        CellDB["general"]["tooltipsPosition"] = {"BOTTOMLEFT", "Unit Button", "TOPLEFT", 0, 15}
    end

    -- r47-release
    if CellDB["revise"] and dbRevision < 47 then
        for _, layout in pairs(CellDB["layouts"]) do
            if layout["indicators"][19] and layout["indicators"][19]["indicatorName"] == "targetedSpells" then
                if not F.TContains(layout["indicators"][19]["spells"], 334053) then -- 净化冲击波
                    tinsert(layout["indicators"][19]["spells"], 334053)
                end
            end
        end

        if type(CellDB["appearance"]["highlightSize"]) ~= "number" then
            CellDB["appearance"]["highlightSize"] = 1
        end
        if type(CellDB["appearance"]["outOfRangeAlpha"]) ~= "number" then
            CellDB["appearance"]["outOfRangeAlpha"] = 0.45
        end
        if type(CellDB["appearance"]["healthFadeEnabled"]) ~= "boolean" then
            CellDB["appearance"]["healthFadeEnabled"] = false
        end
        if type(CellDB["appearance"]["healthFadeThreshold"]) ~= "number" then
            CellDB["appearance"]["healthFadeThreshold"] = 0.9
        end
    end

    -- r48-release
    if CellDB["revise"] and dbRevision < 48 then
        for _, layout in pairs(CellDB["layouts"]) do
            if layout["indicators"][19] and layout["indicators"][19]["indicatorName"] == "targetedSpells" then
                if not F.TContains(layout["indicators"][19]["spells"], 343556) then -- 病态凝视
                    tinsert(layout["indicators"][19]["spells"], 343556)
                end
                if not F.TContains(layout["indicators"][19]["spells"], 320596) then -- 深重呕吐
                    tinsert(layout["indicators"][19]["spells"], 320596)
                end
            end
        end
    end

    -- r49-release
    if CellDB["revise"] and dbRevision < 49 then
        if type(CellDB["appearance"]["barAnimation"]) ~= "string" then
            CellDB["appearance"]["barAnimation"] = "Smooth"
        end
    end

    -- r50-release
    if CellDB["revise"] and dbRevision < 50 then
        for _, layout in pairs(CellDB["layouts"]) do
            -- add statusIcon
            if layout["indicators"][4] and layout["indicators"][4]["indicatorName"] ~= "statusIcon" then
                tinsert(layout["indicators"], 4, {
                    ["name"] = "Status Icon",
                    ["indicatorName"] = "statusIcon",
                    ["type"] = "built-in",
                    ["enabled"] = true,
                    ["position"] = {"TOP", "TOP", 0, -3},
                    ["frameLevel"] = 10,
                    ["size"] = {18, 18},
                })
            end

            -- update debuffs
            if layout["indicators"][18] and layout["indicators"][18]["indicatorName"] == "debuffs" then
                if type(layout["indicators"][18]["bigDebuffs"]) ~= "table" then
                    layout["indicators"][18]["bigDebuffs"] = {
                        209858, -- 死疽溃烂
                        46392, -- 专注打击
                    }
                    layout["indicators"][18]["size"] = {layout["indicators"][18]["size"], {17, 17}} -- normalSize, bigSize
                end
            end

            -- add targetCounter
            if (not layout["indicators"][21]) or (layout["indicators"][21] and layout["indicators"][21]["indicatorName"] ~= "targetCounter") then
                tinsert(layout["indicators"], 21, {
                    ["name"] = "Target Counter",
                    ["indicatorName"] = "targetCounter",
                    ["type"] = "built-in",
                    ["enabled"] = false,
                    ["position"] = {"TOP", "TOP", 0, 5},
                    ["frameLevel"] = 15,
                    ["font"] = {"Cell ".._G.DEFAULT, 15, "Outline", 0},
                    ["color"] = {1, 0.1, 0.1},
                })
            end
        end
    end

    -- r55-release
    if CellDB["revise"] and dbRevision < 55 then
        for _, layout in pairs(CellDB["layouts"]) do
            -- update debuffs
            if layout["indicators"][18] and layout["indicators"][18]["indicatorName"] == "debuffs" then
                --- 焚化者阿寇拉斯
                if not F.TContains(layout["indicators"][18]["bigDebuffs"], 355732) then
                    tinsert(layout["indicators"][18]["bigDebuffs"], 355732) -- 融化灵魂
                end
                if not F.TContains(layout["indicators"][18]["bigDebuffs"], 355738) then
                    tinsert(layout["indicators"][18]["bigDebuffs"], 355738) -- 灼热爆破
                end
                -- 凇心之欧罗斯
                if not F.TContains(layout["indicators"][18]["bigDebuffs"], 356667) then
                    tinsert(layout["indicators"][18]["bigDebuffs"], 356667) -- 刺骨之寒
                end
                -- 刽子手瓦卢斯
                if not F.TContains(layout["indicators"][18]["bigDebuffs"], 356925) then
                    tinsert(layout["indicators"][18]["bigDebuffs"], 356925) -- 屠戮
                end
                if not F.TContains(layout["indicators"][18]["bigDebuffs"], 356923) then
                    tinsert(layout["indicators"][18]["bigDebuffs"], 356923) -- 撕裂
                end
                if not F.TContains(layout["indicators"][18]["bigDebuffs"], 358973) then
                    tinsert(layout["indicators"][18]["bigDebuffs"], 358973) -- 恐惧浪潮
                end
                -- 粉碎者索苟冬
                if not F.TContains(layout["indicators"][18]["bigDebuffs"], 355806) then
                    tinsert(layout["indicators"][18]["bigDebuffs"], 355806) -- 重压
                end
                if not F.TContains(layout["indicators"][18]["bigDebuffs"], 358777) then
                    tinsert(layout["indicators"][18]["bigDebuffs"], 358777) -- 痛苦之链
                end
            end
        end
    end

    -- r56-release
    if CellDB["revise"] and dbRevision < 56 then
        for _, layout in pairs(CellDB["layouts"]) do
            if layout["indicators"][20] and layout["indicators"][20]["indicatorName"] == "targetedSpells" then
                if not F.TContains(layout["indicators"][20]["spells"], 356924) then
                    tinsert(layout["indicators"][20]["spells"], 356924)  -- 屠戮
                end
                if not F.TContains(layout["indicators"][20]["spells"], 356666) then -- 刺骨之寒
                    tinsert(layout["indicators"][20]["spells"], 356666)
                end
                if not F.TContains(layout["indicators"][20]["spells"], 319713) then -- 巨兽奔袭
                    tinsert(layout["indicators"][20]["spells"], 319713)
                end
            end
            if layout["indicators"][18] and layout["indicators"][18]["indicatorName"] == "debuffs" then
                if not F.TContains(layout["indicators"][18]["bigDebuffs"], 240559) then
                    tinsert(layout["indicators"][18]["bigDebuffs"], 240559)  -- 重伤
                end
            end
        end
    end

    -- r57-release
    if CellDB["revise"] and dbRevision < 57 then
        if type(CellDB["raidTools"]["deathReport"]) ~= "table" then
            CellDB["raidTools"]["deathReport"] = {false, 10}
        end
        if type(CellDB["raidTools"]["showBuffTracker"]) ~= "boolean" then
            CellDB["raidTools"]["showBuffTracker"] = false
        end
        if type(CellDB["raidTools"]["buffTrackerPosition"]) ~= "table" then
            CellDB["raidTools"]["buffTrackerPosition"] = {}
        end
    end

    -- r60-release
    if CellDB["revise"] and dbRevision < 60 then
        for _, layout in pairs(CellDB["layouts"]) do
            if layout["indicators"][20] and layout["indicators"][20]["indicatorName"] == "targetedSpells" then
                if not F.TContains(layout["indicators"][20]["spells"], 338606) then
                    tinsert(layout["indicators"][20]["spells"], 338606) -- 病态凝视
                end
                if not F.TContains(layout["indicators"][20]["spells"], 343556) then
                    tinsert(layout["indicators"][20]["spells"], 343556) -- 病态凝视
                end
            end
            if type(layout["petSize"]) ~= "table" then
                layout["petSize"] = {false, 66, 46}
            end
        end
    end

    -- r61-release
    if CellDB["revise"] and dbRevision < 61 then
        for _, layout in pairs(CellDB["layouts"]) do
            -- rename aggroIndicator
            if layout["indicators"][10] and layout["indicators"][10]["indicatorName"] == "aggroIndicator" then
                layout["indicators"][10]["name"] = "Aggro (blink)"
                layout["indicators"][10]["indicatorName"] = "aggroBlink"
            end
            -- rename aggroBar
            if layout["indicators"][11] and layout["indicators"][11]["indicatorName"] == "aggroBar" then
                layout["indicators"][11]["name"] = "Aggro (bar)"
            end
            -- add aggroBorder
            if layout["indicators"][12] and layout["indicators"][12]["indicatorName"] ~= "aggroBorder" then
                tinsert(layout["indicators"], 12, {
                    ["name"] = "Aggro (border)",
                    ["indicatorName"] = "aggroBorder",
                    ["type"] = "built-in",
                    ["enabled"] = false,
                    ["frameLevel"] = 1,
                    ["thickness"] = 3,
                })
            end
            -- update frameLevel
            for _, indicator in pairs(layout["indicators"]) do
                if indicator["indicatorName"] == "healthText" then
                    indicator["frameLevel"] = 2
                elseif indicator["indicatorName"] == "playerRaidIcon" then
                    indicator["frameLevel"] = 2
                elseif indicator["indicatorName"] == "targetRaidIcon" then
                    indicator["frameLevel"] = 2
                elseif indicator["indicatorName"] == "aggroBlink" then
                    indicator["frameLevel"] = 3
                elseif indicator["indicatorName"] == "shieldBar" then
                    indicator["frameLevel"] = 2
                elseif indicator["indicatorName"] == "tankActiveMitigation" then
                    indicator["frameLevel"] = 2
                elseif indicator["indicatorName"] == "debuffs" then
                    indicator["frameLevel"] = 2
                end
            end
        end
    end

    -- r63-release
    if CellDB["revise"] and dbRevision < 63 then
        -- 起伏机动
        if Cell.isRetail then
            if not CellDB["auraBlacklist"]["debuffs"][352562] then
                CellDB["auraBlacklist"]["debuffs"][352562] = { combat = true, ooc = true }
            end
        else
            if not F.TContains(CellDB["debuffBlacklist"], 352562) then
                tinsert(CellDB["debuffBlacklist"], 352562)
                Cell.vars.debuffBlacklist = F.ConvertTable(CellDB["debuffBlacklist"])
            end
        end
    end

    -- r64-release
    if CellDB["revise"] and dbRevision < 64 then
        for _, layout in pairs(CellDB["layouts"]) do
            if layout["indicators"][21] and layout["indicators"][21]["indicatorName"] == "targetedSpells" then
                if not F.TContains(layout["indicators"][21]["spells"], 324079) then
                    tinsert(layout["indicators"][21]["spells"], 324079) -- 收割之镰
                end
                if not F.TContains(layout["indicators"][21]["spells"], 317963) then
                    tinsert(layout["indicators"][21]["spells"], 317963) -- 知识烦扰
                end
            end
            if layout["indicators"][19] and layout["indicators"][19]["indicatorName"] == "debuffs" then
                if not F.TContains(layout["indicators"][19]["bigDebuffs"], 240443) then
                    tinsert(layout["indicators"][19]["bigDebuffs"], 240443) -- 爆裂
                end
                if F.TContains(layout["indicators"][19]["bigDebuffs"], 243237) then
                    F.TRemove(layout["indicators"][19]["bigDebuffs"], 243237)
                end
            end
        end
        -- 审判灵魂
        if Cell.isRetail then
            if not CellDB["auraBlacklist"]["debuffs"][356419] then
                CellDB["auraBlacklist"]["debuffs"][356419] = { combat = true, ooc = true }
            end
        else
            if not F.TContains(CellDB["debuffBlacklist"], 356419) then
                tinsert(CellDB["debuffBlacklist"], 356419)
                Cell.vars.debuffBlacklist = F.ConvertTable(CellDB["debuffBlacklist"])
            end
        end
    end

    -- r65-release
    if CellDB["revise"] and dbRevision < 65 then
        for _, layout in pairs(CellDB["layouts"]) do
            if layout["indicators"][21] and layout["indicators"][21]["indicatorName"] == "targetedSpells" then
                if not F.TContains(layout["indicators"][21]["spells"], 333861) then
                    tinsert(layout["indicators"][21]["spells"], 333861) -- 回旋利刃
                end
            end
        end
    end

    -- r66-release
    if CellDB["revise"] and dbRevision < 66 then
        -- always targeting
        if not CellDB["clickCastings"][Cell.vars.playerClass]["alwaysTargeting"] then
            CellDB["clickCastings"][Cell.vars.playerClass]["alwaysTargeting"] = {
                ["common"] = "disabled",
            }
            for sepcIndex = 1, GetNumSpecializationsForClassID(Cell.vars.playerClassID) do
                local specID = GetSpecializationInfoForClassID(Cell.vars.playerClassID, sepcIndex)
                CellDB["clickCastings"][Cell.vars.playerClass]["alwaysTargeting"][specID] = "disabled"
            end
        end
    end

    -- r68-release
    if CellDB["revise"] and dbRevision < 68 then
        if type(CellDB["appearance"]["iconAnimation"]) ~= "string" then
            CellDB["appearance"]["iconAnimation"] = "duration"
        end
    end

    -- r69-release
    if CellDB["revise"] and dbRevision < 69 then
        for _, layout in pairs(CellDB["layouts"]) do
            if layout["indicators"][20] and layout["indicators"][20]["indicatorName"] == "raidDebuffs" then
                layout["indicators"][20]["num"] = 1
                layout["indicators"][20]["orientation"] = "left-to-right"
            end
        end

        if type(CellDB["appearance"]["bgAlpha"]) ~= "number" then
            CellDB["appearance"]["bgAlpha"] = 1
        end
    end

    -- r70-release
    if CellDB["revise"] and dbRevision < 70 then
        for _, layout in pairs(CellDB["layouts"]) do
            -- check custom indicator
            for i = 23, #layout["indicators"] do
                if layout["indicators"][i]["type"] == "text" then
                    layout["indicators"][i]["showDuration"] = true
                end
            end
        end

        if type(CellDB["appearance"]["barAlpha"]) ~= "number" then
            CellDB["appearance"]["barAlpha"] = 1
        end

        if type(CellDB["appearance"]["lossAlpha"]) ~= "number" then
            CellDB["appearance"]["lossAlpha"] = 1
        end

        if type(CellDB["appearance"]["lossColor"]) ~= "table" then
            CellDB["appearance"]["lossColor"] = CellDB["appearance"]["bgColor"]
            CellDB["appearance"]["bgColor"] = nil
        end

        if type(CellDB["appearance"]["healPrediction"]) ~= "boolean" then
            CellDB["appearance"]["healPrediction"] = true
        end
        if type(CellDB["appearance"]["healAbsorb"]) ~= "boolean" then
            CellDB["appearance"]["healAbsorb"] = true
        end
        if type(CellDB["appearance"]["shield"]) ~= "boolean" then
            CellDB["appearance"]["shield"] = true
        end
        if type(CellDB["appearance"]["overshield"]) ~= "boolean" then
            CellDB["appearance"]["overshield"] = true
        end
    end

    -- r71-release
    if CellDB["revise"] and dbRevision < 71 then
        for _, layout in pairs(CellDB["layouts"]) do
            if layout["indicators"][2] and layout["indicators"][2]["indicatorName"] == "statusText" and not layout["indicators"][2]["colors"] then
                layout["indicators"][2]["colors"] = {
                    ["GHOST"] = {1, 0.19, 0.19},
                    ["DEAD"] = {1, 0.19, 0.19},
                    ["AFK"] = {1, 0.19, 0.19},
                    ["OFFLINE"] = {1, 0.19, 0.19},
                    ["FEIGN"] = {1, 1, 0.12},
                    ["DRINKING"] = {0.12, 0.75, 1},
                    ["PENDING"] = {1, 1, 0.12},
                    ["ACCEPTED"] = {0.12, 1, 0.12},
                    ["DECLINED"] = {1, 0.19, 0.19},
                }
            end

            if not layout["powerFilters"] then
                layout["powerFilters"] = {
                    ["DEATHKNIGHT"] = {["TANK"] = true, ["DAMAGER"] = true},
                    ["DEMONHUNTER"] = {["TANK"] = true, ["DAMAGER"] = true},
                    ["DRUID"] = {["TANK"] = true, ["DAMAGER"] = true, ["HEALER"] = true},
                    ["HUNTER"] = true,
                    ["MAGE"] = true,
                    ["MONK"] = {["TANK"] = true, ["DAMAGER"] = true, ["HEALER"] = true},
                    ["PALADIN"] = {["TANK"] = true, ["DAMAGER"] = true, ["HEALER"] = true},
                    ["PRIEST"] = {["DAMAGER"] = true, ["HEALER"] = true},
                    ["ROGUE"] = true,
                    ["SHAMAN"] = {["DAMAGER"] = true, ["HEALER"] = true},
                    ["WARLOCK"] = true,
                    ["WARRIOR"] = {["TANK"] = true, ["DAMAGER"] = true},
                    ["PET"] = true,
                    ["VEHICLE"] = true,
                    ["NPC"] = true,
                }
            end
        end
    end

    -- r74-release
    if CellDB["revise"] and dbRevision < 74 then
        --! add "Condition"
        for instance, iTable in pairs(CellDB["raidDebuffs"]) do
            for boss, bTable in pairs(iTable) do
                for spell, sTable in pairs(bTable) do
                    if type(sTable[3]) ~= "table" then
                        tinsert(sTable, 3, {"None"})
                    end
                end
            end
        end
    end

    -- r77-release
    if CellDB["revise"] and dbRevision < 77 then
        if type(CellDB["appearance"]["useGameFont"]) ~= "boolean" then
            CellDB["appearance"]["useGameFont"] = true
        end
    end

    -- r79-release
    if CellDB["revise"] and dbRevision < 79 then
        -- update name text width
        for _, layout in pairs(CellDB["layouts"]) do
            if layout["indicators"][1] and layout["indicators"][1]["indicatorName"] == "nameText" then
                if type(layout["indicators"][1]["textWidth"]) == "number" then
                    local oldWidth = layout["indicators"][1]["textWidth"]
                    if oldWidth == 0 then -- unlimited
                        layout["indicators"][1]["textWidth"] = "unlimited"
                    else
                        layout["indicators"][1]["textWidth"] = {"percentage", oldWidth}
                    end
                end
            end
        end
    end

    -- r80-release
    if CellDB["revise"] and dbRevision < 80 then
        -- update name text width
        for _, layout in pairs(CellDB["layouts"]) do
            if type(layout["npcAnchor"]) ~= "table" then
                layout["npcAnchor"] = {false, {}}
            end
        end
    end

    -- r81-release
    if CellDB["revise"] and dbRevision < 81 then
        -- update marks
        if type(CellDB["raidTools"]["marks"]) ~= "table" then
            local oldShowMarks = CellDB["raidTools"]["showMarks"]
            local oldMarks = CellDB["raidTools"]["marks"]
            CellDB["raidTools"]["marks"] = {oldShowMarks, oldMarks.."_h", CellDB["raidTools"]["marksPosition"]}
            -- remove old
            CellDB["raidTools"]["showMarks"] = nil
            CellDB["raidTools"]["marksPosition"] = nil
        end

        -- update buffTracker
        if type(CellDB["raidTools"]["buffTracker"]) ~= "table" then
            CellDB["raidTools"]["buffTracker"] = {CellDB["raidTools"]["showBuffTracker"], CellDB["raidTools"]["buffTrackerPosition"]}
            -- remove old
            CellDB["raidTools"]["showBuffTracker"] = nil
            CellDB["raidTools"]["buffTrackerPosition"] = nil
        end

        -- update readyAndPull
        if type(CellDB["raidTools"]["readyAndPull"]) ~= "table" then
            CellDB["raidTools"]["readyAndPull"] = {CellDB["raidTools"]["showButtons"], CellDB["raidTools"]["pullTimer"], CellDB["raidTools"]["buttonsPosition"]}
            -- remove old
            CellDB["raidTools"]["showButtons"] = nil
            CellDB["raidTools"]["pullTimer"] = nil
            CellDB["raidTools"]["buttonsPosition"] = nil
        end
    end

    -- r82-release
    if CellDB["revise"] and dbRevision < 82 then
        for _, layout in pairs(CellDB["layouts"]) do
            if layout["indicators"][19] and layout["indicators"][19]["indicatorName"] == "debuffs" then
                if not F.TContains(layout["indicators"][19]["bigDebuffs"], 366297) then
                    tinsert(layout["indicators"][19]["bigDebuffs"], 366297) -- 解构
                end
                if not F.TContains(layout["indicators"][19]["bigDebuffs"], 366288) then
                    tinsert(layout["indicators"][19]["bigDebuffs"], 366288) -- 猛力砸击
                end
            end
        end
    end

    -- r87-release
    if CellDB["revise"] and dbRevision < 87 then
        -- rename raid tools
        if CellDB["raidTools"] then
            -- update readyAndPull
            if CellDB["raidTools"]["readyAndPull"] and type(CellDB["raidTools"]["readyAndPull"][2]) == "table" then
                if CellDB["raidTools"]["readyAndPull"][2][1] == "ExRT" then
                    CellDB["raidTools"]["readyAndPull"][2][1] = "mrt"
                elseif CellDB["raidTools"]["readyAndPull"][2][1] == "DBM" then
                    CellDB["raidTools"]["readyAndPull"][2][1] = "dbm"
                elseif CellDB["raidTools"]["readyAndPull"][2][1] == "BW" then
                    CellDB["raidTools"]["readyAndPull"][2][1] = "bw"
                end
            end

            CellDB["tools"] = CellDB["raidTools"]
            CellDB["raidTools"] = nil
        end

        for _, layout in pairs(CellDB["layouts"]) do
            -- add barOrientation to layout
            if type(layout["barOrientation"]) ~= "table" then
                layout["barOrientation"] = {"horizontal", false}
            end
            -- rename powerHeight to powerSize
            if type(layout["powerSize"]) ~= "number" then
                layout["powerSize"] = layout["powerHeight"]
                layout["powerHeight"] = nil
            end
            -- rname npcAnchor to friendlyNPC
            if type(layout["npc"]) ~= "table" then
                layout["npc"] = {true, layout["npcAnchor"][1], layout["npcAnchor"][2]}
                layout["npcAnchor"] = nil
            end
            -- add showDuration to external
            if layout["indicators"][15] and layout["indicators"][15]["indicatorName"] == "externalCooldowns" then
                layout["indicators"][15]["showDuration"] = false
                layout["indicators"][15]["font"] = {"Cell ".._G.DEFAULT, 11, "Outline", 2}
            end
            -- add showDuration to defensive
            if layout["indicators"][16] and layout["indicators"][16]["indicatorName"] == "defensiveCooldowns" then
                layout["indicators"][16]["showDuration"] = false
                layout["indicators"][16]["font"] = {"Cell ".._G.DEFAULT, 11, "Outline", 2}
            end
            -- add showDuration to debuffs
            if layout["indicators"][19] and layout["indicators"][19]["indicatorName"] == "debuffs" then
                layout["indicators"][19]["showDuration"] = false
            end
        end
    end

    -- r90-release
    if CellDB["revise"] and dbRevision < 90 then
        -- separate glows from tools
        CellDB["tools"]["spellRequest"] = nil
        CellDB["tools"]["dispelRequest"] = nil

        -- add menuPosition
        if not CellDB["general"]["menuPosition"] then
            CellDB["general"]["menuPosition"] = "top_bottom"
        end

        -- update health color
        if CellDB["appearance"]["barColor"][1] == "Class Color" then
            CellDB["appearance"]["barColor"][1] = "class_color"
        elseif CellDB["appearance"]["barColor"][1] == "Class Color (dark)" then
            CellDB["appearance"]["barColor"][1] = "class_color_dark"
        elseif CellDB["appearance"]["barColor"][1] == "Gradient" then
            CellDB["appearance"]["barColor"][1] = "gradient"
        elseif CellDB["appearance"]["barColor"][1] == "Custom Color" then
            CellDB["appearance"]["barColor"][1] = "custom"
        end

        -- update loss color
        if CellDB["appearance"]["lossColor"][1] == "Class Color" then
            CellDB["appearance"]["lossColor"][1] = "class_color"
        elseif CellDB["appearance"]["lossColor"][1] == "Class Color (dark)" then
            CellDB["appearance"]["lossColor"][1] = "class_color_dark"
        elseif CellDB["appearance"]["lossColor"][1] == "Gradient" then
            CellDB["appearance"]["lossColor"][1] = "gradient"
        elseif CellDB["appearance"]["lossColor"][1] == "Custom Color" then
            CellDB["appearance"]["lossColor"][1] = "custom"
        end

        -- update power color
        if CellDB["appearance"]["powerColor"][1] == "Power Color" then
            CellDB["appearance"]["powerColor"][1] = "power_color"
        elseif CellDB["appearance"]["powerColor"][1] == "Power Color (dark)" then
            CellDB["appearance"]["powerColor"][1] = "power_color_dark"
        elseif CellDB["appearance"]["powerColor"][1] == "Class Color" then
            CellDB["appearance"]["powerColor"][1] = "class_color"
        elseif CellDB["appearance"]["powerColor"][1] == "Custom Color" then
            CellDB["appearance"]["powerColor"][1] = "custom"
        end
    end

    -- r91-release
    if CellDB["revise"] and dbRevision < 91 then
        -- update spellRequest dataStructure
        if CellDB["glows"]["spellRequest"] and #CellDB["glows"]["spellRequest"] == 8 then
            local srIndices = {"enabled", "checkIfExists", "knownSpellsOnly", "freeCooldownOnly", "replyCooldown", "responseType", "timeout", "spells"}
            local spellIndices = {"spellId", "buffId", "keywords", "glowOptions", "isBuiltIn"}
            local newSR = {}
            for i, v in pairs(CellDB["glows"]["spellRequest"]) do
                if i == 8 then -- spells
                    newSR["spells"] = {}
                    for j, st in pairs(v) do
                        newSR["spells"][j] = {}
                        for k, sv in pairs(st) do
                            newSR["spells"][j][spellIndices[k]] = sv
                        end
                    end
                else
                    newSR[srIndices[i]] = v
                end
            end
            CellDB["glows"]["spellRequest"] = newSR
        end

        -- update dispelRequest dataStructure
        if CellDB["glows"]["dispelRequest"] and #CellDB["glows"]["dispelRequest"] == 6 then
            local drIndices = {"enabled", "dispellableByMe", "responseType", "timeout", "debuffs", "glowOptions"}
            local newDR = {}
            for i, v in pairs(CellDB["glows"]["dispelRequest"]) do
                newDR[drIndices[i]] = v
            end
            CellDB["glows"]["dispelRequest"] = newDR
        end
    end

    -- r93-release
    if CellDB["revise"] and dbRevision < 93 then
        -- add layout auto switch for Mythic
        for role, t in pairs(CellDB["layoutAutoSwitch"]) do
            if not t["mythic"] then
                t["mythic"] = "default"
            end
        end

        -- add allCooldowns
        for _, layout in pairs(CellDB["layouts"]) do
            if layout["indicators"][17] and layout["indicators"][17]["indicatorName"] ~= "allCooldowns" then
                tinsert(layout["indicators"], 17, {
                    ["name"] = "Externals + Defensives",
                    ["indicatorName"] = "allCooldowns",
                    ["type"] = "built-in",
                    ["enabled"] = false,
                    ["position"] = {"LEFT", "LEFT", -2, 5},
                    ["frameLevel"] = 10,
                    ["size"] = {12, 20},
                    ["showDuration"] = false,
                    ["num"] = 2,
                    ["orientation"] = "left-to-right",
                    ["font"] = {"Cell ".._G.DEFAULT, 11, "Outline", 2},
                })
            end
        end
    end

    -- r94-release
    if CellDB["revise"] and dbRevision < 94 then
        -- add auraIconOptions
        if not CellDB["appearance"]["auraIconOptions"] then
            CellDB["appearance"]["auraIconOptions"] = {
                ["animation"] = CellDB["appearance"]["iconAnimation"],
                ["durationColorEnabled"] = false,
                ["durationColors"] = {{0,1,0}, {1,1,0,0.5}, {1,0,0,3}},
                ["durationDecimal"] = 0,
            }

            CellDB["appearance"]["iconAnimation"] = nil
        end

        -- add y offset
        local modifications = {
            [15] = "externalCooldowns",
            [16] = "defensiveCooldowns",
            [17] = "allCooldowns",
            [20] = "debuffs",
            [21] = "raidDebuffs",
            [22] = "targetedSpells"
        }

        for _, layout in pairs(CellDB["layouts"]) do
            for i, t in pairs(layout["indicators"]) do
                if i <= Cell.defaults.builtIns then -- built-ins
                    if t["indicatorName"] == modifications[i] and not t["font"][5] then
                        t["font"][5] = 1
                    end
                elseif t["type"] == "icon" or t["type"] == "icons" then -- custom icon/icons
                    if not t["font"][5] then
                        t["font"][5] = 1
                    end
                end
            end
        end
    end

    -- r95-release
    if CellDB["revise"] and dbRevision < 95 then
        -- add round up
        if type(CellDB["appearance"]["auraIconOptions"]["durationRoundUp"]) ~= "boolean" then
            CellDB["appearance"]["auraIconOptions"]["durationRoundUp"] = false
        end

        -- change showDuration to duration for custom TEXT indicators
        for _, layout in pairs(CellDB["layouts"]) do
            for i, t in pairs(layout["indicators"]) do
                if t["type"] == "text" then
                    if type(t["duration"]) ~= "table" then
                        -- add new
                        t["duration"] = {
                            t["showDuration"], -- show duration
                            false, -- round up duration
                            0, -- decimal
                        }
                        -- remove old
                        t["showDuration"] = nil
                    end
                end
            end
        end
    end

    -- r96-release
    if CellDB["revise"] and dbRevision < 96 then
        for _, layout in pairs(CellDB["layouts"]) do
            if layout["indicators"][22] and layout["indicators"][22]["indicatorName"] == "targetedSpells" then
                if not F.TContains(layout["indicators"][22]["spells"], 332234) then -- 挥发精油
                    tinsert(layout["indicators"][22]["spells"], 332234)
                end
            end
        end
    end

    -- r97-release
    -- if CellDB["revise"] and dbRevision < 97 then
    --     if not CellDB["general"]["nickname"] then
    --         CellDB["general"]["nickname"] = {false}
    --     end
    -- end

    -- r98-release
    if CellDB["revise"] and dbRevision < 98 then
        -- add deathColor
        if not CellDB["appearance"]["deathColor"] then
            CellDB["appearance"]["deathColor"] = {false, {0.545, 0, 0}}
        end

        for _, layout in pairs(CellDB["layouts"]) do
            -- update frame level of aggro border
            if layout["indicators"][12] and layout["indicators"][12]["indicatorName"] == "aggroBorder" and layout["indicators"][12]["frameLevel"] == 1 then
                layout["indicators"][12]["frameLevel"] = 3
            end

            -- update roleTexture
            if layout["indicators"][5] and layout["indicators"][5]["indicatorName"] == "roleIcon" and not layout["indicators"][5]["roleTexture"] then
                layout["indicators"][5]["roleTexture"] = {}
                layout["indicators"][5]["roleTexture"][1] = layout["indicators"][5]["customTextures"][1] and "custom" or "default"
                layout["indicators"][5]["roleTexture"][2] = layout["indicators"][5]["customTextures"][2]
                layout["indicators"][5]["roleTexture"][3] = layout["indicators"][5]["customTextures"][3]
                layout["indicators"][5]["roleTexture"][4] = layout["indicators"][5]["customTextures"][4]

                layout["indicators"][5]["customTextures"] = nil
            end
        end
    end

    -- r99-release
    if CellDB["revise"] and dbRevision < 99 then
        -- remove old nickname
        CellDB["general"]["nickname"] = nil

        for _, layout in pairs(CellDB["layouts"]) do
            if layout["indicators"][1] and layout["indicators"][1]["indicatorName"] == "nameText" then
                -- add Frame Level to Name Text indicator
                if not layout["indicators"][1]["frameLevel"] then
                    layout["indicators"][1]["frameLevel"] = 1
                end
                -- update color
                if layout["indicators"][1]["nameColor"][1] == "Class Color" then
                    layout["indicators"][1]["nameColor"][1] = "class_color"
                elseif layout["indicators"][1]["nameColor"][1] == "Custom Color" then
                    layout["indicators"][1]["nameColor"][1] = "custom"
                end
            end
        end
    end

    -- r103-release
    if CellDB["revise"] and dbRevision < 103 then
        if type(CellDB["appearance"]["accentColor"]) ~= "table" then
            CellDB["appearance"]["accentColor"] = {"class_color", {1, 0.26667, 0.4}}
        end
    end

    -- r107-release
    if CellDB["revise"] and dbRevision < 107 then
        -- add season 4 debuffs
        if not F.TContains(CellDB["bigDebuffs"], 373391) then
            tinsert(CellDB["bigDebuffs"], 373391) -- 梦魇
        end
        if not F.TContains(CellDB["bigDebuffs"], 373429) then
            tinsert(CellDB["bigDebuffs"], 373429) -- 腐臭虫群
        end
        Cell.vars.bigDebuffs = F.ConvertTable(CellDB["bigDebuffs"])
    end

    -- r117-release
    if CellDB["revise"] and dbRevision < 117 then
        -- enable shield in WotLK
        if Cell.isCata then
            CellDB["appearance"]["shield"] = true
            CellDB["appearance"]["overshield"] = true
        end
    end

    -- r118-release
    if CellDB["revise"] and dbRevision < 118 then
        -- fix default value in Wrath Classic
        if Cell.isCata and CellDB["tools"]["marks"][2] == "both_h" then
            CellDB["tools"]["marks"][2] = "target_h"
        end

        -- add size
        if not CellDB["tools"]["buffTracker"][3] then
            if Cell.isRetail then
                CellDB["tools"]["buffTracker"][3] = 32
            else
                CellDB["tools"]["buffTracker"][3] = 27
            end
        end
    end

    -- r119-release
    if CellDB["revise"] and dbRevision < 119 then
        -- spotlight
        for _, layout in pairs(CellDB["layouts"]) do
            if not layout["spotlight"] then
                layout["spotlight"] = {false, {}, {}} -- enabled, units, position
            end
        end
    end

    -- r128-release
    if CellDB["revise"] and dbRevision < 128 then
        -- spotlight
        for _, layout in pairs(CellDB["layouts"]) do
            if layout["spotlight"] and #layout["spotlight"] ~= 5 then
                -- sizeEnabled
                layout["spotlight"][4] = false
                -- size
                layout["spotlight"][5] = {66, 46}
            end
        end
    end

    -- r129-release
    if CellDB["revise"] and dbRevision < 129 then
        if type(CellDB["general"]["hideBlizzard"]) == "boolean" then
            CellDB["general"]["hideBlizzardParty"] = CellDB["general"]["hideBlizzard"]
            CellDB["general"]["hideBlizzardRaid"] = CellDB["general"]["hideBlizzard"]
            CellDB["general"]["hideBlizzard"] = nil
        end

        if type(CellDB["appearance"]["useLibHealComm"]) ~= "boolean" then
            CellDB["appearance"]["useLibHealComm"] = false
        end
    end

    -- r132-release (merge r114 r115 r117)
    if CellDB["revise"] and dbRevision < 132 then
        local healthThresholdsIndex = Cell.defaults.indicatorIndices.healthThresholds
        local shieldBarIndex = Cell.defaults.indicatorIndices.shieldBar
        local dispelsIndex = Cell.defaults.indicatorIndices.dispels
        local consumablesIndex = Cell.defaults.indicatorIndices.consumables

        for _, layout in pairs(CellDB["layouts"]) do
            -- add healthThresholds
            if layout["indicators"][healthThresholdsIndex]["indicatorName"] ~= "healthThresholds" then
                tinsert(layout["indicators"], healthThresholdsIndex, {
                    ["name"] = "Health Thresholds",
                    ["indicatorName"] = "healthThresholds",
                    ["type"] = "built-in",
                    ["enabled"] = false,
                    ["thickness"] = 1,
                    ["thresholds"] = {
                        {0.35, {1, 0, 0, 1}},
                    },
                })
            end

            -- add ShieldBar back (r117)
            if layout["indicators"][shieldBarIndex]["indicatorName"] ~= "shieldBar" then
                tinsert(layout["indicators"], shieldBarIndex, {
                    ["name"] = "Shield Bar",
                    ["indicatorName"] = "shieldBar",
                    ["type"] = "built-in",
                    ["enabled"] = false,
                    ["position"] = {"BOTTOMLEFT", "BOTTOMLEFT", 0, 0},
                    ["frameLevel"] = 2,
                    ["height"] = 4,
                    ["color"] = {1, 1, 0, 1},
                })
            end

            -- add Consumables (r114)
            if not layout["indicators"][consumablesIndex] or layout["indicators"][consumablesIndex]["indicatorName"] ~= "consumables" then
                tinsert(layout["indicators"], consumablesIndex, {
                    ["name"] = "Consumables",
                    ["indicatorName"] = "consumables",
                    ["type"] = "built-in",
                    ["enabled"] = true,
                    ["speed"] = 1,
                })
            end

            -- add speed to Consumables (r115)
            if not layout["indicators"][consumablesIndex]["speed"] then
                layout["indicators"][consumablesIndex]["speed"] = 1
            end

            -- add highlightType to Dispels (r115)
            if not layout["indicators"][dispelsIndex]["highlightType"] then
                layout["indicators"][dispelsIndex]["highlightType"] = "gradient"
            end

            -- add showDispelTypeIcons to Dispels (r115)
            if type(layout["indicators"][dispelsIndex]["showDispelTypeIcons"]) ~= "boolean" then
                layout["indicators"][dispelsIndex]["showDispelTypeIcons"] = true
            end
        end
    end

    -- r134-release add SILLY raid pets
    if CellDB["revise"] and dbRevision < 134 then
        for _, layout in pairs(CellDB["layouts"]) do
            if not layout["pet"] then
                layout["pet"] = {CellDB["general"]["showPartyPets"], false, {}, layout["petSize"][1], {layout["petSize"][2], layout["petSize"][3]}} -- partyPetsEnabled, raidPetsEnabled, raidPetsPosition, sizeEnabled, size
                layout["petSize"] = nil
            end
        end
        CellDB["general"]["showPartyPets"] = nil
    end

    -- r137-release
    if CellDB["revise"] and dbRevision < 137 then
        if not strfind(CellDB["snippets"][0]["code"], "^%-%- snippets can be found") then
            CellDB["snippets"][0]["code"] = "-- snippets can be found at https://github.com/enderneko/Cell/tree/master/.snippets\n"..CellDB["snippets"][0]["code"]
        end
    end

    -- r138-release
    if CellDB["revise"] and dbRevision < 138 then
        if Cell.isRetail then
            -- 邪甲术
            if not CellDB["auraBlacklist"]["debuffs"][387847] then
                CellDB["auraBlacklist"]["debuffs"][387847] = { combat = true, ooc = true }
            end
        end

        for _, layout in pairs(CellDB["layouts"]) do
            if layout["spacing"] then
                layout["spacingX"] = layout["spacing"]
                layout["spacingY"] = layout["spacing"]
                layout["spacing"] = nil
            end
            if not layout["powerFilters"]["EVOKER"] then
                layout["powerFilters"]["EVOKER"] = {["DAMAGER"] = true, ["HEALER"] = true}
            end
        end
    end

    -- r139-release
    if CellDB["revise"] and dbRevision < 139 then
        if Cell.isRetail then
            -- 筋疲力尽
            if not CellDB["auraBlacklist"]["debuffs"][390435] then
                CellDB["auraBlacklist"]["debuffs"][390435] = { combat = true, ooc = true }
            end
        end
    end

    -- r146-release
    if CellDB["revise"] and dbRevision < 146 then
        if Cell.isRetail then
            -- add "Initials"
            for class, t in pairs(CellDB["clickCastings"]) do
                -- fix alwaysTargeting
                if not t["alwaysTargeting"] then
                    t["alwaysTargeting"] = {["common"] = "disabled"}
                end
                -- set up initial spec
                local specID = GetSpecializationInfoForClassID(F.GetClassID(class), 5)
                t["alwaysTargeting"][specID] = "disabled"
                t[specID] = {
                    {"type1", "target"},
                    {"type2", "togglemenu"},
                }
            end
        end
    end

    -- r147-release
    if CellDB["revise"] and dbRevision < 147 then
        if Cell.isRetail then
            for role, t in pairs(CellDB["layoutAutoSwitch"]) do
                if t["raid"] then
                    t["raid_outdoor"] = t["raid"]
                    t["raid_instance"] = t["raid"]
                    t["raid"] = nil
                end
                if t["mythic"] then
                    t["raid_mythic"] = t["mythic"]
                    t["mythic"] = nil
                end
            end
        end

        -- appearance
        if type(CellDB["appearance"]["healPrediction"]) == "boolean" then
            CellDB["appearance"]["healPrediction"] = {CellDB["appearance"]["healPrediction"], false, {1, 1, 1, 0.4}}
        end
        if type(CellDB["appearance"]["shield"]) == "boolean" then
            CellDB["appearance"]["shield"] = {CellDB["appearance"]["shield"], {1, 1, 1, 0.4}}
        end
        if type(CellDB["appearance"]["healAbsorb"]) == "boolean" then
            CellDB["appearance"]["healAbsorb"] = {CellDB["appearance"]["healAbsorb"], {1, 0.1, 0.1, 0.9}}
        end

        -- custom indicator
        for _, layout in pairs(CellDB["layouts"]) do
            for _, indicator in pairs(layout["indicators"]) do
                if indicator["type"] == "bar" then
                    if not indicator["orientation"] then indicator["orientation"] = "horizontal" end
                    if type(indicator["showStack"]) ~= "boolean" then
                        indicator["showStack"] = false
                        indicator["font"] = {"Cell ".._G.DEFAULT, 11, "Outline", 0, 0}
                    end
                elseif indicator["type"] == "rect" then
                    if type(indicator["showStack"]) ~= "boolean" then
                        indicator["showStack"] = false
                        indicator["font"] = {"Cell ".._G.DEFAULT, 11, "Outline", 0, 0}
                    end
                end
            end
        end
    end

    -- r148-release
    if CellDB["revise"] and charaDbRevision and charaDbRevision < 148 then
        for role, t in pairs(CellCharacterDB["layoutAutoSwitch"]) do
            if not t["raid_outdoor"] then
                t["raid_outdoor"] = t["raid25"]
            end
        end
    end

    -- r149-release
    if CellDB["revise"] and dbRevision < 149 then
        -- friendlyNPC -> npc
        for _, layout in pairs(CellDB["layouts"]) do
            if not layout["npc"] then
                -- rename
                layout["npc"] = layout["friendlyNPC"]
                layout["friendlyNPC"] = nil
                -- add sizeEnabled and size
                layout["npc"][4] = false
                layout["npc"][5] = {66, 46}
            end
        end
    end

    -- r150-release
    if CellDB["revise"] and dbRevision < 150 then
        local healthThresholds = Cell.defaults.indicatorIndices["healthThresholds"]
        local dispels = Cell.defaults.indicatorIndices["dispels"]
        local mitigation = Cell.defaults.indicatorIndices["tankActiveMitigation"]
        local aggroBar = Cell.defaults.indicatorIndices["aggroBar"]

        for _, layout in pairs(CellDB["layouts"]) do
            --! check healthThresholds AGAIN
            if layout["indicators"][healthThresholds]["indicatorName"] ~= "healthThresholds" then
                tinsert(layout["indicators"], healthThresholds, {
                    ["name"] = "Health Thresholds",
                    ["indicatorName"] = "healthThresholds",
                    ["type"] = "built-in",
                    ["enabled"] = false,
                    ["thickness"] = 1,
                    ["thresholds"] = {
                        {0.35, {1, 0, 0, 1}},
                    },
                })
            end
            -- add orientation to Dispels
            if layout["indicators"][dispels] and not layout["indicators"][dispels]["orientation"] then
                layout["indicators"][dispels]["orientation"] = "right-to-left"
            end
            -- update bars
            if Cell.isRetail and mitigation and layout["indicators"][mitigation] then
                layout["indicators"][mitigation]["size"][1] = layout["indicators"][mitigation]["size"][1] + 2
                layout["indicators"][mitigation]["size"][2] = layout["indicators"][mitigation]["size"][2] + 2
                if layout["indicators"][mitigation]["position"][3] == 10 and layout["indicators"][mitigation]["position"][4] == -1 then
                    layout["indicators"][mitigation]["position"][3] = 9
                    layout["indicators"][mitigation]["position"][4] = 0
                end
            end
            if layout["indicators"][aggroBar] then
                layout["indicators"][aggroBar]["size"][1] = layout["indicators"][aggroBar]["size"][1] + 2
                layout["indicators"][aggroBar]["size"][2] = layout["indicators"][aggroBar]["size"][2] + 2
                if layout["indicators"][aggroBar]["position"][3] == 1 and layout["indicators"][aggroBar]["position"][4] == 0 then
                    layout["indicators"][aggroBar]["position"][3] = 0
                    layout["indicators"][aggroBar]["position"][4] = -1
                end
            end
        end

        if Cell.isRetail then
            -- targetedSpells
            -- 红玉新生法池
            if not F.TContains(CellDB["targetedSpellsList"], 372858) then -- 灼热打击
                tinsert(CellDB["targetedSpellsList"], 372858)
            end
            -- 奈萨鲁斯
            if not F.TContains(CellDB["targetedSpellsList"], 374533) then -- 炽热挥舞
                tinsert(CellDB["targetedSpellsList"], 374533)
            end
            if not F.TContains(CellDB["targetedSpellsList"], 377018) then -- 熔火真金
                tinsert(CellDB["targetedSpellsList"], 377018)
            end
            -- 蕨皮山谷
            if not F.TContains(CellDB["targetedSpellsList"], 381444) then -- 野蛮冲撞
                tinsert(CellDB["targetedSpellsList"], 381444)
            end
            if not F.TContains(CellDB["targetedSpellsList"], 373912) then -- 腐朽打击
                tinsert(CellDB["targetedSpellsList"], 373912)
            end
            -- 英灵殿
            if not F.TContains(CellDB["targetedSpellsList"], 193092) then -- 放血扫击
                tinsert(CellDB["targetedSpellsList"], 193092)
            end

            -- debuffBlacklist (migrated to auraBlacklist)
            if not CellDB["auraBlacklist"]["debuffs"][213213] then -- 伪装
                CellDB["auraBlacklist"]["debuffs"][213213] = { combat = true, ooc = true }
            end

            -- bigDebuffs
            if not F.TContains(CellDB["bigDebuffs"], 240559) then -- 重伤
                tinsert(CellDB["bigDebuffs"], 240559)
            end
            if not F.TContains(CellDB["bigDebuffs"], 396369) then -- 闪电标记
                tinsert(CellDB["bigDebuffs"], 396369)
            end
            if not F.TContains(CellDB["bigDebuffs"], 396364) then -- 狂风标记
                tinsert(CellDB["bigDebuffs"], 396364)
            end
        end
    end

    -- r152-release
    if CellDB["revise"] and dbRevision < 152 then
        if Cell.isRetail then
            local found1, found2
            for _, t in pairs(CellDB["consumables"]) do
                if t[1] == 370511 then found1 = true end
                if t[1] == 371024 then found2 = true end
            end
            if not found1 then
                tinsert(CellDB["consumables"], {
                    370511, -- 振奋治疗药水
                    {"A", {1, 0.1, 0.1}},
                })
            end
            if not found2 then
                tinsert(CellDB["consumables"], {
                    371024, -- 元素强能药水
                    {"C3", {1, 1, 0}},
                })
            end
            Cell.vars.consumables = I.ConvertConsumables(CellDB["consumables"])

            -- 英灵殿
            if not F.TContains(CellDB["targetedSpellsList"], 193659) then -- 邪炽冲刺
                tinsert(CellDB["targetedSpellsList"], 193659)
            end
        end

        for _, layout in pairs(CellDB["layouts"]) do
            local nameText = Cell.defaults.indicatorIndices.healthText
            if layout["indicators"][nameText] and layout["indicators"][nameText]["indicatorName"] == "nameText" then
                if type(layout["indicators"][nameText]["hideFull"]) == "boolean" then
                    layout["indicators"][nameText]["hideIfEmptyOrFull"] = layout["indicators"][nameText]["hideFull"]
                    layout["indicators"][nameText]["hideFull"] = nil
                end
            end
        end
    end

    -- r153-release
    if CellDB["revise"] and dbRevision < 153 then
        if Cell.isRetail then
            -- targetedSpells
            -- 青龙寺
            if not F.TContains(CellDB["targetedSpellsList"], 106823) then -- 翔龙猛袭
                tinsert(CellDB["targetedSpellsList"], 106823)
            end
            if not F.TContains(CellDB["targetedSpellsList"], 106841) then -- 青龙猛袭
                tinsert(CellDB["targetedSpellsList"], 106841)
            end
            -- 群星庭院
            if not F.TContains(CellDB["targetedSpellsList"], 211473) then -- 暗影鞭笞
                tinsert(CellDB["targetedSpellsList"], 211473)
            end
            -- 英灵殿
            if not F.TContains(CellDB["targetedSpellsList"], 192018) then -- 光明之盾
                tinsert(CellDB["targetedSpellsList"], 192018)
            end
            -- 化身巨龙牢窟
            if not F.TContains(CellDB["targetedSpellsList"], 375870) then -- 致死石爪
                tinsert(CellDB["targetedSpellsList"], 375870)
            end
            if not F.TContains(CellDB["targetedSpellsList"], 395906) then -- 电化之颌
                tinsert(CellDB["targetedSpellsList"], 395906)
            end
            if not F.TContains(CellDB["targetedSpellsList"], 372158) then -- 破甲一击
                tinsert(CellDB["targetedSpellsList"], 372158)
            end
            if not F.TContains(CellDB["targetedSpellsList"], 372056) then -- 碾压
                tinsert(CellDB["targetedSpellsList"], 372056)
            end
            if not F.TContains(CellDB["targetedSpellsList"], 375580) then -- 西风猛击
                tinsert(CellDB["targetedSpellsList"], 375580)
            end
            if not F.TContains(CellDB["targetedSpellsList"], 376276) then -- 震荡猛击
                tinsert(CellDB["targetedSpellsList"], 376276)
            end
            -- 红玉新生法池
            if not F.TContains(CellDB["targetedSpellsList"], 381512) then -- 风暴猛击
                tinsert(CellDB["targetedSpellsList"], 381512)
            end
            -- 碧蓝魔馆
            if not F.TContains(CellDB["targetedSpellsList"], 374789) then -- 注能打击
                tinsert(CellDB["targetedSpellsList"], 374789)
            end
            if not F.TContains(CellDB["targetedSpellsList"], 372222) then -- 奥术顺劈
                tinsert(CellDB["targetedSpellsList"], 372222)
            end
            if not F.TContains(CellDB["targetedSpellsList"], 384978) then -- 巨龙打击
                tinsert(CellDB["targetedSpellsList"], 384978)
            end
            if not F.TContains(CellDB["targetedSpellsList"], 391136) then -- 肩部猛击
                tinsert(CellDB["targetedSpellsList"], 391136)
            end
            -- 诺库德阻击战
            if not F.TContains(CellDB["targetedSpellsList"], 376827) then -- 传导打击
                tinsert(CellDB["targetedSpellsList"], 376827)
            end
            if not F.TContains(CellDB["targetedSpellsList"], 376829) then -- 雷霆打击
                tinsert(CellDB["targetedSpellsList"], 376829)
            end
            if not F.TContains(CellDB["targetedSpellsList"], 375937) then -- 撕裂猛击
                tinsert(CellDB["targetedSpellsList"], 375937)
            end
            if not F.TContains(CellDB["targetedSpellsList"], 375929) then -- 野蛮打击
                tinsert(CellDB["targetedSpellsList"], 375929)
            end

            Cell.vars.targetedSpellsList = F.ConvertTable(CellDB["targetedSpellsList"])
        end
    end

    -- r154-release
    if CellDB["revise"] and dbRevision < 154 then
        if Cell.isRetail then
            -- 诺库德阻击战
            if not F.TContains(CellDB["targetedSpellsList"], 376644) then -- 钢铁之矛
                tinsert(CellDB["targetedSpellsList"], 376644)
            end
            if not F.TContains(CellDB["targetedSpellsList"], 376865) then -- 静电之矛
                tinsert(CellDB["targetedSpellsList"], 376865)
            end
            if not F.TContains(CellDB["targetedSpellsList"], 382836) then -- 残杀
                tinsert(CellDB["targetedSpellsList"], 382836)
            end
            -- 英灵殿
            if not F.TContains(CellDB["targetedSpellsList"], 196838) then -- 血之气息
                tinsert(CellDB["targetedSpellsList"], 196838)
            end
        end
    end

    -- r156-release
    if CellDB["revise"] and dbRevision < 156 then
        if CellDB["customDefensives"] then
            CellDB["defensives"]["custom"] = CellDB["customDefensives"]
            CellDB["customDefensives"] = nil
        end
        if CellDB["customExternals"] then
            CellDB["externals"]["custom"] = CellDB["customExternals"]
            CellDB["customExternals"] = nil
        end
    end

    -- r158-release
    if CellDB["revise"] and dbRevision < 158 then
        --! Missing Buffs indicator only works on Retail
        --! because it's difficult to check Blessings on Wrath
        if Cell.isRetail then
            local index = Cell.defaults.indicatorIndices.missingBuffs
            for _, layout in pairs(CellDB["layouts"]) do
                if not layout["indicators"][index] or layout["indicators"][index]["indicatorName"] ~= "missingBuffs" then
                    tinsert(layout.indicators, index, {
                        ["name"] = "Missing Buffs",
                        ["indicatorName"] = "missingBuffs",
                        ["type"] = "built-in",
                        ["enabled"] = false,
                        -- ["trackByName"] = Cell.isCata,
                        ["position"] = {"BOTTOMRIGHT", "BOTTOMRIGHT", 0, 4},
                        ["frameLevel"] = 10,
                        ["size"] = {13, 13},
                        ["num"] = 3,
                        ["orientation"] = "right-to-left",
                    })
                end
            end
        end
    end

    -- r162-release
    if CellDB["revise"] and dbRevision < 162 then
        if type(CellDB["general"]["sortPartyByRole"]) == "boolean" then
            for _, layout in pairs(CellDB["layouts"]) do
                layout["sortByRole"] = CellDB["general"]["sortPartyByRole"]
            end
            CellDB["general"]["sortPartyByRole"] = nil
        end
    end

    -- r163-release
    if CellDB["revise"] and dbRevision < 163 then
        if type(CellDB["appearance"]["strata"]) ~= "string" then
            CellDB["appearance"]["strata"] = "MEDIUM"
        end
    end

    -- r164-release
    if CellDB["revise"] and dbRevision < 164 then
        for class, t in pairs(CellDB["clickCastings"]) do
            if type(t["smartResurrection"]) ~= "string" then
                t["smartResurrection"] = "disabled"
            end
        end
    end

    -- r168-release
    if CellDB["revise"] and dbRevision < 168 then
        if Cell.isRetail then
            -- targetedSpells
            -- 亚贝鲁斯，焰影熔炉
            if not F.TContains(CellDB["targetedSpellsList"], 401022) then -- 灾祸掠击
                tinsert(CellDB["targetedSpellsList"], 401022)
            end
            if not F.TContains(CellDB["targetedSpellsList"], 407790) then -- 身影碎离
                tinsert(CellDB["targetedSpellsList"], 407790)
            end
        end
    end

    -- r169-release
    if CellDB["revise"] and dbRevision < 169 then
        if Cell.isRetail then
            local privateAuras = Cell.defaults.indicatorIndices["privateAuras"]

            for _, layout in pairs(CellDB["layouts"]) do
                if layout["indicators"][privateAuras]["indicatorName"] ~= "privateAuras" then
                    tinsert(layout["indicators"], privateAuras, {
                        ["name"] = "Private Auras",
                        ["indicatorName"] = "privateAuras",
                        ["type"] = "built-in",
                        ["enabled"] = true,
                        ["position"] = {"TOP", "TOP", 0, 3},
                        ["frameLevel"] = 25,
                        ["size"] = {18, 18},
                        ["privateAuraOptions"] = {true, false},
                    })
                end
            end
        end
    end

    -- r170-release
    if CellDB["revise"] and dbRevision < 170 then
        if not strfind(CellDB["snippets"][0]["code"], "CELL_NICKTAG_ENABLED") then
            CellDB["snippets"][0]["code"] = CellDB["snippets"][0]["code"].."\n\n-- Use nicknames from Details! Damage Meter (boolean, NickTag-1.0 library)\nCELL_NICKTAG_ENABLED = false"
        end

        if Cell.isCata then
            local index = Cell.defaults.indicatorIndices.missingBuffs
            for _, layout in pairs(CellDB["layouts"]) do
                if not layout["indicators"][index] or layout["indicators"][index]["indicatorName"] ~= "missingBuffs" then
                    tinsert(layout.indicators, index, {
                        ["name"] = "Missing Buffs",
                        ["indicatorName"] = "missingBuffs",
                        ["type"] = "built-in",
                        ["enabled"] = false,
                        ["buffByMe"] = false,
                        ["position"] = {"BOTTOMRIGHT", "BOTTOMRIGHT", 0, 4},
                        ["frameLevel"] = 10,
                        ["size"] = {13, 13},
                        ["num"] = 3,
                        ["orientation"] = "right-to-left",
                    })
                end
            end
        end
    end

    -- r171-release
    if CellDB["revise"] and dbRevision < 171 then
        if not strfind(CellDB["snippets"][0]["code"], "CELL_DISPEL_EVOKER_CAUTERIZING_FLAME") then
            CellDB["snippets"][0]["code"] = CellDB["snippets"][0]["code"].."\n\n-- Add Evoker spell Cauterizing Flame into dispel checker (boolean)\nCELL_DISPEL_EVOKER_CAUTERIZING_FLAME = false"
        end
    end

    -- r173-release
    if CellDB["revise"] and dbRevision < 173 then
        local leaderIcon = Cell.defaults.indicatorIndices["leaderIcon"]

        for _, layout in pairs(CellDB["layouts"]) do
            if type(layout["indicators"][leaderIcon]["hideInCombat"]) ~= "boolean" then
                layout["indicators"][leaderIcon]["hideInCombat"] = true
            end
        end
    end

    -- r174-release
    if CellDB["revise"] and dbRevision < 174 then
        for _, layout in pairs(CellDB["layouts"]) do
            for _, indicator in pairs(layout["indicators"]) do
                local name = indicator["indicatorName"]
                local type = indicator["type"]
                local font = indicator["font"]

                if font and #font == 5 then
                    if name == "debuffs" or name == "raidDebuffs" or name == "externalCooldowns" or name == "defensiveCooldowns" or name == "allCooldowns" or type == "icon" or type == "icons" then
                        indicator["font"] = {
                            {font[1], font[2], font[3], "TOPRIGHT", font[4], font[5], {1, 1, 1}}, -- stackFont
                            {font[1], font[2], font[3], "BOTTOMRIGHT", font[4], -font[5], {1, 1, 1}}, -- durationFont
                        }

                    elseif name == "targetedSpells" then
                        indicator["font"] = {font[1], font[2], font[3], "TOPRIGHT", font[4], font[5], {1, 1, 1}}

                    elseif type == "bar" or type == "rect" then
                        indicator["font"] = {font[1], font[2], font[3], "CENTER", font[4], font[5], {1, 1, 1}}
                    end
                end
            end
        end
    end

    -- r176-release
    if CellDB["revise"] and dbRevision < 176 then
        -- full hp color
        if type(CellDB["appearance"]["fullColor"]) ~= "table" then
            CellDB["appearance"]["fullColor"] = {false, {0.2, 0.2, 0.2}}
        end
    end

    -- r177-release
    if CellDB["revise"] and dbRevision < 177 then
        if Cell.isRetail then
            --! evoker Augmentation 1473
            if CellDB["clickCastings"]["EVOKER"] then
                if not CellDB["clickCastings"]["EVOKER"][1473] then
                    CellDB["clickCastings"]["EVOKER"]["alwaysTargeting"][1473] = "disabled"
                    CellDB["clickCastings"]["EVOKER"][1473] = {
                        {"type1", "target"},
                        {"type2", "togglemenu"},
                        {"type-shiftR", "spell", 361227},
                    }
                end
            end
        end
    end

    -- r178-release
    if CellDB["revise"] and dbRevision < 178 then
        if Cell.isCata then
            for _, layout in pairs(CellDB["layouts"]) do
                local index = Cell.defaults.indicatorIndices.powerWordShield
                if layout["indicators"][index]["indicatorName"] ~= "powerWordShield" then
                    tinsert(layout["indicators"], index, {
                        ["name"] = "PW:S",
                        ["indicatorName"] = "powerWordShield",
                        ["type"] = "built-in",
                        ["enabled"] = false,
                        ["position"] = {"CENTER", "BOTTOMRIGHT", -7, 7},
                        ["frameLevel"] = 10,
                        ["size"] = {20, 20},
                        ["shieldByMe"] = true,
                    })
                end
            end
        end
    end

    -- r181-release
    if CellDB["revise"] and dbRevision < 181 then
        if Cell.isCata then
            for _, layout in pairs(CellDB["layouts"]) do
                local index = Cell.defaults.indicatorIndices.powerWordShield
                if type(layout["indicators"][index]["shape"]) ~= "string" then
                    layout["indicators"][index]["shape"] = "circle"
                end
            end
        end
    end

    -- r182-release
    if CellDB["revise"] and dbRevision < 182 then
        if Cell.isCata then
            if CellDB["clickCastings"] and CellDB["clickCastings"][Cell.vars.playerClass] then
                if not CellCharacterDB["clickCastings"]["processed"] then
                    CellCharacterDB["clickCastings"] = CellDB["clickCastings"][Cell.vars.playerClass]
                    Cell.vars.clickCastings = CellCharacterDB["clickCastings"]
                    -- flag as processed
                    CellCharacterDB["clickCastings"]["processed"] = true
                end
            end
        end

        for _, layout in pairs(CellDB["layouts"]) do
            if not layout["main"] then
                layout["main"] = {
                    ["sortByRole"] = layout["sortByRole"],
                    ["hideSelf"] = layout["hideSelf"],
                    ["size"] = layout["size"],
                    ["position"] = layout["position"],
                    ["powerSize"] = layout["powerSize"],
                    ["orientation"] = layout["orientation"],
                    ["anchor"] = layout["anchor"],
                    ["spacingX"] = layout["spacingX"],
                    ["spacingY"] = layout["spacingY"],
                    ["columns"] = layout["columns"],
                    ["rows"] = layout["rows"],
                    ["groupSpacing"] = layout["groupSpacing"],
                }

                layout["pet"] = {
                    ["partyEnabled"] = layout["pet"][1],
                    ["raidEnabled"] = layout["pet"][2],
                    ["sameSizeAsMain"] = not layout["pet"][4],
                    ["sameArrangementAsMain"] = true,
                    ["size"] = layout["pet"][5],
                    ["position"] = layout["pet"][3],
                    ["powerSize"] = layout["powerSize"],
                    ["orientation"] = layout["orientation"],
                    ["anchor"] = layout["anchor"],
                    ["spacingX"] = layout["spacingX"],
                    ["spacingY"] = layout["spacingY"],
                }

                layout["npc"] = {
                    ["enabled"] = layout["npc"][1],
                    ["separate"] = layout["npc"][2],
                    ["sameSizeAsMain"] = not layout["npc"][4],
                    ["sameArrangementAsMain"] = true,
                    ["size"] = layout["npc"][5],
                    ["position"] = layout["npc"][3],
                    ["powerSize"] = layout["powerSize"],
                    ["orientation"] = layout["orientation"],
                    ["anchor"] = layout["anchor"],
                    ["spacingX"] = layout["spacingX"],
                    ["spacingY"] = layout["spacingY"],
                }

                layout["spotlight"] = {
                    ["enabled"] = layout["spotlight"][1],
                    ["units"] = layout["spotlight"][2],
                    ["sameSizeAsMain"] = not layout["spotlight"][4],
                    ["sameArrangementAsMain"] = true,
                    ["size"] = layout["spotlight"][5],
                    ["position"] = layout["spotlight"][3],
                    ["powerSize"] = layout["powerSize"],
                    ["orientation"] = layout["orientation"],
                    ["anchor"] = layout["anchor"],
                    ["spacingX"] = layout["spacingX"],
                    ["spacingY"] = layout["spacingY"],
                }
            end

            layout["size"] = nil
            layout["position"] = nil
            layout["powerSize"] = nil
            layout["spacingX"] = nil
            layout["spacingY"] = nil
            layout["orientation"] = nil
            layout["anchor"] = nil
            layout["columns"] = nil
            layout["rows"] = nil
            layout["groupSpacing"] = nil
            layout["sortByRole"] = nil
            layout["hideSelf"] = nil
        end
    end

    -- r186-release
    if CellDB["revise"] and dbRevision < 186 then
        if CellDB["glows"] then
            CellDB["spellRequest"] = CellDB["glows"]["spellRequest"]
            CellDB["dispelRequest"] = CellDB["glows"]["dispelRequest"]
            CellDB["glows"] = nil

            CellDB["spellRequest"]["sharedIconOptions"] = {
                "beat", -- [1] animation
                27, -- [2] size
                "BOTTOMRIGHT", -- [3] anchor
                "BOTTOMRIGHT", -- [4] anchorTo
                0, -- [5] x
                0, -- [6] y
            }

            for _, t in pairs(CellDB["spellRequest"]["spells"]) do
                t["type"] = "icon"
                t["icon"] = select(2, F.GetSpellInfo(t["spellId"]))
                t["iconColor"] = t["glowOptions"][2][1]
            end

            CellDB["dispelRequest"]["textOptions"] = {
                "A",
                {1, 0, 0, 1}, -- [1] color
                32, -- [2] size
                "TOPLEFT", -- [3] anchor
                "TOPLEFT", -- [4] anchorTo
                -1, -- [5] x
                5, -- [6] y
            }

            CellDB["dispelRequest"]["type"] = "text"
        end

        if Cell.isCata then
            CellCharacterDB["clickCastings"]["class"] = Cell.vars.playerClass
        end
    end

    -- r187-release
    if CellDB["revise"] and dbRevision < 187 then
        if type(CellDB["dispelRequest"]["textOptions"][1]) ~= "string" then
            tinsert(CellDB["dispelRequest"]["textOptions"][1], 1, "A")
        end

        if Cell.isRetail and type(CellDB["quickCast"]) == "table" then
            for class, classTbl in pairs(CellDB["quickCast"]) do
                for spec, specTbl in pairs(classTbl) do
                    if not specTbl["glowBuffsColor"] then
                        specTbl["glowBuffsColor"] = {1, 1, 0, 1}
                    end
                    if not specTbl["glowCasts"] then
                        specTbl["glowCasts"] = {}
                        specTbl["glowCastsColor"] = {1, 0, 1, 1}
                    end
                end
            end
        end
    end

    -- r188-release
    if CellDB["revise"] and dbRevision < 188 then
        if Cell.isRetail and type(CellDB["quickCast"]) == "table" then
            for class, classTbl in pairs(CellDB["quickCast"]) do
                for spec, specTbl in pairs(classTbl) do
                    if strfind(specTbl["orientation"], "^vertical") or strfind(specTbl["orientation"], "^horizontal") then
                        specTbl["orientation"] = specTbl["orientation"]:gsub("^vertical%-", "")
                        specTbl["orientation"] = specTbl["orientation"]:gsub("^horizontal%-", "")
                    end
                end
            end
        end
    end

    -- r190-beta
    if CellDB["revise"] and dbRevision < 190 then
        if not strfind(CellDB["snippets"][0]["code"], "CELL_TOOLTIP_REMOVE_RAID_SETUP_DETAILS") then
            CellDB["snippets"][0]["code"] = CellDB["snippets"][0]["code"].."\n\n-- remove raid setup details from the tooltip of the Raid button (boolean)\nCELL_TOOLTIP_REMOVE_RAID_SETUP_DETAILS = false"
        end

        if Cell.isRetail then
            for _, layout in pairs(CellDB["layouts"]) do
                local index = Cell.defaults.indicatorIndices.crowdControls
                if layout["indicators"][index]["indicatorName"] ~= "crowdControls" then
                    tinsert(layout["indicators"], index, {
                        ["name"] = "Crowd Controls",
                        ["indicatorName"] = "crowdControls",
                        ["type"] = "built-in",
                        ["enabled"] = false,
                        ["position"] = {"CENTER", "CENTER", 0, 0},
                        ["frameLevel"] = 20,
                        ["size"] = {22, 22},
                        ["border"] = 2,
                        ["num"] = 3,
                        ["font"] = {
                            {"Cell ".._G.DEFAULT, 11, "Outline", "TOPRIGHT", 2, 1, {1, 1, 1}},
                            {"Cell ".._G.DEFAULT, 11, "Outline", "BOTTOMRIGHT", 2, -1, {1, 1, 1}},
                        },
                        ["orientation"] = "left-to-right",
                    })
                end
            end
        end
    end

    -- r195-release
    if CellDB["revise"] and dbRevision < 195 then
        if not strfind(CellDB["snippets"][0]["code"], "CELL_BORDER_SIZE") then
            CellDB["snippets"][0]["code"] = CellDB["snippets"][0]["code"].."\n\n-- border thickness: unit button and icon (number)\nCELL_BORDER_SIZE = 1"
        end

        local filters

        if Cell.isRetail then
            filters = {
                ["PWF"] = true,
                ["MotW"] = true,
                ["AB"] = true,
                ["BS"] = true,
                ["BotB"] = true,
            }
        else
            filters = {
                ["PWF"] = true,
                ["DS"] = true,
                ["SP"] = true,
                ["AB"] = true,
                ["MotW"] = true,
                ["PALADIN"] = true,
                ["WARRIOR"] = true,
            }
        end

        for _, layout in pairs(CellDB["layouts"]) do
            local index = Cell.defaults.indicatorIndices.missingBuffs
            if type(layout["indicators"][index]["filters"]) ~= "table" then
                layout["indicators"][index]["filters"] = F.Copy(filters)
                layout["indicators"][index]["filters"]["buffByMe"] = layout["indicators"][index]["buffByMe"]
                layout["indicators"][index]["buffByMe"] = nil
            end
        end
    end

    -- r196-release
    if CellDB["revise"] and dbRevision < 196 then
        if not strfind(CellDB["snippets"][0]["code"], "CELL_BORDER_COLOR") then
            CellDB["snippets"][0]["code"] = CellDB["snippets"][0]["code"].."\n\n-- unit button border color ({r, g, b, a}, number: 0-1)\nCELL_BORDER_COLOR = {0, 0, 0, 1}"
        end
    end

    -- r197-release
    if CellDB["revise"] and dbRevision < 197 then
        if Cell.isRetail then
            for c, ct in pairs(CellDB["quickCast"]) do
                for s, st in pairs(ct) do
                    if type(st["spacing"]) == "number" then
                        st["spacingX"] = st["spacing"]
                        st["spacingY"] = st["spacing"]
                        st["spacing"] = nil
                        st["lines"] = 6
                    end
                end
            end
        end

        if type(CellDB["tools"]["marks"][2]) ~= "boolean" then
            tinsert(CellDB["tools"]["marks"], 2, false)
        end
    end

    -- r198-release
    -- if CellDB["revise"] and dbRevision < 198 then
    --     for _, layout in pairs(CellDB["layouts"]) do
    --         local index = Cell.defaults.indicatorIndices.targetCounter
    --         if type(layout["indicators"][index]["filters"]) ~= "table" then
    --             layout["indicators"][index]["filters"] = {
    --                 ["outdoor"] = false,
    --                 ["pve"] = false,
    --                 ["pvp"] = true,
    --             }
    --         end
    --     end
    -- end

    -- r199-release
    if CellDB["revise"] and dbRevision < 199 then
        if not strfind(CellDB["snippets"][0]["code"], "CELL_SHOW_RAID_PET_OWNER_NAME") then
            CellDB["snippets"][0]["code"] = CellDB["snippets"][0]["code"].."\n\n-- show raid pet owner name (\"VEHICLE\", \"NAME\", nil)\nCELL_SHOW_RAID_PET_OWNER_NAME = nil"
        end

        for _, layout in pairs(CellDB["layouts"]) do
            for i, t in ipairs(layout["indicators"]) do
                if type(t["castByMe"]) == "boolean" then
                    t["castBy"] = t["castByMe"] and "me" or "anyone"
                    t["castByMe"] = nil
                end
            end
        end
    end

    -- r200-release
    if CellDB["revise"] and dbRevision < 200 then
        if #CellDB["tools"]["buffTracker"] ~= 4 then
            -- move position from 2 to 4
            CellDB["tools"]["buffTracker"][4] = CellDB["tools"]["buffTracker"][2]
            -- add orientation
            CellDB["tools"]["buffTracker"][2] = "left-to-right"
        end
        if #CellDB["tools"]["readyAndPull"] ~= 4 then
            -- add style
            tinsert(CellDB["tools"]["readyAndPull"], 2, "text_button")
        end
    end

    -- r201-release
    if CellDB["revise"] and dbRevision < 201 then
        if Cell.isRetail then
            -- 阿梅达希尔，梦境之愿
            if not F.TContains(CellDB["targetedSpellsList"], 418637) then -- 狂怒冲锋
                tinsert(CellDB["targetedSpellsList"], 418637)
            end
        end
    end

    -- r202-release
    -- if CellDB["revise"] and dbRevision < 202 then
    --     -- custom indicator
    --     for _, layout in pairs(CellDB["layouts"]) do
    --         for _, indicator in pairs(layout["indicators"]) do
    --             if indicator["type"] == "icon" or indicator["type"] == "icons" then
    --                 if type(indicator["showStack"]) ~= "boolean" then
    --                     indicator["showStack"] = true
    --                 end
    --             end
    --         end
    --     end
    -- end

    -- r203-release
    if CellDB["revise"] and dbRevision < 203 then
        for _, layout in pairs(CellDB["layouts"]) do
            for i, t in pairs(layout["indicators"]) do
                if t["indicatorName"] == "targetCounter" then
                    if type(t["filters"]) ~= "table" then
                        t["filters"] = {
                            ["outdoor"] = false,
                            ["pve"] = false,
                            ["pvp"] = true,
                        }
                    end
                    break
                end
            end
        end
    end

    -- r205-release
    if CellDB["revise"] and dbRevision < 205 then
        for _, layout in pairs(CellDB["layouts"]) do
            for i, t in pairs(layout["indicators"]) do
                if t["indicatorName"] == "aggroBorder" then
                    if t["frameLevel"] == 3 then
                        t["frameLevel"] = 7
                    end
                    break
                end
            end
        end

        if not CellDB["general"]["framePriority"] then
            CellDB["general"]["framePriority"] = "normal_spotlight"
        end
    end

    -- r206-release
    if CellDB["revise"] and dbRevision < 206 then
        for _, layout in pairs(CellDB["layouts"]) do
            for _, t in pairs(layout["indicators"]) do
                -- fix showStack for custom indicators
                if t["type"] == "icon" or t["type"] == "icons" then
                    if type(t["showStack"]) ~= "boolean" then
                        t["showStack"] = true
                    end
                end

                if t["indicatorName"] == "statusText" then
                    -- add showTimer for statusText
                    if type(t["showTimer"]) ~= "boolean" then
                        t["showTimer"] = true
                    end
                    -- add showBackground for statusText
                    if type(t["showBackground"]) ~= "boolean" then
                        t["showBackground"] = true
                    end
                end

                if t["indicatorName"] == "nameText" then
                    -- swap en/non-en length for name text
                    if t["textWidth"][1] == "length" then
                        if not t["textWidth"][3] then -- en cilents
                            t["textWidth"][3] = 3
                        else -- aisan cilents
                            local temp = t["textWidth"][2]
                            t["textWidth"][2] = t["textWidth"][3]
                            t["textWidth"][3] = temp
                        end
                    end
                end
            end
        end

        if CellDB["general"]["framePriority"] == "normal_spotlight" then
            CellDB["general"]["framePriority"] = "normal_spotlight_quickassist"
        elseif CellDB["general"]["framePriority"] == "spotlight_normal" then
            CellDB["general"]["framePriority"] = "spotlight_normal_quickassist"
        end
    end

    -- r207-release
    if CellDB["revise"] and dbRevision < 207 then
        if Cell.isRetail then
            for spec, t in pairs(CellDB["quickAssist"]) do
                -- clickCastings -> buffs
                if not t["spells"]["mine"]["buffs"] then
                    t["spells"]["mine"]["buffs"] = t["spells"]["mine"]["clickCastings"]
                    t["spells"]["mine"]["clickCastings"] = nil
                    for _, st in pairs(t["spells"]["mine"]["buffs"]) do
                        if st[1] == -1 then st[1] = 0 end
                        tinsert(st, 2, "icon")
                    end
                end
                -- add bar options
                if not t["spells"]["mine"]["bar"] then
                    t["spells"]["mine"]["bar"] = {
                        ["position"] = {"TOPRIGHT", "BOTTOMRIGHT", 0, 1},
                        ["orientation"] = "top-to-bottom",
                        ["size"] = {75, 4},
                    }
                end
                -- add glow options
                if not t["spells"]["offensives"]["glow"] then
                    t["spells"]["offensives"]["glow"] = {
                        ["fadeOut"] = false,
                        ["options"] = {"None", {0.95,0.95,0.32,1}},
                    }
                end
                -- add filters
                if not t["layout"]["filters"] then
                    t["layout"]["filters"] = {
                        t["layout"]["filter"],
                        {"role", {["TANK"] = false, ["HEALER"] = false, ["DAMAGER"] = true}, false},
                        {"role", {["TANK"] = false, ["HEALER"] = false, ["DAMAGER"] = true}, false},
                        {"role", {["TANK"] = false, ["HEALER"] = false, ["DAMAGER"] = true}, false},
                        {"role", {["TANK"] = false, ["HEALER"] = false, ["DAMAGER"] = true}, false},
                        ["active"] = 1,
                    }
                    t["layout"]["filter"] = nil
                end
            end
        end
    end

    -- r209-release
    if CellDB["revise"] and dbRevision < 209 then
        -- add change-over-time to custom Color indicator
        for _, layout in pairs(CellDB["layouts"]) do
            for _, indicator in pairs(layout["indicators"]) do
                if indicator["type"] == "color" and #indicator["colors"] ~= 6 then
                    indicator["colors"][4] = {0,1,0} -- normal
                    indicator["colors"][5] = {1,1,0,0.5} -- percent
                    indicator["colors"][6] = {1,0,0,3} -- second
                end
            end
        end
    end

    -- r210-release
    if CellDB["revise"] and dbRevision < 210 then
        if not CellDB["debuffTypeColor"]["Bleed"] then
            CellDB["debuffTypeColor"]["Bleed"] = {r=1, g=0.2, b=0.6}
        end
    end

    -- r213-release
    if CellDB["revise"] and dbRevision < 213 then
        if Cell.isRetail then
            for spec, t in pairs(CellDB["quickAssist"]) do
                if not t["filters"] then
                    t["filters"] = t["layout"]["filters"]
                    t["filters"]["active"] = nil
                    t["filters"][6] = F.Copy(t["filters"][5])
                    t["filters"][7] = F.Copy(t["filters"][5])
                    t["layout"]["filters"] = nil
                end
                if not t["filterAutoSwitch"] then
                    t["filterAutoSwitch"] = {
                        ["party"] = 1,
                        ["raid"] = 1,
                        ["mythic"] = 1,
                        ["arena"] = 1,
                        ["battleground"] = 1,
                    }
                end
                for _, ft in pairs(t["filters"]) do
                    if ft[1] == "name" then
                        ft[3] = false
                    end
                end
            end
        end
    end

    -- r215-release
    if CellDB["revise"] and dbRevision < 215 then
        for _, layout in pairs(CellDB["layouts"]) do
            for i, t in pairs(layout["indicators"]) do
                -- add color for tankActiveMitigation
                if t["indicatorName"] == "tankActiveMitigation" then
                    if type(t["color"]) ~= "table" then
                        t["color"] = {"class_color", {0.25, 1, 0}}
                    end
                end

                -- rename nameColor to color
                if t["indicatorName"] == "nameText" then
                    if type(t["color"]) ~= "table" then
                        t["color"] = t["nameColor"]
                        if t["color"][1] == "custom" then
                            t["color"][1] = "custom_color"
                        end
                        t["nameColor"] = nil
                    end
                end
            end
        end

        -- set alwaysUpdateDebuffs default to true
        -- if not CellDB["general"]["alwaysUpdateDebuffs"] then
        --     CellDB["general"]["alwaysUpdateDebuffs"] = true
        -- end
    end

    -- r217-release
    if CellDB["revise"] and dbRevision < 217 then
        for _, layout in pairs(CellDB["layouts"]) do
            for _, i in pairs(layout["indicators"]) do
                if i.indicatorName == "externalCooldowns" or i.indicatorName == "defensiveCooldowns" or i.indicatorName == "allCooldowns" or i.indicatorName == "debuffs"
                    or i.type == "icon" or i.type == "icons" then

                    -- add showAnimation option
                    if type(i.showAnimation) ~= "boolean" then
                        i.showAnimation = true
                    end

                    -- update showDuration
                    if i.showDuration == 0 then
                        i.showDuration = true
                    end
                end
            end
        end

        if Cell.isRetail then
            for spec, t in pairs(CellDB["quickAssist"]) do
                -- update showDuration
                if t["spells"]["mine"]["icon"]["showDuration"] == 0 then
                    t["spells"]["mine"]["icon"]["showDuration"] = true
                end
                if t["spells"]["offensives"]["icon"]["showDuration"] == 0 then
                    t["spells"]["offensives"]["icon"]["showDuration"] = true
                end
                -- add showAnimation
                if type(t["spells"]["mine"]["icon"]["showAnimation"]) ~= "boolean" then
                    t["spells"]["mine"]["icon"]["showAnimation"] = true
                end
                if type(t["spells"]["offensives"]["icon"]["showAnimation"]) ~= "boolean" then
                    t["spells"]["offensives"]["icon"]["showAnimation"] = true
                end
            end
        end
    end

    -- r218-release
    if CellDB["revise"] and dbRevision < 218 then
        for _, layout in pairs(CellDB["layouts"]) do
            -- fix role order option
            if not layout["main"]["roleOrder"] then
                layout["main"]["roleOrder"] = {"TANK", "HEALER", "DAMAGER"}
            end
        end
    end

    -- r219-release
    if CellDB["revise"] and dbRevision < 219 then
        if not CellDB["appearance"]["gradientColors"] then
            CellDB["appearance"]["gradientColors"] = {{1,0,0}, {1,0.7,0}, {0.7,1,0}}
        end
    end

    -- r221-release
    if CellDB["revise"] and dbRevision < 221 then
        for _, layout in pairs(CellDB["layouts"]) do
            for _, i in pairs(layout["indicators"]) do
                if i.type == "icons" then
                    if not i.numPerLine then
                        i.numPerLine = i.num
                    end
                elseif i.type == "bar" then
                    if #i.colors ~= 4 then
                        tinsert(i.colors, {0.07,0.07,0.07,0.9})
                        tinsert(i.colors[2], 1, true)
                        tinsert(i.colors[3], 1, true)
                    end
                end
            end
        end
    end

    -- r222-release
    if CellDB["revise"] and dbRevision < 222 then
        for _, layout in pairs(CellDB["layouts"]) do
            -- add maxColumns, unitsPerColumn
            if not layout["main"]["maxColumns"] then
                if layout["main"]["orientation"] == "vertical" then
                    layout["main"]["maxColumns"] = layout["main"]["columns"]
                else
                    layout["main"]["maxColumns"] = layout["main"]["rows"]
                end
                layout["main"]["columns"] = nil
                layout["main"]["rows"] = nil
            end
            if not layout["main"]["unitsPerColumn"] then
                layout["main"]["unitsPerColumn"] = 5
            end

            -- update text/rect color
            for _, i in pairs(layout["indicators"]) do
                if i.type == "text" or i.type == "rect" then
                    if #i.colors[2] ~= 5 then
                        tinsert(i.colors[2], 1, true)
                        tinsert(i.colors[3], 1, true)
                    end
                end
            end
        end

        -- update layoutAutoSwitch
        if Cell.isRetail then
            if not CellDB["layoutAutoSwitch"]["role"] then
                CellDB["layoutAutoSwitch"]["role"] = {
                    ["TANK"] = CellDB["layoutAutoSwitch"]["TANK"],
                    ["HEALER"] = CellDB["layoutAutoSwitch"]["HEALER"],
                    ["DAMAGER"] = CellDB["layoutAutoSwitch"]["DAMAGER"],
                }
                F.RemoveElementsExceptKeys(CellDB["layoutAutoSwitch"], "role", Cell.vars.playerClass)
            end
        end
    end

    -- r223-release
    if CellDB["revise"] and dbRevision < 223 then
        -- debuffBlacklist → auraBlacklist.debuffs
        if Cell.isRetail then
            if not CellDB["auraBlacklist"]["debuffs"][89798] then -- 大冒险家奖励
                CellDB["auraBlacklist"]["debuffs"][89798] = { combat = true, ooc = true }
            end
        else
            if not F.TContains(CellDB["debuffBlacklist"], 89798) then -- 大冒险家奖励
                tinsert(CellDB["debuffBlacklist"], 89798)
                Cell.vars.debuffBlacklist = F.ConvertTable(CellDB["debuffBlacklist"])
            end
        end
    end

    -- r224-release
    if CellDB["revise"] and dbRevision < 224 then
        for _, layout in pairs(CellDB["layouts"]) do
            for i, t in pairs(layout["indicators"]) do
                -- update health text color option
                if t["indicatorName"] == "healthText" then
                    if #t["color"] == 3 then
                        t["color"] = {"custom_color", t["color"]}
                    end
                end

                -- add frameLevel to Color and Overlay
                if t["type"] == "color" or t["type"] == "overlay" then
                    if not t["frameLevel"] then
                        t["frameLevel"] = 1
                    end
                end
            end

            -- add power text indicator
            local index = Cell.defaults.indicatorIndices.powerText
            if layout["indicators"][index]["indicatorName"] ~= "powerText" then
                tinsert(layout["indicators"], index, {
                    ["name"] = "Power Text",
                    ["indicatorName"] = "powerText",
                    ["type"] = "built-in",
                    ["enabled"] = false,
                    ["position"] = {"BOTTOMRIGHT", "BOTTOMRIGHT", 0, 3},
                    ["frameLevel"] = 2,
                    ["font"] = {"Cell ".._G.DEFAULT, 10, "Shadow"},
                    ["color"] = {"custom_color", {1, 1, 1}},
                    ["format"] = "number",
                    ["hideIfEmptyOrFull"] = true,
                })
            end
        end

        -- move "use LibHealComm" to snippetVars
        if not strfind(CellDB["snippets"][0]["code"], "CELL_USE_LIBHEALCOMM") then
            CellDB["snippets"][0]["code"] = CellDB["snippets"][0]["code"].."\n\n-- use LibHealComm (boolean, non-retail)\nCELL_USE_LIBHEALCOMM = false"
        end

        -- update overshield
        if type(CellDB["appearance"]["overshield"]) ~= "table" then
            local enabled = CellDB["appearance"]["overshield"] and true or false
            CellDB["appearance"]["overshield"] = {enabled, {CellDB["appearance"]["shield"][2][1], CellDB["appearance"]["shield"][2][2], CellDB["appearance"]["shield"][2][3], 1}}
        end

        -- disable snippets
        F.DisableSnippets()
    end

    -- r226-release
    if CellDB["revise"] and dbRevision < 226 then
        local function AddAlpha(t)
            local temp = {}
            temp[1] = t[1]
            temp[2] = t[5]
            temp[3] = {t[2], t[3], t[4], 1}
            return temp
        end

        local function AddAlpha2(t)
            local temp = {}
            temp[1] = t[4]
            temp[2] = {t[1], t[2], t[3], 1}
            return temp
        end

        local function AddAlpha3(t)
            local temp = {}
            temp[1] = t[1]
            temp[2] = t[6]
            temp[3] = {t[2], t[3], t[4], t[5]}
            return temp
        end

        for _, layout in pairs(CellDB["layouts"]) do
            for _, i in pairs(layout["indicators"]) do
                if i.indicatorName == "raidDebuffs" then
                    i.showDuration = true
                end

                -- separate "Shadow" from "Outline"
                if type(i.font) == "table" then
                    if type(i.font[1]) == "table" then
                        if type(i.font[1][4]) ~= "boolean" then
                            if string.find(i.font[1][3], "^Shadow") then
                                i.font[1][3] = "None"
                                tinsert(i.font[1], 4, true)
                            else
                                tinsert(i.font[1], 4, false)
                            end
                            if string.find(i.font[2][3], "^Shadow") then
                                i.font[2][3] = "None"
                                tinsert(i.font[2], 4, true)
                            else
                                tinsert(i.font[2], 4, false)
                            end
                        end
                    else
                        if type(i.font[4]) ~= "boolean" then
                            if string.find(i.font[3], "^Shadow") then
                                i.font[3] = "None"
                                tinsert(i.font, 4, true)
                            else
                                tinsert(i.font, 4, false)
                            end
                        end
                    end
                end

                -- add alpha to "colors"
                if i.colors then
                    if i.type == "text" then
                        if #i.colors[1] == 3 then
                            i.colors[1][4] = 1
                            i.colors[2] = AddAlpha(i.colors[2])
                            i.colors[3] = AddAlpha(i.colors[3])
                        end
                    elseif i.type == "rect" then
                        if #i.colors[1] == 3 then
                            i.colors[1][4] = 1
                            i.colors[2] = AddAlpha(i.colors[2])
                            i.colors[3] = AddAlpha(i.colors[3])
                            i.colors[4] = {0, 0, 0, 1}
                        end
                    elseif i.type == "bar" then
                        if #i.colors[1] == 3 then
                            i.colors[1][4] = 1
                            i.colors[2] = AddAlpha(i.colors[2])
                            i.colors[3] = AddAlpha(i.colors[3])
                            i.colors[5] = i.colors[4]
                            i.colors[4] = {0, 0, 0, 1}
                        end
                    elseif i.type == "color" then
                        if #i.colors[4] == 3 then
                            i.colors[4][4] = 1
                            i.colors[5] = AddAlpha2(i.colors[5])
                            i.colors[6] = AddAlpha2(i.colors[6])
                        end
                    elseif i.type == "overlay" then
                        if #i.colors[2] == 6 then
                            i.colors[2] = AddAlpha3(i.colors[2])
                            i.colors[3] = AddAlpha3(i.colors[3])
                        end
                    end
                end

                -- add frameLevel
                if i.indicatorName == "roleIcon" then
                    if not i.frameLevel then
                        i.frameLevel = 1
                    end
                end
            end
        end

        -- disable snippets
        F.DisableSnippets()
    end

    -- r227-release
    if CellDB["revise"] and dbRevision < 227 then
        if Cell.isRetail then
            -- QuickAssist: separate "Shadow" from "Outline"
            local function FixShadow(t)
                if type(t[4]) ~= "boolean" then
                    if string.find(t[3], "^Shadow") then
                        t[3] = "None"
                        tinsert(t, 4, true)
                    else
                        tinsert(t, 4, false)
                    end
                end
            end

            for _, t in pairs(CellDB["quickAssist"]) do
                FixShadow(t.style.name.font)
                FixShadow(t.spells.mine.icon.font[1])
                FixShadow(t.spells.mine.icon.font[2])
                FixShadow(t.spells.offensives.icon.font[1])
                FixShadow(t.spells.offensives.icon.font[2])
            end
        end
    end

    -- r228-release
    if CellDB["revise"] and dbRevision < 228 then
        if type(CellDB["appearance"]["overshieldReverseFill"]) ~= "boolean" then
            CellDB["appearance"]["overshieldReverseFill"] = CellDB["appearance"]["overshieldReverseFilling"] or false
            CellDB["appearance"]["overshieldReverseFilling"] = nil
        end

        for _, layout in pairs(CellDB["layouts"]) do
            for _, i in pairs(layout["indicators"]) do
                if i.type == "bar" or i.type == "rect" then
                    -- add duration font for Bar/Rect
                    if #i.font ~= 2 then
                        i.showDuration = false
                        if i.showStack then
                            local stackFont = i.font
                            i.font = {
                                stackFont,
                                {"Cell ".._G.DEFAULT, 11, "Outline", false, "RIGHT", -1, 0, {1, 1, 1}},
                            }
                        else
                            i.font = {
                                {"Cell ".._G.DEFAULT, 11, "Outline", false, "LEFT", 1, 0, {1, 1, 1}},
                                {"Cell ".._G.DEFAULT, 11, "Outline", false, "RIGHT", -1, 0, {1, 1, 1}},
                            }
                        end
                    end

                elseif i.type == "icons" then
                    -- add spacing for icons
                    if type(i.spacing) ~= "table" then
                        i.spacing = {0, 0}
                    end

                elseif i.indicatorName == "targetedSpells" then
                    if not i.num then
                        i.num = 1
                        i.orientation = "left-to-right"
                    end
                end
            end
        end

        -- update RaidDebuffs structure
        local indices = {"order", "trackByID", "condition", "glowType", "glowOptions", "glowCondition"}
        for instanceId, iTable in pairs(CellDB["raidDebuffs"]) do
            for bossId, bTable in pairs(iTable) do
                for spellId, sTable in pairs(bTable) do
                    if #sTable ~= 0 then
                        local old = F.Copy(sTable)
                        wipe(sTable)
                        for i, index in pairs(indices) do
                            sTable[index] = old[i]
                        end
                    end
                end
            end
        end

        -- add "solo" for layout auto switch
        if Cell.isRetail then
            for role, t in pairs(CellDB["layoutAutoSwitch"]) do
                for _, st in pairs(t) do
                    if not st.solo then st.solo = st.party end
                end
            end
        end
    end

    if CellCharacterDB and CellCharacterDB["revise"] and charaDbRevision < 229 then
        for _, t in pairs(CellCharacterDB["layoutAutoSwitch"]) do
            if not t.solo then t.solo = t.party end
        end
    end

    -- r230-beta
    if CellDB["revise"] and dbRevision < 230 then
        for _, layout in pairs(CellDB["layouts"]) do
            for _, i in pairs(layout["indicators"]) do
                if i.type == "color" then
                    -- limit frameLevel to 50
                    if i.frameLevel > 50 then
                        i.frameLevel = 50
                    end
                end
            end
        end

        -- CELL_COOLDOWN_STYLE
        if not strfind(CellDB["snippets"][0]["code"], "CELL_COOLDOWN_STYLE") then
            CellDB["snippets"][0]["code"] = CellDB["snippets"][0]["code"].."\n\n-- cooldown style for icon/block indicators (\"VERTICAL\", \"CLOCK\")\nCELL_COOLDOWN_STYLE = \"VERTICAL\""
        end

        -- disable snippets
        F.DisableSnippets()
    end

    -- r231-release
    if CellDB["revise"] and dbRevision < 231 then
        -- consumables -> actions
        if CellDB["consumables"] then
            CellDB["actions"] = CellDB["consumables"]
            CellDB["consumables"] = nil
        end
        for _, layout in pairs(CellDB["layouts"]) do
            for _, i in pairs(layout["indicators"]) do
                if i.indicatorName == "consumables" then
                    i.name = "Actions"
                    i.indicatorName = "actions"
                    break
                end
            end
        end

        -- click-castings macro -> macrotext
        if Cell.isRetail then
            for _, classT in pairs(CellDB["clickCastings"]) do
                for k, t in pairs(classT) do
                    if type(k) == "number" or k == "common" then
                        for _, binding in pairs(t) do
                            if binding[2] == "macro" and binding[3] and strfind(strtrim(binding[3]), "^[/#]") then
                                binding[2] = "custom"
                            end
                        end
                    end
                end
            end
        else
            for _, t in pairs(CellCharacterDB["clickCastings"]) do
                if type(k) == "number" or k == "common" then
                    for _, binding in pairs(t) do
                        if binding[2] == "macro" and binding[3] and strfind(strtrim(binding[3]), "^[/#]") then
                            binding[2] = "custom"
                        end
                    end
                end
            end
        end

        for _, layout in pairs(CellDB["layouts"]) do
            for _, i in pairs(layout["indicators"]) do
                if i.type == "block" then
                    -- update block, add "colorBy"
                    if #i.colors == 4 then
                        tinsert(i.colors, 1, "duration")
                    end

                elseif i.indicatorName == "dispels" then
                    -- update Dispels filters
                    if not i.filters then
                        i.filters = {
                            ["dispellableByMe"] = i.dispellableByMe,
                            ["Curse"] = true,
                            ["Disease"] = true,
                            ["Magic"] = true,
                            ["Poison"] = true,
                            ["Bleed"] = true,
                        }
                    end
                    i.dispellableByMe = nil
                end
            end
        end
    end

    -- r234-release
    if CellDB["revise"] and dbRevision < 234 then
        for _, layout in pairs(CellDB["layouts"]) do
            for _, i in pairs(layout["indicators"]) do
                if i.indicatorName == "readyCheckIcon" then
                    if not i.position then
                        i.position = {"CENTER", "CENTER", 0, 0}
                    end
                end

                if i.type == "overlay" then
                    if i.frameLevel > 50 then
                        i.frameLevel = 50
                    end
                end
            end
        end
    end

    -- r235-release
    if CellDB["revise"] and dbRevision < 235 then
        for _, layout in pairs(CellDB["layouts"]) do
            for _, i in pairs(layout["indicators"]) do
                if i.indicatorName == "statusText" then
                    if #i.position ~= 3 then
                        i.position[3] = "justify"
                    end
                end
            end
        end

        if #CellDB["appearance"]["gradientColors"] ~= 5 then
            CellDB["appearance"]["gradientColors"][4] = 0.05
            CellDB["appearance"]["gradientColors"][5] = 0.95
        end

        if type(CellDB["general"]["showRaid"]) ~= "boolean" then
            CellDB["general"]["showRaid"] = true
        end
    end

    -- r237-release
    if CellDB["revise"] and dbRevision < 237 then
        if not CellDB["appearance"]["gradientColorsLoss"] then
            CellDB["appearance"]["gradientColorsLoss"] = F.Copy(Cell.defaults.appearance.gradientColorsLoss)
        end

        if type(CellDB["general"]["framePriority"]) ~= "table" then
            CellDB["general"]["framePriority"] = {
                {"Main", true},
                {"Spotlight", false},
                {"Quick Assist", false},
            }
        end
    end

    -- r239-release
    if CellDB["revise"] and dbRevision < 239 then
        for _, layout in pairs(CellDB["layouts"]) do
            for _, i in pairs(layout["indicators"]) do
                if i.indicatorName == "dispels" then
                    if not i.iconStyle then
                        i.iconStyle = i.showDispelTypeIcons and "blizzard" or "none"
                        i.showDispelTypeIcons = nil
                    end
                end
            end
        end
    end

    -- r240-release
    if CellDB["revise"] and dbRevision < 240 then
        CellDB["general"]["alwaysUpdateAuras"] = CellDB["general"]["alwaysUpdateBuffs"] or CellDB["general"]["alwaysUpdateDebuffs"]
    end


    -- r241-release
    if CellDB["revise"] and dbRevision < 241 then
        if type(CellDB["nicknames"]["blacklist"]) ~= "table" then
            CellDB["nicknames"]["blacklist"] = {}
        end

        if type(CellDB["appearance"]["colorThresholds"]) ~= "table" then
            CellDB["appearance"]["colorThresholds"] = CellDB["appearance"]["gradientColors"]
            CellDB["appearance"]["gradientColors"] = nil
            tinsert(CellDB["appearance"]["colorThresholds"], true)
            CellDB["appearance"]["colorThresholdsLoss"] = CellDB["appearance"]["gradientColorsLoss"]
            CellDB["appearance"]["gradientColorsLoss"] = nil
            tinsert(CellDB["appearance"]["colorThresholdsLoss"], true)
        end

        if CellDB["appearance"]["barColor"][1] == "gradient" then
            CellDB["appearance"]["barColor"][1] = "threshold1"
        elseif CellDB["appearance"]["barColor"][1] == "gradient2" then
            CellDB["appearance"]["barColor"][1] = "threshold2"
        elseif CellDB["appearance"]["barColor"][1] == "gradient3" then
            CellDB["appearance"]["barColor"][1] = "threshold3"
        end

        if CellDB["appearance"]["lossColor"][1] == "gradient" then
            CellDB["appearance"]["lossColor"][1] = "threshold1"
        elseif CellDB["appearance"]["lossColor"][1] == "gradient2" then
            CellDB["appearance"]["lossColor"][1] = "threshold2"
        elseif CellDB["appearance"]["lossColor"][1] == "gradient3" then
            CellDB["appearance"]["lossColor"][1] = "threshold3"
        end
    end

    -- r243-release
    if CellDB["revise"] and dbRevision < 243 then
        if Cell.isRetail then
            local spells = {
                439506, -- 钻地冲击
                429545, -- 噤声齿轮
                424888, -- 震地猛击
                463248, -- 排斥
                321828, -- 拍手手
                323057, -- 灵魂之箭
                333479, -- 吐疫
                454438, -- 艾泽里特炸药
                272571, -- 窒息之水
                257063, -- 盐渍飞弹
                431491, -- 污邪斩击
                451119, -- 深渊轰击
                428711, -- 火成岩锤
                459210, -- 暗影爪击
                256709, -- 钢刃之歌
                434786, -- 蛛网箭
                451971, -- 熔岩之拳
                451224, -- 暗影烈焰笼罩
                451364, -- 残忍打击
                451261, -- 大地之箭
                449444, -- 熔火乱舞
                450100, -- 碾碎
                463217, -- 心能挥砍
            }
            for _, spell in pairs(spells) do
                if not F.TContains(CellDB["targetedSpellsList"], spell) then
                    tinsert(CellDB["targetedSpellsList"], spell)
                end
            end
            Cell.vars.targetedSpellsList = F.ConvertTable(CellDB["targetedSpellsList"])
        end

        for _, layout in pairs(CellDB["layouts"]) do
            for _, i in pairs(layout["indicators"]) do
                if i.type == "text" then
                    if not i.stack then
                        i.stack = {
                            true,
                            i.circledStackNums,
                        }
                        i.circledStackNums = nil
                    end
                end
            end
        end
    end

    -- r244-release
    if CellDB["revise"] and dbRevision < 244 then
        for _, layout in pairs(CellDB["layouts"]) do
            for i, t in pairs(layout["indicators"]) do
                if t.indicatorName == "healthText" then
                    layout["indicators"][i] = F.Copy(Cell.defaults.layout.indicators[Cell.defaults.indicatorIndices.healthText])
                elseif t.indicatorName == "powerText" then
                    if not t.filters then
                        t.filters = F.Copy(Cell.defaults.layout.indicators[Cell.defaults.indicatorIndices.powerText].filters)
                    end
                end

                -- position
                if t.position and #t.position == 4 then
                    local relativeTo
                    if t.indicatorName == "nameText" then
                        relativeTo = "healthBar"
                    elseif t.indicatorName == "shieldBar" then
                        relativeTo = nil
                    else
                        relativeTo = "button"
                    end
                    tinsert(t.position, 2, relativeTo)
                end
            end

            if Cell.isVanilla then
                layout["powerFilters"] = F.Copy(Cell.defaults.layout.powerFilters)
            end
        end

        -- disable snippets
        F.DisableSnippets()
    end

    -- r245-release
    if CellDB["revise"] and dbRevision < 245 then
        for _, layout in pairs(CellDB["layouts"]) do
            for _, i in pairs(layout["indicators"]) do
                if i.indicatorName == "healthText" then
                    if not i.format.health2 then
                        i.format.health1 = i.format.health
                        i.format.health2 = {
                            ["format"] = "none",
                            ["color"] = {"custom_color", {1, 1, 1}},
                            ["hideIfEmptyOrFull"] = false,
                            ["delimiter"] = " ",
                        }
                        i.format.health = nil
                    end
                end
            end
        end
    end

    -- r246-release
    if CellDB["revise"] and dbRevision < 246 then
        for _, layout in pairs(CellDB["layouts"]) do
            if type(layout.pet.soloEnabled) ~= "boolean" then
                layout.pet.soloEnabled = true
            end

            for _, i in pairs(layout["indicators"]) do
                if i.indicatorName == "defensiveCooldowns" or i.indicatorName == "externalCooldowns" or i.indicatorName == "allCooldowns"
                or i.type == "icon" or i.type == "icons" or i.type == "bar" or i.type == "bars"
                or i.type == "rect" or i.type == "block" or i.type == "blocks"then
                    if not i.glowOptions then
                        i.glowOptions = {"None", {0.95, 0.95, 0.32, 1}}
                    end
                end

                if i.type == "bar" or i.type == "bars" then
                    if type(i.maxValue) ~= "table" or #i.maxValue ~= 3 then
                        i.maxValue = {false, 10, true}
                    end
                end
            end
        end

        for instanceId, iTable in pairs(CellDB["raidDebuffs"]) do
            for bossId, bTable in pairs(iTable) do
                for spellId, sTable in pairs(bTable) do
                    if not sTable["glowTarget"] then
                        sTable["glowTarget"] = "button"
                    end
                end
            end
        end

        if strfind(CellDB["snippets"][0]["code"], "CELL_SHOW_RAID_PET_OWNER_NAME") then
            CellDB["snippets"][0]["code"] = CellDB["snippets"][0]["code"]:gsub("CELL_SHOW_RAID_PET_OWNER_NAME", "CELL_SHOW_GROUP_PET_OWNER_NAME")
            CellDB["snippets"][0]["code"] = CellDB["snippets"][0]["code"]:gsub("show raid pet owner name", "show group pet owner name")
        elseif not strfind(CellDB["snippets"][0]["code"], "CELL_SHOW_GROUP_PET_OWNER_NAME") then
            CellDB["snippets"][0]["code"] = CellDB["snippets"][0]["code"].."\n\n-- show group pet owner name (\"VEHICLE\", \"NAME\", nil)\nCELL_SHOW_GROUP_PET_OWNER_NAME = nil"
        end

        if not CellDB["tools"]["battleResTimer"] then
            CellDB["tools"]["battleResTimer"] = {CellDB["tools"]["showBattleRes"] and true or false, false, {}}
            CellDB["tools"]["showBattleRes"] = nil
        end
    end
    ]=]

    -- r247-release
    if CellDB["revise"] and dbRevision < 247 then
        CellDB["appearance"]["scale"] = 1
    end

    -- r250-release
    if CellDB["revise"] and dbRevision < 250 then
        for _, layout in pairs(CellDB["layouts"]) do
            for _, i in pairs(layout["indicators"]) do
                if i.type == "icons" then -- fix Healers
                    if not i.glowOptions then
                        i.glowOptions = {"None", {0.95, 0.95, 0.32, 1}}
                    end
                end
            end
        end
    end

    -- 254-release
    if CellDB["revise"] and dbRevision < 254 then
        if Cell.isMists then
            for _, layout in pairs(CellDB["layouts"]) do
                for _, i in pairs(layout["indicators"]) do
                    if i.indicatorName == "powerText" then
                        -- reset powerText filter
                        i.filters = F.Copy(Cell.defaults.layout.indicators[Cell.defaults.indicatorIndices.powerText].filters)
                    end
                end

                -- reset power filters
                layout["powerFilters"] = F.Copy(Cell.defaults.layout.powerFilters)
            end

            -- enable healAbsorb
            CellDB["appearance"]["healAbsorb"][1] = true

            -- reset layoutAutoSwitch
            -- if not CellDB["layoutAutoSwitch"] then
            --     CellDB["layoutAutoSwitch"] = {}
            -- end
            -- if not CellDB["layoutAutoSwitch"]["role"] then
            --     CellDB["layoutAutoSwitch"]["role"] = {
            --         ["TANK"] = F.Copy(Cell.defaults.layoutAutoSwitch),
            --         ["HEALER"] = F.Copy(Cell.defaults.layoutAutoSwitch),
            --         ["DAMAGER"] = F.Copy(Cell.defaults.layoutAutoSwitch),
            --     }
            -- end
            -- if not CellDB["layoutAutoSwitch"][Cell.vars.playerClass] then
            --     CellDB["layoutAutoSwitch"][Cell.vars.playerClass] = {}
            -- end

            if not next(CellDB["actions"]) then
                CellDB["actions"] = I.GetDefaultActions()
            end
        end
    end

    -- r262-release
    if CellDB["revise"] and dbRevision < 262 then
        CellDB["general"]["alwaysUpdateAuras"] = false

        if type(CellDB["general"]["hideBlizzardRaidManager"]) ~= "boolean" then
            CellDB["general"]["hideBlizzardRaidManager"] = true
        end

        for _, layout in pairs(CellDB["layouts"]) do
            for _, i in pairs(layout["indicators"]) do
                if i.auraType == "debuff" and not i.castBy then
                    i.castBy = "anyone"
                end
            end
        end
    end

    -- r264-release
    if CellDB["revise"] and dbRevision < 264 then
        if Cell.isRetail then
            F.TInsertIfNotExists(CellDB["targetedSpellsList"], unpack(I.GetDefaultTargetedSpellsList()))
        end

        CellDB["tools"]["buffTracker"][5] = U.GetBuffTrackerDefaults()
    end

    -- 269-release
    if CellDB["revise"] and dbRevision < 269 then
        if Cell.isMists and GetCVar("portal") == "CN" then
            for _, layout in pairs(CellDB["layouts"]) do
                for _, i in pairs(layout["indicators"]) do
                    if i.indicatorName == "powerText" then
                        -- reset powerText filter
                        i.filters = F.Copy(Cell.defaults.layout.indicators[Cell.defaults.indicatorIndices.powerText].filters)
                    end
                end

                -- reset power filters
                layout["powerFilters"] = F.Copy(Cell.defaults.layout.powerFilters)
            end

            -- enable healAbsorb
            CellDB["appearance"]["healAbsorb"][1] = true

            if not next(CellDB["actions"]) then
                CellDB["actions"] = I.GetDefaultActions()
            end
        end
    end

    if not CellDB["revise"] or dbRevision < 275 then
        if CellDB["general"] then
            CellDB["general"]["useCleuHealthUpdater"] = nil
        end
        if CellDB["appearance"] and CellDB["appearance"]["barAnimation"] == "Flash" then
            CellDB["appearance"]["barAnimation"] = "Smooth"
        end
        -- Note: profile import compatibility warning added elsewhere.
    end

    if Cell.isRetail and GetCompatibilityDB().s2TargetedSpells ~= 2 then
        CellDB["targetedSpellsList"] = I.GetDefaultTargetedSpellsList()
        Cell.vars.targetedSpellsList = F.ConvertTable(CellDB["targetedSpellsList"])
        GetCompatibilityDB().s2TargetedSpells = 2
    end

    if Cell.isRetail and type(CellDB["actions"]) == "table" then
        local actionSpellReplacements = {
            [431416] = 1234768,
            [431932] = 1236616,
            [1230866] = 1234768,
            [1230869] = 1236616,
        }
        for _, entry in pairs(CellDB["actions"]) do
            if type(entry) == "table" and actionSpellReplacements[entry[1]] then
                entry[1] = actionSpellReplacements[entry[1]]
            end
        end
        if I.ConvertActions then
            Cell.vars.actions = I.ConvertActions(CellDB["actions"])
        end
    end

    for _, layout in pairs(CellDB["layouts"]) do
        local indicators = layout["indicators"]
        if type(indicators) == "table" then
            for _, t in pairs(indicators) do
                if t and (t["indicatorName"] == "debuffs" or t["indicatorName"] == "raidDebuffs") then
                    if t["indicatorName"] == "debuffs" and t["nonPlayerAuras"] == nil then
                        t["nonPlayerAuras"] = false
                    end
                    if t["indicatorName"] == "debuffs" and t["thickness"] == nil then
                        t["thickness"] = 3
                    end
                    if t["indicatorName"] == "debuffs" and type(t["showDispelBorder"]) ~= "boolean" then
                        t["showDispelBorder"] = true
                    end
                    -- The Blacklist Shortcut checkbox was removed from Retail's
                    -- settings UI, but a profile that had it checked before that
                    -- keeps applying it with no way to turn it off. Force it off.
                    if t["indicatorName"] == "debuffs" and Cell.isRetail and t["enableBlacklistShortcut"] == true then
                        t["enableBlacklistShortcut"] = false
                    end
                    if t["indicatorName"] == "raidDebuffs" and type(t["showStack"]) ~= "boolean" then
                        t["showStack"] = true
                    end
                    if t["animationStyle"] == nil then
                        if t["showAnimation"] == false then
                            t["animationStyle"] = "none"
                        else
                            local cs = CellDB["appearance"] and CellDB["appearance"]["cooldownStyle"]
                            t["animationStyle"] = (cs == "VERTICAL" or cs == "vertical") and "vertical" or "clock"
                        end
                    end
                end
                if t and t["indicatorName"] == "dispels" and t["thickness"] == nil then
                    t["thickness"] = 3
                end
                if t and t["name"] == "Healers" and t["animationStyle"] == nil then
                    if t["showAnimation"] == false then
                        t["animationStyle"] = "none"
                    else
                        t["animationStyle"] = "clock"
                    end
                end
                if t and (t["indicatorName"] == "externalCooldowns" or t["indicatorName"] == "defensiveCooldowns" or t["indicatorName"] == "offensiveCooldowns" or t["indicatorName"] == "allCooldowns") then
                    if t["animationStyle"] == nil then
                        if t["showAnimation"] == false then
                            t["animationStyle"] = "none"
                        else
                            local cs = CellDB["appearance"] and CellDB["appearance"]["cooldownStyle"]
                            t["animationStyle"] = (cs == "VERTICAL" or cs == "vertical") and "vertical" or "clock"
                        end
                    end
                    if type(t["showDuration"]) == "number" then
                        t["showDuration"] = true
                    end
                end
            end
        end
    end

    -- privateAuraOptions extension (dispel overlay options)
    do
        local privateAurasIndex = Cell.defaults.indicatorIndices["privateAuras"]
        for _, layout in pairs(CellDB["layouts"]) do
            local indicator = layout["indicators"] and layout["indicators"][privateAurasIndex]
            if indicator and indicator["indicatorName"] == "privateAuras" then
                indicator["privateAuraOptions"] = indicator["privateAuraOptions"] or {true, false, 1, false, 1}
                local opts = indicator["privateAuraOptions"]
                if opts[6] == nil then opts[6] = false end -- showDispelOverlay
                if opts[7] == nil then opts[7] = true end  -- dispelByMeOnly
                if opts[8] == nil then opts[8] = 1 end     -- overlayAlpha
                if opts[9] == nil then opts[9] = 6 end     -- overlayFrameLevel
                if opts[10] == nil then opts[10] = 0 end   -- overlayInset
                if opts[11] == nil then opts[11] = 0 end   -- gradient direction
            end
        end
    end

    -- Place Offensive Cooldowns after Defensive Cooldowns (index 20)
    if Cell.isRetail and GetCompatibilityDB().offensiveCooldownsSlot ~= 1 then
        for _, layout in pairs(CellDB["layouts"]) do
            local indicators = layout["indicators"]
            if type(indicators) == "table" then
                local byName = {}
                local customs = {}
                for _, t in ipairs(indicators) do
                    if t["type"] == "built-in" and t["indicatorName"] then
                        byName[t["indicatorName"]] = t
                    elseif t["type"] ~= "built-in" then
                        tinsert(customs, t)
                    end
                end

                local rebuilt = {}
                for i = 1, Cell.defaults.builtIns do
                    local def = Cell.defaults.layout.indicators[i]
                    local name = def and def["indicatorName"]
                    rebuilt[i] = (name and byName[name]) or F.Copy(def)
                end

                local offensiveIndex = Cell.defaults.indicatorIndices["offensiveCooldowns"]
                local offensive = offensiveIndex and rebuilt[offensiveIndex]
                if offensive then
                    offensive["size"] = {20, 20}
                    offensive["position"] = {"BOTTOM", "button", "BOTTOM", 0, 4}
                end

                for _, t in ipairs(customs) do
                    tinsert(rebuilt, t)
                end
                layout["indicators"] = rebuilt
            end
        end
        GetCompatibilityDB().offensiveCooldownsSlot = 1
    end

    -- ----------------------------------------------------------------------- --
    --            update from old versions, validate all indicators            --
    -- ----------------------------------------------------------------------- --
    if CellDB["revise"] and CellDB["revise"] ~=  Cell.version then
        for layoutName, layout in pairs(CellDB["layouts"]) do
            local toValidate = F.Copy(Cell.defaults.indicatorIndices)
            local temp = {}

            -- built-ins
            for i, t in ipairs(layout["indicators"]) do
                local name = t["indicatorName"]
                local correctIndex = toValidate[name]

                if t["type"] == "built-in" and correctIndex then
                    F.Debug(layoutName, "CORRECT_FOUND", correctIndex, name)
                    temp[correctIndex] = t
                    -- remove validated
                    toValidate[name] = nil
                end
            end

            -- fix missing indicators
            for name, index in pairs(toValidate) do
                F.Debug(layoutName, "FIXED_MISSING", index, name)
                temp[index] = F.Copy(Cell.defaults.layout.indicators[index])
            end

            --? check again
            local maxKey = 0
            for i in pairs(temp) do
                maxKey = max(maxKey, i)
            end
            for i = 1, maxKey do
                if i <= Cell.defaults.builtIns then
                    if not temp[i] or i ~= Cell.defaults.indicatorIndices[temp[i]["indicatorName"]] then
                        F.Debug(layoutName, "RESET_WRONG", i, name)
                        temp[i] = F.Copy(Cell.defaults.layout.indicators[i])
                    end
                else
                    temp[i] = nil
                end
            end

            -- customs
            for i, t in pairs(layout["indicators"]) do
                if t["type"] ~= "built-in" then
                    tinsert(temp, t)
                end
            end

            layout["indicators"] = temp
        end
    end

    --! update custom indicator names
    for _, layout in pairs(CellDB["layouts"]) do
        local index = 1
        for i, t in ipairs(layout["indicators"]) do
            if t["type"] ~= "built-in" then
                t["indicatorName"] = "indicator"..index
                index = index + 1
            end
        end
    end

    -- spell IDs) cannot work. Force them off for existing layouts.
    if Cell.isMidnight then
        for _, layout in pairs(CellDB["layouts"]) do
            if type(layout["indicators"]) == "table" then
                for _, i in pairs(layout["indicators"]) do
                    if i["indicatorName"] == "aoeHealing" or i["indicatorName"] == "tankActiveMitigation" then
                        i["enabled"] = false
                    end
                end
            end
        end
    end

    if Cell.isRetail then
        for _, layout in pairs(CellDB["layouts"]) do
            if type(layout["indicators"]) == "table" then
                for _, i in pairs(layout["indicators"]) do
                    if i["indicatorName"] == "raidDebuffs" then
                        if i["name"] == "Boss Debuffs" then
                            i["name"] = "Highlight Debuffs"
                        end
                        if type(i["filterClasses"]) ~= "table" then
                            i["filterClasses"] = {["bossaura"] = true}
                        end
                        if Cell.isMidnight then
                            i["border"] = nil
                        end
                    end
                end
            end
        end
    end

    -- One-time (Forever only): the old built-in "Actions" defaults (Silvermoon Health Potion
    -- 1234768, Light's Potential 1236616) were Retail-only item/spell IDs that don't exist on
    -- this client and always showed as "?" icons -- and were already written into
    -- CellDB["actions"] for anyone who ever had this indicator's defaults seeded (Core.lua
    -- only seeds it once, when the key doesn't exist yet, so this never self-corrects).
    -- Cell.versionNum/dbRevision (both just "277" for this whole r277.x line, see
    -- GetRevisionNumber above) can't gate a one-time fix at this granularity, hence the
    -- dedicated flag instead of a numbered revision check like the blocks above.
    if not CellDB["clearedBadDefaultActions"] then
        CellDB["clearedBadDefaultActions"] = true
        if type(CellDB["actions"]) == "table" then
            wipe(CellDB["actions"])
        end
    end

    -- One-time: insert the new "Targeted Spell Bars" indicator (index 28, right after
    -- "Targeted Spells") into every existing layout. Same dedicated-flag reasoning as
    -- clearedBadDefaultActions above -- dbRevision can't gate this granularly on r277.x.
    if not CellDB["addedTargetedSpellBars"] then
        CellDB["addedTargetedSpellBars"] = true
        local index = Cell.defaults.indicatorIndices.targetedSpellBars
        for _, layout in pairs(CellDB["layouts"]) do
            if type(layout["indicators"]) == "table"
                and (not layout["indicators"][index] or layout["indicators"][index]["indicatorName"] ~= "targetedSpellBars") then
                tinsert(layout.indicators, index, {
                    ["name"] = "Targeted Spell Bars",
                    ["indicatorName"] = "targetedSpellBars",
                    ["type"] = "built-in",
                    ["enabled"] = false,
                    ["where"] = "both",
                    ["sortMode"] = "startTime",
                    ["showIcon"] = true,
                    ["showTargetText"] = true,
                    ["showSpellName"] = true,
                    ["num"] = 5,
                    ["size"] = {240, 20},
                    ["orientation"] = "top-to-bottom",
                    ["color"] = {0.70, 0.40, 0.90, 1},
                    ["importantColor"] = {1, 0.85, 0.1, 1},
                })
            end
        end
    end

    -- One-time: insert the new "Level Text" indicator (index 2, right after "Name Text") into
    -- every existing layout. Same dedicated-flag reasoning as above.
    if not CellDB["addedLevelText"] then
        CellDB["addedLevelText"] = true
        local index = Cell.defaults.indicatorIndices.levelText
        for _, layout in pairs(CellDB["layouts"]) do
            if type(layout["indicators"]) == "table"
                and (not layout["indicators"][index] or layout["indicators"][index]["indicatorName"] ~= "levelText") then
                tinsert(layout.indicators, index, {
                    ["name"] = "Level Text",
                    ["indicatorName"] = "levelText",
                    ["type"] = "built-in",
                    ["enabled"] = false,
                    ["position"] = {"BOTTOMRIGHT", "healthBar", "BOTTOMRIGHT", -1, 1},
                    ["frameLevel"] = 1,
                    ["font"] = {"Cell ".._G.DEFAULT, 10, "None", true},
                    ["color"] = {1, 1, 1, 1},
                    ["levelFormat"] = "full",
                })
            end
        end
    end

    -- One-time: insert the new "Ping Icon" indicator (index 34, at the end) into every existing
    -- layout. Same dedicated-flag reasoning as above.
    if not CellDB["addedPingIcon"] then
        CellDB["addedPingIcon"] = true
        local index = Cell.defaults.indicatorIndices.pingIcon
        for _, layout in pairs(CellDB["layouts"]) do
            if type(layout["indicators"]) == "table"
                and (not layout["indicators"][index] or layout["indicators"][index]["indicatorName"] ~= "pingIcon") then
                tinsert(layout.indicators, index, {
                    ["name"] = "Ping Icon",
                    ["indicatorName"] = "pingIcon",
                    ["type"] = "built-in",
                    ["enabled"] = false,
                    ["position"] = {"CENTER", "button", "CENTER", 0, 0},
                    ["frameLevel"] = 30,
                    ["size"] = {18, 18},
                })
            end
        end
    end

    -- Weakened Soul block (6788): one seed per layout plus revision sync. Gated on the
    -- version bump like every other migration -- a same-version reload must not touch the
    -- profile. The manual path is the /cell ws command (see F.SeedWeakenedSoul).
    if CellDB["revise"] and CellDB["revise"] ~= Cell.version then
        -- leftover debug bucket from the 9.9.11 investigation: the code is gone, the saved
        -- table is not. Drop it so it stops being carried around in every profile.
        CellDB["__cadbg"] = nil
        F.SeedWeakenedSoul(false)
    end

    CellDB["revise"] = Cell.version
    if CellCharacterDB then
        CellCharacterDB["revise"] = Cell.version
    end
end

---------------------------------------------------------------------------
-- Saved layout repair
---------------------------------------------------------------------------
-- CellDB is the same variable name an older build on this server ("CellForever", the
-- URF branch) also declared, so a profile carried over from it can arrive with layouts
-- that are technically tables but structurally wrong: indicator entries keyed by their
-- name instead of 1..n, entries that are not tables at all, entries missing
-- indicatorName/type, or built-in entries missing whole field groups. Any one of those
-- kills LoadIndicatorList -- it indexes t["indicatorName"] in a bare loop and places the
-- list buttons by numeric index -- so the entire indicator list (and the settings pane
-- next to it) comes up blank, with no way back through the UI. Repair it here, before
-- anything reads the table. Idempotent: a healthy profile is not touched.
local KNOWN_INDICATOR_TYPES = {
    ["built-in"] = true, ["icon"] = true, ["icons"] = true, ["text"] = true,
    ["bar"] = true, ["bars"] = true, ["block"] = true, ["blocks"] = true,
    ["border"] = true, ["color"] = true, ["glow"] = true, ["overlay"] = true,
    ["rect"] = true, ["texture"] = true, ["highlightDebuffs"] = true,
}

--! 老分支（URFForever / CellForever）把 Healers 存成内置 id：
--!   { id = "healers", kind = "built-in", style = "icons", label = "Healers", auras = {...} }
--! 没有当前版本要求的 type="icons" / name="Healers" / indicatorName="indicatorN"。
--! 以前 RepairIndicators 把它当"未知类型的自定义指示器"直接丢掉 —— 玩家看到的就是
--! "更新之后 Healers 没了"，连手动加的法术一起消失，再点重置也只剩默认清单。
--! 这类条目带着完整的渲染信息（样式 + 法术表），迁移成当前结构就能原样保住。
local function IsLegacyHealersEntry(entry)
    if type(entry) ~= "table" then return false end
    for _, key in ipairs({ "name", "label", "id" }) do
        local v = entry[key]
        if type(v) == "string" and string.lower(v) == "healers" then return true end
    end
    return false
end

local function FillMissingIndicatorFields(entry)
    local template
    if entry["type"] == "built-in" then
        local index = Cell.defaults.indicatorIndices and Cell.defaults.indicatorIndices[entry["indicatorName"]]
        template = index and Cell.defaults.layout["indicators"][index] or nil
    elseif I.GetDefaultCustomIndicatorTable then
        template = I.GetDefaultCustomIndicatorTable(entry["name"] or entry["indicatorName"],
            entry["indicatorName"], entry["type"], entry["auraType"])
    end
    if type(template) ~= "table" then return false end

    local filled = false
    for key, value in pairs(template) do
        if entry[key] == nil and key ~= "enabled" then
            entry[key] = type(value) == "table" and F.Copy(value) or value
            filled = true
        end
    end
    return filled
end

local function RepairIndicators(layoutName, layout, report)
    local list = layout["indicators"]
    local builtIns = Cell.defaults.builtIns
    local indexOf = Cell.defaults.indicatorIndices
    local defaults = Cell.defaults.layout["indicators"]

    -- collect keys in a stable order: array positions first, then name-keyed leftovers
    local numericKeys, stringKeys = {}, {}
    for key in pairs(list) do
        if type(key) == "number" then
            numericKeys[#numericKeys + 1] = key
        else
            stringKeys[#stringKeys + 1] = key
        end
    end
    table.sort(numericKeys, SortNumbers)
    table.sort(stringKeys, SortStrings)

    local ordered = {}
    for _, key in ipairs(numericKeys) do ordered[#ordered + 1] = { key = key, entry = list[key] } end
    for _, key in ipairs(stringKeys) do ordered[#ordered + 1] = { key = key, entry = list[key] } end

    local byName, slotOf, customs = {}, {}, {}
    for _, item in ipairs(ordered) do
        local entry = item.entry
        local keep = type(entry) == "table"

        --! 老分支的 Healers 先补成当前结构（type/name/auraType/占位 indicatorName），
        --! 否则下面的通用检查会把它当"没有 indicatorName 的自定义条目"丢掉。
        --! 占位名 "\1healers" 在本函数末尾统一换成空闲的 indicatorN。
        if keep and not KNOWN_INDICATOR_TYPES[entry["type"]] and IsLegacyHealersEntry(entry) then
            entry["type"] = "icons"
            entry["name"] = "Healers"
            entry["auraType"] = entry["auraType"] or "buff"
            entry["castBy"] = entry["castBy"] or "me"
            if entry["enabled"] == nil then entry["enabled"] = true end
            entry["auras"] = type(entry["auras"]) == "table" and entry["auras"] or {}
            if type(entry["indicatorName"]) ~= "string" or entry["indicatorName"] == "" then
                entry["indicatorName"] = "\1healers"
            end
        end

        if keep and (type(entry["indicatorName"]) ~= "string" or entry["indicatorName"] == "") then
            -- some broken saves kept the name only in the key
            if type(item.key) == "string" and item.key ~= "" then
                entry["indicatorName"] = item.key
            else
                keep = false
            end
        end

        local name = keep and entry["indicatorName"] or nil
        if keep and not KNOWN_INDICATOR_TYPES[entry["type"]] then
            if indexOf[name] then
                entry["type"] = "built-in" -- lost or stale "type", recoverable by name
            else
                keep = false -- custom entry of an unknown kind: no renderer can draw it
            end
        end

        --! 标着 type="built-in"、名字却对不上任何现有内置指示器的条目：老版本（含 URF /
        --! CellForever）留下的、这个版本已经没有的指示器。以前这里会把它当成"自定义"保留，
        --! 后果有三个，正好是玩家反馈的那三条：
        --!   1) 它的 name 可能是 nil ⇒ 列表里 SetText(nil) 直接抛错 ⇒ 整个指示器列表空白；
        --!   2) 兼容性报告永远报 Unsupported built-in ⇒ 指示器 / 关于 两个叹号永远消不掉；
        --!   3) 没有任何渲染器能画它，留着毫无用处。
        --! 所以这里直接丢掉。
        if keep and entry["type"] == "built-in" and not indexOf[name] then
            keep = false
            report.dropped[#report.dropped + 1] = layoutName .. "." .. tostring(item.key)
                .. " (unknown built-in " .. tostring(name) .. ")"
        end

        if keep then
            if FillMissingIndicatorFields(entry) then report.filled = report.filled + 1 end
            if entry["type"] == "built-in" and indexOf[name] then
                if byName[name] then
                    report.dropped[#report.dropped + 1] = layoutName .. "." .. tostring(item.key) .. " (duplicate)"
                else
                    byName[name] = entry
                    slotOf[name] = item.key
                end
            else
                customs[#customs + 1] = entry
            end
        else
            report.dropped[#report.dropped + 1] = layoutName .. "." .. tostring(item.key)
        end
    end

    -- Slot order is not cosmetic: the rest of the add-on reads built-ins by position
    -- (currentLayoutTable.indicators[Cell.defaults.indicatorIndices.healthThresholds],
    -- `i <= builtIns` checks in the importer and in Revise, ...). So rather than just
    -- packing whatever survived into 1..n, put every built-in back into its own slot and
    -- restore any that went missing from the defaults -- exactly what the migration in
    -- F.Revise() does, except this one also runs on an unchanged version number.
    --
    -- Two passes so a healthy layout is never moved even by one slot: pass 1 keeps every
    -- built-in that already sits in the slot it names, pass 2 only fills what pass 1 left
    -- empty. Assigning straight from byName (the old way) would reshuffle a save whose
    -- built-ins are merely listed out of order, which the user reads as "reset to default".
    local rebuilt = {}
    for i = 1, builtIns do
        local def = defaults[i]
        local name = def and def["indicatorName"]
        if name and byName[name] and slotOf[name] == i then
            rebuilt[i] = byName[name]
            byName[name] = nil
        end
    end
    for i = 1, builtIns do
        if not rebuilt[i] then
            local def = defaults[i]
            local name = def and def["indicatorName"]
            local entry = name and byName[name] or nil
            if entry then
                rebuilt[i] = entry
                byName[name] = nil
                report.moved = report.moved + 1
            elseif def then
                rebuilt[i] = F.Copy(def)
                report.restored = report.restored + 1
            end
        end
    end
    --! 迁移过来的 Healers 用占位名，这里统一换成空闲的 indicatorN（不和已有自定义撞名）。
    do
        local usedNames, nextN = {}, 1
        for _, entry in ipairs(customs) do
            local nm = entry["indicatorName"]
            if type(nm) == "string" and nm ~= "\1healers" then usedNames[nm] = true end
        end
        for _, entry in ipairs(customs) do
            if entry["indicatorName"] == "\1healers" then
                while usedNames["indicator" .. nextN] do nextN = nextN + 1 end
                entry["indicatorName"] = "indicator" .. nextN
                usedNames[entry["indicatorName"]] = true
            end
        end
    end
    for _, entry in ipairs(customs) do rebuilt[#rebuilt + 1] = entry end
    for name in pairs(byName) do
        report.dropped[#report.dropped + 1] = layoutName .. "." .. name .. " (duplicate)"
    end

    -- rewrite only when something actually moved; same references in the same slots means
    -- the save was already healthy. Count keys instead of #list: a table with holes has an
    -- undefined length, and a wrong guess here would rewrite a layout that was fine.
    local unchanged = (#numericKeys + #stringKeys) == #rebuilt
    if unchanged then
        for i = 1, #rebuilt do
            if list[i] ~= rebuilt[i] then unchanged = false; break end
        end
    end
    if unchanged then return end

    layout["indicators"] = rebuilt
    report.reindexed[#report.reindexed + 1] = layoutName
end

-- force = throw the saved layouts away and rebuild every one of them from the defaults.
-- Only for a save that is beyond repair (or a user who explicitly asks): it drops all of
-- their positions/sizes, which is exactly what /run Cell.funcs.RepairLayouts(true) means.
function F.RepairLayouts(force)
    if type(Cell.defaults) ~= "table" or type(Cell.defaults.layout) ~= "table" then return end
    -- with no CellDB yet there is nothing to repair: F.Revise() builds a fresh one
    if type(CellDB) ~= "table" then return end
    if type(Cell.defaults.layout["indicators"]) ~= "table" then return end
    if type(Cell.defaults.indicatorIndices) ~= "table" then return end
    -- without the full built-in default set we cannot restore missing slots, and a partial
    -- restore would be worse than leaving the save alone
    if type(Cell.defaults.builtIns) ~= "number" or #Cell.defaults.layout["indicators"] < Cell.defaults.builtIns then
        return
    end

    local report = { dropped = {}, reindexed = {}, rebuilt = {}, filled = 0, restored = 0, moved = 0 }

    -- A missing or non-table layouts table is the fatal case, not a reason to bail out: every
    -- caller dereferences CellDB["layouts"]["default"] unconditionally, so leaving it broken
    -- means the whole add-on stays dead for that character.
    if type(CellDB["layouts"]) ~= "table" then
        CellDB["layouts"] = {}
        report.rebuilt[#report.rebuilt + 1] = "layouts"
    end
    if type(CellDB["layouts"]["default"]) ~= "table" then
        CellDB["layouts"]["default"] = F.Copy(Cell.defaults.layout)
        report.rebuilt[#report.rebuilt + 1] = "default"
    end

    for layoutKey, layout in pairs(CellDB["layouts"]) do
        local layoutName = tostring(layoutKey)
        if force or type(layout) ~= "table" then
            CellDB["layouts"][layoutKey] = F.Copy(Cell.defaults.layout)
            report.rebuilt[#report.rebuilt + 1] = layoutName
        elseif type(layout["indicators"]) ~= "table" then
            layout["indicators"] = F.Copy(Cell.defaults.layout["indicators"])
            report.rebuilt[#report.rebuilt + 1] = layoutName
        else
            RepairIndicators(layoutName, layout, report)
        end
    end

    --! 每次登录都做，不看版本号：自定义的"虚弱灵魂"块（不管谁建的）在战斗里必然失效，
    --! 留着只会让人以为它能用；顺带清掉老版本残留的 playerCastDebuff 开关。
    if F.RemoveCustomWeakSoulIndicators then
        local wsRemoved, wsCleared = F.RemoveCustomWeakSoulIndicators()
        if (wsRemoved or 0) > 0 or (wsCleared or 0) > 0 then
            F.Debug("|cffFFAA00RepairLayouts:|r weakened soul custom", wsRemoved, "flag cleared", wsCleared)
        end
    end

    local total = #report.dropped + #report.reindexed + #report.rebuilt
    if total == 0 then return end

    -- keep a small record so a later bug report can show what was repaired
    CellDB["layoutRepair"] = {
        time = date("%Y-%m-%d %H:%M"),
        dropped = report.dropped,
        reindexed = report.reindexed,
        rebuilt = report.rebuilt,
    }

    F.Debug("|cffFFAA00RepairLayouts:|r dropped", #report.dropped,
        "reindexed", #report.reindexed, "rebuilt", #report.rebuilt,
        "restored", report.restored, "moved", report.moved, "filled", report.filled)
    F.Print("|cffFFAA00Cell|r " .. string.format(
        L["Your saved layout data was damaged (from an older version) and has been repaired automatically. %d problem(s) fixed."],
        total))
end

---------------------------------------------------------------------------
-- profile <-> defaults：把老存档当成"缺了一半默认值的新存档"补齐
---------------------------------------------------------------------------
--! 为什么修了两轮还有人截图"列表空 + 两个叹号"（9.9.16 的定性）：
--! 从别的分支（URF / CellForever，甚至就是同一目录名 AddOns\Cell 覆盖装的）接过来的
--! CellDB，`revise` 是 "r277..." 这种高版本号，于是 F.Revise() 里所有 `dbRevision < N`
--! 的迁移一条都不会跑；但数据本身是旧结构：
--!   * 后加的分组（raid_mythic / battleground40）在 layoutAutoSwitch 里没有条目
--!     ⇒ F.UpdateLayout 取到 layout == nil ⇒ Cell.vars.currentLayoutTable == nil
--!     ⇒ 指示器列表一列都不建、右边设置面板也一起空（两个空，其实同一个 nil）；
--!   * 后加的布局字段（main.roleOrder / barOrientation …）没有 ⇒ 设置页读 nil 抛错；
--!   * 指示器名单还是别的分支那套 ⇒ 结构性问题永远清不掉 ⇒ 叹号永远亮。
--! 所以这里不再信版本号，直接拿 Cell.defaults 当模板逐键补齐：只补缺失、绝不覆盖。
local function MergeMissingDefaults(target, defaults)
    if type(target) ~= "table" or type(defaults) ~= "table" then return 0 end

    local filled = 0
    for key, value in pairs(defaults) do
        local current = target[key]
        if type(value) == "table" then
            if type(current) ~= "table" then
                -- 老存档把表存成了字符串 / 布尔 / 数字：整份换回默认值
                target[key] = F.Copy(value)
                filled = filled + 1
            else
                filled = filled + MergeMissingDefaults(current, value)
            end
        elseif current == nil then
            target[key] = value
            filled = filled + 1
        end
    end
    return filled
end

-- indicators 必须排除：它是数组（1..builtIns 固定槽位），逐键补会往后面塞默认条目，
-- 把 RepairIndicators 的"按槽位归位"判定搅乱。
local layoutDefaultsNoIndicators
local function GetLayoutDefaultsWithoutIndicators()
    if layoutDefaultsNoIndicators then return layoutDefaultsNoIndicators end
    layoutDefaultsNoIndicators = {}
    for key, value in pairs(Cell.defaults.layout or {}) do
        if key ~= "indicators" then layoutDefaultsNoIndicators[key] = value end
    end
    return layoutDefaultsNoIndicators
end

-- 取布局表；不存在就按默认建一份。任何"布局名没有了"的调用方都应该走这里，
-- 而不是自己去 CellDB["layouts"][name] 拿一个 nil 然后让整块 UI 变空白。
function F.EnsureLayout(layoutName)
    if type(CellDB) ~= "table" then return nil end
    if type(Cell.defaults) ~= "table" or type(Cell.defaults.layout) ~= "table" then return nil end
    if type(CellDB["layouts"]) ~= "table" then CellDB["layouts"] = {} end

    local name = layoutName
    if type(name) ~= "string" or name == "" then name = "default" end

    local layout = CellDB["layouts"][name]
    if type(layout) ~= "table" then
        layout = F.Copy(Cell.defaults.layout)
        CellDB["layouts"][name] = layout
        F.Debug("|cffFFAA00EnsureLayout:|r created", name)
    end
    return layout, name
end

--! layoutAutoSwitch 是老存档里最容易缺东西的一块：默认表里有 8 个分组，
--! 而 F.UpdateLayout 直接 `Cell.vars.layoutAutoSwitch[layoutGroupType]` —— 缺一个键就是
--! layout == nil，于是 currentLayoutTable == nil，指示器页两个面板全空，且不会报错。
--! 9.9.15：第二轮布局判定从"位置"改成"团队真实人数"（1-10 / 11-15 / 16-25 / 26-40）。
--! 老存档的旧设定值不能丢：拿玩家真正设过的那个值当基准铺到四个新档位上，
--! 战场两档（1-15 / 16-40）再覆盖到人数最接近的 11-15 / 26-40。只跑一次。
local function MigrateRaidSizeLayout()
    if type(CellDB) ~= "table" then return end
    if CellDB["raidSizeLayoutMigrated"] then return end

    local autoSwitch = CellDB["layoutAutoSwitch"]
    if type(autoSwitch) ~= "table" then return end
    if type(Cell.RAID_SIZE_GROUP_TYPES) ~= "table" then return end
    CellDB["raidSizeLayoutMigrated"] = true

    local oldKeys = {"raid_outdoor", "raid_instance", "raid_mythic", "arena"}

    local function isSet(v)
        return type(v) == "string" and v ~= "" and v ~= "default"
    end

    for _, map in pairs(autoSwitch) do
        if type(map) == "table" then
            for _, groupTable in pairs(map) do
                if type(groupTable) == "table" then
                    local base
                    for _, oldKey in ipairs(oldKeys) do
                        if isSet(groupTable[oldKey]) then
                            base = groupTable[oldKey]
                            break
                        end
                    end
                    if base then
                        for _, key in ipairs(Cell.RAID_SIZE_GROUP_TYPES) do
                            if not isSet(groupTable[key]) then
                                groupTable[key] = base
                            end
                        end
                    end
                    if isSet(groupTable["battleground15"]) then
                        groupTable["raid_11_15"] = groupTable["battleground15"]
                    end
                    if isSet(groupTable["battleground40"]) then
                        groupTable["raid_26_40"] = groupTable["battleground40"]
                    end
                end
            end
        end
    end
end
F.MigrateRaidSizeLayout = MigrateRaidSizeLayout

function F.RepairAutoSwitch()
    if type(CellDB) ~= "table" then return 0 end
    if type(Cell.defaults.layoutAutoSwitch) ~= "table" then return 0 end
    if type(CellDB["layouts"]) ~= "table" then return 0 end

    -- 先把老键的设定搬到人数档位上（只跑一次），再补缺失的键
    MigrateRaidSizeLayout()

    local layouts = CellDB["layouts"]
    local defaults = Cell.defaults.layoutAutoSwitch
    local filled = 0

    if type(CellDB["layoutAutoSwitch"]) ~= "table" then
        CellDB["layoutAutoSwitch"] = {}
        filled = filled + 1
    end
    local autoSwitch = CellDB["layoutAutoSwitch"]

    -- role：三个角色各一张 groupType -> 布局名 的表
    if type(autoSwitch["role"]) ~= "table" then
        autoSwitch["role"] = {}
        filled = filled + 1
    end
    local roleTable = autoSwitch["role"]
    for _, roleName in ipairs({"TANK", "HEALER", "DAMAGER"}) do
        if type(roleTable[roleName]) ~= "table" then
            roleTable[roleName] = F.Copy(defaults)
            filled = filled + 1
        else
            filled = filled + MergeMissingDefaults(roleTable[roleName], defaults)
        end
    end

    -- 职业表：老结构可能少一层（分组名直挂布局名），那种表里全是字符串，
    -- 后面拿它当 `groupType -> 布局名` 的表用就会抛错。整表切成 {}（等于没单独设过），
    -- 效果是回落到 role 那套。
    for class, specTable in pairs(autoSwitch) do
        if class ~= "role" then
            if type(specTable) ~= "table" then
                autoSwitch[class] = {}
                filled = filled + 1
            else
                for spec, groupTable in pairs(specTable) do
                    if type(groupTable) ~= "table" then
                        specTable[spec] = nil
                        filled = filled + 1
                    else
                        --! 分专精表是当年从 role 表整份复制的，之后新加的档位键它没有；
                        --! 缺键会让 UpdateLayout 拿到 nil 布局名（列表空白 / 直接报错）。
                        filled = filled + MergeMissingDefaults(groupTable, defaults)
                    end
                end
            end
        end
    end

    -- 指向已删除布局的一律回落 default。以前这段是裸 pairs（没有一层 type 判断），
    -- 老结构里随便一条字符串就能让整段抛错、后面全不执行。
    for _, map in pairs(autoSwitch) do
        if type(map) == "table" then
            for _, groupTable in pairs(map) do
                if type(groupTable) == "table" then
                    for groupType, layout in pairs(groupTable) do
                        -- 布局名允许字符串和数字（老存档里出现过数字键的布局）
                        local kind = type(layout)
                        if layout ~= "hide" and ((kind ~= "string" and kind ~= "number") or not layouts[layout]) then
                            groupTable[groupType] = "default"
                            filled = filled + 1
                        end
                    end
                end
            end
        end
    end

    return filled
end

-- 一次把"老存档被当成正常存档"的所有后果补齐。幂等：健康存档一个值都不动。
-- 调用点：Core.lua 的 ADDON_LOADED（F.Revise 之前）、/cell repair、/cell fix。
function F.RepairProfile()
    if type(CellDB) ~= "table" then return end
    if type(Cell.defaults) ~= "table" then return end

    local filled = 0

    -- 1) 外观（设置页每一项都直接读这些键）
    if type(Cell.defaults.appearance) == "table" then
        if type(CellDB["appearance"]) ~= "table" then CellDB["appearance"] = {} end
        filled = filled + MergeMissingDefaults(CellDB["appearance"], Cell.defaults.appearance)
    end

    -- 2) 每个布局的字段（indicators 归 RepairLayouts 管）
    if type(Cell.defaults.layout) == "table" then
        if type(CellDB["layouts"]) ~= "table" then CellDB["layouts"] = {} end
        local shim = GetLayoutDefaultsWithoutIndicators()
        for _, layout in pairs(CellDB["layouts"]) do
            if type(layout) == "table" then
                filled = filled + MergeMissingDefaults(layout, shim)
            end
        end
        F.EnsureLayout("default")
    end

    -- 3) 指示器列表（按名归位 / 补缺 / 丢掉不认识的内置）
    local okLayouts, layoutsErr = pcall(F.RepairLayouts)
    if not okLayouts then F.Debug("|cffff7777RepairLayouts failed:|r", layoutsErr) end

    -- 4) 自动切换
    local okAuto, autoResult = pcall(F.RepairAutoSwitch)
    if okAuto then
        filled = filled + (tonumber(autoResult) or 0)
    else
        F.Debug("|cffff7777RepairAutoSwitch failed:|r", autoResult)
    end

    -- 5) 兜底验证：RepairIndicators 之后仍然"缺内置 / 不认识的内置 / 重复 / 名字空"的布局
    --    就整份重建。只有走到这里才会丢玩家位置，所以放最后，并且只在这种真修不好的情况下执行 ——
    --    宁可恢复默认，也不能留一个"列表永远空白 + 叹号永远亮"的死档。
    local rebuilt = {}
    if type(Cell.defaults.indicatorIndices) == "table" and type(CellDB["layouts"]) == "table" then
        for name, layout in pairs(CellDB["layouts"]) do
            if type(layout) == "table" and type(layout["indicators"]) == "table" then
                local seen, broken = {}, false
                for _, entry in pairs(layout["indicators"]) do
                    if type(entry) ~= "table" then
                        broken = true
                    elseif entry["type"] == "built-in" then
                        local indicatorName = entry["indicatorName"]
                        if not Cell.defaults.indicatorIndices[indicatorName] or seen[indicatorName] then
                            broken = true
                        else
                            seen[indicatorName] = true
                        end
                    end
                end
                if not broken then
                    for indicatorName in pairs(Cell.defaults.indicatorIndices) do
                        if not seen[indicatorName] then broken = true; break end
                    end
                end
                if broken and F.ForceRebuildLayout then
                    F.ForceRebuildLayout(name)
                    rebuilt[#rebuilt + 1] = tostring(name)
                end
            end
        end
    end

    if filled > 0 or #rebuilt > 0 then
        CellDB["profileRepair"] = {
            time = date("%Y-%m-%d %H:%M"),
            filled = filled,
            rebuilt = rebuilt,
            version = Cell.version,
        }
        F.Debug("|cffFFAA00RepairProfile:|r filled", filled, "rebuilt", table.concat(rebuilt, ","))
    end

    return filled, rebuilt
end

--! 强制把"配置类"存档写回默认值。这是留给玩家的最后一颗按钮：
--! 加载期自愈（RepairProfile）只补缺、不覆盖，所以它修不了"数据齐全但摆错了 / 结构对但
--! 内容让 UI 画不出来"的档；这种档以前只能删 SavedVariables，等于把点击施法也一起丢掉。
--! 这里只重置「布局 / 指示器 / 外观 / 自动切换」四块，点击施法、黑名单、昵称、
--! 备份、通知、代码片段全部保留。重置前强制做一份备份（关于 > 备份 里可还原）。
local RESET_PROFILE_KEYS = {"layouts", "layoutAutoSwitch", "appearance"}

-- 兼容性报告是纯读的（不写存档），重置完用它验收「指示器 / 关于 上的叹号是不是真的灭了」。
local function CountStructuralIssues()
    local ok, report = pcall(BuildCompatibilityReportData)
    if not ok or type(report) ~= "table" then return nil end
    return tonumber(report["structuralIssueCount"]) or 0
end

--! 重置只该清「损坏的内置结构」，不该删玩家自己建的指示器。最典型的就是 Healers：
--! 它是玩家通过首次运行 / 版本更新弹窗自建的 type="icons" 自定义指示器，不在默认的
--! 35 个内置里。以前 ResetProfile 把 layouts 整块清空再按默认重建，Healers 连同所有
--! 自建光环一起消失 —— 玩家看到的就是「重置后 HoTs / 圣光守望全没了，得手动加回来」。
--! 这里在清档前把所有「结构完整的自定义指示器」按布局名抢救出来，重建后再原样放回。
--! 只保留 type 合法 + name/indicatorName 都是非空串的条目：这类条目 RepairIndicators
--! 本来就会留在 customs 里，不会造成白板，也不计入 structuralIssueCount（叹号不会复燃）。
local function RescueCustomIndicators()
    local saved = {}
    if type(CellDB) ~= "table" or type(CellDB["layouts"]) ~= "table" then return saved end
    for layoutName, layout in pairs(CellDB["layouts"]) do
        if type(layout) == "table" and type(layout["indicators"]) == "table" then
            local customs = {}
            for _, ind in pairs(layout["indicators"]) do
                local legacyHealers = type(ind) == "table" and IsLegacyHealersEntry(ind)
                    and not KNOWN_INDICATOR_TYPES[ind["type"]]
                if type(ind) == "table" and ind["type"] ~= "built-in"
                    and (KNOWN_INDICATOR_TYPES[ind["type"]] or legacyHealers)
                    and ((type(ind["name"]) == "string" and ind["name"] ~= "") or legacyHealers)
                    and ((type(ind["indicatorName"]) == "string" and ind["indicatorName"] ~= "") or legacyHealers) then
                    if legacyHealers then
                        ind["type"] = "icons"
                        ind["name"] = "Healers"
                        ind["auraType"] = ind["auraType"] or "buff"
                        ind["castBy"] = ind["castBy"] or "me"
                        if ind["enabled"] == nil then ind["enabled"] = true end
                        ind["auras"] = type(ind["auras"]) == "table" and ind["auras"] or {}
                        ind["indicatorName"] = nil -- 交给 RestoreCustomIndicators 分配空闲名
                    end
                    customs[#customs + 1] = F.Copy(ind)
                end
            end
            if #customs > 0 then saved[layoutName] = customs end
        end
    end
    return saved
end

local function RestoreCustomIndicators(saved)
    local restored = 0
    if type(saved) ~= "table" or type(CellDB) ~= "table" or type(CellDB["layouts"]) ~= "table" then
        return restored
    end
    for layoutName, customs in pairs(saved) do
        local layout = CellDB["layouts"][layoutName]
        if type(layout) ~= "table" then
            -- 自建布局在重建时一起没了：按默认建一份再放回，别把里的自定义指示器丢了
            layout = F.Copy(Cell.defaults.layout)
            CellDB["layouts"][layoutName] = layout
        end
        if type(layout["indicators"]) ~= "table" then layout["indicators"] = {} end
        local usedNames, nextN = {}, 1
        for _, e in pairs(layout["indicators"]) do
            if type(e) == "table" and type(e["indicatorName"]) == "string" then
                usedNames[e["indicatorName"]] = true
            end
        end
        for _, ind in ipairs(customs) do
            local nm = ind["indicatorName"]
            if type(nm) ~= "string" or nm == "" then
                while usedNames["indicator" .. nextN] do nextN = nextN + 1 end
                nm = "indicator" .. nextN
                ind["indicatorName"] = nm
            end
            local exists = false
            for _, e in pairs(layout["indicators"]) do
                if type(e) == "table" and (e["indicatorName"] == nm
                    or (ind["name"] == "Healers" and e["name"] == "Healers")) then
                    exists = true
                    break
                end
            end
            if not exists then
                tinsert(layout["indicators"], ind)
                usedNames[nm] = true
                restored = restored + 1
            end
        end
    end
    return restored
end

--! 重置时把 Healers 增益补到版本权威清单。错过版本更新「补新法术」弹窗的玩家，
--! 其 Healers.auras 会停在旧列表里 —— 圣光守望 R1/R2/R3、道标、各职业 HoTs 全刷不出来。
--! 玩家点了重置就等于要一份「当前版本健康默认」，所以这里静默把缺失的默认法术补齐，
--! 不再依赖那次已被关掉的弹窗。已存在就补 auras；某个布局完全没有就按默认补建一个。
local function CompleteHealersAuras()
    local added, created = 0, 0
    if type(CellDB) ~= "table" or type(CellDB["layouts"]) ~= "table" then
        return added, created
    end
    if type(F.GetHealersDefaultSpells) ~= "function" then return added, created end
    local ok, defaultSpells = pcall(F.GetHealersDefaultSpells)
    if not ok or type(defaultSpells) ~= "table" or #defaultSpells == 0 then
        return added, created
    end
    for layoutName, layout in pairs(CellDB["layouts"]) do
        if type(layout) == "table" and type(layout["indicators"]) == "table" then
            local healers
            for _, ind in pairs(layout["indicators"]) do
                if type(ind) == "table"
                    and (ind["name"] == "Healers" or IsLegacyHealersEntry(ind)) then
                    healers = ind
                    break
                end
            end
            if healers then
                --! 老结构就算命中也要先迁成当前结构，否则补了 auras 也画不出来。
                if not KNOWN_INDICATOR_TYPES[healers["type"]] or healers["name"] ~= "Healers" then
                    healers["type"] = "icons"
                    healers["name"] = "Healers"
                    healers["auraType"] = healers["auraType"] or "buff"
                    healers["castBy"] = healers["castBy"] or "me"
                    if healers["enabled"] == nil then healers["enabled"] = true end
                    if type(healers["indicatorName"]) ~= "string" or healers["indicatorName"] == "" then
                        local used, n = {}, 1
                        for _, e in pairs(layout["indicators"]) do
                            if type(e) == "table" and type(e["indicatorName"]) == "string" then
                                used[e["indicatorName"]] = true
                            end
                        end
                        while used["indicator" .. n] do n = n + 1 end
                        healers["indicatorName"] = "indicator" .. n
                    end
                end
                if type(healers["auras"]) ~= "table" then healers["auras"] = {} end
                local seen = {}
                for _, id in ipairs(healers["auras"]) do seen[id] = true end
                for _, id in ipairs(defaultSpells) do
                    if not seen[id] then
                        tinsert(healers["auras"], id)
                        seen[id] = true
                        added = added + 1
                    end
                end
            elseif layoutName == "default" and type(F.MakeHealersIndicator) == "function" then
                -- 该布局一个 Healers 都没有（老分支白板 / 老存档）：按默认补建，避免重置后
                -- 这个布局一个治疗光环都不显示。用下一个空闲的 indicatorN 名字，别撞已有的。
                local used, maxN = {}, 0
                for _, ind in pairs(layout["indicators"]) do
                    if type(ind) == "table" and type(ind["indicatorName"]) == "string" then
                        used[ind["indicatorName"]] = true
                        local n = tonumber(ind["indicatorName"]:match("%d+"))
                        if n and n > maxN then maxN = n end
                    end
                end
                local name, i = nil, maxN + 1
                while true do
                    name = "indicator" .. i
                    if not used[name] then break end
                    i = i + 1
                end
                local madeOK, t = pcall(F.MakeHealersIndicator, name)
                if madeOK and type(t) == "table" then
                    tinsert(layout["indicators"], t)
                    created = created + 1
                    added = added + #(t["auras"] or {})
                end
            end
        end
    end
    return added, created
end

function F.ResetProfile(opts)
    opts = type(opts) == "table" and opts or {}
    if type(CellDB) ~= "table" then return false end
    if type(Cell.defaults) ~= "table" then return false end

    -- 0) 先抢救玩家自建的自定义指示器（Healers / 自建光环等）。必须发生在清 layouts 之前。
    local rescued = RescueCustomIndicators()

    -- 1) 先备份。备份失败也要继续（玩家是主动来重置的，不能因为备份挂住）。
    local backupOK = pcall(function()
        if F.CreateBackupSnapshot then
            F.CreateBackupSnapshot(opts["desc"] or (L["Auto backup before settings reset"] or "Auto backup before settings reset"), {
                ["tag"] = "Profile",
                ["type"] = "profile_reset",
                ["signature"] = "profile_reset",
            })
        end
    end)

    -- 2) 清掉配置块，清掉自愈留下的取证表（它们只记录旧结构，留着会误导下一次诊断）。
    for _, key in ipairs(RESET_PROFILE_KEYS) do
        CellDB[key] = nil
    end
    CellDB["brokenLayouts"] = nil
    CellDB["profileRepair"] = nil
    CellDB["layoutRepair"] = nil
    CellDB["profileReset"] = {
        ["time"] = date("%Y-%m-%d %H:%M"),
        ["version"] = Cell.version,
        ["backupOK"] = backupOK and true or false,
    }
    -- 重置完就是一个"当前版本的默认存档"，版本号也要跟上：否则
    -- GetCompatibilityReport 仍然报"存档版本过旧"，下次登录又弹一次重置框。
    if type(Cell.version) == "string" then CellDB["revise"] = Cell.version end
    -- 兼容性弹窗的"已忽略"标记一起清掉：重置完就是健康档，不该再问"要不要重置存档"。
    CellDB["compatibility"] = nil
    if type(CellCharacterDB) == "table" then
        CellCharacterDB["compatibility"] = nil
        if type(Cell.version) == "string" then CellCharacterDB["revise"] = Cell.version end
    end

    -- 3) 立刻按默认重建骨架，保证 reload 之前内存里也是可用的
    local ok, err = pcall(F.RepairProfile)
    if not ok then F.Debug("|cffff7777ResetProfile failed:|r", err) end

    -- indicatorPreview 不在 Cell.defaults 里（在 Core 里初始化），重置时要自己补，
    -- 否则指示器页签读 CellDB["indicatorPreview"]["scale"] 会直接抛错。
    if type(CellDB["indicatorPreview"]) ~= "table" then
        CellDB["indicatorPreview"] = {["scale"] = 2, ["showAll"] = false}
    end

    -- 4) 强制验收：指示器 / 关于 两个标签上的红叹号只看 structuralIssueCount，
    --    重置完必须是 0，否则玩家会觉得"点了重置还是没修好"（前四次就是栽在这）。
    --    正常情况第 3 步重建出来就干净；走到下面说明还有别的东西把布局写回了旧结构，
    --    那就一路升级到"整份按默认重建"，不允许留半成品。
    local structural = CountStructuralIssues()
    local rebuildPasses = 0

    if structural and structural > 0 then
        if type(CellDB["layouts"]) == "table" then
            local names = {}
            for name in pairs(CellDB["layouts"]) do names[#names + 1] = name end
            table.sort(names, function(a, b) return tostring(a) < tostring(b) end)
            for _, name in ipairs(names) do
                if F.ForceRebuildLayout then pcall(F.ForceRebuildLayout, name) end
            end
        end
        if F.EnsureLayout then pcall(F.EnsureLayout, "default") end
        structural = CountStructuralIssues()
        rebuildPasses = 1
    end

    if structural and structural > 0 then
        CellDB["layouts"] = nil
        pcall(F.RepairProfile)
        structural = CountStructuralIssues()
        rebuildPasses = 2
    end

    -- 4.5) 把抢救回来的自定义指示器放回重建后的布局。必须在所有整份重建之后做，
    --      否则 ForceRebuildLayout / 清空 layouts 又会把它们丢掉。自定义指示器不算
    --      结构性问题，放回不会让刚灭掉的叹号复燃。
    local restored = RestoreCustomIndicators(rescued)

    -- 4.6) 把 Healers 增益补到当前版本权威清单（含圣光守望 / 道标 / 各职业 HoTs）。
    --      必须在 Restore 之后做：放回的 Healers 带着存档里的旧 auras，这里才覆盖。
    local healersAurasAdded, healersCreated = CompleteHealersAuras()

    if type(CellDB["profileReset"]) == "table" then
        CellDB["profileReset"]["structural"] = structural
        CellDB["profileReset"]["rebuildPasses"] = rebuildPasses
        CellDB["profileReset"]["customIndicatorsRestored"] = restored
        CellDB["profileReset"]["healersAurasAdded"] = healersAurasAdded
        CellDB["profileReset"]["healersCreated"] = healersCreated
    end

    -- 5) 徽章 / 列表立刻按新存档重算，不用等 reload（战斗里也能重画，纯本地数据）
    if Cell.Fire then pcall(Cell.Fire, "UpdateCompatibilityReport") end
    if F.UpdateCompatibilityTabWarnings then pcall(F.UpdateCompatibilityTabWarnings) end
    if F.ReloadIndicatorList then pcall(F.ReloadIndicatorList) end

    if structural and structural > 0 then
        F.Print("|cffff6b6bCell|r " .. string.format(
            L["Settings were reset, but %d compatibility issue(s) remain. Type /cell diag for details."],
            structural))
    else
        F.Print("|cffFFAA00Cell|r " .. (L["Settings have been reset to defaults and the compatibility check is clean."]
            or "Settings have been reset to defaults and the compatibility check is clean."))
    end
    return true, structural
end

--! 老插件（URF / CellForever）存档的入口提示。
--! 静默迁移能保住数据，但老存档的布局名、指示器结构本来就是另一套，迁移完设置页
--! 经常是空的，玩家只会觉得插件坏了。首次登录先问一句：确认后走带备份的
--! F.ResetProfile（先抢救自建指示器，再按默认重建），完成立即自动 reload ——
--! 下次进来拿到的就是一份干净的当前版存档。只问一次，拒绝后不再纠缠。
--! 本会话是否已经接管过「老存档修复」提示。
--! PLAYER_ENTERING_WORLD 一次登录会来好几次（进世界、区域加载完成各一次），
--! 只靠存档上的持久标记挡不住第二次：第一次弹框并落标记之后，第二次就返回 false
--! 继续往下走，把 Healers 补法术框也弹出来 —— 两个窗口叠在一起，玩家不知道点哪个。
local legacyPromptTaken = false

--! 「这份存档还在等玩家决定要不要修」：本会话已接管、或存档标记了 legacyMigrated 且还没问过。
--! 更新记录 / 补法术提示都要先问它，老存档这一登录只允许有「修复」一个框。
function F.IsLegacyProfilePending()
    if legacyPromptTaken then return true end
    if type(CellDB) ~= "table" then return false end
    local compat = CellDB["compatibility"]
    if type(compat) ~= "table" then return false end
    return (compat["legacyMigrated"] and not compat["legacyResetPrompted"]) and true or false
end

function F.PromptLegacyProfileReset()
    if legacyPromptTaken then return true end
    if not F.IsLegacyProfilePending() then return false end
    local compat = GetCompatibilityDB()
    if type(compat) ~= "table" then return false end
    --! 战斗中不弹：重置要动布局，重载会把玩家从战斗里踢出去。
    if InCombatLockdown and InCombatLockdown() then return false end
    if type(Cell.CreateConfirmPopup) ~= "function" then return false end

    -- 本会话接管：PEW 第二次进来也继续算"待处理"，免得把补法术框也弹了。
    --! 持久标记挪到玩家真的点了按钮时才落（见下面两个回调）—— 弹窗没弹出来、
    --! 或者玩家直接退了游戏，下次登录还要再问一次，不能白烧掉这次机会。
    legacyPromptTaken = true
    --! 老存档不是"全新安装"：老分支的存档里常残留 firstRun = true（玩家的 vB0.2 就是），
    --! 不清掉的话 F.FirstRun() 会在 PEW 里抢先弹"补法术"框，两秒后修复框再弹在同一个
    --! 位置，玩家看到的就是两个框叠死、点哪个都不知道。
    if CellDB["firstRun"] then CellDB["firstRun"] = false end

    --! 延迟 2 秒再弹：PLAYER_ENTERING_WORLD 这一帧 Cell 的锚点框和弹窗模板都还没就绪，
    --! 上一版就是因为这个竞争，首次登录弹不出来、要 /reload 才弹。
    C_Timer.After(2, function()
        if type(CellDB) ~= "table" then return end
        local parent = (Cell.frames and Cell.frames.anchorFrame) or _G.UIParent
        if not parent then return end

        local text = L["Your save comes from the old CellForever / URF Forever add-on, so the settings pages may look empty."]
            .. "\n\n" .. L["Repair it now? Cell backs up the current save first, rebuilds layouts and indicators with defaults, keeps your custom indicators (such as Healers), and reloads the UI automatically afterwards."]

        local popup = Cell.CreateConfirmPopup(parent, 330, text,
            function() -- 是：带备份重建 + 自动重载
                if type(CellDB) == "table" then
                    local c = GetCompatibilityDB()
                    if type(c) == "table" then c["legacyResetPrompted"] = true end
                end
                local ok = F.ResetProfile and F.ResetProfile({["desc"] = L["Auto backup before settings reset"]})
                if not ok then
                    F.Print("|cffff6b6bCell|r " .. L["The save could not be repaired automatically. Type /cell diag for details."])
                    return
                end
                F.Print("|cffFFAA00Cell|r " .. L["Save repaired. Reloading the UI..."])
                ReloadUI()
            end,
            function() -- 否：保留静默迁移的结果
                local c = GetCompatibilityDB()
                if type(c) == "table" then c["legacyResetPrompted"] = true end
                F.Print("|cffFFAA00Cell|r " .. L["Current save kept. You can repair it later with Reset in Options > About."])
            end,
            nil, nil, nil, "legacyProfileReset")
        if popup and popup.SetPoint then pcall(popup.SetPoint, popup, "TOPLEFT") end
    end)
    return true
end

---------------------------------------------------------------------------
-- last-resort rebuild + diagnostics
---------------------------------------------------------------------------
-- 把某个布局整个按默认值重建。只用在"存档坏到指示器列表一行都画不出来"的情况：
-- 那种数据本来就没有可用内容，白板比丢布局更糟。旧表留一份在 CellDB.brokenLayouts
-- （只用于事后取证，任何读取路径都不碰它）。
function F.ForceRebuildLayout(layoutName)
    if type(CellDB) ~= "table" then return false end
    if type(Cell.defaults) ~= "table" or type(Cell.defaults.layout) ~= "table" then return false end

    local name = layoutName or "default"
    if type(CellDB["layouts"]) ~= "table" then CellDB["layouts"] = {} end

    local old = CellDB["layouts"][name]
    if type(old) == "table" then
        CellDB["brokenLayouts"] = CellDB["brokenLayouts"] or {}
        CellDB["brokenLayouts"][name] = old -- 只留最近一次，别让存档无限膨胀
    end

    local fresh = F.Copy(Cell.defaults.layout)
    if type(old) == "table" and old["syncWith"] then fresh["syncWith"] = old["syncWith"] end
    CellDB["layouts"][name] = fresh

    if Cell.vars and Cell.vars.currentLayout == name then
        Cell.vars.currentLayoutTable = fresh
    end

    F.Debug("|cffFFAA00ForceRebuildLayout:|r", name)
    F.Print("|cffff6b6bCell|r " .. string.format(
        L["Layout '%s' was damaged beyond repair and has been rebuilt with default indicators."], tostring(name)))
    return true
end

-- /cell diag：一次性把"指示器列表空白 / 叹号"需要的全部证据打出来。
-- 之前两轮反馈都只能看到"空"和"叹号"，猜了两轮，所以这次让面板本身说话。
function F.DiagDump()
    local function P(...) F.Print("|cff7fd1ff[Diag]|r", ...) end

    P("Cell", tostring(Cell.version), "| 存档版本", tostring(CellDB and CellDB["revise"]), "| 界面", tostring(Cell.isRetail and "retail" or "classic"))

    local layouts = CellDB and CellDB["layouts"]
    if type(layouts) ~= "table" then
        P("layouts 不存在或不是 table：", type(layouts))
    else
        local names = {}
        for name in pairs(layouts) do names[#names + 1] = tostring(name) end
        table.sort(names)
        local parts = {}
        for _, name in ipairs(names) do
            local layout = layouts[name]
            local count = "?"
            if type(layout) == "table" and type(layout["indicators"]) == "table" then
                local c = 0
                for _ in pairs(layout["indicators"]) do c = c + 1 end
                count = tostring(c)
            end
            parts[#parts + 1] = name .. "(" .. count .. ")"
        end
        P("布局数", tostring(#names), ":", table.concat(parts, " "))
    end

    local current = Cell.vars and Cell.vars.currentLayout
    local currentTable = CellDB and CellDB["layouts"] and CellDB["layouts"][current]
    P("当前布局", tostring(current), "| 表存在", tostring(type(currentTable) == "table"),
        "| vars 指向同一个表", tostring(currentTable ~= nil and Cell.vars.currentLayoutTable == currentTable))

    --! 「列表空」的最常见真因就在这一行：自动切换指向一个不存在的布局名 ⇒
    --! currentLayoutTable == nil ⇒ 列表和设置面板一起空，而且不报错。
    do
        local autoSwitch = CellDB and CellDB["layoutAutoSwitch"]
        local roleTable = type(autoSwitch) == "table" and type(autoSwitch["role"]) == "table"
            and autoSwitch["role"][Cell.vars.playerSpecRole] or nil
        local groupType = Cell.vars and Cell.vars.layoutGroupType
        local target = (type(roleTable) == "table" and groupType) and roleTable[groupType] or nil
        P("自动切换", tostring(Cell.vars and Cell.vars.layoutAutoSwitchBy), "| 分组", tostring(groupType),
            "| 目标", tostring(target), "| 目标布局存在",
            tostring(type(target) == "string" and type((CellDB["layouts"] or {})[target]) == "table"))
        local missing = {}
        for _, roleName in ipairs({"TANK", "HEALER", "DAMAGER"}) do
            local map = type(autoSwitch) == "table" and type(autoSwitch["role"]) == "table" and autoSwitch["role"][roleName]
            if type(map) ~= "table" then
                missing[#missing + 1] = roleName .. "=无"
            else
                for name in pairs(Cell.defaults.layoutAutoSwitch or {}) do
                    if map[name] == nil then missing[#missing + 1] = roleName .. "." .. name .. "=缺" end
                end
            end
        end
        P("自动切换缺口", #missing == 0 and "无" or table.concat(missing, " "))
    end

    local profileRepair = CellDB and CellDB["profileRepair"]
    if type(profileRepair) == "table" then
        P("上次补默认值", tostring(profileRepair["time"]), "|", tostring(profileRepair["version"]),
            "| 补了", tostring(profileRepair["filled"]), "个键 | 重建布局:",
            table.concat(profileRepair["rebuilt"] or {}, ","))
    else
        P("上次补默认值：无记录")
    end

    local repair = CellDB and CellDB["layoutRepair"]
    if type(repair) == "table" then
        P("上次修复", tostring(repair["time"]), "| dropped", tostring(#(repair["dropped"] or {})),
            "reindexed", tostring(#(repair["reindexed"] or {})), "rebuilt", tostring(#(repair["rebuilt"] or {})))
        for _, name in ipairs(repair["dropped"] or {}) do P("  丢弃:", tostring(name)) end
    else
        P("上次修复：无记录")
    end

    -- 扫一遍所有布局里"画不出来"的条目
    local bad, checked = {}, 0
    for name, layout in pairs(layouts or {}) do
        if type(layout) == "table" and type(layout["indicators"]) == "table" then
            for index, entry in pairs(layout["indicators"]) do
                checked = checked + 1
                if type(entry) ~= "table" then
                    bad[#bad + 1] = ("%s[%s] 不是 table (%s)"):format(tostring(name), tostring(index), type(entry))
                elseif type(entry["name"]) ~= "string" or entry["name"] == "" then
                    bad[#bad + 1] = ("%s[%s] name 为空 (indicatorName=%s, type=%s)"):format(
                        tostring(name), tostring(index), tostring(entry["indicatorName"]), tostring(entry["type"]))
                elseif entry["type"] == "built-in" and not (Cell.defaults.indicatorIndices or {})[entry["indicatorName"]] then
                    bad[#bad + 1] = ("%s[%s] 不认识的内置指示器 %s"):format(
                        tostring(name), tostring(index), tostring(entry["indicatorName"]))
                end
            end
        end
    end
    P("扫描条目", tostring(checked), "| 可疑", tostring(#bad))
    for i = 1, math.min(#bad, 8) do P("  可疑:", bad[i]) end

    local report = F.GetCompatibilityReport and F.GetCompatibilityReport()
    if report then
        P("兼容性：结构性", tostring(report.structuralIssueCount or 0), "| 全部", tostring(report.issueCount or 0))
        for line in string.gmatch(report.text or "", "[^\n]+") do
            P("  ", line)
        end
    end

    local lastError = Cell.vars and Cell.vars.lastError
    if type(lastError) == "table" then
        P("最后一条报错", tostring(lastError["time"] or ""), ":", tostring(lastError["msg"] or ""))
    else
        P("最后一条报错：无")
    end

    --! 指示器页签自己记的失败原因（构建面板抛错 / 列表画不出来）。玩家截图只有
    --! "两个空白"，这一行就是唯一能说清楚是哪一步断了的证据。
    P("指示器页签最后失败:", tostring(Cell.vars and Cell.vars.lastIndicatorListError or "无"))
end
