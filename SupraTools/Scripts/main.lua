-- ===========================================================================
-- SupraTools (Enhanced 1.1.2 + stability patch)
-- ===========================================================================
-- Stability layer, installed before any module is loaded:
--   * Key binds run on UE4SS's input thread. Touching UObjects there can crash
--     the game, so every key bind callback is moved to the game thread.
--   * LoopAsync / ExecuteWithDelay run on UE4SS's async thread. They are
--     re-routed to the game-thread timer API of UE4SS 4.x when it is present.
--   * Every callback (keys, hooks, timers) is wrapped in pcall, so one Lua error
--     is logged (rate limited) instead of breaking the whole mod.
--   * Modules are loaded one by one; a broken module no longer stops the rest.
-- ===========================================================================

local UEHelpers = require("UEHelpers")

supraToolsVersion = "1.1.2-enhanced+stability"
supraToolsAttribution = string.format("SupraTools %s", supraToolsVersion)

-- ---------------------------------------------------------------------------
-- Error reporting
-- ---------------------------------------------------------------------------
local rawPrint = print
SupraErrorCount = 0
local errorCounts = {}
local ERROR_LOG_LIMIT = 5

local function describe(fn)
    local ok, info = pcall(debug.getinfo, fn, "S")
    if ok and info then
        local file = (info.short_src or "?"):match("([^/\\]+)$") or "?"
        return string.format("%s:%s", file, tostring(info.linedefined))
    end
    return "?"
end

function SupraReportError(where, err)
    SupraErrorCount = SupraErrorCount + 1
    local count = (errorCounts[where] or 0) + 1
    errorCounts[where] = count
    if count <= ERROR_LOG_LIMIT then
        rawPrint(string.format("[SupraTools] ERROR in %s: %s\n", where, tostring(err)))
        if count == ERROR_LOG_LIMIT then
            rawPrint(string.format("[SupraTools] further errors in %s are suppressed\n", where))
        end
    end
end

local function protect(where, fn)
    return function(...)
        local result = table.pack(pcall(fn, ...))
        if result[1] then return table.unpack(result, 2, result.n) end
        SupraReportError(where, result[2])
    end
end

-- ---------------------------------------------------------------------------
-- Game-thread scheduling
-- ---------------------------------------------------------------------------
local rawExecuteInGameThread = ExecuteInGameThread
local hasGameThreadTimers = type(ExecuteInGameThreadWithDelay) == "function"
    and type(LoopInGameThreadWithDelay) == "function"
    and type(CancelDelayedAction) == "function"

ExecuteInGameThread = function(fn, ...)
    return rawExecuteInGameThread(protect("task " .. describe(fn), fn), ...)
end

if hasGameThreadTimers then
    ExecuteWithDelay = function(ms, fn)
        return ExecuteInGameThreadWithDelay(ms, protect("delay " .. describe(fn), fn))
    end

    -- Same contract as LoopAsync: returning true from the callback stops the loop.
    LoopAsync = function(ms, fn)
        local where = "loop " .. describe(fn)
        local handle
        handle = LoopInGameThreadWithDelay(ms, function()
            local ok, stop = pcall(fn)
            if not ok then
                SupraReportError(where, stop)
            elseif stop == true and handle then
                CancelDelayedAction(handle)
            end
        end)
        return handle
    end
else
    local rawExecuteWithDelay, rawLoopAsync = ExecuteWithDelay, LoopAsync
    ExecuteWithDelay = function(ms, fn)
        return rawExecuteWithDelay(ms, function() ExecuteInGameThread(fn) end)
    end
    LoopAsync = function(ms, fn)
        local stopped = false
        return rawLoopAsync(ms, function()
            if stopped then return true end
            ExecuteInGameThread(function() if fn() == true then stopped = true end end)
            return false
        end)
    end
end

-- Per-frame work shared by all modules (minimap, search overlay, fly mode, notifications).
local tickHandlers = {}
function SupraOnTick(name, fn)
    tickHandlers[#tickHandlers + 1] = { name = name, fn = protect("tick " .. name, fn), calls = 0, total = 0, max = 0 }
end

-- Per-feature cost of the shared tick, in milliseconds (used by the self test).
function SupraTickStats(reset)
    local parts = {}
    for _, h in ipairs(tickHandlers) do
        parts[#parts + 1] = string.format("%s avg %.2f max %.1f", h.name, h.calls > 0 and h.total / h.calls * 1000 or 0, h.max * 1000)
        if reset then h.calls, h.total, h.max = 0, 0, 0 end
    end
    return table.concat(parts, " | ")
end

-- ---------------------------------------------------------------------------
-- Key binds
-- ---------------------------------------------------------------------------
local keyNames, modifierNames = {}, {}
pcall(function() for name, code in pairs(Key) do if keyNames[code] == nil or #name < #keyNames[code] then keyNames[code] = name end end end)
pcall(function() for name, code in pairs(ModifierKey) do modifierNames[code] = name end end)

function SupraKeyId(key, modifiers)
    local parts = {}
    for _, modifier in ipairs(modifiers or {}) do parts[#parts + 1] = modifierNames[modifier] or tostring(modifier) end
    table.sort(parts)
    parts[#parts + 1] = keyNames[key] or string.format("0x%X", key)
    return table.concat(parts, "+")
end

SupraKeys = {} -- id -> original callback (used by the self test)

local rawRegisterKeyBind = RegisterKeyBind
RegisterKeyBind = function(key, modifiers, fn)
    if fn == nil then fn, modifiers = modifiers, nil end
    local id = SupraKeyId(key, modifiers)
    local handler = protect("key " .. id, fn)
    SupraKeys[id] = fn
    local onInputThread = function()
        rawExecuteInGameThread(handler)
    end
    if modifiers then
        return rawRegisterKeyBind(key, modifiers, onInputThread)
    end
    return rawRegisterKeyBind(key, onInputThread)
end

local rawRegisterHook = RegisterHook
RegisterHook = function(path, pre, post)
    local tag = path:match("[^/]+$") or path
    local wrappedPre = type(pre) == "function" and protect("hook " .. tag, pre) or pre
    if post ~= nil then
        local wrappedPost = type(post) == "function" and protect("post-hook " .. tag, post) or post
        return rawRegisterHook(path, wrappedPre, wrappedPost)
    end
    return rawRegisterHook(path, wrappedPre)
end

-- ---------------------------------------------------------------------------
-- Shared helpers used by the modules
-- ---------------------------------------------------------------------------
local function getHitResult(WorldObject, StartVector, Rotation)
    local AddValue = UEHelpers.GetKismetMathLibrary():Multiply_VectorInt(UEHelpers.GetKismetMathLibrary():GetForwardVector(Rotation), 90000.0)
    local EndVector = UEHelpers.GetKismetMathLibrary():Add_VectorVector(StartVector, AddValue)
    local Color, HitResult = {R=0, G=0, B=0, A=0}, {}
    -- ECollisionChannel: 0 WorldStatic, 1 WorldDynamic, 2 Pawn, 3 Visibility, 4 Camera
    local TraceChannel = 1
    local WasHit = UEHelpers.GetKismetSystemLibrary():LineTraceSingle(WorldObject, StartVector, EndVector, TraceChannel, false, {}, 0, HitResult, true, Color, Color, 0.0)
    if WasHit then return HitResult end
    return nil
end

function getImpactPoint(WorldObject, StartVector, Rotation)
    return (getHitResult(WorldObject, StartVector, Rotation) or { ImpactPoint = StartVector }).ImpactPoint
end

-- Returns nil (instead of raising an error) when the trace hits nothing, e.g. the sky.
function getHitObject(WorldObject, StartVector, Rotation)
    local hit = getHitResult(WorldObject, StartVector, Rotation)
    if type(hit) ~= "table" or (hit.HitObjectHandle == nil and hit.Actor == nil) then return nil end
    local ok, actor = pcall(UEHelpers.GetActorFromHitResult, hit)
    if ok then return actor end
    return nil
end

inDebugCamera = false -- set by the free camera (DebugCamera.lua)

local PlayerControllerCache = CreateInvalidObject()

function getPlayerController()
    if PlayerControllerCache:IsValid() then return PlayerControllerCache end
    local Controllers = FindAllOf("PlayerController") or FindAllOf("Controller") ---@type AController[]?
    if Controllers then
        for _, Controller in ipairs(Controllers) do
            if Controller:IsValid() and (Controller.IsPlayerController and Controller:IsPlayerController() or Controller:IsLocalPlayerController()) then
                PlayerControllerCache = Controller
                break
            end
        end
    end
    return PlayerControllerCache
end

function getDebugCameraController()
    return getPlayerController()
end

function getCameraController()
    return getPlayerController()
end

function getCameraHitObject()
    local pc = getPlayerController()
    local cam = pc.PlayerCameraManager
    return getHitObject(pc.Pawn, cam:GetCameraLocation(), cam:GetCameraRotation())
end

function getCameraImpactPoint()
    local pc = getPlayerController()
    local cam = pc.PlayerCameraManager
    return getImpactPoint(pc.Pawn, cam:GetCameraLocation(), cam:GetCameraRotation())
end

-- Prefix every log line with the module name and end it with a newline.
function print(...)
    local info = debug.getinfo(2, "S")
    local src = info and info.short_src or "?"
    local name = src:match("([^/\\]+)%.lua$") or src
    local args = {}
    for i = 1, select("#", ...) do
        args[#args + 1] = tostring(select(i, ...))
    end
    local line = table.concat(args, " ")
    if line:sub(-1) ~= "\n" then line = line .. "\n" end
    rawPrint(("[%s] %s"):format(name, line))
end

-- Fallback so modules can always call SupraNotify, even if Notify fails to load.
function SupraNotify(message) print(message) end

-- ---------------------------------------------------------------------------
-- Module loading
-- ---------------------------------------------------------------------------
local dev = os.getenv("dev") and "_dev" or ""
local modules = {
    "Notify",
    "UnblockEA" .. dev,
    "DebugCamera",
    "FlyMode",
    "SuitRefill",
    "FastTravel",
    "SpawnThings",
    "RemoteControl",
    "SkipCutscenes",
    "AutoCollect",
    "GameStats",
    "GrabObject",
    "FindAsset",
    "GameSettings",
    "PlayerProperties",
    "Minimap" .. dev,
    "Inventory",
    "SupraProtection",
    "SupraSearch",
}

local loaded, failed = {}, {}
for _, name in ipairs(modules) do
    local ok, err = pcall(require, name)
    if ok then
        loaded[#loaded + 1] = name
    else
        failed[#failed + 1] = name
        rawPrint(string.format("[SupraTools] module %s failed to load: %s\n", name, tostring(err)))
    end
end

-- One game-thread loop drives all per-frame work. Running it from a timer
-- (instead of from a gameplay hook) keeps the menu and minimap alive even if a
-- game update renames the hooked ability.
local clock = os.clock
local function tick()
    for _, handler in ipairs(tickHandlers) do
        local started = clock()
        handler.fn()
        local spent = clock() - started
        handler.calls = handler.calls + 1
        handler.total = handler.total + spent
        if spent > handler.max then handler.max = spent end
    end
end
if hasGameThreadTimers then
    LoopInGameThreadWithDelay(16, tick)
else
    LoopAsync(16, function() tick() end)
end

rawPrint(string.format("[SupraTools] %s ready: %d modules loaded%s, game-thread timers: %s\n",
    supraToolsVersion, #loaded,
    #failed > 0 and (", FAILED: " .. table.concat(failed, ", ")) or "",
    tostring(hasGameThreadTimers)))

-- Optional automated in-game test (only runs when SupraTools/selftest.txt exists).
local okTest, testError = pcall(require, "SelfTest")
if not okTest then rawPrint("[SupraTools] self test failed to load: " .. tostring(testError) .. "\n") end
