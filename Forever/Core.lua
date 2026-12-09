---@class Cell
local Cell = select(2, ...)
_G.Cell = Cell

---@class Cell
---@field defaults table
---@field frames table
---@field vars table
---@field snippetVars table
---@field funcs CellFuncs
---@field iFuncs CellIndicatorFuncs
---@field bFuncs CellUnitButtonFuncs
---@field uFuncs CellUtilityFuncs
---@field animations CellAnimations

Cell.defaults = {}
Cell.frames = {}
Cell.vars = {}
Cell.snippetVars = {}
Cell.funcs = {}
Cell.iFuncs = {}
Cell.bFuncs = {}
Cell.uFuncs = {}
Cell.animations = {}

-- unit button data (SecureGroupHeader child frames; must exist before UnitButton)
Cell.buttonData = Cell.buttonData or setmetatable({}, { __mode = "k" })

--! 记下最后一条 Lua 报错，供 /cell diag 取证：玩家反馈"空白/叹号"时，没有报错原文
--! 就只能靠猜（前两轮就是这么白猜的）。只保留最近一条，链路照旧转给原来的处理函数，
--! 不影响暴雪或别的插件的报错显示。
do
    local ok, prev = pcall(geterrorhandler)
    if ok and type(prev) == "function" and not Cell._errorHandlerHooked then
        Cell._errorHandlerHooked = true
        local ok2, setter = pcall(function() return seterrorhandler end)
        if ok2 and type(setter) == "function" then
            pcall(setter, function(msg)
                Cell.vars.lastError = {
                    msg = tostring(msg),
                    time = (type(date) == "function") and date("%m-%d %H:%M:%S") or "?",
                }
                return prev(msg)
            end)
        end
    end
end

function Cell.funcs.GetButtonData(button)
    if not button then
        return {}
    end
    local d = Cell.buttonData[button]
    if not d then
        d = {}
        Cell.buttonData[button] = d
    end
    return d
end

function Cell.funcs.BD(button)
    return Cell.funcs.GetButtonData(button)
end

-- Provide safe accent-color fallbacks before Widgets.lua initializes its
-- richer helpers. This keeps later files from exploding if a mixed install
-- loads newer callers before the real widget helpers are available.
if not Cell.GetAccentColorRGB then
    local fallbackAccentColor = {0.7, 0.7, 0.7}
    local fallbackAccentColorString = "|cFFB2B2B2"

    local function ClampColorComponent(value)
        value = tonumber(value) or 0
        if value < 0 then return 0 end
        if value > 1 then return 1 end
        return value
    end

    local function UpdateFallbackAccentColorString()
        fallbackAccentColorString = ("|cFF%02X%02X%02X"):format(
            floor(ClampColorComponent(fallbackAccentColor[1]) * 255 + 0.5),
            floor(ClampColorComponent(fallbackAccentColor[2]) * 255 + 0.5),
            floor(ClampColorComponent(fallbackAccentColor[3]) * 255 + 0.5)
        )
    end

    function Cell.OverrideAccentColor(cTable)
        if type(cTable) ~= "table" then return end

        fallbackAccentColor[1] = ClampColorComponent(cTable[1] or fallbackAccentColor[1])
        fallbackAccentColor[2] = ClampColorComponent(cTable[2] or fallbackAccentColor[2])
        fallbackAccentColor[3] = ClampColorComponent(cTable[3] or fallbackAccentColor[3])
        UpdateFallbackAccentColorString()
    end

    function Cell.GetAccentColorRGB()
        return unpack(fallbackAccentColor)
    end

    function Cell.GetAccentColorTable(alpha)
        if alpha then
            return {fallbackAccentColor[1], fallbackAccentColor[2], fallbackAccentColor[3], alpha}
        end

        return fallbackAccentColor
    end

    function Cell.GetAccentColorString()
        return fallbackAccentColorString
    end

    function Cell.ColorFontStringWithAccentColor(fs)
        if fs and fs.SetTextColor then
            fs:SetTextColor(unpack(fallbackAccentColor))
        end
    end

    function Cell.WrapTextInAccentColor(text)
        if WrapTextInColorCode then
            return WrapTextInColorCode(text, fallbackAccentColorString)
        end

        return fallbackAccentColorString .. text .. "|r"
    end
end

---@class CellFuncs
local F = Cell.funcs
local I = Cell.iFuncs
---@type PixelPerfectFuncs
local P = Cell.pixelPerfectFuncs
local L = Cell.L

-- sharing version check
Cell.MIN_VERSION = 246
Cell.MIN_CLICKCASTINGS_VERSION = 246
Cell.MIN_LAYOUTS_VERSION = 246
Cell.MIN_INDICATORS_VERSION = 246
Cell.MIN_DEBUFFS_VERSION = 246
Cell.MIN_QUICKASSIST_VERSION = 246


function F.Debug(arg, ...)
    if not (CellDB and CellDB["general"] and CellDB["general"]["debugMode"]) then return end
    if type(arg) == "string" or type(arg) == "number" then
        if F.DebugLog then
            local parts = {tostring(arg)}
            for i = 1, select("#", ...) do
                parts[#parts + 1] = tostring(select(i, ...))
            end
            F.DebugLog(table.concat(parts, " "))
        end
    elseif type(arg) == "table" then
        DevTools_Dump(arg)
    elseif type(arg) == "function" then
        arg(...)
    elseif arg == nil then
        return true
    end
end

function F.Print(msg)
    print("|cFFFF3030[Cell]|r " .. msg)
end

--------------------------------------------------
-- CellParent
--------------------------------------------------
local CellParent = CreateFrame("Frame", "CellParent", UIParent)
CellParent:SetAllPoints(UIParent)
CellParent:SetFrameLevel(0)

-------------------------------------------------
-- layout
-------------------------------------------------
local delayedLayoutGroupType

--! 幂等缓存：记录每个分组档「上一次真正铺过的布局名」。
--! 组队/退组只是切档、布局名没变时，三套框体和三个光环模块都可以跳过重铺
--! （各订阅者自己判断，见 Groups/*.lua 的 UpdateLayout 注册处）。
--! 玩家改布局、登录、导入布局时 Fire 不带 reason，行为与以前完全一致。
local lastLayoutByGroup = {}
Cell._lastLayoutByGroup = lastLayoutByGroup
local delayedFrame = CreateFrame("Frame")
delayedFrame:SetScript("OnEvent", function()
    delayedFrame:UnregisterEvent("PLAYER_REGEN_ENABLED")
    F.UpdateLayout(delayedLayoutGroupType)
end)

function F.UpdateLayout(layoutGroupType)
    if InCombatLockdown() then
        F.Debug("|cFF7CFC00F.UpdateLayout(\""..layoutGroupType.."\") DELAYED")
        delayedLayoutGroupType = layoutGroupType
        delayedFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
    else
        F.Debug("|cFF7CFC00F.UpdateLayout(\""..layoutGroupType.."\")")

        --! 老存档的 layoutAutoSwitch 可能缺整张 role 表、缺某个分组键，甚至少一层结构。
        --! 这里全部按"拿不到就用默认表"处理：以前直接索引，缺一个键就是
        --! layout == nil -> currentLayoutTable == nil -> 指示器列表和设置面板一起空白。
        local autoSwitchDB = CellDB["layoutAutoSwitch"]
        if type(autoSwitchDB) ~= "table" then
            autoSwitchDB = nil
        end
        local classTable = autoSwitchDB and autoSwitchDB[Cell.vars.playerClass]
        local specTable = type(classTable) == "table" and classTable[Cell.vars.playerSpecID] or nil
        local roleTable = (autoSwitchDB and type(autoSwitchDB["role"]) == "table")
            and autoSwitchDB["role"][Cell.vars.playerSpecRole] or nil

        if type(roleTable) ~= "table" and F.RepairAutoSwitch then
            F.RepairAutoSwitch()
            autoSwitchDB = CellDB["layoutAutoSwitch"]
            roleTable = (type(autoSwitchDB) == "table" and type(autoSwitchDB["role"]) == "table")
                and autoSwitchDB["role"][Cell.vars.playerSpecRole] or nil
        end

        if type(specTable) == "table" then
            Cell.vars.layoutAutoSwitchBy = "spec"
            Cell.vars.layoutAutoSwitch = specTable
        else
            Cell.vars.layoutAutoSwitchBy = "role"
            -- 兜底给一份副本：Layouts.lua 会往 Cell.vars.layoutAutoSwitch 里写值，
            -- 直接把 Cell.defaults 交出去会污染默认表。
            Cell.vars.layoutAutoSwitch = type(roleTable) == "table" and roleTable
                or F.Copy(Cell.defaults.layoutAutoSwitch or {})
        end

        --! 老的分专精表可能还没有新的人数额位键，取不到就按 default，绝不能让
        --! layout 是 nil 再拿去 CellDB["layouts"][nil] / EnsureLayout(nil)。
        local layout = Cell.vars.layoutAutoSwitch[layoutGroupType] or "default"
        Cell.vars.layoutGroupType = layoutGroupType

        if layout == "hide" then
            Cell.vars.isHidden = true
            local defaultTable = F.EnsureLayout and F.EnsureLayout("default") or nil
            Cell.vars.currentLayout = "default"
            Cell.vars.currentLayoutTable = defaultTable or (CellDB["layouts"] and CellDB["layouts"]["default"])
        else
            Cell.vars.isHidden = false
            --! 自动切换指向一个已经不存在的布局名（旧分支自带、后来被删掉的布局）时，
            --! 以前这里就是 currentLayoutTable = nil，两个面板全空的起点。当场建出来。
            local layoutTable = CellDB["layouts"] and CellDB["layouts"][layout]
            if type(layoutTable) ~= "table" and F.EnsureLayout then
                layoutTable, layout = F.EnsureLayout(layout)
            end
            Cell.vars.currentLayout = layout
            Cell.vars.currentLayoutTable = layoutTable
                or (CellDB["layouts"] and CellDB["layouts"]["default"])
        end

        --! 只有这一档的布局真的换了才清 _indicatorsReady 让指示器重建。
        --! 以前是无条件清：进组、退组各清一次，配合「同布局名跳过重铺」会把
        --! 已经建好的按钮误判成没建，反而又走一遍全量重建。
        local builtForThisLayout = Cell._activeLayouts
            and Cell._activeLayouts[layoutGroupType] == layout
        if lastLayoutByGroup[layoutGroupType] ~= layout and not builtForThisLayout then
            F.IterateAllUnitButtons(function(b)
                F.BD(b)._indicatorsReady = nil
            end, true)
        end
        lastLayoutByGroup[layoutGroupType] = layout

        --! 第三位 "switch" 告诉订阅者：这是组队/退组/切档，不是玩家在改布局。
        --! 订阅者据此做幂等判断（同布局名直接返回），省掉整套重铺。
        Cell.Fire("UpdateLayout", layout, nil, "switch")
        -- Aura displays already refresh from UpdateLayout above.
        Cell.Fire("UpdateIndicators", nil, nil, nil, nil, "switch")
    end
end

-- layout auto switch
local instanceType

--! 第二轮布局判定只看团队真实人数，不再看"在野外 / 在副本 / 在史诗 / 在战场"。
--! 官方团本人数是 10 / 20 / 40，档位定为 1-13 / 14-15 / 16-25 / 26-40：
--! 10 人档放宽到 13 人（14 人才切 15 档），20 人档放宽到 25 人（26 人才切 40 档），
--! 给多组/掉线留余地；战歌 10 / 阿拉希 15 / 奥山 40 仍落在 10 / 15 / 40 档上；
--! 副本、团本、战场里 GetNumGroupMembers() 读到的都是真实参战人数（战歌 8 人实测 n=8，
--! 不是副本上限 10），所以同一套人数档位就能覆盖全部团队场景。
--! 键名仍沿用 raid_16_25 / raid_26_40：CellDB["layoutAutoSwitch"] 按这三个键存玩家选的布局，
--! 改名会让老存档的设定丢失，所以键名不动，只有显示文案与判定阈值改成 20 / 40。
Cell.RAID_SIZE_GROUP_TYPES = {"raid_1_10", "raid_11_15", "raid_16_25", "raid_26_40"}
--! 面板上显示的人数说法（"团队10人" 这类），只用于文案，不参与判定。
Cell.RAID_SIZE_LABELS = {"10", "15", "20", "40"}

local RAID_SIZE_GROUP_TYPES = Cell.RAID_SIZE_GROUP_TYPES

local function GetRaidSizeGroupType(n)
    if not n or n <= 13 then
        return RAID_SIZE_GROUP_TYPES[1]
    elseif n <= 15 then
        return RAID_SIZE_GROUP_TYPES[2]
    elseif n <= 25 then
        return RAID_SIZE_GROUP_TYPES[3]
    else
        return RAID_SIZE_GROUP_TYPES[4]
    end
end
Cell.GetRaidSizeGroupType = GetRaidSizeGroupType

local function PreUpdateLayout()
    if not (Cell.vars.playerSpecID and Cell.vars.playerSpecRole) then return end

    local groupN = GetNumGroupMembers() or 0
    Cell.vars.raidSize = groupN
    -- 老字段：只给旧 snippet / 其它模块读，不再参与布局判定。
    if instanceType == "pvp" then
        Cell.vars.inBattleground = groupN > 15 and 40 or 15
    elseif instanceType == "arena" then
        Cell.vars.inBattleground = 5
    else
        Cell.vars.inBattleground = false
    end

    if instanceType == "pvp" or instanceType == "arena" then
        --! 战场/竞技场一定是团队：别被 groupType 那一秒的延迟带成单人/小队布局。
        F.UpdateLayout(GetRaidSizeGroupType(groupN))
    elseif Cell.vars.groupType == "solo" then
        F.UpdateLayout("solo")
    elseif Cell.vars.groupType == "party" then
        F.UpdateLayout("party")
    else -- raid
        F.UpdateLayout(GetRaidSizeGroupType(groupN))
    end
end

--! 团队人数变化时 groupType 仍然是 raid，不会触发 GroupTypeChanged，这里补一次判定。
--! 只有档位真的变了才重算布局；战斗中切换依旧走 UpdateLayout 的延迟，脱战才生效。
local function MaybeUpdateRaidSizeLayout()
    if Cell.vars.groupType ~= "raid" and instanceType ~= "pvp" and instanceType ~= "arena" then
        return false
    end
    local groupN = GetNumGroupMembers() or 0
    if GetRaidSizeGroupType(groupN) ~= Cell.vars.layoutGroupType then
        F.Debug("|cffffbb77RaidSizeChanged:|r", groupN, "->", GetRaidSizeGroupType(groupN))
        PreUpdateLayout()
        return true
    end
    return false
end
Cell.RegisterCallback("GroupTypeChanged", "Core_GroupTypeChanged", PreUpdateLayout)
Cell.RegisterCallback("SpecChanged", "Core_SpecChanged", PreUpdateLayout)
Cell.RegisterCallback("LayoutAutoSwitchChanged", "Core_LayoutAutoSwitchChanged", PreUpdateLayout)

-------------------------------------------------
-- events
-------------------------------------------------
local eventFrame = CreateFrame("Frame")
eventFrame:RegisterEvent("VARIABLES_LOADED")
eventFrame:RegisterEvent("ADDON_LOADED")
eventFrame:RegisterEvent("PLAYER_LOGIN")
-- eventFrame:RegisterEvent("LOADING_SCREEN_DISABLED")

-- function eventFrame:LOADING_SCREEN_DISABLED()
--     if not InCombatLockdown() and not UnitAffectingCombat("player") then
--         F.Debug("|cffbbbbbbLOADING_SCREEN_DISABLED: |cffff7777collectgarbage")
--         collectgarbage("collect")
--     end
-- end

function eventFrame:VARIABLES_LOADED()
    SetCVar("predictedHealth", 1)
end

local IsInRaid = IsInRaid
local IsInGroup = IsInGroup
local GetNumGroupMembers = GetNumGroupMembers
local GetRaidRosterInfo = GetRaidRosterInfo
local UnitGUID = UnitGUID
-- local IsInBattleGround = C_PvP.IsBattleground -- NOTE: can't get valid value immediately after PLAYER_ENTERING_WORLD
local GetAddOnMetadata = C_AddOns and C_AddOns.GetAddOnMetadata or GetAddOnMetadata

-- local cellLoaded, omnicdLoaded
function eventFrame:ADDON_LOADED(arg1)
    if arg1 == "Cell" then
        -- cellLoaded = true
        eventFrame:UnregisterEvent("ADDON_LOADED")

        if type(CellDB) ~= "table" then CellDB = {} end
        if type(CellDBBackup) ~= "table" then CellDBBackup = {} end

        if type(CellDB["optionsFramePosition"]) ~= "table" then CellDB["optionsFramePosition"] = {} end

        if type(CellDB["indicatorPreview"]) ~= "table" then
            CellDB["indicatorPreview"] = {
                ["scale"] = 2,
                ["showAll"] = false,
            }
        end

        if type(CellDB["customTextures"]) ~= "table" then CellDB["customTextures"] = {} end

        if type(CellDB["snippets"]) ~= "table" then CellDB["snippets"] = {} end
        if not CellDB["snippets"][0] then CellDB["snippets"][0] = F.GetDefaultSnippet() end

        if type(CellDB["midnightTools"]) ~= "table" then
            CellDB["midnightTools"] = {
                ["showQueueIndicator"] = true,
            }
        end
        if CellDB["midnightTools"]["showQueueIndicator"] == nil then
            CellDB["midnightTools"]["showQueueIndicator"] = true
        end
        if type(CellDB["systemTools"]) ~= "table" then
            CellDB["systemTools"] = {
                ["autoBackupsEnabled"] = true,
                ["maxAutoBackups"] = 12,
                ["maxNotifications"] = 40,
            }
        end
        if CellDB["systemTools"]["autoBackupsEnabled"] == nil then
            CellDB["systemTools"]["autoBackupsEnabled"] = true
        end
        if CellDB["systemTools"]["maxAutoBackups"] == nil then
            CellDB["systemTools"]["maxAutoBackups"] = 12
        end
        if CellDB["systemTools"]["maxNotifications"] == nil then
            CellDB["systemTools"]["maxNotifications"] = 40
        end
        if type(CellDB["addonNotifications"]) ~= "table" then
            CellDB["addonNotifications"] = {}
        end

        Cell.vars.playerClass, Cell.vars.playerClassID = UnitClassBase("player")

        -- general --------------------------------------------------------------------------------
        if type(CellDB["general"]) ~= "table" then
            CellDB["general"] = {
                ["enableTooltips"] = false,
                ["hideTooltipsInCombat"] = true,
                ["tooltipsPosition"] = {"BOTTOMLEFT", "Default", "TOPLEFT", 0, 15},
                ["hideBlizzardParty"] = true,
                ["hideBlizzardRaid"] = true,
                ["hideBlizzardRaidManager"] = true,
                ["suppressLuaErrors"] = true,
                ["locked"] = false,
                ["fadeOut"] = false,
                ["menuPosition"] = "top_bottom",
                ["alwaysUpdateAuras"] = false,
                ["framePriority"] = {
                    {"Main", true},
                    {"Spotlight", false},
                    {"Quick Assist", false},
                },
                ["useCleuHealthUpdater"] = false,
                ["translit"] = false,
                ["localeOverride"] = "auto",
                ["debugMode"] = false,
                ["debugCategories"] = {["layout"] = true, ["comm"] = true, ["errors"] = true, ["other"] = true},
            }
        end
        if CellDB["general"]["localeOverride"] == nil then CellDB["general"]["localeOverride"] = "auto" end
        if CellDB["general"]["suppressLuaErrors"] == nil then CellDB["general"]["suppressLuaErrors"] = true end
        if CellDB["general"]["debugMode"] == nil then CellDB["general"]["debugMode"] = false end
        if type(CellDB["general"]["debugCategories"]) ~= "table" then
            CellDB["general"]["debugCategories"] = {["layout"] = true, ["comm"] = true, ["errors"] = true, ["other"] = true}
        end
        Cell.vars.alwaysUpdateAuras = CellDB["general"]["alwaysUpdateAuras"]

        -- nicknames ------------------------------------------------------------------------------
        if type(CellDB["nicknames"]) ~= "table" then
            CellDB["nicknames"] = {
                ["mine"] = "",
                ["sync"] = false,
                ["custom"] = false,
                ["list"] = {},
                ["blacklist"] = {},
            }
        end

        -- tools ----------------------------------------------------------------------------------
        -- NOTE: a save written by another Cell build can carry a *partial* tools table, so the
        -- old whole-table check let it through and BattleRes/RaidTools then errored on a nil
        -- field (e.g. ["battleResTimer"]). Fill in per key instead of only when tools is missing.
        if type(CellDB["tools"]) ~= "table" then
            CellDB["tools"] = {}
        end
        if type(CellDB["tools"]["battleResTimer"]) ~= "table" then
            CellDB["tools"]["battleResTimer"] = {true, false, {}}
        end
        if type(CellDB["tools"]["buffTracker"]) ~= "table" then
            CellDB["tools"]["buffTracker"] = {false, "left-to-right", 32, {}, {}}
        end
        if type(CellDB["tools"]["deathReport"]) ~= "table" then
            CellDB["tools"]["deathReport"] = {false, 10}
        end
        if type(CellDB["tools"]["readyAndPull"]) ~= "table" then
            CellDB["tools"]["readyAndPull"] = {false, "text_button", {"default", 7}, {}}
        end
        if type(CellDB["tools"]["marks"]) ~= "table" then
            CellDB["tools"]["marks"] = {false, false, "both_h", {}}
        end
        if CellDB["tools"]["fadeOut"] == nil then
            CellDB["tools"]["fadeOut"] = false
        end

        -- spellRequest ---------------------------------------------------------------------------
        if type(CellDB["spellRequest"]) ~= "table" then
            local POWER_INFUSION, POWER_INFUSION_ICON = F.GetSpellInfo(10060)
            local INNERVATE, INNERVATE_ICON = F.GetSpellInfo(29166)

            CellDB["spellRequest"] = {
                ["enabled"] = false,
                ["checkIfExists"] = true,
                ["knownSpellsOnly"] = true,
                ["freeCooldownOnly"] = true,
                ["replyCooldown"] = true,
                ["responseType"] = "me",
                ["timeout"] = 10,
                -- ["replyAfterCast"] = nil,
                ["sharedIconOptions"] = {
                    "beat", -- [1] animation
                    27, -- [2] size
                    "BOTTOMRIGHT", -- [3] anchor
                    "BOTTOMRIGHT", -- [4] anchorTo
                    0, -- [5] x
                    0, -- [6] y
                },
                ["spells"] = {
                    {
                        ["spellId"] = 10060,
                        ["buffId"] = 10060,
                        ["keywords"] = POWER_INFUSION,
                        ["icon"] = POWER_INFUSION_ICON,
                        ["type"] = "icon",
                        ["iconColor"] = {1, 1, 0, 1},
                        ["glowOptions"] = {
                            "pixel", -- [1] glow type
                            {
                                {1,1,0,1}, -- [1] color
                                0, -- [2] x
                                0, -- [3] y
                                9, -- [4] N
                                0.25, -- [5] frequency
                                8, -- [6] length
                                2 -- [7] thickness
                            } -- [2] glowOptions
                        },
                        ["isBuiltIn"] = true
                    },
                    {
                        ["spellId"] = 29166,
                        ["buffId"] = 29166,
                        ["keywords"] = INNERVATE,
                        ["icon"] = INNERVATE_ICON,
                        ["type"] = "icon",
                        ["iconColor"] = {0, 1, 1, 1},
                        ["glowOptions"] = {
                            "pixel", -- [1] glow type
                            {
                                {0, 1, 1, 1}, -- [1] color
                                0, -- [2] x
                                0, -- [3] y
                                9, -- [4] N
                                0.25, -- [5] frequency
                                8, -- [6] length
                                2 -- [7] thickness
                            } -- [2] glowOptions
                        },
                        ["isBuiltIn"] = true
                    },
                },
            }
        end

        -- dispelRequest --------------------------------------------------------------------------
        if type(CellDB["dispelRequest"]) ~= "table" then
            CellDB["dispelRequest"] = {
                ["enabled"] = false,
                ["dispellableByMe"] = true,
                ["responseType"] = "all",
                ["timeout"] = 10,
                ["debuffs"] = {},
                ["type"] = "text",
                ["textOptions"] = {
                    "A",
                    {1, 1, 1, 1}, -- [1] color
                    32, -- [2] size
                    "TOPLEFT", -- [3] anchor
                    "TOPLEFT", -- [4] anchorTo
                    -1, -- [5] x
                    5, -- [6] y
                },
                ["glowOptions"] = {
                    "shine", -- [1] glow type
                    {
                        {1, 0, 0.4, 1}, -- [1] color
                        0, -- [2] x
                        0, -- [3] y
                        9, -- [4] N
                        0.5, -- [5] frequency
                        2, -- [6] scale
                    } -- [2] glowOptions
                }
            }
        end

        -- quickAssist ----------------------------------------------------------------------------
        if type(CellDB["quickAssist"]) ~= "table" then CellDB["quickAssist"] = {} end

        -- quickCast ------------------------------------------------------------------------------
        if type(CellDB["quickCast"]) ~= "table" then CellDB["quickCast"] = {} end
        -- remove unused quick cast table
        for c, ct in pairs(CellDB["quickCast"]) do
            for s, st in pairs(ct) do
                if not st["enabled"] and st["outerBuff"] == 0 and st["innerBuff"] == 0 then
                    ct[s] = nil
                end
            end
            if F.Getn(ct) == 0 then
                CellDB["quickCast"][c] = nil
            end
        end

        -- appearance -----------------------------------------------------------------------------
        if type(CellDB["appearance"]) ~= "table" then
            CellDB["appearance"] = F.Copy(Cell.defaults.appearance)
        end
        -- Backfill keys added to Appearance_Defaults.lua after this profile
        -- was created (the old dbRevision migrations for this are dead code).
        if type(CellDB["appearance"]["healthFadeEnabled"]) ~= "boolean" then
            CellDB["appearance"]["healthFadeEnabled"] = Cell.defaults.appearance["healthFadeEnabled"]
        end
        if type(CellDB["appearance"]["healthFadeThreshold"]) ~= "number" then
            CellDB["appearance"]["healthFadeThreshold"] = Cell.defaults.appearance["healthFadeThreshold"]
        end

        -- color ---------------------------------------------------------------------------------
        if CellDB["appearance"]["accentColor"] then -- version < r103
            if CellDB["appearance"]["accentColor"][1] == "custom" then
                Cell.OverrideAccentColor(CellDB["appearance"]["accentColor"][2])
            end
        end

        -- click-casting --------------------------------------------------------------------------
        if type(CellDB["clickCastings"]) ~= "table" then CellDB["clickCastings"] = {} end

        if type(CellDB["clickCastings"][Cell.vars.playerClass]) ~= "table" then
            CellDB["clickCastings"][Cell.vars.playerClass] = {
                ["useCommon"] = true,
                ["smartResurrection"] = "disabled",
                ["alwaysTargeting"] = {
                    ["common"] = "disabled",
                },
                ["common"] = {
                    {"type1", "target"},
                    {"type2", "togglemenu"},
                },
            }

            -- add resurrections for "common"
            for _, t in pairs(F.GetResurrectionClickCastings(Cell.vars.playerClass)) do
                tinsert(CellDB["clickCastings"][Cell.vars.playerClass]["common"], t)
            end

            -- https://wow.gamepedia.com/SpecializationID
            local specs = {}
            do
                local specID
                --! GetNumSpecializations / GetSpecializationInfo returns NOTHING at this time
                for i = 1, GetNumSpecializationsForClassID(Cell.vars.playerClassID) do
                    specID = GetSpecializationInfoForClassID(Cell.vars.playerClassID, i)
                    tinsert(specs, specID)
                end
                specID = GetSpecializationInfoForClassID(Cell.vars.playerClassID, 5)
                tinsert(specs, specID) -- "Initial" (no spec)
            end

            for _, specID in pairs(specs) do
                CellDB["clickCastings"][Cell.vars.playerClass]["alwaysTargeting"][specID] = "disabled"
                CellDB["clickCastings"][Cell.vars.playerClass][specID] = {
                    {"type1", "target"},
                    {"type2", "togglemenu"},
                }
                -- add resurrections for each spec
                for _, t in pairs(F.GetResurrectionClickCastings(Cell.vars.playerClass)) do
                    tinsert(CellDB["clickCastings"][Cell.vars.playerClass][specID], t)
                end
            end
        end
        Cell.vars.clickCastings = CellDB["clickCastings"][Cell.vars.playerClass]

        -- layouts --------------------------------------------------------------------------------
        if type(CellDB["layouts"]) ~= "table" then
            CellDB["layouts"] = {
                ["default"] = F.Copy(Cell.defaults.layout)
            }
        end
        -- A profile carried over from an older build ("CellForever", or the same directory name
        -- overwritten by another branch) can be missing whole sections that this version's
        -- migrations will never add: its `revise` reads as a high r-number, so every
        -- `dbRevision < N` migration is skipped, while the data is still the old shape.
        -- F.RepairProfile fills every missing default, repairs the auto-switch table and the
        -- indicator slots. Runs before F.Revise() and before any layout is read. Guarded: it
        -- touches data we know is damaged and must never take the rest of the init down.
        local repaired, repairErr = pcall(F.RepairProfile)
        if not repaired then F.Debug("|cffff7777RepairProfile failed:|r", repairErr) end

        -- layoutAutoSwitch -----------------------------------------------------------------------
        if type(CellDB["layoutAutoSwitch"]) ~= "table" then
            CellDB["layoutAutoSwitch"] = {
                ["role"] = {
                    ["TANK"] = F.Copy(Cell.defaults.layoutAutoSwitch),
                    ["HEALER"] = F.Copy(Cell.defaults.layoutAutoSwitch),
                    ["DAMAGER"] = F.Copy(Cell.defaults.layoutAutoSwitch),
                }
            }
        end

        if type(CellDB["layoutAutoSwitch"][Cell.vars.playerClass]) ~= "table" then
            CellDB["layoutAutoSwitch"][Cell.vars.playerClass] = {}
        end

        -- dispelBlacklist ------------------------------------------------------------------------
        if type(CellDB["dispelBlacklist"]) ~= "table" then
            CellDB["dispelBlacklist"] = I.GetDefaultDispelBlacklist()
        end
        Cell.vars.dispelBlacklist = F.ConvertTable(CellDB["dispelBlacklist"])

        -- debuffBlacklist ------------------------------------------------------------------------
        if type(CellDB["debuffBlacklist"]) ~= "table" then
            CellDB["debuffBlacklist"] = I.GetDefaultDebuffBlacklist()
        end
        Cell.vars.debuffBlacklist = F.ConvertTable(CellDB["debuffBlacklist"])

        -- bigDebuffs -----------------------------------------------------------------------------
        if type(CellDB["bigDebuffs"]) ~= "table" then
            CellDB["bigDebuffs"] = I.GetDefaultBigDebuffs()
        end
        Cell.vars.bigDebuffs = F.ConvertTable(CellDB["bigDebuffs"])

        -- debuffTypeColor ------------------------------------------------------------------------
        -- Not just "is it a table": a leftover empty {} (e.g. from the old CVar-backup/seed
        -- workaround days, before SavedVariables reliably loaded on this client) would pass a
        -- bare type check forever and never get repaired, leaving every dispel-type border
        -- black (I.GetDebuffTypeColor falls through to 0,0,0 when the key it looks up is missing).
        if type(CellDB["debuffTypeColor"]) ~= "table" or not CellDB["debuffTypeColor"]["Curse"] then
            I.ResetDebuffTypeColor()
        end

        -- aoeHealings ----------------------------------------------------------------------------
        if type(CellDB["aoeHealings"]) ~= "table" then CellDB["aoeHealings"] = {["disabled"]={}, ["custom"]={}} end

        -- defensives/externals -------------------------------------------------------------------
        if type(CellDB["defensives"]) ~= "table" then CellDB["defensives"] = {["disabled"]={}, ["custom"]={}} end
        if type(CellDB["externals"]) ~= "table" then CellDB["externals"] = {["disabled"]={}, ["custom"]={}} end
        if type(CellDB["offensives"]) ~= "table" then CellDB["offensives"] = {["disabled"]={}, ["custom"]={}} end

        -- auraBlacklist --------------------------------------------------------------------------
        if type(CellDB["auraBlacklist"]) ~= "table" then CellDB["auraBlacklist"] = {["buffs"]={}, ["debuffs"]={}} end

        if Cell.isRetail and type(CellDB["debuffBlacklist"]) == "table" then
            local target = CellDB["auraBlacklist"]["debuffs"]
            for _, sid in ipairs(CellDB["debuffBlacklist"]) do
                if type(sid) == "number" and not target[sid] then
                    target[sid] = { combat = true, ooc = true }
                end
            end
            -- Clear old array after migration: on Retail, auraBlacklist.debuffs is the source of truth.
            -- Without this, every login re-adds entries the user already removed from the AuraBlacklist UI.
            CellDB["debuffBlacklist"] = {}
            Cell.vars.debuffBlacklist = {}
        end

        -- raid debuffs ---------------------------------------------------------------------------
        if type(CellDB["raidDebuffs"]) ~= "table" then CellDB["raidDebuffs"] = {} end
        if type(CellDB["raidDebuffsCuration"]) ~= "table" then CellDB["raidDebuffsCuration"] = {} end
        -- CellDB["raidDebuffs"] = {
        --     [instanceId] = {
        --         ["general"] = {
        --             [spellId] = {order, glowType, glowColor},
        --         },
        --         [bossId] = {
        --             [spellId] = {order, glowType, glowColor},
        --         },
        --     }
        -- }

        -- if type(CellDB["cleuAuras"]) ~= "table" then CellDB["cleuAuras"] = {} end
        -- I.UpdateCleuAuras(CellDB["cleuAuras"])

        -- if type(CellDB["cleuGlow"]) ~= "table" then
        --     CellDB["cleuGlow"] = {"Pixel", {{0, 1, 1, 1}, 9, 0.25, 8, 2}}
        -- end

        -- targetedSpells -------------------------------------------------------------------------
        if type(CellDB["targetedSpellsList"]) ~= "table" then
            CellDB["targetedSpellsList"] = I.GetDefaultTargetedSpellsList()
        end
        -- Forever: feature disabled; also purge a list saved earlier with modern-only IDs.
        CellDB["targetedSpellsList"] = {}
        Cell.vars.targetedSpellsList = F.ConvertTable(CellDB["targetedSpellsList"])

        if type(CellDB["targetedSpellsGlow"]) ~= "table" then
            CellDB["targetedSpellsGlow"] = I.GetDefaultTargetedSpellsGlow()
        elseif CellDB["targetedSpellsGlow"][1] == "None" then
            -- Glow Type panel removed; "None" would make Border/Both look broken.
            CellDB["targetedSpellsGlow"] = I.GetDefaultTargetedSpellsGlow()
        end
        Cell.vars.targetedSpellsGlow = CellDB["targetedSpellsGlow"]

        -- crowdControls --------------------------------------------------------------------------
        if type(CellDB["crowdControls"]) ~= "table" then CellDB["crowdControls"] = {["disabled"]={}, ["custom"]={}} end

        -- actions --------------------------------------------------------------------------------
        if type(CellDB["actions"]) ~= "table" then
            CellDB["actions"] = I.GetDefaultActions()
        end

        -- misc -----------------------------------------------------------------------------------
        F.InitAddonVersion()
        if not CellDB["revise"] then CellDB["firstRun"] = true end

        -- krysio: warn non-Midnight users ------------------------------------------------
        if not Cell.isMidnight and Cell.version and strfind(Cell.version, "krysio") then
            F.Print("|cffFFAA00WARNING|r This is a custom Cell build focused on WoW Retail Midnight (12.0).")
            F.Print("If you play on MoP, Cata, Wrath, TBC or Vanilla, use the official |cff00FF00r276-beta|r release by Enderneko instead.")
            F.Print("Download: |cff00BFFFhttps://www.curseforge.com/wow/addons/cell|r")
            F.Print("You can also update via CurseForge or Wago.")
        end

        F.Revise()
        Cell.vars.actions = I.ConvertActions(CellDB["actions"])
        --! 老存档这一登录只弹「要不要按默认修复」，更新记录等修好之后（自动 reload 完）再看。
        if not (F.IsLegacyProfilePending and F.IsLegacyProfilePending()) then
            F.CheckWhatsNew()
        end
        F.RunSnippets()

        -- validation -----------------------------------------------------------------------------
        -- validate layout
        --! 这段以前是三层裸 pairs：老存档的 layoutAutoSwitch 里只要有一条不是表
        --! （例如少一层、分组名直挂布局名），pairs 就会抛错，把 ADDON_LOADED 整个中断 ——
        --! 后面的 Cell.loaded / AddonLoaded 全不执行，插件等于半初始化。
        do
            local autoSwitch = CellDB["layoutAutoSwitch"]
            if type(autoSwitch) == "table" and type(CellDB["layouts"]) == "table" then
                for _, roleOrClass in pairs(autoSwitch) do
                    if type(roleOrClass) == "table" then
                        for _, t in pairs(roleOrClass) do
                            if type(t) == "table" then
                                for groupType, layout in pairs(t) do
                                    if layout ~= "hide"
                                        and (type(layout) ~= "string" and type(layout) ~= "number"
                                            or not CellDB["layouts"][layout]) then
                                        t[groupType] = "default"
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end

        Cell.loaded = true
        Cell.Fire("AddonLoaded")
    end

    -- omnicd -------------------------------------------------------------------------------------
    -- if arg1 == "OmniCD" then
    --     omnicdLoaded = true

    --     local E = OmniCD[1]
    --     tinsert(E.unitFrameData, 1, {
    --         [1] = "Cell",
    --         [2] = "CellPartyFrameMember",
    --         [3] = "unitid",
    --         [4] = 1,
    --     })

    --     local function UnitFrames()
    --         if not E.customUF.optionTable.Cell then
    --             E.customUF.optionTable.Cell = "Cell"
    --             E.customUF.optionTable.enabled.Cell = {
    --                 ["delay"] = 1,
    --                 ["frame"] = "CellPartyFrameMember",
    --                 ["unit"] = "unitid",
    --             }
    --         end
    --     end
    --     hooksecurefunc(E, "UnitFrames", UnitFrames)
    -- end

    -- if cellLoaded and omnicdLoaded then
    --     eventFrame:UnregisterEvent("ADDON_LOADED")
    -- end
end

Cell.vars.raidSetup = {
    ["TANK"]={["ALL"]=0},
    ["HEALER"]={["ALL"]=0},
    ["DAMAGER"]={["ALL"]=0},
}

local function DoGroupRosterUpdate(skipFallbackUpdate)
    if IsInRaid() then
        if Cell.vars.groupType ~= "raid" then
            Cell.vars.groupType = "raid"
            F.Debug("|cffffbb77GroupTypeChanged:|r raid")
            Cell.Fire("GroupTypeChanged", "raid")
        end

        -- reset raid setup
        for _, t in pairs(Cell.vars.raidSetup) do
            for class in pairs(t) do
                if class == "ALL" then
                    t["ALL"] = 0
                else
                    t[class] = nil
                end
            end
        end

        -- update guid & raid setup
        for i = 1, GetNumGroupMembers() do
            -- update raid setup
            local _, _, _, _, _, class, _, _, _, _, _, role = GetRaidRosterInfo(i)
            if not role or role == "NONE" then role = "DAMAGER" end
            -- update ALL
            Cell.vars.raidSetup[role]["ALL"] = Cell.vars.raidSetup[role]["ALL"] + 1
            -- update for each class
            if class then
                if not Cell.vars.raidSetup[role][class] then
                    Cell.vars.raidSetup[role][class] = 1
                else
                    Cell.vars.raidSetup[role][class] = Cell.vars.raidSetup[role][class] + 1
                end
            end
        end

        -- update Cell.unitButtons.raid.units
        for i = GetNumGroupMembers()+1, 40 do
            Cell.unitButtons.raid.units["raid"..i] = nil
            _G["CellRaidFrameMember"..i] = nil
        end
        F.UpdateRaidSetup()

        -- update Cell.unitButtons.party.units
        Cell.unitButtons.party.units["player"] = nil
        Cell.unitButtons.party.units["pet"] = nil
        for i = 1, 4 do
            Cell.unitButtons.party.units["party"..i] = nil
            Cell.unitButtons.party.units["partypet"..i] = nil
        end

    elseif IsInGroup() then
        if Cell.vars.groupType ~= "party" then
            Cell.vars.groupType = "party"
            F.Debug("|cffffbb77GroupTypeChanged:|r party")
            Cell.Fire("GroupTypeChanged", "party")
        end

        -- update Cell.unitButtons.raid.units
        for i = 1, 40 do
            Cell.unitButtons.raid.units["raid"..i] = nil
            _G["CellRaidFrameMember"..i] = nil
        end

        -- update Cell.unitButtons.party.units
        for i = GetNumGroupMembers(), 4 do
            Cell.unitButtons.party.units["party"..i] = nil
            Cell.unitButtons.party.units["partypet"..i] = nil
        end

    else
        if Cell.vars.groupType ~= "solo" then
            Cell.vars.groupType = "solo"
            F.Debug("|cffffbb77GroupTypeChanged:|r solo")
            Cell.Fire("GroupTypeChanged", "solo")
        end

        -- update Cell.unitButtons.raid.units
        for i = 1, 40 do
            Cell.unitButtons.raid.units["raid"..i] = nil
            _G["CellRaidFrameMember"..i] = nil
        end

        -- update Cell.unitButtons.party.units
        Cell.unitButtons.party.units["player"] = nil
        Cell.unitButtons.party.units["pet"] = nil
        for i = 1, 4 do
            Cell.unitButtons.party.units["party"..i] = nil
            Cell.unitButtons.party.units["partypet"..i] = nil
        end
    end

    if Cell.vars.hasPermission ~= F.HasPermission() or Cell.vars.hasPartyMarkPermission ~= F.HasPermission(true) then
        Cell.vars.hasPermission = F.HasPermission()
        Cell.vars.hasPartyMarkPermission = F.HasPermission(true)
        Cell.Fire("PermissionChanged")
        F.Debug("|cffbb00bbPermissionChanged")
    end

    --! 团队人数变了（groupType 仍是 raid）时也要重算档位
    MaybeUpdateRaidSizeLayout()

    if not skipFallbackUpdate then
        CellDB.fallbackGroupType = Cell.vars.groupType
    end

    if Cell.isMidnight and F.StripCellUnitAura then
        C_Timer.After(0, F.StripCellUnitAura)
    end
    if F.ResyncAuraDisplaysForRosterChange then
        C_Timer.After(0, F.ResyncAuraDisplaysForRosterChange)
    end
end

-- Coalesce bursts of GROUP_ROSTER_UPDATE (WoW commonly fires it multiple times
-- for one actual roster change, e.g. several people joining/leaving close
-- together) into a single processing pass, instead of running the full update
-- once per event. A hidden frame's OnUpdate only fires once on the next
-- rendered frame no matter how many times :Show() was called in between
-- (:Show() on an already-shown frame is a no-op), so every GROUP_ROSTER_UPDATE
-- in that window collapses into one run.
local groupRosterUpdateThrottle = CreateFrame("Frame")
groupRosterUpdateThrottle:Hide()
groupRosterUpdateThrottle:SetScript("OnUpdate", function(self)
    self:Hide()
    DoGroupRosterUpdate()
end)

function eventFrame:GROUP_ROSTER_UPDATE(skipFallbackUpdate)
    if skipFallbackUpdate then
        -- Direct/internal call (e.g. initial setup on login) -- run immediately,
        -- callers rely on the result being ready synchronously.
        DoGroupRosterUpdate(skipFallbackUpdate)
    else
        -- Real GROUP_ROSTER_UPDATE event -- queue, coalescing bursts.
        groupRosterUpdateThrottle:Show()
    end
end

local inInstance

local function UpdateFallbackGroupType()
    if IsInRaid() then
        CellDB.fallbackGroupType = "raid"
    elseif IsInGroup() then
        CellDB.fallbackGroupType = "party"
    else
        CellDB.fallbackGroupType = "solo"
    end

    if Cell.vars.groupType ~= CellDB.fallbackGroupType then
        Cell.vars.groupType = CellDB.fallbackGroupType
        F.Debug("|cffffbb77GroupTypeChanged:|r", Cell.vars.groupType, "(fallback validation)")
        Cell.Fire("GroupTypeChanged", Cell.vars.groupType)
    end
end

-- IsInInstance() can briefly return stale/previous-zone data right at PLAYER_ENTERING_WORLD,
-- especially for PvP/Arena. Re-verify a few times over ~2 seconds after entering an instance
-- and correct instanceType (+ re-run PreUpdateLayout) if it changed. Every instance type gets
-- one free recheck; only pvp/arena keeps retrying beyond that.
local instanceRecheckTries = 0
local function RecheckInstanceType()
    if not inInstance then
        instanceRecheckTries = 0
        return
    end
    instanceRecheckTries = instanceRecheckTries + 1
    C_Timer.After(0.5, function()
        if not inInstance then
            instanceRecheckTries = 0
            return
        end
        local isIn, iType = IsInInstance()
        if isIn and iType ~= instanceType then
            F.Debug("|cffff1111*** Instance type corrected:|r", instanceType, "->", iType)
            instanceType = iType
            Cell.vars.instanceType = iType
            PreUpdateLayout()
        end
        if (iType == "pvp" or iType == "arena") and instanceRecheckTries < 5 then
            RecheckInstanceType()
        else
            instanceRecheckTries = 0
        end
    end)
end

-- Cell.vars.groupType can lag ~1s behind entering/leaving an arena: IsInRaid()/IsInGroup()
-- (checked via GROUP_ROSTER_UPDATE) don't reflect the arena's raid-conversion immediately,
-- so PartyFrame/RaidFrame briefly apply the wrong layout to the wrong frame right after
-- PLAYER_ENTERING_WORLD, until the real GROUP_ROSTER_UPDATE event eventually corrects it.
-- Re-verify a few times over ~2 seconds, same pattern as RecheckInstanceType above.
local groupTypeRecheckTries = 0
local function RecheckGroupType()
    if not inInstance then
        groupTypeRecheckTries = 0
        return
    end
    groupTypeRecheckTries = groupTypeRecheckTries + 1
    C_Timer.After(0.5, function()
        if not inInstance then
            groupTypeRecheckTries = 0
            return
        end
        eventFrame:GROUP_ROSTER_UPDATE(true)
        if (instanceType == "pvp" or instanceType == "arena") and groupTypeRecheckTries < 5 then
            RecheckGroupType()
        else
            groupTypeRecheckTries = 0
        end
    end)
end

function eventFrame:PLAYER_ENTERING_WORLD(isInitialLogin, isReloadingUi)
    -- eventFrame:UnregisterEvent("PLAYER_ENTERING_WORLD")
    F.Debug("|cffbbbbbb=== PLAYER_ENTERING_WORLD ===")
    Cell.vars.inMythic = false

    local isIn, iType = IsInInstance()
    instanceType = iType
    Cell.vars.inInstance = isIn
    Cell.vars.instanceType = iType

    C_Timer.After(1, UpdateFallbackGroupType)

    if isIn then
        F.Debug("|cffff1111*** Entered Instance:|r", iType)
        Cell.Fire("EnterInstance", iType)

        --! NOTE: for PLAYER_LOGIN/PLAYER_ENTERING_WORLD(initial) event, IsInRaid/IsInGroup always return false
        if (isInitialLogin or isReloadingUi) and CellDB.fallbackGroupType then
            F.Debug("|cffff1111*** Fallback:|r", Cell.vars.groupType, "->", CellDB.fallbackGroupType, CellDB.fallbackInMythic)
            Cell.vars.groupType = CellDB.fallbackGroupType
            Cell.vars.inMythic = CellDB.fallbackInMythic
            CellDB.fallbackGroupType = nil
            CellDB.fallbackInMythic = nil
            Cell.Fire("GroupTypeChanged", Cell.vars.groupType)
        else
            PreUpdateLayout()
        end
        inInstance = true
        instanceRecheckTries = 0
        RecheckInstanceType()
        groupTypeRecheckTries = 0
        RecheckGroupType()

        -- NOTE: delayed check mythic raid
        if iType == "raid" and Cell.vars.groupType == "raid" then
            C_Timer.After(0.5, function()
                local difficultyID, difficultyName = select(3, GetInstanceInfo()) --! can't get difficultyID, difficultyName immediately after entering an instance
                Cell.vars.inMythic = difficultyID == 16
                CellDB.fallbackInMythic = Cell.vars.inMythic

                --! 史诗难度不再单独占一个布局档位（按人数走），这里只记录 inMythic 给其它模块用
            end)
        else
            Cell.vars.inMythic = nil
        end

    elseif inInstance then -- left insntance
        F.Debug("|cffff1111*** Left Instance|r")
        Cell.Fire("LeaveInstance")
        PreUpdateLayout()
        inInstance = false
        -- groupType can still briefly report the arena's raid conversion right after leaving --
        -- one-shot recheck, same reasoning as RecheckGroupType (which requires inInstance).
        C_Timer.After(0.5, function() eventFrame:GROUP_ROSTER_UPDATE(true) end)

        if not InCombatLockdown() and not UnitAffectingCombat("player") then
            F.Debug("|cffbbbbbb--- LeftInstance: |cffff7777collectgarbage")
            collectgarbage("collect")
        end
    end

    --! 老插件（URF / CellForever）存档：登录时先问一句要不要按默认重建。
    --! 返回 true = 这次登录的提示已被接管（弹窗 2 秒后自己弹），顺手拦住下面的
    --! F.FirstRun() 与 Healers 补法术提示 —— 顺序必须是先修存档、reload，再补法术。
    --! ⛔ 必须放在 F.FirstRun() 之前：老分支存档里常残留 firstRun = true（vB0.2 档就有），
    --! FirstRun 会抢先把"补法术"框弹出来，两秒后修复框再弹在同一位置，两个框叠死。
    if F.PromptLegacyProfileReset and F.PromptLegacyProfileReset() then return end

    if CellDB["firstRun"] then
        F.FirstRun()
    end

    -- r277.9.9.8: fix the Prayer of Mending aura IDs that the 9.9.5 prompt already seeded into
    -- existing saves -- 401859/1240826/1240827 were the spell IDs, not the buff IDs Forever
    -- actually puts on targets (real aura IDs per Nucleus's Forever tables). Replace in place
    -- (keep order), drop duplicates. Runs before the prompt below so its diff sees clean data.
    if Cell.version and CellDB["healersPoMFixVersion"] ~= Cell.version then
        CellDB["healersPoMFixVersion"] = Cell.version
        local fixMap = { [401859] = 401877, [1240826] = 1240848, [1240827] = 1240849 }
        for _, layout in pairs(CellDB["layouts"]) do
            local inds = layout and layout["indicators"]
            if inds then
                for _, ind in ipairs(inds) do
                    if ind["name"] == "Healers" and type(ind["auras"]) == "table" then
                        local seen, out = {}, {}
                        for _, id in ipairs(ind["auras"]) do
                            id = fixMap[id] or id
                            if not seen[id] then
                                seen[id] = true
                                out[#out + 1] = id
                            end
                        end
                        -- refill in place: runtime code may hold a reference to this exact table
                        for i = #ind["auras"], 1, -1 do ind["auras"][i] = nil end
                        for _, id in ipairs(out) do tinsert(ind["auras"], id) end
                    end
                end
            end
        end
    end

    -- r277.9.9.5: after a version update, once per version, prompt existing users
    -- to add newly-added default spells to their Healers indicator.
    -- Fresh installs are skipped: FirstRun() above already offers the full list.
    --! 老存档还没决定要不要修的时候不弹补法术：一次登录只该有一个框，
    --! 叠在「要不要修复存档」上面玩家根本不知道点哪个。
    if not (F.IsLegacyProfilePending and F.IsLegacyProfilePending())
        and Cell.version and CellDB["healersPromptVersion"] ~= Cell.version then
        if CellDB["firstRun"] then
            CellDB["healersPromptVersion"] = Cell.version
        else
            --! Only mark the version as prompted when the popup actually came up
            --! (popup / false = up-to-date). If PromptHealersIndicator bailed out early
            --! (nil, e.g. layout table not ready yet), retry on the next login instead
            --! of silently consuming this version's one-shot prompt.
            local popup = F.PromptHealersIndicator(Cell.frames.anchorFrame, {
                printIfUpToDate = true,
                existingOnly = true,
            })
            if popup ~= nil then
                CellDB["healersPromptVersion"] = Cell.version
            end
        end
    end
end

-- Second, independent trigger for the same instanceType correction as RecheckInstanceType.
function eventFrame:ZONE_CHANGED_NEW_AREA()
    if not inInstance then return end
    local isIn, iType = IsInInstance()
    if isIn and iType ~= instanceType then
        F.Debug("|cffff1111*** Instance type corrected (ZONE_CHANGED_NEW_AREA):|r", instanceType, "->", iType)
        instanceType = iType
        Cell.vars.instanceType = iType
        PreUpdateLayout()
    end
end

-- REVIEW:
-- local function RegisterGlobalClickCastings()
--     ClickCastFrames = ClickCastFrames or {}

--     if ClickCastFrames then
--         for frame, options in pairs(ClickCastFrames) do
--             F.RegisterFrame(frame)
--         end
--     end

--     ClickCastFrames = setmetatable({}, {__newindex = function(t, k, v)
--         if v == nil or v == false then
--             F.UnregisterFrame(k)
--         else
--             F.RegisterFrame(k)
--         end
--     end})

--     F.IterateAllUnitButtons(function (b)
--         ClickCastFrames[b] = true
--     end)
-- end

local specRetries = 0
local function UpdateSpecVars()
    -- Forever has no specialization of its own: Utils.lua rebuilds the three classic specs per class
    -- and works out the current one from the points spent in each talent-tree column. That read is
    -- not available on the first frames after login, so retry instead of overwriting a good value
    -- with "no spec" (and, worse, seeding a click-casting profile under the wrong spec).
    local index = GetSpecialization()
    if not index then
        Cell.vars.playerSpecID = Cell.vars.playerSpecID or 0
        Cell.vars.playerSpecName = Cell.vars.playerSpecName or L["No Spec"]
        Cell.vars.playerSpecIcon = Cell.vars.playerSpecIcon or 134400
        if not Cell.vars.playerSpecRole or Cell.vars.playerSpecRole == "NONE" then
            Cell.vars.playerSpecRole = "DAMAGER"
        end
        if specRetries < 10 then
            specRetries = specRetries + 1
            if F.MarkSpecDirty then F.MarkSpecDirty() end
            C_Timer.After(1.5, UpdateSpecVars)
        end
        return
    end
    specRetries = 0

    Cell.vars.playerSpecID, Cell.vars.playerSpecName, _, Cell.vars.playerSpecIcon, Cell.vars.playerSpecRole = GetSpecializationInfo(index)

    if not Cell.vars.playerSpecRole or Cell.vars.playerSpecRole == "NONE" then
        local groupRole = UnitGroupRolesAssigned("player")
        Cell.vars.playerSpecRole = (groupRole ~= "NONE" and groupRole) or "DAMAGER"
    end
    -- playerSpecID is also used as a DB table key all over (QuickCast/QuickAssist/
    -- ClickCastings per-spec profiles) -- a nil key would crash those writes, so give
    -- it a stable placeholder value instead of leaving it nil.
    if not Cell.vars.playerSpecID then
        Cell.vars.playerSpecID = 0
    end
    if not Cell.vars.playerSpecName or Cell.vars.playerSpecName == "" then
        Cell.vars.playerSpecName = L["No Spec"]
        Cell.vars.playerSpecIcon = 134400
    end

    -- Saves made while the getters reported no spec have no click-casting profile for this spec;
    -- seed it from "common" so "use a profile per spec" is not empty on first switch.
    local classDB = CellDB and CellDB["clickCastings"] and CellDB["clickCastings"][Cell.vars.playerClass]
    if classDB and type(classDB["common"]) == "table" and Cell.vars.playerSpecID ~= 0
        and type(classDB[Cell.vars.playerSpecID]) ~= "table" then
        classDB[Cell.vars.playerSpecID] = F.Copy(classDB["common"])
        if type(classDB["alwaysTargeting"]) ~= "table" then classDB["alwaysTargeting"] = {} end
        if classDB["alwaysTargeting"][Cell.vars.playerSpecID] == nil then
            classDB["alwaysTargeting"][Cell.vars.playerSpecID] = "disabled"
        end
    end
end

-------------------------------------------------
-- talent tree -> specialization
-------------------------------------------------
-- The three classic trees all live inside one trait tree here, so spending points can change which
-- spec the player effectively is. Re-derive on every talent change and let the per-spec features
-- (click-castings, auto-switch layouts, ...) follow, the same way a real spec switch would.
local specWatchFrame = CreateFrame("Frame")
specWatchFrame:SetScript("OnEvent", function()
    if not CellDB or not CellDB["clickCastings"] or not Cell.vars.playerClass then return end
    if InCombatLockdown() then
        specWatchFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
        return
    end
    specWatchFrame:UnregisterEvent("PLAYER_REGEN_ENABLED")

    if F.MarkSpecDirty then F.MarkSpecDirty() end
    local oldID, oldRole = Cell.vars.playerSpecID, Cell.vars.playerSpecRole
    UpdateSpecVars()
    if Cell.vars.playerSpecID == oldID and Cell.vars.playerSpecRole == oldRole then return end

    if not CellDB["clickCastings"][Cell.vars.playerClass]["useCommon"] then
        Cell.Fire("UpdateClickCastings")
    end
    -- SpecChanged makes Core re-apply the auto-switch layout, and that path indexes by
    -- Cell.vars.groupType. Early in the login that is not known yet (it is set on
    -- GROUP_ROSTER_UPDATE), and firing then crashes UnitButton's layout cache with a nil key --
    -- so stay quiet until it exists; the login sequence applies the layout right after anyway.
    if Cell.vars.groupType then
        F.Debug("|cffffbb77SpecChanged:|r", Cell.vars.playerSpecID, Cell.vars.playerSpecRole)
        Cell.Fire("SpecChanged", Cell.vars.playerSpecID, Cell.vars.playerSpecRole)
    end
end)
specWatchFrame:RegisterEvent("PLAYER_TALENT_UPDATE")
specWatchFrame:RegisterEvent("TRAIT_CONFIG_UPDATED")
specWatchFrame:RegisterEvent("ACTIVE_COMBAT_CONFIG_CHANGED")
specWatchFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
specWatchFrame:RegisterEvent("PLAYER_LEVEL_UP")

function eventFrame:PLAYER_LOGIN()
    F.Debug("|cffbbbbbb=== PLAYER_LOGIN ===")
    eventFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
    eventFrame:RegisterEvent("GROUP_ROSTER_UPDATE")
    eventFrame:RegisterEvent("ACTIVE_TALENT_GROUP_CHANGED")
    eventFrame:RegisterEvent("UI_SCALE_CHANGED")
    eventFrame:RegisterEvent("ZONE_CHANGED_NEW_AREA")

    Cell.vars.playerNameShort = GetUnitName("player")
    Cell.vars.playerNameFull = F.UnitFullName("player")

    Cell.vars.playerGUID = UnitGUID("player")

    -- update spec vars
    UpdateSpecVars()

    --! init Cell.vars.currentLayout and Cell.vars.currentLayoutTable
    eventFrame:GROUP_ROSTER_UPDATE(true)
    -- REVIEW: register unitframes for click casting
    -- RegisterGlobalClickCastings()
    -- update click-castings
    Cell.Fire("UpdateClickCastings")
    -- update indicators
    -- Cell.Fire("UpdateIndicators") -- NOTE: already update in GROUP_ROSTER_UPDATE -> GroupTypeChanged -> F.UpdateLayout
    -- update texture and font
    Cell.Fire("UpdateAppearance")
    Cell.UpdateOptionsFont(CellDB["appearance"]["optionsFontSizeOffset"], CellDB["appearance"]["useGameFont"])
    Cell.UpdateAboutFont(CellDB["appearance"]["optionsFontSizeOffset"])
    -- update tools
    Cell.Fire("UpdateTools")
    -- update requests
    Cell.Fire("UpdateRequests")
    -- update quick assist
    -- Cell.Fire("UpdateQuickAssist") -- NOTE: update in GroupTypeChanged/SpecChanged
    -- update quick cast
    Cell.Fire("UpdateQuickCast")
    if Cell.isMidnight and F.StripCellUnitAura then
        F.StripCellUnitAura()
        C_Timer.After(0, F.StripCellUnitAura)
        C_Timer.After(1, F.StripCellUnitAura)
    end
    if F.ResyncAuraDisplaysForRosterChange then
        F.ResyncAuraDisplaysForRosterChange()
    end
    -- update raid debuff list
    Cell.Fire("UpdateRaidDebuffs")
    -- hide blizzard
    if CellDB["general"]["hideBlizzardParty"] then F.HideBlizzardParty() end
    if CellDB["general"]["hideBlizzardRaid"] then F.HideBlizzardRaid() end
    if CellDB["general"]["hideBlizzardRaidManager"] then F.HideBlizzardRaidManager() end
    -- lock & menu
    Cell.Fire("UpdateMenu")
    -- update CLEU health
    Cell.Fire("UpdateCLEU")
    -- update builtIns and customs
    I.UpdateAoEHealings(CellDB["aoeHealings"])
    if I.ApplyDefaultDisabledCooldowns then
        I.ApplyDefaultDisabledCooldowns()
    end
    I.UpdateDefensives(CellDB["defensives"])
    I.UpdateExternals(CellDB["externals"])
    if I.UpdateOffensives then
        I.UpdateOffensives(CellDB["offensives"])
    end
    I.UpdateCrowdControls(CellDB["crowdControls"])
    -- update pixel perfect
    Cell.Fire("UpdatePixelPerfect")
    -- update LGF
    F.UpdateFramePriority()
end

local function UpdatePixels()
    if not InCombatLockdown() then
        F.Debug("UI_SCALE_CHANGED: ", UIParent:GetScale(), CellParent:GetEffectiveScale())
        Cell.Fire("UpdatePixelPerfect")
        Cell.Fire("UpdateAppearance", "scale")
    end
end

local updatePixelsTimer
local function DelayedUpdatePixels()
    if updatePixelsTimer then
        updatePixelsTimer:Cancel()
    end
    updatePixelsTimer = C_Timer.NewTimer(1, UpdatePixels)
end

function eventFrame:UI_SCALE_CHANGED()
    DelayedUpdatePixels()
end

hooksecurefunc(UIParent, "SetScale", DelayedUpdatePixels)

-------------------------------------------------
-- ACTIVE_TALENT_GROUP_CHANGED
-------------------------------------------------
local checkSpecFrame = CreateFrame("Frame")
checkSpecFrame:SetScript("OnEvent", function()
    eventFrame:ACTIVE_TALENT_GROUP_CHANGED()
end)

-- ACTIVE_TALENT_GROUP_CHANGED fires twice
-- PLAYER_SPECIALIZATION_CHANGED fires when level up
-- ACTIVE_PLAYER_SPECIALIZATION_CHANGED only fires when player manually change spec
-- NOTE: ACTIVE_TALENT_GROUP_CHANGED fires before PLAYER_LOGIN, but can't GetSpecializationInfo before PLAYER_LOGIN
local prevSpec
function eventFrame:ACTIVE_TALENT_GROUP_CHANGED()
    -- not in combat
    if InCombatLockdown() then
        checkSpecFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
        return
    end

    --  fires twice
    local spec = GetSpecialization()
    if prevSpec ~= spec then
        prevSpec = spec
        F.Debug("|cffbbbbbb=== ACTIVE_TALENT_GROUP_CHANGED ===")

        -- update spec vars
        UpdateSpecVars()

        if not Cell.vars.playerSpecID or Cell.vars.playerSpecID == 0 then
            -- NOTE: when join in battleground, spec auto switched, during loading, can't get info from GetSpecializationInfo, until PLAYER_ENTERING_WORLD
            prevSpec = nil
            checkSpecFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
            F.Debug("|cffffbb77SpecChanged:|r FAILED")
        else
            checkSpecFrame:UnregisterEvent("PLAYER_ENTERING_WORLD")
            checkSpecFrame:UnregisterEvent("PLAYER_REGEN_ENABLED")
            F.Debug("|cffffbb77SpecChanged:|r", Cell.vars.playerSpecID, Cell.vars.playerSpecRole)
            if not CellDB["clickCastings"][Cell.vars.playerClass]["useCommon"] then
                Cell.Fire("UpdateClickCastings")
            end
            Cell.Fire("SpecChanged", Cell.vars.playerSpecID, Cell.vars.playerSpecRole)
        end
    end
end

eventFrame:SetScript("OnEvent", function(self, event, ...)
    self[event](self, ...)
end)

-------------------------------------------------
-- slash command
-------------------------------------------------
SLASH_CELL1 = "/cell"
function SlashCmdList.CELL(msg, editbox)
    local command, rest = msg:match("^(%S*)%s*(.-)$")
    command = strlower(command or "")
    rest = strlower(rest or "")

    if command == "options" or command == "opt" then
        F.ShowOptionsFrame()

    elseif command == "healers" then
        F.FirstRun()

    elseif command == "ccmacro" or command == "ccm" then
        -- 看点击施法真正写进按钮的宏（智能复活拼得对不对）
        if F.ClickCastMacroDump then
            F.ClickCastMacroDump()
        end

    elseif command == "diag" then
        -- 指示器列表空白 / 标签叹号 的取证：把存档结构、可疑条目、最后一条报错全打出来
        if F.DiagDump then
            F.DiagDump()
        end

    elseif command == "repair" then
        -- 全量修复：补缺失默认值 + 修指示器槽位 + 修自动切换布局（幂等，健康存档不动）
        if F.RepairProfile then F.RepairProfile() end
        local layoutTable, layoutName = F.EnsureLayout and F.EnsureLayout(Cell.vars.currentLayout)
        if layoutTable then
            Cell.vars.currentLayout = layoutName
            Cell.vars.currentLayoutTable = layoutTable
        end
        F.ReloadIndicatorList()
        Cell.Fire("UpdateIndicators", Cell.vars.currentLayout)

    elseif command == "resetprofile" or command == "fixdb" then
        --! 强制把 布局 / 指示器 / 外观 / 自动切换 写回默认值（点击施法与黑名单保留），
        --! 重置前自动备份。给"加载期自愈也修不了"的死档一个出口。
        --! 注意不能占用 `reset`（已有 /cell reset position|all|layouts）。
        if not F.ResetProfile then
            F.Print("|cffff6b6bCell|r ResetProfile unavailable.")
        else
            local ok, structural = F.ResetProfile()
            if not ok then
                F.Print("|cffff6b6bCell|r ResetProfile unavailable.")
            else
                local layoutTable, layoutName = F.EnsureLayout and F.EnsureLayout("default")
                if layoutTable then
                    Cell.vars.currentLayout = layoutName
                    Cell.vars.currentLayoutTable = layoutTable
                end
                if F.ReloadIndicatorList then F.ReloadIndicatorList() end
                Cell.Fire("UpdateIndicators", Cell.vars.currentLayout)
                if type(structural) == "number" and structural > 0 then
                    F.Print("|cffff6b6bCell|r " .. string.format(
                        L["Settings were reset, but %d compatibility issue(s) remain. Type /cell diag for details."], structural))
                else
                    F.Print("|cffff6b6bCell|r " .. (L["Settings reset. Please type /reload to apply."]
                        or "Settings reset. Please type /reload to apply."))
                end
            end
        end
    elseif command == "ws" or command == "weakenedsoul" then
        -- 手动清一遍：删掉布局里所有自定义的"虚弱灵魂"块（内置指示器不受影响）
        local _, removed = F.SeedWeakenedSoul(true)
        if (removed or 0) > 0 then
            F.Print(string.format(L["Removed %d custom Weakened Soul indicator(s). The built-in one is in the indicator list."], removed))
        else
            F.Print(L["No custom Weakened Soul indicator found."])
        end
        F.ReloadIndicatorList()
        Cell.Fire("UpdateIndicators", Cell.vars.currentLayout)

    elseif command == "rescale" then
        CellDB["appearance"]["scale"] = P.GetRecommendedScale()
        ReloadUI()

    elseif command == "reset" then
        if rest == "position" then
            Cell.frames.anchorFrame:ClearAllPoints()
            Cell.frames.anchorFrame:SetPoint("TOPLEFT", CellParent, "CENTER")
            Cell.vars.currentLayoutTable["position"] = {}
            P.ClearPoints(Cell.frames.readyAndPullFrame)
            Cell.frames.readyAndPullFrame:SetPoint("TOPRIGHT", CellParent, "CENTER")
            CellDB["tools"]["readyAndPull"][4] = {}
            P.ClearPoints(Cell.frames.raidMarksFrame)
            Cell.frames.raidMarksFrame:SetPoint("BOTTOMRIGHT", CellParent, "CENTER")
            CellDB["tools"]["marks"][4] = {}
            P.ClearPoints(Cell.frames.buffTrackerFrame)
            Cell.frames.buffTrackerFrame:SetPoint("BOTTOMLEFT", CellParent, "CENTER")
            CellDB["tools"]["buffTracker"][4] = {}

        elseif rest == "all" then
            Cell.frames.anchorFrame:ClearAllPoints()
            Cell.frames.anchorFrame:SetPoint("TOPLEFT", CellParent, "CENTER")
            Cell.frames.readyAndPullFrame:ClearAllPoints()
            Cell.frames.readyAndPullFrame:SetPoint("TOPRIGHT", CellParent, "CENTER")
            Cell.frames.raidMarksFrame:ClearAllPoints()
            Cell.frames.raidMarksFrame:SetPoint("BOTTOMRIGHT", CellParent, "CENTER")
            Cell.frames.buffTrackerFrame:ClearAllPoints()
            Cell.frames.buffTrackerFrame:SetPoint("BOTTOMLEFT", CellParent, "CENTER")
            CellDB = nil
            ReloadUI()

        elseif rest == "layouts" then
            CellDB["layouts"] = nil
            ReloadUI()

        elseif rest == "clickcastings" then
            CellDB["clickCastings"] = nil
            ReloadUI()

        elseif rest == "raiddebuffs" then
            CellDB["raidDebuffs"] = nil
            ReloadUI()

        elseif rest == "snippets" then
            CellDB["snippets"] = {}
            CellDB["snippets"][0] = F.GetDefaultSnippet()
            ReloadUI()

        elseif rest == "quickassist" then
            CellDB["quickAssist"][Cell.vars.playerSpecID] = nil
            ReloadUI()
        end

    elseif command == "report" then
        rest = tonumber(rest:format("%d"))
        if rest and rest >= 0 and rest <= 40 then
            if rest == 0 then
                F.Print(L["Cell will report all deaths during a raid encounter."])
            else
                F.Print(string.format(L["Cell will report first %d deaths during a raid encounter."], rest))
            end
            CellDB["tools"]["deathReport"][2] = rest
            Cell.Fire("UpdateTools", "deathReport")
        else
            F.Print(L["A 0-40 integer is required."])
        end

    elseif command == "midnight" then
        if not Cell.isMidnight then
            F.Print(L["Midnight tools are only available on Midnight builds."])
        elseif rest == "print" or rest == "status" then
            if F.PrintMidnightDiagnostics then
                F.PrintMidnightDiagnostics()
            end
        elseif rest == "refresh" or rest == "versions" then
            if F.RequestVersionDiagnostics and F.RequestVersionDiagnostics() then
                F.Print(L["Midnight sync diagnostics refresh requested."])
            else
                F.Print(L["No group channel is available for Midnight sync diagnostics."])
            end
        elseif rest == "flush" then
            if F.FlushCommQueue and F.FlushCommQueue() then
                F.Print(L["Midnight comm queue flushed."])
            else
                F.Print(L["Midnight comm queue is still blocked by restrictions."])
            end
        elseif rest == "cvars" or rest == "test" then
            if F.ShowMidnightTestCVars then
                F.ShowMidnightTestCVars()
            end
        elseif F.ShowMidnightTools then
            F.ShowMidnightTools()
        end

    elseif command == "restrictions" then
        if not Cell.isMidnight then
            F.Print(L["Restriction diagnostics are only available on Midnight builds."])
        elseif F.PrintMidnightDiagnostics then
            F.PrintMidnightDiagnostics()
        end

    elseif command == "syncdiag" then
        if not Cell.isMidnight then
            F.Print(L["Sync diagnostics are only available on Midnight builds."])
        elseif rest == "refresh" then
            if F.RequestVersionDiagnostics and F.RequestVersionDiagnostics() then
                F.Print(L["Midnight sync diagnostics refresh requested."])
            else
                F.Print(L["No group channel is available for Midnight sync diagnostics."])
            end
        elseif rest == "flush" then
            if F.FlushCommQueue and F.FlushCommQueue() then
                F.Print(L["Midnight comm queue flushed."])
            else
                F.Print(L["Midnight comm queue is still blocked by restrictions."])
            end
        elseif rest == "print" then
            if F.PrintMidnightDiagnostics then
                F.PrintMidnightDiagnostics()
            end
        elseif F.ShowMidnightTools then
            F.ShowMidnightTools()
        end

    elseif command == "errorlog" or command == "errors" then
        if F.ShowErrorLog then
            F.ShowErrorLog()
        end

    -- elseif command == "buff" then
    --     rest = tonumber(rest:format("%d"))
    --     if rest and rest > 0 then
    --         CellDB["tools"]["buffTracker"][3] = rest
    --         F.Print(string.format(L["Buff Tracker icon size is set to %d."], rest))
    --         Cell.Fire("UpdateTools", "buffTracker")
    --     else
    --         F.Print(L["A positive integer is required."])
    --     end

    else
        local midnightHelp = ""
        if Cell.isMidnight then
            midnightHelp = "\n"..
                "|cFFFFB5C5/cell midnight|r: "..L["open Midnight Tools."].."\n"..
                "|cFFFFB5C5/cell midnight cvars|r: "..L["show Midnight restriction test CVars."].."\n"..
                "|cFFFFB5C5/cell syncdiag refresh|r: "..L["request version and sync diagnostics."].."\n"..
                "|cFFFFB5C5/cell syncdiag flush|r: "..L["flush the queued Midnight comm messages."].."\n"..
                "|cFFFFB5C5/cell restrictions|r: "..L["print the current Midnight restriction state."]..""
        end

        F.Print(L["Available slash commands"]..":\n"..
            "|cFFFFB5C5/cell options|r, |cFFFFB5C5/cell opt|r: "..L["show Cell options frame"]..".\n"..
            "|cFFFFB5C5/cell healers|r: "..L["create a \"Healers\" indicator"]..".\n"..
            "|cFFFFB5C5/cell rescale|r: "..strlower(L["Apply Recommended Scale"])..".\n"..
            "|cFFFF7777"..L["These \"reset\" commands below affect all your characters in this account"]..".|r\n"..
            "|cFFFFB5C5/cell reset position|r: "..L["reset Cell position"]..".\n"..
            "|cFFFFB5C5/cell reset layouts|r: "..L["reset all Layouts and Indicators"]..".\n"..
            "|cFFFFB5C5/cell reset clickcastings|r: "..L["reset all Click-Castings"]..".\n"..
            "|cFFFFB5C5/cell reset raiddebuffs|r: "..L["reset all Raid Debuffs"]..".\n"..
            "|cFFFFB5C5/cell reset snippets|r: "..L["reset all Code Snippets"]..".\n"..
            "|cFFFFB5C5/cell reset quickassist|r: "..L["reset Quick Assist for current spec"]..".\n"..
            "|cFFFFB5C5/cell reset all|r: "..L["reset all Cell settings"].."."..
            midnightHelp
        )
    end
end

function Cell_OnAddonCompartmentClick()
    F.ShowOptionsFrame()
end

