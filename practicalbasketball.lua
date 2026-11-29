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
-- Game-dependent facts are tagged with where they came from:
--   [place] the saved client tree of Practical Basketball (the .rbxlx dumps in this repo)
--   [ref]   okdude42/main-scripts practical-basketball/pb-core.lua
--   [live]  read or exercised against a running client and reported back
-- Constants are grouped into tables on purpose: Luau allows 200 locals per function.
return function(context)
    local Players = game:GetService("Players")
    local RunService = game:GetService("RunService")
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local UserInputService = game:GetService("UserInputService")
    local LocalPlayer = Players.LocalPlayer
    local random = Random.new()

    local self = {
        Stopped = false, Closing = false, Links = {}, Owned = {}, Cooldown = {},
        Calls = 0, Errors = 0, LastError = nil,
        Contest = 0, ContestGap = math.huge, ContestOpen = true, ContestWho = nil,
    }

    local K = {
        Grace = 0.5, MaxChars = 64, MoveLimit = 27, GuardLimit = 27.4, TurnRate = 140,
        GlideLimit = 27, OpenBelow = 0.35, ShootCooldown = 1.6, LayupRange = 13, FrontCone = 0.34,
        DunkCooldown = 2, WindowMin = 4.6, WindowMax = 11, DriveStart = 20, DriveSwitch = 14,
        DriveMin = 6, DriveMax = 13, DrivePace = 15.5, StandAt = 8, RunSpeed = 16.8,
        DunkFacing = 0.35, DunkCone = 0.34, DunkAim = 0.6, DunkHoldMax = 3.5,
        GameSpeedCap = 17, StatMax = 99, BallReach = 6, SprintBonus = 3.35,
        ZoneStandIn = 4.6, ZoneStandOut = 11, ZoneDriveIn = 6, ZoneDriveOut = 20,
    }
    local SHADE = {
        Open = Color3.fromRGB(70, 230, 110), Close = Color3.fromRGB(255, 200, 70),
        Tight = Color3.fromRGB(255, 80, 80), DunkDrive = Color3.fromRGB(90, 180, 255),
        DunkStand = Color3.fromRGB(255, 170, 90),
    }
    -- [place] the Keyboard, Gamepad and Mobile input components fire exactly these payloads.
    local MSG = {
        PressShot = { Shoot = true, Input = "E" },
        ReleaseShot = { Shoot = false },
        PressSpace = { Shoot = true, Input = "E", UseSpace = true },
        ReleaseSpace = { Shoot = false, Input = "E", UseSpace = true },
        HoldOn = { HoldingG = true },
        HoldOff = { HoldingG = false },
    }
    local SET = {
        -- [place] Movement.UpdateMoveDirection: while CanMove is false the game drives the
        -- character, except during one of its own move actions.
        OwnMoves = {
            Dribbling = true, Shooting = true, Gathering = true, Dunking = true, ContactLayup = true,
            Layup = true, Passing = true, Stealing = true, Blocking = true, Jumping = true,
            Rebounding = true, CatchingPass = true, PassTransition = true, CatchingLob = true,
            AwaitingPass = true, Diving = true, Pushing = true, MovingShot = true, ClutchLayup = true,
            BlowbyPush = true, BlowingBy = true, Bumping = true, BumpingFail = true,
        },
        Walks = { Moving = true, Fouled = true, Inbounding = true },
        Ready = { [""] = true, Dribbling = true, PickingUp = true, Rebounding = true,
            CatchingPass = true, PassTransition = true },
        Shots = { Shooting = true, Dunking = true, ContactLayup = true, ClutchLayup = true,
            Layup = true, MovingShot = true },
        Jumpshots = { Shooting = true, MovingShot = true, FadeAway = true, Floater = true,
            PostFade = true, PostHook = true, CloseShot = true },
        Finishes = { Layup = true, ContactLayup = true, ClutchLayup = true, Dunking = true },
        -- [place] Movement.Update enters the Guard type only for these actions.
        GuardActions = { [""] = true, Stealing = true, BlowbyPush = true, Pushing = true },
        -- [place] the dribble actions a defender reacts to.
        Moves = { Dribbling = true, BlowingBy = true, BlowbyPush = true, Bumping = true },
        MagnetBusy = { Passing = true, CatchingPass = true, AwaitingPass = true, PassTransition = true,
            CatchingLob = true, Shooting = true, Inbounding = true, Gathering = true },
        Commit = { Blocking = 1.75, Jumping = 1.1, Stealing = 1.1, Pushing = 0.6, Diving = 1.4, Fouled = 1.2 },
        Airborne = { Blocking = true, Jumping = true },
        Covers = { Hidden = "Hidden", Player = "Player", Anonymous = "Anonymous", Redacted = "Redacted" },
        -- [live] Debounce and PickupDebounce are real character attributes; the other two
        -- come from [ref] and are only written when the game actually sets them.
        Debounces = { "Debounce", "PickupDebounce", "DodgeDebounce", "BoxoutPushDebounce" },
        MoveKeys = { Enum.KeyCode.W, Enum.KeyCode.A, Enum.KeyCode.S, Enum.KeyCode.D,
            Enum.KeyCode.Up, Enum.KeyCode.Down, Enum.KeyCode.Left, Enum.KeyCode.Right },
        -- [live] Sprint:FireServer(true) sets the Sprinting attribute; the rest are fallbacks.
        SprintForms = {
            function() return true end,
            function() return { Sprinting = true } end,
            function() return { Sprint = true } end,
        },
        SprintReleases = { false, { Sprinting = false }, { Sprint = false } },
        -- [place] Movement.GetAcceleration / GetBallHandle and Guard.GetLateral read these
        -- from Controllers.Player.SlotData.Attributes every frame.
        StatFields = {
            { Flag = "MaxAcceleration", Group = "Physicals", Stat = "Acceleration" },
            { Flag = "MaxBallHandle", Group = "Playmaking", Stat = "BallHandle" },
            { Flag = "MaxLateral", Group = "Defense", Stat = "LateralSpeed" },
        },
        Glide = { Dribbling = "DribbleGlide", Gathering = "GatherGlide", Shooting = "ShotGlide" },
        Priority = { Block = 5, Chase = 4, Dunk = 3, Guard = 2, Magnet = 1, Lane = 0 },
        Profile = {
            Block = { Accel = 60, Base = 8, Gain = 4, Stop = 0.25, Resume = 0.4 },
            Chase = { Accel = 60, Base = 8, Gain = 4, Stop = 1, Resume = 2 },
            Dunk = { Accel = 38, Base = 6, Gain = 1.6, Stop = 2, Resume = 4 },
            Guard = { Accel = 75, Base = 1.5, Gain = 5, Stop = 0.5, Resume = 1.1 },
            Magnet = { Accel = 60, Base = 5, Gain = 3, Stop = 1, Resume = 1.5 },
            Lane = { Accel = 60, Base = 5, Gain = 3, Stop = 1, Resume = 1.5 },
        },
        Sectors = {
            [0] = { W = true }, [1] = { W = true, D = true }, [2] = { D = true }, [3] = { S = true, D = true },
            [4] = { S = true }, [5] = { S = true, A = true }, [6] = { A = true }, [7] = { W = true, A = true },
        },
        KeyCodes = { W = Enum.KeyCode.W, A = Enum.KeyCode.A, S = Enum.KeyCode.S, D = Enum.KeyCode.D },
        KeyScans = { W = 0x57, A = 0x41, S = 0x53, D = 0x44 },
    }

    ----------------------------------------------------------------------
    -- shared helpers
    ----------------------------------------------------------------------
    local function read(name, default)
        local ok, value = pcall(context.Read, name)
        if not ok or value == nil then return default end
        return value
    end
    local function flag(name) return read(name, false) == true end
    local function number(name, default)
        local value = tonumber(read(name, default))
        if type(value) ~= "number" or value ~= value then return default end
        return value
    end
    local function colour(name, default)
        local value = read(name, nil)
        if typeof(value) == "Color3" then return value end
        return default
    end
    local function flat(v) return Vector3.new(v.X, 0, v.Z) end
    local function finite(v) return type(v) == "number" and v == v and math.abs(v) < math.huge end
    local function alive(object) return object ~= nil and object.Parent ~= nil end
    local function notify(message)
        if context.Notify then pcall(context.Notify, message) end
    end

    local function own(object, property, value, attribute, tag)
        if not alive(object) then return end
        local current
        if attribute then current = object:GetAttribute(property) else current = object[property] end
        if current == value then return end
        local fields = self.Owned[object]
        if not fields then fields = {}; self.Owned[object] = fields end
        local key = (attribute and "a:" or "p:") .. property
        local entry = fields[key]
        if not entry then
            entry = { Before = current, Property = property, Attribute = attribute, Tag = tag }
            fields[key] = entry
        end
        if entry.Last ~= nil and current ~= entry.Last then entry.Before = current end
        entry.Last = value
        if attribute then object:SetAttribute(property, value) else object[property] = value end
    end
    local function restore(tag)
        for object, fields in pairs(self.Owned) do
            for key, entry in pairs(fields) do
                if not tag or entry.Tag == tag then
                    pcall(function()
                        if not alive(object) then return end
                        local value
                        if entry.Attribute then value = object:GetAttribute(entry.Property) else value = object[entry.Property] end
                        if value == entry.Last then
                            if entry.Attribute then object:SetAttribute(entry.Property, entry.Before)
                            else object[entry.Property] = entry.Before end
                        end
                    end)
                    fields[key] = nil
                end
            end
            if next(fields) == nil then self.Owned[object] = nil end
        end
    end
    local function ready(key, now, delay)
        if now < (self.Cooldown[key] or 0) then return false end
        self.Cooldown[key] = now + delay
        return true
    end

    ----------------------------------------------------------------------
    -- Court: the live read of the game
    ----------------------------------------------------------------------
    local Court = {
        Now = 0, Mine = nil, Root = nil, Action = nil, HasBall = false,
        Count = 0, Chars = {}, Roots = {}, Foe = {}, Carry = {}, Motion = {},
        FoeHeld = false, TeamBall = false, Ping = 0.08, PingItem = nil, PingAt = 0,
        Forced = false, HandsOff = false, Stopped = false, Dead = false, WarmUp = false,
        FreeAt = -math.huge, WalkAt = -math.huge,
    }
    local Remotes = { Folder = nil, Cache = {} }
    local Rim = { Cache = {}, Next = 0, Wait = 0.5, Folder = nil, Fronts = {}, Lines = setmetatable({}, { __mode = "k" }) }
    local Ball = { Folder = nil, Part = nil, Next = 0 }
    local Proxy = { Part = nil, Mover = nil }
    local Cache = { Records = setmetatable({}, { __mode = "k" }), Motion = setmetatable({}, { __mode = "k" }) }

    -- [place][live] ReplicatedStorage.Aero.AeroRemoteServices.InputService holds one
    -- RemoteEvent per input: Shoot, Jump, Sprint, Steal, Clutch, HoldG, Dribble, Pass,
    -- Screen, DropBall, IntentionalFoul, MoveDirection, Post, Emote, GreenAnimation, Output.
    local function inputRemote(name)
        local remote = Remotes.Cache[name]
        if remote and remote.Parent ~= nil then return remote end
        if not Remotes.Folder or Remotes.Folder.Parent == nil then
            local aero = ReplicatedStorage:FindFirstChild("Aero")
            local services = aero and aero:FindFirstChild("AeroRemoteServices")
            Remotes.Folder = services and services:FindFirstChild("InputService") or nil
        end
        remote = Remotes.Folder and Remotes.Folder:FindFirstChild(name) or nil
        Remotes.Cache[name] = remote
        return remote
    end

    -- [place][live] AeroClient sets _G.Aero and Services.X.Y:Fire(...) forwards to
    -- RemoteEvent:FireServer(...). AutoGreen wraps that Fire to watch our own presses, so a
    -- Shoot press must travel through the signal when it exists or AutoGreen never sees the
    -- hold and never times the release.
    local function aeroTable()
        local ok, value = pcall(function()
            if type(getrenv) == "function" then
                local env = getrenv()
                local found = env and env._G and env._G.Aero
                if found then return found end
            end
            return _G.Aero
        end)
        return ok and value or nil
    end
    local function aeroSignal(name)
        local aero = aeroTable()
        local services = aero and aero.Services
        local service = services and services.InputService
        local signal = service and service[name]
        if signal and type(signal.Fire) == "function" then return signal end
        return nil
    end
    local function movementTypes()
        local aero = aeroTable()
        local controller = aero and aero.Controllers and aero.Controllers.Player
        local character = controller and controller.Character
        local movement = character and character.Movement
        if type(movement) ~= "table" then return nil, nil end
        return movement, type(movement.Types) == "table" and movement.Types or nil
    end

    local function isRelease(name, first)
        if name == "Shoot" then return type(first) == "table" and rawget(first, "Shoot") == false end
        if name == "HoldG" then return type(first) == "table" and rawget(first, "HoldingG") == false end
        return false
    end
    local function send(name, ...)
        if Court.HandsOff and not self.Closing and not isRelease(name, (...)) then return false end
        if name == "Shoot" then
            local signal = aeroSignal("Shoot")
            if signal then
                local ok, err = pcall(signal.Fire, signal, ...)
                if ok then self.Calls += 1; return true end
                self.LastError = "Shoot signal: " .. tostring(err)
            end
        end
        local remote = inputRemote(name)
        if not remote then
            self.LastError = "InputService." .. name .. " is not in ReplicatedStorage"
            return false
        end
        local ok, err = pcall(remote.FireServer, remote, ...)
        if ok then self.Calls += 1 else self.LastError = name .. ": " .. tostring(err) end
        return ok
    end

    local function record(character)
        local entry = Cache.Records[character]
        if not entry then entry = {}; Cache.Records[character] = entry end
        return entry
    end
    local function rootOf(character)
        if not character then return nil end
        local entry = record(character)
        local part = entry.Root
        if part and part.Parent == character then return part end
        part = character:FindFirstChild("HumanoidRootPart")
        entry.Root = (part and part:IsA("BasePart")) and part or nil
        return entry.Root
    end
    local function humanoidOf(character)
        local entry = record(character)
        local humanoid = entry.Humanoid
        if humanoid and humanoid.Parent == character then return humanoid end
        humanoid = character:FindFirstChildOfClass("Humanoid")
        entry.Humanoid = humanoid
        return humanoid
    end
    local function holds(character)
        local entry = record(character)
        local inner = entry.Inner
        if not inner or not inner:IsDescendantOf(character) then
            local folder = character:FindFirstChild("Attributes")
            inner = folder and folder:FindFirstChild("Basketball") or nil
            entry.Inner = inner
        end
        if inner and inner:IsA("ObjectValue") and inner.Value ~= nil then return true end
        local outer = entry.Outer
        if not outer or outer.Parent ~= character then
            outer = character:FindFirstChild("Basketball")
            entry.Outer = outer
        end
        if outer and outer:IsA("ObjectValue") and outer.Value ~= nil then return true end
        local carried = character:GetAttribute("Basketball")
        if carried ~= nil and carried ~= false and carried ~= "" then return true end
        return character:GetAttribute("Action") == "Dribbling"
    end
    local function stunned(character)
        if character:GetAttribute("Action") == "Stunned" then return true end
        return character:GetAttribute("Stunned") == true and character:GetAttribute("CanMove") == false
    end
    local function walking(character)
        local action = character and character:GetAttribute("Action")
        return type(action) == "string" and SET.Walks[action] == true
    end
    local function forced(character)
        if not character then return false end
        local action = character:GetAttribute("Action")
        if action == "Moving" or action == "Fouled" or action == "Inbounding" or action == "Stunned" then return true end
        if character:GetAttribute("CanMove") == false then
            return not (type(action) == "string" and SET.OwnMoves[action])
        end
        return false
    end
    local function free(character)
        if not character or stunned(character) then return false end
        return character:GetAttribute("CanMove") ~= false or character:GetAttribute("Action") == "Dribbling"
    end
    local function proxy()
        local part = Proxy.Part
        if not part or part.Parent ~= workspace then
            part = workspace:FindFirstChild("ProxyCharacter")
            Proxy.Part = (part and part:IsA("BasePart")) and part or nil
            Proxy.Mover = nil
            part = Proxy.Part
        end
        if not part then return nil, nil end
        local mover = Proxy.Mover
        if not mover or mover.Parent ~= part then
            mover = part:FindFirstChild("MovementVelocity")
            Proxy.Mover = (mover and mover:IsA("BodyVelocity")) and mover or nil
        end
        return part, Proxy.Mover
    end

    ----------------------------------------------------------------------
    -- Keys: hold real WASD through the engine so the game moves us itself.
    -- [live] VirtualInputManager:SendKeyEvent(true, Enum.KeyCode.W, false, game) makes
    -- Movement.MoveDirection a real camera-relative vector and ramps WalkSpring; the game
    -- then applies its own guard speed and plays the defensive step animations. Writing
    -- MovementVelocity instead skips all of that, which is the glide-without-stepping look.
    ----------------------------------------------------------------------
    local Keys = { Holders = {}, Pressed = {}, Channel = 0, Vim = nil, Tried = false,
        Dead = false, Faking = 0, SentAt = -math.huge, Any = false, OffAt = -math.huge }
    local function keyChannel()
        if Keys.Channel ~= 0 then return Keys.Channel end
        if not Keys.Tried then
            Keys.Tried = true
            local ok, found = pcall(game.GetService, game, "VirtualInputManager")
            if ok and found then Keys.Vim = found end
        end
        if Keys.Vim then Keys.Channel = 1
        elseif type(keypress) == "function" and type(keyrelease) == "function" then Keys.Channel = 2 end
        return Keys.Channel
    end
    local function keySend(name, down)
        local way = keyChannel()
        Keys.SentAt = os.clock()
        if way == 1 then
            Keys.Faking += 1
            local ok = pcall(function() Keys.Vim:SendKeyEvent(down, SET.KeyCodes[name], false, game) end)
            Keys.Faking -= 1
            if ok then return true end
            Keys.Vim, Keys.Channel = nil, 0
            way = keyChannel()
        end
        if way == 2 then
            return (pcall(down and keypress or keyrelease, SET.KeyScans[name]))
        end
        Keys.Dead = true
        return false
    end
    local function keyApply()
        local wanted = {}
        for _, set in pairs(Keys.Holders) do
            for name, down in pairs(set) do
                if down then wanted[name] = true end
            end
        end
        if Keys.Dead or Court.Forced or Court.HandsOff or UserInputService:GetFocusedTextBox() ~= nil then
            wanted = {}
        end
        for name in pairs(SET.KeyCodes) do
            local want = wanted[name] == true
            if (Keys.Pressed[name] == true) ~= want then
                if want then
                    Keys.Pressed[name] = keySend(name, true) or nil
                else
                    Keys.Pressed[name] = nil
                    keySend(name, false)
                end
            end
        end
        local any = next(Keys.Pressed) ~= nil
        if Keys.Any and not any then Keys.OffAt = os.clock() end
        Keys.Any = any
    end
    local function keyHold(owner, set)
        if not set and not Keys.Holders[owner] then return end
        Keys.Holders[owner] = set
        keyApply()
    end
    local function keyClear()
        table.clear(Keys.Holders)
        keyApply()
    end
    -- The user's own steering, ignoring the keys we are holding ourselves.
    local function userSteering(character)
        if UserInputService:GetFocusedTextBox() then return false end
        for _, key in ipairs(SET.MoveKeys) do
            local ours = (Keys.Pressed.W and key == Enum.KeyCode.W) or (Keys.Pressed.A and key == Enum.KeyCode.A)
                or (Keys.Pressed.S and key == Enum.KeyCode.S) or (Keys.Pressed.D and key == Enum.KeyCode.D)
            if not ours and UserInputService:IsKeyDown(key) then return true end
        end
        if not Keys.Any and os.clock() - Keys.OffAt > 0.3 then
            local humanoid = character and humanoidOf(character)
            if humanoid and humanoid.MoveDirection.Magnitude > 0.1 then return true end
        end
        return false
    end
    local function cameraBasis()
        local camera = workspace.CurrentCamera
        if not camera then return nil, nil end
        local forward = flat(camera.CFrame.LookVector)
        if forward.Magnitude < 0.01 then forward = flat(camera.CFrame.UpVector) end
        if forward.Magnitude < 0.01 then return nil, nil end
        forward = forward.Unit
        return forward, Vector3.new(-forward.Z, 0, forward.X)
    end
    local function sectorFor(direction)
        local forward, right = cameraBasis()
        if not forward then return nil end
        local x, z = direction:Dot(right), direction:Dot(forward)
        if x * x + z * z < 1e-4 then return nil end
        local index = math.floor(math.atan2(x, z) / (math.pi / 4) + 0.5) % 8
        return SET.Sectors[index]
    end
    local function heading()
        if UserInputService:GetFocusedTextBox() then return nil end
        local forward, right = cameraBasis()
        if not forward then return nil end
        local x, z = 0, 0
        if UserInputService:IsKeyDown(Enum.KeyCode.W) or UserInputService:IsKeyDown(Enum.KeyCode.Up) then z += 1 end
        if UserInputService:IsKeyDown(Enum.KeyCode.S) or UserInputService:IsKeyDown(Enum.KeyCode.Down) then z -= 1 end
        if UserInputService:IsKeyDown(Enum.KeyCode.D) or UserInputService:IsKeyDown(Enum.KeyCode.Right) then x += 1 end
        if UserInputService:IsKeyDown(Enum.KeyCode.A) or UserInputService:IsKeyDown(Enum.KeyCode.Left) then x -= 1 end
        if x == 0 and z == 0 then return nil end
        local wanted = forward * z + right * x
        if wanted.Magnitude < 0.01 then return nil end
        return wanted.Unit
    end
    local function sprintHeld()
        return UserInputService:GetFocusedTextBox() == nil and UserInputService:IsKeyDown(Enum.KeyCode.LeftShift)
    end

    ----------------------------------------------------------------------
    -- court geometry
    ----------------------------------------------------------------------
    local function rims()
        if Rim.Cache[1] and Rim.Cache[1]:IsDescendantOf(workspace) then return Rim.Cache end
        local now = Court.Now
        if now < Rim.Next then return Rim.Cache end
        table.clear(Rim.Cache)
        table.clear(Rim.Fronts)
        local hoops = workspace:FindFirstChild("Hoops", true)
        if hoops then
            Rim.Folder = hoops
            for _, descendant in ipairs(hoops:GetDescendants()) do
                if descendant.Name == "Rim" and descendant:IsA("BasePart") then table.insert(Rim.Cache, descendant) end
            end
        end
        Rim.Wait = Rim.Cache[1] and 0.5 or math.min(Rim.Wait * 1.5, 4)
        Rim.Next = now + Rim.Wait
        return Rim.Cache
    end
    local function rimDistance(position)
        local best, bestRim
        for _, rim in ipairs(rims()) do
            local away = flat(rim.Position - position).Magnitude
            if not best or away < best then best, bestRim = away, rim end
        end
        return best, bestRim
    end
    local function facingRim(root, facing, range)
        local look = flat(root.CFrame.LookVector)
        local best, bestDistance = nil, math.huge
        for _, rim in ipairs(rims()) do
            local toRim = flat(rim.Position - root.Position)
            local away = toRim.Magnitude
            local dot = away > 0.01 and look:Dot(toRim) / away or 1
            if dot >= facing and away <= range and away < bestDistance then best, bestDistance = rim, away end
        end
        return best, bestDistance
    end
    -- [live] the Goal attribute does not exist; Attributes.Goal is an ObjectValue pointing
    -- at the hoop the character attacks.
    local function goalRim(character)
        if not character then return nil end
        local entry = record(character)
        local value = entry.Goal
        if not value or not value:IsDescendantOf(character) then
            local folder = character:FindFirstChild("Attributes")
            value = folder and folder:FindFirstChild("Goal") or nil
            entry.Goal = value
        end
        local position
        if value and value:IsA("ObjectValue") then
            local target = value.Value
            if target and target:IsA("BasePart") then position = target.Position
            elseif target and target:IsA("Model") then position = target:GetPivot().Position end
        end
        if not position then
            local attribute = character:GetAttribute("Goal")
            if typeof(attribute) == "Vector3" then position = attribute
            elseif typeof(attribute) == "CFrame" then position = attribute.Position end
        end
        if not position then return nil end
        local away, rim = rimDistance(position)
        return (away and away < 20) and rim or nil
    end
    local function rimFront(rim)
        local known = Rim.Fronts[rim]
        if known ~= nil then return known or nil end
        local found = nil
        local model = rim
        while Rim.Folder and model.Parent and model.Parent ~= Rim.Folder do model = model.Parent end
        if Rim.Folder and model ~= rim and model.Parent == Rim.Folder then
            for _, descendant in ipairs(model:GetDescendants()) do
                local name = string.lower(descendant.Name)
                if descendant ~= rim and descendant:IsA("BasePart")
                    and (string.find(name, "board", 1, true) or string.find(name, "glass", 1, true)) then
                    local away = flat(rim.Position - descendant.Position)
                    if away.Magnitude > 0.3 then found = away.Unit end
                    break
                end
            end
        end
        if not found then
            local best, bestDistance = nil, math.huge
            for _, other in ipairs(Rim.Cache) do
                if other ~= rim then
                    local away = flat(other.Position - rim.Position).Magnitude
                    if away >= 30 and away < bestDistance then best, bestDistance = other, away end
                end
            end
            if best then found = flat(best.Position - rim.Position).Unit end
        end
        Rim.Fronts[rim] = found or false
        return found
    end
    local function ball()
        local now = Court.Now
        if Ball.Part and now < Ball.Next and Ball.Folder and Ball.Part:IsDescendantOf(Ball.Folder) then return Ball.Part end
        Ball.Next = now + 0.2
        Ball.Part = nil
        if not Ball.Folder or Ball.Folder.Parent ~= workspace then Ball.Folder = workspace:FindFirstChild("Basketballs") end
        if not Ball.Folder then return nil end
        local origin = Court.Root and Court.Root.Position or nil
        local bestDistance = math.huge
        for _, child in ipairs(Ball.Folder:GetChildren()) do
            local part = child:IsA("BasePart") and child or (child:IsA("Model") and child.PrimaryPart or nil)
            if part then
                local away = origin and (part.Position - origin).Magnitude or 0
                if away < bestDistance then bestDistance, Ball.Part = away, part end
            end
        end
        return Ball.Part
    end
    local function ballNear(position, reach)
        local found = ball()
        if not found then return nil end
        return (found.Position - position).Magnitude <= reach
    end

    ----------------------------------------------------------------------
    -- roster
    ----------------------------------------------------------------------
    local function isEnemy(mine, character)
        if character:GetAttribute("TeamIndex") ~= mine:GetAttribute("TeamIndex") then return true end
        local theirs, ours = character:GetAttribute("Team"), mine:GetAttribute("Team")
        if theirs == nil or ours == nil then return false end
        return theirs ~= ours
    end
    local function validTarget(character, mine)
        if character == mine or character.Name == "InvisCharacter" or not character:IsA("Model") then return false end
        if character:GetAttribute("TeamIndex") ~= nil then return true end
        return character:FindFirstChildOfClass("Humanoid") ~= nil
    end
    local function trackMotion(character, part, now)
        local entry = Cache.Motion[character]
        if not entry then entry = {}; Cache.Motion[character] = entry end
        local real = part.Anchored and Vector3.zero or part.AssemblyLinearVelocity
        if real.Magnitude > 0.5 then
            entry.Smooth, entry.Seen, entry.At = real, part.Position, now
            return real
        end
        local last, at = entry.Seen, entry.At or now
        local smooth = entry.Smooth or Vector3.zero
        local dt = now - at
        if last and dt > 0.01 and dt <= 0.5 then
            local step = (part.Position - last) / dt
            if step.Magnitude > 120 then step = Vector3.zero end
            smooth = smooth:Lerp(step, math.min(dt * 12, 1))
            entry.Seen, entry.At = part.Position, now
        elseif not last or dt > 0.5 then
            entry.Seen, entry.At = part.Position, now
            smooth = Vector3.zero
        end
        entry.Smooth = smooth
        return smooth
    end
    local function updatePing(now)
        if now < Court.PingAt then return end
        Court.PingAt = now + 0.25
        local ok, value = pcall(function()
            if not Court.PingItem then
                Court.PingItem = game:GetService("Stats").Network.ServerStatsItem["Data Ping"]
            end
            return Court.PingItem:GetValue()
        end)
        if ok and finite(value) and value > 0 then
            Court.Ping += (math.min(value / 1000, 0.6) - Court.Ping) * 0.25
            return
        end
        Court.PingItem = nil
        local got, seconds = pcall(function() return LocalPlayer:GetNetworkPing() end)
        if got and finite(seconds) and seconds > 0 then
            Court.Ping += (math.min(seconds * 2, 0.6) - Court.Ping) * 0.25
        end
    end
    local function refresh(now)
        Court.Now = now
        updatePing(now)
        local folder = workspace:FindFirstChild("Characters")
        local mine = nil
        if context.Character then
            local ok, found = pcall(context.Character)
            if ok then mine = found end
        end
        if folder and (not mine or mine.Parent ~= folder) then
            local named = folder:FindFirstChild(LocalPlayer.Name)
            if named then mine = named end
        end
        local root = rootOf(mine)
        Court.Mine, Court.Root = mine, root
        Court.Action = mine and mine:GetAttribute("Action") or nil
        Court.HasBall = mine ~= nil and holds(mine)
        local held = forced(mine)
        if mine and (walking(mine) or stunned(mine)) then Court.FreeAt = now end
        if mine and walking(mine) then Court.WalkAt = now end
        Court.Forced = held
        Court.HandsOff = mine ~= nil and (held or now - Court.FreeAt < K.Grace)
        -- [live] warm-up is being on the court before the game starts. In Private Gym and the
        -- park OnCourt is false, so nothing sits out there.
        Court.WarmUp = mine ~= nil and mine:GetAttribute("OnCourt") == true and mine:GetAttribute("InGame") ~= true
        local chars, roots, foe, carry, motion = Court.Chars, Court.Roots, Court.Foe, Court.Carry, Court.Motion
        local count, foeHeld, teamBall, walkers, inbound = 0, false, Court.HasBall, 0, false
        if folder and mine then
            for _, character in ipairs(folder:GetChildren()) do
                if count >= K.MaxChars then break end
                if validTarget(character, mine) then
                    local part = rootOf(character)
                    if part then
                        count += 1
                        local theirAction = character:GetAttribute("Action")
                        if theirAction == "Moving" then walkers += 1 end
                        if theirAction == "Inbounding" then inbound = true end
                        local has = holds(character)
                        local enemy = isEnemy(mine, character)
                        chars[count], roots[count] = character, part
                        foe[count], carry[count] = enemy, has
                        motion[count] = trackMotion(character, part, now)
                        if has then
                            if enemy then foeHeld = true else teamBall = true end
                        end
                    end
                end
            end
        end
        for index = count + 1, Court.Count do
            chars[index], roots[index], foe[index], carry[index], motion[index] = nil, nil, nil, nil, nil
        end
        Court.Count, Court.FoeHeld, Court.TeamBall = count, foeHeld, teamBall
        Court.Dead = inbound
        Court.Stopped = inbound or walkers >= 2 or Court.Action == "Fouled"
            or workspace:GetAttribute("FreecamEnabled") == true
            or LocalPlayer:GetAttribute("WatchingReplay") == true
    end
    local function nearestFoe(position)
        local best = math.huge
        for index = 1, Court.Count do
            if Court.Foe[index] then
                local away = (Court.Roots[index].Position - position).Magnitude
                if away < best then best = away end
            end
        end
        return best
    end
    local function motionOf(character)
        for index = 1, Court.Count do
            if Court.Chars[index] == character then return Court.Motion[index] or Vector3.zero end
        end
        return Vector3.zero
    end

    ----------------------------------------------------------------------
    -- Humanization: one place every defensive decision passes through
    ----------------------------------------------------------------------
    local H = { Seen = {}, Crossed = nil, CrossedFor = nil, Missing = {}, Actions = setmetatable({}, { __mode = "k" }) }
    local function humanMiss(key, now)
        local chance = number("Mistakes", 0)
        if chance <= 0 then
            H.Missing[key] = nil
            return false
        end
        local entry = H.Missing[key]
        if entry and now < entry then return true end
        if entry then H.Missing[key] = nil end
        if random:NextNumber(0, 100) < chance * 0.12 then
            H.Missing[key] = now + random:NextNumber(0.25, 0.8)
            return true
        end
        return false
    end
    -- Reaction Time is applied per target: a new man has to be seen before he is answered.
    local function humanSeen(key, target, now)
        local entry = H.Seen[key]
        if not entry or entry.Target ~= target then
            entry = { Target = target, At = now }
            H.Seen[key] = entry
        end
        local wait = number("ReactionTime", 0) / 1000
        return now - entry.At >= wait
    end
    local function humanCrossed(target, now)
        local chance = number("GetCrossed", 0)
        if chance <= 0 or not target then
            H.Crossed = nil
            return false
        end
        if H.Crossed and now < H.Crossed then return true end
        local entry = H.Actions[target]
        local action = target:GetAttribute("Action")
        if entry ~= action then
            H.Actions[target] = action
            if type(action) == "string" and SET.Moves[action] and random:NextNumber(0, 100) < chance then
                H.Crossed = now + random:NextNumber(0.3, 0.9)
                return true
            end
        end
        return false
    end
    -- Legit Look only lets us answer what a player could actually see on screen.
    local function humanSees(part)
        if not flag("LegitLook") or not part then return true end
        local camera = workspace.CurrentCamera
        if not camera then return true end
        local toward = part.Position - camera.CFrame.Position
        if toward.Magnitude < 1 then return true end
        return camera.CFrame.LookVector:Dot(toward.Unit) > 0.25
    end
    local function humanSmooth(previous, wanted, dt)
        local smooth = math.clamp(number("Smoothness", 0), 0, 1)
        if smooth <= 0 or not previous then return wanted end
        local alpha = 1 - math.exp(-(1 - smooth * 0.92) * 14 * math.min(dt, 0.1))
        local mixed = previous:Lerp(wanted, alpha)
        return mixed.Magnitude > 0.01 and mixed or wanted
    end

    ----------------------------------------------------------------------
    -- Mover: the blatant channel. One owner writes MovementVelocity before physics.
    -- [place] Guard.UpdateVelocity zeroes any guard velocity over 27.5, so the cap stays
    -- under it; Movement.UpdateVelocity rewrites the BodyVelocity every frame regardless.
    ----------------------------------------------------------------------
    local Mover = { Owner = nil, Goal = Vector3.zero, Speed = 0, SetAt = -math.huge,
        Moving = false, Last = nil, Pace = nil }
    function Mover.set(owner, goal, speed)
        local now = Court.Now
        local current = Mover.Owner
        if current and current ~= owner and now - Mover.SetAt < 0.12
            and SET.Priority[current] > SET.Priority[owner] then
            return
        end
        if current ~= owner then Mover.Moving, Mover.Pace = false, nil end
        Mover.Owner, Mover.Goal, Mover.Speed, Mover.SetAt = owner, goal, speed, now
    end
    function Mover.clear(owner)
        if Mover.Owner == owner then Mover.Owner = nil end
    end
    function Mover.active() return Mover.Owner ~= nil and Mover.Moving end
    function Mover.halt(mover)
        Mover.Moving, Mover.Pace = false, nil
        local written = Mover.Last
        Mover.Last = nil
        if written and mover and alive(mover) then
            pcall(function()
                if (mover.Velocity - written).Magnitude < 0.05 then mover.Velocity = Vector3.zero end
            end)
        end
    end
    function Mover.finish(dt)
        local part, mover = proxy()
        local owner = Mover.Owner
        local now = Court.Now
        local live = owner ~= nil and now - Mover.SetAt < 0.12 and part ~= nil and mover ~= nil
        local mine = Court.Mine
        if live and (not mine or Court.HandsOff or userSteering(mine) or mine:GetAttribute("CanMove") ~= true) then
            live = false
        end
        if not live or not owner then
            Mover.halt(mover)
            return
        end
        local profile = SET.Profile[owner]
        local position = part.Position
        local dx, dz = Mover.Goal.X - position.X, Mover.Goal.Z - position.Z
        local away = math.sqrt(dx * dx + dz * dz)
        if Mover.Moving then
            if away <= profile.Stop then Mover.Moving = false end
        elseif away > profile.Resume then
            Mover.Moving = true
        end
        if not Mover.Moving then
            Mover.halt(mover)
            return
        end
        local velocity = part.AssemblyLinearVelocity
        local current = math.sqrt(velocity.X * velocity.X + velocity.Z * velocity.Z)
        local speed = math.min(math.max(Mover.Pace or current, current) + profile.Accel * math.min(dt, 0.05), Mover.Speed)
        Mover.Pace = speed
        local scale = math.min(speed, profile.Base + away * profile.Gain, K.MoveLimit) / math.max(away, 0.0001)
        local write = Vector3.new(dx * scale, 0, dz * scale)
        local change = Vector3.new(write.X - velocity.X, 0, write.Z - velocity.Z)
        local most = K.TurnRate * math.min(dt, 0.05)
        if change.Magnitude > most then write = Vector3.new(velocity.X, 0, velocity.Z) + change.Unit * most end
        if write.Magnitude > K.GuardLimit then write = write.Unit * K.GuardLimit end
        mover.Velocity = write
        Mover.Last = write
    end

    ----------------------------------------------------------------------
    -- Steering: pick the channel for a wanted spot. Legit presses keys and lets the
    -- game move us; Blatant writes velocity straight to the spot.
    ----------------------------------------------------------------------
    local function steerTo(owner, spot, speed, legit, dt, state)
        local root = Court.Root
        local mine = Court.Mine
        if not root or not mine then
            Mover.clear(owner)
            keyHold(owner, nil)
            return false
        end
        local offset = flat(spot - root.Position)
        local away = offset.Magnitude
        if away < 0.35 then
            Mover.clear(owner)
            keyHold(owner, nil)
            if state then state.Direction = nil end
            return false
        end
        local wanted = offset.Unit
        if state then
            wanted = humanSmooth(state.Direction, wanted, dt)
            if wanted.Magnitude > 0.01 then wanted = wanted.Unit else wanted = offset.Unit end
            state.Direction = wanted
        end
        if legit then
            Mover.clear(owner)
            if keyChannel() == 0 then return false end
            keyHold(owner, sectorFor(wanted))
            return true
        end
        keyHold(owner, nil)
        Mover.set(owner, Vector3.new(root.Position.X + wanted.X * away, root.Position.Y, root.Position.Z + wanted.Z * away), speed)
        return true
    end
    local function steerStop(owner)
        Mover.clear(owner)
        keyHold(owner, nil)
    end

    ----------------------------------------------------------------------
    -- Contest
    ----------------------------------------------------------------------
    local Contest = { Value = 0, Gap = math.huge, Open = true, Who = nil, Colour = SHADE.Open, Glow = 0,
        Track = setmetatable({}, { __mode = "k" }) }
    local function trackState(character, now)
        local entry = Contest.Track[character]
        local action = character:GetAttribute("Action")
        local hurt = stunned(character)
        if not entry then
            entry = { action, now, hurt, now }
            Contest.Track[character] = entry
            return entry
        end
        if entry[1] ~= action then entry[1], entry[2] = action, now end
        if entry[3] ~= hurt then entry[3], entry[4] = hurt, now end
        return entry
    end
    local function busyFor(character, now)
        local entry = trackState(character, now)
        local action = entry[1]
        local residual = (type(action) == "string" and SET.Airborne[action]) and 0 or 0.4
        local span = type(action) == "string" and SET.Commit[action] or nil
        local left = span and (span - (now - entry[2])) or 0
        if entry[3] then left = math.max(left, 0.65 - (now - entry[4])) end
        return left, residual
    end
    function Contest.measure(root, lead)
        local range = number("ContestRange", 6)
        local here = root.Position
        local mine = Court.Mine
        local rim = mine and goalRim(mine) or select(2, rimDistance(here))
        local toRim = nil
        if rim then
            local offset = flat(rim.Position - here)
            if offset.Magnitude > 0.5 then toRim = offset.Unit end
        end
        local myLook = flat(root.CFrame.LookVector)
        local ahead = toRim or (myLook.Magnitude > 0.1 and myLook.Unit or nil)
        local worst, gap, who = 0, math.huge, nil
        local now = Court.Now
        local need = Court.Ping + 0.6
        for index = 1, Court.Count do
            if Court.Foe[index] then
                local theirRoot = Court.Roots[index]
                local offset = flat(theirRoot.Position - here)
                local away = offset.Magnitude
                if away < gap then gap = away end
                local left, residual = busyFor(Court.Chars[index], now)
                local scale = left > need and residual or 1
                local behind = lead ~= nil and ahead ~= nil and offset:Dot(ahead) < -0.5
                if scale > 0 and not behind and away < range * 1.5 + 2 + (lead or 0) * 20 then
                    local out = away > 0.1 and offset / away or Vector3.zero
                    local motion = Court.Motion[index] or flat(theirRoot.AssemblyLinearVelocity)
                    local look = flat(theirRoot.CFrame.LookVector)
                    local toward = (look.Magnitude > 0.1 and away > 0.1) and -look.Unit:Dot(out) or 0
                    local closing = math.clamp(-motion:Dot(out), -6, lead and 20 or 12)
                    if lead then closing = math.max(closing, 11 * math.max(toward, 0)) end
                    local effective = math.max(away - closing * (lead or 0.15), 0)
                    local closeness = math.clamp((range * 1.5 - effective) / range, 0, 1)
                    local front = 0.6
                    if ahead and away > 0.1 then
                        front = math.clamp((out:Dot(ahead) - 0.15) / 0.55, 0, 1)
                    elseif away <= 0.1 then
                        front = 1
                    end
                    if lead and away < 3.5 then front = math.max(front, 0.85) end
                    local facing = (look.Magnitude > 0.1 and away > 0.1) and math.clamp(toward * 0.5 + 0.5, 0, 1) or 0.5
                    local share = closeness * front * (0.6 + 0.4 * facing) * scale
                    if share > worst then worst, who = share, Court.Chars[index] end
                end
            end
        end
        if not lead then Contest.Who = who end
        return worst, gap
    end
    function Contest.estimate(root, lead)
        local value, gap = Contest.measure(root, lead)
        if not lead then Contest.Value, Contest.Gap = value, gap end
        return value
    end
    function Contest.shade()
        if Contest.Open then return SHADE.Open end
        return Contest.Value < 0.65 and SHADE.Close or SHADE.Tight
    end
    function Contest.word()
        if Contest.Open then return "OPEN" end
        return Contest.Value < 0.65 and "CONTESTED" or "SMOTHERED"
    end

    ----------------------------------------------------------------------
    -- Visual surfaces
    ----------------------------------------------------------------------
    local Surface = { Screen = nil, Folder = nil, Items = {}, Marks = setmetatable({}, { __mode = "k" }),
        Own = nil, Highlight = nil }
    local FLAT_CF = CFrame.Angles(-math.pi / 2, 0, 0)
    local function guiHost()
        if type(gethui) == "function" then
            local ok, found = pcall(gethui)
            if ok and found then return found end
        end
        local ok, core = pcall(game.GetService, game, "CoreGui")
        if ok and core then return core end
        return LocalPlayer:FindFirstChildOfClass("PlayerGui")
    end
    local function visualRoot()
        if Surface.Screen and Surface.Screen.Parent then return Surface.Screen end
        local ok, made = pcall(function()
            local item = Instance.new("ScreenGui")
            item.Name = "HollowHubVisuals"
            item.ResetOnSpawn = false
            item.DisplayOrder = 20
            item.IgnoreGuiInset = true
            item.Parent = guiHost()
            return item
        end)
        Surface.Screen = ok and made or nil
        return Surface.Screen
    end
    local function floorRoot()
        if Surface.Folder and Surface.Folder.Parent then return Surface.Folder end
        table.clear(Surface.Items)
        local ok, made = pcall(function()
            local item = Instance.new("Folder")
            item.Name = "HollowHubFloor"
            item.Parent = guiHost() or workspace.Terrain
            return item
        end)
        Surface.Folder = ok and made or nil
        if not Surface.Folder then
            local got, fallback = pcall(function()
                local item = Instance.new("Folder")
                item.Name = "HollowHubFloor"
                item.Parent = workspace.Terrain
                return item
            end)
            Surface.Folder = got and fallback or nil
        end
        return Surface.Folder
    end
    local function floorPiece(key, class)
        local holder = floorRoot()
        if not holder then return nil end
        local item = Surface.Items[key]
        if item and item.Object.Parent == holder then
            item.Used = true
            return item
        end
        local ok, object = pcall(function()
            local made = Instance.new(class)
            made.Adornee = workspace.Terrain
            made.AlwaysOnTop = false
            made.ZIndex = 1
            made.Parent = holder
            return made
        end)
        if not ok or not object then return nil end
        item = { Object = object, Last = {}, Used = true }
        Surface.Items[key] = item
        return item
    end
    local function floorSet(item, property, value)
        if item.Last[property] ~= value then
            item.Last[property] = value
            item.Object[property] = value
        end
    end
    local function floorPlace(item, world)
        floorSet(item, "CFrame", workspace.Terrain.CFrame:Inverse() * world)
    end
    local function floorDisc(key, centre, radius, inner, tone, alpha)
        local item = floorPiece(key, "CylinderHandleAdornment")
        if not item then return end
        floorSet(item, "Height", 0.02)
        floorSet(item, "Radius", radius)
        floorSet(item, "InnerRadius", math.max(inner, 0))
        floorSet(item, "Angle", 360)
        floorSet(item, "Color3", tone)
        floorSet(item, "Transparency", 1 - alpha)
        floorPlace(item, CFrame.new(centre) * FLAT_CF)
    end
    local function floorArc(key, centre, front, inner, outer, tone, alpha)
        local item = floorPiece(key, "CylinderHandleAdornment")
        if not item then return end
        floorSet(item, "Height", 0.02)
        floorSet(item, "Radius", outer)
        floorSet(item, "InnerRadius", math.max(inner, 0))
        floorSet(item, "Angle", 180)
        floorSet(item, "Color3", tone)
        floorSet(item, "Transparency", 1 - alpha)
        local yaw = math.atan2(-front.Z, front.X) - math.pi / 2
        floorPlace(item, CFrame.new(centre) * CFrame.Angles(0, yaw, 0) * FLAT_CF)
    end
    local function floorBox(key, world, size, tone, alpha)
        local item = floorPiece(key, "BoxHandleAdornment")
        if not item then return end
        floorSet(item, "Size", size)
        floorSet(item, "Color3", tone)
        floorSet(item, "Transparency", 1 - alpha)
        floorPlace(item, world)
    end
    local function floorBegin()
        for _, item in pairs(Surface.Items) do item.Used = false end
    end
    local function floorEnd()
        for _, item in pairs(Surface.Items) do floorSet(item, "Visible", item.Used) end
    end
    local function floorClear()
        if Surface.Folder then pcall(function() Surface.Folder:Destroy() end) end
        Surface.Folder = nil
        table.clear(Surface.Items)
    end
    local function billboard(parent, name, width, height)
        local gui = Instance.new("BillboardGui")
        gui.Name = name
        gui.AlwaysOnTop = true
        gui.Size = UDim2.fromOffset(width, height)
        gui.StudsOffsetWorldSpace = Vector3.new(0, 3.4, 0)
        gui.MaxDistance = 400
        gui.Parent = parent
        local label = Instance.new("TextLabel")
        label.Name = "Caption"
        label.BackgroundTransparency = 1
        label.Size = UDim2.fromScale(1, 1)
        label.Font = Enum.Font.GothamMedium
        label.TextStrokeTransparency = 0.4
        label.Text = ""
        label.Parent = gui
        local track = Instance.new("Frame")
        track.Name = "Track"
        track.AnchorPoint = Vector2.new(0.5, 1)
        track.Position = UDim2.fromScale(0.5, 1)
        track.Size = UDim2.fromOffset(46, 3)
        track.BackgroundColor3 = Color3.fromRGB(30, 32, 38)
        track.BorderSizePixel = 0
        track.Visible = false
        track.Parent = gui
        local fill = Instance.new("Frame")
        fill.Name = "Fill"
        fill.Size = UDim2.fromScale(1, 1)
        fill.BorderSizePixel = 0
        fill.Parent = track
        return { Gui = gui, Label = label, Track = track, Fill = fill, Used = true }
    end
    local function markFor(character, root)
        local entry = Surface.Marks[character]
        if entry and entry.Gui.Parent and entry.Gui.Adornee == root then
            entry.Used = true
            return entry
        end
        if entry then pcall(function() entry.Gui:Destroy() end) end
        local host = visualRoot()
        if not host then return nil end
        local made = billboard(host, "Mark", 230, 36)
        made.Gui.Adornee = root
        Surface.Marks[character] = made
        return made
    end
    local function sweepMarks(all)
        for character, entry in pairs(Surface.Marks) do
            if all or not entry.Used then
                pcall(function() entry.Gui:Destroy() end)
                Surface.Marks[character] = nil
            else
                entry.Used = false
            end
        end
    end
    local function dropOwnMarks()
        if Surface.Highlight then pcall(function() Surface.Highlight:Destroy() end); Surface.Highlight = nil end
        if Surface.Own then pcall(function() Surface.Own.Gui:Destroy() end); Surface.Own = nil end
    end

    ----------------------------------------------------------------------
    -- feature state
    ----------------------------------------------------------------------
    local Shoot = { Last = -math.huge, Since = nil, Fired = false, Started = false, Left = false,
        GoneAt = nil, PressAt = nil, GroundAt = nil, StillAt = nil, Landed = false, Jitter = 0, Hot = false }
    local Dunk = { Last = -math.huge, Run = false, Holding = false, Owned = false,
        FiredAt = 0, SeenAt = nil, HoldGoal = nil }
    local Jelly = { Rolled = false, Action = nil, At = 0 }
    local Glide = { Action = nil, Direction = nil, Speed = 0, Wrote = nil, Seen = nil, Done = false,
        Since = nil, Last = nil, Entry = nil, Ran = nil, RanAt = nil, RanSpeed = 0, PinnedAt = nil }
    -- every defensive feature's state, in one table to stay under the local limit
    local D = {
        GuardHolding = false, GuardAt = -math.huge, Target = nil, SeenTarget = nil, PressAt = 0,
        Owned = nil, Drops = 0, BraceUntil = nil, AnkleAt = nil, GuardDir = nil, Creeping = false,
        StealLast = -math.huge, StealWait = 1, StealIn = nil, StealAt = 0, StealReact = 0.12,
        StillSince = 0, StillFor = nil, Anchor = nil,
        BlockLast = -math.huge, BlockState = {}, Stepping = false, StepFrames = 0, JumpAt = nil, Swatted = false,
        ReboundLast = -math.huge, ReboundSince = nil, ReboundReact = 0.1,
        MagnetChasing = false, MagnetBusy = -math.huge, MagnetLive = -math.huge,
        ChaseOn = false, ChaseTarget = nil,
        CloseOn = false,
        LaneOn = false, InterceptLast = -math.huge,
    }
    local Person = { Pressed = false, LastSprint = -math.huge, LastRelease = -math.huge, Releases = 0,
        Real = nil, RealAt = 0, Link = nil, Watched = nil, Wrote = nil, WroteAt = -math.huge,
        Native = {}, Boost = 0, Ratio = 1, PhysicsAt = nil, Sent = nil, StunAt = nil,
        Freed = nil, Restored = nil, Form = 1, WantSprint = 0 }
    local Best = { Controller = nil, Saved = {}, At = -math.huge }
    local Privacy = { Entries = setmetatable({}, { __mode = "k" }), At = -math.huge, Active = false, Signature = nil }

    local function holdingShot()
        if not context.IsHolding then return false end
        local ok, value = pcall(context.IsHolding)
        return ok and value == true
    end
    local function ignoreContest() return math.clamp(number("IgnoreContest", 0) / 100, 0, 1) end
    local function guardLegit() return read("GuardMode", "Legit") ~= "Blatant" end
    local function sitOut(name) return flag(name) and Court.WarmUp end
    -- The sprint budget: never dip below the floor the user set.
    local function maySprint(mine)
        if not flag("GuardSprint") then return false end
        local stamina = mine:GetAttribute("Stamina")
        if type(stamina) ~= "number" then return true end
        return stamina >= number("GuardStaminaFloor", 25)
    end

    ----------------------------------------------------------------------
    -- Contest readouts
    ----------------------------------------------------------------------
    local function stepContest(now, dt)
        local mine, root = Court.Mine, Court.Root
        if not mine or not root or not flag("ShotContest") then
            if root and flag("AutoShoot") then Contest.estimate(root) end
            Contest.Glow = 0
            dropOwnMarks()
            return
        end
        local value, gap = Contest.measure(root)
        Contest.Value, Contest.Gap = value, gap
        if Contest.Open then Contest.Open = value < K.OpenBelow + 0.05 else Contest.Open = value < K.OpenBelow - 0.05 end
        self.Contest, self.ContestGap, self.ContestOpen = value * 100, gap, Contest.Open
        self.ContestWho = Contest.Who and Contest.Who.Name or nil
        local showing = read("ContestBallOnly", true) ~= true or Court.HasBall
        local step = math.min(dt, 0.1)
        Contest.Colour = Contest.Colour:Lerp(Contest.shade(), 1 - math.exp(-10 * step))

        if showing and flag("ContestColors") then
            Contest.Glow = math.min(Contest.Glow + 6 * step, 1)
            local light = Surface.Highlight
            if not light or not light.Parent or light.Adornee ~= mine then
                if light then pcall(function() light:Destroy() end) end
                local ok, made = pcall(function()
                    local item = Instance.new("Highlight")
                    item.Name = "HollowContest"
                    item.DepthMode = Enum.HighlightDepthMode.Occluded
                    item.Adornee = mine
                    item.Parent = visualRoot() or mine
                    return item
                end)
                light = ok and made or nil
                Surface.Highlight = light
            end
            if light then
                local power = math.clamp(number("GlowStrength", 60) / 100, 0.05, 1) * Contest.Glow
                light.FillColor = Contest.Colour
                light.OutlineColor = Contest.Colour
                light.FillTransparency = 1 - 0.16 * power
                light.OutlineTransparency = 1 - 0.7 * power
            end
        else
            Contest.Glow = math.max(Contest.Glow - 6 * step, 0)
            if Contest.Glow <= 0.01 and Surface.Highlight then
                pcall(function() Surface.Highlight:Destroy() end)
                Surface.Highlight = nil
            end
        end

        if showing and flag("ContestLabel") then
            local entry = Surface.Own
            if not entry or not entry.Gui.Parent or entry.Gui.Adornee ~= root then
                if entry then pcall(function() entry.Gui:Destroy() end) end
                local host = visualRoot()
                entry = host and billboard(host, "ContestLabel", 250, 38) or nil
                if entry then entry.Gui.Adornee = root end
                Surface.Own = entry
            end
            if entry then
                local size = math.clamp(number("ContestTextSize", 13), 8, 30)
                local opacity = math.clamp(number("ContestOpacity", 85) / 100, 0.1, 1)
                local custom = colour("ContestLabelColor", Color3.new(1, 1, 1))
                local tone = read("ContestColorMode", "Contest Colors") == "Custom" and custom or Contest.Colour
                entry.Gui.StudsOffsetWorldSpace = Vector3.new(0, number("ContestHeight", 4.2), 0)
                entry.Gui.MaxDistance = number("ContestViewRange", 120)
                entry.Label.TextSize = size
                entry.Label.TextColor3 = tone
                entry.Label.TextTransparency = 1 - opacity
                local percent = string.format("%d%%", math.floor(value * 100 + 0.5))
                if read("ContestStyle", "Percent") == "Bar" then
                    entry.Label.Text = percent
                    entry.Track.Visible = true
                    entry.Fill.BackgroundColor3 = tone
                    entry.Fill.Size = UDim2.fromScale(math.clamp(value, 0, 1), 1)
                else
                    entry.Track.Visible = false
                    local text = Contest.word() .. "  " .. percent
                    if flag("ContestWho") and Contest.Who and not Contest.Open then
                        text = text .. "  by " .. Contest.Who.Name
                    end
                    if entry.Label.Text ~= text then entry.Label.Text = text end
                end
            end
        elseif Surface.Own then
            pcall(function() Surface.Own.Gui:Destroy() end)
            Surface.Own = nil
        end
    end

    ----------------------------------------------------------------------
    -- Auto Dunk
    -- [place] Keyboard "Jump" fires Shoot{Shoot=true,Input="E",UseSpace=true} then Jump,
    -- and key-up fires Shoot{Shoot=false}. AutoGreen hooks that press and releases on the
    -- dunk animation's Release keyframe, so when AutoGreen is on it owns the release;
    -- releasing here as well is what let go a quarter of the way up.
    ----------------------------------------------------------------------
    local function dunkRelease()
        self.Closing = true
        send("Shoot", MSG.ReleaseSpace)
        self.Closing = false
    end
    local function dunkFinish(now, on)
        if Dunk.Owned then
            -- AutoGreen holds and releases this one; only step in if it never let go.
            if not holdingShot() or now - Dunk.FiredAt > K.DunkHoldMax then
                if now - Dunk.FiredAt > K.DunkHoldMax then dunkRelease() end
                Dunk.Holding, Dunk.Owned, Dunk.HoldGoal, Dunk.SeenAt = false, false, nil, nil
            end
            return
        end
        local lost = not Court.HasBall and Court.Action ~= "Dunking" and now - Dunk.FiredAt >= 0.2
        if not Dunk.SeenAt and (Court.Action == "Dunking" or now - Dunk.FiredAt >= 1.2 or not on or lost) then
            Dunk.SeenAt = now
        end
        local seen = Dunk.SeenAt
        if seen and now - seen >= 0.15 then
            dunkRelease()
            Dunk.Holding, Dunk.HoldGoal, Dunk.SeenAt = false, nil, nil
        end
    end
    local function dunkClaims(distance)
        if Dunk.Holding or Dunk.Run then return true end
        local root = Court.Root
        if not root or distance > number("DunkRange", 30) then return false end
        if flag("DunkMove") then
            if flag("DunkOpenOnly") and nearestFoe(root.Position) <= number("DunkOpenRange", 6) * (1 - ignoreContest()) then
                return false
            end
            return true
        end
        local rim = facingRim(root, K.DunkFacing, number("DunkRange", 30))
        if not rim then return false end
        local mode = read("DunkType", "Both")
        local part = proxy()
        local velocity = part and flat(part.AssemblyLinearVelocity) or Vector3.zero
        local pace = velocity.Magnitude
        local toRim = flat(rim.Position - root.Position)
        if mode ~= "Standing Only" and toRim.Magnitude > 0.1 and velocity:Dot(toRim.Unit) >= 8 then return true end
        if mode ~= "Driving Only" and distance >= K.WindowMin and distance <= K.WindowMax and pace < 2 then return true end
        return mode ~= "Standing Only" and distance >= K.DriveMin and distance <= K.DriveStart and pace >= K.DrivePace - 3
    end
    local function dunkPlan(now, move)
        local mine, root = Court.Mine, Court.Root
        if not mine or not root or not Court.HasBall then Dunk.Run = false; return nil end
        local action = Court.Action or ""
        if (action ~= "" and action ~= "Dribbling" and action ~= "Pushing") or stunned(mine)
            or Court.Forced or Court.HandsOff then
            return nil
        end
        local auto = move and not userSteering(mine)
        local range = number("DunkRange", 30)
        local rim, distance = facingRim(root, K.DunkFacing, range)
        if not rim and auto then
            local near, closest = rimDistance(root.Position)
            if near and closest and near <= range then rim, distance = closest, near end
        end
        if not rim then Dunk.Run = false; return nil end
        if flag("DunkOpenOnly") and nearestFoe(root.Position) <= number("DunkOpenRange", 6) * (1 - ignoreContest()) then
            return nil
        end
        local here = root.Position
        local rimAt = Vector3.new(rim.Position.X, here.Y, rim.Position.Z)
        local out = flat(here - rimAt)
        local side = distance > 0.1 and out / distance or -flat(root.CFrame.LookVector)
        local front = rimFront(rim)
        local cone = front and side:Dot(front) or 1
        local aim = side
        if front and cone < K.DunkAim then
            local across = side - front * cone
            local bent = front
            if across.Magnitude > 0.05 then
                bent = front * K.DunkAim + across.Unit * math.sqrt(1 - K.DunkAim * K.DunkAim)
            end
            if bent.Magnitude > 0.01 then aim = bent.Unit end
        end
        local inFront = cone >= K.DunkCone
        local part = proxy()
        local planar = part and flat(part.AssemblyLinearVelocity) or Vector3.zero
        local pace = planar.Magnitude
        local mode = read("DunkType", "Both")
        local driving = mode == "Driving Only"
            or (mode == "Both" and (distance >= K.DriveSwitch or Dunk.Run == true or pace >= K.DrivePace - 3))
        local goal = nil
        if not driving then
            Dunk.Run = false
            if distance < K.WindowMin or distance > K.WindowMax or not inFront then
                return auto and (rimAt + aim * K.StandAt) or nil
            end
            if pace >= 2 then return nil end
            Person.WantSprint = now + 0.4
        else
            if auto or Dunk.Run or pace >= 2 then Person.WantSprint = now + 0.4 end
            if not Dunk.Run and auto then
                if distance < K.DriveStart or not inFront then return rimAt + aim * (K.DriveStart + 4) end
                Dunk.Run = true
            end
            goal = auto and (rimAt + aim * 2.5) or nil
            local toward = distance > 0.1 and -planar:Dot(side) or 0
            if distance > K.DriveMax or distance < K.DriveMin or pace < K.DrivePace
                or toward < K.DrivePace * 0.8 or not inFront then
                if distance < K.DriveMin or (Dunk.Run and not inFront) then Dunk.Run = false end
                return goal
            end
        end
        -- [place] Movement.UpdateSpeed only grants the drive speed while Sprinting is set.
        if mine:GetAttribute("Sprinting") ~= true or action == "Dribbling" or mine:GetAttribute("CanMove") == false then
            return goal
        end
        Dunk.Last, Dunk.Holding, Dunk.FiredAt = now, true, now
        Dunk.SeenAt, Dunk.HoldGoal, Dunk.Run = nil, goal, false
        send("Shoot", MSG.PressSpace)
        send("Jump")
        -- AutoGreen saw that press through the hooked Fire and will time the release off
        -- the dunk animation; let it.
        Dunk.Owned = flag("AutoGreen") and holdingShot()
        return goal
    end
    local function stepDunk(now)
        local on = flag("AutoDunk")
        if Dunk.Holding then dunkFinish(now, on) end
        if not on then
            Dunk.Run = false
            steerStop("Dunk")
            return
        end
        local move = flag("DunkMove") and not Court.Stopped
        local goal = Dunk.Holding and Dunk.HoldGoal or nil
        if Dunk.Holding and (Court.Action == "Dunking" or Court.Action == "Shooting") then goal = nil end
        if now - Dunk.Last >= K.DunkCooldown and not Dunk.Holding then goal = dunkPlan(now, move) end
        if move and goal then
            Mover.set("Dunk", goal, K.RunSpeed)
        else
            steerStop("Dunk")
        end
    end

    ----------------------------------------------------------------------
    -- Auto Shoot
    ----------------------------------------------------------------------
    local function shootClear()
        Shoot.Fired, Shoot.Started, Shoot.Left = false, false, false
        Shoot.GoneAt, Shoot.PressAt = nil, nil
    end
    local function shootReset()
        Shoot.Since, Shoot.GroundAt, Shoot.StillAt = nil, nil, nil
        Shoot.Landed, Shoot.Hot = false, false
    end
    local function shootTarget(root, range)
        local near, closest = rimDistance(root.Position)
        if not near or not closest then return nil, math.huge end
        local rim, distance = facingRim(root, 0.2, range)
        if rim == closest then return rim, distance end
        if near <= K.LayupRange then return closest, near end
        return nil, math.huge
    end
    local function grounded(mine, root)
        local humanoid = humanoidOf(mine)
        if humanoid and humanoid.FloorMaterial == Enum.Material.Air and math.abs(root.AssemblyLinearVelocity.Y) > 2 then
            return false
        end
        return true
    end
    local function latchShot(now, mine, real)
        if not Shoot.Fired then return end
        local action = Court.Action
        if mine and (SET.Shots[action] or holdingShot()) then
            Shoot.Started, Shoot.GoneAt = true, nil
            if not real then Shoot.Left = true end
            return
        end
        if real then
            Shoot.GoneAt = nil
            if Shoot.Left then
                Shoot.Last = math.min(Shoot.Last, now - K.ShootCooldown)
                shootClear()
                return
            end
            local press = Shoot.PressAt
            if press and not Shoot.Started and now - press >= math.max(0.4, Court.Ping * 2.5 + 0.15) then
                Shoot.Last = now - K.ShootCooldown + 0.5
                shootClear()
                return
            end
            if now - Shoot.Last >= K.ShootCooldown then shootClear() end
            return
        end
        if Shoot.Started then Shoot.Left = true end
        Shoot.GoneAt = Shoot.GoneAt or now
        if now - Shoot.GoneAt >= 0.3 then
            if Shoot.Started then Shoot.Last = math.min(Shoot.Last, now - K.ShootCooldown) end
            shootClear()
        end
    end
    local function stepShoot(now)
        if Shoot.PressAt and now - Shoot.PressAt > 3.5 then
            self.Closing = true
            send("Shoot", MSG.ReleaseShot)
            self.Closing = false
            Shoot.Last = now
            shootClear()
        end
        if not flag("AutoShoot") then
            shootReset()
            if not Shoot.PressAt then shootClear() end
            return
        end
        local mine, root = Court.Mine, Court.Root
        local real = mine ~= nil and Court.HasBall
        latchShot(now, mine, real)
        if not mine or not root or not real or Shoot.Fired then
            shootReset()
            return
        end
        local limit = number("MaxContest", 35) / 100
        local ignore = ignoreContest()
        local was = Shoot.Hot
        Shoot.Hot = false
        if limit < 1 then
            Shoot.Hot = Contest.estimate(root, 0.62 + Court.Ping) * (1 - ignore) > limit
        end
        if not Shoot.Since then
            Shoot.Since = now
            Shoot.Jitter = random:NextNumber(-0.15, 0.15)
        end
        if not grounded(mine, root) then
            Shoot.GroundAt, Shoot.Landed = nil, true
            return
        end
        Shoot.GroundAt = Shoot.GroundAt or now
        local pause = math.max(0, number("ShootDelay", 300))
        local hold = pause * (1 + Shoot.Jitter) / 1000
        local settle = Shoot.Landed and math.min(0.2, pause / 1000) or 0
        if now - Shoot.Last < K.ShootCooldown or now - Shoot.Since < hold or now - Shoot.GroundAt < settle then
            return
        end
        local action = Court.Action or ""
        if type(action) ~= "string" or not SET.Ready[action] then return end
        if walking(mine) or now - Court.WalkAt < K.Grace then return end
        if flag("PlantedShot") then
            local part = proxy()
            local velocity = part and part.AssemblyLinearVelocity or root.AssemblyLinearVelocity
            if flat(velocity).Magnitude > 2 or userSteering(mine) then Shoot.StillAt = nil; return end
            Shoot.StillAt = Shoot.StillAt or now
            if now - Shoot.StillAt < math.min(0.15, pause / 1000) then return end
        end
        local range = number("ShootRange", 24)
        local rim, distance = shootTarget(root, range)
        if not rim then return end
        if flag("AutoDunk") and dunkClaims(distance) then return end
        if distance < number("MinShot", 0) or distance > math.min(range, number("MaxShot", 120)) then return end
        if distance <= K.LayupRange then
            local front = rimFront(rim)
            if front then
                local offset = flat(root.Position - rim.Position)
                local ahead = offset:Dot(front)
                local aside = (offset - front * ahead).Magnitude
                if ahead < K.FrontCone * math.sqrt(ahead * ahead + aside * aside) then return end
            end
        end
        if flag("OpenOnly") and nearestFoe(root.Position) <= number("OpenRange", 6) * (1 - ignore) then return end
        if limit < 1 and (Shoot.Hot or was) then return end
        if send("Shoot", MSG.PressShot) then
            Shoot.Last, Shoot.Fired, Shoot.PressAt = now, true, now
            Shoot.Started, Shoot.Left, Shoot.GoneAt = false, false, nil
        else
            Shoot.Last = now - K.ShootCooldown + 0.25
        end
    end

    ----------------------------------------------------------------------
    -- Auto Jelly
    -- [place] Keyboard "Clutch" fires InputService.Clutch with no argument. [live] CanClutch
    -- is a real attribute, used here as a veto rather than a requirement. The clutch has to
    -- go in early in the gather, so the window is the first part of the action and the old
    -- "a defender is already mid-Blocking" test is now optional.
    ----------------------------------------------------------------------
    local function stepJelly(now)
        local mine, root = Court.Mine, Court.Root
        if not mine or not root or not flag("AutoJelly") then return end
        local action = Court.Action
        if action ~= Jelly.Action then
            Jelly.Action, Jelly.Rolled, Jelly.At = action, false, now
        end
        if Jelly.Rolled then return end
        if action ~= "Shooting" and action ~= "Gathering" and action ~= "Layup" and action ~= "ContactLayup" then
            return
        end
        if mine:GetAttribute("CanClutch") == false then return end
        local window = number("JellyWindow", 400) / 1000
        if now - Jelly.At > window then
            Jelly.Rolled = true
            return
        end
        local range = number("JellyRange", 13)
        local distance = rimDistance(root.Position)
        if not distance or distance > range then return end
        if flag("JellyContested") then
            local reach = number("JellyDefender", 8)
            local close = false
            for index = 1, Court.Count do
                if Court.Foe[index] and (Court.Roots[index].Position - root.Position).Magnitude <= reach then
                    close = true
                    break
                end
            end
            if not close then return end
        end
        Jelly.Rolled = true
        local chance = number("JellyChance", 100)
        if chance < 100 and random:NextNumber(0, 100) >= chance then return end
        if not ready("Jelly", now, 0.8) then return end
        if flag("JellyDouble") then
            send("Clutch", true)
        else
            send("Clutch")
        end
    end

    ----------------------------------------------------------------------
    -- Auto Guard
    ----------------------------------------------------------------------
    local function setGuard(on, again, urgent)
        if D.GuardHolding == on and not again then return false end
        local now = Court.Now
        if not urgent and now - D.GuardAt < 0.3 then return false end
        if not send("HoldG", on and MSG.HoldOn or MSG.HoldOff) then return false end
        D.GuardAt, D.GuardHolding = now, on
        if on then D.Owned, D.Drops = Court.Mine, 0 end
        return true
    end
    local function dropStance(mine, now, force)
        if mine:GetAttribute("HoldingG") ~= true then
            D.Drops = 0
            if now - D.GuardAt > 1.5 then D.Owned = nil end
            return
        end
        local owned = D.Owned == mine
        if not owned and not force then return end
        if D.Drops >= (owned and 6 or 1) or now - D.GuardAt < 0.5 then return end
        if setGuard(false, true, true) then D.Drops += 1 end
    end
    local function guardPick(here, range)
        local who = read("GuardWho", "Auto")
        local wantBall = who == "Ball Handler" or (who == "Auto" and Court.FoeHeld)
        if flag("BallHandlerOnly") then wantBall = true end
        local best, bestDistance = nil, range
        for index = 1, Court.Count do
            local character = Court.Chars[index]
            local enemy = Court.Foe[index]
            if (enemy or not flag("GuardTeamCheck")) and (not wantBall or Court.Carry[index]) then
                if humanSees(Court.Roots[index]) then
                    local away = (Court.Roots[index].Position - here).Magnitude
                    if character == D.Target then away -= 2 end
                    if away <= bestDistance then best, bestDistance = character, away end
                end
            end
        end
        return best
    end
    local function stepGuard(now, dt)
        local mine, root = Court.Mine, Court.Root
        local on = flag("AutoGuard") and not sitOut("GuardWarmUp")
        if not mine or not root or not on then
            if mine then
                setGuard(false, false, true)
                dropStance(mine, now, false)
            else
                D.GuardHolding = false
            end
            D.Target, D.SeenTarget, D.GuardDir = nil, nil, nil
            steerStop("Guard")
            return
        end
        if Court.Stopped or Court.Dead or Court.HandsOff then
            D.GuardHolding = mine:GetAttribute("HoldingG") == true
            setGuard(false, false, true)
            dropStance(mine, now, Court.Stopped or Court.Dead)
            D.Target, D.SeenTarget, D.GuardDir = nil, nil, nil
            steerStop("Guard")
            return
        end
        local range = number("GuardRange", 16)
        local here = root.Position
        local target = guardPick(here, range * 1.15)
        D.Target = target
        local theirRoot = target and rootOf(target) or nil
        local distance = theirRoot and (theirRoot.Position - here).Magnitude or math.huge

        -- stance
        if mine:GetAttribute("HoldingG") == false and D.GuardHolding and now - D.GuardAt > 0.35 then
            D.GuardHolding = false
        end
        local action = Court.Action
        local inStance = type(action) == "string" and SET.GuardActions[action] == true
        local canPress = free(mine) and inStance
        local holding = target ~= nil and distance <= range
            and humanSeen("guard", target, now) and not humanMiss("guard", now)
        if holding and D.SeenTarget ~= target then
            D.SeenTarget = target
            D.PressAt = now + number("StanceDelay", 0) / 1000 + random:NextNumber(0.05, 0.18)
        end
        if not holding then
            D.SeenTarget = nil
            if flag("AutoHoldG") then setGuard(false, false, target == nil) end
        elseif flag("AutoHoldG") and canPress and now >= D.PressAt then
            if not D.GuardHolding or now - D.GuardAt > 5 then setGuard(true, true) end
        end

        if not target or not theirRoot or Court.HandsOff or userSteering(mine)
            or mine:GetAttribute("CanMove") ~= true or distance > range * 1.15 then
            steerStop("Guard")
            return
        end
        local theirAction = target:GetAttribute("Action")
        if theirAction == "Passing" or humanCrossed(target, now) then
            steerStop("Guard")
            return
        end
        -- Anti Ankle Break: brace when he starts a move, sprint back after a blow-by.
        if flag("AntiAnkle") then
            if action == "BlowbyPush" or action == "Bumping" then D.AnkleAt = now end
            if distance < 8 and type(theirAction) == "string" and SET.Moves[theirAction] then
                D.BraceUntil = now + 0.6
            end
            if D.AnkleAt and now - D.AnkleAt < 1.5 and maySprint(mine) then
                Person.WantSprint = now + 0.6
            end
        end
        local motion = flat(motionOf(target))
        local speed = motion.Magnitude
        if flag("IgnoreSlowMoves") and speed < number("SlowMoveSpeed", 8) then
            motion = Vector3.zero
            speed = 0
        end
        -- Read His Moves widens the cushion the instant he starts a dribble move.
        if flag("ReadHisMoves") and type(theirAction) == "string" and SET.Moves[theirAction] then
            D.BraceUntil = math.max(D.BraceUntil or 0, now + 0.35)
        end
        local lead = motion * (number("Prediction", 150) / 1000)
        if lead.Magnitude > 6 then lead = lead.Unit * 6 end
        local predicted = theirRoot.Position + lead
        local theirRim = goalRim(target) or select(2, rimDistance(predicted))
        local axis = theirRim and flat(theirRim.Position - predicted) or flat(here - predicted)
        axis = axis.Magnitude > 0.1 and axis.Unit or flat(root.CFrame.LookVector)
        if axis.Magnitude < 0.1 then axis = Vector3.new(0, 0, 1) end
        axis = axis.Unit
        -- Cut Him Off aims where he is going rather than where he is.
        if flag("CutHimOff") and speed > 4 then
            local lane = motion.Unit
            axis = (axis * 0.55 + lane * 0.45)
            axis = axis.Magnitude > 0.1 and axis.Unit or flat(root.CFrame.LookVector).Unit
        end
        local gap = number("GuardDistance", 4)
        if speed > 6 then gap += number("DriveCushion", 2) end
        if flag("PingCushion") then gap += math.clamp(Court.Ping * speed, 0, 3) end
        if D.BraceUntil and now < D.BraceUntil then gap += 1.2 end
        local spot = Vector3.new(predicted.X, here.Y, predicted.Z) + axis * gap
        -- Wait At The Line holds position rather than chasing him out past the arc.
        local wait = math.clamp(number("WaitAtLine", 100) / 100, 0, 1)
        if wait < 1 and theirRim then
            local theirReach = flat(theirRoot.Position - theirRim.Position).Magnitude
            if theirReach > 28 then
                local anchor = theirRim.Position + flat(spot - theirRim.Position).Unit * 28
                spot = Vector3.new(anchor.X, here.Y, anchor.Z):Lerp(spot, wait)
            end
        end
        -- Hold Ground keeps us in a small box instead of running him down.
        if flag("HoldGround") then
            local drift = flat(spot - here)
            local most = number("CreepDistance", 25) * 0.12
            if drift.Magnitude > most then spot = here + drift.Unit * most end
        end
        local legit = guardLegit()
        local walk = tonumber(mine:GetAttribute("WalkSpeed")) or 14
        local strength = math.clamp(number("GuardStrength", 4), 1, 10)
        local speedCap = math.clamp(walk, 8, 17) + (maySprint(mine) and K.SprintBonus or 0) + strength * 0.4
        -- Snap Distance is a blatant-only convenience: inside it, take the spot exactly.
        if not legit and flat(spot - here).Magnitude <= number("SnapDistance", 2.5) then
            Mover.set("Guard", spot, speedCap)
            keyHold("Guard", nil)
            return
        end
        if maySprint(mine) and distance > number("CreepDistance", 25) * 0.4 then
            Person.WantSprint = now + 0.3
        end
        steerTo("Guard", spot, speedCap, legit, dt, D)
    end

    ----------------------------------------------------------------------
    -- Auto Steal
    ----------------------------------------------------------------------
    local function stealBlocked(root, handlerRoot, handler)
        local toHandler = flat(handlerRoot.Position - root.Position)
        local length = toHandler.Magnitude
        if length < 0.5 then return "too close to read" end
        local direction = toHandler / length
        if read("OnlyWhenExposed", true) == true then
            -- Exposed means the ball is not shielded: he is not turned away from us, we are
            -- facing him, and he is not already into a shot where the reach becomes a foul.
            local look = flat(handlerRoot.CFrame.LookVector)
            if look.Magnitude > 0.1 and look.Unit:Dot(direction) > 0.6 then return "he is shielding it" end
            if flat(root.CFrame.LookVector):Dot(direction) < 0.35 then return "not facing him" end
            local action = handler:GetAttribute("Action")
            if action == "Shooting" or action == "Gathering" or action == "Layup" or action == "Dunking" then
                return "he is " .. tostring(action)
            end
        end
        return nil
    end
    local function stepSteal(now)
        local mine, root = Court.Mine, Court.Root
        if not mine or not root or not flag("AutoSteal") or Court.HandsOff or Court.Stopped or Court.Dead then
            D.StealIn = nil
            return
        end
        local range = number("StealRange", 4)
        local handler, handlerRoot, distance = nil, nil, math.huge
        for index = 1, Court.Count do
            if Court.Foe[index] and Court.Carry[index] and humanSees(Court.Roots[index]) then
                local away = (Court.Roots[index].Position - root.Position).Magnitude
                if away < distance then handler, handlerRoot, distance = Court.Chars[index], Court.Roots[index], away end
            end
        end
        if not handler or not handlerRoot or distance > range then D.StealIn = nil; return end
        if D.StealIn ~= handler then
            D.StealIn, D.StealAt = handler, now
            D.StealReact = number("ReactionTime", 0) / 1000 + 0.12 + random:NextNumber() * 0.13
        end
        if now - D.StealAt < D.StealReact then return end
        if humanMiss("steal", now) then return end
        if not holds(handler) or ballNear(handlerRoot.Position, K.BallReach) == false then
            D.StillSince = now
            return
        end
        local action = Court.Action
        if action ~= "" and action ~= nil then return end
        if not free(mine) then return end
        if now - D.StealLast < D.StealWait then return end
        if stealBlocked(root, handlerRoot, handler) then return end
        D.StealLast = now
        D.StealWait = math.max(number("StealCooldown", 1.5), 0.3) + random:NextNumber(0, 0.25)
        send("Steal")
    end

    ----------------------------------------------------------------------
    -- Auto Block, Block Tuning, Chase Down Block, Close Out
    -- [place] a jump is Shoot{Shoot=true,Input="E",UseSpace=true} plus Jump, released once
    -- the hands are up. A bare Jump fire never leaves the ground.
    ----------------------------------------------------------------------
    local function jumpNow()
        send("Shoot", MSG.PressSpace)
        send("Jump")
        task.delay(0.5, function()
            if self.Stopped then return end
            self.Closing = true
            send("Shoot", MSG.ReleaseSpace)
            self.Closing = false
        end)
    end
    local function blockStop()
        D.StepFrames = 0
        if D.Stepping then
            D.Stepping = false
            steerStop("Block")
        end
    end
    local function blockWants(kind)
        local choice = read("BlockShots", "All Shots")
        if choice == "Jumpshots Only" then return SET.Jumpshots[kind] == true end
        if choice == "Layups And Dunks" then return SET.Finishes[kind] == true end
        return SET.Jumpshots[kind] == true or SET.Finishes[kind] == true
    end
    local function stepBlock(now, dt)
        local mine, root = Court.Mine, Court.Root
        local on = flag("AutoBlock") and not sitOut("BlockWarmUp")
        if not mine or not root or not on then
            table.clear(D.BlockState)
            blockStop()
            return
        end
        local action = Court.Action
        local canJump = not Court.HasBall and (action == "" or action == nil) and free(mine)
            and not Court.Forced and not Court.HandsOff and not Court.Dead and not Court.Stopped
            and now - D.BlockLast >= math.max(number("BlockCooldown", 0.8), 0.2)
        local extra = number("BlockDelay", 170) / 1000
        local rimExtra = number("RimDelay", 60) / 1000
        local readFakes = read("ReadFakes", true) == true
        local range = number("BlockRange", 15)
        local best, bestLeft = nil, math.huge
        for index = 1, Court.Count do
            local enemy = Court.Foe[index]
            if enemy or not flag("BlockTeamCheck") then
                local character, theirs = Court.Chars[index], Court.Roots[index]
                local entry = D.BlockState[character]
                if not entry then entry = {}; D.BlockState[character] = entry end
                local kind = character:GetAttribute("Action")
                local shot = type(kind) == "string" and (SET.Jumpshots[kind] or SET.Finishes[kind])
                if not shot then
                    entry.Start, entry.Kind = nil, nil
                    local height = theirs.Position.Y
                    if entry.Floor == nil or height - entry.Floor < 0.8 then entry.Floor = height
                    else entry.Floor += (height - entry.Floor) * 0.02 end
                elseif blockWants(kind) and humanSees(theirs) then
                    if entry.Start == nil or entry.Kind ~= kind then
                        entry.Start, entry.Kind, entry.Done = now, kind, false
                        entry.Release = SET.Finishes[kind] and 0.86 or 0.65
                    end
                    local distance = (theirs.Position - root.Position).Magnitude
                    if canJump and not entry.Done and distance <= range then
                        local elapsed = now - entry.Start
                        local remaining = entry.Release - elapsed
                        local live = true
                        if readFakes and not SET.Finishes[kind] then
                            local floor = entry.Floor
                            live = elapsed >= 0.3 and floor ~= nil and theirs.Position.Y - floor > 0.8
                        end
                        local near = select(1, rimDistance(theirs.Position)) or math.huge
                        local lead = 0.65 + Court.Ping - extra - (near <= K.LayupRange and rimExtra or 0)
                        local timed = remaining <= lead and remaining >= math.min(0.15, lead)
                        if remaining < bestLeft then
                            bestLeft = remaining
                            best = { Entry = entry, Theirs = theirs, Kind = kind, Go = live and timed, Live = live,
                                Remaining = remaining, Finish = SET.Finishes[kind] == true,
                                Rim = goalRim(character) or select(2, rimDistance(theirs.Position)) }
                        end
                    end
                end
            end
        end
        if not best then blockStop(); return end
        if humanMiss("block", now) then blockStop(); return end
        local gap = flat(best.Theirs.Position - root.Position).Magnitude
        if best.Go and gap <= 4 then
            local wait = number("JumpDelay", 50) / 1000
            if not D.JumpAt then D.JumpAt = now + wait end
            if now < D.JumpAt then return end
            D.JumpAt = nil
            D.BlockLast = now
            best.Entry.Done = true
            D.Swatted = false
            blockStop()
            jumpNow()
            return
        end
        D.JumpAt = nil
        local stepOn = read("BlockStep", true) == true
        if not stepOn or best.Finish or not best.Live or gap <= 3.25 or userSteering(mine) or Court.HandsOff then
            blockStop()
            return
        end
        local there = best.Theirs.Position
        local front = best.Rim and flat(best.Rim.Position - there) or flat(root.Position - there)
        front = front.Magnitude > 0.1 and front.Unit or Vector3.zero
        if front.Magnitude < 0.1 or flat(root.Position - there):Dot(front) < 0 then
            blockStop()
            return
        end
        local lunge = number("LungeSpeed", 30)
        local frames = math.max(number("LungeLength", 10), 1)
        if D.StepFrames >= frames then blockStop(); return end
        local target = Vector3.new(there.X, root.Position.Y, there.Z) + front * 2.5
        local need = flat(target - root.Position).Magnitude - 1.5
        local window = math.max(best.Remaining - 0.65, 0) + 0.08
        if need > 6 or window <= 0 then blockStop(); return end
        D.StepFrames += 1
        D.Stepping = true
        -- The lunge is the one place a step must beat the shot, so it uses the direct
        -- channel even in Legit mode; Lunge Speed is the whole point of the control.
        Mover.set("Block", target, math.min(lunge, K.MoveLimit))
        local _ = dt
    end
    -- Swat Away: while airborne off a block, reach at a ball in range.
    local function stepSwat(now)
        if not flag("SwatAway") or not flag("AutoBlock") then return end
        local mine, root = Court.Mine, Court.Root
        if not mine or not root then return end
        local action = Court.Action
        if action ~= "Blocking" and action ~= "Jumping" and mine:GetAttribute("InAir") ~= true then
            D.Swatted = false
            return
        end
        if D.Swatted then return end
        local found = ball()
        if not found or (found.Position - root.Position).Magnitude > 7 then return end
        D.Swatted = true
        if ready("Swat", now, 0.6) then send("Steal") end
    end
    local function stepChase(now, dt)
        local mine, root = Court.Mine, Court.Root
        if not mine or not root or not flag("ChaseBlock") or Court.HasBall
            or Court.HandsOff or Court.Stopped or Court.Dead then
            D.ChaseOn = false
            steerStop("Chase")
            return
        end
        local action = Court.Action
        if (action ~= "" and action ~= nil) or not free(mine) then
            D.ChaseOn = false
            steerStop("Chase")
            return
        end
        local range = number("ChaseRange", 30)
        local target, theirRoot, best = nil, nil, math.huge
        for index = 1, Court.Count do
            if Court.Foe[index] and Court.Carry[index] and humanSees(Court.Roots[index]) then
                local theirs = Court.Roots[index]
                local rim = goalRim(Court.Chars[index])
                if rim then
                    local theirReach = flat(theirs.Position - rim.Position).Magnitude
                    local myReach = flat(root.Position - rim.Position).Magnitude
                    local away = (theirs.Position - root.Position).Magnitude
                    -- Only a true chase down: he is closer to the rim than we are, and moving at it.
                    if away <= range and theirReach < myReach and theirReach < 30 and away < best then
                        local motion = flat(Court.Motion[index] or theirs.AssemblyLinearVelocity)
                        local toRim = flat(rim.Position - theirs.Position)
                        if toRim.Magnitude > 0.5 and motion:Dot(toRim.Unit) > 6 then
                            target, theirRoot, best = Court.Chars[index], theirs, away
                        end
                    end
                end
            end
        end
        if not target or not theirRoot then
            D.ChaseOn = false
            steerStop("Chase")
            return
        end
        D.ChaseOn = true
        D.ChaseTarget = target
        if maySprint(mine) then Person.WantSprint = now + 0.4 end
        local motion = flat(motionOf(target))
        local spot = theirRoot.Position + motion * 0.25
        steerTo("Chase", Vector3.new(spot.X, root.Position.Y, spot.Z),
            math.clamp(tonumber(mine:GetAttribute("WalkSpeed")) or 14, 8, 17) + K.SprintBonus,
            guardLegit(), dt, nil)
    end
    local function stepCloseOut(now, dt)
        local mine, root = Court.Mine, Court.Root
        if not mine or not root or not flag("CloseOut") or Court.HasBall
            or Court.HandsOff or Court.Stopped or userSteering(mine) then
            D.CloseOn = false
            steerStop("Lane")
            return
        end
        local want = number("CloseOutDistance", 3)
        local target, theirRoot, best = nil, nil, math.huge
        for index = 1, Court.Count do
            if Court.Foe[index] and humanSees(Court.Roots[index]) then
                local kind = Court.Chars[index]:GetAttribute("Action")
                if type(kind) == "string" and SET.Jumpshots[kind] then
                    local away = (Court.Roots[index].Position - root.Position).Magnitude
                    if away < best and away <= number("BlockRange", 15) then
                        target, theirRoot, best = Court.Chars[index], Court.Roots[index], away
                    end
                end
            end
        end
        if not target or not theirRoot or best <= want or D.Stepping then
            D.CloseOn = false
            steerStop("Lane")
            return
        end
        D.CloseOn = true
        local toward = flat(theirRoot.Position - root.Position)
        if toward.Magnitude < 0.5 then steerStop("Lane"); return end
        local spot = theirRoot.Position - toward.Unit * want
        steerTo("Lane", Vector3.new(spot.X, root.Position.Y, spot.Z),
            math.clamp(tonumber(mine:GetAttribute("WalkSpeed")) or 14, 8, 17) + K.SprintBonus,
            guardLegit(), dt, nil)
        local _ = now
    end

    ----------------------------------------------------------------------
    -- Auto Intercept and lane steals
    ----------------------------------------------------------------------
    local function stepIntercept(now, dt)
        local mine, root = Court.Mine, Court.Root
        if not mine or not root or not flag("AutoIntercept") or Court.HasBall
            or Court.HandsOff or Court.Stopped then
            D.LaneOn = false
            if not D.CloseOn then steerStop("Lane") end
            return
        end
        local action = Court.Action
        if (action ~= "" and action ~= nil) or not free(mine) then
            D.LaneOn = false
            return
        end
        local found = ball()
        if found and now - D.InterceptLast > 0.6 and not humanMiss("intercept", now) then
            local reach = number("ReachRange", 4)
            local where = found.Position
            local velocity = found.AssemblyLinearVelocity
            local lead = flag("ReachEarly") and math.clamp(Court.Ping + 0.08, 0, 0.3) or 0
            local predicted = where + velocity * lead
            -- A pass in flight: moving fast, nobody holding it.
            if flat(velocity).Magnitude > 8 and not Court.FoeHeld and not Court.TeamBall
                and (predicted - root.Position).Magnitude <= reach then
                D.InterceptLast = now
                send("Steal")
            end
        end
        if not flag("LaneSteals") or userSteering(mine) or D.CloseOn or D.Stepping then
            D.LaneOn = false
            if not D.CloseOn then steerStop("Lane") end
            return
        end
        -- Sit in the lane between the handler and the nearest other opponent.
        local laneRange = number("LaneRange", 10)
        local handler, handlerRoot = nil, nil
        for index = 1, Court.Count do
            if Court.Foe[index] and Court.Carry[index] then
                handler, handlerRoot = Court.Chars[index], Court.Roots[index]
                break
            end
        end
        if not handler or not handlerRoot then
            D.LaneOn = false
            steerStop("Lane")
            return
        end
        local mate, mateRoot, best = nil, nil, math.huge
        for index = 1, Court.Count do
            if Court.Foe[index] and Court.Chars[index] ~= handler then
                local away = (Court.Roots[index].Position - handlerRoot.Position).Magnitude
                if away < best then mate, mateRoot, best = Court.Chars[index], Court.Roots[index], away end
            end
        end
        if not mate or not mateRoot then
            D.LaneOn = false
            steerStop("Lane")
            return
        end
        local middle = (handlerRoot.Position + mateRoot.Position) / 2
        if flat(middle - root.Position).Magnitude > laneRange then
            D.LaneOn = false
            steerStop("Lane")
            return
        end
        D.LaneOn = true
        steerTo("Lane", Vector3.new(middle.X, root.Position.Y, middle.Z),
            math.clamp(tonumber(mine:GetAttribute("WalkSpeed")) or 14, 8, 17), guardLegit(), dt, nil)
    end

    ----------------------------------------------------------------------
    -- Auto Rebound and Ball Magnet
    ----------------------------------------------------------------------
    local function stepRebound(now)
        local on = flag("AutoRebound") and not sitOut("GuardWarmUp")
        if not on or now - D.ReboundLast < 1.2 then D.ReboundSince = nil; return end
        local mine, root = Court.Mine, Court.Root
        if not mine or not root or Court.HasBall or Court.TeamBall or Court.FoeHeld
            or Court.Dead or Court.HandsOff then
            D.ReboundSince = nil
            return
        end
        local action = Court.Action
        if (action ~= "" and action ~= nil) or not free(mine) then D.ReboundSince = nil; return end
        local found = ball()
        if not found then D.ReboundSince = nil; return end
        local where = found.Position
        local velocity = found.AssemblyLinearVelocity
        local offset = where - root.Position
        if flat(offset).Magnitude > number("ReboundRange", 25) or offset.Y < 2 or offset.Y > 12 or velocity.Y > 4 then
            D.ReboundSince = nil
            return
        end
        local _, rim = rimDistance(where)
        if rim then
            local toRim = flat(rim.Position - where)
            local away = toRim.Magnitude
            if away > 0.5 and away < 30 and where.Y > rim.Position.Y - 1.5
                and flat(velocity):Dot(toRim / away) > 2 then
                D.ReboundSince = nil
                return
            end
        end
        if not D.ReboundSince then
            D.ReboundSince = now
            D.ReboundReact = number("ReactionTime", 0) / 1000 + 0.08 + random:NextNumber() * 0.12
            return
        end
        -- Jump Early By brings the jump forward relative to the ball arriving.
        local early = number("JumpEarly", 350) / 1000
        if now - D.ReboundSince < math.max(D.ReboundReact - early * 0.25, 0) then return end
        if humanMiss("rebound", now) then D.ReboundSince = nil; return end
        D.ReboundLast, D.ReboundSince = now, nil
        send("Jump")
    end
    local function magnetBusy(action)
        if type(action) ~= "string" then return false end
        return SET.MagnetBusy[action] == true or string.find(action, "Inbound", 1, true) ~= nil
    end
    local function magnetStop()
        if D.MagnetChasing then
            D.MagnetChasing = false
            steerStop("Magnet")
        end
    end
    local function stepMagnet(now, dt)
        local mine, root = Court.Mine, Court.Root
        if not flag("BallMagnet") or not mine or not root then magnetStop(); return end
        local anyBusy = magnetBusy(Court.Action)
        if not anyBusy then
            for index = 1, Court.Count do
                if magnetBusy(Court.Chars[index]:GetAttribute("Action")) then anyBusy = true; break end
            end
        end
        if anyBusy then D.MagnetBusy = now end
        local action = Court.Action
        if Court.HasBall or Court.TeamBall or Court.FoeHeld or Court.Dead or Court.Stopped or Court.HandsOff
            or now - D.MagnetBusy < 2 or (action ~= "" and action ~= nil) or not free(mine) then
            magnetStop()
            return
        end
        local found = ball()
        if not found then magnetStop(); return end
        local here, where = root.Position, found.Position
        local velocity = found.AssemblyLinearVelocity
        if velocity.Magnitude >= 1 then D.MagnetLive = now end
        if velocity.Magnitude < 1 and not D.MagnetChasing and now - D.MagnetLive > 1.5 then return end
        local height = D.MagnetChasing and 6 or 4
        local fast = D.MagnetChasing and 30 or 22
        local distance = (where - here).Magnitude
        if distance > number("MagnetRange", 12) or where.Y - here.Y > height or velocity.Magnitude > fast then
            magnetStop()
            return
        end
        local walk = tonumber(mine:GetAttribute("WalkSpeed")) or 14
        local speed = math.clamp(walk, 8, 17)
        if distance > 6 and mine:GetAttribute("Sprinting") == true then speed += K.SprintBonus end
        D.MagnetChasing = true
        steerTo("Magnet", Vector3.new(where.X + velocity.X * 0.15, here.Y, where.Z + velocity.Z * 0.15),
            speed, guardLegit(), dt, nil)
    end

    ----------------------------------------------------------------------
    -- player state
    ----------------------------------------------------------------------
    local function unwatchStamina()
        if Person.Link then pcall(function() Person.Link:Disconnect() end) end
        Person.Link, Person.Watched, Person.Real = nil, nil, nil
    end
    local function fillStamina(mine)
        local value = mine:GetAttribute("Stamina")
        if type(value) ~= "number" or Court.HandsOff then return end
        local top = mine:GetAttribute("MaxStamina")
        local full = (type(top) == "number" and top > 0) and top or 100
        if value < full - 0.01 then
            Person.Wrote, Person.WroteAt = full, os.clock()
            own(mine, "Stamina", full, true, "InfStamina")
        end
    end
    local function watchStamina(mine)
        if Person.Watched == mine then return end
        unwatchStamina()
        Person.Watched = mine
        Person.Link = mine:GetAttributeChangedSignal("Stamina"):Connect(function()
            if self.Stopped then return end
            local value = mine:GetAttribute("Stamina")
            if type(value) ~= "number" then return end
            local now = os.clock()
            if value == Person.Wrote and now - Person.WroteAt < 0.1 then return end
            Person.Real, Person.RealAt = value, now
            if flag("InfStamina") then fillStamina(mine) end
        end)
    end
    local function releaseSprint(mine, now)
        if mine:GetAttribute("Sprinting") ~= true or Person.Releases >= 4 then
            Person.Pressed, Person.Releases = false, 0
            return
        end
        if now - Person.LastRelease < 0.5 then return end
        if sprintHeld() then Person.Pressed, Person.Releases = false, 0; return end
        Person.LastRelease = now
        Person.Releases += 1
        send("Sprint", SET.SprintReleases[(Person.Releases - 1) % #SET.SprintReleases + 1])
    end
    local function pressSprint(mine, now)
        if mine:GetAttribute("Sprinting") == true then
            Person.Pressed = true
            return
        end
        local action = Court.Action
        if (action ~= "" and action ~= "Dribbling" and action ~= nil) or mine:GetAttribute("CanMove") == false
            or now - Person.LastSprint < 0.7 then
            return
        end
        local stamina = mine:GetAttribute("Stamina")
        if mine:GetAttribute("HoldingG") == true or (type(stamina) == "number" and stamina < 3) then return end
        local root = Court.Root
        local velocity = root and root.AssemblyLinearVelocity or Vector3.zero
        if now >= Person.WantSprint and not userSteering(mine) and flat(velocity).Magnitude <= 4 then return end
        Person.LastSprint, Person.Pressed, Person.Releases = now, true, 0
        send("Sprint", SET.SprintForms[Person.Form]())
        task.delay(0.6, function()
            if self.Stopped then return end
            local character = Court.Mine
            if character and character:GetAttribute("Sprinting") ~= true then
                Person.Form = Person.Form % #SET.SprintForms + 1
            end
        end)
    end
    local function stepPlayer(now)
        local mine = Court.Mine
        if not mine then return end
        local infinite = flag("InfStamina")
        if flag("FullSpeed") or infinite then watchStamina(mine) elseif Person.Link then unwatchStamina() end
        if infinite then fillStamina(mine) else restore("InfStamina") end

        local action = mine:GetAttribute("Action")
        local walked = action == "Moving" or action == "Fouled" or action == "Inbounding"
        local hurt = mine:GetAttribute("Stunned") == true
        if not hurt then Person.StunAt = nil elseif not Person.StunAt then Person.StunAt = now end
        local freed = Person.Freed
        if freed and (freed.Character ~= mine or now - freed.At > 2) then freed = nil; Person.Freed = nil end
        if walked or Court.Dead then
            if freed and walked then
                Person.Freed = nil
                if mine:GetAttribute("Stunned") == false then
                    Person.Restored = mine
                    mine:SetAttribute("Stunned", true)
                end
                if freed.CanMove and mine:GetAttribute("CanMove") == true then mine:SetAttribute("CanMove", false) end
            end
        elseif flag("NoStun") and hurt and now - (Person.StunAt or now) >= 0.4
            and Court.Action ~= "Fouled" and now - Court.WalkAt >= 1 then
            mine:SetAttribute("Stunned", false)
            local gave = false
            if mine:GetAttribute("CanMove") == false and (action == "" or action == nil or action == "Stunned") then
                mine:SetAttribute("CanMove", true)
                gave = true
            end
            Person.Freed = { Character = mine, At = now, CanMove = gave }
        end
        if Person.Restored and not walked then
            if Person.Restored ~= mine or mine:GetAttribute("Stunned") ~= true then
                Person.Restored = nil
            elseif mine:GetAttribute("CanMove") == true then
                mine:SetAttribute("Stunned", false)
                Person.Restored = nil
            end
        end
        if Court.HandsOff then return end
        if flag("NoDebounce") then
            for _, name in ipairs(SET.Debounces) do
                if mine:GetAttribute(name) == true then mine:SetAttribute(name, false) end
            end
        end
        if flag("AlwaysSprint") or now < Person.WantSprint then
            pressSprint(mine, now)
        elseif Person.Pressed then
            releaseSprint(mine, now)
        end
    end

    ----------------------------------------------------------------------
    -- Anti Push
    -- [place] Movement.Types.Base keeps lastPushTime on itself: while Action is "Pushing"
    -- with the ball it is stamped, and for 0.4s afterwards the walk spring frequency is
    -- forced to 0.8 and the speed boost is dropped. The dribble acceleration boost is also
    -- withheld for a full second. Both are client-side fields, so clearing them restores
    -- the acceleration the bump took away.
    ----------------------------------------------------------------------
    local function stepAntiPush()
        if not flag("AntiPush") then return end
        local mine = Court.Mine
        if not mine or Court.HandsOff then return end
        local _, types = movementTypes()
        local base = types and types.Base
        if type(base) ~= "table" then return end
        if type(base.lastPushTime) == "number" and base.lastPushTime ~= 0 then base.lastPushTime = 0 end
        if flag("AntiScreen") and type(base.lastScreenTime) == "number" and base.lastScreenTime ~= 0 then
            base.lastScreenTime = 0
        end
    end

    ----------------------------------------------------------------------
    -- Max Movement Stats
    ----------------------------------------------------------------------
    local function statController()
        if type(Best.Controller) == "table" then return Best.Controller end
        local aero = aeroTable()
        local controllers = aero and aero.Controllers
        local controller = controllers and controllers.Player
        if type(controller) == "table" then Best.Controller = controller; return controller end
        local scripts = LocalPlayer:FindFirstChild("PlayerScripts")
        local root = scripts and scripts:FindFirstChild("Aero")
        local folder = root and root:FindFirstChild("Controllers")
        local module = folder and folder:FindFirstChild("Player")
        if not module or not module:IsA("ModuleScript") then return nil end
        local ok, value = pcall(require, module)
        if ok and type(value) == "table" then Best.Controller = value; return value end
        return nil
    end
    local function statRestore(field)
        local saved = Best.Saved[field.Flag]
        if not saved then return end
        Best.Saved[field.Flag] = nil
        pcall(function()
            if saved.Group[field.Stat] == K.StatMax then saved.Group[field.Stat] = saved.Value end
        end)
    end
    local function stepStats(now)
        if now - Best.At < 0.25 then return end
        Best.At = now
        local attributes = nil
        if flag("MaxStats") then
            local controller = statController()
            local data = controller and controller.SlotData
            local found = type(data) == "table" and data.Attributes or nil
            attributes = type(found) == "table" and found or nil
        end
        for _, field in ipairs(SET.StatFields) do
            if attributes and read(field.Flag, true) == true then
                local group = attributes[field.Group]
                if type(group) == "table" and type(group[field.Stat]) == "number" then
                    local saved = Best.Saved[field.Flag]
                    if saved and saved.Group ~= group then
                        statRestore(field)
                        saved = nil
                    end
                    if group[field.Stat] ~= K.StatMax then
                        if saved then saved.Value = group[field.Stat]
                        else Best.Saved[field.Flag] = { Group = group, Value = group[field.Stat] } end
                        group[field.Stat] = K.StatMax
                    end
                end
            else
                statRestore(field)
            end
        end
    end

    ----------------------------------------------------------------------
    -- Privacy
    ----------------------------------------------------------------------
    local function coverFor(text, mode, remove)
        if remove then return "" end
        local named = SET.Covers[mode]
        if named then return named end
        return string.rep("\u{2588}", math.max(utf8.len(text) or #text, 3))
    end
    local function escapePattern(text)
        return (string.gsub(text, "([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1"))
    end
    local function privacyNames(everyone)
        local seen, list = {}, {}
        local function add(value)
            if type(value) == "string" and #value >= 3 and not seen[value] then
                seen[value] = true
                table.insert(list, value)
            end
        end
        add(LocalPlayer.Name)
        add(LocalPlayer.DisplayName)
        if everyone then
            for _, player in ipairs(Players:GetPlayers()) do
                add(player.Name)
                add(player.DisplayName)
            end
        end
        table.sort(list, function(a, b) return #a > #b end)
        return list
    end
    local function privacyRestore()
        for object, original in pairs(Privacy.Entries) do
            pcall(function()
                if object.Parent and object.Text ~= original then object.Text = original end
            end)
        end
        Privacy.Entries = setmetatable({}, { __mode = "k" })
        Privacy.Active, Privacy.Signature = false, nil
    end
    local function privacyApply(now)
        if not flag("HideName") then
            if Privacy.Active then privacyRestore() end
            return
        end
        if now - Privacy.At < 0.5 then return end
        Privacy.At = now
        local everyone, remove = flag("HideEveryone"), flag("HideRemove")
        local mode = read("HideText", "Blocks")
        local signature = tostring(everyone) .. "|" .. tostring(remove) .. "|" .. tostring(mode)
        if Privacy.Signature ~= signature then
            privacyRestore()
            Privacy.Signature = signature
        end
        Privacy.Active = true
        local names = privacyNames(everyone)
        if #names == 0 then return end
        local hosts = {}
        local gui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
        if gui then table.insert(hosts, gui) end
        local characters = workspace:FindFirstChild("Characters")
        if characters then table.insert(hosts, characters) end
        for _, host in ipairs(hosts) do
            for _, object in ipairs(host:GetDescendants()) do
                if object:IsA("TextLabel") or object:IsA("TextButton") then
                    local original = Privacy.Entries[object] or object.Text
                    if type(original) == "string" and original ~= "" then
                        local text, changed = original, false
                        for _, name in ipairs(names) do
                            if string.find(text, name, 1, true) then
                                text = string.gsub(text, escapePattern(name), coverFor(name, mode, remove))
                                changed = true
                            end
                        end
                        if changed then
                            Privacy.Entries[object] = original
                            if object.Text ~= text then object.Text = text end
                        end
                    end
                end
            end
        end
    end

    ----------------------------------------------------------------------
    -- Visuals
    ----------------------------------------------------------------------
    -- [live] workspace.Assets.Functionals.Zones.ThreePoint is two tall MeshParts covering
    -- the three point area, not a line. Rays cast outward from the rim strike their inner
    -- face, and those hits are the arc. Points are cached per rim as X/Z so the floor
    -- height can follow the player.
    local function threeLine(rim, zone)
        local cached = Rim.Lines[rim]
        if cached and cached.Zone == zone then return cached.Points end
        local params = RaycastParams.new()
        params.FilterType = Enum.RaycastFilterType.Include
        params.FilterDescendantsInstances = { zone }
        local steps, points = 72, {}
        for index = 1, steps do
            local angle = (index - 1) / steps * math.pi * 2
            local hit = workspace:Raycast(rim.Position, Vector3.new(math.cos(angle), 0, math.sin(angle)) * 45, params)
            points[index] = hit and Vector2.new(hit.Position.X, hit.Position.Z) or false
        end
        Rim.Lines[rim] = { Points = points, Zone = zone }
        return points
    end
    local function drawCourt()
        local line, zones = flag("ThreePointLine"), flag("DunkZones")
        local shotRange, ranges = flag("ShotRangeViz"), flag("RangeViz")
        local coverage = flag("ShowGuardCoverage")
        local root = Court.Root
        if (not line and not zones and not shotRange and not ranges and not coverage) or not root then
            if Surface.Folder then floorBegin(); floorEnd() end
            return
        end
        if not floorRoot() then return end
        floorBegin()
        local here = root.Position
        local shotColour = colour("ShotColor", Color3.fromRGB(255, 255, 255))
        if line then
            local assets = workspace:FindFirstChild("Assets")
            local functionals = assets and assets:FindFirstChild("Functionals")
            local zoneRoot = functionals and functionals:FindFirstChild("Zones")
            local zone = zoneRoot and zoneRoot:FindFirstChild("ThreePoint") or workspace:FindFirstChild("ThreePoint", true)
            if zone then
                local y = here.Y + 0.06
                for hoop, rim in ipairs(rims()) do
                    if flat(rim.Position - here).Magnitude < 120 then
                        local points = threeLine(rim, zone)
                        for index = 1, #points do
                            local a = points[index]
                            local b = points[index % #points + 1]
                            if a and b then
                                local from = Vector3.new(a.X, y, a.Y)
                                local to = Vector3.new(b.X, y, b.Y)
                                local along = to - from
                                local span = along.Magnitude
                                if span > 0.05 and span < 8 then
                                    local middle = (from + to) / 2
                                    floorBox("line" .. hoop .. "_" .. index,
                                        CFrame.lookAt(middle, middle + along / span),
                                        Vector3.new(0.28, 0.03, span + 0.08), shotColour, 0.85)
                                end
                            end
                        end
                    end
                end
            end
        end
        if zones or shotRange then
            local radius = number("ShootRange", 24)
            for index, rim in ipairs(rims()) do
                if flat(rim.Position - here).Magnitude < 90 then
                    local front = rimFront(rim)
                    if front then
                        local at = Vector3.new(rim.Position.X, here.Y + 0.05, rim.Position.Z)
                        if zones then
                            floorArc("drive" .. index, at, front, K.ZoneDriveIn, K.ZoneDriveOut, SHADE.DunkDrive, 0.11)
                            floorArc("stand" .. index, at + Vector3.new(0, 0.02, 0), front,
                                K.ZoneStandIn, K.ZoneStandOut, SHADE.DunkStand, 0.16)
                        end
                        if shotRange then
                            floorArc("shot" .. index, at + Vector3.new(0, 0.04, 0), front,
                                math.max(radius - 3, 0), radius, shotColour, 0.12)
                        end
                    end
                end
            end
        end
        local y = here.Y + 0.05
        if ranges then
            if flag("AutoSteal") then
                local radius = number("StealRange", 4)
                floorDisc("mysteal", Vector3.new(here.X, y, here.Z), radius, radius - 0.22,
                    colour("StealColor", Color3.fromRGB(255, 90, 90)), 0.65)
            end
            if flag("AutoGuard") then
                local radius = number("GuardRange", 16)
                floorDisc("myguard", Vector3.new(here.X, y + 0.02, here.Z), radius, radius - 0.22,
                    colour("GuardColor", Color3.fromRGB(90, 160, 255)), 0.65)
            end
            if flag("AutoBlock") then
                local radius = number("BlockRange", 15)
                floorDisc("myblock", Vector3.new(here.X, y + 0.04, here.Z), radius, radius - 0.22,
                    colour("BlockColor", Color3.fromRGB(255, 200, 70)), 0.65)
            end
        end
        -- Guard coverage: the patch we can actually reach before he gets there.
        if coverage and flag("AutoGuard") then
            local size = math.clamp(number("CoverageSize", 60) / 100, 0.1, 2)
            local reach = (number("GuardDistance", 4) + number("DriveCushion", 2)) * size * 1.6
            floorDisc("coverage", Vector3.new(here.X, y + 0.06, here.Z), reach, 0,
                colour("GuardColor", Color3.fromRGB(90, 160, 255)), 0.12)
        end
        floorEnd()
    end
    local function drawPlayers()
        local root = Court.Root
        if not flag("Esp") or not root then sweepMarks(true); return end
        local here = root.Position
        local maxDistance = number("EspDistance", 300)
        local showTeam = flag("EspTeam")
        local showStamina = read("EspStamina", true) == true
        local onlyBall = flag("EspBallOnly")
        local size = math.clamp(number("EspTextSize", 13), 8, 30)
        local enemyColour = colour("ColorEnemy", Color3.fromRGB(255, 105, 105))
        local teamColour = colour("ColorTeam", Color3.fromRGB(105, 235, 135))
        local holderColour = colour("ColorHolder", Color3.fromRGB(255, 215, 80))
        for index = 1, Court.Count do
            local enemy, holder = Court.Foe[index], Court.Carry[index]
            local theirs = Court.Roots[index]
            if (enemy or showTeam) and (holder or not onlyBall) and alive(theirs)
                and (theirs.Position - here).Magnitude <= maxDistance then
                local character = Court.Chars[index]
                local entry = markFor(character, theirs)
                if entry then
                    local tone = holder and holderColour or (enemy and enemyColour or teamColour)
                    local role = character:GetAttribute("Position")
                    local text = character.Name
                    if role then text = text .. "  ·  " .. tostring(role) end
                    if holder then text = "● " .. text end
                    if character == D.Target then text = "[G] " .. text end
                    entry.Gui.MaxDistance = maxDistance
                    entry.Label.TextSize = size
                    entry.Label.TextColor3 = tone
                    if entry.Label.Text ~= text then entry.Label.Text = text end
                    local stamina = showStamina and character:GetAttribute("Stamina") or nil
                    if type(stamina) == "number" then
                        entry.Track.Visible = true
                        entry.Fill.BackgroundColor3 = tone
                        entry.Fill.Size = UDim2.fromScale(math.clamp(stamina / 100, 0, 1), 1)
                    else
                        entry.Track.Visible = false
                    end
                end
            end
        end
        sweepMarks(false)
    end

    ----------------------------------------------------------------------
    -- physics-step work
    ----------------------------------------------------------------------
    local function serverVelocity(mine)
        local value = mine:GetAttribute("ServerVelocity")
        if typeof(value) == "Vector3" then return Vector3.new(value.X, 0, value.Z) end
        return Vector3.zero
    end
    local function glideLetGo(mine, mover)
        local wrote = Glide.Wrote
        Glide.Wrote, Glide.Seen, Glide.PinnedAt = nil, nil, nil
        if wrote and mover and alive(mover) and not Court.HandsOff then
            pcall(function()
                if (mover.Velocity - wrote).Magnitude < 0.05 then
                    mover.Velocity = mine and serverVelocity(mine) or Vector3.zero
                end
            end)
        end
    end
    local function glidePhysics()
        local mine = Court.Mine
        local action = mine and mine:GetAttribute("Action") or nil
        local name = type(action) == "string" and SET.Glide[action] or nil
        local part, mover = proxy()
        local now = os.clock()
        if not name and part then
            local planar = flat(part.AssemblyLinearVelocity)
            local slowed = Glide.RanAt ~= nil and now - Glide.RanAt < 0.3 and planar.Magnitude < Glide.RanSpeed
            if planar.Magnitude > 2 and not slowed then
                Glide.Ran, Glide.RanAt, Glide.RanSpeed = planar.Unit, now, planar.Magnitude
            end
        end
        -- The shot glide runs while the game still says CanMove, so only Dribbling and
        -- Gathering wait for the game to take the wheel.
        local needsHandover = action == "Dribbling" or action == "Gathering"
        if not mine or not name or read(name, false) ~= true
            or (needsHandover and mine:GetAttribute("CanMove") == true)
            or mine:GetAttribute("Stunned") == true or Court.HandsOff or Court.Stopped then
            if Glide.Action ~= nil then glideLetGo(mine, mover) end
            Glide.Action, Glide.Done = nil, false
            return
        end
        if not part or not mover then return end
        local dt = math.min(now - (Glide.Last or now), 0.1)
        Glide.Last = now
        if Glide.Action ~= action then
            if Glide.Action ~= nil then glideLetGo(mine, mover) end
            Glide.Action, Glide.Since, Glide.Done = action, now, false
            local planar = flat(part.AssemblyLinearVelocity)
            Glide.Speed = planar.Magnitude
            Glide.Entry = math.min(planar.Magnitude, K.GlideLimit)
            Glide.Direction = planar.Magnitude > 1 and planar.Unit or nil
            local recent = Glide.RanAt ~= nil and now - Glide.RanAt < 0.7
            if planar.Magnitude < 2 and recent then
                Glide.Speed, Glide.Entry = Glide.RanSpeed, math.min(Glide.RanSpeed, K.GlideLimit)
                Glide.Direction = Glide.Ran
            elseif recent and Glide.RanSpeed > planar.Magnitude then
                Glide.Speed, Glide.Entry = Glide.RanSpeed, math.min(Glide.RanSpeed, K.GlideLimit)
                Glide.Direction = Glide.Direction or Glide.Ran
            end
        end
        if Glide.Done then return end
        local elapsed = now - (Glide.Since or now)
        local length = math.max(number(name .. "Time", 400) / 1000, 0.2)
        if elapsed > math.min(length * 1.75, 1.2) then
            Glide.Done = true
            glideLetGo(mine, mover)
            return
        end
        local steer = heading()
        local direction = steer or Glide.Direction
        if not direction then glideLetGo(mine, mover); return end
        local limit = number(name .. "Speed", 10)
        if action == "Gathering" then
            local away = rimDistance(part.Position)
            if away and away < 13 then Glide.Done = true; glideLetGo(mine, mover); return end
        end
        if not steer then Glide.Speed = Glide.Speed * math.exp(-3 * dt) end
        local entry = Glide.Entry or limit
        local cap = limit + math.max(entry - limit, 0) * math.exp(-10 * elapsed)
        local speed = math.min(Glide.Speed, cap)
        if elapsed > length then speed *= math.clamp(1 - (elapsed - length) / (length * 0.75), 0, 1) end
        if speed < 2 then glideLetGo(mine, mover); return end
        if action == "Shooting" then
            local away, rim = rimDistance(part.Position)
            if away and rim and away < 24 then
                local toRim = flat(rim.Position - part.Position)
                if away < 4.5 or (toRim.Magnitude > 0.1 and toRim.Unit:Dot(direction) < 0.2) then
                    Glide.Done = true
                    glideLetGo(mine, mover)
                    return
                end
                speed = math.min(speed, away * 2.5)
            end
        end
        if Glide.Wrote and flat(part.AssemblyLinearVelocity).Magnitude < 1.5 and speed > 6 then
            Glide.PinnedAt = Glide.PinnedAt or now
            if now - Glide.PinnedAt > 0.15 then Glide.Done = true; glideLetGo(mine, mover); return end
        else
            Glide.PinnedAt = nil
        end
        local blend = 0.5 + 0.5 * math.clamp(number(name .. "Strength", 100) / 100, 0, 1)
        local base = mover.Velocity
        local dribble = action == "Dribbling"
        if Glide.Wrote and (base - Glide.Wrote).Magnitude < 0.05 then
            local server = mine:GetAttribute("ServerVelocity")
            base = (dribble and typeof(server) ~= "Vector3") and Glide.Wrote or serverVelocity(mine)
        else
            local seen = Glide.Seen
            local fresh = not (seen and (base - seen).Magnitude < 0.05)
            Glide.Seen = nil
            if dribble and fresh and flat(base).Magnitude >= math.min(speed, K.GlideLimit) then
                Glide.Wrote, Glide.Seen = nil, base
                return
            end
        end
        local target = math.min(speed, K.GlideLimit)
        local moving = flat(base)
        local wanted
        if dribble then
            local aimed = serverVelocity(mine)
            local along = aimed.Magnitude > 0.5 and aimed.Unit
                or (moving.Magnitude > 1.5 and moving.Unit or direction)
            wanted = moving + along * math.max(0, target - math.max(moving:Dot(along), 0)) * blend
        else
            wanted = moving:Lerp(direction * target, blend)
        end
        local written = Vector3.new(wanted.X, base.Y, wanted.Z)
        mover.Velocity = written
        Glide.Wrote = written
    end
    local function enhancerPhysics()
        local mine = Court.Mine
        local part = proxy()
        local amount = math.min(number("DribbleEnhancerAmount", 0.02), 0.25)
        if not flag("DribbleEnhancer") or amount <= 0 or not mine or not part or Court.HandsOff or Court.Stopped
            or mine:GetAttribute("Action") ~= "Dribbling" or mine:GetAttribute("CanMove") == true
            or mine:GetAttribute("Stunned") == true or Glide.Wrote then
            return
        end
        local velocity = part.AssemblyLinearVelocity
        if velocity.Magnitude <= 0 then return end
        part.CFrame += velocity.Unit * amount
    end
    -- [place] Movement.UpdateSpeed clamps the WalkSpeed attribute at 14 and adds 3.35 for a
    -- sprint, so Custom Walk Speed scales the proxy velocity instead of the attribute.
    local function speedPhysics()
        local custom = flag("CustomWalkspeed")
        local infinite = flag("InfStamina")
        local lock = flag("FullSpeed") or infinite
        local mine = Court.Mine
        if (not custom and not lock) or not mine or mine:GetAttribute("CanMove") ~= true or Court.HandsOff then
            Person.Boost, Person.Ratio, Person.PhysicsAt = 0, 1, nil
            return
        end
        local part, mover = proxy()
        if not part or not mover then return end
        local velocity = mover.Velocity
        local speed = velocity.Magnitude
        if speed < 1 or Mover.active() then
            Person.Boost, Person.Ratio, Person.PhysicsAt = 0, 1, nil
            return
        end
        if velocity == Person.Sent then return end
        local now = os.clock()
        local dt = math.clamp(now - (Person.PhysicsAt or now), 0, 0.1)
        Person.PhysicsAt = now
        local target = speed
        local real = Person.Real
        local boost = 0
        if lock and real and now - Person.RealAt < 3 then
            local running = mine:GetAttribute("Sprinting") == true or (infinite and sprintHeld())
            local key = running and "Sprint" or "Walk"
            local known = Person.Native[key]
            if real >= 85 then
                local base = mine:GetAttribute("WalkSpeed")
                local cap = (type(base) == "number" and base or 13) + (running and 4 or 1)
                if speed >= 5 and speed <= cap and mine:GetAttribute("HoldingG") ~= true then
                    Person.Native[key] = known and math.max(known * 0.999, speed) or speed
                end
            elseif known and mine:GetAttribute("HoldingG") ~= true and speed >= known * 0.55 then
                boost = math.clamp(known * (infinite and 0.99 or 0.95) - speed, 0, infinite and 6 or 3.5)
            end
        end
        local current = Person.Boost or 0
        current += math.clamp(boost - current, -14 * dt, 7 * dt)
        Person.Boost = current
        if current > 0.05 then target = speed + current end
        if custom then
            local base = mine:GetAttribute("WalkSpeed")
            if type(base) == "number" and base > 1 then
                local want = number("Walkspeed", 16) / math.min(base, K.GameSpeedCap)
                local ratio = Person.Ratio or 1
                ratio += math.clamp(want - ratio, -3 * dt, 1.6 * dt)
                Person.Ratio = ratio
                target *= ratio
            end
        end
        if math.abs(target - speed) < 0.05 then return end
        local scaled = velocity.Unit * math.min(target, K.MoveLimit)
        mover.Velocity = scaled
        Person.Sent = scaled
    end

    ----------------------------------------------------------------------
    -- public surface
    ----------------------------------------------------------------------
    function self:Refresh()
        if self.Stopped then return end
        if not flag("InfStamina") then restore("InfStamina") end
        if not flag("HideName") then privacyRestore() end
        if not flag("Esp") then sweepMarks(true) end
        if not flag("ShotContest") then dropOwnMarks() end
        if not flag("MaxStats") then
            for _, field in ipairs(SET.StatFields) do statRestore(field) end
        end
        if not flag("AutoGuard") then steerStop("Guard") end
        if not flag("AutoBlock") then blockStop() end
        if not flag("ChaseBlock") then steerStop("Chase") end
        if not flag("AutoIntercept") and not flag("CloseOut") then steerStop("Lane") end
        if not flag("BallMagnet") then magnetStop() end
        if not flag("ThreePointLine") and not flag("DunkZones") and not flag("ShotRangeViz")
            and not flag("RangeViz") and not flag("ShowGuardCoverage") then
            floorClear()
        end
    end

    function self:Step(dt, now)
        if self.Stopped then return end
        refresh(now)
        stepContest(now, dt)
        stepPlayer(now)
        stepStats(now)
        privacyApply(now)
        stepDunk(now)
        stepShoot(now)
        stepJelly(now)
        stepGuard(now, dt)
        stepSteal(now)
        stepBlock(now, dt)
        stepSwat(now)
        stepChase(now, dt)
        stepCloseOut(now, dt)
        stepIntercept(now, dt)
        stepRebound(now)
        stepMagnet(now, dt)
        drawCourt()
        drawPlayers()
    end

    function self:Physics(dt)
        if self.Stopped then return end
        if Court.Mine and not Court.HandsOff then
            glidePhysics()
            speedPhysics()
        end
        Mover.finish(dt)
        enhancerPhysics()
        stepAntiPush()
    end

    function self:Status()
        return {
            Contest = self.Contest, ContestGap = self.ContestGap, ContestOpen = self.ContestOpen,
            ContestWho = self.ContestWho, Word = Contest.word(),
            Calls = self.Calls, Error = self.LastError, Ping = Court.Ping,
            Remotes = inputRemote("Shoot") ~= nil, Aero = aeroTable() ~= nil,
            Keys = keyChannel(), Targets = Court.Count, HandsOff = Court.HandsOff,
            Stopped = Court.Stopped, WarmUp = Court.WarmUp,
            Guard = D.Target and D.Target.Name or nil, Mode = read("GuardMode", "Legit"),
        }
    end

    function self:Unload()
        if self.Stopped then return end
        self.Stopped = true
        self.Closing = true
        for _, link in ipairs(self.Links) do pcall(function() link:Disconnect() end) end
        table.clear(self.Links)
        keyClear()
        unwatchStamina()
        if Dunk.Holding then send("Shoot", MSG.ReleaseSpace) end
        if Shoot.PressAt then send("Shoot", MSG.ReleaseShot) end
        local mine = Court.Mine
        if D.GuardHolding or (mine and mine:GetAttribute("HoldingG") == true and D.Owned == mine) then
            send("HoldG", MSG.HoldOff)
        end
        if Person.Pressed and not sprintHeld() then send("Sprint", false) end
        for _, field in ipairs(SET.StatFields) do statRestore(field) end
        privacyRestore()
        sweepMarks(true)
        dropOwnMarks()
        if Surface.Screen then pcall(function() Surface.Screen:Destroy() end); Surface.Screen = nil end
        floorClear()
        Mover.Owner = nil
        restore()
        self.Closing = false
    end

    ----------------------------------------------------------------------
    -- lifecycle
    ----------------------------------------------------------------------
    local function guarded(name, fn, ...)
        local ok, err = pcall(fn, ...)
        if ok then
            self.Errors = 0
            return
        end
        self.Errors += 1
        self.LastError = name .. ": " .. tostring(err)
        if self.Errors == 1 then notify("Feature handler error in " .. name .. ": " .. tostring(err)) end
        if self.Errors >= 20 then
            notify("Feature handler stopped after repeated errors")
            self:Unload()
        end
    end

    table.insert(self.Links, RunService.Heartbeat:Connect(function(dt)
        if self.Stopped then return end
        guarded("step", self.Step, self, math.min(tonumber(dt) or 1 / 60, 0.1), os.clock())
    end))
    table.insert(self.Links, RunService.PreSimulation:Connect(function(dt)
        if self.Stopped then return end
        guarded("physics", self.Physics, self, math.min(tonumber(dt) or 1 / 60, 0.1))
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
