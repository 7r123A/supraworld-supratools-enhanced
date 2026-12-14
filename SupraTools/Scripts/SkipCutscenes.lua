-- experimental, doesn't really stop in-game sequences, only removes them

local function removeCutscenes()
    for _, obj in ipairs(FindAllOf("SupraworldCutScene_C") or {}) do
        if obj and obj:IsValid() then
            print("--- disabling cutscene ---", obj:GetFullName())
            -- obj:SetActorEnableCollision(false) -- does not work, need NPC manager
            obj:K2_DestroyActor() -- this works
        end
    end
end

local function skipCutscene()

    removeCutscenes()

    local stopped = 0
    for _, obj in ipairs(FindAllOf("LevelSequencePlayer") or {}) do
        if obj:IsValid() and obj:IsPlaying() then
            print("--- player ---", obj:GetFullName())
            obj:Stop()
            stopped = stopped + 1
        end
    end
    SupraNotify(stopped > 0 and string.format("Skipped %d cutscene(s)", stopped) or "No cutscene playing", 1.5)

    for _, obj in ipairs(FindAllOf("SupraCutScene_C") or {}) do
        if obj:IsValid() then
            print("--- cutscene ---", obj:GetFullName(), obj.isCurrentlyPlaying)
            -- obj:EndCutscene() -- can't do that, does not return camera control
        end
    end

    local obj = FindFirstOf("SupraCutSceneManager")
    if obj and obj:IsValid() then
        print("--- cutscene manager---", obj:GetFullName())
        pcall(function() obj:EndCutscene({}) end) -- that doesn't seem to work
    end

end

-- RegisterHook("/Script/Engine.PlayerController:ClientRestart", function(self)
    -- removeCutscenes() -- disabled, breaks npc animation
-- end)

RegisterKeyBind(Key.I, {ModifierKey.ALT}, skipCutscene) -- Interrupt unskippable cutscenes, thus "I"

