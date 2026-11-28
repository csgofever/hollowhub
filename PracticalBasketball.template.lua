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

-- UI construction is separate from feature handlers, following the shape
-- of Obsidian's Example.lua while using HBUI's native API throughout.
local Tabs = {
    Home = Window:CreateTab({ Name = "Home", Icon = "home" }),
    Offense = Window:CreateTab({ Name = "Offense", Icon = "target", DefaultSubTab = "Shooting" }),
    Dribbling = Window:CreateTab({ Name = "Dribbling", Icon = "activity", DefaultSubTab = "Input" }),
    Defense = Window:CreateTab({ Name = "Defense", Icon = "shield", DefaultSubTab = "Automation" }),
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
local Learning = Tabs.Home:CreateSection({ Title = "AutoGreen", Icon = "target", Column = 2 })
local EngineStatus = Learning:AddLabel("Engine: Starting")
local LastShot = Learning:AddLabel("Last timing: None")
local MeterStatus = Learning:AddParagraph({ Title = "Meter", Content = "Waiting for a shot" })
local MessageCard = Tabs.Home:CreateSection({ Title = "Status", Icon = "shield", Column = 2 })
local Message = MessageCard:AddLabel("Ready")

local Shooting = Tabs.Offense:CreateSection({ Title = "AutoGreen", Icon = "target", Column = 1 })
Shooting:AddToggle({ Name = "AutoGreen", Default = false, Flag = "AutoGreen" })
Shooting:AddKeybind({ Name = "Toggle AutoGreen", Default = Enum.KeyCode.F6, Flag = "AutoGreenKey", Callback = function()
    Toggles.AutoGreen:SetValue(not Toggles.AutoGreen.Value)
end })
Shooting:AddSlider({ Name = "Ping compensation", Min = 0, Max = 2, Default = 1, Increment = 0.05, Flag = "PingScale" })
Shooting:AddSlider({ Name = "Extra lead (ms)", Min = 0, Max = 100, Default = 12, Increment = 1, Flag = "ExtraLeadMs" })
Shooting:AddSlider({ Name = "Perfect Chance (%)", Min = 0, Max = 100, Default = 100, Increment = 1, Flag = "PerfectChance" })
Shooting:AddParagraph({Title="Natural timing",Content="100% selects the exact calculated target. Lower values choose a varied target on some shots. This is a target-selection chance, not a guaranteed scoring percentage."})
Shooting:AddParagraph({ Title = "Hold-to-shoot", Content = "Hold your normal shoot input. The controller releases it using the replicated meter, geometry, and timing feedback." })
local Layups = Tabs.Offense:CreateSection({ Title = "Dunks", Icon = "activity", Column = 2 })
Layups:AddToggle({ Name = "Dunk release sync", Default = true, Flag = "DunkRelease" })
Layups:AddSlider({ Name = "Dunk release delay (ms)", Min = 0, Max = 300, Default = 60, Increment = 5, Flag = "DunkDelayMs" })
local Calibration = Tabs.Offense:CreateSection({ Title = "Learning", Icon = "chart", Column = 2 })
local CalibrationText = Calibration:AddLabel("Calibrated meters: 0")
Calibration:AddToggle({Name="Auto calibration",Default=true,Flag="AutoCalibrate"})
Calibration:AddToggle({ Name = "Debug diagnostics", Default = false, Flag = "Debug" })
Calibration:AddButton({ Name = "Reset Calibration", Callback = function()
    if State.Engine then
        State.Engine:ResetCalibration(); Message:Set("Calibration reset")
        Window:Notify({Id="calibration",Title="Calibration Reset",Content="Learned meter data has been cleared."})
    else Window:Notify({Title="AutoGreen",Content="The engine is not ready yet."}) end
end })

local Input = Tabs.Dribbling:CreateSection({ Title = "Input Monitor", Icon = "key", Column = 1 })
Input:AddToggle({ Name = "Monitor keyboard", Default = true, Flag = "MonitorInput" })
local LastInput = Input:AddLabel("Last key: None")
local Movement = Input:AddLabel("Movement: Idle")
Tabs.Dribbling:CreateSection({ Title = "Session", Icon = "activity", Column = 2 })
    :AddParagraph({ Title = "Input telemetry", Content = "Shows input and movement without sending or changing inputs." })

local DefenseTelemetry=Tabs.Defense:CreateSubTab({Name="Telemetry",Icon="chart"})
local Defense = DefenseTelemetry:CreateSection({ Title = "Contest", Icon = "shield", Column = 1 })
local Contest = Defense:AddLabel("Last contest: No feedback yet")
Defense:AddDropdown({ Name = "Practice focus", Options = { "Footwork", "Contest", "Timing" }, Default = "Contest", Flag = "PracticeFocus" })
local Focus = Defense:AddLabel("Focus: Contest")
DefenseTelemetry:CreateSection({ Title = "Tracking", Icon = "chart", Column = 2 })
    :AddParagraph({ Title = "Feedback", Content = "Contest telemetry comes from the same local shot feedback used by AutoGreen." })

-- Feature controls are data-driven; every Flag is automatically persisted.
local Glides=Tabs.Dribbling:CreateSubTab({Name="Glides",Icon="activity"})
Tabs.Dribbling:SelectSubTab(Glides)
local OffenseAuto=Tabs.Offense:CreateSubTab({Name="Automation",Icon="chart"})
local Groups={
    {OffenseAuto,"Auto Shoot",1,{
        {"toggle","Auto Shoot","AutoShoot",false},{"slider","Maximum range","ShootRange",80,5,100,1},
        {"slider","Shot cooldown (s)","ShootCooldown",1.5,.5,5,.1},{"slider","Shot timeout (s)","ShotTimeout",2.5,1,5,.1}}},
    {OffenseAuto,"Dunk Tuning",2,{
        {"toggle","Auto Dunk","AutoDunk",false},{"slider","Dunk range","DunkRange",13,4,18,.5}}},
    {OffenseAuto,"Shot Contest",1,{
        {"toggle","Wait for open shot","ShotContest",false},{"slider","Maximum contest (%)","MaxContest",20,0,100,1},
        {"slider","Contest radius","ContestRange",10,3,20,.5}}},
    {OffenseAuto,"Auto Jelly",2,{
        {"toggle","Auto Jelly","AutoJelly",false},{"slider","Jelly Chance (%)","JellyChance",100,0,100,1},
        {"slider","Threat / layup radius","JellyRange",13,4,18,.5}}},
    {Glides,"Dribble Glide",1,{
        {"toggle","Dribble Glide","DribbleGlide",false},{"slider","Top Speed","DribbleTopSpeed",15,1,25,.5},
        {"slider","Strength (%)","GlideStrength",100,0,100,1},{"slider","Length (ms)","GlideLength",900,100,1500,25}}},
    {Glides,"Dribble Enhancer",2,{
        {"toggle","Dribble Enhancer","DribbleEnhancer",false},{"slider","Enhancer","Enhancer",.02,0,.25,.01},
        {"slider","Enhanced speed cap","EnhancerSpeedCap",20,5,30,.5}}},
    {Glides,"Gather Step Glide",2,{
        {"toggle","Gather Step Glide","GatherGlide",false},{"slider","Top Speed","GatherTopSpeed",14,1,25,.5},
        {"slider","Length (ms)","GatherLength",450,100,900,25}}},
    {Glides,"Shot Glide",1,{
        {"toggle","Shot Glide","ShotGlide",false},{"slider","Top Speed","ShotTopSpeed",10,1,20,.5},
        {"slider","Length (ms)","ShotGlideLength",300,100,600,25}}},
    {Tabs.Defense,"Auto Guard",1,{
        {"toggle","Auto Guard","AutoGuard",false},{"slider","Guard range","GuardRange",22,5,35,1},
        {"slider","Spacing","GuardGap",4,1,9,.25},{"slider","Follow speed","GuardSpeed",13,5,20,.5},
        {"toggle","Ignore teams","IgnoreTeam",false}}},
    {Tabs.Defense,"Auto Steal",2,{
        {"toggle","Auto Steal","AutoSteal",false},{"slider","Steal range","StealRange",6,2,10,.25},
        {"slider","Steal cooldown (s)","StealCooldown",.8,.4,3,.1}}},
    {Tabs.Defense,"Auto Block",1,{
        {"toggle","Auto Block","AutoBlock",false},{"slider","Block range","BlockRange",9,3,15,.5},
        {"slider","Reaction (ms)","BlockReaction",140,0,500,10},{"slider","Jump cooldown (s)","BlockCooldown",1,.5,3,.1}}},
    {Tabs.Defense,"Auto Rebound",2,{
        {"toggle","Auto Rebound","AutoRebound",false},{"slider","Rebound range","ReboundRange",9,3,15,.5},
        {"slider","Height limit","ReboundHeight",15,5,25,.5},{"slider","Cooldown (s)","ReboundCooldown",1,.5,3,.1}}},
    {Tabs.Player,"Movement",1,{
        {"toggle","Stamina Lock","StaminaLock",false},{"toggle","Always Sprint","AlwaysSprint",false},
        {"toggle","Custom Walkspeed","CustomWalkspeed",false},{"slider","Walkspeed","Walkspeed",16,5,35,.5}}},
    {Tabs.Player,"Player State",2,{
        {"toggle","No Stun","NoStun",false},{"toggle","No Debounce","NoDebounce",false},{"toggle","No Cold Zone","NoColdZone",false}}},
}
for _,definition in ipairs(Groups)do
    local section=definition[1]:CreateSection({Title=definition[2],Column=definition[3],Icon="sliders"})
    for _,item in ipairs(definition[4])do
        if item[1]=="toggle"then section:AddToggle({Name=item[2],Flag=item[3],Default=item[4]})
        else section:AddSlider({Name=item[2],Flag=item[3],Default=item[4],Min=item[5],Max=item[6],Increment=item[7]})end
    end
end

local HUD = Tabs.Visuals:CreateSection({ Title = "Session HUD", Icon = "eye", Column = 1 })
HUD:AddToggle({ Name = "Show session HUD", Default = false, Flag = "SessionHUD" })
HUD:AddToggle({ Name = "Show performance", Default = true, Flag = "ShowPerformance" })
HUD:AddSlider({ Name = "Refresh interval (ms)", Min = 100, Max = 1500, Default = 250, Increment = 50, Flag = "RefreshMs" })
HUD:AddColorPicker({Name="HUD accent",Default=Library.Theme.Colors.SliderFill,Flag="HUDColor"})
Tabs.Visuals:CreateSection({ Title = "Theme", Icon = "home", Column = 2 }):AddParagraph({
    Title = "Hollow Hub", Content = "Muted slate controls on matte charcoal. The blue split is limited to the interlocking HB emblem.",
})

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
    :AddParagraph({ Title = "Hollow Hub / AutoGreen", Content = "Options, Toggles, State, and lifecycle are exposed through getgenv().HollowHub." })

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
    if Toggles.AutoShoot.Value or Toggles.AutoDunk.Value then Toggles.AutoGreen:SetValue(true,true)end
    Window.ToggleKey = Options.MenuKey.Value or Enum.KeyCode.RightControl
    HudFrame.Visible = Toggles.SessionHUD.Value
    HudStroke.Color=Options.HUDColor.Value
    Focus:Set("Focus: " .. Options.PracticeFocus.Value)
    if not Toggles.MonitorInput.Value then State.Inputs = {}; LastInput:Set("Input monitor paused") end
    if State.Engine then
        local config = EngineConfig()
        for name, value in pairs(config) do if name ~= "Enabled" then State.Engine.Config[name] = value end end
        -- SetEnabled(false) invalidates any scheduled release immediately.
        if State.Engine.Config.Enabled ~= config.Enabled then State.Engine:SetEnabled(config.Enabled) end
    end
    if State.Features then State.Features:Refresh()end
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

State.Features=CreateFeatures({
    Character=Character,
    Read=function(name)local control=Options[name]or Toggles[name];return control and control.Value end,
    IsHolding=function()return not State.Engine or State.Engine:Status().holding end,
    Notify=function(message)Window:Notify({Id="feature",Title="Hollow Hub",Content=message})end,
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
    if State.Features and Toggles.ShotContest.Value then
        local info=State.Features:Status()
        Contest:Set(string.format("Projected contest: %.0f%%",info.Contest))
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
        if not Toggles.ShotContest.Value then Contest:Set("Last contest: " .. tostring(stats.contest or "No feedback yet"))end
    end
    HudText.Text = string.format("Hollow Hub / AutoGreen %s\n%s\n%s", status and status.enabled and "ON" or "OFF",
        Toggles.ShowPerformance.Value and string.format("%.0f fps / %.0f ms", State.Fps, ping * 1000) or "Session active", SessionStats.Value)
end)

return Hub
