-- Collectible rules + scanner shared by the search menu, beacons, stats and minimap.
--
-- Performance notes (measured in game: the old full scan took ~130 ms and ran
-- in a single frame every 2 seconds, i.e. a visible stutter):
--   * Which "collected" flags exist is cached per class. Looking up a missing
--     property walks the whole class, and 8 such lookups ran for ~3000 actors.
--   * The scan is incremental: one class per frame (rules.demand + tick), and
--     results are plain Lua tables, so no UObject is kept across frames.
local rules = {}
rules.categories = {
    {id="pages", label="Pages", color={R=0,G=1,B=1,A=0.85}, classes={"Pickup_SolversGuidePage_C","Pickup_SolversGuidePage_Combined_C"}},
    {id="secrets", label="Secrets", color={R=0.2,G=1,B=0.3,A=0.85}, classes={"SecretVolume_C"}},
    {id="coins", label="Coins", color={R=1,G=0.75,B=0.1,A=0.85}, classes={"RealCoinPickup_C"}},
    {id="chests", label="Chests / presents", color={R=1,G=0.25,B=0.3,A=0.85}, classes={"PresentBox_C","PresentBox_Lootpools_C"}},
    {id="abilities", label="Abilities / eggs", color={R=0.65,G=0.15,B=1,A=0.85}, classes={"ChocolateEgg_C","ShopEgg_C"}},
}
rules.enabled = {pages=true,secrets=true,coins=true,chests=true,abilities=true}
rules.classCategory = {}
for _,category in ipairs(rules.categories) do
    for _,class in ipairs(category.classes) do rules.classCategory[class]=category.id end
end
rules.classCategory.ItemSpawner_C="chests"
rules.classCategory.PickupSpawner_C="chests"

local picked = {}
local observedRewards = {}
function rules.mark(name) picked[name] = true end
function rules.wasPicked(name) return picked[name]==true end

local FLAGS = {'bPickedUp','bFound','bItemIsTaken','IsOpen','bEggIsCut','ChocolateMeltedOpen','bHidden','Pickup has been collected'}

local function valid(actor)
    local ok,value=pcall(function() return actor and actor:IsValid() end)
    return ok and value==true
end
local function property(actor,name)
    local ok,value=pcall(function() return actor[name] end)
    return ok and value or nil
end

-- class address -> list of FLAGS that exist on that class
local flagCache = {}
local function flagsOf(actor)
    local okKey, key = pcall(function() return actor:GetClass():GetAddress() end)
    local list = okKey and flagCache[key]
    if list then return list end
    list = {}
    for _,name in ipairs(FLAGS) do
        local ok,value=pcall(function() return actor[name] end)
        if ok and value ~= nil then list[#list+1]=name end
    end
    if okKey then flagCache[key]=list end
    return list
end

local function taken(actor, name)
    if not valid(actor) then return false end
    if picked[name or actor:GetFullName()] then return true end
    for _,flag in ipairs(flagsOf(actor)) do
        local ok,value=pcall(function() return actor[flag] end)
        if ok and value==true then return true end
    end
    return false
end

local function eggRewardCollected(actor, class)
    local ok,collected=pcall(function()
        class = class or actor:GetClass():GetFName():ToString()
        if class=="ChocolateEgg_C" then
            local egg=property(actor,'ToyEgg')
            if valid(egg) then return taken(egg) or eggRewardCollected(egg) end
        elseif class=="ShopEgg_C" then
            if actor.bEggIsCut==true then return true end
            local reward=property(actor,'SpawnedShopItem')
            local name=actor:GetFullName()
            if valid(reward) then
                observedRewards[name]=reward:GetFullName()
                return taken(reward)
            end
            -- Never interpret an initially empty reward slot as collected.
            -- A reward observed alive and subsequently destroyed is completed.
            local previous=observedRewards[name]
            if previous and not valid(StaticFindObject(previous)) then return true end
        end
        return false
    end)
    return ok and collected==true
end

local EGG_CLASSES = {ChocolateEgg_C=true, ShopEgg_C=true}

-- class (optional) is the short class name when the caller already knows it.
function rules.isCollected(actor, class, name)
    if not actor or not actor:IsValid() then return true end
    if taken(actor, name) then return true end
    if class and not EGG_CLASSES[class] then return false end
    return eggRewardCollected(actor, class)
end

-- Egg positions in a 2D grid (cell = 2 x 150 cm), so "is this secret volume an
-- egg secret" is a few table lookups instead of a loop over every egg.
local EGG_RADIUS=150
local EGG_CELL=EGG_RADIUS*2
local eggGrid={}
local function cellKey(cx,cy) return cx*1048576+cy end
function rules.refreshEggLocations()
    eggGrid={}
    for _,class in ipairs({'ShopEgg_C','ChocolateEgg_C'}) do
        for _,egg in ipairs(FindAllOf(class) or {}) do
            if valid(egg) then
                local l=egg:K2_GetActorLocation()
                local key=cellKey(math.floor(l.X/EGG_CELL),math.floor(l.Y/EGG_CELL))
                local cell=eggGrid[key]
                if not cell then cell={};eggGrid[key]=cell end
                cell[#cell+1]={X=l.X,Y=l.Y,Z=l.Z}
            end
        end
    end
end
local function nearEgg(x,y,z)
    local cx,cy=math.floor(x/EGG_CELL),math.floor(y/EGG_CELL)
    for ix=cx-1,cx+1 do
        for iy=cy-1,cy+1 do
            local cell=eggGrid[cellKey(ix,iy)]
            if cell then
                for _,egg in ipairs(cell) do
                    local dx,dy,dz=x-egg.X,y-egg.Y,z-egg.Z
                    if dx*dx+dy*dy+dz*dz<=EGG_RADIUS*EGG_RADIUS then return true end
                end
            end
        end
    end
    return false
end
function rules.isEggSecret(actor, loc)
    -- Egg secrets use a separate SecretVolume actor. Suppress only nearby
    -- duplicates, including volumes around eggs that have already been opened.
    loc=loc or actor:K2_GetActorLocation()
    return nearEgg(loc.X,loc.Y,loc.Z)
end
function rules.showOnMap(class)
    local category=rules.classCategory[class]
    return not category or rules.enabled[category] == true
end

-- totals (optional): class -> {total=, collected=} for the stats panel
local function scanActor(actor, class, category, result, seen, totals)
    if not valid(actor) then return end
    local name=actor:GetFullName()
    if seen[name] then return end
    seen[name]=true
    local native=actor:K2_GetActorLocation()
    local loc={X=native.X,Y=native.Y,Z=native.Z}
    if class=='SecretVolume_C' and nearEgg(loc.X,loc.Y,loc.Z) then return end
    local entry
    if totals then
        entry=totals[class]
        if not entry then entry={total=0,collected=0};totals[class]=entry end
        entry.total=entry.total+1
    end
    if rules.isCollected(actor, class, name) then
        if entry then entry.collected=entry.collected+1 end
        return
    end
    result[#result+1]={loc=loc, class=class, category=category, name=name}
end

local function scanClass(class, category, result, seen)
    for _,actor in ipairs(FindAllOf(class) or {}) do scanActor(actor, class, category, result, seen) end
end

-- Synchronous full scan (kept for callers that need an immediate answer).
function rules.gather(includeDisabled)
    rules.refreshEggLocations()
    local result,seen={},{}
    for _,category in ipairs(rules.categories) do
        if includeDisabled or rules.enabled[category.id] then
            for _,class in ipairs(category.classes) do scanClass(class, category, result, seen) end
        end
    end
    return result
end

-- ---------------------------------------------------------------------------
-- Incremental scanner
-- ---------------------------------------------------------------------------
local jobs = {{eggs=true}}
for _,category in ipairs(rules.categories) do
    for _,class in ipairs(category.classes) do jobs[#jobs+1]={class=class, category=category} end
end

local RESCAN_INTERVAL = 2.0
local scanner = {step=0, partial=nil, seen=nil, result={}, totals={}, finishedAt=nil, startedAt=0, demandUntil=0, lastMs=0, maxStepMs=0}

-- Ask for fresh results for the next few seconds (search menu, beacons, stats).
function rules.demand() scanner.demandUntil = os.clock() + 3 end

-- Latest complete scan (plain tables) and when it finished (nil = not yet).
function rules.targets() return scanner.result, scanner.finishedAt end
function rules.scanStats() return scanner.lastMs, scanner.maxStepMs end
-- class -> {total=, collected=} from the latest complete scan (loaded area)
function rules.totals() return scanner.totals end

-- Spends at most STEP_BUDGET seconds per frame, then resumes next frame at the
-- same position. The actor list is fetched fresh every frame (FindAllOf), so
-- no UObject reference survives a garbage collection.
local STEP_BUDGET = 0.003
local function stepScanner()
    local now = os.clock()
    if now > scanner.demandUntil then return end
    if scanner.step == 0 then
        if scanner.finishedAt and now - scanner.startedAt < RESCAN_INTERVAL then return end
        scanner.partial, scanner.seen, scanner.partialTotals, scanner.startedAt, scanner.spent = {}, {}, {}, now, 0
        scanner.step, scanner.offset = 1, 0
    end
    local started = os.clock()
    local deadline = started + STEP_BUDGET
    while scanner.step <= #jobs do
        local job = jobs[scanner.step]
        if job.eggs then
            rules.refreshEggLocations()
            scanner.step, scanner.offset = scanner.step + 1, 0
        else
            local list = FindAllOf(job.class) or {}
            local i = scanner.offset
            local count = #list
            while i < count do
                i = i + 1
                scanActor(list[i], job.class, job.category, scanner.partial, scanner.seen, scanner.partialTotals)
                if i % 8 == 0 and os.clock() >= deadline then break end
            end
            if i >= count then
                scanner.step, scanner.offset = scanner.step + 1, 0
            else
                scanner.offset = i
            end
        end
        if os.clock() >= deadline then break end
    end
    local spent = os.clock() - started
    scanner.spent = scanner.spent + spent
    if spent * 1000 > scanner.maxStepMs then scanner.maxStepMs = spent * 1000 end
    if scanner.step > #jobs then
        scanner.result, scanner.totals, scanner.finishedAt, scanner.lastMs = scanner.partial, scanner.partialTotals, os.clock(), scanner.spent * 1000
        scanner.step, scanner.partial, scanner.seen, scanner.partialTotals = 0, nil, nil, nil
    end
end

if SupraOnTick then SupraOnTick("scan", stepScanner) end

return rules
