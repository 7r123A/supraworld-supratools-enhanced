local UEHelpers=require("UEHelpers")
local rules=require("SearchRules")
local project=require("SearchProjection")
local placeLabel=require("SearchLabelLayout")
local worldBeacons=require("SearchWorldBeacons")
local VISIBLE,HIDDEN=3,2 -- Whole overlay ignores mouse hits; the game keeps receiving input.
local menuOpen=false
local beamsOn=false
local radius=20000
local limit=16
local selection=1
local tab="search"
local widget,canvas,panel,menuText
local markers={}
local shownMarkers=0 -- labels currently visible (markers[1..shownMarkers])
local targets={}
local ticks=0
local queued=false
local errors=0
local counts={}
local diagnostics={}
local lastMenuText
local configPath=(os.getenv("LOCALAPPDATA") or ".") .. "/Supraworld/SupraSearch.ini"

local function valid(obj) return obj and obj:IsValid() end
local function text(value) return UEHelpers.GetKismetTextLibrary():Conv_StringToText(value) end
local function save()
    local file=io.open(configPath,"w")
    if not file then return end
    for _,category in ipairs(rules.categories) do file:write(category.id,"=",tostring(rules.enabled[category.id]),"\n") end
    file:write("radius=",radius,"\n", "limit=",limit,"\n", "beams=",tostring(beamsOn),"\n")
    file:close()
end
local file=io.open(configPath,"r")
if file then
    for line in file:lines() do
        local key,value=line:match("^(%w+)=(.+)$")
        if rules.enabled[key]~=nil then rules.enabled[key]=value=="true"
        elseif key=="radius" and tonumber(value) then radius=math.max(2000,math.min(100000,tonumber(value)))
        elseif key=="limit" and tonumber(value) then limit=math.max(1,math.min(24,tonumber(value)))
        elseif key=="beams" then beamsOn=value=="true" end
    end
    file:close()
end

local function make(class,outer,name)
    -- RF_Transient | RF_MarkAsRootSet: keep this bounded overlay alive across world GC.
    return StaticConstructObject(StaticFindObject("/Script/UMG." .. class),outer,FName(name),0xC0)
end
local function makeText(outer,name,size)
    local label=make("TextBlock",outer,name)
    label.Font.Size=size
    label:SetColorAndOpacity({SpecifiedColor={R=1,G=1,B=1,A=1},ColorUseRule=0})
    label:SetShadowOffset({X=1,Y=1})
    label:SetShadowColorAndOpacity({R=0,G=0,B=0,A=0.8})
    label:SetVisibility(VISIBLE)
    return label
end
local function ensureWidget()
    if valid(widget) then return end
    markers={}
    shownMarkers=0
    widget=make("UserWidget",UEHelpers.GetGameInstance(),"SupraSearchWidget")
    widget.WidgetTree=make("WidgetTree",widget,"SupraSearchTree")
    canvas=make("CanvasPanel",widget.WidgetTree,"SupraSearchCanvas")
    widget.WidgetTree.RootWidget=canvas
    canvas:SetClipping(1)
    panel=make("Border",canvas,"SupraSearchPanel")
    panel:SetBrushColor({R=0.015,G=0.025,B=0.04,A=0.92})
    panel:SetPadding({Left=24,Top=18,Right=24,Bottom=18})
    local slot=canvas:AddChildToCanvas(panel)
    slot:SetPosition({X=40,Y=120})
    slot:SetAutoSize(true)
    slot:SetZOrder(100)
    menuText=makeText(panel,"SupraSearchMenuText",20)
    panel:SetContent(menuText)
    widget:AddToViewport(110)
    widget:SetVisibility(VISIBLE)
end
local helpLines={
    "F (map open) .......... fast travel to cursor",
    "Middle mouse .......... free camera (LMB teleports there)",
    "Alt+N ................. fly mode (WASD, Space/Ctrl, Shift)",
    "Alt+E ................. use the object you look at",
    "Alt+G ................. grab object",
    "Alt+P ................. collect everything loaded (!)",
    "Alt+I ................. skip cutscene",
    "Alt+F ................. refill suit",
    "Alt+M ................. minimap",
    "  Ctrl+Alt+M position, Ctrl+M round edge",
    "  Shift+M map image, Ctrl+Shift+M zoom",
    "Alt+O ................. collectible stats",
    "Alt+K ................. damage protection",
    "Alt+B ................. 3D beacons",
    "Alt+U ................. remove early-access walls",
    "Alt+C/X/V/Z ........... copy/cut/paste/undo objects",
    "Ctrl+Alt+R ............ rotate object",
}
local function menu()
    if not valid(panel) then return end
    local lines={"SUPRATOOLS  " .. tostring(supraToolsVersion or ""), "Alt+H close   Alt+Left switch tab", ""}
    if tab=="general" then
        lines[#lines+1]="[Keys]    Search"
        lines[#lines+1]=""
        for _,line in ipairs(helpLines) do lines[#lines+1]=line end
        lines[#lines+1]=""
        lines[#lines+1]="Damage protection: " .. (SupraProtectionEnabled and SupraProtectionEnabled() and "ON" or "OFF")
        lines[#lines+1]="Based on SupraTools 1.0.3 by Joric"
        local value=table.concat(lines,"\n")
        if value~=lastMenuText then menuText:SetText(text(value));lastMenuText=value end
        panel:SetVisibility(menuOpen and VISIBLE or HIDDEN)
        return
    end
    lines[#lines+1]="Keys    [Search]"
    lines[#lines+1]=""
    local rows={}
    for _,category in ipairs(rules.categories) do
        rows[#rows+1]=(rules.enabled[category.id] and "[x] " or "[ ] ") .. category.label .. "  (" .. (counts[category.id] or 0) .. ")"
    end
    rows[#rows+1]="Beacons: " .. (beamsOn and "ON" or "OFF")
    rows[#rows+1]="Radius: " .. math.floor(radius/100) .. " m"
    rows[#rows+1]="Max beacons: " .. limit
    for i,row in ipairs(rows) do lines[#lines+1]=(i==selection and "> " or "  ") .. row end
    lines[#lines+1]=""
    lines[#lines+1]="Alt+Up/Down select   Alt+Right change"
    lines[#lines+1]="Alt+B beacons   Alt+M minimap"
    lines[#lines+1]="Counts = not yet collected, in the loaded area"
    local value=table.concat(lines,"\n")
    if value~=lastMenuText then menuText:SetText(text(value));lastMenuText=value end
    panel:SetVisibility(menuOpen and VISIBLE or HIDDEN)
end
-- Non-blocking: results come from the incremental scanner in SearchRules.
local lastStamp
local candidates={}
local candidatesDirty=true
local function scan()
    rules.demand()
    local result,stamp=rules.targets()
    if stamp==lastStamp then return end
    lastStamp=stamp
    targets=result
    counts={}
    for _,target in ipairs(targets) do
        local key=target.category.id
        counts[key]=(counts[key] or 0)+1
    end
    diagnostics.scanMs=rules.scanStats()
    candidatesDirty=true
end
local function marker(index)
    if markers[index] then return markers[index] end
    local label=makeText(canvas,"SearchLabel" .. index,15)
    local labelSlot=canvas:AddChildToCanvas(label)
    labelSlot:SetAutoSize(true)
    labelSlot:SetZOrder(2)
    label:SetVisibility(HIDDEN)
    markers[index]={label=label,shown=false}
    return markers[index]
end
local function hideMarkers(from)
    for i=from or 1,shownMarkers do
        local item=markers[i]
        if item and valid(item.label) then item.label:SetVisibility(HIDDEN) end
        if item then item.shown=false end
    end
    shownMarkers=math.min(shownMarkers,(from or 1)-1)
end
local lastCandidateCamera,lastCandidateTime=nil,0
local function refreshCandidates(camera)
    local now=os.clock()
    local moved=not lastCandidateCamera
        or (camera.X-lastCandidateCamera.X)^2+(camera.Y-lastCandidateCamera.Y)^2+(camera.Z-lastCandidateCamera.Z)^2>100*100
    if not candidatesDirty and not moved and now-lastCandidateTime<0.5 then return end
    candidatesDirty=false
    lastCandidateCamera,lastCandidateTime=camera,now
    candidates={}
    local nearest
    for _,target in ipairs(targets) do
        local loc=target.loc
        local dx,dy,dz=loc.X-camera.X,loc.Y-camera.Y,loc.Z-camera.Z
        local dist=math.sqrt(dx*dx+dy*dy+dz*dz)
        nearest=nearest and math.min(nearest,dist) or dist
        if dist<=radius and rules.enabled[target.category.id] and not rules.wasPicked(target.name) then
            candidates[#candidates+1]={target=target,loc=loc,dist=dist}
        end
    end
    table.sort(candidates,function(a,b) return a.dist<b.dist end)
    worldBeacons.update(candidates,limit)
    diagnostics.candidates=#candidates
    diagnostics.nearest=nearest
end
local layout
local function update()
    if not menuOpen and not beamsOn then
        if valid(widget) and widget:GetVisibility()~=HIDDEN then widget:SetVisibility(HIDDEN) end
        worldBeacons.clear()
        lastCandidateCamera=nil
        return
    end
    local pc=getCameraController and getCameraController() or UEHelpers.GetPlayerController()
    if not valid(pc) or not valid(pc.PlayerCameraManager) then return end
    ensureWidget()
    if not widget:IsInViewport() then widget:AddToViewport(110) end
    if widget:GetVisibility()~=VISIBLE then widget:SetVisibility(VISIBLE) end
    ticks=ticks+1
    scan()
    menu()
    if not beamsOn then
        hideMarkers()
        worldBeacons.clear()
        lastCandidateCamera=nil
        return
    end
    local cam=pc.PlayerCameraManager
    local nativeCamera=cam:GetCameraLocation()
    local camera={X=nativeCamera.X,Y=nativeCamera.Y,Z=nativeCamera.Z}
    refreshCandidates(camera)
    diagnostics.camera=camera

    if not valid(layout) then layout=StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary") end
    local nativeViewport=layout:GetViewportSize(pc)
    local viewport={X=nativeViewport.X,Y=nativeViewport.Y}
    local scale=layout:GetViewportScale(pc)
    local nativeRotation=cam:GetCameraRotation()
    local rotation={Yaw=nativeRotation.Yaw,Pitch=nativeRotation.Pitch,Roll=nativeRotation.Roll}
    local fov=cam:GetFOVAngle()
    local used=0
    local projected=0
    local occupied={}
    for index,entry in ipairs(candidates) do
        if index>limit then break end
        local origin={X=entry.loc.X,Y=entry.loc.Y,Z=entry.loc.Z+30}
        local bottom=project(camera,rotation,fov,viewport,scale,origin)
        if bottom then
            projected=projected+1
            local position=placeLabel(bottom,viewport.X/scale,viewport.Y/scale,occupied)
            if position then
                used=used+1
                local item=marker(used)
                if not item.px or math.abs(item.px-position.X)>0.5 or math.abs(item.py-position.Y)>0.5 then
                    item.label.Slot:SetPosition(position)
                    item.px,item.py=position.X,position.Y
                end
                local category=entry.target.category
                if item.category~=category.id then
                    item.label:SetColorAndOpacity({SpecifiedColor=category.color,ColorUseRule=0})
                    item.category=category.id
                end
                local value=category.label .. " - " .. math.floor(entry.dist/100) .. " m"
                if item.lastText~=value then item.label:SetText(text(value));item.lastText=value end
                if not item.shown then item.label:SetVisibility(VISIBLE);item.shown=true end
            end
        end
    end
    if used>shownMarkers then shownMarkers=used end
    hideMarkers(used+1)
    shownMarkers=used
    diagnostics.drawn=used
    diagnostics.projection={vx=viewport.X,vy=viewport.Y,scale=scale,fov=fov,projected=projected}
end
local actions={}
local function run(fn) actions[#actions+1]=fn end
local function change()
    if selection<=#rules.categories then
        local id=rules.categories[selection].id
        rules.enabled[id]=not rules.enabled[id]
    elseif selection==#rules.categories+1 then beamsOn=not beamsOn
    elseif selection==#rules.categories+2 then
        local values={5000,20000,50000,100000}
        local nextValue=values[1]
        for i,value in ipairs(values) do if value==radius then nextValue=values[i%#values+1] end end
        radius=nextValue
    else limit=limit==8 and 16 or limit==16 and 24 or 8 end
    candidatesDirty=true
    save(); scan(); menu()
    if SupraSearchRefreshMap then SupraSearchRefreshMap() end
end
function SupraSearchSetMenuOpen(open)
    run(function() menuOpen=open==true; scan(); update() end)
end
RegisterKeyBind(Key.H,{ModifierKey.ALT},function()
    run(function()
        if SupraToolsHideLegacyHelp then SupraToolsHideLegacyHelp() end
        menuOpen=not menuOpen;scan();update()
    end)
end)
RegisterKeyBind(0x25,{ModifierKey.ALT},function()
    if menuOpen then run(function() tab=tab=="search" and "general" or "search";menu() end) end
end)
RegisterKeyBind(Key.B,{ModifierKey.ALT},function() run(function()
    beamsOn=not beamsOn; save(); scan(); update()
    SupraNotify(beamsOn and "3D beacons ON" or "3D beacons OFF",1.5)
    if beamsOn then
        -- Egg diagnostics in UE4SS.log (player position, crosshair target, egg markers).
        local pc=UEHelpers.GetPlayerController()
        if valid(pc) and valid(pc.Pawn) then
            local loc=pc.Pawn:K2_GetActorLocation()
            print(string.format("Egg diagnostic player XYZ %.0f %.0f %.0f",loc.X,loc.Y,loc.Z))
            local hitOK,hit=pcall(getCameraHitObject)
            if hitOK and valid(hit) then
                local nameOK,name=pcall(function() return hit:GetFullName() end)
                if nameOK then print("Egg diagnostic crosshair " .. name) end
            end
            local ok,err=pcall(rules.logEggMarkers,rules.targets(),loc)
            if not ok then print("Egg diagnostic error",tostring(err)) end
        end
    end
end) end)
RegisterKeyBind(0x26,{ModifierKey.ALT},function() if menuOpen and tab=="search" then run(function() selection=(selection-2)%(#rules.categories+3)+1; menu() end) end end)
RegisterKeyBind(0x28,{ModifierKey.ALT},function() if menuOpen and tab=="search" then run(function() selection=selection%(#rules.categories+3)+1; menu() end) end end)
RegisterKeyBind(0x27,{ModifierKey.ALT},function() if menuOpen and tab=="search" then run(change) end end)
RegisterConsoleCommandHandler("supra_search",function(_,params)
    run(function()
        local action=params[1]
        if action=="beams" then beamsOn=not beamsOn
        elseif action=="status" then
            scan(); print("Search targets",#targets,"beams",beamsOn,"errors",errors,"nearby",diagnostics.candidates,"drawn",diagnostics.drawn)
            local p=diagnostics.projection or {};print("Projection",p.ok,p.topOk,p.x,p.y,p.tx,p.ty,"nearest cm",diagnostics.nearest);return
        elseif action=="radius" and tonumber(params[2]) then radius=math.max(2000,math.min(100000,tonumber(params[2])*100))
        elseif rules.enabled[action]~=nil then rules.enabled[action]=not rules.enabled[action]
        else menuOpen=not menuOpen end
        save(); scan(); update()
        if SupraSearchRefreshMap then SupraSearchRefreshMap() end
    end)
    return true
end)
function SupraSearchState()
    return {menuOpen=menuOpen, beamsOn=beamsOn, tab=tab, targets=#targets, errors=errors,
        widget=valid(widget) and widget:IsInViewport() and widget:GetVisibility()==VISIBLE,
        candidates=diagnostics.candidates, drawn=diagnostics.drawn, beacons=worldBeacons.count and worldBeacons.count() or nil,
        scanMs=diagnostics.scanMs, projection=diagnostics.projection}
end
local lastUpdate=0
function SupraSearchTick()
    local now=os.clock()
    if now-lastUpdate<1/120 then return end
    lastUpdate=now
    local pending=actions; actions={}
    lastUpdate=now
    local ok,err=pcall(function()
        for _,fn in ipairs(pending) do fn() end
        update()
    end)
    if not ok then
        errors=errors+1
        if errors<=3 then print("Search update error",tostring(err)) end
        beamsOn=false;menuOpen=false;hideMarkers()
        pcall(worldBeacons.clear)
        if valid(widget) then widget:SetVisibility(HIDDEN) end
    end
end
SupraOnTick("search",SupraSearchTick)
print("SupraSearch ready: Alt+H help and search, Alt+B beacons")
