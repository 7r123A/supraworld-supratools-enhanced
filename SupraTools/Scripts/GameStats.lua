local UEHelpers = require("UEHelpers")

-- Use the engine conversion so no version-specific native FText signature is needed.
local function FText(value)
    return UEHelpers.GetKismetTextLibrary():Conv_StringToText(value)
end

-- experimental, under construction

--[[
UE5.4+ needs FText AOB.

ue4ss/UE4SS_Signatures/FText_Constructor.lua:

function Register()
    return "40 53 57 48 83 EC 38 48 89 6C 24 ?? 48 8B FA 48 89 74 24 ?? 48 8B D9 33 F6 4C 89 74 24 30 ?? ?? ?? ?? ?? ?? ?? ?? 7F ?? E8 ?? ?? 00 00 48 8B F0"
end

function OnMatchFound(MatchAddress)
    return MatchAddress
end

]]

local searchRules = require("SearchRules")

local helpText = [[SupraTools (Alt+H opens the full menu)
F on map: fast travel     Middle mouse: free camera     Alt+N: fly
Alt+E: use object     Alt+G: grab     Alt+P: collect all
Alt+I: skip cutscene     Alt+F: refill suit
Alt+M: minimap     Alt+O: stats     Alt+B: beacons
Alt+K: protection     Alt+U: early-access walls]]

useStats = false

local VISIBLE = 4
local HIDDEN = 2

local statsWidget = FindObject("UserWidget", "StatsWidget")
local textBlock = FindObject("TextBlock", "StatsTextBlock")

local function FLinearColor(R,G,B,A) return {R=R,G=G,B=B,A=A} end
local function FSlateColor(R,G,B,A) return {SpecifiedColor=FLinearColor(R,G,B,A), ColorUseRule=0} end

local function setText(text)
    if textBlock and textBlock:IsValid() then
        textBlock:SetText(FText(text))
    end
end

local function getVisibility()
    if statsWidget and statsWidget:IsValid() then
        return statsWidget:GetVisibility() ~= HIDDEN
    end
end

local function setVisibility(visible)
    if statsWidget and statsWidget:IsValid() then
        statsWidget:SetVisibility(visible and VISIBLE or HIDDEN)
    end
end

local function showWidget() setVisibility(true) end
local function hideWidget() if not useStats then setVisibility(false) end end -- do not hide stats
local function toggleWidget() setVisibility(not getVisibility()) end

local function hasFTextConstructor()
    local library = UEHelpers.GetKismetTextLibrary()
    return library and library:IsValid()
end

local function setAlignment(slot, alignment)
    local b = 0

    local alignments = {
        center = {anchor = {0.5, 0.5}, align = {0.5, 0.5}, pos = {0, 0}},
        top = {anchor = {0.5, 0}, align = {0.5, 0}, pos = {0, b}},
        bottom = {anchor = {0.5, 1}, align = {0.5, 1}, pos = {0, -b}},
        topleft = {anchor = {0, 0}, align = {0, 0}, pos = {b, b}},
        topright = {anchor = {1, 0}, align = {1, 0}, pos = {-b, b}},
        bottomleft = {anchor = {0, 1}, align = {0, 1}, pos = {b, -b}},
        bottomright = {anchor = {1, 1}, align = {1, 1}, pos = {-b, -b}}
    }
    local a = alignments[alignment] or alignments.center
    slot:SetAnchors({Minimum = {X = a.anchor[1], Y = a.anchor[2]}, Maximum = {X = a.anchor[1], Y = a.anchor[2]}})
    slot:SetAlignment({X = a.align[1], Y = a.align[2]})
    slot:SetPosition({X = a.pos[1], Y = a.pos[2]})
end

local function createTextWidget()
    useStats = false
    if statsWidget and statsWidget:IsValid() then
        return
    end

    print("#### CREATING STATS ####")
    if not UnrealVersion:IsBelow(5, 4) and not hasFTextConstructor() then
        print("ERROR: KismetTextLibrary is not available")
        return
    end

    local gi = UEHelpers.GetGameInstance()
    local widget = StaticConstructObject(StaticFindObject("/Script/UMG.UserWidget"), gi, FName("StatsWidget"))
    widget.WidgetTree = StaticConstructObject(StaticFindObject("/Script/UMG.WidgetTree"), widget, FName("StatsSimpleTree"))

    local canvas = StaticConstructObject(StaticFindObject("/Script/UMG.CanvasPanel"), widget.WidgetTree, FName("StatsCanvas"))
    widget.WidgetTree.RootWidget = canvas

    local bg = StaticConstructObject(StaticFindObject("/Script/UMG.Border"), canvas, FName("StatsBG"))
    bg:SetBrushColor(FLinearColor(0,0,0,0.25))
    bg:SetPadding({Left = 15, Top = 10, Right = 15, Bottom = 10})

    local slot = canvas:AddChildToCanvas(bg)
    slot:SetAutoSize(true)
    setAlignment(slot, alignment or "topleft")

    local text = StaticConstructObject(StaticFindObject("/Script/UMG.TextBlock"), bg, FName("StatsTextBlock"))
    text.Font.Size = 24
    text:SetColorAndOpacity(FSlateColor(1,1,1,1))
    text:SetShadowOffset({X = 1, Y = 1})
    text:SetShadowColorAndOpacity(FLinearColor(0,0,0,0.5))
    text:SetText(FText('Hello World!'))
    text:SetVisibility(VISIBLE)
    textBlock = text
    bg:SetContent(text)

    bg:SetVisibility(VISIBLE)
    widget:SetVisibility(VISIBLE)

    widget:AddToViewport(99)

    statsWidget = widget

    print("stats created", statsWidget:GetFullName(), textBlock:GetFullName())
end

function SupraToolsHideLegacyHelp()
    useStats=false
    setVisibility(false)
end

local function toggleHelp()
    useStats = false
    setText(helpText)
    toggleWidget()
    if SupraSearchSetMenuOpen then SupraSearchSetMenuOpen(getVisibility()) end
end

function distance(p1, p2)
    local dx = p2.X - p1.X
    local dy = p2.Y - p1.Y
    local dz = p2.Z - p1.Z
    return math.sqrt(dx*dx + dy*dy + dz*dz)
end

local function getStats()
    local pc = getCameraController()
    if not pc or not pc:IsValid() or not pc.PlayerCameraManager:IsValid() then return "Player not ready" end
    local native = pc.PlayerCameraManager:GetCameraLocation()
    local ploc = {X = native.X, Y = native.Y, Z = native.Z}

    -- Everything below comes from the shared incremental scanner: no actor is
    -- touched here, so refreshing the panel every second costs nothing.
    searchRules.demand()
    local targets, finishedAt = searchRules.targets()
    if not finishedAt then return "Scanning..." end
    local secrets = searchRules.totals().SecretVolume_C or {total = 0, collected = 0}
    local lines = {string.format("Secrets found: %d of %d", secrets.collected, secrets.total)}
    local nearest = {}
    for _, target in ipairs(targets) do
        local id = target.category.id
        local entry = nearest[id] or {count = 0, dist = math.huge}
        entry.count = entry.count + 1
        entry.dist = math.min(entry.dist, distance(ploc, target.loc))
        nearest[id] = entry
    end
    for _, category in ipairs(searchRules.categories) do
        local entry = nearest[category.id]
        if entry then
            lines[#lines + 1] = string.format("%s left: %d   nearest %.0f m", category.label, entry.count, entry.dist / 100)
        else
            lines[#lines + 1] = string.format("%s left: 0", category.label)
        end
    end
    lines[#lines + 1] = "(loaded area only)"
    return table.concat(lines, "\n")
end

local function toggleStats()
    if not statsWidget or not statsWidget:IsValid() then createTextWidget() end
    useStats = true
    setText(getStats())
    toggleWidget()
end

function SupraStatsState()
    return {exists = statsWidget ~= nil and statsWidget:IsValid(), visible = getVisibility() == true, stats = useStats}
end

local function updateWidget()
    if statsWidget and statsWidget:IsValid() then
        if not statsWidget:IsInViewport() then statsWidget:AddToViewport(99) end
    end

    if not getVisibility() then return end
    if not useStats then return end
    setText(getStats())
end

--/SupraworldMenu/UI/Menu/W_SupraPauseMenu.W_SupraPauseMenu_C:CloseMenu Self: W_SupraPauseMenu_C_2147469280
--/Script/LyraGame.LyraHUDLayout:HandleEscapeAction Self:

-- search functions/scripts in Live View substring, e.g. W_SupraPauseMenu_C:CloseMenu

local function onMenuClose(self, ...)
    --hideWidget()
end

local function onMenuOpen(self, ...)
    --setText(getStats())
    --useStats = true
    --showWidget()
    -- hook to closemenu here
--    pcall(function()RegisterHook("/SupraworldMenu/UI/Menu/W_SupraPauseMenu.W_SupraPauseMenu_C:CloseMenu", onMenuClose)end)
end

-- Hooks table: hook path + optional call function, use LiveView search :FunctionName to find hooks
local hooks = {
    --{ hook = "/Script/LyraGame.LyraHUDLayout:HandleEscapeAction", call = onMenuOpen },
    --{ hook = "/SupraworldMenu/UI/Menu/W_SupraPauseMenu.W_SupraPauseMenu_C:CloseMenu", call = onMenuClose }, -- only fires when hooked later?
    --{ hook = "/Script/Engine.Controller:Possess" }, -- not firing
}

for _, entry in ipairs(hooks) do
    local ok, err = pcall(function()
        RegisterHook(entry.hook, function(self, ...)
            local fname = self:get():GetFName():ToString()
            print("Hook fired:", entry.hook, "Self:", fname)
            if entry.call then
                entry.call(self, ...)
            end
        end)
    end)
    if not ok then
        print("Warning: Could not register hook for", entry.hook)
    end
end

RegisterHook("/Script/Engine.PlayerController:ServerAcknowledgePossession", function(self, pawn)
    if pawn:get():GetFullName():find("DefaultPawn") then
        return
    end

    ExecuteWithDelay(1000, function()
        createTextWidget()
        setText(helpText)
        hideWidget()
    end)
end)

LoopAsync(1000, updateWidget) -- this also re-adds widget to viewport (it's removed between reloads)

RegisterKeyBind(Key.O, {ModifierKey.ALT}, toggleStats ) -- Onscreen Objectives, thus "O"
-- Alt+H is owned by the unified SupraTools menu.

ExecuteWithDelay(25000, hideWidget)
