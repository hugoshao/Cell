local _, Cell = ...
---@type CellFuncs
local F = Cell.funcs
---@class CellUnitButtonFuncs
local I = Cell.iFuncs
local L = Cell.L

-------------------------------------------------
-- custom indicator
-------------------------------------------------
function I.GetDefaultCustomIndicatorTable(name, indicatorName, type, auraType)
    local t
    if type == "icon" then
        t = {
            ["name"] = name,
            ["indicatorName"] = indicatorName,
            ["type"] = type,
            ["enabled"] = true,
            ["position"] = {"TOPRIGHT", "button", "TOPRIGHT", 0, 3},
            ["frameLevel"] = 5,
            ["size"] = {13, 13},
            ["font"] = {
                {"Cell " .. _G.DEFAULT, 11, "Outline", false, "TOPRIGHT", 2, 1, {1, 1, 1}},
                {"Cell " .. _G.DEFAULT, 11, "Outline", false, "BOTTOMRIGHT", 2, -1, {1, 1, 1}},
            },
            ["showStack"] = true,
            ["showDuration"] = false,
            ["showAnimation"] = true,
            ["auraType"] = auraType,
            ["auras"] = {},
            ["glowOptions"] = {"None", {0.95, 0.95, 0.32, 1}}
        }
    elseif type == "text" then
        t = {
            ["name"] = name,
            ["indicatorName"] = indicatorName,
            ["type"] = type,
            ["enabled"] = true,
            ["position"] = {"TOPRIGHT", "button", "TOPRIGHT", 0, 3},
            ["frameLevel"] = 5,
            ["font"] = {"Cell " .. _G.DEFAULT, 12, "Outline", false},
            ["colors"] = {{0, 1, 0, 1}, {false, 0.5, {1, 1, 0, 1}}, {false, 3, {1, 0, 0, 1}}},
            ["auraType"] = auraType,
            ["auras"] = {},
            ["duration"] = {
                true, -- show duration
                false, -- round up duration
                0, -- decimal
            },
            ["stack"] = {
                true, -- show stack
                false, -- circled stack nums
            },
        }
    elseif type == "bar" then
        t = {
            ["name"] = name,
            ["indicatorName"] = indicatorName,
            ["type"] = type,
            ["enabled"] = true,
            ["position"] = {"BOTTOMRIGHT", "button", "TOPRIGHT", 0, -1},
            ["frameLevel"] = 5,
            ["size"] = {18, 4},
            ["colors"] = {{0, 1, 0, 1}, {false, 0.5, {1, 1, 0, 1}}, {false, 3, {1, 0, 0, 1}}, {0, 0, 0, 1}, {0.07, 0.07, 0.07, 0.9}},
            ["orientation"] = "horizontal",
            ["font"] = {
                {"Cell " .. _G.DEFAULT, 11, "Outline", false, "LEFT", 1, 0, {1, 1, 1}},
                {"Cell " .. _G.DEFAULT, 11, "Outline", false, "RIGHT", -1, 0, {1, 1, 1}},
            },
            ["showStack"] = false,
            ["showDuration"] = false,
            ["maxValue"] = {false, 10, true},
            ["auraType"] = auraType,
            ["auras"] = {},
            ["glowOptions"] = {"None", {0.95, 0.95, 0.32, 1}}
        }
    elseif type == "bars" then
        t = {
            ["name"] = name,
            ["indicatorName"] = indicatorName,
            ["type"] = type,
            ["enabled"] = true,
            ["position"] = {"TOPRIGHT", "button", "TOPRIGHT", 0, 0},
            ["frameLevel"] = 5,
            ["size"] = {18, 4},
            ["num"] = 3,
            ["numPerLine"] = 3,
            ["orientation"] = "top-to-bottom",
            ["spacing"] = {-1, -1},
            ["font"] = {
                {"Cell " .. _G.DEFAULT, 11, "Outline", false, "TOPRIGHT", 2, 1, {1, 1, 1}},
                {"Cell " .. _G.DEFAULT, 11, "Outline", false, "BOTTOMRIGHT", 2, -1, {1, 1, 1}},
            },
            ["showStack"] = false,
            ["showDuration"] = false,
            ["maxValue"] = {false, 10, true},
            ["auraType"] = auraType,
            ["auras"] = {},
            ["glowOptions"] = {"None", {0.95, 0.95, 0.32, 1}}
        }
    elseif type == "rect" then
        t = {
            ["name"] = name,
            ["indicatorName"] = indicatorName,
            ["type"] = type,
            ["enabled"] = true,
            ["position"] = {"TOPRIGHT", "button", "TOPRIGHT", 0, 2},
            ["frameLevel"] = 5,
            ["size"] = {11, 4},
            ["colors"] = {{0, 1, 0, 1}, {false, 0.5, {1, 1, 0, 1}}, {false, 3, {1, 0, 0, 1}}, {0, 0, 0, 1}},
            ["font"] = {
                {"Cell " .. _G.DEFAULT, 11, "Outline", false, "LEFT", 1, 0, {1, 1, 1}},
                {"Cell " .. _G.DEFAULT, 11, "Outline", false, "RIGHT", -1, 0, {1, 1, 1}},
            },
            ["showStack"] = false,
            ["showDuration"] = false,
            ["animationStyle"] = "none",
            ["auraType"] = auraType,
            ["auras"] = {},
            ["glowOptions"] = {"None", {0.95, 0.95, 0.32, 1}}
        }
    elseif type == "icons" then
        t = {
            ["name"] = name,
            ["indicatorName"] = indicatorName,
            ["type"] = type,
            ["enabled"] = true,
            ["position"] = {"TOPRIGHT", "button", "TOPRIGHT", 0, 3},
            ["frameLevel"] = 5,
            ["size"] = {13, 13},
            ["num"] = 5,
            ["numPerLine"] = 5,
            ["orientation"] = "right-to-left",
            ["spacing"] = {0, 0},
            ["font"] = {
                {"Cell " .. _G.DEFAULT, 11, "Outline", false, "TOPRIGHT", 2, 1, {1, 1, 1}},
                {"Cell " .. _G.DEFAULT, 11, "Outline", false, "BOTTOMRIGHT", 2, -1, {1, 1, 1}},
            },
            ["showStack"] = true,
            ["showDuration"] = false,
            ["showAnimation"] = true,
            ["auraType"] = auraType,
            ["auras"] = {},
            ["glowOptions"] = {"None", {0.95, 0.95, 0.32, 1}}
        }
    elseif type == "color" then
        t = {
            ["name"] = name,
            ["indicatorName"] = indicatorName,
            ["type"] = type,
            ["enabled"] = true,
            ["anchor"] = "healthbar-current",
            ["frameLevel"] = 1,
            ["colors"] = {"gradient-vertical", {1, 0, 0.4, 1}, {0, 0, 0, 1}, {0, 1, 0, 1}, {0.5, {1, 1, 0, 1}}, {3, {1, 0, 0, 1}}},
            ["auraType"] = auraType,
            ["auras"] = {},
        }
    elseif type == "texture" then
        t = {
            ["name"] = name,
            ["indicatorName"] = indicatorName,
            ["type"] = type,
            ["enabled"] = true,
            ["position"] = {"TOP", "button", "TOP", 0, 0},
            ["size"] = {16, 16},
            ["frameLevel"] = 10,
            ["texture"] = {"Interface\\AddOns\\Cell\\Media\\Shapes\\circle_blurred.tga", 0, {1, 1, 1, 1}},
            ["auraType"] = auraType,
            ["auras"] = {},
            ["fadeOut"] = true,
        }
    elseif type == "glow" then
        t = {
            ["name"] = name,
            ["indicatorName"] = indicatorName,
            ["type"] = type,
            ["enabled"] = true,
            ["frameLevel"] = 1,
            ["auraType"] = auraType,
            ["auras"] = {},
            ["glowOptions"] = {"Pixel", {0.95, 0.95, 0.32, 1}, 9, 0.25, 8, 2},
            ["fadeOut"] = true,
        }
    elseif type == "overlay" then
        t = {
            ["name"] = name,
            ["indicatorName"] = indicatorName,
            ["type"] = type,
            ["enabled"] = true,
            ["smooth"] = false,
            ["frameLevel"] = 1,
            ["colors"] = {{0, 0.61, 1, 0.55}, {false, 0.5, {1, 1, 0, 0.5}}, {false, 3, {1, 0, 0, 0.5}}},
            ["orientation"] = "horizontal",
            ["auraType"] = auraType,
            ["auras"] = {},
        }
    elseif type == "block" then
        t = {
            ["name"] = name,
            ["indicatorName"] = indicatorName,
            ["type"] = type,
            ["enabled"] = true,
            ["position"] = {"TOPRIGHT", "button", "TOPRIGHT", 0, 3},
            ["frameLevel"] = 5,
            ["size"] = {10, 10},
            ["colors"] = {"duration", {0, 1, 0, 1}, {false, 0.5, {1, 1, 0, 1}}, {false, 3, {1, 0, 0, 1}}, {0, 0, 0, 1}},
            ["font"] = {
                {"Cell " .. _G.DEFAULT, 11, "Outline", false, "TOPRIGHT", 2, 1, {1, 1, 1}},
                {"Cell " .. _G.DEFAULT, 11, "Outline", false, "BOTTOMRIGHT", 2, -1, {1, 1, 1}},
            },
            ["showStack"] = false,
            ["showDuration"] = false,
            ["animationStyle"] = "clock",
            ["auraType"] = auraType,
            ["auras"] = {},
            ["glowOptions"] = {"None", {0.95, 0.95, 0.32, 1}}
        }
    elseif type == "blocks" then
        t = {
            ["name"] = name,
            ["indicatorName"] = indicatorName,
            ["type"] = type,
            ["enabled"] = true,
            ["position"] = {"TOPRIGHT", "button", "TOPRIGHT", 0, 3},
            ["frameLevel"] = 5,
            ["size"] = {10, 10},
            ["num"] = 5,
            ["numPerLine"] = 5,
            ["orientation"] = "right-to-left",
            ["spacing"] = {-1, -1},
            ["font"] = {
                {"Cell " .. _G.DEFAULT, 11, "Outline", false, "TOPRIGHT", 2, 1, {1, 1, 1}},
                {"Cell " .. _G.DEFAULT, 11, "Outline", false, "BOTTOMRIGHT", 2, -1, {1, 1, 1}},
            },
            ["showStack"] = false,
            ["showDuration"] = false,
            ["animationStyle"] = "clock",
            ["auraType"] = auraType,
            ["auras"] = {},
            ["glowOptions"] = {"None", {0.95, 0.95, 0.32, 1}}
        }
    elseif type == "border" then
        t = {
            ["name"] = name,
            ["indicatorName"] = indicatorName,
            ["type"] = type,
            ["enabled"] = true,
            ["thickness"] = 2,
            ["frameLevel"] = 10,
            ["auraType"] = auraType,
            ["auras"] = {},
            ["fadeOut"] = true,
        }
    elseif type == "highlightDebuffs" then
        t = {
            ["name"] = name,
            ["indicatorName"] = indicatorName,
            ["type"] = type,
            ["enabled"] = true,
            ["position"] = {"CENTER", "button", "CENTER", 0, 3},
            ["frameLevel"] = 20,
            ["size"] = {22, 22},
            ["num"] = 3,
            ["showDuration"] = true,
            ["showStack"] = true,
            ["animationStyle"] = "clock",
            ["font"] = {
                {"Cell " .. _G.DEFAULT, 11, "Outline", false, "TOPRIGHT", 2, 1, {1, 1, 1}},
                {"Cell " .. _G.DEFAULT, 11, "Outline", false, "BOTTOMRIGHT", 2, -1, {1, 1, 1}},
            },
            ["orientation"] = "left-to-right",
            ["filterClasses"] = {["bossaura"] = true},
            ["auraType"] = "debuff",
            ["auras"] = {},
        }
        auraType = "debuff"
    end

    if auraType == "buff" then
        t["castBy"] = "me"
        if Cell.isRetail then
            t["trackByName"] = false
        else
            t["trackByName"] = true
        end
    else
        t["castBy"] = "anyone"
    end

    return t
end

-------------------------------------------------
-- weakened soul (Weakened Soul, debuff 6788)
-- Forever-only: retail removed this debuff in Dragonflight
-------------------------------------------------
function I.GetDefaultWeakenedSoulIndicator()
    return {
        ["name"] = L["Weakened Soul"],
        ["indicatorName"] = "weakenedSoul",
        ["type"] = "built-in",
        ["enabled"] = false,
        -- 设置页法术选择器的标签要读这个：没有它会 index nil（"Buff List"）
        ["auraType"] = "buff",
        -- "me" = 只看我施放的减益（默认，也是战场里的强制档）；"any" = 任何玩家施放的
        ["source"] = "me",
        ["position"] = {"BOTTOMRIGHT", "button", "BOTTOMRIGHT", 0, 3},
        ["frameLevel"] = 5,
        ["size"] = {15, 15},
        ["showDuration"] = false,
        --! 动画改成和自定义指示器一样的下拉（none / vertical / clock）。
        --! 老存档里可能还留着 showAnimation=true，读取时按 clock 处理。
        ["animationStyle"] = "clock",
        ["font"] = {
            {"Cell " .. _G.DEFAULT, 11, "Outline", false, "TOPRIGHT", 2, 1, {1, 1, 1}},
            -- 第二天是持续时间字体（设置里"持续时间字体"那一项）
            {"Cell " .. _G.DEFAULT, 11, "Outline", false, "CENTER", 0, 0, {1, 1, 1}},
        },
    }
end

-------------------------------------------------
-- weakened soul: seed once per layout + revision sync
-------------------------------------------------
-- Rules:
--   * a layout is seeded ONCE and remembered; if the user deletes the entry afterwards it
--     is not put back on the next update -- deleting it is their call;
--   * a layout where the user built his own indicator tracking 6788 is left alone;
--   * if we later change the shipped definition, the change is applied to layouts that
--     still carry our entry only (see WS_REV below); the user's position and on/off state
--     are never touched.
-- `force` = manual /cell ws path: re-seeds layouts the user deleted. Returns seeded/updated.
--! 每登录一次都跑（由 F.RepairLayouts 调用），幂等。
--! 做两件事，都是"清理"，不新增任何东西：
--!   1. 删掉布局里所有**自定义**的"虚弱灵魂"指示器。自定义版读的是 6788 这条减益，
--!      而战斗中减益数据被藏 ⇒ 它脱战能画、进战斗必然消失，谁建的都没用。判据四条任一命中：
--!      `_wsRev`（我们早前自动种的）/ indicatorName == "weakenedSoul" /
--!      名字是"虚弱灵魂""Weakened Soul" / 法术列表里含 6788。
--!   2. 清掉老版本留在自定义指示器上的 `playerCastDebuff`（"战斗中也显示"）。那个开关
--!      依赖战斗日志，而本客户端把 COMBAT_LOG_EVENT_UNFILTERED 整个禁掉了，留着只会让
--!      指示器在战斗里行为诡异。设置面板里的这个勾已经移除。
function F.RemoveCustomWeakSoulIndicators()
    local builtIns = Cell.defaults.builtIns or 0
    local removed, cleared = 0, 0

    local function IsWeakSoul(ind)
        if ind["_wsRev"] then return true end
        if ind["indicatorName"] == "weakenedSoul" then return true end
        local name = ind["name"]
        if type(name) == "string" then
            local plain = name:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
            plain = plain:gsub("^%s+", ""):gsub("%s+$", "")
            if plain:lower() == "weakened soul" or plain == "虚弱灵魂" then return true end
        end
        local auras = ind["auras"]
        if type(auras) == "table" then
            for _, entry in ipairs(auras) do
                local id = type(entry) == "table" and tonumber(entry.id or entry.spellId) or tonumber(entry)
                if id == 6788 then return true end
            end
        end
        return false
    end

    for _, layout in pairs(CellDB["layouts"] or {}) do
        local list = layout["indicators"]
        if type(list) == "table" then
            for i = #list, 1, -1 do
                local ind = list[i]
                if type(ind) == "table" and i > builtIns then
                    if IsWeakSoul(ind) then
                        tremove(list, i)
                        removed = removed + 1
                    elseif ind["playerCastDebuff"] ~= nil then
                        ind["playerCastDebuff"] = nil
                        cleared = cleared + 1
                    end
                end
            end
        end
    end
    return removed, cleared
end

function F.SeedWeakenedSoul(force)
    local removed = F.RemoveCustomWeakSoulIndicators()
    local wsdb = CellDB["weakenedSoulSeed"]
    if type(wsdb) ~= "table" then wsdb = {}; CellDB["weakenedSoulSeed"] = wsdb end
    if removed > 0 then wsdb["removedCustom"] = removed end
    return 0, removed
end

-------------------------------------------------
-- dispels: custom debuff type color
-------------------------------------------------
function I.GetDebuffTypeColor(debuffType)
    if issecretvalue and issecretvalue(debuffType) then return 0, 0, 0 end
    if debuffType and CellDB["debuffTypeColor"][debuffType] then
        return CellDB["debuffTypeColor"][debuffType]["r"], CellDB["debuffTypeColor"][debuffType]["g"],
            CellDB["debuffTypeColor"][debuffType]["b"]
    else
        return 0, 0, 0
    end
end

function I.SetDebuffTypeColor(debuffType, r, g, b)
    if debuffType and CellDB["debuffTypeColor"][debuffType] then
        CellDB["debuffTypeColor"][debuffType]["r"] = r
        CellDB["debuffTypeColor"][debuffType]["g"] = g
        CellDB["debuffTypeColor"][debuffType]["b"] = b
    end
end

-- with the standard Blizzard debuff type colors
local CellDebuffTypeColorFallback = {
    ["none"]    = {r = 0.80, g = 0.00, b = 0.00},
    ["Magic"]   = {r = 0.20, g = 0.60, b = 1.00},
    ["Curse"]   = {r = 0.60, g = 0.00, b = 1.00},
    ["Disease"] = {r = 0.60, g = 0.40, b = 0.00},
    ["Poison"]  = {r = 0.00, g = 0.60, b = 0.00},
    [""]        = {r = 0.80, g = 0.00, b = 0.00},
}

function I.ResetDebuffTypeColor()
    -- copy from WoW global if available, otherwise use local fallback
    local source = DebuffTypeColor or CellDebuffTypeColorFallback
    CellDB["debuffTypeColor"] = F.Copy(source)
    -- add Bleed
    CellDB["debuffTypeColor"]["Bleed"] = {r = 1, g = 0.2, b = 0.6}
    -- add cleu
    -- CellDB["debuffTypeColor"].cleu = {r=0, g=1, b=1}
end