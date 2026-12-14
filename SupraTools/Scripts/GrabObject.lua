local UEHelpers = require("UEHelpers")

local function tryGrabbingObject(actor, ctx)
    if actor.bMovable then
        local comp = actor.RootComponent
        if comp and comp:IsValid() then
            local cam = ctx.pc.PlayerCameraManager
            local pos, rot = cam:GetCameraLocation(), cam:GetCameraRotation()
            local dv = UEHelpers.GetKismetMathLibrary():Multiply_VectorInt(UEHelpers.GetKismetMathLibrary():GetForwardVector(rot), 100.0)
            local loc = UEHelpers.GetKismetMathLibrary():Add_VectorVector(pos, dv)

            if comp.bSimulatePhysics then
                print("Physics object, moving root component", actor:GetFullName())
                local HitResult = {}
                comp:K2_SetWorldLocation(loc, false, HitResult, true)
                return true
            else
                print("Movable, teleporting actor", actor:GetFullName())
                actor:K2_TeleportTo(loc, rot) 
                return true
            end
        else
            print("No valid root component")
        end
    else
        print('Object is not movable')
    end
    return false
end

local function grabObject()
    local pc = UEHelpers.GetPlayerController()
    if not pc or not pc:IsValid() or not pc.Pawn or not pc.Pawn:IsValid() then
        return
    end

    local cam = pc.PlayerCameraManager
    local hitObject = getHitObject(pc.Pawn, cam:GetCameraLocation(), cam:GetCameraRotation())
    if not hitObject or not hitObject:IsValid() then
        SupraNotify("Nothing to grab", 1.2)
        return
    end

    ExecuteWithDelay(250, function()
        ExecuteInGameThread(function()
            if not hitObject:IsValid() or not pc:IsValid() then return end
            if tryGrabbingObject(hitObject, { pc = pc }) then return end
            local actor = hitObject:GetOuter()
            if actor and actor:IsValid() and tryGrabbingObject(actor, { pc = pc }) then return end
            SupraNotify("This object can't be moved", 1.5)
        end)
    end)
end

RegisterKeyBind(Key.G, {ModifierKey.ALT}, grabObject)
