-- Fly / no-clip mode: moves the real player (the free camera in DebugCamera.lua
-- moves a separate CameraActor instead). No CheatManager is involved, which
-- matters because constructing one crashes shipping builds with
-- "Developer console infrastructure is unsupported in Shipping builds".
--   Alt+N          toggle fly mode
--   W A S D        move where the camera looks
--   Space / Ctrl   up / down
--   Shift          4x faster
-- Leaving fly mode drops the player where they are.
local UEHelpers = require("UEHelpers")

local MOVE_NONE, MOVE_FALLING = 0, 3
local BASE_SPEED = 1500 -- cm per second
local FAST_MULTIPLIER = 4

SupraFlyActive = false
local lastClock
local keyFailures = 0

local function valid(obj) return obj ~= nil and obj:IsValid() end

local function player()
    local pc = getPlayerController()
    if not valid(pc) then return end
    local pawn = pc.Pawn
    if not valid(pawn) then return end
    return pc, pawn
end

local keyStructs = {}
local function isDown(pc, name)
    local key = keyStructs[name]
    if not key then
        key = { KeyName = FName(name) }
        keyStructs[name] = key
    end
    local ok, down = pcall(function() return pc:IsInputKeyDown(key) end)
    if not ok then
        keyFailures = keyFailures + 1
        if keyFailures == 1 then print("IsInputKeyDown failed:", tostring(down)) end
        return false
    end
    return down == true
end

local function movement(pawn)
    local cmc = pawn.CharacterMovement
    if valid(cmc) then return cmc end
end

local function setFly(enabled)
    local pc, pawn = player()
    if not pawn then
        SupraFlyActive = false
        SupraNotify("Fly mode: player not ready")
        return false
    end
    local cmc = movement(pawn)
    if enabled then
        if cmc then
            cmc:StopMovementImmediately()
            cmc:SetMovementMode(MOVE_NONE, 0)
        end
        pawn:SetActorEnableCollision(false)
        SupraFlyActive = true
        lastClock = os.clock()
        SupraNotify("Fly mode ON  (WASD, Space up, Ctrl down, Shift fast)")
    else
        pawn:SetActorEnableCollision(true)
        if cmc then cmc:SetMovementMode(MOVE_FALLING, 0) end
        SupraFlyActive = false
        SupraNotify("Fly mode OFF")
    end
    return true
end

local function toggleFly()
    setFly(not SupraFlyActive)
end

-- Moves the player by an explicit offset; also used by the self test.
function SupraFlyMove(dx, dy, dz)
    local _, pawn = player()
    if not pawn then return false end
    local loc = pawn:K2_GetActorLocation()
    local target = { X = loc.X + dx, Y = loc.Y + dy, Z = loc.Z + dz }
    pawn.RootComponent:K2_SetWorldLocation(target, false, {}, true)
    return true
end

function SupraFlySet(enabled) return setFly(enabled) end

local function flyTick()
    if not SupraFlyActive then return end
    local pc, pawn = player()
    if not pawn then
        SupraFlyActive = false -- level change or death: nothing to restore
        return
    end

    local now = os.clock()
    local dt = math.min(math.max(now - (lastClock or now), 0), 0.1)
    lastClock = now

    local cmc = movement(pawn)
    if cmc and cmc.MovementMode ~= MOVE_NONE then cmc:SetMovementMode(MOVE_NONE, 0) end

    local world = UEHelpers.GetWorld()
    if valid(world) and UEHelpers.GetGameplayStatics():IsGamePaused(world) then return end
    if dt <= 0 then return end

    local rot = pc.PlayerCameraManager:GetCameraRotation()
    local kml = UEHelpers.GetKismetMathLibrary()
    local f = kml:GetForwardVector(rot)
    local r = kml:GetRightVector(rot)
    local x, y, z = 0, 0, 0
    if isDown(pc, "W") then x, y, z = x + f.X, y + f.Y, z + f.Z end
    if isDown(pc, "S") then x, y, z = x - f.X, y - f.Y, z - f.Z end
    if isDown(pc, "D") then x, y, z = x + r.X, y + r.Y, z + r.Z end
    if isDown(pc, "A") then x, y, z = x - r.X, y - r.Y, z - r.Z end
    if isDown(pc, "SpaceBar") then z = z + 1 end
    if isDown(pc, "LeftControl") then z = z - 1 end

    local length = math.sqrt(x * x + y * y + z * z)
    if length < 0.001 then return end
    local speed = BASE_SPEED * (isDown(pc, "LeftShift") and FAST_MULTIPLIER or 1) * dt / length
    SupraFlyMove(x * speed, y * speed, z * speed)
end

SupraOnTick("fly", flyTick)
RegisterKeyBind(Key.N, {ModifierKey.ALT}, toggleFly)
