-- On-screen toast used by every SupraTools feature ("Fly mode ON", "Beacons OFF", ...).
local UEHelpers = require("UEHelpers")

local VISIBLE, HIDDEN = 3, 2 -- HitTestInvisible: never blocks the mouse or game input
local widget, label
local hideAt = 0
local serial = 0
local lastText

local function valid(obj) return obj ~= nil and obj:IsValid() end

local function make(class, outer, name)
    -- RF_Transient | RF_MarkAsRootSet: survives level changes like the search overlay.
    return StaticConstructObject(StaticFindObject("/Script/UMG." .. class), outer, FName(name), 0xC0)
end

local function ensureWidget()
    if valid(widget) and valid(label) then
        if not widget:IsInViewport() then widget:AddToViewport(120) end
        return true
    end
    local gi = UEHelpers.GetGameInstance()
    if not valid(gi) then return false end
    serial = serial + 1
    local suffix = tostring(serial)
    widget = make("UserWidget", gi, "SupraNotifyWidget" .. suffix)
    widget.WidgetTree = make("WidgetTree", widget, "SupraNotifyTree" .. suffix)
    local canvas = make("CanvasPanel", widget.WidgetTree, "SupraNotifyCanvas" .. suffix)
    widget.WidgetTree.RootWidget = canvas
    local border = make("Border", canvas, "SupraNotifyBorder" .. suffix)
    border:SetBrushColor({R=0.015, G=0.025, B=0.04, A=0.85})
    border:SetPadding({Left=20, Top=10, Right=20, Bottom=10})
    local slot = canvas:AddChildToCanvas(border)
    slot:SetAnchors({Minimum={X=0.5, Y=0}, Maximum={X=0.5, Y=0}})
    slot:SetAlignment({X=0.5, Y=0})
    slot:SetPosition({X=0, Y=70})
    slot:SetAutoSize(true)
    slot:SetZOrder(200)
    label = make("TextBlock", border, "SupraNotifyText" .. suffix)
    label.Font.Size = 22
    label:SetColorAndOpacity({SpecifiedColor={R=1, G=1, B=1, A=1}, ColorUseRule=0})
    label:SetShadowOffset({X=1, Y=1})
    label:SetShadowColorAndOpacity({R=0, G=0, B=0, A=0.8})
    border:SetContent(label)
    widget:SetVisibility(HIDDEN)
    widget:AddToViewport(120)
    lastText = nil
    return true
end

-- Show a short message for `seconds` (default 2.5). Must run on the game thread.
function SupraNotify(message, seconds)
    message = tostring(message)
    print(message)
    local ok, err = pcall(function()
        if not ensureWidget() then return end
        if message ~= lastText then
            label:SetText(UEHelpers.GetKismetTextLibrary():Conv_StringToText(message))
            lastText = message
        end
        widget:SetVisibility(VISIBLE)
        hideAt = os.clock() + (seconds or 2.5)
    end)
    if not ok then SupraReportError("notify", err) end
end

function SupraNotifyIsVisible()
    return valid(widget) and widget:IsInViewport() and widget:GetVisibility() == VISIBLE
end

SupraOnTick("notify", function()
    if hideAt > 0 and os.clock() >= hideAt then
        hideAt = 0
        if valid(widget) then widget:SetVisibility(HIDDEN) end
    end
end)
