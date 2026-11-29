-- Hollow Hub / Practical Basketball. Upload HBUI.lua to this exact raw URL.
local RAW_GITHUB_UI_URL = "https://raw.githubusercontent.com/csgofever/hollowhub/main/HBUI.lua"
local Library = loadstring(game:HttpGet(RAW_GITHUB_UI_URL))()
assert(type(Library)=="table" and type(Library.CreateWindow)=="function" and (tonumber(Library.Version) or 0)>=3,
    "Upload the updated Hollow Hub HBUI.lua before running this script")
local Identity = { Hub = "Hollow Hub", Game = "Practical Basketball" }
local Environment = type(getgenv)=="function" and getgenv() or _G
local LibrarySource = RAW_GITHUB_UI_URL
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local HttpService = game:GetService("HttpService")
local LocalPlayer = Players.LocalPlayer
assert(LocalPlayer, "Practical Basketball must run on the client")

local PreviousHub = Environment.HollowHub or Environment.PracticalBasketballHub
if type(PreviousHub)=="table" and type(PreviousHub.Unload)=="function" then PreviousHub:Unload() end
-- Retire the previous standalone controller before installing another hook.
if Environment.PBAutoGreen and type(Environment.PBAutoGreen.Unload) == "function" then Environment.PBAutoGreen:Unload() end

local CreateAutoGreen = (function()
-- AUTO_GREEN_FACTORY
end)()
local CreateFeatures = (function()
-- FEATURE_FACTORY
end)()

local Window = Library:CreateWindow({
    Name = "HollowHub_PracticalBasketball", Title = Identity.Game, LogoText = "HB",
    FooterTitle = LocalPlayer.DisplayName, FooterSubtitle = "Lifetime / Status: Active",
})
local Options, Toggles = Window.Options, Window.Toggles
local State = {
    LibrarySource = LibrarySource,
    Unloaded = false, Connections = {}, Tasks = {}, Engine = nil, EngineError = nil,
    StartedAt = os.clock(), Inputs = {}, LastKey = "None", Fps = 0,
    ConfigRoot = "HollowHub", ConfigDirectory = "HollowHub/PracticalBasketball", MemoryConfigs = {}, LastConfig = "Not loaded",
}
local Hub = { Name = Identity.Hub, Hub = Identity.Hub, Game = Identity.Game,
    Library = Library, Window = Window, Options = Options, Toggles = Toggles, State = State }
Environment.HollowHub = Hub
Environment.PracticalBasketballHub = Hub

local function Connect(signal, callback)
    local connection = signal:Connect(function(...)
        if not State.Unloaded then callback(...) end
    end)
    table.insert(State.Connections, connection)
    return connection
end
local function Spawn(callback)
    local thread = coroutine.create(function()
        local ok, err = pcall(callback)
        State.Tasks[coroutine.running()] = nil
        if not ok and not State.Unloaded then warn("[Practical Basketball] " .. tostring(err)) end
    end)
    State.Tasks[thread] = true
    task.spawn(thread)
    return thread
end
local function Character()
    local folder = workspace:FindFirstChild("Characters")
    return (folder and folder:FindFirstChild(LocalPlayer.Name)) or LocalPlayer.Character
end
local function finite(value)
    return type(value) == "number" and value == value and math.abs(value) < math.huge
end

-- A sub-option is dead while its card's master toggle is off. The feature core sees
-- the gated value, so a child toggle can never act on its own.
local Parent = {
    AutoCalibrate = "AutoGreen",
    ContestLabel = "ShotContest", ContestColors = "ShotContest", ContestBallOnly = "ShotContest",
    ContestWho = "ShotContest",
    OpenOnly = "AutoShoot", PlantedShot = "AutoShoot",
    DunkMove = "AutoDunk", DunkOpenOnly = "AutoDunk",
    JellyContested = "AutoJelly", JellyDouble = "AutoJelly",
    AntiScreen = "AntiPush",
    AutoHoldG = "AutoGuard", GuardSprint = "AutoGuard", GuardTeamCheck = "AutoGuard",
    BallHandlerOnly = "AutoGuard", GuardWarmUp = "AutoGuard", CutHimOff = "AutoGuard",
    ReadHisMoves = "AutoGuard", AntiAnkle = "AutoGuard", IgnoreSlowMoves = "AutoGuard",
    PingCushion = "AutoGuard", ShowGuardCoverage = "AutoGuard", HoldGround = "AutoGuard",
    BlockTeamCheck = "AutoBlock", SwatAway = "AutoBlock", BlockWarmUp = "AutoBlock",
    ReadFakes = "AutoBlock", BlockStep = "AutoBlock",
    ReachEarly = "AutoIntercept", LaneSteals = "AutoIntercept",
    OnlyWhenExposed = "AutoSteal",
    BallMagnet = "AutoRebound",
    MaxAcceleration = "MaxStats", MaxBallHandle = "MaxStats", MaxLateral = "MaxStats",
    EspTeam = "Esp", EspStamina = "Esp", EspBallOnly = "Esp",
    HideEveryone = "HideName", HideRemove = "HideName",
}
Hub.Parent = Parent

-- UI construction is separate from the feature handlers.
local Tabs = {
    Home = Window:CreateTab({ Name = "Home", Icon = "home" }),
    Shoot = Window:CreateTab({ Name = "Shoot", Icon = "target" }),
    Dribble = Window:CreateTab({ Name = "Dribble", Icon = "activity" }),
    Defend = Window:CreateTab({ Name = "Defend", Icon = "shield" }),
    Player = Window:CreateTab({ Name = "Player", Icon = "user" }),
    Visuals = Window:CreateTab({ Name = "Visuals", Icon = "eye" }),
    Settings = Window:CreateTab({ Name = "Settings", Icon = "settings" }),
}
Hub.Tabs = Tabs

local Session = Tabs.Home:CreateSection({ Title = "This Session", Icon = "home", Column = 1 })
local SessionStats = Session:AddLabel("Shots: 0 perfect of 0 (0%)")
local Uptime = Session:AddLabel("Uptime: 0m 00s")
Session:AddLabel("Place: " .. tostring(game.PlaceId))
local Performance = Tabs.Home:CreateSection({ Title = "Performance", Icon = "activity", Column = 1 })
local PerformanceText = Performance:AddLabel("Measuring frame rate...")
local Action = Performance:AddLabel("Action: Idle")
local Movement = Performance:AddLabel("Movement: unavailable")
local Learning = Tabs.Home:CreateSection({ Title = "AutoGreen", Icon = "target", Column = 2 })
local EngineStatus = Learning:AddLabel("Engine: Starting")
local LastShot = Learning:AddLabel("Last timing: None")
local MeterStatus = Learning:AddParagraph({ Title = "Meter", Content = "Waiting for a shot" })
local MessageCard = Tabs.Home:CreateSection({ Title = "Status", Icon = "shield", Column = 2 })
local Message = MessageCard:AddLabel("Ready")
local Wiring = MessageCard:AddLabel("Input remotes: checking")
local Contest = MessageCard:AddLabel("Contest: off")

-- Data-driven control builder. "bind" adds a keybind that flips the toggle, and every
-- Flag and every bind Flag lands in the saved configuration automatically.
local function Build(section, items)
    for _, item in ipairs(items) do
        local kind = item[1]
        if kind == "toggle" then
            local control = section:AddToggle({ Name = item[2], Flag = item[3], Default = item[4] == true })
            if item.bind then
                section:AddKeybind({ Name = "Bind: " .. item[2], Flag = item[3] .. "Key", Default = item.bind ~= true and item.bind or nil,
                    Callback = function() control:SetValue(not control.Value) end })
            end
        elseif kind == "slider" then
            section:AddSlider({ Name = item[2], Flag = item[3], Default = item[4],
                Min = item[5], Max = item[6], Increment = item[7] })
        elseif kind == "dropdown" then
            section:AddDropdown({ Name = item[2], Flag = item[3], Default = item[4], Options = item[5] })
        elseif kind == "color" then
            section:AddColorPicker({ Name = item[2], Flag = item[3], Default = item[4] })
        elseif kind == "label" then
            section:AddParagraph({ Title = item[2], Content = item[3] })
        end
    end
end

----------------------------------------------------------------------
-- Shoot
----------------------------------------------------------------------
local Green = Tabs.Shoot:CreateSection({ Title = "Auto Green", Icon = "target", Column = 1 })
Green:AddParagraph({ Title = "Hold to shoot", Content = "Hold your normal shoot input. The controller releases it on the green using the replicated meter, geometry, and timing feedback." })
Build(Green, {
    { "toggle", "Auto Green", "AutoGreen", false, bind = Enum.KeyCode.F6 },
    { "slider", "Release timing (ms)", "ExtraLeadMs", 12, 0, 100, 1 },
    { "slider", "Ping compensation", "PingScale", 1, 0, 2, 0.05 },
    { "slider", "Perfect Chance (%)", "PerfectChance", 100, 0, 100, 1 },
    { "toggle", "Self calibrate", "AutoCalibrate", true },
    { "toggle", "Debug diagnostics", "Debug", false },
    { "toggle", "Dunk release sync", "DunkRelease", true },
    { "slider", "Dunk release delay (ms)", "DunkDelayMs", 60, 0, 300, 5 },
})
local CalibrationText = Green:AddLabel("Calibrated meters: 0")
Green:AddButton({ Name = "Reset Calibration", Callback = function()
    if State.Engine then
        State.Engine:ResetCalibration(); Message:Set("Calibration reset")
        Window:Notify({Id="calibration",Title="Calibration Reset",Content="Learned meter data has been cleared."})
    else Window:Notify({Title="AutoGreen",Content="The engine is not ready yet."}) end
end })
Green:AddParagraph({Title="Natural timing",Content="100% selects the exact calculated target. Lower values choose a varied target on some shots. This is a target-selection chance, not a guaranteed scoring percentage."})

local ContestCard = Tabs.Shoot:CreateSection({ Title = "Shot Contest", Icon = "shield", Column = 2 })
ContestCard:AddParagraph({ Title = "Shot Contest", Content = "Shows how contested your shot is: open, contested or smothered." })
Build(ContestCard, {
    { "toggle", "Shot Contest", "ShotContest", false, bind = true },
    { "toggle", "Contest Label Over Head", "ContestLabel", false, bind = true },
    { "toggle", "Contest Colors On Character", "ContestColors", true, bind = true },
    { "slider", "Contest radius", "ContestRange", 6, 2, 20, 0.5 },
    { "slider", "Label height", "ContestHeight", 4.2, 2, 8, 0.1 },
    { "slider", "Label view range", "ContestViewRange", 120, 20, 400, 10 },
    { "slider", "Label opacity (%)", "ContestOpacity", 85, 10, 100, 1 },
    { "slider", "Label text size", "ContestTextSize", 13, 8, 30, 1 },
    { "slider", "Character glow (%)", "GlowStrength", 60, 5, 100, 1 },
    { "toggle", "Only with the ball", "ContestBallOnly", true },
    { "toggle", "Name who is covering", "ContestWho", true },
    { "dropdown", "Label style", "ContestStyle", "Percent", { "Percent", "Bar" } },
    { "dropdown", "Label color", "ContestColorMode", "Contest Colors", { "Contest Colors", "Custom" } },
    { "color", "Custom label color", "ContestLabelColor", Color3.fromRGB(255, 255, 255) },
})

local DunkCard = Tabs.Shoot:CreateSection({ Title = "Auto Dunk", Icon = "activity", Column = 1 })
DunkCard:AddParagraph({ Title = "Auto Dunk", Content = "Dunks from the right spot when a rim is ahead." })
Build(DunkCard, {
    { "toggle", "Auto Dunk", "AutoDunk", false, bind = true },
    { "dropdown", "Dunk Type", "DunkType", "Both", { "Both", "Driving Only", "Standing Only" } },
    { "slider", "Dunk range", "DunkRange", 30, 5, 40, 0.5 },
    { "toggle", "Drive into the dunk", "DunkMove", false, bind = true },
    { "toggle", "Only when open", "DunkOpenOnly", false, bind = true },
    { "slider", "Open range", "DunkOpenRange", 6, 1, 20, 0.5 },
})

local ShootCard = Tabs.Shoot:CreateSection({ Title = "Auto Shoot", Icon = "target", Column = 2 })
ShootCard:AddParagraph({ Title = "Auto Shoot", Content = "Takes the shot when you are open and in range. Auto Green owns the release, so it switches on with this." })
Build(ShootCard, {
    { "toggle", "Auto Shoot", "AutoShoot", false, bind = true },
    { "slider", "Shoot range (studs)", "ShootRange", 24, 5, 120, 1 },
    { "slider", "Shoot delay (ms)", "ShootDelay", 300, 0, 1500, 10 },
    { "toggle", "Only When Open", "OpenOnly", false, bind = true },
    { "slider", "Open range (studs)", "OpenRange", 6, 1, 20, 0.5 },
    { "slider", "Ignore contest (%)", "IgnoreContest", 0, 0, 100, 1 },
    { "slider", "Max contest (%)", "MaxContest", 35, 0, 100, 1 },
    { "slider", "Min shot distance", "MinShot", 0, 0, 40, 1 },
    { "slider", "Max shot distance", "MaxShot", 120, 10, 120, 1 },
    { "toggle", "Planted Shot", "PlantedShot", false, bind = true },
    { "label", "Defender check", "The open and contest checks use the contest radius from the Shot Contest card." },
})

----------------------------------------------------------------------
-- Dribble
----------------------------------------------------------------------
Build(Tabs.Dribble:CreateSection({ Title = "Dribble Glide", Icon = "activity", Column = 1 }), {
    { "toggle", "Dribble Glide", "DribbleGlide", false, bind = true },
    { "slider", "Top Speed", "DribbleGlideSpeed", 10, 1, 27, 0.5 },
    { "slider", "Strength (%)", "DribbleGlideStrength", 30, 0, 100, 1 },
    { "slider", "Length (ms)", "DribbleGlideTime", 350, 100, 1200, 10 },
})
Build(Tabs.Dribble:CreateSection({ Title = "Gather Step Glide", Icon = "activity", Column = 2 }), {
    { "toggle", "Gather Step Glide", "GatherGlide", false, bind = true },
    { "slider", "Top Speed", "GatherGlideSpeed", 14, 1, 27, 0.5 },
    { "slider", "Strength (%)", "GatherGlideStrength", 100, 0, 100, 1 },
    { "slider", "Length (ms)", "GatherGlideTime", 500, 100, 1200, 10 },
})
Build(Tabs.Dribble:CreateSection({ Title = "Shot Glide", Icon = "activity", Column = 1 }), {
    { "toggle", "Shot Glide", "ShotGlide", false, bind = true },
    { "slider", "Top Speed", "ShotGlideSpeed", 10, 1, 27, 0.5 },
    { "slider", "Strength (%)", "ShotGlideStrength", 60, 0, 100, 1 },
    { "slider", "Length (ms)", "ShotGlideTime", 440, 100, 1200, 10 },
})
Build(Tabs.Dribble:CreateSection({ Title = "Dribble Enhancer", Icon = "activity", Column = 2 }), {
    { "toggle", "Dribble Enhancer", "DribbleEnhancer", false, bind = true },
    { "slider", "Enhancer amount", "DribbleEnhancerAmount", 0.02, 0, 0.25, 0.01 },
})
local JellyCard = Tabs.Dribble:CreateSection({ Title = "Auto Jelly", Icon = "activity", Column = 1 })
JellyCard:AddParagraph({ Title = "Auto Jelly", Content = "Fires the clutch input early in the gather, not after the shot is already up." })
Build(JellyCard, {
    { "toggle", "Auto Jelly", "AutoJelly", false, bind = true },
    { "slider", "Jelly chance (%)", "JellyChance", 100, 0, 100, 1 },
    { "slider", "Rim radius", "JellyRange", 13, 4, 25, 0.5 },
    { "slider", "Input window (ms)", "JellyWindow", 400, 80, 900, 10 },
    { "toggle", "Only when contested", "JellyContested", false, bind = true },
    { "slider", "Defender radius", "JellyDefender", 8, 2, 20, 0.5 },
    { "toggle", "Double clutch", "JellyDouble", false, bind = true },
})
local PushCard = Tabs.Dribble:CreateSection({ Title = "Anti Push", Icon = "activity", Column = 2 })
PushCard:AddParagraph({ Title = "Anti Push", Content = "Bumping a defender while you dribble stamps a push timer that kills your acceleration for 0.4s and your dribble boost for a full second. This clears it." })
Build(PushCard, {
    { "toggle", "Anti Push", "AntiPush", false, bind = true },
    { "toggle", "Also clear screens", "AntiScreen", false, bind = true },
})
local InputCard = Tabs.Dribble:CreateSection({ Title = "Input Monitor", Icon = "key", Column = 2 })
InputCard:AddToggle({ Name = "Monitor keyboard", Default = true, Flag = "MonitorInput" })
local LastInput = InputCard:AddLabel("Last key: None")

----------------------------------------------------------------------
-- Defend
----------------------------------------------------------------------
local BlockCard = Tabs.Defend:CreateSection({ Title = "Auto Block", Icon = "shield", Column = 1 })
BlockCard:AddParagraph({ Title = "Auto Block", Content = "Jumps on its own when you are in front of the shooter, timed to the release." })
Build(BlockCard, {
    { "toggle", "Auto Block", "AutoBlock", false, bind = true },
    { "slider", "Range", "BlockRange", 15, 3, 30, 0.5 },
    { "dropdown", "Shots To Block", "BlockShots", "All Shots", { "All Shots", "Jumpshots Only", "Layups And Dunks" } },
    { "toggle", "Team Check", "BlockTeamCheck", true, bind = true },
    { "slider", "Block Delay", "BlockDelay", 170, 0, 600, 10 },
    { "slider", "Rim Delay", "RimDelay", 60, 0, 400, 10 },
    { "toggle", "Swat Away", "SwatAway", true, bind = true },
    { "toggle", "Step In", "BlockStep", true, bind = true },
    { "toggle", "Read Fakes", "ReadFakes", true, bind = true },
    { "toggle", "Sit Out Warm-Up", "BlockWarmUp", true, bind = true },
})
Build(Tabs.Defend:CreateSection({ Title = "Block Tuning", Icon = "sliders", Column = 1 }), {
    { "slider", "Lunge Speed", "LungeSpeed", 24, 5, 27, 0.5 },
    { "slider", "Lunge Length", "LungeLength", 10, 1, 60, 1 },
    { "slider", "Jump Delay", "JumpDelay", 50, 0, 400, 5 },
    { "slider", "Cooldown", "BlockCooldown", 0.8, 0.2, 4, 0.1 },
})
local ReboundCard = Tabs.Defend:CreateSection({ Title = "Auto Rebound", Icon = "shield", Column = 1 })
ReboundCard:AddParagraph({ Title = "Auto Rebound", Content = "Jumps for a ball coming off the rim." })
Build(ReboundCard, {
    { "toggle", "Auto Rebound", "AutoRebound", false, bind = true },
    { "slider", "Rebound Range", "ReboundRange", 25, 3, 40, 0.5 },
    { "slider", "Jump Early By", "JumpEarly", 350, 0, 900, 10 },
    { "toggle", "Ball Magnet (!)", "BallMagnet", false, bind = true },
    { "slider", "Magnet Range", "MagnetRange", 12, 4, 24, 0.5 },
})
local InterceptCard = Tabs.Defend:CreateSection({ Title = "Auto Intercept", Icon = "shield", Column = 1 })
InterceptCard:AddParagraph({ Title = "Auto Intercept", Content = "Reaches at a pass in flight, and can sit in the passing lane." })
Build(InterceptCard, {
    { "toggle", "Auto Intercept", "AutoIntercept", false, bind = true },
    { "slider", "Reach Range", "ReachRange", 4, 1, 12, 0.25 },
    { "toggle", "Reach Early", "ReachEarly", false, bind = true },
    { "toggle", "Lane Steals", "LaneSteals", false, bind = true },
    { "slider", "Lane Range", "LaneRange", 10, 3, 30, 0.5 },
})
local HumanCard = Tabs.Defend:CreateSection({ Title = "Humanization", Icon = "user", Column = 1 })
HumanCard:AddParagraph({ Title = "Humanization", Content = "Applies to guard, block, steal, intercept and rebound. At zero everything reacts instantly, which is what reads as blatant." })
Build(HumanCard, {
    { "slider", "Reaction Time", "ReactionTime", 0, 0, 500, 10 },
    { "slider", "Smoothness", "Smoothness", 0, 0, 1, 0.05 },
    { "slider", "Mistakes", "Mistakes", 0, 0, 100, 1 },
    { "slider", "Get Crossed", "GetCrossed", 0, 0, 100, 1 },
    { "slider", "Stance Delay", "StanceDelay", 0, 0, 600, 10 },
    { "toggle", "Hold Ground", "HoldGround", false, bind = true },
    { "toggle", "Legit Look", "LegitLook", false, bind = true },
})

local ChaseCard = Tabs.Defend:CreateSection({ Title = "Chase Down Block", Icon = "activity", Column = 2 })
ChaseCard:AddParagraph({ Title = "Chase Down Block", Content = "Runs down a handler who is ahead of you and driving at your rim." })
Build(ChaseCard, {
    { "toggle", "Chase Down Block", "ChaseBlock", false, bind = true },
    { "slider", "Chase Range", "ChaseRange", 30, 5, 60, 1 },
})
local GuardCard = Tabs.Defend:CreateSection({ Title = "Auto Guard", Icon = "shield", Column = 2 })
GuardCard:AddParagraph({ Title = "Auto Guard", Content = "You have to set this up yourself to make it good: it depends on your ping and your build. Legit presses movement keys and lets the game slide and animate you. Blatant writes your velocity straight to the spot." })
Build(GuardCard, {
    { "toggle", "Auto Guard", "AutoGuard", false, bind = true },
    { "dropdown", "Mode", "GuardMode", "Legit", { "Legit", "Blatant" } },
    { "toggle", "Auto Hold G", "AutoHoldG", true, bind = true },
    { "toggle", "Sprint", "GuardSprint", true, bind = true },
    { "slider", "Stop Sprinting Under", "GuardStaminaFloor", 25, 0, 100, 1 },
    { "toggle", "Team Check", "GuardTeamCheck", true, bind = true },
    { "toggle", "Ball Handler Only", "BallHandlerOnly", false, bind = true },
    { "toggle", "Sit Out Warm-Up", "GuardWarmUp", true, bind = true },
    { "toggle", "Cut Him Off", "CutHimOff", true, bind = true },
    { "toggle", "Read His Moves", "ReadHisMoves", true, bind = true },
    { "toggle", "Anti Ankle Break", "AntiAnkle", true, bind = true },
    { "dropdown", "Guard Who", "GuardWho", "Auto", { "Auto", "Ball Handler", "Nearest Player" } },
    { "slider", "Guard Range", "GuardRange", 16, 4, 40, 0.5 },
    { "slider", "Distance", "GuardDistance", 4, 0.5, 12, 0.5 },
    { "slider", "Drive Cushion", "DriveCushion", 2, 0, 8, 0.5 },
    { "toggle", "Ping Cushion", "PingCushion", true, bind = true },
    { "slider", "Wait At The Line", "WaitAtLine", 100, 0, 100, 1 },
    { "slider", "Prediction", "Prediction", 150, 0, 600, 10 },
    { "toggle", "Ignore Slow Moves", "IgnoreSlowMoves", false, bind = true },
    { "slider", "Slow Move Speed", "SlowMoveSpeed", 8, 1, 20, 0.5 },
    { "slider", "Creep Distance", "CreepDistance", 25, 1, 60, 1 },
    { "slider", "Strength", "GuardStrength", 4, 1, 10, 1 },
    { "slider", "Snap Distance", "SnapDistance", 2.5, 0, 10, 0.25 },
    { "toggle", "Show Guard Coverage", "ShowGuardCoverage", false, bind = true },
    { "slider", "Coverage Size", "CoverageSize", 60, 10, 200, 5 },
})
local CloseCard = Tabs.Defend:CreateSection({ Title = "Close Out", Icon = "shield", Column = 2 })
Build(CloseCard, {
    { "toggle", "Close Out On Shots", "CloseOut", false, bind = true },
    { "slider", "Close Out Distance", "CloseOutDistance", 3, 0.5, 12, 0.5 },
})
local StealCard = Tabs.Defend:CreateSection({ Title = "Auto Steal", Icon = "shield", Column = 2 })
StealCard:AddParagraph({ Title = "Auto Steal", Content = "Reaches in when the ball is exposed." })
Build(StealCard, {
    { "toggle", "Auto Steal", "AutoSteal", false, bind = true },
    { "slider", "Steal Range", "StealRange", 4, 1, 12, 0.25 },
    { "toggle", "Only When Exposed", "OnlyWhenExposed", true, bind = true },
    { "slider", "Cooldown", "StealCooldown", 1.5, 0.3, 5, 0.1 },
})

----------------------------------------------------------------------
-- Player
----------------------------------------------------------------------
local SpeedCard = Tabs.Player:CreateSection({ Title = "Speed And Stamina", Icon = "user", Column = 1 })
SpeedCard:AddParagraph({ Title = "Speed And Stamina", Content = "Sprinting and staying fast when tired." })
Build(SpeedCard, {
    { "toggle", "Always Sprint", "AlwaysSprint", false, bind = true },
    { "toggle", "Always Full Speed", "FullSpeed", false, bind = true },
    { "toggle", "Full Stamina Bar", "InfStamina", false, bind = true },
    { "toggle", "Custom Walk Speed (!)", "CustomWalkspeed", false, bind = true },
    { "slider", "Walk Speed", "Walkspeed", 16, 5, 27, 0.5 },
})
local SlowCard = Tabs.Player:CreateSection({ Title = "No Slowdowns", Icon = "user", Column = 2 })
SlowCard:AddParagraph({ Title = "No Slowdowns", Content = "Clears what the game slows you down with." })
Build(SlowCard, {
    { "toggle", "No Stun", "NoStun", false, bind = true },
    { "toggle", "No Debounce", "NoDebounce", false, bind = true },
})
SlowCard:AddParagraph({ Title = "No Cold Zone is gone", Content = "Nothing on the client ever reads the Cold attribute: it is a server flag, so clearing it here changed nothing. A switch that cannot work is worse than no switch. Anti Push on the Dribble tab is the slowdown that is actually client side." })
local StatsCard = Tabs.Player:CreateSection({ Title = "Max Movement Stats", Icon = "user", Column = 2 })
StatsCard:AddParagraph({ Title = "Max Movement Stats", Content = "Raises your acceleration, ball handle and lateral speed to 99 on your own client." })
Build(StatsCard, {
    { "toggle", "Max Movement Stats", "MaxStats", false, bind = true },
    { "toggle", "Max Acceleration", "MaxAcceleration", true, bind = true },
    { "toggle", "Max Ball Handle", "MaxBallHandle", true, bind = true },
    { "toggle", "Max Lateral Speed", "MaxLateral", true, bind = true },
})
local PrivacyCard = Tabs.Player:CreateSection({ Title = "Privacy", Icon = "user", Column = 1 })
PrivacyCard:AddParagraph({ Title = "Privacy", Content = "Blurs your own username everywhere it shows." })
Build(PrivacyCard, {
    { "toggle", "Hide Username", "HideName", false, bind = true },
    { "toggle", "Apply To Everyone", "HideEveryone", false, bind = true },
    { "toggle", "Remove Instead Of Blur", "HideRemove", false, bind = true },
    { "dropdown", "Custom Text", "HideText", "Blocks", { "Blocks", "Hidden", "Player", "Anonymous", "Redacted" } },
})

----------------------------------------------------------------------
-- Visuals
----------------------------------------------------------------------
local CourtCard = Tabs.Visuals:CreateSection({ Title = "Court", Icon = "eye", Column = 1 })
CourtCard:AddParagraph({ Title = "Court", Content = "Lines and zones drawn on the floor." })
Build(CourtCard, {
    { "toggle", "Three Point Line", "ThreePointLine", false, bind = true },
    { "toggle", "Dunk Zones", "DunkZones", false, bind = true },
    { "toggle", "Auto Shot Range", "ShotRangeViz", false, bind = true },
    { "toggle", "My Ranges", "RangeViz", false, bind = true },
})
local PlayersCard = Tabs.Visuals:CreateSection({ Title = "Players", Icon = "eye", Column = 2 })
PlayersCard:AddParagraph({ Title = "Players", Content = "Names, positions and stamina over players." })
Build(PlayersCard, {
    { "toggle", "Players", "Esp", false, bind = true },
    { "toggle", "Show Teammates", "EspTeam", false, bind = true },
    { "toggle", "Show Stamina", "EspStamina", true, bind = true },
    { "toggle", "Ball Handler Only", "EspBallOnly", false, bind = true },
    { "slider", "Draw distance", "EspDistance", 300, 50, 600, 10 },
    { "slider", "Text size", "EspTextSize", 13, 8, 30, 1 },
})
Build(Tabs.Visuals:CreateSection({ Title = "Colors", Icon = "eye", Column = 1 }), {
    { "color", "Enemy", "ColorEnemy", Color3.fromRGB(255, 105, 105) },
    { "color", "Teammate", "ColorTeam", Color3.fromRGB(105, 235, 135) },
    { "color", "Ball Holder", "ColorHolder", Color3.fromRGB(255, 215, 80) },
    { "color", "Steal Range", "StealColor", Color3.fromRGB(255, 90, 90) },
    { "color", "Guard Range", "GuardColor", Color3.fromRGB(90, 160, 255) },
    { "color", "Block Range", "BlockColor", Color3.fromRGB(255, 200, 70) },
    { "color", "Shot Range And Lines", "ShotColor", Color3.fromRGB(255, 255, 255) },
})
local HUD = Tabs.Visuals:CreateSection({ Title = "Session HUD", Icon = "eye", Column = 2 })
HUD:AddToggle({ Name = "Show session HUD", Default = false, Flag = "SessionHUD" })
HUD:AddToggle({ Name = "Show performance", Default = true, Flag = "ShowPerformance" })
HUD:AddSlider({ Name = "Refresh interval (ms)", Min = 100, Max = 1500, Default = 250, Increment = 50, Flag = "RefreshMs" })
HUD:AddColorPicker({ Name = "HUD accent", Default = Library.Theme.Colors.SliderFill, Flag = "HUDColor" })

----------------------------------------------------------------------
-- Settings
----------------------------------------------------------------------
local Config = Tabs.Settings:CreateSection({ Title = "Configuration", Icon = "sliders", Column = 1 })
Config:AddDropdown({ Name = "Profile", Options = { "Default", "Practice", "Scrim" }, Default = "Default", Flag = "ConfigProfile" })
local ConfigStatus = Config:AddLabel("Config: Not loaded")
Config:AddButton({ Name = "Save Config", Callback = function() Hub:SaveConfig() end })
Config:AddButton({ Name = "Load Config", Callback = function() Hub:LoadConfig() end })
Config:AddButton({ Name = "Reset Options", Callback = function() Hub:ResetOptions() end })
local Menu = Tabs.Settings:CreateSection({ Title = "Menu", Icon = "settings", Column = 2 })
Menu:AddKeybind({ Name = "Menu key", Default = Enum.KeyCode.RightControl, Flag = "MenuKey" })
Menu:AddParagraph({ Title = "Search", Content = "Ctrl + K searches the hub. Click a keybind to change it; Escape cancels capture." })
Menu:AddButton({ Name = "Unload", Callback = function() Hub:Unload() end })
local About = Tabs.Settings:CreateSubTab({ Name = "About", Icon = "shield" })
About:CreateSection({ Title = "Practical Basketball", Icon = "home", Column = 1 })
    :AddParagraph({ Title = "Hollow Hub", Content = "Options, Toggles, State, and lifecycle are exposed through getgenv().HollowHub. Inputs go through ReplicatedStorage.Aero.AeroRemoteServices.InputService." })

local HudFrame = Instance.new("Frame")
HudFrame.Name = "SessionHUD"
HudFrame.Size = UDim2.fromOffset(245, 82)
HudFrame.AnchorPoint = Vector2.new(1, 0)
HudFrame.Position = UDim2.new(1, -12, 0, 12)
HudFrame.BackgroundColor3 = Library.Theme.Colors.Window
HudFrame.BorderSizePixel = 0
HudFrame.Visible = false
HudFrame.Parent = Window.Safe
local HudCorner = Instance.new("UICorner"); HudCorner.CornerRadius = UDim.new(0, 6); HudCorner.Parent = HudFrame
local HudStroke = Instance.new("UIStroke"); HudStroke.Color = Library.Theme.Colors.Stroke; HudStroke.Parent = HudFrame
local HudText = Instance.new("TextLabel")
HudText.Position = UDim2.fromOffset(12, 8); HudText.Size = UDim2.new(1, -24, 1, -16)
HudText.BackgroundTransparency = 1; HudText.TextColor3 = Library.Theme.Colors.Text
HudText.FontFace = Library.Theme.Fonts.Regular; HudText.TextSize = 14
HudText.TextXAlignment = Enum.TextXAlignment.Left; HudText.TextYAlignment = Enum.TextYAlignment.Top
HudText.TextWrapped = true; HudText.Text = Identity.Hub .. " / " .. Identity.Game; HudText.Parent = HudFrame

local Defaults = {}
for name, control in pairs(Options) do Defaults[name] = control.Kind=="Keybind"and control.Value==nil and "None"or control.Value end
for name, control in pairs(Toggles) do Defaults[name] = control.Value end
local Persisted={}
for name in pairs(Options)do table.insert(Persisted,name)end
for name in pairs(Toggles)do table.insert(Persisted,name)end
table.sort(Persisted)

local function EngineConfig()
    return { Enabled = Toggles.AutoGreen.Value, PingScale = Options.PingScale.Value, ExtraLead = Options.ExtraLeadMs.Value / 1000,
        PerfectChance = Options.PerfectChance.Value,
        AutoCalibrate = Toggles.AutoCalibrate.Value,
        DunkRelease = Toggles.DunkRelease.Value, DunkReleaseDelay = Options.DunkDelayMs.Value / 1000,
        Debug = Toggles.Debug.Value, ShowStatus = false }
end
local function ApplyState()
    if State.Unloaded then return end
    -- Auto Shoot presses; Auto Green owns the release, so it cannot run without it.
    if Toggles.AutoShoot.Value then Toggles.AutoGreen:SetValue(true,true) end
    Window.ToggleKey = Options.MenuKey.Value or Enum.KeyCode.RightControl
    HudFrame.Visible = Toggles.SessionHUD.Value
    HudStroke.Color = Options.HUDColor.Value
    if not Toggles.MonitorInput.Value then State.Inputs = {}; LastInput:Set("Input monitor paused") end
    if State.Engine then
        local config = EngineConfig()
        for name, value in pairs(config) do if name ~= "Enabled" then State.Engine.Config[name] = value end end
        -- SetEnabled(false) invalidates any scheduled release immediately.
        if State.Engine.Config.Enabled ~= config.Enabled then State.Engine:SetEnabled(config.Enabled) end
    end
    if State.Features then State.Features:Refresh() end
end

function Hub:Snapshot()
    local values = {}
    for _, name in ipairs(Persisted) do
        local control = Options[name] or Toggles[name]
        local value = control.Value
        if control.Kind == "Keybind" then value = value and value.Name or "None" end
        if control.Kind == "ColorPicker" then value={R=value.R,G=value.G,B=value.B} end
        values[name] = value
    end
    return { Version = 1, Values = values }
end
function Hub:ApplyConfig(document)
    assert(not State.Unloaded, "Hub unloaded")
    assert(type(document) == "table" and document.Version == 1 and type(document.Values) == "table", "Invalid config schema")
    local staged = {}
    for _, name in ipairs(Persisted) do
        local value = document.Values[name]
        local control = Options[name] or Toggles[name]
        if value ~= nil then
            if control.Kind == "Toggle" then assert(type(value) == "boolean", name .. " must be boolean")
            elseif control.Kind == "ColorPicker" then
                assert(type(value)=="table" and finite(value.R) and finite(value.G) and finite(value.B),name.." must be RGB")
                assert(value.R>=0 and value.R<=1 and value.G>=0 and value.G<=1 and value.B>=0 and value.B<=1,name.." RGB outside range")
                value=Color3.new(value.R,value.G,value.B)
            elseif control.Kind == "Slider" then assert(finite(value), name .. " must be finite")
            elseif control.Kind == "Dropdown" then assert(table.find(control.Options, value), name .. " has an invalid option")
            elseif control.Kind == "Keybind" then
                assert(type(value) == "string", name .. " must be a key name")
                if value == "None" then value = false else
                    local ok, key = pcall(function() return Enum.KeyCode[value] end)
                    assert(ok and key and key ~= Enum.KeyCode.Unknown, name .. " has an invalid key")
                    value = key
                end
            end
            staged[name] = value
        end
    end
    for name, value in pairs(staged) do
        local control = Options[name] or Toggles[name]
        if control.Kind == "Keybind" and value == false then value = nil end
        control:SetValue(value, true)
    end
    ApplyState()
end
function Hub:SaveConfig()
    local name = Options.ConfigProfile.Value
    local json = HttpService:JSONEncode(self:Snapshot())
    State.MemoryConfigs[name] = json
    local disk = false
    local diskError
    if type(writefile) == "function" then
        local ok, err = pcall(function()
            if type(makefolder) == "function" then
                if type(isfolder) ~= "function" or not isfolder(State.ConfigRoot) then makefolder(State.ConfigRoot) end
                if type(isfolder) ~= "function" or not isfolder(State.ConfigDirectory) then makefolder(State.ConfigDirectory) end
            end
            local path=State.ConfigDirectory.."/"..name..".json"
            writefile(path,json)
            if type(isfile)=="function"then assert(isfile(path),"Config file was not created")end
            if type(readfile)=="function"then assert(readfile(path)==json,"Config file verification failed")end
        end)
        disk = ok
        if not ok then diskError = tostring(err) end
    end
    State.LastConfig = disk and "Saved " .. name .. " to disk" or "Saved " .. name .. " for this session"
    if diskError then State.LastConfig ..= " / disk error: " .. diskError end
    ConfigStatus:Set(State.LastConfig); Message:Set(State.LastConfig)
    Window:Notify({Id="config",Title="Configuration Saved",Content=State.LastConfig})
    return disk, State.LastConfig
end
function Hub:LoadConfig()
    local name = Options.ConfigProfile.Value
    local data = State.MemoryConfigs[name]
    if type(readfile) == "function" then
        for _,path in ipairs({State.ConfigDirectory.."/"..name..".json","PracticalBasketball/"..name..".json"})do
            local exists=true
            if type(isfile)=="function"then local ok,found=pcall(isfile,path);exists=ok and found end
            if exists then
                local ok,value=pcall(readfile,path)
                if ok and type(value)=="string"and value~=""then data=value;break end
            end
        end
    end
    local ok, err = pcall(function()
        assert(type(data) == "string" and #data <= 131072, "Config missing or larger than 128 KiB")
        self:ApplyConfig(HttpService:JSONDecode(data))
    end)
    State.LastConfig = ok and ("Loaded " .. name) or ("Load failed: " .. tostring(err))
    ConfigStatus:Set(State.LastConfig); Message:Set(State.LastConfig)
    Window:Notify({Id="config",Title=ok and "Configuration Loaded" or "Config Load Failed",Content=State.LastConfig})
    return ok, State.LastConfig
end
function Hub:ResetOptions()
    local values = {}
    for _, name in ipairs(Persisted) do
        local value = Defaults[name]
        if typeof(value) == "EnumItem" then value = value.Name end
        if typeof(value)=="Color3" then value={R=value.R,G=value.G,B=value.B} end
        values[name] = value
    end
    self:ApplyConfig({Version = 1, Values = values})
    Message:Set("Options reset; calibration preserved")
end
function Hub:Unload()
    if State.Unloaded then return end
    State.Unloaded = true
    if State.Features then State.Features:Unload();State.Features=nil end
    if State.Engine then State.Engine:Unload(); State.Engine = nil end
    for _, connection in ipairs(State.Connections) do connection:Disconnect() end
    table.clear(State.Connections)
    local running = coroutine.running()
    for thread in pairs(State.Tasks) do if thread ~= running then pcall(task.cancel, thread) end end
    table.clear(State.Tasks)
    Window:Destroy()
    if Environment.PracticalBasketballHub == self then Environment.PracticalBasketballHub = nil end
    if Environment.HollowHub == self then Environment.HollowHub = nil end
end

-- Feature wiring happens only after all controls and defaults exist.
for _, control in pairs(Options) do control:OnChanged(ApplyState) end
for _, control in pairs(Toggles) do control:OnChanged(ApplyState) end
Toggles.AutoGreen:OnChanged(function(value)
    Window:Notify({Id="autogreen",Title="AutoGreen "..(value and "On" or "Off"),Content=value and "Hold your normal shooting input." or "Automatic release is disabled."})
end)
Connect(Window.Gui.Destroying, function() Hub:Unload() end)
Connect(UserInputService.InputBegan, function(input, processed)
    if processed or UserInputService:GetFocusedTextBox() or not Toggles.MonitorInput.Value then return end
    if input.UserInputType == Enum.UserInputType.Keyboard then
        State.LastKey = input.KeyCode.Name; State.Inputs[input.KeyCode] = true
    end
end)
Connect(UserInputService.InputEnded, function(input) State.Inputs[input.KeyCode] = nil end)

local function ReadFlag(name)
    local control = Options[name] or Toggles[name]
    if not control then return nil end
    local value = control.Value
    local parent = Parent[name]
    if parent and value == true then
        local owner = Options[parent] or Toggles[parent]
        if owner and owner.Value ~= true then return false end
    end
    return value
end
Hub.ReadFlag = ReadFlag

State.Features = CreateFeatures({
    Character = Character,
    Read = ReadFlag,
    IsHolding = function() return State.Engine ~= nil and State.Engine:Status().holding == true end,
    Notify = function(message) Window:Notify({Id="feature",Title="Hollow Hub",Content=message}) end,
})

ApplyState()
Window:SelectTab(Tabs.Home)
Window:Notify({Id="startup",Title="Hollow Hub Ready",Content="Practical Basketball loaded."})
Spawn(function()
    local ok, engine, err = pcall(CreateAutoGreen, EngineConfig(), function() return not State.Unloaded end)
    if State.Unloaded then if ok and engine then engine:Unload() end; return end
    if not ok or not engine then
        State.EngineError = tostring(ok and err or engine)
        Toggles.AutoGreen:SetValue(false, true)
        EngineStatus:Set("Engine: unavailable")
        Toggles.AutoGreen:SetDisabled(true)
        Message:Set(State.EngineError)
        return
    end
    State.Engine = engine
    ApplyState()
    EngineStatus:Set("Engine: Ready / " .. (engine.Config.Enabled and "ON" or "OFF"))
end)

local frames, frameTime, elapsed = 0, 0, 0
Connect(RunService.Heartbeat, function(dt)
    frames += 1; frameTime += dt; elapsed += dt
    if elapsed < Options.RefreshMs.Value / 1000 then return end
    elapsed = 0
    State.Fps = frameTime > 0 and frames / frameTime or 0
    frames = 0; frameTime = 0
    local c = Character()
    local action = c and c:GetAttribute("Action") or ""
    Action:Set("Action: " .. (action ~= "" and action or "Idle"))
    local seconds = math.floor(os.clock() - State.StartedAt)
    Uptime:Set(string.format("Uptime: %dm %02ds", math.floor(seconds / 60), seconds % 60))
    local root = c and c:FindFirstChild("HumanoidRootPart")
    Movement:Set(root and string.format("Speed: %.1f studs/s", root.AssemblyLinearVelocity.Magnitude) or "Movement: unavailable")
    if Toggles.MonitorInput.Value then LastInput:Set("Last key: " .. State.LastKey) end
    local status = State.Engine and State.Engine:Status()
    if State.Features then
        local info = State.Features:Status()
        Wiring:Set(info.Remotes and ("Input remotes: ready / " .. info.Calls .. " sent")
            or "Input remotes: not found in ReplicatedStorage")
        if Toggles.ShotContest.Value then
            Contest:Set(string.format("Contest: %s %.0f%%", info.Word, info.Contest))
        else
            Contest:Set("Contest: off")
        end
        if info.Error then Message:Set(tostring(info.Error)) end
    end
    local ping = status and status.ping or LocalPlayer:GetNetworkPing()
    PerformanceText:Set(Toggles.ShowPerformance.Value and string.format("%.0f fps / %.0f ms ping", State.Fps, ping * 1000) or "Performance display hidden")
    if status then
        local stats, meter = status.stats, status.meter
        SessionStats:Set(string.format("Shots: %d perfect of %d (%.0f%%)", stats.perfect, stats.shots, stats.shots > 0 and stats.perfect / stats.shots * 100 or 0))
        EngineStatus:Set("Engine: Ready / " .. (status.enabled and "ON" or "OFF"))
        LastShot:Set("Last timing index: " .. tostring(stats.last))
        if meter and meter.active then
            MeterStatus:Set(string.format("%s / fill %.3f / target %s\nRate: %.2f / released: %s", meter.meterType, meter.value,
                meter.target and string.format("%.3f", meter.target) or "waiting", meter.rate, tostring(meter.fired)))
        else MeterStatus:Set("Waiting for a shot") end
        local count = 0; for _ in pairs(State.Engine.Calibration.meter) do count += 1 end
        CalibrationText:Set("Calibrated meters: " .. count)
    end
    HudText.Text = string.format("Hollow Hub / AutoGreen %s\n%s\n%s", status and status.enabled and "ON" or "OFF",
        Toggles.ShowPerformance.Value and string.format("%.0f fps / %.0f ms", State.Fps, ping * 1000) or "Session active", SessionStats.Value)
end)

return Hub
