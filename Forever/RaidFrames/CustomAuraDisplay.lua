local _, Cell = ...
local F = Cell.funcs
local I = Cell.iFuncs

local INIT_VERSION = 35
local BUILD = select(4, GetBuildInfo())
-- Forever reports a low build number but has the AuraContainer API (verified in-game), same engine display as Retail 12.1.
local SUPPORTED = (Cell.isRetail and BUILD >= 120100) or Cell.isForever == true

local SUPPORTED_TYPES = {
    icon = true, icons = true, color = true, border = true,
    text = true, bar = true, bars = true, rect = true,
    texture = true, overlay = true, block = true, blocks = true,
    glow = true,
}

-- 试验开关：把容器挂到 indicatorFrame 而不是 UIParent（引擎排查期的遗留开关，保持 false）。
local TEST_PARENT_MODE = false

local HARD_EXCLUDE_SPELLS = {
    [225788] = true,
    [186404] = true,
}

local stateByButton = setmetatable({}, { __mode = "k" })
local cachedConfigs
local CLEU_Rebuild -- 前向声明：配置变动时重建「要追哪些法术」（实现在 SimpleMatch 之前）
local featureReady
local buildQueue = {}
local buildQueued = setmetatable({}, { __mode = "k" })
local buildTicker

local function EnsureAuraContainerLoaded()
    if C_AddOns and C_AddOns.LoadAddOn then
        pcall(C_AddOns.LoadAddOn, "Blizzard_AuraContainer")
    end
end

local function ProbeSupported()
    if featureReady ~= nil then return featureReady end
    if not SUPPORTED then
        featureReady = false
        return false
    end
    EnsureAuraContainerLoaded()
    local ok, container = pcall(CreateFrame, "AuraContainer", nil, UIParent, "CustomAuraContainerTemplate")
    if not ok or not container then
        featureReady = false
        return false
    end
    pcall(function()
        container:Hide()
        container:SetParent(UIParent)
        container:SetAlpha(0)
    end)
    featureReady = type(container.AddAuraGroup) == "function"
        and type(container.SetUnit) == "function"
        and type(container.SetEnabled) == "function"
    return featureReady
end

local function IsOverlayType(cfgType)
    return cfgType == "color" or cfgType == "border" or cfgType == "overlay" or cfgType == "glow"
end

local function IsSingleSlot(cfgType)
    return cfgType ~= "icons" and cfgType ~= "bars" and cfgType ~= "blocks"
end

local function GetElementSize(cfg)
    if IsOverlayType(cfg.type) then
        return 1, 1
    end
    if cfg.type == "text" then
        local s = (type(cfg.font) == "table" and cfg.font[2]) or 12
        return s, s
    end
    local w = (cfg.size and cfg.size[1]) or 13
    local h = (cfg.size and cfg.size[2]) or w
    return w, h
end

local function AuraEntrySpellId(k, v)
    if type(v) == "table" then
        local n = tonumber(v[1])
        if n and n > 0 then return n end
        return
    end
    local n = tonumber(v)
    if n and n > 0 then return n end
    n = tonumber(k)
    if n and n > 0 then return n end
end

local function IsSupportedCustomCfg(t)
    if not (t and t.enabled) then return false end
    if t.auraType ~= "buff" and t.auraType ~= "debuff" then return false end
    if t.name == "Healers" then return false end
    if not SUPPORTED_TYPES[t.type] then return false end
    if type(t.indicatorName) ~= "string" or not t.indicatorName:find("^indicator") then return false end
    if type(t.auras) ~= "table" then return false end
    local hasSpell = false
    for k, v in pairs(t.auras) do
        if AuraEntrySpellId(k, v) then
            hasSpell = true
            break
        end
    end
    -- 「按玩家施放的减益」模式根本不看法术列表，空列表也要放行，否则勾了开关反而整个
    -- 指示器消失（配置被当成不支持直接丢掉）。
    if not hasSpell and t["playerCastDebuff"] == true and t.auraType == "debuff" then
        return true
    end
    return hasSpell
end

local function RefreshCachedConfigs()
    local list = {}
    local layout = Cell.vars.currentLayoutTable
    if layout and layout.indicators then
        for _, t in ipairs(layout.indicators) do
            if IsSupportedCustomCfg(t) then
                list[#list + 1] = t
            end
        end
    end
    cachedConfigs = list
    if CLEU_Rebuild then CLEU_Rebuild() end
    return list
end

local function BuildSpellMap(auras)
    local map = {}
    if type(auras) ~= "table" then return map end
    for k, v in pairs(auras) do
        local n = AuraEntrySpellId(k, v)
        if n then
            map[n] = true
            -- Forever: also match the other known ranks of this spell (each rank has its own ID)
            if F.GetSameNameSpellIDs then
                for _, id in ipairs(F.GetSameNameSpellIDs(n)) do map[id] = true end
            end
        end
    end
    local alts = Cell.AuraBlacklist and Cell.AuraBlacklist.AlternateSpellIDs
    if type(alts) == "table" then
        for altId, primaryId in pairs(alts) do
            if map[primaryId] then
                map[altId] = true
            elseif map[altId] then
                map[primaryId] = true
            end
        end
    end
    return map
end

local function SpellMapCount(map)
    local n = 0
    for _ in pairs(map) do n = n + 1 end
    return n
end

local function BuildExcludeSpellMap()
    local map = {}
    for id in pairs(HARD_EXCLUDE_SPELLS) do
        map[id] = true
    end

    local function addId(id)
        id = tonumber(id)
        if id and id > 0 then
            map[id] = true
        end
    end

    local function addAuraBlacklistTable(tbl)
        if type(tbl) ~= "table" then return end
        for spellId, entry in pairs(tbl) do
            if type(spellId) == "number" then
                if entry == true then
                    addId(spellId)
                elseif type(entry) == "table" and (entry.combat or entry.ooc) then
                    addId(spellId)
                end
            elseif type(entry) == "number" then
                addId(entry)
            end
        end
    end

    if CellDB and CellDB["auraBlacklist"] then
        addAuraBlacklistTable(CellDB["auraBlacklist"]["buffs"])
        addAuraBlacklistTable(CellDB["auraBlacklist"]["HELPFUL"])
    end

    local alts = Cell.AuraBlacklist and Cell.AuraBlacklist.AlternateSpellIDs
    if type(alts) == "table" then
        for altId, primaryId in pairs(alts) do
            if map[primaryId] then
                addId(altId)
            elseif map[altId] then
                addId(primaryId)
            end
        end
    end

    return map
end

local function BuildFilter(castBy, auraType)
    local base = (auraType == "debuff") and "HARMFUL" or "HELPFUL"
    -- 存档里没有 castBy 字段（老版本写的条目）就等于「任何人」——这也是 SimpleAuraHit
    -- 的既有语义（只有明确写了 me/others 才过滤）。以前这里把 nil 当成「我」，过滤器变成
    -- HARMFUL|PLAYER，引擎容器永远匹配不到别人给的减益（例如牧师给的虚弱灵魂），
    -- 表现就是容器建好、group 也在、但一条都匹配不到、不画像素。
    if castBy == nil or castBy == "anyone" or castBy == "others" then
        return base
    end
    return base .. "|PLAYER"
end

local function ResolveUnit(unitButton)
    local unit = F.BD(unitButton).states and (F.BD(unitButton).states.displayedUnit or F.BD(unitButton).states.unit)
    if type(unit) == "string" and unit ~= "" then
        return unit
    end
    local attr = unitButton.GetAttribute and unitButton:GetAttribute("unit")
    if type(attr) == "string" and attr ~= "" then
        return attr
    end
end

local function StyleFont(fs, fontCfg, defaultSize)
    local font, size, outline, shadow
    if type(fontCfg) == "table" then
        font, size, outline, shadow = fontCfg[1], fontCfg[2], fontCfg[3], fontCfg[4]
    end
    size = size or defaultSize or 11
    local flags = "OUTLINE"
    if outline == "None" or outline == "" then
        flags = ""
    elseif outline == "Monochrome Outline" then
        flags = "OUTLINE,MONOCHROME"
    elseif outline == "Monochrome" then
        flags = "MONOCHROME"
    end
    local path = GameFontNormal:GetFont()
    if font and F.GetFont then
        local ok, resolved = pcall(F.GetFont, font)
        if ok and type(resolved) == "string" and resolved ~= "" then
            path = resolved
        end
    end
    if not pcall(fs.SetFont, fs, path, size, flags) then
        pcall(fs.SetFontObject, fs, GameFontNormalSmall)
    end
    if shadow then
        fs:SetShadowOffset(1, -1)
        fs:SetShadowColor(0, 0, 0, 1)
    else
        fs:SetShadowOffset(0, 0)
    end
    fs:SetTextColor(1, 1, 1, 1)
end

local function GetCellDurationFormatter()
    return F.GetAuraDurationFormatter and F.GetAuraDurationFormatter() or nil
end

local function ShouldShowDuration(cfg)
    local v = cfg and cfg.showDuration
    if v == false or v == nil or v == 0 then
        return false
    end
    return true
end

local function UnpackColor(c, fallback)
    fallback = fallback or { 0, 1, 0, 1 }
    if type(c) ~= "table" then
        return fallback[1], fallback[2], fallback[3], fallback[4] or 1
    end
    return c[1] or fallback[1], c[2] or fallback[2], c[3] or fallback[3], c[4] or fallback[4] or 1
end

local function GetCfgColor(cfg, fallback)
    local colors = cfg and cfg.colors
    if type(colors) ~= "table" then
        return UnpackColor(nil, fallback)
    end
    if type(colors[1]) == "table" then
        return UnpackColor(colors[1], fallback)
    end
    if type(colors[1]) == "string" and type(colors[2]) == "table" then
        return UnpackColor(colors[2], fallback)
    end
    return UnpackColor(nil, fallback)
end

local function GetSpellTexture(spellId)
    if C_Spell and C_Spell.GetSpellTexture then
        local tex = C_Spell.GetSpellTexture(spellId)
        if tex then return tex end
    end
    local _, icon = F.GetSpellInfo(spellId)
    return icon
end

local function AddTextureColorKey(map, key, color)
    if key == nil or key == "" then return end
    map[key] = color
    if type(key) ~= "string" then
        map[tostring(key)] = color
    end
end

local function BuildTextureColorMap(auras)
    local map, first = {}, nil
    if type(auras) ~= "table" then return map, first end
    for k, v in pairs(auras) do
        local id, color
        if type(v) == "table" then
            id = tonumber(v[1])
            if type(v[2]) == "table" then color = v[2] end
        else
            id = AuraEntrySpellId(k, v)
        end
        if id and color then
            first = first or color
            AddTextureColorKey(map, GetSpellTexture(id), color)
            local _, icon = F.GetSpellInfo(id)
            AddTextureColorKey(map, icon, color)
            if C_Spell and C_Spell.GetSpellInfo then
                local info = C_Spell.GetSpellInfo(id)
                if type(info) == "table" then
                    AddTextureColorKey(map, info.iconID, color)
                    AddTextureColorKey(map, info.originalIconID, color)
                end
            end
        end
    end
    return map, first
end

local function ResolveIconTexture(button, fallback)
    if button and button.GetIcon then
        local ok, tex = pcall(button.GetIcon, button)
        if ok and tex then return tex end
    end
    return fallback
end

-- Re-init can run again on an already-hooked (pooled/reused) icon or button -- hooksecurefunc has
-- no "unhook", so a naive re-call would stack a new hook on top of the old one every time, each
-- carrying its own stale texMap/apply closure, all firing on every future update. Hook exactly
-- once per object and just repoint its state to the latest texMap/apply on every call instead.
local function HookIconColor(icon, texMap, firstColor, apply, button)
    if not apply then return end

    if icon then
        icon._cellColorState = icon._cellColorState or {}
        local state = icon._cellColorState
        state.texMap, state.firstColor, state.apply = texMap, firstColor, apply
        if not icon._cellColorHooked then
            icon._cellColorHooked = true
            local function onTex(_, tex)
                local s = icon._cellColorState
                if not s then return end
                s.apply((s.texMap and tex and s.texMap[tex]) or (s.texMap and tex and s.texMap[tostring(tex)]) or s.firstColor)
            end
            hooksecurefunc(icon, "SetTexture", onTex)
            if icon.SetAtlas then
                hooksecurefunc(icon, "SetAtlas", onTex)
            end
        end
    end

    -- Belt and braces: some AuraButton templates update their icon by calling SetIcon(button, ...)
    -- again per aura rather than mutating the texture object we handed it, which the hooks above
    -- would never see. Catch that case too by hooking the button's own SetIcon directly.
    if button and button.SetIcon then
        button._cellColorState2 = button._cellColorState2 or {}
        local state2 = button._cellColorState2
        state2.texMap, state2.firstColor, state2.apply = texMap, firstColor, apply
        if not button._cellColorHooked then
            button._cellColorHooked = true
            hooksecurefunc(button, "SetIcon", function(_, iconValue)
                local s = button._cellColorState2
                if not s then return end
                local tex = iconValue
                if type(tex) == "table" and tex.GetTexture then
                    tex = tex:GetTexture()
                end
                s.apply((s.texMap and tex and s.texMap[tex]) or (s.texMap and tex and s.texMap[tostring(tex)]) or s.firstColor)
            end)
        end
    end
end

local function AttachHiddenIcon(button)
    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetAllPoints(button)
    icon:SetAlpha(0)
    pcall(button.SetIcon, button, icon)
    return icon
end

local function ResolveBarOrientation(orientation)
    if orientation == "horizontal" or orientation == nil then
        return "left-to-right"
    end
    if orientation == "vertical" then
        return "top-to-bottom"
    end
    return orientation
end

local function DurationBarOpts(remaining)
    local barOpts = {}
    local dirEnum = Enum and Enum.StatusBarTimerDirection
    if dirEnum then
        if remaining ~= false and dirEnum.RemainingTime then
            barOpts.direction = dirEnum.RemainingTime
        elseif dirEnum.ElapsedTime then
            barOpts.direction = dirEnum.ElapsedTime
        end
    end
    if Enum and Enum.StatusBarInterpolation and Enum.StatusBarInterpolation.Immediate then
        barOpts.interpolation = Enum.StatusBarInterpolation.Immediate
    end
    return barOpts
end

local function AttachDurationBar(button, orientation, r, g, b, a, bgr, bgg, bgb, bga)
    orientation = ResolveBarOrientation(orientation)
    local bar = CreateFrame("StatusBar", nil, button)
    bar:SetAllPoints(button)
    bar:EnableMouse(false)
    if orientation == "vertical" or orientation == "top-to-bottom" or orientation == "bottom-to-top" then
        bar:SetOrientation("VERTICAL")
        -- SetOrientation alone only changes which edge grows -- without this, the fill texture
        -- stays oriented for a horizontal bar and a vertical one renders wrong/invisible.
        if bar.SetRotatesTexture then
            bar:SetRotatesTexture(true)
        end
    else
        bar:SetOrientation("HORIZONTAL")
        if bar.SetRotatesTexture then
            bar:SetRotatesTexture(false)
        end
    end
    -- matches the legacy preview bar's convention (Indicators/Base.lua, bar:SetOrientation) --
    -- this used to be the inverted condition, which made every direction (and the settings-panel
    -- preview, which uses that legacy bar) run backwards from what was selected.
    bar:SetReverseFill(orientation == "right-to-left" or orientation == "bottom-to-top")
    bar:SetStatusBarTexture(Cell.vars.whiteTexture or Cell.vars.texture)
    local bg = bar:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(bar)
    bg:SetColorTexture(bgr or 0.07, bgg or 0.07, bgb or 0.07, bga or 0.9)
    bar:SetStatusBarColor(r or 0, g or 1, b or 0, a or 1)
    pcall(button.SetDurationBar, button, bar, DurationBarOpts(true))
    return bar
end

local function AttachStackAndDuration(button, cfg, host, animFrame, skipDurationBind)
    host = host or button
    local textHost = CreateFrame("Frame", nil, host)
    textHost:SetAllPoints(host)
    textHost:EnableMouse(false)
    local baseLevel = (animFrame and animFrame.GetFrameLevel and animFrame:GetFrameLevel())
        or (button.GetFrameLevel and button:GetFrameLevel())
        or 1
    textHost:SetFrameLevel(baseLevel + 10)

    if cfg.showStack ~= false then
        local stack = textHost:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
        local fontCfg = cfg.font and cfg.font[1]
        local point = (type(fontCfg) == "table" and fontCfg[5]) or "TOPRIGHT"
        local ox = (type(fontCfg) == "table" and fontCfg[6]) or 2
        local oy = (type(fontCfg) == "table" and fontCfg[7]) or 1
        stack:ClearAllPoints()
        stack:SetPoint(point, textHost, point, ox, oy)
        stack:SetJustifyH("RIGHT")
        StyleFont(stack, fontCfg, 11)
        if type(fontCfg) == "table" and type(fontCfg[8]) == "table" then
            stack:SetTextColor(fontCfg[8][1] or 1, fontCfg[8][2] or 1, fontCfg[8][3] or 1, fontCfg[8][4] or 1)
        else
            stack:SetTextColor(1, 1, 1, 1)
        end
        button._cellStackFS = stack
        pcall(button.SetApplicationCount, button, stack, {})
    else
        local stack = textHost:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
        stack:Hide()
        button._cellStackFS = stack
        pcall(button.SetApplicationCount, button, stack, {})
    end

    local showDuration = ShouldShowDuration(cfg)
    if not showDuration and cfg.duration and cfg.duration[1] then
        showDuration = true
    end
    if showDuration then
        local duration = textHost:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
        local fontCfg = (cfg.font and cfg.font[2]) or cfg.font
        local point = (type(fontCfg) == "table" and fontCfg[5]) or "BOTTOMRIGHT"
        local ox = (type(fontCfg) == "table" and fontCfg[6]) or 2
        local oy = (type(fontCfg) == "table" and fontCfg[7]) or -1
        duration:ClearAllPoints()
        duration:SetPoint(point, textHost, point, ox, oy)
        duration:SetJustifyH("RIGHT")
        StyleFont(duration, fontCfg, 11)
        if type(fontCfg) == "table" and type(fontCfg[8]) == "table" then
            duration:SetTextColor(fontCfg[8][1] or 1, fontCfg[8][2] or 1, fontCfg[8][3] or 1, fontCfg[8][4] or 1)
        else
            duration:SetTextColor(1, 1, 1, 1)
        end
        button._cellDurationFS = duration
        if not skipDurationBind then
            F.BindAuraDurationText(button, duration, GetCellDurationFormatter(), cfg.auras)
        end
    end
    return textHost
end


local function ResolveAnimationStyle(cfg)
    if type(cfg) == "table" and type(cfg.animationStyle) == "string" then
        local s = cfg.animationStyle
        if s == "none" or s == "vertical" or s == "clock" then
            return s
        end
    end
    if type(cfg) == "table" and cfg.showAnimation == false then
        return "none"
    end
    if type(cfg) == "table" and cfg.type == "rect" then
        return "none"
    end
    return "clock"
end

local function AttachInvisibleCooldown(button)
    local cooldown = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
    cooldown:SetAllPoints(button)
    cooldown:EnableMouse(false)
    cooldown:SetHideCountdownNumbers(true)
    cooldown:SetDrawEdge(false)
    cooldown:SetDrawBling(false)
    cooldown:SetSwipeColor(0, 0, 0, 0)
    pcall(button.SetDurationCooldown, button, cooldown)
    return cooldown
end

local function AttachDurationAnimation(button, cfg)
    local style = ResolveAnimationStyle(cfg)
    if style == "none" then
        return AttachInvisibleCooldown(button)
    elseif style == "vertical" and type(button.SetDurationBar) == "function" then
        local bar = CreateFrame("StatusBar", nil, button)
        bar:SetAllPoints(button)
        bar:EnableMouse(false)
        bar:SetOrientation("VERTICAL")
        bar:SetReverseFill(true)
        bar:SetStatusBarTexture(Cell.vars.whiteTexture)
        local barTex = bar:GetStatusBarTexture()
        if barTex then
            barTex:SetVertexColor(0, 0, 0, 0.77)
        end
        pcall(button.SetDurationBar, button, bar, DurationBarOpts(false))
        return bar
    end

    local cooldown = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
    cooldown:SetAllPoints(button)
    cooldown:EnableMouse(false)
    cooldown:SetHideCountdownNumbers(true)
    cooldown:SetDrawEdge(false)
    cooldown:SetDrawBling(false)
    cooldown:SetReverse(true)
    if Cell.vars and Cell.vars.whiteTexture then
        cooldown:SetSwipeTexture(Cell.vars.whiteTexture)
        cooldown:SetSwipeColor(0, 0, 0, 0.77)
    end
    pcall(button.SetDurationCooldown, button, cooldown)
    return cooldown
end

local function AnchorColorOverlay(tex, unitButton, cfg)
    local anchor = (cfg and cfg.anchor) or "healthbar-current"
    local w = F.BD(unitButton).widgets
    tex:ClearAllPoints()
    if anchor == "healthbar-current" and w and w.healthBar then
        tex:SetAllPoints(w.healthBar:GetStatusBarTexture())
    elseif anchor == "healthbar-loss" and w and w.healthBarLoss then
        tex:SetAllPoints(w.healthBarLoss)
    elseif anchor == "healthbar-entire" and w and w.healthBar then
        tex:SetAllPoints(w.healthBar)
    else
        local inset = CELL_BORDER_SIZE or 1
        tex:SetPoint("TOPLEFT", unitButton, "TOPLEFT", inset, -inset)
        tex:SetPoint("BOTTOMRIGHT", unitButton, "BOTTOMRIGHT", -inset, inset)
    end
end

local function ApplyColorOverlay(solidTex, gradientTex, cfg, unitButton)
    local colors = cfg and cfg.colors
    if type(colors) ~= "table" then
        solidTex:SetVertexColor(1, 0, 0.4, 1)
        solidTex:Show()
        gradientTex:Hide()
        return
    end

    local kind = colors[1]
    if kind == "gradient-vertical" or kind == "gradient-horizontal" then
        local c1, c2 = colors[2], colors[3]
        if type(c1) == "table" and type(c2) == "table" then
            local dir = (kind == "gradient-vertical") and "VERTICAL" or "HORIZONTAL"
            gradientTex:SetGradient(dir,
                CreateColor(c1[1] or 1, c1[2] or 0, c1[3] or 0, c1[4] or 1),
                CreateColor(c2[1] or 0, c2[2] or 0, c2[3] or 0, c2[4] or 1))
        end
        gradientTex:Show()
        solidTex:Hide()
        return
    end

    local r, g, b, a = 1, 0, 0.4, 1
    if kind == "class-color" then
        r, g, b = F.GetClassColor(F.BD(unitButton).states and F.BD(unitButton).states.class)
        r, g, b, a = r or 1, g or 1, b or 1, 1
    elseif kind == "change-over-time" and type(colors[4]) == "table" then
        r, g, b, a = colors[4][1], colors[4][2], colors[4][3], colors[4][4] or 1
    elseif type(colors[2]) == "table" then
        r, g, b, a = colors[2][1], colors[2][2], colors[2][3], colors[2][4] or 1
    end
    solidTex:SetVertexColor(r, g, b, a)
    solidTex:Show()
    gradientTex:Hide()
end

local function MakeInitColorButton(cfg, unitButton)
    return function(button)
        pcall(button.SetSize, button, 0.001, 0.001)
        F.SetupEngineAuraButtonMouse(button, true)

        local dummy = button:CreateTexture(nil, "ARTWORK")
        dummy:SetAllPoints(button)
        dummy:SetColorTexture(0, 0, 0, 0)
        pcall(button.SetIcon, button, dummy)

        local solidTex = button:CreateTexture(nil, "ARTWORK", nil, 3)
        solidTex:SetTexture(Cell.vars.texture or Cell.vars.whiteTexture)
        AnchorColorOverlay(solidTex, unitButton, cfg)

        local gradientTex = button:CreateTexture(nil, "ARTWORK", nil, 3)
        gradientTex:SetTexture(Cell.vars.whiteTexture)
        AnchorColorOverlay(gradientTex, unitButton, cfg)

        ApplyColorOverlay(solidTex, gradientTex, cfg, unitButton)

        local health = F.BD(unitButton).widgets and F.BD(unitButton).widgets.healthBar
        local base = (health and health.GetFrameLevel and health:GetFrameLevel())
            or (unitButton.GetFrameLevel and unitButton:GetFrameLevel())
            or 1
        pcall(button.SetFrameLevel, button, base + (cfg.frameLevel or 1))
    end
end

local function GetBorderColor(cfg)
    local auras = cfg and cfg.auras
    if type(auras) == "table" then
        -- pairs, not ipairs: the "track any spell" entry lives at key 0
        for _, v in pairs(auras) do
            if type(v) == "table" and type(v[2]) == "table" then
                local c = v[2]
                return c[1] or 1, c[2] or 0, c[3] or 0, c[4] or 1
            end
        end
    end
    return 1, 0, 0, 1
end

local function MakeInitBorderButton(cfg, unitButton)
    return function(button)
        pcall(button.SetSize, button, 0.001, 0.001)
        F.SetupEngineAuraButtonMouse(button, true)

        local icon = AttachHiddenIcon(button)

        local inset = CELL_BORDER_SIZE or 1
        local thickness = cfg.thickness or 2
        local texMap, firstColor = BuildTextureColorMap(cfg.auras)
        local r, g, b, a = GetBorderColor(cfg)

        -- Anchored to the health bar, not the whole unit frame, so it doesn't wrap
        -- the power bar too (same reasoning as the Dispels border/overlay fix) -- unless the
        -- user opted into wrapping the whole frame via the "Wrap whole frame" checkbox.
        -- cfg.wrapWholeFrame is stamped into MakeParkKey, so toggling it forces a full
        -- container rebuild and this closure re-runs for every currently-shown button too.
        local anchorFrame = (not cfg.wrapWholeFrame and F.BD(unitButton).widgets and F.BD(unitButton).widgets.healthBar) or unitButton

        local tex = button:CreateTexture(nil, "ARTWORK", nil, 3)
        tex:SetTexture(Cell.vars.whiteTexture)
        tex:SetVertexColor(r, g, b, a)
        tex:ClearAllPoints()
        tex:SetPoint("TOPLEFT", anchorFrame, "TOPLEFT", inset, -inset)
        tex:SetPoint("BOTTOMRIGHT", anchorFrame, "BOTTOMRIGHT", -inset, inset)

        -- recolor to match whichever aura is actually showing, like bar/block do
        HookIconColor(ResolveIconTexture(button, icon), texMap, firstColor or { r, g, b, a }, function(color)
            if not color then return end
            tex:SetVertexColor(UnpackColor(color, { r, g, b, a }))
        end, button)

        local mask = button:CreateMaskTexture()
        mask:SetTexture(Cell.vars.emptyTexture, "CLAMPTOWHITE", "CLAMPTOWHITE")
        mask:ClearAllPoints()
        mask:SetPoint("TOPLEFT", tex, "TOPLEFT", thickness, -thickness)
        mask:SetPoint("BOTTOMRIGHT", tex, "BOTTOMRIGHT", -thickness, thickness)
        tex:AddMaskTexture(mask)

        local tex2 = button:CreateTexture(nil, "ARTWORK", nil, 2)
        tex2:SetColorTexture(0, 0, 0, 1)
        tex2:ClearAllPoints()
        tex2:SetPoint("TOPLEFT", anchorFrame, "TOPLEFT", inset, -inset)
        tex2:SetPoint("BOTTOMRIGHT", anchorFrame, "BOTTOMRIGHT", -inset, inset)

        local mask2 = button:CreateMaskTexture()
        mask2:SetTexture(Cell.vars.emptyTexture, "CLAMPTOWHITE", "CLAMPTOWHITE")
        mask2:ClearAllPoints()
        mask2:SetPoint("TOPLEFT", tex2, "TOPLEFT", thickness + inset, -(thickness + inset))
        mask2:SetPoint("BOTTOMRIGHT", tex2, "BOTTOMRIGHT", -(thickness + inset), thickness + inset)
        tex2:AddMaskTexture(mask2)

        -- "Fade out over time" (uniform alpha fade) was tried twice and never worked reliably --
        -- see the UpdateIndicators callback below for why cfg.fadeOut is ignored here.
        --
        -- Duration Bar: a colored bar that sweeps across the border, using the plain
        -- SetDurationBar fill (confirmed working -- no color/alpha curve needed at all, just a
        -- constant SetStatusBarColor).
        if cfg.durationBar then
            local durationBar = CreateFrame("StatusBar", nil, button)
            durationBar:SetAllPoints(tex)
            durationBar:EnableMouse(false)
            durationBar:SetStatusBarTexture(Cell.vars.whiteTexture)
            durationBar:SetReverseFill(cfg.durationBarReverse == true)
            local c = cfg.color or { 1, 1, 1, 1 }
            durationBar:SetStatusBarColor(c[1] or 1, c[2] or 1, c[3] or 1, c[4] or 1)
            local barTex = durationBar:GetStatusBarTexture()
            if barTex then
                barTex:AddMaskTexture(mask)
            end
            pcall(button.SetDurationBar, button, durationBar, DurationBarOpts(true))
        end

        local host = F.BD(unitButton).widgets and F.BD(unitButton).widgets.highLevelFrame or unitButton
        local base = (host.GetFrameLevel and host:GetFrameLevel())
            or (unitButton.GetFrameLevel and unitButton:GetFrameLevel())
            or 1
        pcall(button.SetFrameLevel, button, base + (cfg.frameLevel or 10))
    end
end

local function MakeInitTextButton(cfg)
    return function(button)
        local size = (type(cfg.font) == "table" and cfg.font[2]) or 12
        pcall(button.SetSize, button, size, size)
        F.SetupEngineAuraButtonMouse(button, cfg.showTooltip ~= true, cfg)
        AttachHiddenIcon(button)

        local text = button:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
        text:SetPoint("CENTER", 1, 0)
        StyleFont(text, cfg.font, size)
        local r, g, b, a = GetCfgColor(cfg, { 0, 1, 0, 1 })
        text:SetTextColor(r, g, b, a)

        local showDuration = cfg.duration and cfg.duration[1]
        local showStack = not (cfg.stack and cfg.stack[1] == false)
        if showDuration then
            F.BindAuraDurationText(button, text, GetCellDurationFormatter(), cfg.auras)
            local stack = button:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
            stack:SetPoint("TOPRIGHT", 2, 1)
            StyleFont(stack, cfg.font, size)
            stack:SetTextColor(r, g, b, a)
            pcall(button.SetApplicationCount, button, stack, {})
            stack:SetShown(showStack)
        elseif showStack then
            pcall(button.SetApplicationCount, button, text, {})
        end
    end
end

local function MakeInitRectButton(cfg)
    return function(button)
        local sizeW = (cfg.size and cfg.size[1]) or 11
        local sizeH = (cfg.size and cfg.size[2]) or 4
        pcall(button.SetSize, button, sizeW, sizeH)
        F.SetupEngineAuraButtonMouse(button, cfg.showTooltip ~= true, cfg)
        AttachHiddenIcon(button)

        local r, g, b, a = GetCfgColor(cfg, { 0, 1, 0, 1 })
        local fill = button:CreateTexture(nil, "ARTWORK")
        fill:SetAllPoints(button)
        fill:SetColorTexture(r, g, b, a)

        local br, bg, bb, ba = 0, 0, 0, 1
        if type(cfg.colors) == "table" and type(cfg.colors[4]) == "table" then
            br, bg, bb, ba = UnpackColor(cfg.colors[4], { 0, 0, 0, 1 })
        end
        local border = button:CreateTexture(nil, "OVERLAY")
        border:SetAllPoints(button)
        border:SetColorTexture(br, bg, bb, ba)
        local mask = button:CreateMaskTexture()
        mask:SetTexture(Cell.vars.emptyTexture or "Interface\\Buttons\\WHITE8X8", "CLAMPTOWHITE", "CLAMPTOWHITE")
        mask:SetPoint("TOPLEFT", border, "TOPLEFT", 1, -1)
        mask:SetPoint("BOTTOMRIGHT", border, "BOTTOMRIGHT", -1, 1)
        border:AddMaskTexture(mask)

        local animFrame = AttachDurationAnimation(button, cfg)
        AttachStackAndDuration(button, cfg, button, animFrame)
    end
end

local function MakeInitBarButton(cfg)
    return function(button)
        local sizeW = (cfg.size and cfg.size[1]) or 18
        local sizeH = (cfg.size and cfg.size[2]) or 4
        pcall(button.SetSize, button, sizeW, sizeH)
        F.SetupEngineAuraButtonMouse(button, cfg.showTooltip ~= true, cfg)
        local icon = AttachHiddenIcon(button)

        local bgr, bgg, bgb, bga = 0.07, 0.07, 0.07, 0.9
        if type(cfg.colors) == "table" and type(cfg.colors[5]) == "table" then
            bgr, bgg, bgb, bga = UnpackColor(cfg.colors[5], { 0.07, 0.07, 0.07, 0.9 })
        end
        local bg = button:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints(button)
        bg:SetColorTexture(bgr, bgg, bgb, bga)

        local r, g, b, a = GetCfgColor(cfg, { 0, 1, 0, 1 })
        local texMap, firstColor = BuildTextureColorMap(cfg.auras)
        if firstColor then
            r, g, b, a = UnpackColor(firstColor, { r, g, b, a })
        end
        local fillOrientation = (cfg.type == "bar" or cfg.type == "bars") and (cfg.orientation or "horizontal") or "horizontal"
        local bar = AttachDurationBar(button, fillOrientation, r, g, b, a, bgr, bgg, bgb, bga)
        HookIconColor(ResolveIconTexture(button, icon), texMap, firstColor or { r, g, b, a }, function(color)
            if not (bar and color) then return end
            local cr, cg, cb, ca = UnpackColor(color, { r, g, b, a })
            bar:SetStatusBarColor(cr, cg, cb, ca)
        end, button)

        AttachStackAndDuration(button, cfg, button, bar)
    end
end

local function MakeInitBlockButton(cfg)
    return function(button)
        local sizeW = (cfg.size and cfg.size[1]) or 10
        local sizeH = (cfg.size and cfg.size[2]) or 10
        pcall(button.SetSize, button, sizeW, sizeH)
        F.SetupEngineAuraButtonMouse(button, cfg.showTooltip ~= true, cfg)
        local icon = AttachHiddenIcon(button)

        local texMap, firstColor = BuildTextureColorMap(cfg.auras)
        local r, g, b, a
        if cfg.type == "blocks" then
            r, g, b, a = UnpackColor(firstColor, { 0, 1, 0, 1 })
        else
            r, g, b, a = GetCfgColor(cfg, { 0, 1, 0, 1 })
        end
        local fill = button:CreateTexture(nil, "ARTWORK")
        fill:SetAllPoints(button)
        fill:SetColorTexture(r, g, b, a)

        local br, bg, bb, ba = 0, 0, 0, 1
        if type(cfg.colors) == "table" and type(cfg.colors[5]) == "table" then
            br, bg, bb, ba = UnpackColor(cfg.colors[5], { 0, 0, 0, 1 })
        end
        local border = button:CreateTexture(nil, "OVERLAY")
        border:SetAllPoints(button)
        border:SetColorTexture(br, bg, bb, ba)
        local mask = button:CreateMaskTexture()
        mask:SetTexture(Cell.vars.emptyTexture or "Interface\\Buttons\\WHITE8X8", "CLAMPTOWHITE", "CLAMPTOWHITE")
        mask:SetPoint("TOPLEFT", border, "TOPLEFT", 1, -1)
        mask:SetPoint("BOTTOMRIGHT", border, "BOTTOMRIGHT", -1, 1)
        border:AddMaskTexture(mask)

        if cfg.type == "blocks" then
            HookIconColor(ResolveIconTexture(button, icon), texMap, firstColor or { r, g, b, a }, function(color)
                if not color then return end
                fill:SetColorTexture(UnpackColor(color, { r, g, b, a }))
            end, button)
        end

        local animFrame = AttachDurationAnimation(button, cfg)
        AttachStackAndDuration(button, cfg, button, animFrame)
    end
end

local function MakeInitTextureButton(cfg, unitButton)
    return function(button)
        local sizeW = (cfg.size and cfg.size[1]) or 16
        local sizeH = (cfg.size and cfg.size[2]) or 16
        pcall(button.SetSize, button, sizeW, sizeH)
        F.SetupEngineAuraButtonMouse(button, cfg.showTooltip ~= true, cfg)
        AttachHiddenIcon(button)

        local tex = button:CreateTexture(nil, "ARTWORK")
        tex:SetAllPoints(button)
        local texTbl = cfg.texture
        if type(texTbl) == "table" and texTbl[1] then
            local path = texTbl[1]
            if type(path) == "string" and strfind(strlower(path), "^interface") then
                tex:SetTexture(path)
            else
                tex:SetAtlas(path)
            end
            if texTbl[2] then
                tex:SetRotation((texTbl[2] or 0) * math.pi / 180)
            end
            if type(texTbl[3]) == "table" then
                tex:SetVertexColor(UnpackColor(texTbl[3], { 1, 1, 1, 1 }))
            end
        else
            tex:SetColorTexture(1, 1, 1, 1)
        end
    end
end

local function MakeInitOverlayButton(cfg, unitButton)
    return function(button)
        pcall(button.SetSize, button, 0.001, 0.001)
        F.SetupEngineAuraButtonMouse(button, true)
        AttachHiddenIcon(button)

        local health = F.BD(unitButton).widgets and F.BD(unitButton).widgets.healthBar
        local r, g, b, a = GetCfgColor(cfg, { 0, 0.61, 1, 0.55 })

        local bar = CreateFrame("StatusBar", nil, button)
        if health then
            bar:SetAllPoints(health)
        else
            bar:SetAllPoints(unitButton)
        end
        bar:EnableMouse(false)
        bar:SetStatusBarTexture(Cell.vars.whiteTexture or Cell.vars.texture)
        local orientation = ResolveBarOrientation(cfg.orientation)
        if orientation == "top-to-bottom" or orientation == "bottom-to-top" then
            bar:SetOrientation("VERTICAL")
            -- SetOrientation alone only changes which edge grows -- without this, the fill
            -- texture stays oriented for a horizontal bar and a vertical one renders wrong.
            if bar.SetRotatesTexture then
                bar:SetRotatesTexture(true)
            end
        else
            bar:SetOrientation("HORIZONTAL")
            if bar.SetRotatesTexture then
                bar:SetRotatesTexture(false)
            end
        end
        -- matches the legacy preview bar's convention (Indicators/Base.lua, bar:SetOrientation) --
        -- this used to be the inverted condition, which made every direction (and the
        -- settings-panel preview, which uses that legacy bar) run backwards from what was
        -- selected.
        bar:SetReverseFill(orientation == "right-to-left" or orientation == "bottom-to-top")
        local barTex = bar:GetStatusBarTexture()
        if barTex then
            barTex:SetVertexColor(r, g, b, a)
        end
        local parent = health or unitButton
        local base = (parent.GetFrameLevel and parent:GetFrameLevel()) or 1
        pcall(bar.SetFrameLevel, bar, base + (cfg.frameLevel or 1) + 55)
        pcall(button.SetDurationBar, button, bar, DurationBarOpts(true))
    end
end

local function MakeInitGlowButton(cfg, unitButton)
    return function(button)
        pcall(button.SetSize, button, 0.001, 0.001)
        F.SetupEngineAuraButtonMouse(button, true)
        AttachHiddenIcon(button)

        -- "color-alpha" writes to cfg.color (a flat {r,g,b,a} table), same as the Border
        -- indicator's Duration Bar color -- NOT cfg.colors (plural, GetCfgColor's field),
        -- which is the multi-slot table used by Bar/Block/Text/Rect instead.
        local c = cfg.color or { 1, 0.85, 0.1, 1 }
        local r, g, b, a = c[1] or 1, c[2] or 0.85, c[3] or 0.1, c[4] or 1

        -- glows the whole frame (like Border), not just the health bar
        local glowFrame = CreateFrame("Frame", nil, button)
        glowFrame:EnableMouse(false)
        glowFrame:SetAllPoints(unitButton)
        local base = (unitButton.GetFrameLevel and unitButton:GetFrameLevel()) or 1
        pcall(glowFrame.SetFrameLevel, glowFrame, base + (cfg.frameLevel or 1) + 55)

        if F.StartEngineGlow then
            F.StartEngineGlow(glowFrame, cfg.glowStyle, r, g, b, a)
        end
    end
end

local function MakeInitAuraButton(cfg)
    return function(button)
        local sizeW = (cfg.size and cfg.size[1]) or 13
        local sizeH = (cfg.size and cfg.size[2]) or sizeW
        pcall(button.SetSize, button, sizeW, sizeH)
        F.SetupEngineAuraButtonMouse(button, cfg.showTooltip ~= true, cfg)

        local icon = button:CreateTexture(nil, "ARTWORK")
        icon:SetAllPoints(button)
        icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        button:SetIcon(icon)

        local animFrame = AttachDurationAnimation(button, cfg)

        local textHost = CreateFrame("Frame", nil, button)
        textHost:SetAllPoints(button)
        textHost:EnableMouse(false)
        local baseLevel = (animFrame and animFrame.GetFrameLevel and animFrame:GetFrameLevel())
            or (button.GetFrameLevel and button:GetFrameLevel())
            or 1
        textHost:SetFrameLevel(baseLevel + 10)
        button._cellAuraTextHost = textHost

        local stack = textHost:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
        stack:SetJustifyH("RIGHT")
        button._cellStackFS = stack
        pcall(button.SetApplicationCount, button, stack, {})
        stack:SetShown(cfg.showStack ~= false)

        if ShouldShowDuration(cfg) then
            local duration = textHost:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
            duration:SetJustifyH("RIGHT")
            button._cellDurationFS = duration
            F.BindAuraDurationText(button, duration, GetCellDurationFormatter(), cfg.auras)
        end

        F.RestyleEngineAuraButtonFonts(button, cfg, StyleFont)
    end
end

-- 按钮的初始绘制：按 cfg.type 选用引擎自己的 MakeInit*Button。
-- 引擎路径和自绘路径都走这里，样式永远只有一个来源（插件原有实现 + cfg）。
local function BuildInitFrame(cfg, unitButton)
    if cfg.type == "color" then
        return MakeInitColorButton(cfg, unitButton)
    elseif cfg.type == "border" then
        return MakeInitBorderButton(cfg, unitButton)
    elseif cfg.type == "text" then
        return MakeInitTextButton(cfg)
    elseif cfg.type == "rect" then
        return MakeInitRectButton(cfg)
    elseif cfg.type == "bar" or cfg.type == "bars" then
        return MakeInitBarButton(cfg)
    elseif cfg.type == "block" or cfg.type == "blocks" then
        return MakeInitBlockButton(cfg)
    elseif cfg.type == "texture" then
        return MakeInitTextureButton(cfg, unitButton)
    elseif cfg.type == "overlay" then
        return MakeInitOverlayButton(cfg, unitButton)
    elseif cfg.type == "glow" then
        return MakeInitGlowButton(cfg, unitButton)
    end
    return MakeInitAuraButton(cfg)
end

local function ResolveContainerParent(unitButton, cfg)
    if cfg and (cfg.type == "border" or cfg.type == "glow") and F.BD(unitButton).widgets and F.BD(unitButton).widgets.highLevelFrame then
        return F.BD(unitButton).widgets.highLevelFrame
    end
    if cfg and cfg.type == "overlay" and F.BD(unitButton).widgets and F.BD(unitButton).widgets.healthBar then
        return F.BD(unitButton).widgets.healthBar
    end
    if F.BD(unitButton).widgets and F.BD(unitButton).widgets.indicatorFrame then
        return F.BD(unitButton).widgets.indicatorFrame
    end
    return unitButton
end

local function HideLegacy(unitButton, indicatorName)
    local ind = F.BD(unitButton).indicators and indicatorName and F.BD(unitButton).indicators[indicatorName]
    if not ind then return end
    if ind.StopGlow then
        pcall(ind.StopGlow, ind)
    end
    ind:Hide(true)
    if ind.SetAlpha then ind:SetAlpha(0) end
end

local function ShowLegacy(unitButton, indicatorName)
    local ind = F.BD(unitButton).indicators and indicatorName and F.BD(unitButton).indicators[indicatorName]
    if not ind then return end
    if ind.SetAlpha then ind:SetAlpha(1) end
end

local function StampCfgValue(v, depth)
    depth = depth or 0
    if depth > 3 then
        return ""
    end
    local t = type(v)
    if t == "table" then
        local parts = {}
        for i = 1, 8 do
            if v[i] ~= nil then
                parts[#parts + 1] = StampCfgValue(v[i], depth + 1)
            end
        end
        return table.concat(parts, ",")
    end
    if t == "boolean" then
        return v and "1" or "0"
    end
    if v == nil then
        return ""
    end
    return tostring(v)
end

local function MakeParkKey(cfg)
    local sizeW, sizeH = GetElementSize(cfg)
    return F.AuraParkKey(
        cfg.indicatorName,
        INIT_VERSION,
        cfg.type,
        cfg.auraType,
        sizeW,
        sizeH,
        ResolveAnimationStyle(cfg),
        cfg.showDuration,
        cfg.showStack ~= false,
        cfg.showTooltip,
        cfg.showAnimation,
        F.StampAuraFont(cfg.font),
        -- cfg.colors used to be stamped directly (StampCfgValue(cfg.colors)) -- but its color
        -- pickers fire on every drag tick just like the Duration Bar one, so a direct live stamp
        -- rebuilt on every tick and tripped the rebuild-loop circuit breaker. Same debounced
        -- counter fix as _durationBarGen below.
        cfg._colorsGen,
        -- per-spell colors (bars/blocks/border) live inside cfg.auras, which otherwise isn't part of
        -- this key at all -- without this, editing a color reuses the old pooled/parked button
        -- instead of rebuilding. A plain counter bumped only on an actual "auras" edit (see below).
        cfg._auraColorGen,
        -- same idea for Duration Bar + its color -- bumped only after the setting has SETTLED
        -- (debounced in the UpdateIndicators callback below), not on every drag tick of the color
        -- picker: bumping on every tick forced a rebuild per tick, which is what tripped the
        -- rebuild-loop circuit breaker the first time this was tried. cfg.fadeOut, unlike this
        -- one, is unused/ignored above and deliberately stays out of this key entirely.
        cfg._durationBarGen,
        cfg.texture,
        cfg.thickness,
        cfg.wrapWholeFrame,
        -- NOTE: the widget writes to cfg.orientation (its settingsTable key "barOrientation" gets
        -- remapped to "orientation" before saving -- see Indicators.lua), and MakeInitBarButton
        -- below reads cfg.orientation too. cfg.barOrientation itself is never actually written by
        -- anything, so stamping it here was a dead, always-nil field -- the park key never
        -- differed when orientation changed, so switching direction needed a manual /reload
        -- before it took effect.
        cfg.orientation,
        StampCfgValue(cfg.duration),
        StampCfgValue(cfg.stack),
        StampCfgValue(cfg.glowOptions)
    )
end

local function DestroyContainer(st)
    if not (st and st.container) then return end
    st.parks = st.parks or {}
    F.ParkAuraContainer(st.parks, st.parkKey, st.container)
    st.container = nil
    st.boundUnit = nil
    st.parkKey = nil
    st.tunedKey = nil
end

local function AnchorContainer(container, unitButton, cfg)
    local sizeW, sizeH = GetElementSize(cfg)
    local spacingX = (cfg.spacing and cfg.spacing[1]) or 0
    local spacingY = (cfg.spacing and cfg.spacing[2]) or 0
    local num = IsSingleSlot(cfg.type) and 1 or (cfg.num or 5)
    local numPerLine = math.max(1, cfg.numPerLine or num)
    local pos = cfg.position or { "TOPRIGHT", "button", "TOPRIGHT", 0, 3 }
    local point = pos[1] or "TOPRIGHT"
    local relative = pos[2]
    local relativePoint = pos[3] or point
    local x, y = pos[4] or 0, pos[5] or 0

    local relativeTo = unitButton
    if relative == "healthBar" and F.BD(unitButton).widgets and F.BD(unitButton).widgets.healthBar then
        relativeTo = F.BD(unitButton).widgets.healthBar
    end

    local orientation = cfg.orientation or "left-to-right"
    local vertical = (orientation == "top-to-bottom" or orientation == "bottom-to-top")

    --! 容器矩形必须等于指示器的真实占位。
    --! 这里长期写成 SetSize(1, 1)，流式布局就失去了参照系：元素虽然能画出来（关裁剪后），
    --! 但整组会从 1x1 的角上按生长方向甩出去，位置不可控，遇到靠边/单槽的配置就整组
    --! 飞到框体外面或被相邻框体压住，表现就是"配置全对、按钮也初始化了，但什么都看不见"。
    --! 现在容器 = 组的总宽高，元素在容器内部排布，位置由容器矩形唯一决定。
    local totalW, totalH
    if vertical then
        totalW = sizeW
        totalH = num * sizeH + math.max(num - 1, 0) * spacingY
    else
        local lines = math.max(1, math.ceil(num / numPerLine))
        totalW = numPerLine * sizeW + math.max(numPerLine - 1, 0) * spacingX
        totalH = lines * sizeH + math.max(lines - 1, 0) * spacingY
    end
    if not (totalW > 0) then totalW = 1 end
    if not (totalH > 0) then totalH = 1 end

    container:ClearAllPoints()
    container:SetPoint(point, relativeTo, relativePoint, x, y)
    container:SetSize(totalW, totalH)
    -- 元素已经全部落在容器内，裁剪开关保持关闭只是为了不误伤溢出 1px 的边框/发光。
    if container.SetClipsChildren then
        pcall(container.SetClipsChildren, container, false)
    end
    if container.EnableMouse then
        pcall(container.EnableMouse, container, false)
    end

    -- 流式布局的起始角只由排列方向决定，与配置的锚点角无关：
    -- 容器本身就是一块矩形区域，内容从它的左上/右上角开始往里填。
    local flowAnchor = "TOPLEFT"
    if orientation == "right-to-left" then
        flowAnchor = "TOPRIGHT"
    elseif orientation == "bottom-to-top" then
        flowAnchor = "BOTTOMLEFT"
    end
    if container.SetFlowLayoutAnchorPoint then
        pcall(container.SetFlowLayoutAnchorPoint, container, flowAnchor)
    end

    local FD = AnchorUtil and AnchorUtil.FlowDirection
    if FD and container.SetFlowLayoutGrowthDirection then
        local h, v = FD.Right, FD.Down
        if orientation == "right-to-left" then
            h, v = FD.Left, FD.Down
        elseif orientation == "top-to-bottom" then
            h, v = FD.Right, FD.Down
        elseif orientation == "bottom-to-top" then
            h, v = FD.Right, FD.Up
        end
        pcall(container.SetFlowLayoutGrowthDirection, container, h, v)
    end
    if container.SetFlowLayoutMaximumLineSize then
        pcall(container.SetFlowLayoutMaximumLineSize, container, totalW + 0.4)
    end

    local groupKey = cfg.indicatorName
    if container.HasAuraGroup and container:HasAuraGroup(groupKey) and container.SetAuraGroupLayout then
        pcall(container.SetAuraGroupLayout, container, groupKey, {
            elementWidth = sizeW,
            elementHeight = sizeH,
            elementSpacing = spacingX,
            lineSpacing = spacingY,
        })
    end

    -- 容器现在挂在 UIParent 下，层级必须跟着单位框体算，否则会被框体压住。
    local okLvl, wantLvl = pcall(function()
        local host = unitButton
        if TEST_PARENT_MODE then
            host = container:GetParent() or unitButton
        end
        return (host:GetFrameLevel() or 0) + (cfg.frameLevel or 5)
    end)
    if okLvl and type(wantLvl) == "number" then
        pcall(container.SetFrameLevel, container, wantLvl)
    end
end

--! 友方单位身上的减益在 12.x 里不允许按 spellId 挑选：暴雪的 AuraContainer 会静默丢弃
--! includeSpellIDs（Blizzard_AuraContainerUtil.CanApplyIdentityCandidateFilters 只对
--! NeverSecret 法术放行，而 6788 是 ContextuallySecret=2）。实测：同一容器去掉白名单就能
--! 出像素，带白名单一条都匹配不到。所以引擎模式下只能退到布尔级候选，按存在与否显隐。
--!
--! ⭐ 精确度靠 filter 串里的 "PLAYER" token：
--!   castBy="me"     → filter = "HARMFUL|PLAYER"，C 侧只放行**你自己施放**的减益。牧师对
--!                     队友能施放的减益实际上只有虚弱灵魂，所以这就是「监控虚弱灵魂」。
--!   castBy="anyone" → filter = "HARMFUL"，候选再给 isFromPlayerOrPlayerPet（= 任意玩家或
--!                     其宠物施放），敌方玩家给的减益、圣骑士的自律都会亮 —— 不精确。
local function CustomCandidates(cfg)
    if cfg["playerCastDebuff"] == true and cfg.auraType == "debuff" then
        -- 与实测通过的 S 组完全一致：这一层只给这一个布尔字段。加 excludeSpellIDs 会让
        -- C 侧每个光环都去过一遍排除表（表里含暴雪黑名单，条目不少），raid 规模下纯浪费，
        -- 而且 S 组的验证结果就建立在「只有这一个字段」上。
        -- castBy="me" 时这一条与 filter 的 |PLAYER 取交集仍是「自己」，不会放宽。
        return {
            isFromPlayerOrPlayerPet = true,
            --! 60 分钟硬闸门（22 版起，与 CombatAuraDisplay 同规则）：
            --! maxDuration + 布尔共存已有实测背书（虚弱灵魂 wsCand 同构图）。
            maxDuration = 3599,
        }
    end
    local c = {
        includeSpellIDs = BuildSpellMap(cfg.auras),
        excludeSpellIDs = BuildExcludeSpellMap(),
    }
    --! 只闸减益（auraType == "debuff"）；自建增益指示器不受影响。
    if cfg.auraType == "debuff" then
        c.maxDuration = 3599
    end
    return c
end

local function CustomTuneOpts(cfg)
    local sizeW, sizeH = GetElementSize(cfg)
    local spacingX = (cfg.spacing and cfg.spacing[1]) or 0
    local spacingY = (cfg.spacing and cfg.spacing[2]) or 0
    local maxCount = IsSingleSlot(cfg.type) and 1 or (cfg.num or 5)
    local opts = {
        maxFrameCount = maxCount,
        candidateFilters = CustomCandidates(cfg),
        layout = {
            elementWidth = sizeW,
            elementHeight = sizeH,
            elementSpacing = spacingX,
            lineSpacing = spacingY,
        },
    }
    if AuraContainerSortMethod and AuraContainerSortMethod.Default then
        opts.sortMethod = AuraContainerSortMethod.Default
    end
    if AuraContainerSortDirection and AuraContainerSortDirection.Normal then
        opts.sortDirection = AuraContainerSortDirection.Normal
    end
    return opts
end

local function ApplyCustomTuning(container, cfg)
    if not (container and cfg) then return end
    F.ApplyAuraGroupTuning(container, cfg.indicatorName, BuildFilter(cfg.castBy, cfg.auraType), CustomTuneOpts(cfg))
    F.RestyleAuraContainerFonts(container, cfg, StyleFont)
end

local function CreateCustomContainer(unitButton, cfg, existing)
    local engineMode = (cfg["playerCastDebuff"] == true and cfg.auraType == "debuff")
    local spellMap = BuildSpellMap(cfg.auras)
    -- 引擎模式不看具体法术（候选过滤里没有 includeSpellIDs），空列表也应当能建。
    if SpellMapCount(spellMap) == 0 and not engineMode then
        return nil, "empty spell list"
    end

    --! 父级必须是 UIParent（或其它顶层可见框），不能挂在框体内部的 indicatorFrame 上。
    --! AuraContainer 是 C 侧的新引擎，挂在单位框体这种会被 SecureGroupHeader 重排/隐藏的
    --! 子框下面时整组不渲染，且不报任何错。HealersAuraDisplay（同一客户端上确定工作）就是
    --! 用 UIParent 当父级 + 锚点指向框体的写法。锚定仍走 unitButton，位置一点不差。
    --! 【试验开关】TEST_PARENT_MODE 时改挂 indicatorFrame —— HealersAuraDisplay 和
    --! CombatAuraDisplay（同一客户端上战斗内确定能画的模块）都是这么挂的，而这里长期挂
    --! UIParent。先按它们的写法试一次，能出像素就说明问题在父级而不是引擎。
    local parent = TEST_PARENT_MODE and ResolveContainerParent(unitButton, cfg) or UIParent
    local container = existing
    if container then
        pcall(function()
            container:SetAlpha(1)
            container:SetParent(parent)
        end)
    else
        EnsureAuraContainerLoaded()
        local ok, created = pcall(CreateFrame, "AuraContainer", nil, parent, "CustomAuraContainerTemplate")
        if not ok or not created then
            return nil, tostring(created)
        end
        container = created
    end

    local filter = BuildFilter(cfg.castBy, cfg.auraType)
    --! 绝不能兜底成 "player"：Cell 登录时就把整批框体建好（party/raid/宠物/竞技场/目标…），
    --! 这些按钮此刻还没绑单位，ResolveUnit 返回 nil。兜底 "player" 会让每个空框体都挂上一个
    --! 「显示你自己 buff」的容器，而容器父级是 UIParent（不随框体隐藏）→ 一圈框体旁边全是
    --! 同一组图标。没单位就不建，等框体绑上单位再说。
    local unit = ResolveUnit(unitButton)
    if not unit then
        return nil, "unit not bound"
    end
    local groupKey = cfg.indicatorName
    local groupOpts = CustomTuneOpts(cfg)

    AnchorContainer(container, unitButton, cfg)

    if existing then
        pcall(function() F.ApplyAuraGroupTuning(container, groupKey, filter, groupOpts) end)
    else
        local initFrame = BuildInitFrame(cfg, unitButton)
        local rawInit = initFrame
        groupOpts.initializeFrame = function(button)
            if not F.InitEngineAuraButtonOnce(button) then
                return
            end
            local ok, err = pcall(rawInit, button)
            if not ok and not Cell.vars._customAuraInitWarned then
                Cell.vars._customAuraInitWarned = true
                F.Print("|cFFFF7D7DCustom indicator setup failed:|r " .. tostring(err))
            end
        end
        local addOk, addErr = pcall(container.AddAuraGroup, container, groupKey, filter, groupOpts)
        if not addOk then
            F.QuiesceAuraContainer(container)
            return nil, tostring(addErr)
        end
    end

    AnchorContainer(container, unitButton, cfg)
    -- Forever: the client's AuraContainer can come up disabled (EllesmereUI, the proven
    -- on-client reference, explicitly SetEnabled(true)s every container it assigns).
    -- Without this the group exists, matches nothing, and prints no errors -- a fully
    -- dark indicator. Enable before binding the unit.
    if container.SetEnabled then
        pcall(container.SetEnabled, container, true)
    end
    pcall(container.SetUnit, container, unit)
    if container.UpdateAllAuras then
        pcall(container.UpdateAllAuras, container)
    end
    return container
end

function I.ForEachCustomAuraContainer(func)
    if not func then return end
    for _, map in pairs(stateByButton) do
        if type(map) == "table" then
            for _, st in pairs(map) do
                if st and st.container then
                    func(st.container)
                end
            end
        end
    end
end

local function DriveContainer(unitButton, cfg, enable)
    local map = stateByButton[unitButton]
    local st = map and map[cfg.indicatorName]
    if not (st and st.container and cfg) then return end
    if Cell.funcs.IsEditModeOpen and Cell.funcs.IsEditModeOpen() then
        return
    end
    local unit = ResolveUnit(unitButton)
    --! 战斗内不要写几何/布局：容器一旦有 C 侧子帧，SetPoint/SetSize/SetAuraGroupLayout
    --! 会触发 ADDON_ACTION_BLOCKED（Ellesmere 的实测注释）。位置和过滤器在脱战时就已经
    --! 设好，战斗里只需要 SetUnit / UpdateAllAuras 让引擎自己刷新内容。
    if not (InCombatLockdown and InCombatLockdown()) then
        -- 只在配置签名变化时重设过滤/几何。以前每次同步都重设一遍：引擎模式下
        -- 每次 UNIT_AURA 都要对所有框体重新 SetAuraGroupCandidateFilters +
        -- SetAuraGroupLayout，等于让引擎把整组元素重建一遍，raid 规模下直接拖死。
        local key = MakeParkKey(cfg)
        if st.tunedKey ~= key then
            ApplyCustomTuning(st.container, cfg)
            AnchorContainer(st.container, unitButton, cfg)
            st.tunedKey = key
        end
    end
    if enable then
        -- match the create/park lifecycle (Quiesce disables on park): re-enable here so a
        -- re-acquired parked container or one disabled at runtime comes back alive.
        if st.container.SetEnabled then
            pcall(st.container.SetEnabled, st.container, true)
        end
        -- parking zeroes the alpha (see QuiesceAuraContainer); a container that came back from
        -- the pool without passing through CreateCustomContainer's re-parent branch would stay
        -- fully transparent -- an invisible indicator with zero errors.
        pcall(st.container.SetAlpha, st.container, 1)
        st.container:Show()
        if unit and st.boundUnit ~= unit then
            pcall(st.container.SetUnit, st.container, unit)
            st.boundUnit = unit
        end
        if st.container.UpdateAllAuras then
            pcall(st.container.UpdateAllAuras, st.container)
        end
        HideLegacy(unitButton, cfg.indicatorName)
    else
        st.container:Hide()
        if st.container.SetEnabled then
            pcall(st.container.SetEnabled, st.container, false)
        end
        st.boundUnit = nil -- force a fresh SetUnit on the next enable (SetEnabled may unbind)
        ShowLegacy(unitButton, cfg.indicatorName)
    end
end

local function EnsureIndicatorContainer(unitButton, cfg, allowCreate)
    if not ProbeSupported() then return false, "引擎不可用(ProbeSupported=false)" end
    --! 没有单位：静默跳过。不能走 createFailed（那会冷却 2 秒重试），否则整批预建的隐藏框体
    --! 每 2 秒试建一次，空转 + 刷日志。
    local bindUnit = ResolveUnit(unitButton)
    if not bindUnit or not UnitExists(bindUnit) then
        return false, "no unit"
    end
    local map = stateByButton[unitButton]
    if not map then
        map = {}
        stateByButton[unitButton] = map
    end
    local name = cfg.indicatorName
    local st = map[name]
    if not st then
        st = {}
        map[name] = st
    end

    --! 创建失败不能「一次失败、终身后悔」：早期（布局还没 load 完 / 光环列表还是空的）
    --! 失败一次就把 createFailed 钉死，后面每次同步都直接短路上返回 false，表现就是
    --! 「开关是开的，但一个引擎容器都没有」，屏幕上只剩原生指示器在脱战闪一下。
    --! 现在改成失败后冷却 2 秒再试，并把原因记在 st.failedErr 里供命令打印。
    if st.createFailed then
        local nowT = GetTime()
        if st.failedVersion == INIT_VERSION and st.failedAt and (nowT - st.failedAt) < 2 then
            return false, st.failedErr
        end
        st.createFailed = nil
        st.failedVersion = nil
    end

    if st.container then
        local now = GetTime()
        local want = MakeParkKey(cfg)
        local mismatched = st.parkKey ~= want or st.initVersion ~= INIT_VERSION or not st.container:GetParent()
        if mismatched then
            -- Circuit breaker: something (still being tracked down) can make the park key compare
            -- unequal to itself between two back-to-back syncs, causing an endless destroy/rebuild
            -- loop that freezes the client. If this container was JUST rebuilt a moment ago, don't
            -- destroy it again -- ride out the stale key rather than fight a busy-loop.
            if st.lastBuildTime and (now - st.lastBuildTime) < 0.5 then
                st.rapidRebuilds = (st.rapidRebuilds or 0) + 1
                if st.rapidRebuilds > 3 then
                    if not st.rebuildLoopWarned then
                        st.rebuildLoopWarned = true
                        F.Print("|cFFFF7D7DCustom AuraContainer:|r suppressed a rebuild loop for '"..tostring(name).."'")
                    end
                    mismatched = false
                end
            else
                st.rapidRebuilds = 0
                st.rebuildLoopWarned = nil
            end
        end
        if mismatched then
            DestroyContainer(st)
        end
    end

    if st.container then
        return true
    end
    if not allowCreate then
        return false, "allowCreate=false"
    end

    local want = MakeParkKey(cfg)
    st.parks = st.parks or {}
    local existing = F.AcquireParkedAuraContainer(st.parks, want, ResolveContainerParent(unitButton, cfg))
    local container, err = CreateCustomContainer(unitButton, cfg, existing)
    if not container then
        if existing then
            F.ParkAuraContainer(st.parks, want, existing)
        end
        st.createFailed = true
        st.failedVersion = INIT_VERSION
        st.failedAt = GetTime()
        st.failedErr = tostring(err)
        if not Cell.vars._customAuraDisplayWarned then
            Cell.vars._customAuraDisplayWarned = true
            F.Print("|cFFFF7D7DCustom AuraContainer failed:|r " .. tostring(err))
        end
        return false, tostring(err)
    end
    st.container = container
    st.parkKey = want
    st.boundUnit = ResolveUnit(unitButton)
    st.initVersion = INIT_VERSION
    st.createFailed = nil
    st.failedVersion = nil
    st.failedErr = nil
    st.failedAt = nil
    st.lastBuildTime = GetTime()
    return true
end

local EnqueueBuild

-- 渲染模式开关：false = 走引擎 AuraContainer（C 侧渲染，战斗里照样出像素）；
-- true = 不创建容器，用普通 Frame 自绘（旧路线，战斗中读不到 aura 字段，增益不出图标）。
--! 自绘是 9.9.11 基于「引擎容器不出像素」的误判做的，11-23 三路对照已证明容器能出像素、
--! Healers 用真容器在战斗里也正常。现在改回引擎，自己加的增益指示器战斗中也能显示；
--! 带具体法术 ID 的减益战斗中仍读不到（客户端限制），脱战正常。
local SIMPLE_MODE = false
local SimpleSyncButton -- 前向声明：建队列时就要调用，函数体在后面

local function PumpBuildQueue()
    buildTicker = nil
    local b = table.remove(buildQueue, 1)
    while b do
        buildQueued[b] = nil
        if F.BD(b)._indicatorsReady then
            break
        end
        b = table.remove(buildQueue, 1)
    end
    if not b then return end

    if SIMPLE_MODE then
        if SimpleSyncButton then SimpleSyncButton(b) end
    else
        local list = cachedConfigs or RefreshCachedConfigs()
        for i = 1, #list do
            local cfg = list[i]
            if EnsureIndicatorContainer(b, cfg, true) then
                DriveContainer(b, cfg, true)
            end
        end
    end

    if #buildQueue > 0 and not buildTicker then
        --! 续跑必须带正数延迟。0 秒的定时器若在同一帧的定时器分发里被再次投递，
        --! 队列就会在单帧内无限自我续命 —— 客户端直接卡死、一条报错都没有
        --! （2026-11-25 的事故就是这个形状）。0.01 秒保证至少跨到下一帧。
        buildTicker = C_Timer.After(0.01, PumpBuildQueue)
    end
end

local enqueueBudget, enqueueBudgetAt = 0, 0

EnqueueBuild = function(unitButton)
    if not unitButton or buildQueued[unitButton] then return end
    --! 失控保护（2026-11-25 卡死事故的兜底）：正常一轮名单刷新最多几十次排队。
    --! 一旦有代码把「排队 → 同步 → 再排队」串起来，C_Timer.After(0) 会自我续命，
    --! 表现就是客户端直接卡死、连报错都没有。这里按秒限流，超了就不再排。
    local now = GetTime()
    if now - enqueueBudgetAt > 1 then
        enqueueBudgetAt, enqueueBudget = now, 0
    end
    enqueueBudget = enqueueBudget + 1
    if enqueueBudget > 120 then
        if not Cell.vars._auraEnqueueStormWarned then
            Cell.vars._auraEnqueueStormWarned = true
            F.Print("|cFFFF7D7DCustom AuraContainer:|r suppressed a queue storm")
        end
        return
    end
    buildQueued[unitButton] = true
    buildQueue[#buildQueue + 1] = unitButton
    if not buildTicker then
        buildTicker = C_Timer.After(0, PumpBuildQueue)
    end
end

--! ===========================================================================
--! 自绘路径：引擎路线（AuraContainer）在本客户端上能建、能初始化按钮，
--! 但自定义指示器的容器始终不出像素（尺寸/父级/锚点/裁剪/过滤器都试过）。
--! 这里不再依赖它：用普通 Frame + 纯色纹理直接画，光环数据取自框体自己维护的
--! _debuffs_cache / _buffs_cache —— 内置减益图标（6788 能正常显示）用的就是这份。
--! ===========================================================================
local simpleByButton = setmetatable({}, { __mode = "k" })

local function SimplePosition(unitButton, cfg)
    local pos = cfg.position or { "TOPRIGHT", "button", "TOPRIGHT", 0, 3 }
    local relativeTo = unitButton
    if pos[2] == "healthBar" and F.BD(unitButton).widgets and F.BD(unitButton).widgets.healthBar then
        relativeTo = F.BD(unitButton).widgets.healthBar
    end
    local point = pos[1] or "TOPRIGHT"
    return point, relativeTo, pos[3] or point, pos[4] or 0, pos[5] or 0
end

-- 普通 Frame 冒充引擎按钮：把只存在于 C 侧按钮上的几个方法接管成「记下对象」。
-- 这样引擎自己的 MakeInit*Button 能照原样跑完 —— 尺寸、填充色、描边、遮罩、
-- 扫秒动画全部由插件原有实现决定，这里一个字都不改样式。
local function SimpleStub(frame)
    frame.SetIcon = function(self, tex) self._simpleIcon = tex end
    frame.GetIcon = function(self) return self._simpleIcon end
    frame.SetApplicationCount = function(self, fs)
        self._simpleStackFS = self._simpleStackFS or fs
    end
    frame.SetDurationCooldown = function(self, cd) self._simpleAnim = cd end
    frame.SetDurationBar = function(self, bar) self._simpleAnim = bar end
end

--! 帧的身份不能只看 indicatorName。类型（色块 / 图标）、尺寸、颜色、动画样式这些
--! 都是 init 时烘进贴图里的，改完配置却复用同一个旧帧，就会出现「选的是色块，
--! 显示的还是技能图标」——旧帧是上一次按图标建出来的。MakeParkKey 已经把这些字段
--! 全算进 key 里了（引擎路径本来就靠它判断要不要重建），这里直接借它当身份。
local function SimpleKey(cfg)
    return (cfg.indicatorName or "?") .. "\1" .. MakeParkKey(cfg)
end

local function SimpleEnsure(unitButton, cfg)
    local map = simpleByButton[unitButton]
    if not map then
        map = {}
        simpleByButton[unitButton] = map
    end
    local key = SimpleKey(cfg)
    local f = map[key]
    if not f then
        -- 父级用 indicatorFrame：内置减益/文字/图标都挂在这里，是本客户端上确认
        -- 可以正常渲染的层级；锚点仍然指向单位框体，位置不受影响。
        local parent = (F.BD(unitButton).widgets and F.BD(unitButton).widgets.indicatorFrame) or unitButton
        f = CreateFrame("Frame", nil, parent)
        SimpleStub(f)
        local initFrame = BuildInitFrame(cfg, unitButton)
        local ok = pcall(initFrame, f)
        if not ok then
            -- 引擎绘制没跑通时兜个纯色块，保证至少能看见，而不是静默空白。
            local fill = f:CreateTexture(nil, "ARTWORK")
            fill:SetAllPoints(f)
            local r, g, b, a = GetCfgColor(cfg, { 1, 0, 0, 1 })
            fill:SetColorTexture(r, g, b, a)
        end
        f:Hide()
        map[key] = f
        f._simpleKey = key
    end

    if IsOverlayType(cfg.type) then
        -- 染色/边框/高光这类是整框覆盖的，锚点不由 position 决定
        f:ClearAllPoints()
        f:SetAllPoints(unitButton)
    else
        local point, relativeTo, relativePoint, x, y = SimplePosition(unitButton, cfg)
        f:ClearAllPoints()
        f:SetPoint(point, relativeTo, relativePoint, x, y)
    end
    if f.SetFrameLevel then
        local ok, lv = pcall(function()
            return (unitButton:GetFrameLevel() or 0) + (cfg.frameLevel or 5)
        end)
        if ok and type(lv) == "number" then
            pcall(f.SetFrameLevel, f, lv)
        end
    end
    return f
end

-- 在框体自己的光环缓存里找候选 spellId。缓存由 Cell 在 UNIT_AURA 时维护，
-- 内置减益图标（能正常显示 6788）用的就是这一份数据。
-- 本客户端的 aura 字段可能是 secret 值，直接比较会抛错，必须先判定再比较。
local function SimpleAuraHit(aura, wanted, castBy)
    if type(aura) ~= "table" then return nil end
    -- 不要因为整条 aura 带 _hasSecrets 就跳过：那通常只是持续时间等字段加密，
    -- 而 spellId 本身可读（Cell 的减益列表就是靠 spellId 匹配的）。
    local id = aura.spellId
    if id == nil or not F.IsValueNonSecret(id) then return nil end
    if not wanted[id] then return nil end
    if castBy == "me" or castBy == "others" then
        local src = aura.sourceUnit
        local mine
        if src ~= nil and F.IsValueNonSecret(src) then
            mine = (src == "player" or src == "pet")
        end
        -- 来源读不出来时不参与过滤：宁可多显示，也不要漏掉
        if mine ~= nil then
            if castBy == "me" and not mine then return nil end
            if castBy == "others" and mine then return nil end
        end
    end
    return id, aura
end

--! ===========================================================================
--! 战斗日志追迹（CLEU）—— 战斗中唯一能拿到「精确法术身份」的途径
--! 实测结论（P2–P7 全轮，玩家在游戏里逐条跑出来的）：
--!   · C_UnitAuras.GetAuraDataByIndex 战斗内返回 0 条；
--!   · UNIT_AURA 的 addedAuras / updatedAuraInstanceIDs 是 secret 表（pairs 直接报错）；
--!   · C_UnitAuras.GetUnitAuraBySpellID 战斗内对任何法术都返回 nil（连 30 分钟的韧都是 nil）。
--! 但战斗日志没有加密：Cell 自己的镜像 / 群体护盾指示器（RaidFrames/UnitButton.lua 的
--! cleu 帧）就是在战斗里读 spellId 的。所以「这条减益是不是虚弱灵魂」只能从
--! SPELL_AURA_APPLIED / SPELL_AURA_REMOVED 里拿 —— 而那里面是**真实 spellId**：
--!   · 精确：敌方玩家给的减益、圣骑士的自律都是别的 id，一条都混不进来；
--!   · 不限来源：别的牧师套的盾照样算，正是「全团所有来源」要的效果；
--!   · 也不受职业限制：不需要 canApplyAura 那种只能按「我会不会这个法术」猜的粗筛。
--! 记录按 destGUID 存（单位 token 会换，GUID 不会），查询时用 UnitGUID 反查。
--! ===========================================================================
local CLEU_BY_GUID = {}   -- [destGUID] = { [spellId] = { exp =, dur =, src = } }
--! 名字索引是对 GUID 的兜底：施法成功事件只给「施法者」，目标要自己从施法者的
--! target token 读，那条路上拿到的是名字不是 GUID（GUID 在战斗中也可能读不到）。
local CLEU_BY_NAME = {}   -- [unitName] = 同上
local CLEU_WATCH = {}     -- [spellId] = true：当前配置要追哪些法术
--! 战斗日志不带时长。已知的写死（用来画扫秒，也用来兜「REMOVED 没收到」），未知给 90 秒。
local CLEU_DURATION = { [6788] = 15, [17] = 15 }
local CLEU_FALLBACK_EXP = 90
--! 真言术：盾(17) 和虚弱灵魂(6788) 是一次施法的两半：目标身上没有虚弱灵魂才套得上盾，
--! 所以「17 落到队友身上」等价于「虚弱灵魂出现」。有些客户端只记 17，这里补一条；
--! 反过来「盾破了」不代表虚弱灵魂没了（它还要挂满 15 秒），所以只在应用方向补。
local CLEU_ALIAS = { [17] = 6788 }
--! 指示器没填法术列表时（这个开关本来就是为虚弱灵魂加的）按虚弱灵魂算。
local CLEU_DEFAULT_TRACK = { [6788] = true, [17] = true }
--! 诊断计数（/run Cell.funcs.WSReport()）。一张表能同时回答三个问题：
--!   all   —— 战斗日志整体通不通（任何事件都算）
--!   aura  —— 战斗日志里还有没有「光环上下」这一类事件
--!   spells—— 这些光环事件里的法术 ID 榜（找得到 6788/17 就说明数据在，只是没被用上）
--! 诊断计数（/run Cell.funcs.WSReport()）：施法事件、盾的次数、命中、UNIT_AURA 量。
local CLEU_STAT = { hit = 0, hits = 0, twin = {}, startedAt = 0,
    scEvents = 0, scShield = 0, scSecret = 0, scN = 0, scSamples = {},
    auEvents = 0, auN = 0, auSamples = {} }
local cleuFrame, cleuOn, cleuBuilding

local function CLEU_IsMine(srcGUID)
    if type(srcGUID) ~= "string" then return nil end
    local me = UnitGUID("player")
    if me and srcGUID == me then return true end
    local pet = UnitGUID("pet")
    if pet and srcGUID == pet then return true end
    return false
end

local function CLEU_Lookup(unit, wanted, castBy)
    if type(unit) ~= "string" or not UnitExists(unit) then return nil end
    local rec
    local guid = UnitGUID(unit)
    if guid and F.IsValueNonSecret(guid) then rec = CLEU_BY_GUID[guid] end
    if not rec then
        -- GUID 读不到（战斗中可能加密）或没记到，退一步按名字查。
        local name
        pcall(function() name = UnitName(unit) end)
        if name and F.IsValueNonSecret(name) then rec = CLEU_BY_NAME[name] end
    end
    if not rec then return nil end
    local now = GetTime()
    for spellId in pairs(wanted) do
        local e = rec[spellId]
        if e then
            if e.exp <= now then
                rec[spellId] = nil
            else
                local okShow = true
                if castBy == "me" or castBy == "others" then
                    local mine = CLEU_IsMine(e.src)
                    if mine ~= nil then
                        if castBy == "me" and not mine then okShow = false end
                        if castBy == "others" and mine then okShow = false end
                    end
                end
                if okShow then
                    local okName, name = pcall(function()
                        return C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(spellId) or nil
                    end)
                    return spellId, {
                        spellId = spellId,
                        icon = GetSpellTexture(spellId),
                        name = okName and name or nil,
                        expirationTime = e.exp,
                        duration = e.dur,
                        applications = 1,
                    }
                end
            end
        end
    end
    return nil
end

--! ⛔⛔ 这个客户端砍掉的两条路，别再试：
--!   · COMBAT_LOG_EVENT_UNFILTERED —— 注册直接失败（IsEventRegistered=false），连
--!     CombatLogGetCurrentEventInfo 这个函数都不存在。上游自己写着
--!     "COMBAT_LOG_EVENT_UNFILTERED is forbidden on Forever (Midnight restrictions)"
--!     （Forever/Indicators/StatusIcon.lua:384），Actions.lua 把它整段注释掉。
--!   · 光环字段（GetAuraDataByIndex / UNIT_AURA 的 payload）—— 战斗中加密，见 SimpleMatch。
--! 实测能用的是这两个（上游 Actions.lua 也是这么绕的）：
--!   UNIT_SPELLCAST_SUCCEEDED —— 对 party/raid 成员广播：(unit, castGUID, spellID)
--!   UNIT_AURA                —— 事件照常发，只是 payload 加密
--! 精确性来自法术 ID：牧师放盾(17) 成功那一刻，施法者的目标身上必定是虚弱灵魂(6788)。
--! 别的法术 ID 对不上，天然不会混进来；也不限谁的盾、不限职业。
--!
--! ⚠⚠ OnEvent 的第一个参数是 frame 自己，事件名在第二位。之前写成 function(event, ...)
--! 会把每个事件都当成 CLEU 去处理（进而调用已被移除的 CombatLogGetCurrentEventInfo），
--! 玩家实测「主帧事件=17 取值出错=17 取错信息=attempt to call a nil value」就是这个 bug。
local shieldCastAt = 0
local pendingShield = nil   -- { at = } 盾已施放但还没定位到目标，等 UNIT_AURA 补
--! 同一次施法会按多个 token 各派发一次（玩家实测一次盾收到 player / target / targettarget
--! 三条，`盾17=3` 而实际只放了一个盾）。按 castGUID 去重，否则一次施法重画三遍，
--! 而且不同 token 的 `xxx.."target"` 可能指向不同的人，会写错目标。
local seenCast = {}

--! 到期必须主动重画一次。绘制层扫秒走完只会把冷却环抹掉，**图标本身要等下一次同步才隐藏**，
--! 而战斗中并没有稳定事件来触发它 —— 玩家实测「倒计时转完就挂成一个不消失的红块」。
local function WS_Repaint(guid)
    if guid and F.HandleUnitButton and SimpleSyncButton then
        F.HandleUnitButton("guid", guid, SimpleSyncButton)
    end
end

local function WS_Write(tgtGUID, tgtName, alias)
    local dur = CLEU_DURATION[alias] or CLEU_FALLBACK_EXP
    local entry = { exp = GetTime() + dur, dur = dur }
    local wrote = false
    if tgtGUID and F.IsValueNonSecret(tgtGUID) then
        local rec = CLEU_BY_GUID[tgtGUID]
        if not rec then rec = {}; CLEU_BY_GUID[tgtGUID] = rec end
        rec[alias] = entry
        wrote = true
    end
    if tgtName and F.IsValueNonSecret(tgtName) then
        local rec = CLEU_BY_NAME[tgtName]
        if not rec then rec = {}; CLEU_BY_NAME[tgtName] = rec end
        rec[alias] = entry
        wrote = true
    end
    if wrote and tgtGUID and F.IsValueNonSecret(tgtGUID) then
        -- 到期后 0.05 秒再画：那时 CLEU_Lookup 会发现条目过期并删掉，进而隐藏图标。
        C_Timer.After(dur + 0.05, function() WS_Repaint(tgtGUID) end)
    end
    return wrote, tgtGUID
end

--! ⭐⭐ 真言术：盾不止一个 ID —— 每个等级一个（17 / 592 / 600 / 3747 / 6065 / 6066 /
--! 10898 / 10899 / 10900 / 10901 …），虚弱灵魂同理。只认 17 的话，满级牧师放的盾一律
--! 抓不到。所以按**法术身份**认，不按 ID 认：同一法术的各个等级，名字和图标完全一样。
--! 判定顺序：追踪表里直接有 → 名字相同 → 图标相同。认出来之后，身份统一折算成追踪表里
--! 的那个 key，写入时再用 CLEU_ALIAS 换成虚弱灵魂，所以画图那一端永远只认 6788。
local spellRefCache = {}   -- [id] = { name =, icon = }
local twinCache = {}       -- [spellId] = 追踪表里的 key / false = 认不出

local function SpellRef(id)
    local r = spellRefCache[id]
    if r then return r end
    r = {}
    pcall(function()
        if C_Spell and C_Spell.GetSpellName then r.name = C_Spell.GetSpellName(id) end
        r.icon = GetSpellTexture(id)
    end)
    spellRefCache[id] = r
    return r
end

local function WS_IsTracked(spellId)
    if CLEU_WATCH[spellId] then return spellId end
    local cached = twinCache[spellId]
    if cached ~= nil then return cached or nil end
    local ref = SpellRef(spellId)
    local hit
    for id in pairs(CLEU_WATCH) do
        local r = SpellRef(id)
        if (ref.name and r.name and ref.name == r.name)
            or (ref.icon and r.icon and ref.icon == r.icon) then
            hit = id
            break
        end
    end
    twinCache[spellId] = hit or false
    return hit
end

local function WS_OnCast(unit, castGUID, spellId)
    CLEU_STAT.scEvents = CLEU_STAT.scEvents + 1
    -- 去重（castGUID 读不到就跳过去重，宁可重复也不要漏）
    if castGUID ~= nil and F.IsValueNonSecret(castGUID) then
        local now = GetTime()
        local prev = seenCast[castGUID]
        if prev and now - prev < 5 then return end
        seenCast[castGUID] = now
        -- 顺手清掉旧键，别让表无限长大
        if CLEU_STAT.scEvents % 20 == 0 then
            for k, t in pairs(seenCast) do
                if now - t > 5 then seenCast[k] = nil end
            end
        end
    end
    if not F.IsValueNonSecret(spellId) or spellId == nil then
        CLEU_STAT.scSecret = CLEU_STAT.scSecret + 1
        return
    end

    local tracked = WS_IsTracked(spellId)
    local alias = tracked and (CLEU_ALIAS[tracked] or tracked)
    local tgt, tgtOk, resolved = "?", true, false

    if alias then
        CLEU_STAT.hits = CLEU_STAT.hits + 1
        if tracked ~= spellId then
            -- 记下「哪个等级的盾被认成了哪个」，方便核对高等级盾有没有被抓住
            local t = CLEU_STAT.twin[spellId]
            if not t then t = { to = tracked, n = 0 }; CLEU_STAT.twin[spellId] = t end
            t.n = t.n + 1
        end
        shieldCastAt = GetTime()
        --! 盾是瞬发，施法成功后施法者的目标基本没变，直接读它最快最准。
        --! `partyNtarget` / `raidNtarget` 都是合法 unit token。
        local tok = tostring(unit) .. "target"
        local tgtGUID, tgtName
        local ok = pcall(function()
            if UnitExists(tok) and UnitIsPlayer(tok) and UnitIsFriend("player", tok) then
                tgtGUID, tgtName = UnitGUID(tok), UnitName(tok)
            end
            local n = UnitName(tok)
            if n then tgt = n end
        end)
        if not ok then tgtOk = false end
        if tgtGUID or tgtName then
            local wrote, g = WS_Write(tgtGUID, tgtName, alias)
            if wrote then
                CLEU_STAT.hit = CLEU_STAT.hit + 1
                resolved = true
                if F.HandleUnitButton and SimpleSyncButton and g then
                    F.HandleUnitButton("guid", g, SimpleSyncButton)
                end
            end
        end
        --! 目标读不出来（切成怪、或名字加密）就挂起，等 0.4 秒内的 UNIT_AURA 定人。
        if not resolved then pendingShield = { at = shieldCastAt, alias = alias } end
    end

    local n = CLEU_STAT.scN + 1
    CLEU_STAT.scN = n
    CLEU_STAT.scSamples[(n % 8) + 1] = string.format("%s→%d%s→%s%s", tostring(unit), spellId,
        (alias and tracked ~= spellId) and ("=" .. tostring(tracked)) or "",
        tgtOk and tostring(tgt) or "读不到", resolved and "✓" or (alias and "…" or ""))
end

--! UNIT_AURA 的 payload 加密，但**事件本身照发**，第一个参数（哪个单位）可读。
--! 盾应用的一瞬间，目标身上必然触发一次 UNIT_AURA —— 这是定位「谁中了盾」的第二个证据，
--! 比读施法者 target 更硬（不依赖目标有没有被切走）。
local function WS_OnAura(unitToken)
    CLEU_STAT.auEvents = CLEU_STAT.auEvents + 1
    local n = CLEU_STAT.auN + 1
    CLEU_STAT.auN = n
    local mark = ""
    if GetTime() - shieldCastAt <= 0.4 then
        mark = "*"
        if pendingShield and type(unitToken) == "string" then
            local ok, guid, name = pcall(function()
                if UnitExists(unitToken) and UnitIsPlayer(unitToken)
                    and UnitIsFriend("player", unitToken) then
                    return UnitGUID(unitToken), UnitName(unitToken)
                end
            end)
            if ok and (guid or name) then
                local wrote, g = WS_Write(guid, name, pendingShield.alias or 6788)
                if wrote then
                    CLEU_STAT.hit = CLEU_STAT.hit + 1
                    pendingShield = nil
                    if F.HandleUnitButton and SimpleSyncButton and g then
                        F.HandleUnitButton("guid", g, SimpleSyncButton)
                    end
                end
            end
        end
    end
    CLEU_STAT.auSamples[(n % 8) + 1] = tostring(unitToken) .. mark
end

--! 脱战兜底：战斗中所有定时器万一被吞，出战斗一定补一次重画并把过期条目清干净，
--! 免得残留一个「秒数已经没了但图标还在」的块。
local function WS_RepaintAll()
    local now = GetTime()
    for guid in pairs(CLEU_BY_GUID) do WS_Repaint(guid) end
    for name, rec in pairs(CLEU_BY_NAME) do
        for id, e in pairs(rec) do
            if e.exp <= now then rec[id] = nil end
        end
        if next(rec) == nil then CLEU_BY_NAME[name] = nil end
    end
end

local function CLEU_OnEvent(self, event, ...)
    if event == "UNIT_SPELLCAST_SUCCEEDED" then return WS_OnCast(...) end
    if event == "UNIT_AURA" then return WS_OnAura(...) end
    if event == "PLAYER_REGEN_ENABLED" then return WS_RepaintAll() end
end

CLEU_Rebuild = function()
    --! 引擎模式下不走自绘追迹：这套事件只服务自绘帧，注册了也只会白跑回调
    if not SIMPLE_MODE then return end
    if cleuBuilding then return end
    cleuBuilding = true
    local list = cachedConfigs
    if not list then
        --! 布局还没就绪时**不能**让 RefreshCachedConfigs 把空表缓存下来，否则之后
        --! 所有 `cachedConfigs or RefreshCachedConfigs()` 都拿到那个空表。等第一次同步。
        local layout = Cell.vars.currentLayoutTable
        if not (layout and layout.indicators) then
            cleuBuilding = false
            return
        end
        list = RefreshCachedConfigs()
    end
    local watch = {}
    for i = 1, #list do
        local cfg = list[i]
        if cfg["playerCastDebuff"] == true and cfg.auraType == "debuff" then
            local spellMap = BuildSpellMap(cfg.auras)
            if next(spellMap) then
                for id in pairs(spellMap) do watch[id] = true end
            else
                for id in pairs(CLEU_DEFAULT_TRACK) do watch[id] = true end
            end
        end
    end
    -- 追 6788 就顺手追 17：alias 的来源要先被看见。
    if watch[6788] then watch[17] = true end
    CLEU_WATCH = watch
    twinCache = {}

    local want = next(watch) ~= nil
    if not cleuFrame then
        cleuFrame = CreateFrame("Frame")
        cleuFrame:SetScript("OnEvent", CLEU_OnEvent)
    end
    local EVENTS = { "UNIT_SPELLCAST_SUCCEEDED", "UNIT_AURA", "PLAYER_REGEN_ENABLED" }
    if want and not cleuOn then
        for i = 1, #EVENTS do
            pcall(cleuFrame.RegisterEvent, cleuFrame, EVENTS[i])
        end
        cleuOn = true
    elseif not want and cleuOn then
        for i = 1, #EVENTS do
            pcall(cleuFrame.UnregisterEvent, cleuFrame, EVENTS[i])
        end
        cleuOn = false
    end
    cleuBuilding = false
end
CLEU_Rebuild()

--! 出问题时看一眼：/run Cell.funcs.WSReport()
function Cell.funcs.WSReport()
    local watchN = 0
    for _ in pairs(CLEU_WATCH) do watchN = watchN + 1 end
    local units = 0
    for _ in pairs(CLEU_BY_GUID) do units = units + 1 end
    for _ in pairs(CLEU_BY_NAME) do units = units + 1 end
    local combat = false
    pcall(function() combat = (InCombatLockdown() and true or false) end)
    local elapsed = 0
    if CLEU_STAT.startedAt > 0 then elapsed = GetTime() - CLEU_STAT.startedAt end

    -- 注册真伪：cleuOn 只是我们记的开关，注册有没有成功要问帧本身。
    local regCast, regAura = "?", "?"
    pcall(function() regCast = tostring(cleuFrame:IsEventRegistered("UNIT_SPELLCAST_SUCCEEDED")) end)
    pcall(function() regAura = tostring(cleuFrame:IsEventRegistered("UNIT_AURA")) end)
    F.Print(string.format("[WS] 开关=%s 战斗=%s 采样=%.1f秒 关注法术=%d",
        tostring(cleuOn == true), tostring(combat), elapsed, watchN))
    F.Print(string.format("[WS] 注册 施法=%s 光环=%s｜施法事件=%d 认作追踪法术=%d 法术号读不到=%d",
        regCast, regAura, CLEU_STAT.scEvents, CLEU_STAT.hits, CLEU_STAT.scSecret))
    -- 非直连 ID（别的等级的盾）被认成哪个追踪法术：这一行空着说明没遇到高等级法术。
    local twin = {}
    for id, t in pairs(CLEU_STAT.twin) do
        twin[#twin + 1] = string.format("%d=%d×%d", id, t.to, t.n)
    end
    if #twin > 0 then
        F.Print("[WS] 别名认出：" .. table.concat(twin, " "))
    end
    F.Print(string.format("[WS] 命中=%d 在册单位=%d", CLEU_STAT.hit, units))

    local sc = {}
    for i = 1, 8 do
        if CLEU_STAT.scSamples[i] then sc[#sc + 1] = CLEU_STAT.scSamples[i] end
    end
    F.Print("[WS] 施法样本：" .. (#sc > 0 and table.concat(sc, " ") or "（空）"))

    F.Print(string.format("[WS] UNIT_AURA 事件=%d（* = 盾施法后 0.4 秒内）", CLEU_STAT.auEvents))
    local au = {}
    for i = 1, 8 do
        if CLEU_STAT.auSamples[i] then au[#au + 1] = CLEU_STAT.auSamples[i] end
    end
    F.Print("[WS] aura单位：" .. (#au > 0 and table.concat(au, " ") or "（空）"))

    local now = GetTime()
    for guid, rec in pairs(CLEU_BY_GUID) do
        local parts = {}
        for id, e in pairs(rec) do
            parts[#parts + 1] = string.format("%d(%.1fs)", id, e.exp - now)
        end
        F.Print(string.format("[WS] 在册 %s → %s", tostring((Cell.vars.guids or {})[guid] or guid),
            table.concat(parts, " ")))
    end
    for name, rec in pairs(CLEU_BY_NAME) do
        local parts = {}
        for id, e in pairs(rec) do
            parts[#parts + 1] = string.format("%d(%.1fs)", id, e.exp - now)
        end
        F.Print(string.format("[WS] 在册(名) %s → %s", tostring(name), table.concat(parts, " ")))
    end
end

--! 测之前先清一下，这一轮的数字才干净：/run Cell.funcs.WSReset()
function Cell.funcs.WSReset()
    CLEU_STAT.hit, CLEU_STAT.hits = 0, 0
    CLEU_STAT.twin = {}
    CLEU_STAT.scEvents, CLEU_STAT.scShield, CLEU_STAT.scSecret = 0, 0, 0
    CLEU_STAT.scN, CLEU_STAT.scSamples = 0, {}
    CLEU_STAT.auEvents, CLEU_STAT.auN, CLEU_STAT.auSamples = 0, 0, {}
    CLEU_STAT.startedAt = GetTime()
    pendingShield = nil
    F.Print("[WS] 诊断计数已清零（开始计时）")
end

--! 不想翻设置面板时也可以直接开：
--!   /run Cell.funcs.SetCombatTrack("indicator2", true)
function Cell.funcs.SetCombatTrack(indicatorName, on)
    if type(indicatorName) ~= "string" then return end
    local n = 0
    local layout = Cell.vars.currentLayoutTable
    if layout and layout.indicators then
        for _, t in ipairs(layout.indicators) do
            if t.indicatorName == indicatorName then
                t["playerCastDebuff"] = on and true or nil
                n = n + 1
            end
        end
    end
    cachedConfigs = nil
    if I.RefreshCustomIndicatorFrames then I.RefreshCustomIndicatorFrames(indicatorName, true) end
    local led = "关"
    if on then led = "开" end
    F.Print(string.format("[WS] %s 的「战斗中也显示」= %s（改了 %d 处）", indicatorName, led, n))
end

local function SimpleMatch(unitButton, cfg)
    local bd = F.BD(unitButton)
    local wanted = BuildSpellMap(cfg.auras)
    local isDebuff = (cfg.auraType == "debuff")
    local unit = ResolveUnit(unitButton)

    --! 勾了「战斗中也显示」且此刻光环被整体加密（战斗中）：缓存是进战斗那一刻的快照、
    --! 战斗里根本不会更新，拿它画就会出现「盾早破了块还挂着」。这时**只认战斗日志**。
    if isDebuff and cfg["playerCastDebuff"] == true then
        if not next(wanted) then wanted = { [6788] = true } end
        local locked = false
        pcall(function()
            if C_Secrets and C_Secrets.ShouldAurasBeSecret then
                locked = (C_Secrets.ShouldAurasBeSecret() == true)
            end
        end)
        if locked then
            return CLEU_Lookup(unit, wanted, cfg.castBy)
        end
    end

    local cache = isDebuff and bd._debuffs_cache or bd._buffs_cache
    if type(cache) == "table" then
        for _, aura in next, cache do
            local id, hit = SimpleAuraHit(aura, wanted, cfg.castBy)
            if id then return id, hit end
        end
    end

    -- 换单位的第一帧缓存可能还没建好，直接问一次客户端兜底。
    if type(unit) == "string" and C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
        local filter = isDebuff and "HARMFUL" or "HELPFUL"
        for i = 1, 40 do
            local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, unit, i, filter)
            if not ok or not aura then break end
            local id, hit = SimpleAuraHit(aura, wanted, cfg.castBy)
            if id then return id, hit end
        end
    end

    --! 曾经在这里试过 C_UnitAuras.GetUnitAuraBySpellID（WA 在 12.1 的绕过），实测本客户端
    --! 战斗内对任何法术都返回 nil（连 30 分钟的真言术：韧都是 nil），已删。战斗内只走上面的
    --! CLEU 追迹 —— 那条路的 spellId 是日志里的真实 id，比任何过滤条件都准。
    return nil
end

-- 只负责「喂数据」：把匹配到的光环内容（图标 / 剩余时间 / 层数 / 文字）送进
-- 引擎 init 建好的那些元素里。视觉样式一概不碰。
local SimpleHideIndicator -- 前向声明：引擎模式分支要先把自绘帧收掉

-- 某个指示器不再走引擎时，必须把容器收回池子：容器一旦 SetUnit 就会被引擎自己
-- 持续刷新，光把自绘帧藏起来，屏幕上那块像素还在（取消勾选也不消失）。
local function ReleaseEngineContainer(unitButton, indicatorName)
    local map = stateByButton[unitButton]
    local st = map and map[indicatorName]
    if not (st and st.container) then return end
    if InCombatLockdown and InCombatLockdown() then
        pcall(function()
            st.container:Hide()
            if st.container.SetEnabled then st.container:SetEnabled(false) end
        end)
        st.boundUnit = nil
        return
    end
    DestroyContainer(st)
end

--! 「战斗中也显示」勾过的指示器，原生那块要收起（它只能靠光环缓存，战斗里缓存停更，
--! 留着会多画一块假的/卡住不消失）。记一笔，取消勾选时再放回去。
local legacyHidden = setmetatable({}, { __mode = "k" })

local function SimpleUpdate(unitButton, cfg)
    --! 战斗路线 = 战斗日志追迹（见下面 CLEU_* 那段），**不再**用 AuraContainer 的候选过滤：
    --! 引擎只能按「是不是玩家施放」这类粗条件筛（自律、敌方玩家的减益全都能过），
    --! 精确到具体法术它做不到 —— 玩家要的恰恰是精确。
    local combatTrack = (cfg["playerCastDebuff"] == true and cfg.auraType == "debuff")
    local lh = legacyHidden[unitButton]
    local iname = cfg.indicatorName
    if combatTrack then
        HideLegacy(unitButton, iname)
        if iname then
            lh = lh or {}
            legacyHidden[unitButton] = lh
            lh[iname] = true
        end
    else
        ReleaseEngineContainer(unitButton, iname)
        if iname and lh and lh[iname] then
            lh[iname] = nil
            ShowLegacy(unitButton, iname)
        end
    end
    local f = SimpleEnsure(unitButton, cfg)
    local t = cfg.type
    local id, aura = SimpleMatch(unitButton, cfg)
    if id == nil then
        f:Hide()
        return
    end

    if t == "icon" or t == "icons" then
        local icon = f._simpleIcon
        if icon and icon.SetTexture then
            local tex = (aura and aura.icon) or GetSpellTexture(id)
            pcall(icon.SetTexture, icon, tex or "Interface\\Icons\\INV_Misc_QuestionMark")
        end
    elseif t == "text" then
        local fs = f._simpleStackFS
        local name = aura and aura.name
        if fs and fs.SetText and name ~= nil and F.IsValueNonSecret(name) then
            pcall(fs.SetText, fs, name)
        end
        f:Show()
        return
    end

    -- 剩余时间：方块 / 图标 / 条共用，喂给引擎建好的 cooldown 或状态条。
    local anim = f._simpleAnim
    if anim and aura then
        if type(anim.SetCooldown) == "function" then
            local exp, dur = aura.expirationTime, aura.duration
            local okCd = false
            if exp ~= nil and dur ~= nil then
                okCd = pcall(anim.SetCooldown, anim, exp - dur, dur)
            end
            if not okCd then pcall(anim.Clear, anim) end
        end
    end

    -- 层数
    local stackFS = f._simpleStackFS
    if stackFS and stackFS.SetText then
        local n = aura and aura.applications
        if n ~= nil and F.IsValueNonSecret(n) and n > 1 then
            pcall(stackFS.SetText, stackFS, tostring(n))
        else
            pcall(stackFS.SetText, stackFS, "")
        end
    end

    f:Show()
end

-- 取消勾选后必须立刻消失：同步只遍历「当前启用」的配置，以前没有任何代码去碰那些
-- 已经从配置里消失的帧，所以红块要等 /reload 才没。
SimpleHideIndicator = function(unitButton, indicatorName)
    local map = simpleByButton[unitButton]
    if not map then return end
    -- 帧按「名字 + 配置签名」存（同一个指示器换类型会留下新旧两个 key），
    -- 所以按前缀收，不能只查名字。
    local prefix = indicatorName .. "\1"
    for key, f in pairs(map) do
        if key:sub(1, #prefix) == prefix then
            f:Hide()
        end
    end
end

function SimpleSyncButton(unitButton)
    local list = cachedConfigs or RefreshCachedConfigs()
    local seen
    for i = 1, #list do
        local cfg = list[i]
        if cfg.indicatorName then
            seen = seen or {}
            seen[SimpleKey(cfg)] = true
        end
        SimpleUpdate(unitButton, cfg)
        HideLegacy(unitButton, cfg.indicatorName)
    end
    -- 收尾：这一轮没配置的帧说明已被取消勾选/删除，当场隐藏（原来会一直留在屏幕上
    -- 直到重载）。
    local map = simpleByButton[unitButton]
    if map then
        for name, f in pairs(map) do
            if not (seen and seen[name]) then
                f:Hide()
            end
        end
    end
end

local simpleDriver = CreateFrame("Frame")
simpleDriver:RegisterEvent("UNIT_AURA")
simpleDriver:RegisterEvent("GROUP_ROSTER_UPDATE")
simpleDriver:RegisterEvent("PLAYER_ENTERING_WORLD")
simpleDriver:RegisterEvent("PLAYER_REGEN_ENABLED")

--! 40 人团里 UNIT_AURA 每秒几十上百次。以前每个事件都会 IterateAllUnitButtons 走一遍
--! 全部框体，还各自建一个 C_Timer.After(0) 闭包 —— 一个自定义指示器都没有的时候也在跑，
--! 是纯粹的浪费（反馈里 40 人副本 Cell 12% CPU 的一部分就在这里）。
--! 现在两层收敛：
--!   1. 没有自定义指示器配置时，事件进来直接返回，什么都不做；
--!   2. 同一帧内的多次事件合并成一次 apply，且只处理被点名的那几个单位。
local applyQueued = false
local pendingUnits = {}
local pendingAll = false

local function ApplyQueued()
    applyQueued = false
    local units, all = pendingUnits, pendingAll
    pendingUnits, pendingAll = {}, false
    if not SIMPLE_MODE then return end
    if all or next(units) == nil then
        F.IterateAllUnitButtons(function(b)
            if F.BD(b)._indicatorsReady then SimpleSyncButton(b) end
        end, true)
        return
    end
    F.IterateAllUnitButtons(function(b)
        if F.BD(b)._indicatorsReady and units[ResolveUnit(b)] then SimpleSyncButton(b) end
    end, true)
end

local function QueueApply(unit)
    if type(unit) == "string" then
        pendingUnits[unit] = true
    else
        pendingAll = true
    end
    if applyQueued then return end
    applyQueued = true
    -- Cell 的框体缓存也在 UNIT_AURA 里刷新，延后一帧保证读到的是新数据。
    C_Timer.After(0, ApplyQueued)
end

simpleDriver:SetScript("OnEvent", function(_, event, unit)
    if not SIMPLE_MODE then return end
    if not cachedConfigs then RefreshCachedConfigs() end
    --! 没有自定义指示器时这条热路径不该有任何开销（配置变化会由
    --! I.RefreshCustomIndicatorFrames / RefreshAllCustomAuraDisplays 置空缓存）。
    if not cachedConfigs or #cachedConfigs == 0 then return end
    if event == "UNIT_AURA" then
        if type(unit) == "string" then QueueApply(unit) end
    else
        QueueApply(nil)
    end
end)

local function SyncButton(unitButton, allowCreate)
    if not unitButton or not F.BD(unitButton)._indicatorsReady then return end
    if SIMPLE_MODE then
        SimpleSyncButton(unitButton)
        return
    end
    --! 没有单位（Cell 预建的隐藏框体 / 队友刚离队）：不建、不排队，已建的容器收回池子，
    --! 否则那块像素会留在原位继续显示旧内容。
    local bindUnit = ResolveUnit(unitButton)
    if not bindUnit or not UnitExists(bindUnit) then
        local staleMap = stateByButton[unitButton]
        if staleMap then
            for name, st in pairs(staleMap) do
                if st.container then ReleaseEngineContainer(unitButton, name) end
            end
        end
        return
    end
    -- Cache-aware like PumpBuildQueue above -- this runs once per button on
    -- every roster reshuffle, and the config only changes when the layout does.
    local list = cachedConfigs or RefreshCachedConfigs()
    if allowCreate == nil then
        allowCreate = true
    end

    local seen = {}
    local needsBuild = false
    for i = 1, #list do
        local cfg = list[i]
        local name = cfg.indicatorName
        seen[name] = true
        if EnsureIndicatorContainer(unitButton, cfg, false) then
            DriveContainer(unitButton, cfg, true)
        else
            needsBuild = true
        end
    end

    if needsBuild and allowCreate then
        EnqueueBuild(unitButton)
    end

    local map = stateByButton[unitButton]
    if map then
        for name, st in pairs(map) do
            if not seen[name] then
                if not InCombatLockdown() then
                    DestroyContainer(st)
                elseif st.container then
                    st.container:Hide()
                end
                ShowLegacy(unitButton, name)
                local ind = F.BD(unitButton).indicators and F.BD(unitButton).indicators[name]
                if ind and (ind.indicatorType == "color" or ind.indicatorType == "border"
                    or ind.indicatorType == "glow" or ind.indicatorType == "overlay"
                    or ind.indicatorType == "texture") then
                    ind:Hide()
                end
            end
        end
    end
end

function I.ShouldSkipLegacyCustom(indicatorTable)
    if not ProbeSupported() or not indicatorTable then
        return false
    end
    if IsSupportedCustomCfg(indicatorTable) then
        return true
    end
    if indicatorTable.name == "Healers" then
        return false
    end
    return SUPPORTED_TYPES[indicatorTable.type] and true or false
end

function I.CustomAuraDisplayActive()
    return ProbeSupported()
end

function I.SyncCustomAuraDisplays(unitButton)
    if not SUPPORTED then return end
    SyncButton(unitButton, true)
end

function I.UpdateCustomAuraDisplays(unitButton)
    if not SUPPORTED then return end
    SyncButton(unitButton, true)
end

-- 设置面板里勾选/取消自定义指示器要当场生效（用户实测：勾了要 /reload 才出现，
-- 取消了要 /reload 才消失）。原因不在数据层——配置本来就写进了布局表——而是这一层
-- 只在下一次光环事件/重载时才重建，勾选这个动作本身没有触发它。
function I.RefreshCustomIndicatorFrames(indicatorName, enabled)
    if not SUPPORTED or type(indicatorName) ~= "string" then return end
    if not indicatorName:find("^indicator") then return end
    cachedConfigs = nil

    if not SIMPLE_MODE then
        F.IterateAllUnitButtons(function(b)
            SyncButton(b, true)
        end, true)
        return
    end

    --! 总是重建：取消勾选时也要把 CLEU 追迹集里这个指示器的法术摘掉（否则白占一个监听）。
    local list = RefreshCachedConfigs()
    F.IterateAllUnitButtons(function(b)
        if not F.BD(b)._indicatorsReady then return end
        if not enabled then
            SimpleHideIndicator(b, indicatorName)
            return
        end
        for i = 1, #list do
            local cfg = list[i]
            if cfg.indicatorName == indicatorName then
                SimpleUpdate(b, cfg)
                --! 战斗追迹的指示器由 SimpleUpdate 自己收原生那块（它还要能放回来）；
                --! 其它指示器沿用老规矩：勾上就用自绘，别让原生再画一遍。
                if cfg["playerCastDebuff"] ~= true then HideLegacy(b, indicatorName) end
                break
            end
        end
    end, true)
end

-- spreads the restyle over a few buttons per frame to avoid tripping
-- WoW's "script ran too long" limit on a full raid
local syncGeneration = 0
local function ChunkedSyncAllButtons()
    syncGeneration = syncGeneration + 1
    local generation = syncGeneration
    local queue = {}
    local queued = {}
    F.IterateAllUnitButtons(function(b)
        if b and not queued[b] then
            queued[b] = true
            queue[#queue + 1] = b
        end
    end, true)
    if #queue == 0 then return end
    local idx = 1
    local function step()
        if generation ~= syncGeneration then return end
        local budget = 4
        local deadline = debugprofilestop() + 2
        while budget > 0 and idx <= #queue do
            SyncButton(queue[idx], true)
            idx = idx + 1
            budget = budget - 1
            if debugprofilestop() >= deadline then break end
        end
        if idx <= #queue then
            C_Timer.After(0, step)
        end
    end
    step()
end

function I.RefreshAllCustomAuraDisplays()
    if not SUPPORTED then return end
    cachedConfigs = nil
    ChunkedSyncAllButtons()
end

local function RebuildAllCustomAuraDisplays()
    if not SUPPORTED then return end
    cachedConfigs = nil
    F.IterateAllUnitButtons(function(b)
        local map = stateByButton[b]
        if map then
            for _, st in pairs(map) do
                DestroyContainer(st)
            end
        end
        EnqueueBuild(b)
    end, true)
end

local durationBarBumpTimer
local colorsBumpTimer

if SUPPORTED then
    Cell.RegisterCallback("UpdateIndicators", "CustomAuraDisplay_UpdateIndicators", function(layout, indicatorName, setting, value, reason)
        if reason == "switch" then return end -- UpdateLayout already queues this refresh.
        if not layout or not indicatorName or not tostring(indicatorName):find("^indicator") then
            if not layout or not indicatorName then
                C_Timer.After(0, I.RefreshAllCustomAuraDisplays)
            end
            return
        end
        -- Checkbox widgets ("checkbutton4:durationBar" etc.) fire the event with the literal
        -- string "checkbutton" as `setting` and the REAL field name as the next argument
        -- (`value`) instead -- unlike every other widget type, which fires the real field name
        -- directly as `setting`. Normalize so the checks below work either way.
        local realSetting = setting
        if setting == "checkbutton" and (value == "durationBar" or value == "durationBarReverse") then
            realSetting = value
        end
        if setting == "auras" then
            -- bump a per-indicator counter so MakeParkKey sees a real, stable change and forces a
            -- rebuild (picking up the new color) -- only on an actual edit, never spontaneously
            local layoutTable = Cell.vars.currentLayoutTable
            local indicators = layoutTable and layoutTable.indicators
            if indicators then
                for i = 1, #indicators do
                    if indicators[i].indicatorName == indicatorName then
                        indicators[i]._auraColorGen = (indicators[i]._auraColorGen or 0) + 1
                        break
                    end
                end
            end
        elseif realSetting == "durationBar" or realSetting == "durationBarReverse" or realSetting == "color" or realSetting == "glowStyle" then
            -- Debounced: the color picker fires on every drag tick, and this used to bump
            -- (and rebuild) on every single one of those -- fast enough to trip the
            -- rebuild-loop circuit breaker while just dragging the color slider. Wait for
            -- things to settle, then bump once and refresh once.
            if durationBarBumpTimer then
                durationBarBumpTimer:Cancel()
            end
            durationBarBumpTimer = C_Timer.NewTimer(0.4, function()
                durationBarBumpTimer = nil
                local layoutTable = Cell.vars.currentLayoutTable
                local indicators = layoutTable and layoutTable.indicators
                if indicators then
                    for i = 1, #indicators do
                        if indicators[i].indicatorName == indicatorName then
                            indicators[i]._durationBarGen = (indicators[i]._durationBarGen or 0) + 1
                            break
                        end
                    end
                end
                I.RefreshAllCustomAuraDisplays()
            end)
        elseif setting == "colors" then
            -- Same drag-tick rebuild-storm risk as the Duration Bar color above -- the "colors"
            -- color pickers (Normal/Border/Background) fire on every drag tick too. Debounced
            -- the same way, into its own counter.
            if colorsBumpTimer then
                colorsBumpTimer:Cancel()
            end
            colorsBumpTimer = C_Timer.NewTimer(0.4, function()
                colorsBumpTimer = nil
                local layoutTable = Cell.vars.currentLayoutTable
                local indicators = layoutTable and layoutTable.indicators
                if indicators then
                    for i = 1, #indicators do
                        if indicators[i].indicatorName == indicatorName then
                            indicators[i]._colorsGen = (indicators[i]._colorsGen or 0) + 1
                            break
                        end
                    end
                end
                I.RefreshAllCustomAuraDisplays()
            end)
        end
        if setting == "create" or setting == "remove"
            or setting == "auras" or setting == "position" or setting == "size"
            or setting == "num" or setting == "numPerLine" or setting == "orientation"
            or setting == "spacing" or setting == "castBy" or setting == "enabled"
            or setting == "frameLevel" or setting == "showAnimation" or setting == "animationStyle"
            or setting == "showDuration" or setting == "showStack" or setting == "showTooltip"
            or setting == "checkbutton" or setting == "font"
            or setting == "type" or setting == "auraType"
            or setting == "colors" or setting == "anchor" or setting == "thickness"
            or setting == "glowOptions" or setting == "texture" or setting == "fadeOut"
            or setting == "smooth" or setting == "maxValue" or setting == "duration"
            or setting == "stack" or setting == "barOrientation" then
            C_Timer.After(0, I.RefreshAllCustomAuraDisplays)
        end
    end)

    --! 同布局名的切档不重扫（理由同 CombatAuraDisplay）：布局没变，刷新结果不变。
    local customAuraAppliedLayout
    Cell.RegisterCallback("UpdateLayout", "CustomAuraDisplay_UpdateLayout", function(layout, which, reason)
        if not which and reason == "switch" and customAuraAppliedLayout == layout then
            return
        end
        if not which then customAuraAppliedLayout = layout end
        C_Timer.After(0, I.RefreshAllCustomAuraDisplays)
    end)

    Cell.RegisterCallback("UpdateAppearance", "CustomAuraDisplay_UpdateAppearance", function(which)
        if which == nil or which == "icon" or which == "reset" then
            C_Timer.After(0, I.RefreshAllCustomAuraDisplays)
        end
    end)

    local boot = CreateFrame("Frame")
    boot:RegisterEvent("PLAYER_ENTERING_WORLD")
    boot:RegisterEvent("PLAYER_REGEN_DISABLED")
    boot:RegisterEvent("PLAYER_REGEN_ENABLED")
    boot:SetScript("OnEvent", function(_, event)
        if event == "PLAYER_ENTERING_WORLD" then
            C_Timer.After(0.5, I.RefreshAllCustomAuraDisplays)
            return
        end
        -- entering combat doesn't make anything stale -- only leaving does
        if event == "PLAYER_REGEN_DISABLED" then
            return
        end
        ChunkedSyncAllButtons()
    end)
end
