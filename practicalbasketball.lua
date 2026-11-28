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
-- AutoGreen factory migrated from the existing autogreen.lua.
return function(initialConfig, isOwnerAlive)
isOwnerAlive = isOwnerAlive or function() return true end
local CONFIG = {
    Enabled = false,

    -- Ping compensation. GetNetworkPing() is round-trip seconds; one full trip is
    -- spent on replication and one on the release, so 1.0 is the right default.
    PingScale = 1.0,
    ExtraLead = 0.012,          -- seconds, added to the network lead
    DefaultPing = 0.05,         -- fallback if GetNetworkPing fails

    -- Fill tracking
    DefaultFillRate = 1.2,      -- fill units per second, only used before measurement
    ScheduleWindow = 0.09,      -- seconds before the target when we arm a precise release
    MeterWait = 0.5,            -- seconds to wait for a meter GUI after RegisterPacket

    -- Shot classification
    LayupRange = 6.0,           -- studs from the goal; closer than this is treated as a layup
    ActionWait = 1.0,           -- seconds to wait for Action to become Shooting/Dunking

    PerfectChance = 100,       -- probability of selecting the exact learned target
    VarianceMin = 0.65,        -- varied shots offset beyond half a green-window width
    VarianceRange = 0.75,
    CalibrationLimit = 0.04,   -- normalized correction; additionally bounded by window
    AutoCalibrate = true,

    -- Dunks do not have a shot meter. The dunk animation has a "Release" keyframe;
    -- release the input just after it so the input state matches the animation.
    DunkRelease = true,
    DunkReleaseDelay = 0.06,    -- seconds after the animation Release marker

    -- Feedback / persistence
    FeedbackTimeout = 4.0,
    ShowStatus = false,
    Debug = false,
    SaveFile = "pb_autogreen_cal_v2.txt",
}

for name, value in pairs(initialConfig or {}) do
    if CONFIG[name] ~= nil and type(value) == type(CONFIG[name]) then CONFIG[name] = value end
end
local alive = true
local jobs = {}
local nativeTask = task
local task = { wait = nativeTask.wait }
local function schedule(method, delay, fn, ...)
    local args = table.pack(...)
    local thread = coroutine.create(function()
        local ok, err = true, nil
        if alive and isOwnerAlive() then ok, err = pcall(fn, table.unpack(args, 1, args.n)) end
        jobs[coroutine.running()] = nil
        if not ok and alive then warn("[autogreen task] " .. tostring(err)) end
    end)
    jobs[thread] = true
    if method == "delay" then nativeTask.delay(delay, thread) else nativeTask.spawn(thread) end
    return thread
end
function task.spawn(fn, ...) return schedule("spawn", 0, fn, ...) end
function task.delay(delay, fn, ...) return schedule("delay", delay, fn, ...) end

local random = Random.new()
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local lp = Players.LocalPlayer

local function log(...)
    if CONFIG.Debug then
        print("[autogreen]", ...)
    end
end

local function clamp(x, lo, hi)
    if x < lo then return lo end
    if x > hi then return hi end
    return x
end

local function getPing()
    local ok, value = pcall(function()
        return lp:GetNetworkPing()
    end)
    if ok and type(value) == "number" and value == value and value > 0 then
        return clamp(value, 0, 0.5)
    end
    return CONFIG.DefaultPing
end
local function selectRelease(sample, window, chance, roll)
    chance=clamp(chance,0,100)
    local clean=chance>=100 or (chance>0 and roll<chance)
    if clean then return 0,true end
    local sign=sample<0 and -1 or 1
    return sign*window*(CONFIG.VarianceMin+math.abs(clamp(sample,-1,1))*CONFIG.VarianceRange),false
end

-- B records store geometry-relative bias; old M absolute targets migrate on use.
local cal = {
    meter = {},
}

local function loadCal()
    if type(readfile) ~= "function" or type(isfile) ~= "function" then
        return
    end

    local okFile, exists = pcall(isfile, CONFIG.SaveFile)
    if not okFile or not exists then
        return
    end

    local okRead, data = pcall(readfile, CONFIG.SaveFile)
    if not okRead or type(data) ~= "string" then
        return
    end

    for line in data:gmatch("[^\r\n]+") do
        local key, value = line:match("^([^\t]+)\t([%d%.%-]+)$")
        local number = value and tonumber(value)
        if key and number then
            local kind, name = key:match("^(%a):(.+)$")
            if kind == "M" or kind == "B" then
                cal.meter[name] = {
                    base = kind=="M" and clamp(number,0.05,0.99) or nil,
                    bias = kind=="B" and clamp(number,-CONFIG.CalibrationLimit,CONFIG.CalibrationLimit) or nil,
                    samples = {},
                }
            end
        end
    end
end

local saveQueued = false
local function persistCal()
    if type(writefile)~="function" then return false end
    local lines={}
    for name,entry in pairs(cal.meter)do
        if entry.bias~=nil then table.insert(lines,string.format("B:%s\t%.6f",name,entry.bias))
        elseif entry.base then table.insert(lines,string.format("M:%s\t%.6f",name,entry.base))end
    end
    return pcall(writefile,CONFIG.SaveFile,table.concat(lines,"\n"))
end
local function saveCal()
    if saveQueued then return end
    saveQueued=true
    task.delay(1,function()saveQueued=false;persistCal()end)
end

loadCal()


local stats = {
    shots = 0,
    perfect = 0,
    last = "-",
}

local state = {
    holding = false,
    holdAt = 0,
    shotToken = 0,
    meterToken = 0,
    dunkToken = 0,
    meter = nil,
    lastRelease = nil,
    unloaded = false,
}

local function readAero()
    local aero = _G.Aero
    if type(aero) == "table" then
        return aero
    end

    if type(getrenv) == "function" then
        local ok, env = pcall(getrenv)
        if ok and type(env) == "table" then
            -- AeroClient publishes into the game's _G, which can differ
            -- from the executor's _G and the runtime environment itself.
            local globals = rawget(env, "_G")
            local runtimeAero = type(globals) == "table" and rawget(globals, "Aero")
            if type(runtimeAero) == "table" then
                return runtimeAero
            end

            local directAero = rawget(env, "Aero")
            if type(directAero) == "table" then
                return directAero
            end
        end
    end
end

local function waitForAero()
    local deadline = os.clock() + 60
    while alive and isOwnerAlive() and os.clock() < deadline do
        local aero = readAero()
        if aero and aero.Services and aero.Services.InputService and aero.Services.MeterService then
            return aero
        end
        task.wait(0.1)
    end
end

local aero = waitForAero()
if not aero then
    return nil, "Aero did not become ready before timeout"
end

local shootSignal = aero.Services.InputService and aero.Services.InputService.Shoot
local meterRegister = aero.Services.MeterService and aero.Services.MeterService.RegisterPacket
local meterUpdate = aero.Services.MeterService and aero.Services.MeterService.UpdateGreenWindow
local meterUnregister = aero.Services.MeterService and aero.Services.MeterService.UnregisterPacket
local showFeedback = aero.Services.InterfaceService and aero.Services.InterfaceService.ShowFeedback

if not shootSignal or not meterRegister or not showFeedback then
    return nil, "Aero services missing (Shoot/Meter/Feedback)"
end

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local shootRemote = nil
do
    local ok, remote = pcall(function()
        return ReplicatedStorage.Aero.AeroRemoteServices.InputService.Shoot
    end)
    if ok then
        shootRemote = remote
    end
end

local function getCharacter()
    local characters = workspace:FindFirstChild("Characters")
    if characters then
        local mine = characters:FindFirstChild(lp.Name)
        if mine and mine:FindFirstChild("HumanoidRootPart") then
            return mine
        end
    end

    local character = lp.Character
    if character and character:FindFirstChild("HumanoidRootPart") then
        return character
    end

    return character
end

local function isLocalCharacter(instance)
    if not instance or not instance:IsA("Model") then
        return false
    end

    if lp.Character and instance == lp.Character then
        return true
    end

    local characters = workspace:FindFirstChild("Characters")
    if characters then
        local mine = characters:FindFirstChild(lp.Name)
        if mine and instance == mine then
            return true
        end
    end

    if instance.Name == lp.Name and instance:FindFirstChild("HumanoidRootPart") then
        return true
    end

    return false
end

local function getGoalPosition(character)
    if not character then
        return nil
    end

    local goal = character:GetAttribute("Goal")
    if typeof(goal) == "CFrame" then
        return goal.Position
    elseif typeof(goal) == "Vector3" then
        return goal
    end

    local attributes = character:FindFirstChild("Attributes")
    if attributes then
        local value = attributes:FindFirstChild("Goal")
        if value then
            local target = value.Value
            if typeof(target) == "CFrame" then
                return target.Position
            elseif typeof(target) == "Vector3" then
                return target
            elseif target and target:IsA("BasePart") then
                return target.Position
            end
        end
    end

    return nil
end

local function classifyKind(character)
    if not character then
        return "Jumpshot"
    end

    if character:GetAttribute("Action") == "Dunking" then
        return "Dunk"
    end
    local shotType=character:GetAttribute("ShotType") or character:GetAttribute("shotType")
    if type(shotType)=="string" and shotType~="" then return shotType end

    local root = character:FindFirstChild("HumanoidRootPart")
    local goal = getGoalPosition(character)
    if root and goal then
        local a = Vector3.new(root.Position.X, 0, root.Position.Z)
        local b = Vector3.new(goal.X, 0, goal.Z)
        if (a - b).Magnitude <= CONFIG.LayupRange then
            return "Layup"
        end
    end

    return "Jumpshot"
end

local function findMeter(character, meterType)
    if not character or type(meterType) ~= "string" then
        return nil
    end

    local name = meterType .. "Meter"
    local root = character:FindFirstChild("HumanoidRootPart")
    if root then
        local meter = root:FindFirstChild(name)
        if meter then
            return meter
        end
    end

    local head = character:FindFirstChild("Head")
    if head then
        return head:FindFirstChild(name)
    end

    return nil
end

-- Rotation keeps the endpoints on the rectangle's edges. Offset translates
-- by parent size; its raw X/Y components are not normalized fill progress.
local function gradientGeometry(gradient, rotation)
    local size = gradient.Parent.AbsoluteSize
    if size.X <= 0 or size.Y <= 0 then
        return nil
    end
    local angle = math.rad(rotation)
    local direction = Vector2.new(math.cos(angle), math.sin(angle))
    local span = math.min(
        size.X / math.max(math.abs(direction.X), 1e-6),
        size.Y / math.max(math.abs(direction.Y), 1e-6)
    )
    return direction, span, size
end

local function fadeRange(gradient)
    local points = gradient.Transparency.Keypoints
    for index = 2, #points do
        local left, right = points[index - 1], points[index]
        if left.Value <= 0.01 and right.Value >= 0.99 and right.Time > left.Time then
            return left.Time, right.Time
        end
    end
    return nil
end

local function computeBase(greenGradient, fillGradient, fillRotation)
    local dirG, spanG = gradientGeometry(greenGradient, greenGradient.Rotation)
    local dirF, spanF, sizeF = gradientGeometry(fillGradient, fillRotation)
    local greenStart, greenEnd = fadeRange(greenGradient)
    local fillStart, fillEnd = fadeRange(fillGradient)
    if not dirG or not dirF or not greenStart or not fillStart then
        return nil
    end

    -- The layers share a rectangle in these meter assets. Reject another
    -- layout rather than release against an unrelated coordinate system.
    local sizeG = greenGradient.Parent.AbsoluteSize
    if (sizeG - sizeF).Magnitude > 1 or math.abs(dirG:Dot(dirF)) < 0.98 then
        return nil
    end

    local offsetG = greenGradient.Offset
    local greenCenter = (greenStart + greenEnd) * 0.5
    local fillEdge = (fillStart + fillEnd) * 0.5
    local alignment = dirG:Dot(dirF)
    local translation = Vector2.new(offsetG.X * sizeG.X, offsetG.Y * sizeG.Y)
    local center = 0.5 - fillEdge
        + ((greenCenter - 0.5) * spanG * alignment + translation:Dot(dirF)) / spanF
    local width = (greenEnd - greenStart) * spanG * math.abs(alignment) / spanF
    local base = center + width * 0.5
    if center <= 0 or base >= 0.99 then
        return nil
    end
    return base, width
end

local function getCalEntry(key, geometry, width)
    local entry=cal.meter[key]
    local limit=math.min(CONFIG.CalibrationLimit,width*.5)
    if not entry then entry={bias=0,samples={}};cal.meter[key]=entry end
    if entry.bias==nil then
        -- Migrate old absolute targets without retaining an unreachable target.
        entry.bias=clamp((entry.base or geometry)-geometry,-limit,limit)
    end
    entry.bias=clamp(entry.bias,-CONFIG.CalibrationLimit,CONFIG.CalibrationLimit)
    entry.base=geometry+clamp(entry.bias,-limit,limit)
    return entry
end
local stepMeter
local function disconnectMeter(meter)
    if meter and meter.offsetConnection then meter.offsetConnection:Disconnect();meter.offsetConnection=nil end
end

local function startMeter(character, meterType, window)
    if not isLocalCharacter(character) then
        return
    end

    if meterType == "None" then
        if state.meter then
            state.meter.active = false
        end
        return
    end

    if type(window) ~= "number" or window ~= window then
        window = 0.1
    end
    window = clamp(window, 0.005, 0.9)

    disconnectMeter(state.meter)
    state.meterToken += 1
    local token = state.meterToken
    local kind = classifyKind(character)
    local meter = {
        active = true,
        token = token,
        character = character,
        meterType = meterType,
        kind = kind,
        key = meterType .. ":" .. kind,
        window = window,
        rawWindow = window,
        gui = nil,
        green = nil,
        fill = nil,
        axis = nil,
        startOffset = nil,
        value = 0,
        rate = 0,
        samples = {},
        varianceSample = random:NextNumber(-1,1),
        chanceRoll = random:NextNumber(0,100),
        varianceOffset = 0,
        clean = true,
        revision = 0,
        inputReleased = false,
        base = nil,
        target = nil,
        fired = false,
        scheduled = false,
        startedAt = os.clock(),
    }

    state.meter = meter
    state.autoReleased=false
    meter.offsetConnection=character:GetAttributeChangedSignal("meterOffset"):Connect(function()
        if stepMeter and alive then stepMeter() end
    end)
    state.dunkToken += 1

    task.spawn(function()
        local gui = findMeter(character, meterType)
        local deadline = os.clock() + math.max(CONFIG.MeterWait, 0.1)
        while not gui and os.clock() < deadline do
            task.wait(0.03)
            gui = findMeter(character, meterType)
        end

        if not gui or token ~= state.meterToken then
            log("meter gui missing", meterType)
            return
        end

        local greenLabel = gui:FindFirstChild("Meter_Green", true)
        local greenGradient = greenLabel
            and (greenLabel:FindFirstChild("UIGradient", true) or greenLabel:FindFirstChildOfClass("UIGradient"))
        local fillGradient = gui:FindFirstChild("FillGradient", true)

        if not greenGradient or not fillGradient then
            log("meter gradients missing", meterType)
            return
        end

        local current = state.meter
        if not current or current.token ~= token then
            return
        end

        local fillRotation = character:GetAttribute("meterRotation") or fillGradient.Rotation or 0
        local function geometry()
            local settings=aero.Modules.Config.Meters[meterType]
            local proxy={Parent=greenGradient.Parent,Rotation=greenGradient.Rotation,Offset=greenGradient.Offset,
                Transparency=settings.GetGreenWindow(current.rawWindow)}
            return computeBase(proxy,fillGradient,fillRotation)
        end
        local geometricBase, width = geometry()
        while not geometricBase and os.clock()<deadline do
            task.wait(.016)
            if token~=state.meterToken or not current.active then return end
            geometricBase,width=geometry()
        end
        if not geometricBase then
            log("unsupported meter geometry", meterType)
            return
        end
        local entry = getCalEntry(current.key, geometricBase, width)

        current.gui = gui
        current.green = greenGradient
        current.fill = fillGradient
        current.window = width
        current.geometryBase = geometricBase
        current.base = entry.base
        current.varianceOffset,current.clean = selectRelease(current.varianceSample,current.window,CONFIG.PerfectChance,current.chanceRoll)
        current.target = clamp(entry.base - current.window * 0.5 + current.varianceOffset, 0.02, 0.98)
        current.startOffset = character:GetAttribute("meterOffset")

        log("meter ready", current.key, "window", current.window, "base", current.base, "target", current.target)
    end)
end

local function updateGreenWindow(character, window)
    if not isLocalCharacter(character) then
        return
    end

    local meter = state.meter
    if not meter or not meter.active then
        return
    end

    if type(window) ~= "number" or window ~= window then
        return
    end
    meter.rawWindow=window

    if meter.green and meter.fill then
        -- Build a sequence with the game's existing per-meter mapping. Do
        -- not depend on event callback order or modify the displayed GUI.
        local meterConfig = aero.Modules.Config.Meters[meter.meterType]
        local proxy = {
            Parent = meter.green.Parent,
            Rotation = meter.green.Rotation,
            Offset = meter.green.Offset,
            Transparency = meterConfig.GetGreenWindow(window),
        }
        local base, width = computeBase(proxy, meter.fill,
            character:GetAttribute("meterRotation") or meter.fill.Rotation)
        if not base then
            meter.target = nil
            return
        end
        meter.geometryBase = base
        local entry=getCalEntry(meter.key,base,width)
        meter.base=entry.base
        meter.revision+=1;meter.scheduled=false
        meter.window = width
        meter.target = clamp(meter.base - meter.window * 0.5 + (meter.varianceOffset or 0), 0.02, 0.98)
    end
end

local function stopMeter(character)
    if not isLocalCharacter(character) then
        return
    end

    local meter = state.meter
    disconnectMeter(meter)
    if meter then
        meter.active = false
        meter.scheduled = false
    end
    state.meterToken += 1
end

local originalShootFire = shootSignal.Fire
if type(originalShootFire) ~= "function" then
    return nil, "InputService.Shoot has no Fire function"
end

local function fireShoot(payload)
    if shootRemote then
        local ok = pcall(function()
            shootRemote:FireServer(payload)
        end)
        if ok then
            return
        end
    end

    pcall(originalShootFire, shootSignal, payload)
end

local function fireRelease(mode, extra)
    if not alive or not isOwnerAlive() or not CONFIG.Enabled then return end
    if mode == "meter" then
        local meter = state.meter
        if not meter or not meter.active or meter.fired then
            return
        end

        meter.fired = true
        meter.scheduled = false

        local rate = meter.rate > 0 and meter.rate or CONFIG.DefaultFillRate
        local lead = (getPing() * CONFIG.PingScale + CONFIG.ExtraLead) * rate
        state.lastRelease = {
            at = os.clock(),
            fill = meter.value,
            lead = lead,
            window = meter.window,
            kind = meter.kind,
            key = meter.key,
            mode = "meter",
            clean = meter.clean,
            geometryBase = meter.geometryBase,
        }
    elseif mode == "dunk" then
        if not state.holding then
            return
        end
        if state.meter and state.meter.active then
            return
        end

        state.lastRelease = {
            at = os.clock(),
            fill = 0,
            lead = 0,
            window = 0.1,
            kind = "Dunk",
            key = "dunk",
            mode = "dunk",
        }
    else
        return
    end

    state.holding = false
    state.autoReleased = true
    stats.shots += 1

    fireShoot({ Shoot = false })

    log("release", mode, state.lastRelease and state.lastRelease.fill)
end

local function fireDunk()
    if not state.holding or not CONFIG.Enabled then
        return
    end

    if state.meter and state.meter.active then
        return
    end

    fireRelease("dunk")
end

local function watchDunk(character)
    state.dunkToken += 1
    local token = state.dunkToken

    task.spawn(function()
        local deadline = os.clock() + 4
        local humanoid = character:FindFirstChildOfClass("Humanoid")
        local animator = humanoid and humanoid:FindFirstChildOfClass("Animator")
        if not animator then
            return
        end

        local scheduled = false
        while os.clock() < deadline
            and token == state.dunkToken
            and state.holding
            and CONFIG.Enabled
        do
            if state.meter and state.meter.active then
                return
            end

            local okTracks, tracks = pcall(function()
                return animator:GetPlayingAnimationTracks()
            end)
            if not okTracks then
                return
            end

            for _, track in ipairs(tracks) do
                local ok, releaseTime = pcall(function()
                    return track:GetTimeOfKeyframe("Release")
                end)

                if ok
                    and type(releaseTime) == "number"
                    and releaseTime > 0
                    and type(track.Length) == "number"
                    and track.Length > 0
                then
                    local remaining = releaseTime - track.TimePosition
                    if not scheduled and remaining <= 0.02 then
                        scheduled = true
                        task.delay(CONFIG.DunkReleaseDelay, function()
                            if token == state.dunkToken then
                                fireDunk()
                            end
                        end)
                    elseif not scheduled and remaining <= 0.4 then
                        scheduled = true
                        local wait = math.max(remaining + CONFIG.DunkReleaseDelay - getPing() * 0.5, 0)
                        task.delay(wait, function()
                            if token == state.dunkToken then
                                fireDunk()
                            end
                        end)
                    end
                end
            end

            task.wait(0.03)
        end
    end)
end

local function armShotWatcher()
    local token = state.shotToken

    task.spawn(function()
        local deadline = os.clock() + CONFIG.ActionWait

        while os.clock() < deadline and token == state.shotToken and state.holding and CONFIG.Enabled do
            local character = getCharacter()
            local action = character and character:GetAttribute("Action")

            if action == "Shooting" or action == "Dunking" then
                if state.meter and state.meter.active then
                    return
                end

                local kind = action == "Dunking" and "Dunk" or classifyKind(character)
                if kind == "Dunk" then
                    if CONFIG.DunkRelease then
                        watchDunk(character)
                    end
                end
                return
            end

            task.wait(0.03)
        end
    end)
end

local function observeShoot(payload)
    if type(payload) ~= "table" then
        return
    end

    if payload.Shoot == true then
        if state.meter and state.meter.fired then disconnectMeter(state.meter);state.meter.active=false end
        state.holding = true
        state.holdAt = os.clock()
        state.autoReleased = false
        state.shotToken += 1
        state.dunkToken += 1

        armShotWatcher()
    elseif payload.Shoot == false then
        state.holding = false
        state.shotToken += 1
        state.dunkToken += 1

        if state.meter then
            state.meter.scheduled = false
            state.meter.inputReleased = true
        end
    end
end

local hookedShootFire
hookedShootFire = function(self, ...)
    local count = select("#", ...)
    local payload
    if count >= 1 then
        payload = select(1, ...)
    else
        payload = self
    end

    if alive and isOwnerAlive() then observeShoot(payload) end

    if count >= 1 then
        return originalShootFire(shootSignal, ...)
    end
    return originalShootFire(shootSignal, self)
end

shootSignal.Fire = hookedShootFire

local function currentMeterValue(meter)
    local offset = meter.character:GetAttribute("meterOffset")
    if typeof(offset) ~= "Vector2" then
        return nil
    end

    if not meter.fill then
        return nil
    end
    local rotation = meter.character:GetAttribute("meterRotation") or meter.fill.Rotation
    local direction, span, size = gradientGeometry(meter.fill, rotation)
    if not direction then
        return nil
    end
    return Vector2.new(offset.X * size.X, offset.Y * size.Y):Dot(direction) / span
end

local heartbeatConnection = nil
stepMeter = function()
    local meter = state.meter
    if not meter or not meter.active or meter.fired or not meter.target then
        return
    end
    if not CONFIG.Enabled then return end
    if not state.holding and not meter.inputReleased and not state.autoReleased
        and meter.character:GetAttribute("Action")=="Shooting" then state.holding=true end
    if not state.holding then return end

    local now = os.clock()
    local value = currentMeterValue(meter)
    if not value then
        return
    end

    meter.value = value
    local last=meter.samples[#meter.samples]
    if not last or math.abs(last.v-value)>1e-6 then table.insert(meter.samples,{t=now,v=value}) end
    while #meter.samples > 2 and now - meter.samples[1].t > 0.3 do
        table.remove(meter.samples, 1)
    end
    while #meter.samples > 16 do
        table.remove(meter.samples, 1)
    end

    local first = meter.samples[1]
    local dt = now - first.t
    if #meter.samples>=2 and dt>=0.005 then
        local rate = (value - first.v) / dt
        if rate > 0 then
            if meter.rate > 0 then
                meter.rate = meter.rate * 0.55 + rate * 0.45
            else
                meter.rate = rate
            end
            meter.rate = clamp(meter.rate, 0.05, 10)
        end
    end

    -- Registration can arrive before the first new offset; a stale value
    -- from the previous shot must not trigger a release.
    if meter.rate <= 0 then
        return
    end
    local rate = meter.rate
    local lead = (getPing() * CONFIG.PingScale + CONFIG.ExtraLead) * rate
    local releaseAt = meter.target - lead

    if value >= releaseAt then
        fireRelease("meter")
        return
    end

    if not meter.scheduled and meter.rate > 0 then
        local remain = (releaseAt - value) / meter.rate
        if remain <= CONFIG.ScheduleWindow then
            meter.scheduled = true
            local token = meter.token
            local revision = meter.revision

            task.delay(math.max(remain, 0), function()
                local current = state.meter
                if not current or current.token ~= token or not current.active or current.fired then
                    if current and current.token == token then
                        current.scheduled = false
                    end
                    return
                end

                if current.revision~=revision then return end
                if not state.holding or not CONFIG.Enabled then
                    current.scheduled = false
                    return
                end

                local valueNow = currentMeterValue(current)
                if valueNow and valueNow >= releaseAt - 0.004 then
                    current.value = valueNow
                    fireRelease("meter")
                else
                    current.scheduled = false
                end
            end)
        end
    end
end
heartbeatConnection=RunService.Heartbeat:Connect(stepMeter)

local function updateMeterCal(release,index)
    if not CONFIG.AutoCalibrate or not release.clean then return end
    local entry=getCalEntry(release.key,release.geometryBase,release.window)
    local limit=math.min(CONFIG.CalibrationLimit,release.window*.5)
    if index==5 then
        entry.bias=clamp(release.fill+release.lead+release.window*.5-release.geometryBase,-limit,limit)
    else
        local step=math.min(.01,release.window*.12)
        entry.bias=clamp(entry.bias+(5-index)*step,-limit,limit)
    end
    entry.base=release.geometryBase+entry.bias
    saveCal()
end

local function onFeedback(character, _contest, timingIndex)
    if not isLocalCharacter(character) then
        return
    end
    stats.contest = _contest

    local index = tonumber(timingIndex)
    if not index or index < 1 or index > 8 then
        return
    end

    local release = state.lastRelease
    if not release then
        return
    end

    if os.clock() - release.at > CONFIG.FeedbackTimeout then
        state.lastRelease = nil
        return
    end

    state.lastRelease = nil
    stats.last = tostring(index)
    if index == 5 then
        stats.perfect += 1
    end

    if release.mode == "meter" then
        updateMeterCal(release, index)
    end
end

local connections = {}

local function track(connection)
    if connection then
        table.insert(connections, connection)
    end
    return connection
end

track(meterRegister:Connect(function(character, meterType, window)
    startMeter(character, meterType, window)
end))

if meterUpdate then
    track(meterUpdate:Connect(function(character, window)
        updateGreenWindow(character, window)
    end))
end

if meterUnregister then
    track(meterUnregister:Connect(function(character)
        stopMeter(character)
    end))
end

track(showFeedback:Connect(function(character, contest, timingIndex)
    onFeedback(character, contest, timingIndex)
end))


local api = { Version = 3, Config = CONFIG, Calibration = cal, Stats = stats }
function api:PreviewPerfectChance(chance,roll,sample,width)
    return selectRelease(sample,width,chance,roll)
end
function api:SetEnabled(value)
    if not alive then return end
    CONFIG.Enabled = value == true
    if not CONFIG.Enabled then
        state.holding = false
        state.shotToken += 1
        state.meterToken += 1
        state.dunkToken += 1
        if state.meter then state.meter.active = false; state.meter.scheduled = false end
    end
end
function api:ResetCalibration()
    cal.meter = {}
    local meter=state.meter
    if meter and meter.active and meter.geometryBase then
        meter.base=meter.geometryBase
        meter.target=clamp(meter.base-meter.window*.5+meter.varianceOffset,.02,.98)
        meter.revision+=1;meter.scheduled=false
    end
    self.Calibration = cal
    persistCal()
end
function api:Status()
    local pending = 0
    for _ in pairs(jobs) do pending += 1 end
    return { enabled = CONFIG.Enabled, ping = getPing(), meter = state.meter,
        stats = stats, holding = state.holding, unloaded = not alive,
        connections = #connections + (heartbeatConnection and 1 or 0), pendingTasks = pending,
        hookOwned = shootSignal.Fire == hookedShootFire }
end
function api:Unload()
    if not alive then return end
    if saveQueued then persistCal();saveQueued=false end
    self:SetEnabled(false)
    disconnectMeter(state.meter)
    alive = false; state.unloaded = true; state.meter = nil
    if heartbeatConnection then heartbeatConnection:Disconnect(); heartbeatConnection = nil end
    for _, connection in ipairs(connections) do connection:Disconnect() end
    table.clear(connections)
    for thread in pairs(jobs) do pcall(nativeTask.cancel, thread) end
    table.clear(jobs)
    -- Do not overwrite a newer wrapper installed by another owner.
    if shootSignal.Fire == hookedShootFire then shootSignal.Fire = originalShootFire end
end
return api

end

end)()
local CreateFeatures = (function()
-- Embedded by build.py into practicalbasketball.lua; no runtime require.
return function(context)
    local Players=game:GetService("Players")
    local RunService=game:GetService("RunService")
    local self={Stopped=false,Links={},Owned={},Cooldown={},Held={},RecentDirection=Vector3.zero,RecentSpeed=0,
        Action=nil,ActionAt=0,LastScan=0,Targets={},Balls={},LastError=nil,Contest=0,JellyRolled=false,Calls=0}
    local random=Random.new()
    local limits={ScanInterval=.1,MaxCharacters=64,MaxBalls=128,ReactionInterval=.05,MoveEpsilon=.05,MaxFrame=.1}
    local function read(name,default)
        local value=context.Read(name)
        if value==nil then return default end
        return value
    end
    local function planar(v)return Vector3.new(v.X,0,v.Z)end
    local function root(c)return c and c:FindFirstChild("HumanoidRootPart")end
    local function goal(c)
        if not c then return nil end
        local value=c:GetAttribute("Goal")
        if typeof(value)=="Vector3" then return value elseif typeof(value)=="CFrame" then return value.Position end
        local attributes=c:FindFirstChild("Attributes")
        local holder=attributes and attributes:FindFirstChild("Goal")
        local item=holder and holder:IsA("ObjectValue") and holder.Value
        if item and item:IsA("BasePart")then return item.Position end
        if item and item:IsA("Model")then return item:GetPivot().Position end
        return nil
    end
    local function aero()
        local ok,value=pcall(function()
            if type(getrenv)=="function"then local env=getrenv();return env._G and env._G.Aero end
            return _G.Aero
        end)
        return ok and value or nil
    end
    local function owned(object,property,value,attribute,flag)
        if not object or not object.Parent then return end
        local current
        if attribute then current=object:GetAttribute(property)else current=object[property]end
        if current==value then return end
        local fields=self.Owned[object]
        if not fields then fields={};self.Owned[object]=fields end
        local key=(attribute and "a:"or"p:")..property
        if not fields[key]then fields[key]={Before=current,Property=property,Attribute=attribute,Flag=flag}end
        local record=fields[key]
        if record.Last~=nil and current~=record.Last then record.Before=current end
        record.Last=value
        if attribute then object:SetAttribute(property,value)else object[property]=value end
    end
    local function restore(flag)
        for object,fields in pairs(self.Owned)do
            for key,record in pairs(fields)do
                if not flag or record.Flag==flag then
                    pcall(function()
                        if not object.Parent then return end
                        local value
                        if record.Attribute then value=object:GetAttribute(record.Property)else value=object[record.Property]end
                        if value==record.Last then
                            if record.Attribute then object:SetAttribute(record.Property,record.Before)else object[record.Property]=record.Before end
                        end
                    end)
                    fields[key]=nil
                end
            end
            if next(fields)==nil then self.Owned[object]=nil end
        end
    end
    local function send(a,name,payload,hasPayload)
        local signal=a and a.Services and a.Services.InputService and a.Services.InputService[name]
        if not signal or type(signal.Fire)~="function"then self.LastError="InputService."..name.." unavailable";return false end
        local ok,err=pcall(function()if hasPayload then signal:Fire(payload)else signal:Fire()end end)
        if not ok then self.LastError=name..": "..tostring(err)else self.Calls+=1 end
        return ok
    end
    local function ready(name,now,delay)
        if now<(self.Cooldown[name]or 0)then return false end
        self.Cooldown[name]=now+delay;return true
    end
    local function hold(a,name,on)
        if self.Held[name]==on then return end
        if not on and self.Held[name]~=true then self.Held[name]=false;return end
        local payload=name=="HoldG"and{HoldingG=on}or on
        if send(a,name,payload,true)then self.Held[name]=on end
    end
    local function heading(a,part)
        local character=a and a.Controllers and a.Controllers.Player and a.Controllers.Player.Character
        local move=character and character.Movement
        local direction=move and (move.MoveDirection or move.lastMoveDirection)
        if typeof(direction)=="Vector3"and planar(direction).Magnitude>.1 then return planar(direction).Unit end
        local v=planar(part.AssemblyLinearVelocity)
        return v.Magnitude>.1 and v.Unit or nil
    end
    function self:Refresh()
        local disabled={}
        for object,fields in pairs(self.Owned)do
            for _,record in pairs(fields)do if record.Flag and record.Flag~="Motion"and not read(record.Flag,false)then disabled[record.Flag]=true end end
        end
        for flag in pairs(disabled)do restore(flag)end
        local a=aero()
        if not read("AlwaysSprint",false)and self.Held.Sprint then hold(a,"Sprint",false)end
        if not read("AutoGuard",false)and self.Held.HoldG then hold(a,"HoldG",false)end
    end
    function self:Step(dt,now)
        if self.Stopped then return end
        local c=context.Character();local r=root(c);local a=aero()
        if not c or not r or not a then self:Refresh();return end
        local action=c:GetAttribute("Action")or""
        local restricted=c:GetAttribute("Fouled")==true or action=="Fouled"or action=="Inbounding"or c:GetAttribute("Emoting")==true
        if restricted then hold(a,"HoldG",false);hold(a,"Sprint",false);restore();return end
        if self.Character~=c then
            restore();hold(a,"Sprint",false);hold(a,"HoldG",false)
            self.Character=c;self.Action=nil;self.AutoShotAt=nil
        end
        if action~=self.Action then
            self.Action=action;self.ActionAt=now;self.JellyRolled=false
            self.GlideEntry=self.RecentSpeed;self.GlideDirection=self.RecentDirection
        end
        if now-self.LastScan>=limits.ScanInterval then
            self.LastScan=now;self.Targets={};self.Balls={}
            local folder=workspace:FindFirstChild("Characters")
            if folder then
                for i,other in ipairs(folder:GetChildren())do
                    if i>limits.MaxCharacters then break end
                    local part=root(other)
                    if other~=c and part then
                        local mineTeam,theirTeam=c:GetAttribute("Team"),other:GetAttribute("Team")
                        local enemy=read("IgnoreTeam",false)or not mineTeam or mineTeam==0 or mineTeam~=theirTeam
                        if enemy then table.insert(self.Targets,{Character=other,Root=part,Distance=(r.Position-part.Position).Magnitude})end
                    end
                end
            end
            local balls=workspace:FindFirstChild("Basketballs")
            if balls then for i,ball in ipairs(balls:GetChildren())do
                if i>limits.MaxBalls then break end
                if ball:IsA("BasePart")and ball:GetAttribute("Active")~=false and ball:GetAttribute("Anchored")~=true then table.insert(self.Balls,ball)end
            end end
        end
        local ownsBall=c:GetAttribute("Basketball")~=nil and c:GetAttribute("Basketball")~=false
        local rim=goal(c);local rimDistance=rim and planar(rim-r.Position).Magnitude or math.huge
        local nearest,handler,threat
        self.Contest=0
        for _,candidate in ipairs(self.Targets)do
            if candidate.Root.Parent then
                candidate.Distance=(r.Position-candidate.Root.Position).Magnitude
                if not nearest or candidate.Distance<nearest.Distance then nearest=candidate end
                local otherAction=candidate.Character:GetAttribute("Action")or""
                if candidate.Character:GetAttribute("Basketball")and(not handler or candidate.Distance<handler.Distance)then handler=candidate end
                if (otherAction=="Blocking"or otherAction=="Jumping"or candidate.Character:GetAttribute("InAir")==true)
                    and candidate.Distance<=read("JellyRange",9)then threat=candidate end
                self.Contest=math.max(self.Contest,math.clamp(1-candidate.Distance/read("ContestRange",10),0,1)*100)
            end
        end
        if read("StaminaLock",false)then
            local stamina=c:GetAttribute("Stamina")
            if type(stamina)=="number"then owned(c,"Stamina",c:GetAttribute("MaxStamina")or 100,true,"StaminaLock")end
        end
        if read("NoStun",false)and c:GetAttribute("Stunned")==true then
            owned(c,"Stunned",false,true,"NoStun")
            if c:GetAttribute("CanMove")==false and(action==""or action=="Stunned")then owned(c,"CanMove",true,true,"NoStun")end
        end
        if read("NoDebounce",false)then for _,name in ipairs({"Debounce","DodgeDebounce","BoxoutPushDebounce"})do
            if c:GetAttribute(name)==true then owned(c,name,false,true,"NoDebounce")end
        end end
        if read("NoColdZone",false)and c:GetAttribute("Cold")==true then owned(c,"Cold",false,true,"NoColdZone")end
        local proxy=workspace:FindFirstChild("ProxyCharacter")
        local mover=proxy and proxy:FindFirstChild("MovementVelocity")
        local direction=proxy and heading(a,proxy)
        if read("AlwaysSprint",false)and direction and (action==""or action=="Dribbling")then hold(a,"Sprint",true)
        elseif self.Held.Sprint and not read("AlwaysSprint",false)then hold(a,"Sprint",false)end
        if read("CustomWalkspeed",false)then
            owned(c,"WalkSpeed",read("Walkspeed",16),true,"CustomWalkspeed")
            local humanoid=c:FindFirstChildOfClass("Humanoid")
            if humanoid then owned(humanoid,"WalkSpeed",read("Walkspeed",16),false,"CustomWalkspeed")end
        end
        local desired
        if proxy and mover and mover:IsA("BodyVelocity")then
            local velocity=planar(proxy.AssemblyLinearVelocity)
            if action~="Dribbling"and action~="Gathering"and action~="Shooting"and velocity.Magnitude>1 then
                self.RecentDirection=velocity.Unit;self.RecentSpeed=velocity.Magnitude
            end
            local elapsed=now-self.ActionAt
            local flag,speed,strength,length
            if action=="Dribbling"and read("DribbleGlide",false)then flag="DribbleGlide";speed=read("DribbleTopSpeed",15);strength=read("GlideStrength",100)/100;length=read("GlideLength",900)/1000
            elseif action=="Gathering"and read("GatherGlide",false)and rimDistance>13 then flag="GatherGlide";speed=read("GatherTopSpeed",14);strength=1;length=read("GatherLength",450)/1000
            elseif action=="Shooting"and read("ShotGlide",false)and rimDistance>13 then flag="ShotGlide";speed=read("ShotTopSpeed",10);strength=1;length=read("ShotGlideLength",300)/1000 end
            if flag and elapsed<=length and c:GetAttribute("Stunned")~=true and c:GetAttribute("CanMove")~=true then
                local dir=direction or (self.GlideDirection.Magnitude>.1 and self.GlideDirection)
                if dir then
                    local amount=math.min(math.max(self.GlideEntry or 0,velocity.Magnitude),speed)
                    desired=planar(mover.Velocity):Lerp(dir*amount,math.clamp(strength,0,1))
                end
            end
            if action=="Dribbling"and read("DribbleEnhancer",false)and not desired
                and c:GetAttribute("CanMove")~=true and c:GetAttribute("Stunned")~=true then
                local travel=planar(proxy.AssemblyLinearVelocity)
                if travel.Magnitude>.1 then
                    local extra=math.min(read("Enhancer",.02)*60,read("EnhancerSpeedCap",20))*dt
                    proxy.CFrame+=travel.Unit*extra
                end
            end
            if c:GetAttribute("CanMove")==true and read("CustomWalkspeed",false)and direction then desired=direction*read("Walkspeed",16)end
            if read("AutoGuard",false)and handler and not ownsBall and handler.Distance<=read("GuardRange",22)then
                hold(a,"HoldG",true)
                local target=handler.Root.Position
                local basket=goal(handler.Character)
                local axis=basket and planar(basket-target)or planar(-handler.Root.CFrame.LookVector)
                if axis.Magnitude>.1 then target+=axis.Unit*read("GuardGap",4)end
                local difference=planar(target-r.Position)
                if difference.Magnitude>.5 then desired=difference.Unit*math.min(read("GuardSpeed",13),difference.Magnitude*4)end
            elseif self.Held.HoldG then hold(a,"HoldG",false)end
            if desired then
                owned(mover,"Velocity",Vector3.new(desired.X,mover.Velocity.Y,desired.Z),false,"Motion")
                self.LastMotion=desired
            else restore("Motion");self.LastMotion=nil;self.NativeMotion=nil end
        end
        if now-(self.LastActions or 0)<limits.ReactionInterval then return end
        self.LastActions=now
        local wantDunk=read("AutoDunk",false)and rimDistance<=read("DunkRange",13)
        if (read("AutoShoot",false)or wantDunk)and ownsBall and (action==""or action=="Idle")and rimDistance<=read("ShootRange",80)
            and (not read("ShotContest",false)or self.Contest<=read("MaxContest",20))and ready("Shoot",now,read("ShootCooldown",1.5))then
            local dunk=read("AutoDunk",false)and rimDistance<=read("DunkRange",13)
            if send(a,"Shoot",{Shoot=true,Input="E",UseSpace=dunk,Sprint=dunk},true)then
                if dunk then send(a,"Jump")end
                self.AutoShotAt=now
            end
        end
        if self.AutoShotAt and context.IsHolding and not context.IsHolding()then self.AutoShotAt=nil end
        if self.AutoShotAt and now-self.AutoShotAt>read("ShotTimeout",2.5)then send(a,"Shoot",{Shoot=false},true);self.AutoShotAt=nil end
        if action=="Shooting"and rimDistance<=read("JellyRange",13)and c:GetAttribute("CanClutch")==true and threat
            and read("AutoJelly",false)and not self.JellyRolled then
            self.JellyRolled=true
            local chance=read("JellyChance",100)
            if (chance>=100 or random:NextNumber(0,100)<chance)and ready("Jelly",now,.8)then send(a,"Clutch")end
        end
        if not ownsBall then
            if read("AutoSteal",false)and handler and handler.Distance<=read("StealRange",6)
                and handler.Character:GetAttribute("Action")~="Shooting"and ready("Steal",now,read("StealCooldown",.8))then send(a,"Steal")end
            local shooter=handler or nearest
            local shotIdentity=shooter and shooter.Character:GetAttribute("ShotStartTime")
            local shooterAction=shooter and shooter.Character:GetAttribute("Action")
            if shooter and(shooter.Character~=self.Shooter or shotIdentity~=self.ShotIdentity or shooterAction~=self.ShooterAction)then
                self.Shooter=shooter.Character;self.ShotIdentity=shotIdentity;self.ShooterAt=now;self.ShooterAction=shooterAction
            end
            if read("AutoBlock",false)and shooter and shooter.Distance<=read("BlockRange",9)
                and (shooter.Character:GetAttribute("Action")=="Shooting"or shooter.Character:GetAttribute("Action")=="Dunking")
                and now-(self.ShooterAt or now)>=read("BlockReaction",140)/1000
                and ready("Block",now,read("BlockCooldown",1))and ready("Jump",now,.25)then send(a,"Jump")end
            if read("AutoRebound",false)then for _,ball in ipairs(self.Balls)do
                if ball.Parent and ball:GetAttribute("MidShot")~=true then
                    local gap=ball.Position-r.Position
                    if planar(gap).Magnitude<=read("ReboundRange",9)and gap.Y>=1 and gap.Y<=read("ReboundHeight",15)
                        and ball.AssemblyLinearVelocity.Y<=0 and ready("Rebound",now,read("ReboundCooldown",1))and ready("Jump",now,.25)then send(a,"Jump");break end
                end
            end end
        end
    end
    function self:Status()return {Contest=self.Contest,Calls=self.Calls,Error=self.LastError}end
    function self:Unload()
        if self.Stopped then return end
        self.Stopped=true
        for _,link in ipairs(self.Links)do link:Disconnect()end
        table.clear(self.Links)
        local a=aero()
        if self.Held.Sprint then hold(a,"Sprint",false)end
        if self.Held.HoldG then hold(a,"HoldG",false)end
        if self.AutoShotAt then send(a,"Shoot",{Shoot=false},true)end
        restore()
    end
    local errors=0
    table.insert(self.Links,RunService.PreSimulation:Connect(function(dt)
        if self.Stopped then return end
        local ok,err=pcall(self.Step,self,math.min(dt,limits.MaxFrame),os.clock())
        if not ok then
            errors+=1;self.LastError=tostring(err)
            if errors==1 and context.Notify then context.Notify("Feature handler paused: "..tostring(err))end
            self:Unload()
        else errors=0 end
    end))
    return self
end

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
