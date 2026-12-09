local _, Cell = ...
local F = Cell.funcs
local B = Cell.bFuncs
local P = Cell.pixelPerfectFuncs

local soloFrame = CreateFrame("Frame", "CellSoloFrame", Cell.frames.mainFrame, "SecureFrameTemplate")
Cell.frames.soloFrame = soloFrame
soloFrame:SetAllPoints(Cell.frames.mainFrame)

if not Cell.isRetail then
    -- debug: observe the driver's actual show/hide behavior
    soloFrame:HookScript("OnShow", function()
        F.Debug("|cff77bbffsoloFrame:|r OnShow InCombat="..tostring(InCombatLockdown()))
    end)
    soloFrame:HookScript("OnHide", function()
        F.Debug("|cff77bbffsoloFrame:|r OnHide InCombat="..tostring(InCombatLockdown()))
    end)
end

local playerButton = CreateFrame("Button", soloFrame:GetName().."Player", soloFrame, "CellUnitButtonTemplate")
-- playerButton.type = "main" -- layout setup
playerButton:SetAttribute("unit", "player")
playerButton:SetPoint("TOPLEFT")
playerButton:Show()
Cell.unitButtons.solo["player"] = playerButton

local petButton = CreateFrame("Button", soloFrame:GetName().."Pet", soloFrame, "CellUnitButtonTemplate")
-- petButton.type = "pet" -- layout setup
petButton:SetAttribute("unit", "pet")
-- Lets "Show Debuffs on Pet Frames" (Layouts -> Pet) gate this pet too.
petButton.isAnyGroupPet = true
Cell.unitButtons.solo["pet"] = petButton

local function SoloFrame_ApplyLayoutContent(layout, which)
    layout = CellDB["layouts"][layout]

    if not which or strfind(which, "size$") then
        local width, height = unpack(layout["main"]["size"])
        P.Size(playerButton, width, height)
        if layout["pet"]["sameSizeAsMain"] then
            P.Size(petButton, width, height)
        else
            P.Size(petButton, layout["pet"]["size"][1], layout["pet"]["size"][2])
        end
    end

    -- NOTE: SetOrientation BEFORE SetPowerSize
    if not which or which == "barOrientation" then
        B.SetOrientation(playerButton, layout["barOrientation"][1], layout["barOrientation"][2])
        B.SetOrientation(petButton, layout["barOrientation"][1], layout["barOrientation"][2])
    end

    if not which or strfind(which, "power$") or which == "barOrientation" or which == "powerFilter" then
        B.SetPowerSize(playerButton, layout["main"]["powerSize"])
        if layout["pet"]["sameSizeAsMain"] then
            B.SetPowerSize(petButton, layout["main"]["powerSize"])
        else
            B.SetPowerSize(petButton, layout["pet"]["powerSize"])
        end
    end

    if not which or which == "main-arrangement" or which == "pet-arrangement" then
        petButton:ClearAllPoints()
        local petSide = layout["pet"]["petSide"] or "right"
        local petSpacingX = layout["pet"]["sameArrangementAsMain"] and layout["main"]["spacingX"] or layout["pet"]["spacingX"]
        local petSpacingY = layout["pet"]["sameArrangementAsMain"] and layout["main"]["spacingY"] or layout["pet"]["spacingY"]
        local anchor = layout["main"]["anchor"]
        local v = anchor:find("^BOTTOM") and "BOTTOM" or "TOP"
        local h = anchor:find("LEFT$") and "LEFT" or "RIGHT"

        if layout["main"]["orientation"] == "vertical" then
            -- Pet on LEFT or RIGHT side of owner
            if petSide == "right" then
                petButton:SetPoint(v.."LEFT", playerButton, v.."RIGHT", P.Scale(petSpacingX), 0)
            else
                petButton:SetPoint(v.."RIGHT", playerButton, v.."LEFT", P.Scale(-petSpacingX), 0)
            end
        else
            -- Pet on TOP or BOTTOM of owner
            if petSide == "bottom" then
                petButton:SetPoint("TOP"..h, playerButton, "BOTTOM"..h, 0, P.Scale(-petSpacingY))
            else
                petButton:SetPoint("BOTTOM"..h, playerButton, "TOP"..h, 0, P.Scale(petSpacingY))
            end
        end
    end
end

local function SoloFrame_UpdateLayout(layout, which)
    -- visibility
    if Cell.isRetail then
        --! 与 PartyFrame/RaidFrame 同理：可见性走引擎条件驱动，退组/进组瞬间即时切换；
        --! 内容战斗中早退、脱战由延迟补跑统一刷新，也不再按 groupType 跳过铺设。
        local autoSwitch = Cell.vars.layoutAutoSwitch
        local soloLayoutHidden = type(autoSwitch) == "table" and autoSwitch["solo"] == "hide"
        if Cell.vars.isHidden or soloLayoutHidden then
            RegisterAttributeDriver(soloFrame, "state-visibility", "hide")
            return
        end

        RegisterAttributeDriver(soloFrame, "state-visibility", "[@raid1,exists] hide;[@party1,exists] hide;[group] hide;show")

        if InCombatLockdown() then
            return
        end
    else
        -- Classic: retired in favor of PartyFrame's showSolo (see PartyFrame.lua) -- kept hidden
        -- here rather than deleted, in case that approach needs to be reverted.
        RegisterAttributeDriver(soloFrame, "state-visibility", "hide")
        soloFrame:Hide()
        return
    end

    SoloFrame_ApplyLayoutContent(layout, which)

    if not which or which == "pet" then
        layout = CellDB["layouts"][layout]
        if layout["pet"]["soloEnabled"] then
            RegisterAttributeDriver(petButton, "state-visibility", "[nopet] hide; [vehicleui] hide; show")
        else
            UnregisterAttributeDriver(petButton, "state-visibility")
            petButton:Hide()
        end
    end
end
--! 幂等缓存：单人框体已经按这个布局名铺过就直接跳过（reason 由 F.UpdateLayout 传 "switch"）。
--! 缓存只在「脱战 + 正常返回」后写入：战斗中这里只会注册可见性驱动，内容没铺，
--! 不能记成已铺，否则脱战补跑会被跳过，外观就停在上一个布局上了。
local soloFrameAppliedLayout
Cell.RegisterCallback("UpdateLayout", "SoloFrame_UpdateLayout", function(layout, which, reason)
    local inCombat = InCombatLockdown()
    if not which and not inCombat and reason == "switch" and Cell.loaded
        and layout == soloFrameAppliedLayout then
        return
    end
    local ok, err = pcall(SoloFrame_UpdateLayout, layout, which)
    if not ok then
        error(err, 0)
    end
    if not which and not inCombat and Cell.loaded then
        soloFrameAppliedLayout = layout
    end
end)

-- local function SoloFrame_UpdateVisibility(which)
--     F.Debug("|cffff7fffUpdateVisibility:|r "..(which or "all"))

--     if not which or which == "solo" then
--         if CellDB["general"]["showSolo"] then
--             RegisterAttributeDriver(soloFrame, "state-visibility", "[@raid1,exists] hide;[@party1,exists] hide;[group] hide;show")
--         else
--             UnregisterAttributeDriver(soloFrame, "state-visibility")
--             soloFrame:Hide()
--         end
--     end
-- end
-- Cell.RegisterCallback("UpdateVisibility", "SoloFrame_UpdateVisibility", SoloFrame_UpdateVisibility)