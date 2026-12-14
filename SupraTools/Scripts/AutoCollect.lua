local UEHelpers = require("UEHelpers")

local ACTIONS = {
    { name = "PickupBase_C", call = function(actor, ctx) actor:Pickup(ctx.pc.Pawn) end }, -- coins, hay, guides, etc...
    { name = "SecretVolume_C", call = function(actor, ctx) actor:SetSecretFound(true, false, true, true) end },
    { name = "ShopItemSpawner_C", call = function(actor, ctx)
        if not actor.bItemIsTaken and actor.ShopItem and actor.ShopItem.ItemName then
            -- print('shopItem', actor.ShopItem.ItemName:ToString()) -- does not have ToString
            -- actor.ShopItem:ApplyPurchase()
        end
    end },
    { name = "PresentBox_Lootpools_C", call = function(actor, ctx) actor:SetIsOpen(true, false, true, true) end },
}

local function runAllActions(ctx)
    local total = 0
    for _, action in ipairs(ACTIONS) do
        local counter = 0
        for _, actor in ipairs(FindAllOf(action.name) or {}) do
            if actor:IsValid() and action.call then
                -- one broken actor must not stop the rest of the collection
                local ok, err = pcall(action.call, actor, ctx)
                if ok then counter = counter + 1 else print("collect failed", action.name, tostring(err)) end
            end
        end
        print("--- Collected ---", counter, action.name)
        total = total + counter
    end
    SupraNotify(string.format("Auto-collect: %d objects processed", total))
end

local function autoCollect()
    local pc = UEHelpers.GetPlayerController()
    if not pc or not pc:IsValid() or not pc.Pawn or not pc.Pawn:IsValid() then
        return
    end
    ExecuteWithDelay(250, function()
        ExecuteInGameThread(function()
            if not pc:IsValid() or not pc.Pawn:IsValid() then return end
            runAllActions({ pc = pc })
        end)
    end)
end

RegisterConsoleCommandHandler("autocollect", function(FullCommand, Parameters, Ar)
    autoCollect()
    return true
end)

RegisterKeyBind(Key.P, {ModifierKey.ALT}, autoCollect) -- Pickup, thus "P"
