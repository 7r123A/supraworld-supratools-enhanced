-- Alt+U: remove the early-access blocking volumes and undo the game's
-- "teleport to 0,0,0" reaction (which, per the original author, can trigger on
-- vanilla UE4SS since build 9016).
--
-- Stability fixes: the original started two new endless LoopAsync loops on
-- every ClientRestart (they piled up with each level load) and touched actors
-- from the async thread. Now there is exactly one game-thread loop.
local UEHelpers = require("UEHelpers")
local ksl = UEHelpers.GetKismetSystemLibrary()

local unblock = false
local cachedEABlockers = {}
local lastGood

local function valid(obj) return obj ~= nil and obj:IsValid() end

local function cacheEA()
    cachedEABlockers = {}
    for _, obj in ipairs(FindAllOf("SupraEABlockingVolume_C") or {}) do
        if valid(obj) then cachedEABlockers[#cachedEABlockers + 1] = obj end
    end
end

local function clearTimer(obj, name)
    local ok, handle = pcall(function() return obj[name] end)
    if ok and handle and handle.IsValid and handle:IsValid() then
        ksl:K2_ClearTimerHandle(obj, { Handle = handle.Handle })
    end
end

local function unblockEA()
    if not unblock then return end
    for _, obj in ipairs(cachedEABlockers) do
        if valid(obj) then
            pcall(function()
                obj:SetActorEnableCollision(false)
                clearTimer(obj, "Timer_StopScriptsTurningOffCollision")
                clearTimer(obj, "Timer_CollisionFallbackHandler") -- added in 10596
                obj:SetActorScale3D({X=0, Y=0, Z=0}) -- destroy stopped working in 10596
            end)
        end
    end
end

local function nearOrigin(vec)
    local d = 500
    return math.abs(vec.X) < d and math.abs(vec.Y) < d and math.abs(vec.Z) < d
end

local function checkPlayer()
    if not unblock or SupraFlyActive then return end
    local pc = UEHelpers.GetPlayerController()
    if not valid(pc) then return end
    local pawn = pc.Pawn
    if not valid(pawn) then return end

    local vec = pawn:K2_GetActorLocation()
    if nearOrigin(vec) then
        if lastGood and not nearOrigin(lastGood) then
            print(string.format("teleporting player from 0,0,0 back to %.1f %.1f %.1f", lastGood.X, lastGood.Y, lastGood.Z))
            pawn.RootComponent:K2_SetWorldLocation(lastGood, false, {}, true)
        end
    else
        lastGood = { X = vec.X, Y = vec.Y, Z = vec.Z }
    end
end

local function toggleUnblockEA()
    unblock = not unblock
    if unblock then
        cacheEA()
        unblockEA()
        SupraNotify(string.format("Early-access walls removed (%d)", #cachedEABlockers))
    else
        SupraNotify("Early-access walls: game default (reload area to restore)")
    end
end

RegisterKeyBind(Key.U, {ModifierKey.ALT}, toggleUnblockEA)

RegisterHook("/Script/Engine.PlayerController:ClientRestart", function()
    lastGood = nil -- never teleport back into a position from the previous level
    cacheEA()
    unblockEA()
end)

LoopAsync(1000, function()
    checkPlayer()
    unblockEA()
end)
