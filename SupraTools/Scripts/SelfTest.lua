-- Automated in-game smoke test.
-- Runs ONLY when the file Mods/SupraTools/selftest.txt exists. If that file
-- contains the word "quit", the game closes when the test is done.
-- It never runs anything that changes the save (auto-collect, object edits,
-- early-access walls); it only toggles features on and off again.
local UEHelpers = require("UEHelpers")

local source = (debug.getinfo(1, "S").source or ""):gsub("^@", "")
local modDir = source:match("^(.*)[/\\][Ss]cripts[/\\][^/\\]+$")
local flag = modDir and io.open(modDir .. "/selftest.txt", "r")
if not flag then return end
local options = flag:read("a") or ""
flag:close()
local quitWhenDone = options:find("quit") ~= nil

local function valid(obj) return obj ~= nil and obj:IsValid() end

local passed, failures = 0, {}
local function check(name, condition, detail)
    if condition then
        passed = passed + 1
        print("PASS", name, detail or "")
    else
        failures[#failures + 1] = name
        print("FAIL", name, detail or "")
    end
end

local function press(key, modifiers)
    local id = SupraKeyId(key, modifiers)
    local fn = SupraKeys[id]
    if not fn then error("key not registered: " .. id) end
    fn()
end

local function player()
    local pc = UEHelpers.GetPlayerController()
    if not valid(pc) then return end
    local pawn = pc.Pawn
    if not valid(pawn) then return end
    return pc, pawn
end

local function location()
    local _, pawn = player()
    if not pawn then return end
    local l = pawn:K2_GetActorLocation()
    return { X = l.X, Y = l.Y, Z = l.Z }
end

local function distance(a, b)
    return math.sqrt((a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2 + (a.Z - b.Z) ^ 2)
end

local ALT = { ModifierKey.ALT }
local steps = {}
local function step(waitMs, name, fn) steps[#steps + 1] = { wait = waitMs, name = name, fn = fn } end

local errorsAtStart = 0
local startLocation

-- ---------------------------------------------------------------------------
step(0, "player spawned", function()
    local _, pawn = player()
    startLocation = location()
    errorsAtStart = SupraErrorCount
    check("player spawned", pawn ~= nil, pawn and pawn:GetClass():GetFName():ToString())
    local keys = {}
    for id in pairs(SupraKeys) do keys[#keys + 1] = id end
    table.sort(keys)
    check("key binds registered", #keys >= 20, #keys .. ": " .. table.concat(keys, " "))
    check("no errors during startup", SupraErrorCount == 0, "errors=" .. SupraErrorCount)
end)

step(0, "notification", function() SupraNotify("SupraTools self-test running...", 3) end)
step(400, "notification visible", function() check("notification visible", SupraNotifyIsVisible()) end)

step(0, "search open", function()
    print("tick cost idle: " .. SupraTickStats(true))
    press(Key.H, ALT)
end)
step(700, "search open check", function()
    local s = SupraSearchState()
    check("search menu opens (Alt+H)", s.menuOpen and s.widget, string.format("targets=%s", tostring(s.targets)))
    press(0x25, ALT) -- Alt+Left: switch tab
end)
step(400, "search tab check", function()
    check("menu tab switch (Alt+Left)", SupraSearchState().tab == "general")
    press(0x25, ALT)
end)
step(400, "search tab back", function()
    check("menu tab switch back", SupraSearchState().tab == "search")
    press(0x28, ALT) -- Alt+Down
end)
step(400, "search close", function()
    print("tick cost with menu: " .. SupraTickStats(true))
    press(Key.H, ALT)
end)
step(600, "search closed check", function()
    local s = SupraSearchState()
    check("search menu closes", not s.menuOpen and not s.widget)
end)

step(0, "beacons on", function()
    SupraTickStats(true)
    press(Key.B, ALT)
end)
step(3000, "beacons on check", function()
    local s = SupraSearchState()
    local p = s.projection or {}
    check("3D beacons ON (Alt+B)", s.beamsOn and s.errors == 0,
        string.format("nearby=%s beacons=%s labels=%s errors=%s scan=%.1fms", tostring(s.candidates), tostring(s.beacons), tostring(s.drawn), tostring(s.errors), s.scanMs or -1))
    print(string.format("projection viewport=%sx%s scale=%s fov=%s projected=%s",
        tostring(p.vx), tostring(p.vy), tostring(p.scale), tostring(p.fov), tostring(p.projected)))
    print("tick cost with beacons: " .. SupraTickStats(true))
    press(Key.B, ALT)
end)
step(1000, "beacons off check", function()
    local s = SupraSearchState()
    check("3D beacons OFF and removed", not s.beamsOn and (s.beacons or 0) == 0, "beacons=" .. tostring(s.beacons))
end)

step(0, "minimap on", function() press(Key.M, ALT) end)
step(2000, "minimap on check", function()
    local m = SupraMinimapState()
    check("minimap ON (Alt+M)", m.visible, "hooks=" .. tostring(m.hooks))
    print("tick cost with minimap: " .. SupraTickStats(true))
    press(Key.M, ALT)
end)
step(600, "minimap off check", function() check("minimap OFF", not SupraMinimapState().visible) end)

-- Worst case for the minimap: open and the player moving (rim dots re-placed).
local moveStart
step(0, "minimap moving", function()
    press(Key.M, ALT)
    SupraFlySet(true)
    moveStart = location()
end)
for i = 1, 12 do
    step(150, "minimap move " .. i, function()
        if i == 1 then SupraTickStats(true) end
        SupraFlyMove(0, 0, i <= 6 and 120 or -120)
    end)
end
step(150, "minimap moving check", function()
    print("tick cost minimap while moving: " .. SupraTickStats(true))
    SupraFlySet(false)
    press(Key.M, ALT)
    check("minimap while moving: no errors", SupraErrorCount == errorsAtStart)
end)

step(0, "stats on", function()
    SupraTickStats(true)
    press(Key.O, ALT)
end)
step(2500, "stats on check", function()
    local s = SupraStatsState()
    check("stats ON (Alt+O)", s.exists and s.visible)
    print("tick cost with stats: " .. SupraTickStats(true))
    press(Key.O, ALT)
end)
step(600, "stats off check", function() check("stats OFF", not SupraStatsState().visible) end)

step(0, "protection", function()
    local before = SupraProtectionState()
    press(Key.K, ALT)
    local middle = SupraProtectionState()
    press(Key.K, ALT)
    local after = SupraProtectionState()
    check("damage protection toggles (Alt+K)", middle.enabled ~= before.enabled and after.enabled == before.enabled,
        string.format("installed=%s enabled=%s", tostring(after.installed), tostring(after.enabled)))
end)

step(0, "input read", function()
    local pc = player()
    local ok, err = pcall(function() return pc:IsInputKeyDown({ KeyName = FName("W") }) end)
    check("keyboard state readable (fly controls)", ok, ok and "" or tostring(err))
end)

local flyStart
step(0, "fly on", function()
    flyStart = location()
    press(Key.N, ALT)
end)
step(400, "fly on check", function()
    local _, pawn = player()
    local mode = pawn.CharacterMovement.MovementMode
    check("fly mode ON (Alt+N)", SupraFlyActive == true and mode == 0, "movementMode=" .. tostring(mode))
    SupraFlyMove(0, 0, 300)
end)
step(400, "fly move check", function()
    local now = location()
    check("fly mode moves the player", now.Z - flyStart.Z > 250, string.format("dz=%.1f", now.Z - flyStart.Z))
    SupraFlyMove(0, 0, -300)
end)
step(400, "fly off", function() press(Key.N, ALT) end)
step(600, "fly off check", function()
    local _, pawn = player()
    local mode = pawn.CharacterMovement.MovementMode
    local collision = pawn:GetActorEnableCollision()
    check("fly mode OFF restores walking", SupraFlyActive == false and mode ~= 0 and collision == true,
        string.format("movementMode=%s collision=%s", tostring(mode), tostring(collision)))
    check("player back at start position", distance(location(), flyStart) < 100,
        string.format("%.1f cm", distance(location(), flyStart)))
end)

local beforeTravel
step(0, "fast travel guard", function()
    beforeTravel = location()
    check("map detected as closed", SupraFindOpenMapWidget() == nil)
    press(Key.F)
end)
step(800, "fast travel guard check", function()
    check("F with map closed does nothing", distance(location(), beforeTravel) < 50,
        string.format("%.1f cm", distance(location(), beforeTravel)))
end)

step(0, "scan budget", function()
    local rules = require("SearchRules")
    local total, maxStep = rules.scanStats()
    local secrets = rules.totals().SecretVolume_C
    check("scan never blocks a frame (<10 ms per step)", maxStep < 10,
        string.format("full scan %.0f ms spread over frames, worst step %.0f ms, secrets %s/%s",
            total, maxStep, secrets and secrets.collected or "?", secrets and secrets.total or "?"))
end)

step(0, "errors", function()
    check("no Lua errors during the test", SupraErrorCount == errorsAtStart,
        string.format("errors during test=%d", SupraErrorCount - errorsAtStart))
    check("player still near start", startLocation and distance(location(), startLocation) < 300)
end)

-- ---------------------------------------------------------------------------
local function finish()
    print(string.format("RESULT: %d passed, %d failed%s", passed, #failures,
        #failures > 0 and (" -> " .. table.concat(failures, ", ")) or ""))
    if quitWhenDone then
        ExecuteWithDelay(1500, function()
            local pc = player()
            print("closing game")
            UEHelpers.GetKismetSystemLibrary():QuitGame(UEHelpers.GetWorld(), pc, 0, false)
        end)
    end
end

local function runStep(index)
    local current = steps[index]
    if not current then return finish() end
    ExecuteWithDelay(math.max(current.wait, 1), function()
        local ok, err = pcall(current.fn)
        if not ok then check(current.name .. " (script error)", false, tostring(err)) end
        runStep(index + 1)
    end)
end

local waited = 0
LoopAsync(2000, function()
    waited = waited + 2
    local pc, pawn = player()
    if pawn then
        local className = pawn:GetClass():GetFName():ToString()
        local ok, cmc = pcall(function() return pawn.CharacterMovement end)
        if className ~= "DefaultPawn" and ok and valid(cmc) then
            print("player found:", className, "- starting in 10 s")
            ExecuteWithDelay(10000, function() runStep(1) end)
            return true
        end
    end
    if waited >= 300 then
        print("RESULT: player never spawned (still in a menu?)")
        return true
    end
end)

print("self test armed" .. (quitWhenDone and " (game closes when done)" or ""))
