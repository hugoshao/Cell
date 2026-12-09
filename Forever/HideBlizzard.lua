local _, Cell = ...
local F = Cell.funcs
local L = Cell.L

Cell.vars.editModeOpen = false

local hardDisabled = false
local hiddenParent = CreateFrame("Frame", nil, UIParent)
hiddenParent:SetAllPoints()
hiddenParent:Hide()
local parentHooks = {}
local looseParents = {}
local reenteringParent = {}
local TrySuppressForGroup
local KillFrame
local QuietCompactParty
local FrameIsForbidden
local ApplyEditModeOverlaySuppression

local function IsAlreadyParked(parent)
    if not parent or parent == hiddenParent then
        return true
    end
    if parent == UIParent then
        return false
    end
    local ok, shown = pcall(parent.IsShown, parent)
    return ok and not shown
end

local parentWatch = CreateFrame("Frame")
parentWatch:RegisterEvent("PLAYER_REGEN_ENABLED")
parentWatch:SetScript("OnEvent", function()
    for frame in next, looseParents do
        if frame and not FrameIsForbidden(frame) and not InCombatLockdown() then
            local parent = frame.GetParent and frame:GetParent()
            if not IsAlreadyParked(parent) then
                reenteringParent[frame] = true
                pcall(frame.SetParent, frame, hiddenParent)
                reenteringParent[frame] = nil
            end
        end
        looseParents[frame] = nil
    end
end)

local function ShouldHideBlizzardParty()
    return CellDB and CellDB["general"] and CellDB["general"]["hideBlizzardParty"]
end

local function ShouldHideBlizzardRaid()
    return CellDB and CellDB["general"] and CellDB["general"]["hideBlizzardRaid"]
end

local function ShouldHideBlizzardRaidManager()
    return CellDB and CellDB["general"] and CellDB["general"]["hideBlizzardRaidManager"]
end

-- Ping Icon (Indicators/PingIcon.lua) hooks the ping icon Blizzard already builds into its own
-- (hidden) compact frames, which only keeps working while those frames keep receiving events.
-- Stripping events is a CPU optimization, not a correctness requirement, so it's the one that
-- gives way while Ping Icon is on. Toggling it on after events were already stripped needs a
-- /reload -- there is no clean way to restore only the events Blizzard originally registered.
local function ShouldKeepPingEvents()
    local layoutTable = Cell.vars.currentLayoutTable
    if not (layoutTable and layoutTable.indicators) then return false end
    for _, t in pairs(layoutTable.indicators) do
        if t.indicatorName == "pingIcon" then
            return t.enabled == true
        end
    end
    return false
end

local function IsTraditionalPartyStyleActive()
    local pf = _G.PartyFrame
    if not (pf and pf.IsShown) then return false end
    local ok, shown = pcall(pf.IsShown, pf)
    return ok and shown and true or false
end

local function ShouldParkTraditionalParty()
    return ShouldHideBlizzardParty() and IsTraditionalPartyStyleActive()
end

-- 12.x：把「使用团队风格的小队框体」打开之后，PartyFrame:ShouldShow() 返回 false，
-- PartyFrame 和每个 PartyMemberFrame 都由暴雪自己 Hide()，屏幕上根本没有这棵树。
-- 这种情况下 Cell 连 SetAlpha 都不该写：alpha 写入同样会给这棵树打上
-- "tainted by 'Cell'"，而它自己的 OnEvent -> UpdateArt -> ToPlayerArt ->
-- UnitFrame_SetUnit -> securecall -> UnitFrameHealthBar_Update 这条链还会照常跑
-- （它不经过 UpdatePartyFrames，所以「把设置改成 1 就断掉报错」对这条链不成立），
-- 一旦去比较 secret 的 maxValue 就报错，而且队员每掉线一次就再刷一批。
-- 判据全部只读：ShouldShow() 是纯读（ShouldShowPartyFrames() + not
-- UseRaidStylePartyFrames()），读不到就退回 UseRaidStylePartyFrames()；两者都读不到
-- 才按「没交给暴雪」处理，保持旧行为。
local traditionalHandedOffLogged = false
local function TraditionalPartyHandedOff()
    local pf = _G.PartyFrame
    local handedOff
    if pf and pf.ShouldShow then
        local ok, show = pcall(pf.ShouldShow, pf)
        if ok and type(show) == "boolean" then
            handedOff = not show
        end
    end
    if handedOff == nil then
        local em = _G.EditModeManagerFrame
        if em and em.UseRaidStylePartyFrames then
            local ok, raidStyle = pcall(em.UseRaidStylePartyFrames, em)
            if ok and type(raidStyle) == "boolean" then
                handedOff = raidStyle
            end
        end
    end
    handedOff = handedOff == true
    if handedOff and not traditionalHandedOffLogged then
        traditionalHandedOffLogged = true
        F.Debug("|cff888888[HideBlizzard]|r 传统小队框体已交给暴雪自己隐藏，Cell 不再写它的 alpha")
    end
    return handedOff
end
F.TraditionalPartyHandedOff = TraditionalPartyHandedOff

-- 25：传统小队成员框体唯一的刷新入口是它自己的 OnEvent
-- （GROUP_ROSTER_UPDATE / UNIT_CONNECTION / UNIT_ENTERED_VEHICLE ... -> UpdateArt ->
-- ToPlayerArt -> UnitFrame_SetUnit -> securecall -> UnitFrameHealthBar_Update）。
-- 「设置值=1」只断掉 PartyFrame:UpdatePartyFrames -> UpdateMember 那一条，断不掉这一条。
-- 而这些框体在 handed-off 状态下由暴雪自己 Hide()，屏幕上根本不存在，事件留着毫无用处。
-- 所以整批摘掉：没有 OnEvent -> UpdateArt 就没有 maxValue 比较，报错不再取决于 taint 从哪来。
-- 只处理成员框体（五个报错栈全部从这里进），PartyFrame 自己的事件保持原样。
-- 与「摘事件」的旧实现（第一版 25，StripTraditionalEvents）的区别：那次是在值=0 的机器上
-- 摘的，暴雪仍从 GROUP_ROSTER_UPDATE -> UpdatePartyFrames -> UpdateMember 直连更新框体，
-- 根本不经过 OnEvent，所以无效；现在是值=1（UpdatePartyFrames 走 Hide 分支）+ 摘 OnEvent，
-- 两条路同时封死。
local function StripTraditionalPartyMemberEvents()
    if not TraditionalPartyHandedOff() then return end
    -- RegisterEvent/UnregisterEvent 对受保护框体在战斗中受限，等下一次组队事件再摘。
    if InCombatLockdown() then return end
    local function strip(frame)
        if not frame or FrameIsForbidden(frame) then return end
        local ok, registered = pcall(function()
            return frame.IsEventRegistered and frame:IsEventRegistered("GROUP_ROSTER_UPDATE")
        end)
        -- Setup 一定会注册这个事件；还注册着就说明是新 Setup 出来的，再摘一次。
        -- 12.x 的 PartyMemberFrameTemplate 是无名模板，实例没有全局名，只能靠池/父框体字段拿；
        -- IsEventRegistered 读不到（权限/版本差异）时按"还注册着"处理，宁可多摘一次。
        if not ok or registered then
            pcall(frame.UnregisterAllEvents, frame)
        end
    end
    local pf = _G.PartyFrame
    if pf then
        if pf.PartyMemberFramePool then
            pcall(function()
                for memberFrame in pf.PartyMemberFramePool:EnumerateActive() do
                    strip(memberFrame)
                    strip(memberFrame.PetFrame)
                end
            end)
        end
        for i = 1, (_G.MAX_PARTY_MEMBERS or 4) do
            strip(pf["MemberFrame" .. i])
        end
    end
    for i = 1, 4 do
        strip(_G["PartyMemberFrame" .. i])
        strip(_G["PartyMemberFrame" .. i .. "PetFrame"])
    end
end
F.StripTraditionalPartyMemberEvents = StripTraditionalPartyMemberEvents

function F.IsEditModeOpen()
    local em = _G.EditModeManagerFrame
    if em then
        -- editModeActive is the flag Blizzard sets inside EnterEditMode/ExitEditMode, so
        -- where it exists it is already correct while OnShow is still running. A 12.x
        -- client reported IsEditModeActive as nil, so every probe here is optional and
        -- the Cell.vars.editModeOpen flag set by HookEditMode is the real fallback.
        -- editModeActive 是 EnterEditMode/ExitEditMode 里直接写的字段。有的分支把
        -- 这个方法删了、字段还在，所以先读字段：它比任何包装方法都更接近源头。
        local okf, field = pcall(rawget, em, "editModeActive")
        if okf and type(field) == "boolean" then
            return field
        end
        if em.IsEditModeActive then
            local ok, active = pcall(em.IsEditModeActive, em)
            if ok and type(active) == "boolean" then
                return active
            end
        end
        if em.IsShown then
            local ok, shown = pcall(em.IsShown, em)
            if ok and shown then
                return true
            end
        end
    end
    return Cell.vars.editModeOpen == true
end

FrameIsForbidden = function(frame)
    if not frame then return true end
    local ok, forbidden = pcall(function()
        return frame.IsForbidden and frame:IsForbidden()
    end)
    return (not ok) or forbidden
end

local function StickToHiddenParent(frame, shouldHide)
    if not frame or FrameIsForbidden(frame) or parentHooks[frame] then return end
    parentHooks[frame] = true
    pcall(function()
        hooksecurefunc(frame, "SetParent", function(self)
            if reenteringParent[self] then return end
            -- Deferred instead of synchronous: Blizzard can call SetParent on these
            -- frames from inside its own protected call chains (e.g. Edit Mode
            -- laying out its managed frames), and re-parenting here immediately
            -- would run Cell's code mid-chain and taint the rest of it (the same
            -- mechanism behind the CompactUnitFrame_SetUpFrame/RegisterEvent hooks
            -- removed elsewhere in this file). C_Timer.After starts a fresh,
            -- untainted execution one frame later.
            C_Timer.After(0, function()
                if reenteringParent[self] then return end
                if not shouldHide() then return end
                local parent = self.GetParent and self:GetParent()
                if IsAlreadyParked(parent) then return end
                if InCombatLockdown() then
                    looseParents[self] = true
                    return
                end
                reenteringParent[self] = true
                pcall(self.SetParent, self, hiddenParent)
                reenteringParent[self] = nil
            end)
        end)
    end)
end

local function ParkUnderHiddenParent(frame, shouldHide)
    if not frame or FrameIsForbidden(frame) then return end
    StickToHiddenParent(frame, shouldHide)
    if InCombatLockdown() then
        looseParents[frame] = true
        return
    end
    local parent = frame.GetParent and frame:GetParent()
    if IsAlreadyParked(parent) then return end
    reenteringParent[frame] = true
    pcall(frame.SetParent, frame, hiddenParent)
    reenteringParent[frame] = nil
end

local function StickHiddenParent(frame)
    StickToHiddenParent(frame, ShouldHideBlizzardParty)
end

local function SetFrameAlpha(frame, alpha)
    if not frame or FrameIsForbidden(frame) then return end
    pcall(frame.SetAlpha, frame, alpha)
end

-- Traditional (portrait-style) party frames -- PartyFrame / PartyMemberFrame1-4,
-- PartyFrameTemplates.xml -- are secure-templated, and EVERY other write Cell used
-- to make on them taints the frame: Hide, SetScale, SetParent, UnregisterAllEvents,
-- SetScript("OnUpdate", nil), and the same writes on their HealthBar/PowerBar
-- statusbars. Once tainted, Blizzard's own member-refresh chain
-- (PartyMemberFrame OnEvent -> UpdateArt -> ToPlayerArt -> UnitFrame_SetUnit ->
-- securecall -> UnitFrameHealthBar_Update) can no longer compare the secret
-- maxValue/currValue health values and throws
-- "attempt to compare local 'maxValue' (a secret number value, while execution
-- tainted by 'Cell')" on every member join/leave/disconnect.
-- SetAlpha is the one write that hides them without tainting them, so traditional
-- frames are now alpha-only suppressed: invisible, but left completely intact for
-- Blizzard to keep updating. This applies whether or not the account uses raid-style
-- party frames -- in raid style Blizzard hides PartyFrame itself, so leaving it
-- alone changes nothing visually.
local function AlphaOnly(frame)
    SetFrameAlpha(frame, 0)
end

-- 25: 传统框体的 alpha 值只有一个决定者 —— 当前是否在编辑模式。
-- 之前是硬编码 0（QuietTraditionalParty / HardDisableBlizzardFrames 两处各写一遍），
-- 于是任何一次 sweep 都会把 ApplyEditModeOverlaySuppression 刚恢复的 1 覆盖回 0；
-- 加上 EDIT_MODE_LAYOUTS_UPDATED 到达时 EditModeManagerFrame 还没 IsShown()，读出来的
-- open 是 false，连恢复那一步本身也写成了 0。结果就是玩家必须在编辑模式里禁用全部
-- 插件才能看到、选中暴雪自带的小队框体。
-- 子框体也要一起给同样的 alpha：SetAlpha 是相乘的，容器 1 + 成员 0 依然什么都看不见。
local function PartyAlphaValue()
    return F.IsEditModeOpen() and 1 or 0
end

local function ApplyTraditionalPartyAlpha()
    if TraditionalPartyHandedOff() then return end
    local v = PartyAlphaValue()
    local pf = _G.PartyFrame
    if pf and not FrameIsForbidden(pf) then
        SetFrameAlpha(pf, v)
        if pf.PartyMemberFramePool then
            for memberFrame in pf.PartyMemberFramePool:EnumerateActive() do
                SetFrameAlpha(memberFrame, v)
                SetFrameAlpha(memberFrame.PetFrame, v)
            end
        end
        for i = 1, (_G.MAX_PARTY_MEMBERS or 4) do
            SetFrameAlpha(pf["MemberFrame" .. i], v)
        end
        SetFrameAlpha(pf.DropdownButton, v)
        SetFrameAlpha(pf.PartyMemberFrameDropDown, v)
    end
    for i = 1, 4 do
        SetFrameAlpha(_G["PartyMemberFrame" .. i], v)
        SetFrameAlpha(_G["PartyMemberFrame" .. i .. "PetFrame"], v)
    end
    SetFrameAlpha(_G.PartyMemberBackground, v)
end

local function HideSelectionHighlight(frame)
    if not frame or FrameIsForbidden(frame) then return end
    local hl = frame.selectionHighlight
    if hl then
        pcall(hl.SetShown, hl, false)
        pcall(hl.SetAlpha, hl, 0)
        pcall(hl.SetIgnoreParentAlpha, hl, false)
    end
    local ind = frame.selectionIndicator
    if ind then
        pcall(ind.SetShown, ind, false)
        pcall(ind.SetAlpha, ind, 0)
    end
end

local function ForEachCompactPartyMember(func)
    local members = _G.MEMBERS_PER_RAID_GROUP or 5
    for i = 1, members do
        func(_G["CompactPartyFrameMember" .. i])
        func(_G["CompactPartyFramePet" .. i])
    end
    local cpf = _G.CompactPartyFrame
    if cpf then
        if cpf.memberUnitFrames then
            for _, frame in ipairs(cpf.memberUnitFrames) do
                func(frame)
            end
        end
        if cpf.petUnitFrames then
            for _, frame in ipairs(cpf.petUnitFrames) do
                func(frame)
            end
        end
    end
end

local function ForEachCompactRaidMember(func)
    local members = _G.MEMBERS_PER_RAID_GROUP or 5
    for i = 1, 8 do
        for m = 1, members do
            func(_G["CompactRaidGroup" .. i .. "Member" .. m])
        end
        func(_G["CompactRaidGroup" .. i])
    end
    for i = 1, 80 do
        func(_G["CompactRaidFrame" .. i])
    end
end

local function HideGoldHighlights()
    if ShouldHideBlizzardParty() then
        HideSelectionHighlight(_G.CompactPartyFrame)
        ForEachCompactPartyMember(HideSelectionHighlight)
    end
    if ShouldHideBlizzardRaid() then
        ForEachCompactRaidMember(HideSelectionHighlight)
    end
end

local function QuietStatusBar(bar)
    if not bar or FrameIsForbidden(bar) then return end
    -- Never replace OnEvent (see NeutralizeTraditionalMember below for why):
    -- UnregisterAllEvents already makes the existing handler a no-op.
    pcall(bar.UnregisterAllEvents, bar)
    pcall(bar.SetScript, bar, "OnUpdate", nil)
end

-- NOTE: This used to hooksecurefunc "RegisterEvent"/"RegisterUnitEvent" on each
-- sub-widget to call self:UnregisterEvent(...) synchronously whenever Blizzard
-- (re)registered one. Same problem as the CompactUnitFrame_SetUpFrame hooks
-- removed above: CompactUnitFrame_SetUpFrame/UpdateAll -- called directly out of
-- EnterEditMode/RefreshMembers -- re-registers the health bar's unit event as
-- part of that same continuous member-refresh loop, so this hook body ran mid
-- Blizzard-execution and tainted the rest of the loop (the actual cause of the
-- "secret number value, while execution tainted by 'Cell'" HealPrediction error
-- reproducible by just opening Edit Mode). The direct UnregisterAllEvents call
-- already done alongside every call site (QuietStatusBar, KillFrame,
-- NeutralizeTraditionalMember) runs from ordinary events/tickers instead and is
-- enough -- it just won't undo a re-registration until the next sweep.
local function StopEventRegistration(frame)
end

local function QuietUnitParts(frame)
    if not frame then return end
    local container = frame.HealthBarContainer or frame.HealthBarsContainer
    local health = (container and (container.HealthBar or container.healthBar))
        or frame.healthbar or frame.HealthBar or frame.healthBar
    QuietStatusBar(health)
    StopEventRegistration(health)
    local power = frame.ManaBar or frame.manabar or frame.powerBar or frame.PowerBar
    QuietStatusBar(power)
    StopEventRegistration(power)
    QuietStatusBar(frame.castBar or frame.spellbar or frame.CastingBarFrame)
    QuietStatusBar(frame.powerBarAlt or frame.PowerBarAlt)
    if frame.BuffFrame then
        pcall(frame.BuffFrame.UnregisterAllEvents, frame.BuffFrame)
    end
    if frame.DebuffFrame then
        pcall(frame.DebuffFrame.UnregisterAllEvents, frame.DebuffFrame)
    end
    if frame.AurasFrame then
        pcall(frame.AurasFrame.UnregisterAllEvents, frame.AurasFrame)
    end
    if frame.PetFrame then
        pcall(frame.PetFrame.UnregisterAllEvents, frame.PetFrame)
    end
end

local function SafeHide(frame)
    if not frame then return end
    if InCombatLockdown() then
        pcall(frame.SetAlpha, frame, 0)
        return
    end
    pcall(frame.Hide, frame)
end

-- 25 的最终做法：传统小队框体只做 AlphaOnly，一个事件都不摘。两条理由：
--   1) UnregisterAllEvents 本身就是给这棵框体树打 taint 的写操作之一（见上面的
--      AlphaOnly 注释）。摘它等于自己制造报错的前提条件。
--   2) 它也挡不住暴雪现在这条刷新路径：GROUP_ROSTER_UPDATE ->
--      PartyFrame:UpdatePartyFrames -> memberFrame:UpdateMember，根本不经过框体
--      自己的 OnEvent。实测摘完之后每次组队仍会报 1 条。
-- 真正的断点在 TryEnableRaidStylePartyFrames：把编辑模式里的「使用团队风格的小队框体」
-- 设为开启后，PartyFrame:ShouldShow() 返回 false，暴雪直接走 memberFrame:Hide()
-- 分支，UpdateMember 一次都不会被调用。
-- NOTE: a first cut of 25 stripped events here (UnregisterAllEvents on the member
-- frame plus its health/power bars). That was a regression: UnregisterAllEvents is
-- itself one of the writes that taints this frame tree (see the AlphaOnly note
-- above), and it does not even block Blizzard's current entry point -- member
-- refreshing runs from GROUP_ROSTER_UPDATE -> PartyFrame:UpdatePartyFrames ->
-- memberFrame:UpdateMember, which never goes through the frame's own OnEvent.
-- AlphaOnly leaves the frames completely untouched; Blizzard's secure chain can then
-- compare the secret maxValue/currValue again. The setting is switched to raid style
-- (TryEnableRaidStylePartyFrames) so ShouldShow() returns false and UpdateMember is
-- not called in the first place.

local function NeutralizeTraditionalMember(frame)
    if not frame or FrameIsForbidden(frame) then return end
    -- 暴雪自己接管的情况下（见 TraditionalPartyHandedOff）一个字节都不写。
    if TraditionalPartyHandedOff() then return end
    SetFrameAlpha(frame, PartyAlphaValue())
    -- Never replace OnEvent/UpdateArt/ToPlayerArt/UpdateMember with an addon
    -- closure: Blizzard calls those by reference during its own member refresh,
    -- which would run Cell's code mid-chain and taint the rest of it.
    if frame.PetFrame then
        NeutralizeTraditionalMember(frame.PetFrame)
    end
end

-- NOTE: no longer called for traditional party frames. They get AlphaOnly and
-- nothing else (no UnregisterAllEvents, no Hide / SetScale / SetParent / SetScript).
-- KillFrame stays for frames where Hide is genuinely safe.
KillFrame = function(frame)
    if not frame or FrameIsForbidden(frame) then return end
    pcall(function()
        frame:UnregisterAllEvents()
        frame:SetAlpha(0)
        if not InCombatLockdown() then
            frame:Hide()
        end
    end)
    QuietUnitParts(frame)
    HideSelectionHighlight(frame)
end

-- 25：`InstallPartyMemberNoops` 整个删掉了。它唯一做的事是
-- hooksecurefunc(PartyMemberFrameMixin, "Setup")，而这个钩子在 12.x 上本身就是 taint 源：
-- Setup 挂在**共享的 mixin 表**上，被 addon 包一层之后，每次 self:Setup() 都是从「被 Cell
-- 改过的表」里取方法执行，同一轮 member refresh 里之后跑的
-- OnEvent -> UpdateArt -> ToPlayerArt 就被判成 "execution tainted by 'Cell'"，一比较
-- secret 的 maxValue / myCurrentHealAbsorb 就炸。277x / 303x / 357x 全是这一条链。
-- 它原本负责「新创建的池化成员框体立刻压成 alpha 0」，这件事 0.2 秒的巡检
-- (visibilityWatch -> ApplyHiddenBlizzard -> QuietTraditionalParty -> 遍历
-- PartyMemberFramePool) 本来就会补上，最多差一帧；而在「使用团队风格的小队框体」已开启
-- 的机器上这棵树整个交回暴雪（TraditionalPartyHandedOff），连 alpha 都不该写，更不该装钩子。

-- shrink 之前的 scale 记下来：编辑模式里要原样放回去，不能一律当 1。
local shrinkSavedScale = setmetatable({}, { __mode = "k" })

local function ShrinkContainer(frame)
    if not frame or FrameIsForbidden(frame) then return end
    pcall(function()
        if frame.GetScale then
            local ok, cur = pcall(frame.GetScale, frame)
            if ok and type(cur) == "number" and cur > 0.01 then
                shrinkSavedScale[frame] = cur
            end
        end
        frame:SetAlpha(0)
        if not InCombatLockdown() then
            frame:SetScale(0.001)
        end
    end)
    HideSelectionHighlight(frame)
end

-- 编辑模式里把被缩掉的那块框体放回原样。用途只有一个：让玩家能看见、能点中
-- 它去拖位置/改设置；退出编辑模式立刻再 ShrinkContainer 回去。
local function ExpandContainer(frame)
    if not frame or FrameIsForbidden(frame) then return end
    pcall(function()
        frame:SetAlpha(1)
        if not InCombatLockdown() then
            frame:SetScale(shrinkSavedScale[frame] or 1)
        end
    end)
    for _, child in ipairs({ frame.title, frame.borderFrame, frame.dropdown, frame.menuButton }) do
        SetFrameAlpha(child, 1)
    end
end

-- NOTE: This used to also hooksecurefunc "CompactUnitFrame_SetUpFrame",
-- "CompactUnitFrame_SetUnit" and "CompactUnitFrame_SetUpdateAllOnUpdate" to run
-- StopCompactOnUpdate/UnregisterAllEvents/Hide synchronously. hooksecurefunc does
-- not taint the ORIGINAL call, but the hook body itself still runs as part of the
-- SAME still-open Blizzard execution -- and Blizzard calls CompactUnitFrame_SetUpFrame
-- directly out of EnterEditMode/RefreshMembers while refreshing every party/raid
-- member in one continuous loop. The moment Cell's hook body ran or the next member
-- in that same loop, "execution tainted by 'Cell'" from that hook, causing
-- CompactUnitFrame_UpdateHealPrediction's later secret-number comparisons in the
-- SAME loop to fail (cell bug: opening Edit Mode alone reproduces it). The periodic
-- visibilityWatch ticker below and the event-driven QuietCompactMember sweep (from
-- ordinary events, never from inside a Blizzard call chain) are enough to keep these
-- member frames quiet without hooking Blizzard's own setup functions.

-- NOTE: This used to also call the real CompactUnitFrame_SetUpdateAllOnUpdate(frame,
-- false) and null out frame.updateAllSetupFunc/frame.onUpdateFrame's OnUpdate script --
-- direct writes to Blizzard's own per-frame update-all bookkeeping. Every write like
-- it in this file has turned out to be part of the taint chain behind the
-- HealPrediction error, so this is removed too rather than assumed safe.
local function StopCompactOnUpdate(frame)
end

local function QuietCompactMember(frame)
    if not frame or FrameIsForbidden(frame) then return end
    StopCompactOnUpdate(frame)
    -- Never replace OnEvent here either (see NeutralizeTraditionalMember for why:
    -- CompactUnitFrame_SetUpFrame -- called directly out of EnterEditMode/
    -- RefreshMembers -- can invoke the frame's current OnEvent handler by
    -- reference as part of its own setup, e.g. frame.updateAllEvent tracks which
    -- event that is). UnregisterAllEvents alone makes the existing Blizzard
    -- handler a no-op without ever putting Cell's code on that call stack.
    if not ShouldKeepPingEvents() then
        pcall(frame.UnregisterAllEvents, frame)
    end
    pcall(function()
        if frame.SetScript then
            frame:SetScript("OnUpdate", nil)
        end
    end)
    -- Never SetParent()/Hide() individual compact member frames (this used to
    -- ParkUnderHiddenParent + SafeHide party members here): Edit Mode refreshes
    -- CompactPartyFrameMember1-5 as part of its own party-frame system, and
    -- reparenting/hiding them taints that system the same way reparenting the
    -- container did (the "secret number value...tainted by Cell" HealPrediction
    -- error reproducible by just opening Edit Mode). Alpha-only.
    SetFrameAlpha(frame, 0)
    -- NOTE: This used to also write frame.optionTable.fadeOutOfRange = false and
    -- frame.outOfRange = false. optionTable is commonly a table SHARED across every
    -- compact frame of a given type (not a per-instance copy), so writing into it from
    -- here could mark that shared table as touched by Cell for every frame referencing
    -- it, not just this one -- removed along with everything else in this function that
    -- wasn't a plain UnregisterAllEvents/SetAlpha.
    QuietUnitParts(frame)
    HideSelectionHighlight(frame)
    if frame.PetFrame then
        QuietCompactMember(frame.PetFrame)
    end
end

local function QuietTraditionalMember(frame)
    if not frame or FrameIsForbidden(frame) then return end
    NeutralizeTraditionalMember(frame)
end

local function QuietTraditionalParty()
    -- 暴雪自己已经在隐藏这棵树时直接退出：不写 alpha、一个字节不碰。
    -- 这棵树在「使用团队风格的小队框体」开启后仍然会被暴雪的 UNIT_CONNECTION 等事件
    -- 刷新（memberFrame:OnEvent -> UpdateArt -> ToPlayerArt），所以它身上的 alpha 写入
    -- 只会白白给它打 taint，什么也挡不住。
    if TraditionalPartyHandedOff() then
        -- 不写 alpha，但要把成员框体的事件摘掉：那是暴雪唯一还会执行的刷新链
        -- （见上面 StripTraditionalPartyMemberEvents 的说明）。
        StripTraditionalPartyMemberEvents()
        return
    end
    local pf = _G.PartyFrame
    if pf and not FrameIsForbidden(pf) then
        -- No KillFrame's Hide, no ShrinkContainer's SetScale, no
        -- ParkUnderHiddenParent's SetParent, no UnregisterAllEvents on PartyFrame --
        -- every one of those taints the frame tree and breaks Edit Mode / forbidden
        -- tables. Alpha only, and Edit Mode open means alpha 1 so the player can
        -- actually see and select the frame.
        SetFrameAlpha(pf, PartyAlphaValue())
        if pf.PartyMemberFramePool then
            for memberFrame in pf.PartyMemberFramePool:EnumerateActive() do
                NeutralizeTraditionalMember(memberFrame)
            end
        end
        for i = 1, (_G.MAX_PARTY_MEMBERS or 4) do
            QuietTraditionalMember(pf["MemberFrame" .. i])
        end
        SetFrameAlpha(pf.DropdownButton, PartyAlphaValue())
        SetFrameAlpha(pf.PartyMemberFrameDropDown, PartyAlphaValue())
    end
    for i = 1, 4 do
        QuietTraditionalMember(_G["PartyMemberFrame" .. i])
        QuietTraditionalMember(_G["PartyMemberFrame" .. i .. "PetFrame"])
    end
    SetFrameAlpha(_G.PartyMemberBackground, PartyAlphaValue())
end

-- NOTE: This used to also monkey-patch CompactPartyFrame/CompactRaidFrameContainer's
-- own methods (RefreshMembers/UpdateSystem/UpdateMemberLayout/TryUpdate/UpdateAll/
-- ApplyToFrames) to Swallow, a plain addon closure written directly onto the
-- Blizzard frame's table. CompactRaidFrameContainer shares Edit Mode's
-- BottomManagedFrameContainer layout pass with the Cooldown Viewers; when that
-- shared pass called into the swapped-in Swallow closure, execution transferred
-- into Cell's addon code from inside Blizzard's protected call chain, tainting
-- the rest of that pass -- including the Cooldown Viewer siblings processed in
-- the same secureexecuterange loop (cell bugs 01-05). UnregisterAllEvents +
-- alpha/scale (already done elsewhere) is enough to keep these frames quiet
-- without ever replacing their methods.

QuietCompactParty = function()
    local cpf = _G.CompactPartyFrame
    if cpf and not FrameIsForbidden(cpf) then
        if F.IsEditModeOpen() then
            -- 编辑模式里这块就是玩家要拖的「小队框体」：先放回来，别摘事件也别缩，
            -- 否则它和它的标题栏一起全透明，鼠标点不中（只能禁用全部插件才选得到）。
            ExpandContainer(cpf)
            return
        end
        if not ShouldKeepPingEvents() then
            pcall(cpf.UnregisterAllEvents, cpf)
        end
        ShrinkContainer(cpf)
        SetFrameAlpha(cpf.title, 0)
        SetFrameAlpha(cpf.borderFrame, 0)
        HideSelectionHighlight(cpf)
        if not InCombatLockdown() then
            if cpf.dropdown then
                pcall(cpf.dropdown.Hide, cpf.dropdown)
            end
            if cpf.menuButton then
                pcall(cpf.menuButton.Hide, cpf.menuButton)
            end
        else
            SetFrameAlpha(cpf.dropdown, 0)
            SetFrameAlpha(cpf.menuButton, 0)
        end
    end
    ForEachCompactPartyMember(function(frame)
        QuietCompactMember(frame)
    end)
end

-- 编辑模式里把暴雪团队框体放回来。只放容器不够：平时的清扫是逐个把
-- CompactRaidGroup1-8 / CompactRaidFrame1-80（及其宠物）压成 alpha 0 的，子 alpha
-- 会乘到父上，容器 alpha 1 + 成员 alpha 0 还是空的——和小队框体那条教训一样。
-- 全部只写 SetAlpha，不 Show / 不 SetParent / 不摘事件，taint 边界与小队一致。
local function ExpandCompactRaid()
    local container = _G.CompactRaidFrameContainer
    if not container or FrameIsForbidden(container) then return end
    ExpandContainer(container)
    ForEachCompactRaidMember(function(frame)
        SetFrameAlpha(frame, 1)
        if frame and frame.PetFrame then
            SetFrameAlpha(frame.PetFrame, 1)
        end
    end)
    local manager = _G.CompactRaidFrameManager
    if ShouldHideBlizzardRaidManager() and manager and not FrameIsForbidden(manager) then
        ExpandContainer(manager)
        ExpandContainer(manager.container)
        SetFrameAlpha(manager.toggleButton, 1)
        SetFrameAlpha(manager.displayFrame, 1)
    end
end

local function QuietCompactRaid()
    local container = _G.CompactRaidFrameContainer
    if container and not FrameIsForbidden(container) then
        if F.IsEditModeOpen() then
            -- 编辑模式里这块就是玩家要拖的「团队框体」，放回来别摘事件也别缩。
            ExpandCompactRaid()
            return
        end
        -- Never SetParent()/Hide() this frame: it shares Edit Mode's
        -- BottomManagedFrameContainer layout with the Cooldown Viewers, and
        -- reparenting it out taints that shared managed-frame system (cell
        -- bugs 01-07). Alpha/scale + dead events is the taint-safe way to
        -- suppress it.
        if not ShouldKeepPingEvents() then
            pcall(container.UnregisterAllEvents, container)
        end
        ShrinkContainer(container)
    end
    for i = 1, 8 do
        SetFrameAlpha(_G["CompactRaidGroup" .. i], 0)
    end
    ForEachCompactRaidMember(function(frame)
        QuietCompactMember(frame)
    end)
end

local function QuietRaidManager()
    local manager = _G.CompactRaidFrameManager
    if not manager or FrameIsForbidden(manager) then return end
    pcall(function()
        manager:UnregisterAllEvents()
        SafeHide(manager)
        if not InCombatLockdown() then
            ParkUnderHiddenParent(manager, ShouldHideBlizzardRaidManager)
            if CompactRaidFrameManager_SetSetting then
                CompactRaidFrameManager_SetSetting("IsShown", "0")
            end
        else
            looseParents[manager] = true
        end
    end)
    SetFrameAlpha(manager.container, 0)
    SetFrameAlpha(manager.toggleButton, 0)
    SetFrameAlpha(manager.displayFrame, 0)
end

ApplyEditModeOverlaySuppression = function()
    -- While Edit Mode is open, CompactRaidFrameContainer and CompactRaidFrameManager
    -- are managed by Blizzard's shared BottomManagedFrameContainer layout system --
    -- the same one that parents EssentialCooldownViewer/UtilityCooldownViewer.
    -- Calling Hide()/SetParent() on them here (as SafeHide/ParkUnderHiddenParent do)
    -- taints that shared managed-frame system and throws forbidden-table errors in
    -- Blizzard_CooldownViewer the next time it touches auraInstanceIDToItemFramesMap
    -- (cell bugs 01-04). Alpha/scale suppression via ShrinkContainer is the only
    -- taint-safe way to hide these frames while Edit Mode is active.
    if ShouldHideBlizzardRaid() then
        if F.IsEditModeOpen() then
            -- 25：团队框体也照小队框体的做法放回来。理由同样是「编辑模式里要能看见、
            -- 能选中」，否则它只是被缩成一条点不中的竖条；退出编辑模式立刻缩回去。
            ExpandCompactRaid()
        else
            ShrinkContainer(_G.CompactRaidFrameContainer)
        end
    end
    if ShouldHideBlizzardParty() then
        -- PartyFrame: alpha only (ShrinkContainer's SetScale taints it). While Edit
        -- Mode is open it gets alpha 1 back: the player has to be able to see and
        -- click it to reach its own settings (e.g. UseRaidStylePartyFrames, which is
        -- what gets the account out of the traditional path in the first place).
        -- PartyFrame is the Edit Mode system frame for the party unit-frame system
        -- (PartyFrameMixin includes EditModeUnitFrameSystemMixin), so this is exactly
        -- the frame the player selects there. Restored on the whole tree, not just the
        -- container: child alpha multiplies with the parent's, so container 1 plus
        -- members 0 would still look empty. It is alpha-hidden again one frame after
        -- Edit Mode closes, via the ExitEditMode hook / EDIT_MODE_LAYOUTS_UPDATED.
        ApplyTraditionalPartyAlpha()
        if F.IsEditModeOpen() then
            -- 把值强制成团队样式之后，12.x 编辑模式里的「小队框体」元素就是
            -- CompactPartyFrame 本身（不是 PartyFrame），而它被 ShrinkContainer
            -- 缩到 0.001：这就是「编辑模式里只看到一堆东西、选不到小队框体」的
            -- 真正原因。编辑模式期间放回原尺寸，退出后自动再缩回去。
            ExpandContainer(_G.CompactPartyFrame)
        else
            ShrinkContainer(_G.CompactPartyFrame)
            HideGoldHighlights()
        end
    elseif ShouldHideBlizzardRaid() then
        HideGoldHighlights()
    end
    if ShouldHideBlizzardRaidManager() then
        if F.IsEditModeOpen() then
            ExpandContainer(_G.CompactRaidFrameManager)
            SetFrameAlpha(_G.CompactRaidFrameManager and _G.CompactRaidFrameManager.toggleButton, 1)
            SetFrameAlpha(_G.CompactRaidFrameManager and _G.CompactRaidFrameManager.displayFrame, 1)
        else
            ShrinkContainer(_G.CompactRaidFrameManager)
        end
    end
end

local function ApplyHiddenBlizzard()
    if ShouldHideBlizzardParty() then
        QuietTraditionalParty()
        QuietCompactParty()
    end
    if ShouldHideBlizzardRaid() then
        QuietCompactRaid()
    end
    if ShouldHideBlizzardRaidManager() then
        QuietRaidManager()
    end
    ApplyEditModeOverlaySuppression()
end

-- A single failed attempt used to permanently give up (raidStyleSwitchAttempted = true
-- forever), including for the two API-existence checks below -- but on WoW Forever,
-- Blizzard_EditMode/the Enum.EditMode* table can simply not be loaded yet at the point
-- GROUP_ROSTER_UPDATE first fires (confirmed by a user still stuck on tainted traditional
-- party frames), which isn't a real incompatibility, just a timing race. Retrying a bounded
-- number of times (once per TrySuppressForGroup pass, e.g. every roster change) instead
-- gives the API a chance to actually be there by the next attempt, while still not retrying
-- forever if it genuinely never shows up on some build.
local MAX_RAID_STYLE_SWITCH_ATTEMPTS = 10
local raidStyleSwitchAttempts = 0

-- Traditional (portrait-style) party frames are secure-templated for click-casting,
-- and every taint-avoidance approach tried for them (alpha, UnregisterAllEvents,
-- Hide, gated/ungated reparent -- see cell bugs from 2026-08-25) still lets Blizzard's
-- own RefreshPartyFrames chain throw "tainted by 'Cell'" errors on unrelated later
-- frame refreshes (opening the game menu, entering Edit Mode). The compact/raid-style
-- party frames (CompactPartyFrame) don't have this problem. Rather than leave
-- traditional-style users with broken frames, silently switch them to raid-style
-- party frames via the Edit Mode API the first time this is detected. Every step is
-- pcall-guarded and existence-checked: on any WoW build where this API doesn't match
-- (e.g. a Midnight API change), this just does nothing instead of erroring.
local lastRaidStyleReason
local raidStyleSwitchConclusive = false
-- True only when an attempt got as far as confirming that the active layout's Party
-- system really does carry UseRaidStylePartyFrames == 0, and then tried to flip it.
-- Everything before that (C_EditMode/Enum missing, .layouts table empty, no Party
-- system found) is just "could not read the layout", which is the normal state on this
-- client: preset layouts never appear in C_EditMode.GetLayouts().layouts, so that table
-- is legitimately empty. Those must stay silent -- see TryEnableRaidStylePartyFrames.
local raidStyleSwitchReachedWrite = false
-- Set when setting.value was written but C_EditMode.SaveLayouts threw: the next
-- attempt has to save again even though every value already reads 1.
local raidStyleSwitchPendingSave = false
local function DebugRaidStyleSwitch(reason)
    lastRaidStyleReason = reason
    F.Debug("|cff888888[RaidStyleSwitch debug]|r " .. reason ..
        " (attempt " .. raidStyleSwitchAttempts .. "/" .. MAX_RAID_STYLE_SWITCH_ATTEMPTS .. ")")
end

local TryEnableRaidStylePartyFramesOnce

-- log once (debug only), and only if the last attempt actually reached the write stage
local function TryEnableRaidStylePartyFrames()
    local before = raidStyleSwitchAttempts
    raidStyleSwitchReachedWrite = false
    local result = TryEnableRaidStylePartyFramesOnce()
    -- Only log when we actually saw the setting (Party system present AND
    -- UseRaidStylePartyFrames == 0) and still failed to write it -- e.g. SaveLayouts
    -- threw. "Could not read the layout" is not a failure: preset layouts never appear
    -- in C_EditMode.GetLayouts().layouts on this client, so every attempt bails out with
    -- an empty table and nothing is written at all.
    -- 25: no chat message any more. Telling the user to flip an Edit Mode checkbox they
    -- cannot even reach (Cell alpha-hides the frame) was worse than saying nothing.
    if not result and not raidStyleSwitchConclusive and raidStyleSwitchReachedWrite
        and before < MAX_RAID_STYLE_SWITCH_ATTEMPTS and raidStyleSwitchAttempts >= MAX_RAID_STYLE_SWITCH_ATTEMPTS then
        DebugRaidStyleSwitch("gave up after " .. MAX_RAID_STYLE_SWITCH_ATTEMPTS ..
            " attempts: " .. tostring(lastRaidStyleReason or "unknown reason"))
    end
    return result
end

TryEnableRaidStylePartyFramesOnce = function()
    if raidStyleSwitchAttempts >= MAX_RAID_STYLE_SWITCH_ATTEMPTS then return false end
    if InCombatLockdown() then DebugRaidStyleSwitch("skipped: in combat"); return false end
    if not ShouldHideBlizzardParty() then DebugRaidStyleSwitch("skipped: hideBlizzardParty is off"); return false end
    -- NOTE: deliberately NOT gating on IsTraditionalPartyStyleActive() (PartyFrame:IsShown())
    -- here. PartyFrame is now only alpha-hidden by Cell (never Hide()'d), so IsShown()
    -- does reflect Blizzard's own state -- but on a solo/empty party it can still be
    -- false for reasons unrelated to the Edit Mode setting. The setting value read
    -- from C_EditMode below is the actual source of truth and is cheaper to trust.
    if not (C_EditMode and C_EditMode.GetLayouts and C_EditMode.SaveLayouts) then
        raidStyleSwitchAttempts = raidStyleSwitchAttempts + 1
        DebugRaidStyleSwitch("aborted: C_EditMode.GetLayouts/SaveLayouts missing on this build")
        return false
    end
    if not (Enum and Enum.EditModeSystem and Enum.EditModeUnitFrameSetting
        and Enum.EditModeUnitFrameSetting.UseRaidStylePartyFrames
        and Enum.EditModeUnitFrameSystemIndices and Enum.EditModeUnitFrameSystemIndices.Party) then
        raidStyleSwitchAttempts = raidStyleSwitchAttempts + 1
        DebugRaidStyleSwitch("aborted: expected Enum.EditMode* constants missing on this build")
        return false
    end

    local ok, switched, why = pcall(function()
        local layoutInfo = C_EditMode.GetLayouts()
        if not (layoutInfo and layoutInfo.layouts) then
            return false, "GetLayouts() returned no usable layouts table"
        end
        -- 25: no longer guess which layout is "active". The old name/type +
        -- preset-count + ID probing silently gave up whenever the preset count on
        -- that account/build differed -- that is why 24 failed to switch for exactly
        -- the users who then reported the maxValue taint, while accounts where an
        -- older Cell had already written 1 stayed clean.
        -- Instead write every custom layout that carries the Party UnitFrame system,
        -- which is the same loop as the /run macro verified to persist in game.
        -- C_EditMode.SaveLayouts wants the whole layoutInfo table, not a single entry.
        local sawPartySystem = false
        local needSave = raidStyleSwitchPendingSave
        for _, layoutEntry in ipairs(layoutInfo.layouts) do
            local systems = layoutEntry and layoutEntry.systems
            if systems then
                for _, system in ipairs(systems) do
                    if system.system == Enum.EditModeSystem.UnitFrame
                        and system.systemIndex == Enum.EditModeUnitFrameSystemIndices.Party then
                        sawPartySystem = true
                        for _, setting in ipairs(system.settings or {}) do
                            if setting.setting == Enum.EditModeUnitFrameSetting.UseRaidStylePartyFrames then
                                raidStyleSwitchReachedWrite = true
                                if setting.value ~= 1 then
                                    setting.value = 1
                                    needSave = true
                                end
                            end
                        end
                    end
                end
            end
        end
        if not sawPartySystem then
            return false, "no custom layout carries the UnitFrame+Party systemIndex"
        end
        if not needSave then
            return false, "setting already 1 (raid-style already on?)"
        end
        local okSave, saveErr = pcall(C_EditMode.SaveLayouts, layoutInfo)
        if not okSave then
            raidStyleSwitchPendingSave = true
            return false, "SaveLayouts failed: " .. tostring(saveErr)
        end
        raidStyleSwitchPendingSave = false
        return true, "wrote 1 into every Party UnitFrame system"
    end)
    raidStyleSwitchAttempts = raidStyleSwitchAttempts + 1

    if not ok then
        DebugRaidStyleSwitch("pcall errored: " .. tostring(switched))
        return false
    end
    if switched or why == "setting already 1 (raid-style already on?)" then
        -- Conclusive outcome (switched it ourselves, or it's already on) -- no point
        -- retrying further.
        raidStyleSwitchAttempts = MAX_RAID_STYLE_SWITCH_ATTEMPTS
        raidStyleSwitchConclusive = true
    end
    if switched then
        F.Print(L["raidStyleSwitchChatMsg"])
        pcall(function()
            local popup = Cell.CreateConfirmPopup(Cell.frames.anchorFrame, 260,
                L["raidStyleSwitchPopupText"],
                function() ReloadUI() end, nil, true, nil, nil, "raidStyleReloadPopup")
            popup.button1:SetText(_G.RELOADUI)
            popup.button1:SetSize(70, 15)
            popup.button2:SetSize(70, 15)
            popup.button1:ClearAllPoints()
            popup.button1:SetPoint("BOTTOMRIGHT", popup, "BOTTOM", -3, 16)
            popup.button2:ClearAllPoints()
            popup.button2:SetPoint("BOTTOMLEFT", popup, "BOTTOM", 3, 16)
            popup:ClearAllPoints()
            -- Explicitly UIParent, not the popup's actual parent (Cell's own
            -- anchor frame), so it's centered on screen regardless of where
            -- the user has Cell's UI positioned.
            popup:SetPoint("CENTER", UIParent, "CENTER")
            popup:SetFrameStrata("FULLSCREEN_DIALOG")
        end)
        return true
    end
    DebugRaidStyleSwitch(why or "not switched (no reason returned)")
    return false
end

local function HardDisableBlizzardFrames()
    if hardDisabled then return true end
    if InCombatLockdown() then return false end
    if not (ShouldHideBlizzardParty() or ShouldHideBlizzardRaid() or ShouldHideBlizzardRaidManager()) then
        return false
    end

    pcall(function()
        local keepPingEvents = ShouldKeepPingEvents()
        -- 25：这里原来有一句 UIParent:UnregisterEvent("GROUP_ROSTER_UPDATE")，已删除。
        -- 1) 它挡不住任何东西：暴雪 PartyMemberFrameMixin:Setup 里自己就
        --    RegisterEvent("GROUP_ROSTER_UPDATE")，小队框体的刷新从来不靠 UIParent 这一个
        --    注册点（实测摘掉之后组队照样刷、照样报错）。
        -- 2) 它是 Cell 唯一一个写在 UIParent 上的受保护操作。PartyFrame 的父框体就是
        --    UIParent，写这一下会把根框体的这部分状态记成 Cell 的，之后小队成员框体自己的
        --    OnEvent -> UpdateArt -> ToPlayerArt -> UnitFrame_SetUnit -> securecall ->
        --    UnitFrameHealthBar_Update 就整条被判 "execution tainted by 'Cell'"，一比较
        --    secret 的 maxValue / myCurrentHealAbsorb 就炸。277x/303x/357x/423x/438x 全是
        --    这条链，且全都发生在「设置已经是 1、Cell 已经不写这棵树任何东西」之后。
        if ShouldHideBlizzardRaid() and CompactRaidFrameContainer and not keepPingEvents then
            CompactRaidFrameContainer:UnregisterAllEvents()
        end
        if ShouldHideBlizzardRaidManager() and CompactRaidFrameManager then
            CompactRaidFrameManager:UnregisterAllEvents()
            ParkUnderHiddenParent(CompactRaidFrameManager, ShouldHideBlizzardRaidManager)
            if CompactRaidFrameManager_SetSetting then
                CompactRaidFrameManager_SetSetting("IsShown", "0")
            end
        end
        if ShouldHideBlizzardParty() then
            if CompactPartyFrame and not keepPingEvents then
                CompactPartyFrame:UnregisterAllEvents()
            end
            -- PartyFrame itself: alpha only. Do NOT UnregisterAllEvents it -- that
            -- taints the subtree, and Blizzard keeps driving members through
            -- GROUP_ROSTER_UPDATE -> UpdatePartyFrames -> UpdateMember no matter what
            -- the frame's own event registrations are. The Edit Mode setting is
            -- switched to raid style instead (TryEnableRaidStylePartyFrames), so
            -- ShouldShow() returns false and Blizzard takes the Hide() branch.
            if not TraditionalPartyHandedOff() then
                SetFrameAlpha(PartyFrame, PartyAlphaValue())
            else
                -- handed-off：alpha 不写，但成员框体的 OnEvent 必须摘掉，否则
                -- UNIT_CONNECTION / GROUP_ROSTER_UPDATE 仍会跑 UpdateArt 并报错。
                StripTraditionalPartyMemberEvents()
            end
        end
    end)

    ApplyHiddenBlizzard()
    hardDisabled = true
    return true
end

TrySuppressForGroup = function()
    if raidStyleSwitchAttempts < MAX_RAID_STYLE_SWITCH_ATTEMPTS then
        C_Timer.After(0, TryEnableRaidStylePartyFrames)
    end
    if F.IsEditModeOpen() then
        ApplyEditModeOverlaySuppression()
        return
    end
    HardDisableBlizzardFrames()
    ApplyHiddenBlizzard()
end

local function QueueSuppress()
    C_Timer.After(0, TrySuppressForGroup)
end

local function ApplySuppressLuaErrors()
    if not CellDB or not CellDB["general"] then return end
    if CellDB["general"]["suppressLuaErrors"] == false then
        pcall(SetCVar, "scriptErrors", "1")
    else
        pcall(SetCVar, "scriptErrors", "0")
    end
end
F.ApplySuppressLuaErrors = ApplySuppressLuaErrors

local visibilityWatch = CreateFrame("Frame")
local visibilityElapsed = 0
visibilityWatch:SetScript("OnUpdate", function(_, elapsed)
    if not (ShouldHideBlizzardParty() or ShouldHideBlizzardRaid() or ShouldHideBlizzardRaidManager()) then
        return
    end
    if F.IsEditModeOpen() then
        -- Edit Mode actively owns CompactRaidFrameContainer/CompactRaidFrameManager's
        -- scale/visibility while it's open (they share BottomManagedFrameContainer's
        -- layout with the Cooldown Viewers). Re-applying ApplyEditModeOverlaySuppression
        -- here every 0.2s fights that live management and taints the shared managed-frame
        -- system (cell bugs 01-03). EDIT_MODE_LAYOUTS_UPDATED and GROUP_ROSTER_UPDATE
        -- already reapply suppression once on the events that actually matter, so just
        -- leave these frames alone for as long as Edit Mode stays open.
        return
    end
    visibilityElapsed = visibilityElapsed + elapsed
    if visibilityElapsed < 0.2 then return end
    visibilityElapsed = 0
    if InCombatLockdown() then
        if ShouldHideBlizzardParty() then
            ForEachCompactPartyMember(StopCompactOnUpdate)
        end
        if ShouldHideBlizzardRaid() then
            ForEachCompactRaidMember(StopCompactOnUpdate)
        end
        ApplyEditModeOverlaySuppression()
        return
    end
    do
        local cpf = _G.CompactPartyFrame
        local container = _G.CompactRaidFrameContainer
        local manager = _G.CompactRaidFrameManager
        if (ShouldHideBlizzardParty() and cpf and cpf.IsShown and cpf:IsShown())
            or (ShouldHideBlizzardRaid() and container and container.IsShown and container:IsShown())
            or (ShouldHideBlizzardRaidManager() and manager and manager.IsShown and manager:IsShown()) then
            TrySuppressForGroup()
        end
    end
end)

local raidManagerShownHooked = false

local editModeHooked = false

local function HookEditMode()
    if editModeHooked then return end
    -- Deferred: every anchor below fires inside Blizzard's own secure execution
    -- (EnterEditMode / OnEditModeEnter), so writing SetAlpha to a protected frame from
    -- there would taint it.
    local function reapply(forceOpen)
        C_Timer.After(0, function()
            if forceOpen ~= nil then
                Cell.vars.editModeOpen = forceOpen
            else
                Cell.vars.editModeOpen = F.IsEditModeOpen()
            end
            ApplyTraditionalPartyAlpha()
            ApplyEditModeOverlaySuppression()
        end)
    end
    local hooked = false
    local anchor
    local em = _G.EditModeManagerFrame
    -- 1) ShowUIPanel/HideUIPanel，按框体过滤。这两个是暴雪所有面板开合都要走的通用
    --    函数，任何分支都有；而且它们不在 EditModeManagerFrame:ShowSystemSelections
    --    的 secureexecuterange 循环里。绝不能去 hook PartyFrame:OnEditModeEnter ——
    --    那个方法正是被 secureexecuterange 逐个调用的，addon 代码插进那个循环里，
    --    同一轮里后面处理的 Cooldown Viewer 就会被脏掉（cell bugs 01-04 的原样复刻）。
    if em and type(_G.ShowUIPanel) == "function" then
        if pcall(hooksecurefunc, "ShowUIPanel", function(panel)
                if panel == em then reapply(true) end
            end) then
            pcall(hooksecurefunc, "HideUIPanel", function(panel)
                if panel == em then reapply(false) end
            end)
            hooked, anchor = true, "ShowUIPanel/HideUIPanel(EditModeManagerFrame)"
        end
    end
    -- 2) 管理器自己的方法，有就用（12.x 上 IsEditModeActive 是 nil，但 EnterEditMode 在）。
    if em and type(em.EnterEditMode) == "function" then
        if pcall(hooksecurefunc, em, "EnterEditMode", function() reapply(true) end) then
            pcall(hooksecurefunc, em, "ExitEditMode", function() reapply(false) end)
            hooked, anchor = true, "EditModeManagerFrame.EnterEditMode"
        end
    end
    -- 3) Event bus, as a last resort.
    if not hooked and _G.EventRegistry and EventRegistry.RegisterCallback then
        if pcall(EventRegistry.RegisterCallback, EventRegistry, "EditMode.Enter",
                function() reapply(true) end) then
            pcall(EventRegistry.RegisterCallback, EventRegistry, "EditMode.Exit",
                function() reapply(false) end)
            hooked, anchor = true, "EventRegistry EditMode.Enter/Exit"
        end
    end
    editModeHooked = hooked
    F.editModeAnchor = anchor
    F.Debug("|cff888888[EditMode hook]|r installed=" .. tostring(hooked) ..
        " anchor=" .. tostring(anchor))
end

local function HookRaidManagerShown()
    if raidManagerShownHooked then return end
    if type(_G.CompactRaidFrameManager_UpdateShown) ~= "function" then return end
    raidManagerShownHooked = true
    hooksecurefunc("CompactRaidFrameManager_UpdateShown", function()
        C_Timer.After(0, ApplyEditModeOverlaySuppression)
    end)
end

local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:RegisterEvent("PLAYER_ENTERING_WORLD")
boot:RegisterEvent("PLAYER_REGEN_ENABLED")
boot:RegisterEvent("PLAYER_TARGET_CHANGED")
boot:RegisterEvent("GROUP_ROSTER_UPDATE")
boot:RegisterEvent("EDIT_MODE_LAYOUTS_UPDATED")
boot:RegisterEvent("ADDON_LOADED")
boot:SetScript("OnEvent", function(_, event, addonName)
    if event == "ADDON_LOADED" then
        if addonName == "Blizzard_EditMode"
            or addonName == "Blizzard_UnitFrame"
            or addonName == "Blizzard_CompactRaidFrames"
            or addonName == "Blizzard_RaidFrame"
            or addonName == "Blizzard_Game" then
            C_Timer.After(0, function()
                HookEditMode()
                HookRaidManagerShown()
                TrySuppressForGroup()
            end)
        end
        return
    end

    if event == "PLAYER_TARGET_CHANGED" then
        C_Timer.After(0, HideGoldHighlights)
        return
    end

    if event == "EDIT_MODE_LAYOUTS_UPDATED" then
        C_Timer.After(0, function()
            -- 这里绝对不能用探测结果把 Cell.vars.editModeOpen 覆盖成 false：12.x 上
            -- 进编辑模式时 IsEditModeActive 不存在、IsShown() 也可能读到 false，
            -- 一次误判就把刚恢复的 alpha 又写回 0（之前"恢复那一步自己写成 0"就是
            -- 这么来的）。进入/退出只由 HookEditMode 的锚点负责，这里只采信正向。
            if F.IsEditModeOpen() then
                Cell.vars.editModeOpen = true
            end
            ApplyEditModeOverlaySuppression()
            if not F.IsEditModeOpen() then
                TrySuppressForGroup()
            end
        end)
        return
    end

    if event == "GROUP_ROSTER_UPDATE" then
        if ShouldHideBlizzardParty() or ShouldHideBlizzardRaid() or ShouldHideBlizzardRaidManager() then
            C_Timer.After(0, TrySuppressForGroup)
            -- 25: Blizzard 会在 GROUP_ROSTER_UPDATE 之后才 Setup 新成员框体并重新
            -- 注册事件，补两次延迟 sweep，把重新注册的事件尽快再摘掉，只留最窄的窗口。
            if ShouldHideBlizzardParty() then
                C_Timer.After(0.5, TrySuppressForGroup)
                C_Timer.After(1.5, TrySuppressForGroup)
            end
        end
        return
    end

    C_Timer.After(0, function()
        HookEditMode()
        HookRaidManagerShown()
        ApplySuppressLuaErrors()
        TrySuppressForGroup()
    end)
end)

function F.HideBlizzardParty()
    hardDisabled = false
    QueueSuppress()
    C_Timer.After(0.5, TrySuppressForGroup)
end

function F.HideBlizzardRaid()
    hardDisabled = false
    QueueSuppress()
    C_Timer.After(0.5, TrySuppressForGroup)
end

function F.HideBlizzardRaidManager()
    hardDisabled = false
    QueueSuppress()
    C_Timer.After(0.5, TrySuppressForGroup)
end
