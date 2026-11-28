-- Full production script using fake HTTP and filesystem transports for testing.
local moduleSource=[========[
-- MODULE_SOURCE
]========]
local mainSource=[========[
-- MAIN_SOURCE
]========]
local results={}
local function check(name,fn)local ok,err=pcall(fn);table.insert(results,{Name=name,Passed=ok,Error=not ok and tostring(err)or nil})end
local files,folders={},{}
local events={}
local function signal()
    local e=Instance.new("BindableEvent");table.insert(events,e)
    return {Connect=function(_,fn)return e.Event:Connect(fn)end,Fire=function(_,...)e:Fire(...)end}
end
local engineAero={Services={InputService={Shoot=signal()},MeterService={RegisterPacket=signal(),UpdateGreenWindow=signal(),UnregisterPacket=signal()},InterfaceService={ShowFeedback=signal()}}}
local heartbeat,physics=signal(),signal()
local shared={}
local fakeGame={PlaceId=game.PlaceId,HttpGet=function()return moduleSource end,
    GetService=function(_,name)
        if name=="RunService"then return {Heartbeat=heartbeat,PreSimulation=physics}end
        return game:GetService(name)
    end}
local env=setmetatable({game=fakeGame,_G={Aero=engineAero},getrenv=function()return {_G={Aero=engineAero}}end,getgenv=function()return shared end,
    isfile=function(path)return files[path]~=nil end,readfile=function(path)assert(files[path],"Missing file");return files[path]end,
    writefile=function(path,value)files[path]=value end,isfolder=function(path)return folders[path]==true end,makefolder=function(path)folders[path]=true end},
    {__index=getfenv(0)})
local chunk=assert(loadstring(mainSource,"ConfigFixture"));setfenv(chunk,env)
local hub=chunk()
task.wait(.1)
local expected=hub:Snapshot()
for name,control in pairs(hub.Options)do
    if control.Kind=="Slider"then expected.Values[name]=control.Max
    elseif control.Kind=="Keybind"then expected.Values[name]="F10"
    elseif control.Kind=="ColorPicker"then expected.Values[name]={R=.2,G=.4,B=.6}
    elseif control.Kind=="Dropdown"then expected.Values[name]=control.Options[#control.Options]end
end
for name in pairs(hub.Toggles)do expected.Values[name]=true end
check("all controls accepted",function()hub:ApplyConfig(expected)end)
local saved=hub:Snapshot()
check("save writes a JSON file",function()
    local ok=hub:SaveConfig();assert(ok)
    assert(files[hub.State.ConfigDirectory.."/"..hub.Options.ConfigProfile.Value..".json"])
end)
check("all feature flags present",function()
    for _,name in ipairs({"AutoShoot","AutoJelly","DribbleGlide","GatherGlide","ShotGlide","DribbleEnhancer","AutoGuard","AutoSteal","AutoBlock","AutoRebound","StaminaLock","NoColdZone"})do
        assert(saved.Values[name]==true,name.." missing")
    end
end)
check("load restores every serialized control",function()
    local profile=hub.Options.ConfigProfile.Value
    hub:ResetOptions();hub.Options.ConfigProfile:SetValue(profile,true)
    assert(hub:LoadConfig())
    local actual=hub:Snapshot()
    for name,value in pairs(saved.Values)do
        local got=actual.Values[name]
        if type(value)=="table"then
            assert(math.abs(got.R-value.R)<1e-6 and math.abs(got.G-value.G)<1e-6 and math.abs(got.B-value.B)<1e-6,name)
        else assert(got==value,name.." did not round-trip")end
    end
end)
check("features do not send actions while fixture idle",function()assert(hub.State.Features:Status().Calls==0)end)
hub:Unload()
for _,event in ipairs(events)do event:Destroy()end
local passed=0;for _,r in ipairs(results)do if r.Passed then passed+=1 end end
getgenv().HollowConfigFixture={Passed=passed,Total=#results,Results=results}
