-- F on the in-game map: teleport to the point under the mouse.
--
-- Fixes: the original forced level-stream flushing + garbage collection on
-- EVERY F press (even with the map closed), from the input thread. Now the map
-- target is validated first, and the heavy work only happens for a real jump.
local UEHelpers = require("UEHelpers")

local function valid(obj) return obj ~= nil and obj:IsValid() end

local function getFloorHeight(PlayerPawn, worldX, worldY, maxHeight)
    local StartVector = {X = worldX, Y = worldY, Z = maxHeight}
    local Rotation = { Pitch = -90, Yaw = 0, Roll = 0 }
    return getImpactPoint(PlayerPawn, StartVector, Rotation).Z
end

-- Several map widget instances can exist; only a visible one means "map is open".
function SupraFindOpenMapWidget()
    for _, class in ipairs({"SW_PlayerMapWidget_C", "PlayerMapWidget_C"}) do
        for _, widget in ipairs(FindAllOf(class) or {}) do
            if valid(widget) then
                local ok, visible = pcall(function() return widget:IsVisible() end)
                if not ok or visible == true then return widget end
            end
        end
    end
end

-- Returns the world location under the map cursor, or nil if the map is not open.
local function mapTarget(pc)
    local widget = SupraFindOpenMapWidget()
    if not widget then return end

    local mapActor = FindFirstOf("PlayerMapActor_C")
    if not valid(mapActor) then return end

    local virtualMap, mapLocation = {}, {}
    local hit = widget:GetMousePositionOnVirtualMap(virtualMap, mapLocation)
    if not hit or (virtualMap.X == 0 and virtualMap.Y == 0) then return end

    local worldX = (mapLocation.X - 0.5) * mapActor.MapWorldSize + mapActor.MapWorldCenter.X
    local worldY = (mapLocation.Y - 0.5) * mapActor.MapWorldSize + mapActor.MapWorldCenter.Y
    local maxHeight = mapActor.CaptureHeight - mapActor.MapWorldCenter.Z + mapActor.MapWorldUpperLeft.Z
    local floorHeight = getFloorHeight(pc.Pawn, worldX, worldY, maxHeight)
    return { X = worldX, Y = worldY, Z = floorHeight + 100 }
end

local function fastTravel()
    local pc = UEHelpers.GetPlayerController()
    if not valid(pc) or not valid(pc.Pawn) then return end

    local target = mapTarget(pc)
    if not target then return end

    pc:ClientFlushLevelStreaming()
    pc:ClientForceGarbageCollection()

    -- Teleport on the next game-thread pass, after streaming has been flushed.
    ExecuteInGameThread(function()
        if not valid(pc) or not valid(pc.Pawn) then return end
        pc.Pawn.RootComponent:K2_SetWorldLocation(target, false, {}, true)
        local comp = FindFirstOf("PlayerMapComponent_C")
        if valid(comp) then comp:UpdatePlayerLocationAndFog() end
        SupraNotify(string.format("Fast travel: %.0f, %.0f", target.X / 100, target.Y / 100), 1.5)
    end)
end

RegisterKeyBind(Key.F, fastTravel)
