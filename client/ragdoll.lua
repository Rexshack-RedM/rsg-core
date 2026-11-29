-- Ragdoll toggle to get out of stuck animations (merged from rsg-ragdoll). Settings: RSGConfig.Ragdoll
local Config = RSGConfig.Ragdoll

local active = false
local startedAt = 0
local nextAllowed = 0
local blockers = {} -- [resource] = true while that resource blocks ragdoll

-- some ped natives return 1/0 in RedM, and 0 is truthy in Lua
local function yes(v) return v == true or v == 1 end

local function notify(key, ...)
    RSGCore.Functions.Notify({ id = 'rsg-core-ragdoll', title = locale('ragdoll.title'), description = locale('ragdoll.' .. key, ...), type = 'error', duration = 3000 })
end

-- states the ragdoll must never be able to break out of
local function getBlockReason(ped)
    if not LocalPlayer.state.isLoggedIn then return 'blocked_now' end
    if next(blockers) then return 'blocked_now' end

    local data = RSGCore.Functions.GetPlayerData()
    local meta = data and data.metadata or {}

    if meta.isdead or yes(IsEntityDead(ped)) then return 'blocked_dead' end

    if meta.ishandcuffed
        or yes(IsPedCuffed(ped))
        -- IS_PED_HOGTIED, IS_PED_BEING_HOGTIED, IS_PED_LASSOED (natives/db/PED.md)
        or yes(Citizen.InvokeNative(0x3AA24CCC0D451379, ped, Citizen.ResultAsInteger()))
        or yes(Citizen.InvokeNative(0xD453BB601D4A606E, ped, Citizen.ResultAsInteger()))
        or yes(Citizen.InvokeNative(0x9682F850056C9ADE, ped, Citizen.ResultAsInteger()))
        or yes(IsEntityAttachedToAnyPed(ped)) -- escorted or carried
    then
        return 'blocked_restrained'
    end

    if yes(IsPedSwimming(ped)) then return 'blocked_water' end
    if yes(IsPedInAnyVehicle(ped, false)) then return 'blocked_vehicle' end
    if not Config.AllowMounted and yes(IsPedOnMount(ped)) then return 'blocked_mounted' end
end

-- the ragdoll times out on its own shortly after we stop refreshing it, so the ped gets up naturally
local function stopRagdoll()
    if not active then return end
    active = false
    nextAllowed = GetGameTimer() + Config.Cooldown
end

local function freePed(ped)
    if Config.DetachFromObjects and yes(IsEntityAttachedToAnyObject(ped)) then
        DetachEntity(ped, true, true)
    end
    if Config.Unfreeze then FreezeEntityPosition(ped, false) end
    if Config.ClearTasks then
        ClearPedTasksImmediately(ped, true, true)
        ClearPedSecondaryTask(ped) -- upper body animations
    end
    if Config.ResetInvBusy then LocalPlayer.state:set('inv_busy', false, true) end
    SetPedCanRagdoll(ped, true)
end

local function startRagdoll()
    local now = GetGameTimer()
    if now < nextAllowed then
        return notify('cooldown', math.ceil((nextAllowed - now) / 1000))
    end

    local ped = PlayerPedId()
    local reason = getBlockReason(ped)
    if reason then return notify(reason) end

    freePed(ped)
    active = true
    startedAt = now

    CreateThread(function()
        local thisRun = startedAt
        while active and startedAt == thisRun do
            local current = PlayerPedId()
            local elapsed = GetGameTimer() - startedAt

            if getBlockReason(current) or (Config.MaxDuration > 0 and elapsed >= Config.MaxDuration) then
                stopRagdoll()
                break
            end

            if yes(IsPedRagdoll(current)) then
                ResetPedRagdollTimer(current) -- keep the player down
            else
                SetPedToRagdoll(current, 1000, 1000, 0, false, false, false)
            end
            Wait(0)
        end
    end)
end

local function toggleRagdoll()
    if not active then return startRagdoll() end
    if GetGameTimer() - startedAt >= Config.MinDuration then stopRagdoll() end
end

-- public API (exported in client/api.lua). Defined even when disabled so callers never error
function RSGCore.Functions.IsRagdolling() return active end

function RSGCore.Functions.StopRagdoll() stopRagdoll() end

-- lets other client scripts block ragdoll, e.g. during a minigame or an event
function RSGCore.Functions.SetRagdollBlocked(state)
    local resource = GetInvokingResource() or GetCurrentResourceName()
    blockers[resource] = state and true or nil
    if state then stopRagdoll() end
end

RegisterNetEvent('RSGCore:Client:OnPlayerUnload', stopRagdoll)

AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() then
        active = false
        if Config.Enabled then TriggerEvent('chat:removeSuggestion', '/' .. Config.Command) end
    else
        blockers[resource] = nil
    end
end)

if not Config.Enabled then return end

RegisterCommand(Config.Command, function() toggleRagdoll() end, false)
TriggerEvent('chat:addSuggestion', '/' .. Config.Command, locale('ragdoll.command_help'))

if Config.UseKeyMapping then
    RSGCore.Functions.RegisterKey('rsgcore_ragdoll', locale('ragdoll.key'), Config.Key, toggleRagdoll, nil, {
        canTrigger = function() return not IsPauseMenuActive() end,
    })
else
    CreateThread(function()
        local control = RSGShared.Keybinds[Config.Key]
        if not control then
            return print(('^1[rsg-core] unknown RSGConfig.Ragdoll.Key "%s"^7'):format(tostring(Config.Key)))
        end
        while true do
            Wait(0)
            if IsControlJustPressed(0, control) and not IsNuiFocused() and not IsPauseMenuActive() then
                toggleRagdoll()
            end
        end
    end)
end
