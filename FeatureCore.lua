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
