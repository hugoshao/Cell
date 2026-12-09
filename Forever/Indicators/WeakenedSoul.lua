--! ===========================================================================
--! 虚弱灵魂（Weakened Soul）—— 无限服专用内置指示器
--! ---------------------------------------------------------------------------
--! 2026-11-28 推翻重做：不再读任何光环数据，也不再拿「真言术：盾」反推时间。
--!
--! 为什么推翻旧做法：无限服有大量天赋 / 技能 / 装备会缩短这条减益，也有专门的
--! 驱散技能，「有人被套盾 ⇒ 从那一刻起算 15 秒」这套推算已经不成立。
--!
--! 现在怎么取数：完全不取。过滤和绘制都由引擎（真 AuraContainer）完成，
--! 见 Forever/RaidFrames/CombatAuraDisplay.lua 里 BuildGroupsForIndicator 的
--! "weakenedSoul" 分支：
--!   · filter = "HARMFUL"；来源「我」时再并上 "PLAYER" 过滤令牌（令牌 = 只有我施放）
--!   · candidateFilters.maxDuration = 16 —— 上限 16 秒：30 秒以上的减益、15 分钟的
--!     圣骑士自律、永久减益全部在 C 侧被挡掉。12.x 战斗中 spellId / duration 都是
--!     secret，Lua 读不到，只有引擎内部比得了。
--!   · candidateFilters.isFromPlayerOrPlayerPet = true —— 两档都带。它管的是
--!     「**任何玩家或其宠物**施放」（⛔ 不是「我」）：副本怪 / 首领套的减益在引擎侧
--!     就被挡掉，只有玩家来源的短减益能进来。
--!   · 战场 / 竞技场强制按「我」：敌方玩家也是玩家，上面那个布尔挡不掉他们；引擎没有
--!     任何「施法者是否友方」判定项，12.x 也读不到施法者 ⇒ 只能退回只看自己。
--!
--! 引擎没有「时长下限」，比 14 秒更短的法术也会漏进来；它们画的是自己的图标，
--! 不会被误认成虚弱灵魂（玩家 11-28 明确接受这一点）。
--!
--! 这个文件现在只剩三件事：把设置记下来、给老的调用点留空壳、提供一个诊断命令。
--! ===========================================================================

local F = Cell.funcs
local I = Cell.iFuncs

--! 最近一次应用到的配置。真正的过滤读的是布局表里的 source（CombatAuraDisplay 直接读），
--! 这里只留一份给诊断命令看。
local cfg = { enabled = false, source = "me" }

--! 老的创建入口，现在只留一个「占位空帧」：UnitButton_OnLoad 和设置页预览都会调它。
--! ⛔ 不能直接删——删了就是 "attempt to call a nil value"，整个框体连带建不出来。
--! ⛔ 也不能什么都不建：设置页预览那边写的是
--!     `bd.indicators[name] or I.CreateIndicator(previewButton, t)`，
--!     没有这个键就会掉进通用构造，给 weakenedSoul 建出一个假的通用指示器。
--! 这个帧永远隐藏、1×1，只负责占住那个键；画图标的是引擎容器。
--! 三个假方法（SetFont / ShowDuration / SetAnimationStyle）是必须的：通用设置循环
--! 对每个 indicator 都会调，缺一个就是从中间断掉，设置页一片空白。
function I.CreateWeakenedSoul(parent)
    local bd = parent and F.BD(parent)
    if not bd or not bd.indicators then return end
    if bd.indicators.weakenedSoul then return end
    pcall(function()
        local host = (bd.widgets and bd.widgets.indicatorFrame) or parent
        local f = CreateFrame("Frame", nil, host)
        f:Hide()
        f:SetSize(1, 1)
        f:SetIgnoreParentAlpha(true)
        f.SetFont = function() end
        f.ShowDuration = function() end
        f.SetAnimationStyle = function() end
        bd.indicators.weakenedSoul = f
    end)
end

--! 启用 / 停用：只记状态。真正建容器 / 销毁容器由 CombatAuraDisplay 的
--! "UpdateIndicators" 回调按 TRACKED 列表处理（weakenedSoul 已在该列表里）。
function I.EnableWeakenedSoul(enabled, t)
    t = t or {}
    --! 老存档里的这一条可能没有 auraType（设置页法术选择器要拿它拼标题，缺了就报错）。
    if t["auraType"] ~= "buff" then t["auraType"] = "buff" end
    cfg.enabled = (enabled == true)
    --! 默认「我」：老存档里没写过 source 的一律按「我」处理。
    cfg.source = (t["source"] == "any") and "any" or "me"
end

--! 字体 / 尺寸 / 位置变化时调用。引擎容器由 "UpdateIndicators" / "UpdateLayout"
--! 回调统一重调，这里不需要额外动作。
function I.RefreshWeakenedSoulFrames()
end

--! 诊断：/run Cell.funcs.WSProbeHelpful()
--! 只报引擎侧的配置和容器数量，不再读光环（战斗里本来就读不到）。
function Cell.funcs.WSProbeHelpful()
    local source = (cfg.source == "any") and "any" or "me"
    local pvp = false
    pcall(function()
        local _, iType = IsInInstance()
        pvp = (iType == "pvp" or iType == "arena")
    end)
    local forced = pvp and "me" or source
    local containers, buttons = 0, 0
    if F.IterateAllUnitButtons and I.HasCombatAuraContainer then
        F.IterateAllUnitButtons(function(b)
            buttons = buttons + 1
            if I.HasCombatAuraContainer(b, "weakenedSoul") then
                containers = containers + 1
            end
        end)
    end
    F.Print(string.format("[WS] 启用=%s 设置来源=%s 战场=%s 实际来源=%s 容器=%d/%d 最长时长=16 秒",
        tostring(cfg.enabled), tostring(source), tostring(pvp), tostring(forced), containers, buttons))
end
