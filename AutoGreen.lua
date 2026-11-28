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
