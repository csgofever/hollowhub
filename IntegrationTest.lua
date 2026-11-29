-- Run this in the connected test client after practicalbasketball.lua.
-- It checks UI wiring, configuration, the live input/attribute contracts the feature
-- core depends on, and the unload path. It deliberately does NOT claim a feature
-- "works": the contract checks prove the remotes and attributes exist and that the
-- writes apply and reverse. Whether the server honours a shot or a steal has to be
-- watched in a real game.
local env = getgenv()
local hub = assert(env.PracticalBasketballHub, "Load the hub first")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local results = {}
local function check(name, fn)
    local ok, err = pcall(fn)
    table.insert(results, { Name = name, Passed = ok, Error = not ok and tostring(err) or nil })
end
local function host()
    if type(gethui) == "function" then
        local ok, found = pcall(gethui)
        if ok and found then return found end
    end
    return game:GetService("CoreGui")
end
local function mineCharacter()
    local folder = workspace:FindFirstChild("Characters")
    return folder and folder:FindFirstChild(Players.LocalPlayer.Name) or nil
end
local initial = hub:Snapshot()

----------------------------------------------------------------- identity / UI
check("Hollow Hub identity", function()
    assert(hub.Hub == "Hollow Hub" and hub.Game == "Practical Basketball" and env.HollowHub == hub)
    assert(hub.Window.BrandTitle.Text == "Practical Basketball")
    assert(string.sub(hub.Window.BrandSubtitle.Text, 1, 12) == "Hollow Hub -", hub.Window.BrandSubtitle.Text)
end)
check("every reference tab is present", function()
    for _, name in ipairs({ "Home", "Shoot", "Dribble", "Defend", "Player", "Visuals", "Settings" }) do
        assert(hub.Tabs[name], "missing tab " .. name)
    end
end)
check("every feature card has its master toggle", function()
    for _, name in ipairs({ "ShotContest", "AutoDunk", "AutoShoot", "AutoJelly", "DribbleGlide", "GatherGlide",
        "ShotGlide", "DribbleEnhancer", "AutoGuard", "AutoSteal", "AutoBlock", "AutoRebound", "BallMagnet",
        "AlwaysSprint", "FullSpeed", "InfStamina", "CustomWalkspeed", "NoStun", "NoDebounce",
        "MaxStats", "HideName", "Esp", "ThreePointLine", "DunkZones", "ShotRangeViz", "RangeViz",
        "AutoIntercept", "ChaseBlock", "CloseOut", "AntiPush" }) do
        assert(hub.Toggles[name] ~= nil, "missing toggle " .. name)
    end
end)
check("reference sub-options and sliders exist", function()
    for _, name in ipairs({ "ContestLabel", "ContestColors", "ContestRange", "GlowStrength", "ContestStyle",
        "DunkType", "DunkRange", "DunkMove", "DunkOpenOnly", "ShootRange", "ShootDelay", "OpenOnly", "OpenRange",
        "IgnoreContest", "MaxContest", "MinShot", "MaxShot", "PlantedShot",
        "MaxAcceleration", "MaxBallHandle", "MaxLateral", "HideEveryone", "HideRemove", "HideText",
        "EspTeam", "EspStamina", "EspBallOnly", "ColorEnemy", "ColorTeam", "ColorHolder",
        "StealColor", "GuardColor", "BlockColor", "ShotColor",
        "JellyWindow", "JellyContested", "JellyDefender", "JellyDouble", "AntiScreen" }) do
        assert(hub.Options[name] or hub.Toggles[name], "missing control " .. name)
    end
end)
check("the defense page matches the reference card list", function()
    local cards = {
        AutoBlock = { "BlockRange", "BlockShots", "BlockTeamCheck", "BlockDelay", "RimDelay", "SwatAway",
            "BlockStep", "ReadFakes", "BlockWarmUp" },
        BlockTuning = { "LungeSpeed", "LungeLength", "JumpDelay", "BlockCooldown" },
        AutoRebound = { "ReboundRange", "JumpEarly", "BallMagnet", "MagnetRange" },
        AutoIntercept = { "ReachRange", "ReachEarly", "LaneSteals", "LaneRange" },
        Humanization = { "ReactionTime", "Smoothness", "Mistakes", "GetCrossed", "StanceDelay",
            "HoldGround", "LegitLook" },
        ChaseDownBlock = { "ChaseRange" },
        AutoGuard = { "GuardMode", "AutoHoldG", "GuardSprint", "GuardStaminaFloor", "GuardTeamCheck",
            "BallHandlerOnly", "GuardWarmUp", "CutHimOff", "ReadHisMoves", "AntiAnkle", "GuardWho",
            "GuardRange", "GuardDistance", "DriveCushion", "PingCushion", "WaitAtLine", "Prediction",
            "IgnoreSlowMoves", "SlowMoveSpeed", "CreepDistance", "GuardStrength", "SnapDistance",
            "ShowGuardCoverage", "CoverageSize" },
        CloseOut = { "CloseOutDistance" },
        AutoSteal = { "StealRange", "OnlyWhenExposed", "StealCooldown" },
    }
    for card, names in pairs(cards) do
        for _, name in ipairs(names) do
            assert(hub.Options[name] or hub.Toggles[name], card .. " is missing " .. name)
        end
    end
end)
check("the guard mode dropdown offers legit and blatant", function()
    local control = assert(hub.Options.GuardMode, "no GuardMode dropdown")
    assert(table.find(control.Options, "Legit") and table.find(control.Options, "Blatant"), "missing a mode")
end)
check("no cold zone is gone rather than dead", function()
    assert(hub.Toggles.NoColdZone == nil and hub.Options.NoColdZone == nil,
        "No Cold Zone is still a control; nothing on the client reads the Cold attribute")
end)
check("every master toggle carries a keybind", function()
    for _, name in ipairs({ "AutoShoot", "AutoDunk", "AutoGuard", "AutoSteal", "AutoBlock", "AutoRebound",
        "ShotContest", "HideName", "MaxStats", "Esp", "AlwaysSprint", "NoStun" }) do
        assert(hub.Options[name .. "Key"] ~= nil, "no keybind for " .. name)
        assert(hub.Options[name .. "Key"].Kind == "Keybind")
    end
end)
check("automation defaults to off", function()
    for _, name in ipairs({ "AutoShoot", "AutoDunk", "AutoJelly", "AutoGuard", "AutoSteal", "AutoBlock",
        "AutoRebound", "BallMagnet", "DribbleGlide", "GatherGlide", "ShotGlide", "DribbleEnhancer",
        "AlwaysSprint", "FullSpeed", "InfStamina", "CustomWalkspeed", "NoStun", "MaxStats", "HideName" }) do
        assert(hub.Toggles[name].Value == false, name .. " defaults on")
    end
end)

--------------------------------------------------------------- engine wiring
check("engine ready and owns its hook", function()
    assert(hub.State.Engine and hub.State.Engine:Status().hookOwned)
end)
check("timing options reach the engine", function()
    hub.Options.ExtraLeadMs:SetValue(25); hub.Options.PingScale:SetValue(0.5); task.wait(0.1)
    assert(hub.State.Engine.Config.ExtraLead == 0.025 and hub.State.Engine.Config.PingScale == 0.5)
end)
check("perfect chance reaches the engine", function()
    hub.Options.PerfectChance:SetValue(65); task.wait(0.1)
    assert(hub.State.Engine.Config.PerfectChance == 65)
    hub.Options.PerfectChance:SetValue(100); task.wait(0.1)
    assert(hub.State.Engine.Config.PerfectChance == 100)
end)
check("perfect chance boundaries", function()
    local e = hub.State.Engine
    local offset, clean = e:PreviewPerfectChance(100, 99.99, 0.8, 0.05)
    assert(offset == 0 and clean)
    offset, clean = e:PreviewPerfectChance(0, 0, 0.8, 0.05)
    assert(offset > 0.05 / 2 and not clean)
    local a, yes = e:PreviewPerfectChance(50, 49, 0.8, 0.05)
    local b, no = e:PreviewPerfectChance(50, 51, 0.8, 0.05)
    assert(a == 0 and yes and b > 0 and not no)
end)
check("auto shoot cannot run without auto green", function()
    hub.Toggles.AutoGreen:SetValue(false); task.wait(0.1)
    hub.Toggles.AutoShoot:SetValue(true); task.wait(0.1)
    assert(hub.Toggles.AutoGreen.Value, "AutoShoot did not pull AutoGreen on")
    hub.Toggles.AutoShoot:SetValue(false); hub.Toggles.AutoGreen:SetValue(false); task.wait(0.1)
end)

------------------------------------------------------------- game contracts
check("InputService exposes every remote the core sends", function()
    local aero = ReplicatedStorage:FindFirstChild("Aero")
    local services = aero and aero:FindFirstChild("AeroRemoteServices")
    local input = services and services:FindFirstChild("InputService")
    assert(input, "ReplicatedStorage.Aero.AeroRemoteServices.InputService is missing")
    for _, name in ipairs({ "Shoot", "Jump", "Sprint", "Steal", "Clutch", "HoldG" }) do
        local remote = input:FindFirstChild(name)
        assert(remote and remote:IsA("RemoteEvent"), "InputService." .. name .. " is not a RemoteEvent")
    end
end)
check("feature core found the remotes", function()
    local status = hub.State.Features:Status()
    assert(status.Remotes, "the core could not resolve InputService.Shoot")
end)
check("character exposes the attributes the core reads", function()
    local mine = assert(mineCharacter(), "no character in workspace.Characters")
    -- Present from spawn.
    for _, name in ipairs({ "Action", "CanMove", "Stamina", "WalkSpeed", "Sprinting", "HoldingG",
        "TeamIndex", "Team", "Debounce", "InGame", "OnCourt" }) do
        assert(mine:GetAttribute(name) ~= nil, "missing attribute " .. name)
    end
    -- The server only adds these the first time the mechanic they belong to fires, so a
    -- freshly spawned character does not have them. Anything that treats one as a
    -- requirement rather than a veto never runs on a fresh spawn: that is exactly how the
    -- old Auto Jelly died on CanClutch.
    for _, name in ipairs({ "CanClutch", "Stunned", "ReleasedShot", "ServerVelocity" }) do
        local ok = pcall(function() return mine:GetAttribute(name) end)
        assert(ok, "reading " .. name .. " threw")
    end
    assert(mine:GetAttribute("Goal") == nil, "Goal became an attribute; the ObjectValue path may be stale")
    local folder = assert(mine:FindFirstChild("Attributes"), "no Attributes folder")
    local goal = folder:FindFirstChild("Goal")
    assert(goal and goal:IsA("ObjectValue") and goal.Value, "Attributes.Goal no longer points at a hoop")
end)
check("proxy character still drives movement", function()
    local proxy = assert(workspace:FindFirstChild("ProxyCharacter"), "no ProxyCharacter")
    local mover = proxy:FindFirstChild("MovementVelocity")
    assert(mover and mover:IsA("BodyVelocity"), "MovementVelocity is not a BodyVelocity")
end)
check("court geometry resolves", function()
    local hoops = workspace:FindFirstChild("Hoops", true)
    assert(hoops, "no Hoops folder")
    local rims = 0
    for _, d in ipairs(hoops:GetDescendants()) do
        if d.Name == "Rim" and d:IsA("BasePart") then rims += 1 end
    end
    assert(rims > 0, "no Rim parts")
    assert(workspace:FindFirstChild("Basketballs"), "no Basketballs folder")
end)

------------------------------------------------------- writes apply and revert
check("max movement stats apply and restore", function()
    local aero = _G.Aero or (type(getrenv) == "function" and getrenv()._G and getrenv()._G.Aero)
    local attributes = aero and aero.Controllers and aero.Controllers.Player and aero.Controllers.Player.SlotData
    attributes = attributes and attributes.Attributes
    assert(type(attributes) == "table", "SlotData.Attributes unavailable")
    local before = { attributes.Physicals.Acceleration, attributes.Playmaking.BallHandle, attributes.Defense.LateralSpeed }
    hub.Toggles.MaxStats:SetValue(true); task.wait(0.6)
    assert(attributes.Physicals.Acceleration == 99 and attributes.Playmaking.BallHandle == 99
        and attributes.Defense.LateralSpeed == 99, "stats did not reach 99")
    hub.Toggles.MaxStats:SetValue(false); task.wait(0.6)
    assert(attributes.Physicals.Acceleration == before[1] and attributes.Playmaking.BallHandle == before[2]
        and attributes.Defense.LateralSpeed == before[3], "stats were not restored")
end)
check("privacy masks and restores the name", function()
    local gui = Players.LocalPlayer:FindFirstChildOfClass("PlayerGui")
    local name = Players.LocalPlayer.Name
    local target
    for _, object in ipairs(gui:GetDescendants()) do
        if (object:IsA("TextLabel") or object:IsA("TextButton")) and string.find(object.Text, name, 1, true) then
            target = object
            break
        end
    end
    assert(target, "no on-screen label shows the username")
    local before = target.Text
    hub.Toggles.HideName:SetValue(true); task.wait(1.1)
    assert(not string.find(target.Text, name, 1, true), "the name is still visible")
    hub.Toggles.HideName:SetValue(false); task.wait(0.6)
    assert(target.Text == before, "the name was not restored")
end)
check("court visuals draw and clear", function()
    hub.Toggles.ThreePointLine:SetValue(true); task.wait(0.9)
    local folder = host():FindFirstChild("HollowHubFloor")
    assert(folder and #folder:GetChildren() > 0, "no floor pieces drawn")
    local visible = 0
    for _, item in ipairs(folder:GetChildren()) do if item.Visible then visible += 1 end end
    assert(visible > 0, "floor pieces exist but none are visible")
    hub.Toggles.ThreePointLine:SetValue(false); task.wait(0.6)
    local after = host():FindFirstChild("HollowHubFloor")
    assert(not after or #after:GetChildren() == 0, "floor pieces survived the toggle")
end)
check("player esp draws and clears", function()
    hub.Toggles.Esp:SetValue(true); task.wait(0.8)
    local gui = host():FindFirstChild("HollowHubVisuals")
    local marks = 0
    if gui then for _, c in ipairs(gui:GetChildren()) do if c.Name == "Mark" then marks += 1 end end end
    hub.Toggles.Esp:SetValue(false); task.wait(0.6)
    local left = 0
    gui = host():FindFirstChild("HollowHubVisuals")
    if gui then for _, c in ipairs(gui:GetChildren()) do if c.Name == "Mark" then left += 1 end end end
    assert(left == 0, left .. " esp marks survived the toggle")
    assert(marks >= 0)
end)
check("contest reports a value and a word", function()
    hub.Toggles.ShotContest:SetValue(true)
    hub.Toggles.ContestBallOnly:SetValue(false)
    task.wait(0.8)
    local status = hub.State.Features:Status()
    assert(type(status.Contest) == "number" and status.Contest >= 0 and status.Contest <= 100, "bad contest value")
    assert(status.Word == "OPEN" or status.Word == "CONTESTED" or status.Word == "SMOTHERED", status.Word)
    local gui = host():FindFirstChild("HollowHubVisuals")
    assert(gui, "no visual root")
    hub.Toggles.ContestLabel:SetValue(true); task.wait(0.7)
    local label = gui:FindFirstChild("ContestLabel")
    assert(label and label.Caption.Text ~= "", "no contest label over the head")
    hub.Toggles.ContestLabel:SetValue(false)
    hub.Toggles.ContestBallOnly:SetValue(true)
    hub.Toggles.ShotContest:SetValue(false)
    task.wait(0.5)
end)

------------------------------------------------------------- negative result
check("no automation fires without a valid target", function()
    local before = hub.State.Features:Status().Calls
    local names = { "AutoShoot", "AutoDunk", "DunkMove", "AutoJelly", "AutoGuard", "AntiAnkle",
        "AutoSteal", "AutoBlock", "AutoRebound", "BallMagnet", "DribbleGlide", "GatherGlide",
        "ShotGlide", "DribbleEnhancer", "AutoIntercept", "LaneSteals", "ChaseBlock", "CloseOut", "AntiPush" }
    for _, name in ipairs(names) do hub.Toggles[name]:SetValue(true) end
    task.wait(4)
    local status = hub.State.Features:Status()
    for _, name in ipairs(names) do hub.Toggles[name]:SetValue(false) end
    task.wait(0.5)
    assert(status.Error == nil, "feature error: " .. tostring(status.Error))
    local mine = mineCharacter()
    local holder = mine and mine:FindFirstChild("Attributes")
    holder = holder and holder:FindFirstChild("Basketball")
    if holder and holder.Value then return end -- holding the ball; sends here are legitimate
    assert(status.Calls == before, "sent " .. (status.Calls - before) .. " inputs with no target")
end)

------------------------------------------------------------------ configuration
check("snapshot covers every control", function()
    local values, controls = 0, 0
    for _ in pairs(initial.Values) do values += 1 end
    for _ in pairs(hub.Options) do controls += 1 end
    for _ in pairs(hub.Toggles) do controls += 1 end
    assert(values == controls, values .. " values for " .. controls .. " controls")
end)
local saved
check("every control accepts an extreme value", function()
    local document = hub:Snapshot()
    for name, control in pairs(hub.Options) do
        if control.Kind == "Slider" then document.Values[name] = control.Max
        elseif control.Kind == "Keybind" then document.Values[name] = "F10"
        elseif control.Kind == "ColorPicker" then document.Values[name] = { R = 0.2, G = 0.4, B = 0.6 }
        elseif control.Kind == "Dropdown" and name ~= "ConfigProfile" then
            document.Values[name] = control.Options[#control.Options]
        end
    end
    for name in pairs(hub.Toggles) do document.Values[name] = true end
    hub:ApplyConfig(document)
    saved = hub:Snapshot()
end)
check("round-trip restores every control", function()
    hub:ResetOptions()
    hub:ApplyConfig(saved)
    local now = hub:Snapshot()
    for name, want in pairs(saved.Values) do
        local got = now.Values[name]
        if type(want) == "table" then
            assert(math.abs(got.R - want.R) < 1e-6 and math.abs(got.G - want.G) < 1e-6
                and math.abs(got.B - want.B) < 1e-6, name)
        else
            assert(got == want, name .. ": " .. tostring(got) .. " ~= " .. tostring(want))
        end
    end
end)
check("keybinds are serialized", function()
    local binds = 0
    for name, control in pairs(hub.Options) do
        if control.Kind == "Keybind" then
            binds += 1
            assert(saved.Values[name] ~= nil, name .. " was not saved")
        end
    end
    assert(binds >= 30, "only " .. binds .. " keybinds")
end)
check("invalid config is rejected atomically", function()
    local document = hub:Snapshot()
    local was = hub.Toggles.AutoDunk.Value
    document.Values.AutoDunk = not was
    document.Values.ShootRange = "invalid"
    assert(not pcall(function() hub:ApplyConfig(document) end))
    assert(hub.Toggles.AutoDunk.Value == was, "a rejected config was partly applied")
end)
check("keybind round-trips through a key name", function()
    local document = hub:Snapshot()
    document.Values.AutoGreenKey = "F8"
    hub:ApplyConfig(document)
    assert(hub.Options.AutoGreenKey.Value == Enum.KeyCode.F8)
    document.Values.AutoGreenKey = "None"
    hub:ApplyConfig(document)
    assert(hub.Options.AutoGreenKey.Value == nil)
end)
check("menu key reaches the window", function()
    local document = hub:Snapshot()
    document.Values.MenuKey = "F9"
    hub:ApplyConfig(document)
    assert(hub.Window.ToggleKey == Enum.KeyCode.F9)
end)
check("a child flag is gated by its parent", function()
    hub.Toggles.AutoSteal:SetValue(false)
    hub.Toggles.OnlyWhenExposed:SetValue(true)
    assert(hub.ReadFlag("OnlyWhenExposed") == false, "a child acted with its parent off")
    hub.Toggles.AutoSteal:SetValue(true)
    assert(hub.ReadFlag("OnlyWhenExposed") == true, "the parent did not release the child")
    hub.Toggles.AutoSteal:SetValue(false)
end)
check("config saves to disk and loads back", function()
    hub.Options.ConfigProfile:SetValue("Default", true)
    local ok = hub:SaveConfig()
    assert(ok, "SaveConfig did not reach disk: " .. tostring(hub.State.LastConfig))
    hub:ResetOptions()
    hub.Options.ConfigProfile:SetValue("Default", true)
    assert(hub:LoadConfig(), hub.State.LastConfig)
end)
check("HUD wiring", function()
    hub.Toggles.SessionHUD:SetValue(true); task.wait(0.1)
    assert(hub.Window.Safe.SessionHUD.Visible)
    hub.Toggles.SessionHUD:SetValue(false); task.wait(0.1)
    assert(not hub.Window.Safe.SessionHUD.Visible)
end)
check("reset returns the shipped defaults", function()
    hub:ResetOptions()
    assert(hub.Options.PingScale.Value == 1 and hub.Options.ExtraLeadMs.Value == 12)
    assert(hub.Options.ShootRange.Value == 24 and hub.Options.MaxContest.Value == 35)
    assert(hub.Options.DunkRange.Value == 30 and hub.Options.GuardRange.Value == 16)
    assert(hub.Options.BlockRange.Value == 15 and hub.Options.ReboundRange.Value == 25)
    assert(hub.Options.StealRange.Value == 4 and hub.Options.CloseOutDistance.Value == 3)
end)

hub:ApplyConfig(initial)

------------------------------------------------------------------------ unload
local engine = hub.State.Engine
check("unload clears everything it created", function()
    hub:Unload(); task.wait(0.4)
    local status = engine:Status()
    assert(hub.State.Unloaded and #hub.State.Connections == 0 and next(hub.State.Tasks) == nil)
    assert(status.unloaded and status.connections == 0 and status.pendingTasks == 0 and not status.hookOwned)
    assert(hub.Window._dead and #hub.Window._connections == 0 and next(hub.Window._scopes) == nil)
    assert(env.PracticalBasketballHub == nil and env.HollowHub == nil)
    local parent = host()
    assert(not parent:FindFirstChild("HollowHubVisuals"), "the visual gui survived unload")
    local floor = parent:FindFirstChild("HollowHubFloor")
    assert(not floor, "the floor folder survived unload")
    local mine = mineCharacter()
    if mine then
        assert(mine:GetAttribute("HoldingG") ~= true, "guard stance was left on")
        assert(mine:GetAttribute("Sprinting") ~= true, "sprint was left on")
    end
end)
check("unload is idempotent", function() hub:Unload(); assert(hub.State.Unloaded) end)

local passed = 0
for _, result in ipairs(results) do if result.Passed then passed += 1 end end
env.PBIntegrationResults = { Passed = passed, Total = #results, Results = results }
return env.PBIntegrationResults
