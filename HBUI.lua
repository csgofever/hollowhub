-- Hollow Hub: client-side UI library. File/module name stays HBUI for existing loaders.
local Theme = {
    HubName = "Hollow Hub",
    Colors = {
        Window = Color3.fromRGB(14, 15, 18), Sidebar = Color3.fromRGB(10, 11, 13),
        Card = Color3.fromRGB(20, 22, 26), CardHeader = Color3.fromRGB(24, 26, 30),
        Input = Color3.fromRGB(17, 19, 22), Hover = Color3.fromRGB(30, 32, 37),
        Stroke = Color3.fromRGB(40, 43, 49), Text = Color3.fromRGB(240, 241, 243),
        Muted = Color3.fromRGB(133, 138, 148), Dim = Color3.fromRGB(88, 93, 103),
        Accent = Color3.fromRGB(225, 230, 238), Contrast = Color3.fromRGB(14, 15, 18),
        BrandAccent = Color3.fromRGB(205, 210, 218),
        LogoH = Color3.fromRGB(235, 238, 242),
        ToggleOn = Color3.fromRGB(73, 86, 105), ToggleBorder = Color3.fromRGB(112, 127, 149),
        ToggleKnob = Color3.fromRGB(225, 230, 238), SliderFill = Color3.fromRGB(175, 190, 212),
        Button = Color3.fromRGB(28, 32, 40), ButtonHover = Color3.fromRGB(38, 44, 54),
        ButtonBorder = Color3.fromRGB(65, 75, 92), ButtonText = Color3.fromRGB(225, 230, 238),
    },
    Fonts = {
        Regular = Font.new("rbxasset://fonts/families/SourceSansPro.json", Enum.FontWeight.Regular),
        Medium = Font.new("rbxasset://fonts/families/SourceSansPro.json", Enum.FontWeight.SemiBold),
        Bold = Font.new("rbxasset://fonts/families/SourceSansPro.json", Enum.FontWeight.Bold),
    },
    Text = { Body = 16, Small = 14, Title = 18, Logo = 23 },
    Motion = { Fast = 0.12, Normal = 0.2, Open = 0.18, Slide = 0.2, SlideDistance = 18, Style = Enum.EasingStyle.Quint },
    Layout = {
        Width = 828, Height = 602, Sidebar = 240, Header = 66, SubTabs = 48,
        Gap = 14, Padding = 20, Radius = 6, ControlHeight = 44,
        CompactWidth = 690, SingleColumnWidth = 520, Margin = 12,
    },
    ToggleKey = Enum.KeyCode.RightControl,
}

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local UIS = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local MarketplaceService = game:GetService("MarketplaceService")
local C, L = Theme.Colors, Theme.Layout
local Library = { Theme = Theme, Version = 3 }
Library.Name = "Hollow Hub"
Library.HubName = "Hollow Hub"
local SubplaceCache = {}
local Window = {}; Window.__index = Window
local Tab = {}; Tab.__index = Tab
local Group = {}; Group.__index = Group
local Section = {}; Section.__index = Section
local Control = {}; Control.__index = Control

local function make(class, parent, props)
    local object = Instance.new(class)
    for key, value in pairs(props or {}) do object[key] = value end
    object.Parent = parent
    return object
end
local function frame(parent, name, props)
    local values = { Name = name, BorderSizePixel = 0, BackgroundTransparency = 1 }
    for key, value in pairs(props or {}) do values[key] = value end
    return make("Frame", parent, values)
end
local function round(object, radius)
    return make("UICorner", object, { CornerRadius = UDim.new(0, radius or L.Radius) })
end
local function stroke(object, color, transparency)
    return make("UIStroke", object, { Color = color or C.Stroke, Thickness = 1,
        Transparency = transparency or 0, ApplyStrokeMode = Enum.ApplyStrokeMode.Border })
end
local function pad(object, amount)
    make("UIPadding", object, { PaddingLeft = UDim.new(0, amount), PaddingRight = UDim.new(0, amount),
        PaddingTop = UDim.new(0, amount), PaddingBottom = UDim.new(0, amount) })
end
local function list(object, gap, horizontal)
    return make("UIListLayout", object, { Padding = UDim.new(0, gap or 0),
        SortOrder = Enum.SortOrder.LayoutOrder,
        FillDirection = horizontal and Enum.FillDirection.Horizontal or Enum.FillDirection.Vertical })
end
local function text(parent, value, props)
    local values = { Name = "Text", BackgroundTransparency = 1, BorderSizePixel = 0,
        Text = tostring(value or ""), TextColor3 = C.Text, TextSize = Theme.Text.Body,
        FontFace = Theme.Fonts.Regular, TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Center, RichText = false,
        Size = UDim2.fromScale(1, 1), TextTruncate = Enum.TextTruncate.AtEnd }
    for key, v in pairs(props or {}) do values[key] = v end
    return make("TextLabel", parent, values)
end
local function button(parent, name, props)
    local values = { Name = name, Text = "", BorderSizePixel = 0, AutoButtonColor = false,
        BackgroundColor3 = C.Input, Selectable = true, Size = UDim2.fromOffset(44, 44) }
    for key, value in pairs(props or {}) do values[key] = value end
    local object=make("TextButton", parent, values)
    -- Per-control selection art keeps gamepad focus monochrome without
    -- changing the host game's global PlayerGui selection image.
    local selection=frame(nil,"Focus",{Size=UDim2.new(1,-4,1,-4),Position=UDim2.fromOffset(2,2)})
    round(selection);stroke(selection,C.Accent,.1)
    object.SelectionImageObject=selection
    object.Destroying:Once(function() selection:Destroy() end)
    return object
end
local function scroll(parent, name, props)
    local values = { Name = name, BackgroundTransparency = 1, BorderSizePixel = 0,
        Selectable = false,
        ScrollBarThickness = 2, ScrollBarImageColor3 = C.Accent,
        CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollingDirection = Enum.ScrollingDirection.Y, ClipsDescendants = true }
    for key, value in pairs(props or {}) do values[key] = value end
    return make("ScrollingFrame", parent, values)
end

-- Small outline icons are drawn from native UI primitives, so they remain
-- crisp and available when image assets fail to load. An asset id also works.
local Paths = {
    home = {{{3,10},{12,3},{21,10}},{{5,9},{5,21},{10,21},{10,14},{14,14},{14,21},{19,21},{19,9}}},
    user = {{{5,21},{5,18},{8,15},{16,15},{19,18},{19,21}}},
    shield = {{{12,3},{20,6},{19,15},{16,19},{12,22},{8,19},{5,15},{4,6},{12,3}}},
    target = {{{12,2},{12,6}},{{12,18},{12,22}},{{2,12},{6,12}},{{18,12},{22,12}}},
    eye = {{{2,12},{6,7},{12,5},{18,7},{22,12},{18,17},{12,19},{6,17},{2,12}}},
    chat = {{{3,4},{21,4},{21,17},{10,17},{5,21},{5,17},{3,17},{3,4}}},
    sliders = {{{5,3},{5,21}},{{12,3},{12,21}},{{19,3},{19,21}},{{2,8},{8,8}},{{9,16},{15,16}},{{16,9},{22,9}}},
    chart = {{{4,3},{4,21},{22,21}},{{8,17},{8,12}},{{13,17},{13,6}},{{18,17},{18,9}}},
    activity = {{{2,12},{6,12},{9,4},{14,20},{17,12},{22,12}}},
    clock = {{{12,6},{12,12},{16,14}}},
    search = {{{16,16},{22,22}}},
    chevron = {{{6,9},{12,15},{18,9}}},
    check = {{{5,12},{10,17},{19,7}}},
    minus = {{{5,12},{19,12}}},
    plus = {{{5,12},{19,12}},{{12,5},{12,19}}},
    close = {{{6,6},{18,18}},{{18,6},{6,18}}},
    key = {{{13,11},{22,20},{19,22},{17,20},{15,22}}},
    settings = {{{8,3},{16,3},{21,8},{21,16},{16,21},{8,21},{3,16},{3,8},{8,3}}},
}
local Circles = { user = {{12,8,4}}, target = {{12,12,7},{12,12,2}}, eye = {{12,12,3}},
    clock = {{12,12,10}}, search = {{10,10,7}}, key = {{8,7,5}}, settings = {{12,12,4}} }
local function icon(parent, name, position, color, size)
    size = size or 18
    if type(name) == "number" or (type(name) == "string" and name:find("rbxasset", 1, true)) then
        return make("ImageLabel", parent, { Name = "Icon", Image = type(name) == "number"
            and "rbxassetid://" .. tostring(name) or name, ImageColor3 = color or C.Muted,
            BackgroundTransparency = 1, Position = position or UDim2.new(), Size = UDim2.fromOffset(size,size) })
    end
    name = string.lower(name or "home")
    local holder = frame(parent, "Icon", { Position = position or UDim2.new(), Size = UDim2.fromOffset(size,size) })
    local function line(a,b)
        local delta = Vector2.new(b[1]-a[1], b[2]-a[2]) * (size / 24)
        local part = frame(holder,"Line",{BackgroundTransparency=0,BackgroundColor3=color or C.Muted,
            AnchorPoint=Vector2.new(0.5,0.5), Position=UDim2.fromOffset((a[1]+b[1])*size/48,(a[2]+b[2])*size/48),
            Size=UDim2.fromOffset(delta.Magnitude,1.5), Rotation=math.deg(math.atan2(delta.Y,delta.X))})
        round(part,2)
    end
    for _,path in ipairs(Paths[name] or Paths.home) do for i=2,#path do line(path[i-1],path[i]) end end
    for _,circle in ipairs(Circles[name] or {}) do
        local ring=frame(holder,"Ring",{Position=UDim2.fromOffset((circle[1]-circle[3])*size/24,(circle[2]-circle[3])*size/24),
            Size=UDim2.fromOffset(circle[3]*size/12,circle[3]*size/12)})
        round(ring,100); stroke(ring,color or C.Muted)
    end
    return holder
end
local function tint(holder, color)
    if holder:IsA("ImageLabel") then holder.ImageColor3=color; return end
    for _,part in ipairs(holder:GetDescendants()) do
        if part:IsA("Frame") then part.BackgroundColor3=color elseif part:IsA("UIStroke") then part.Color=color end
    end
end
local function brandMark(parent, position, size, logoText)
    local mark=frame(parent,"Logo",{Position=position,Size=size})
    if logoText and logoText~="HB" then
        text(mark,logoText,{FontFace=Theme.Fonts.Bold,TextSize=Theme.Text.Logo,TextColor3=C.Accent})
        return mark
    end
    -- Interlocked varsity H/B: solid bars with opposing diagonals and an
    -- interrupted shared spine. Each piece remains a native sharp Frame.
    local bars={
        {3,5,6,28,8,false},{16,3,6,28,8,false},{5,15,17,6,-8,false},
        {21,3,5,29,8,true},{24,3,12,5,-8,true},{23,15,12,5,-8,true},
        {21,27,12,5,-8,true},{33,7,5,10,-18,true},{32,20,5,10,-18,true},
    }
    for i,b in ipairs(bars) do
        frame(mark,"Bar"..i,{Position=UDim2.fromScale(b[1]/40,b[2]/36),Size=UDim2.fromScale(b[3]/40,b[4]/36),
            Rotation=b[5],BackgroundTransparency=0,BackgroundColor3=b[6] and C.BrandAccent or C.LogoH})
    end
    return mark
end
local function scope(window)
    local owner = { _connections = {}, _tweens = {}, _tasks = {}, Window = window, _dead = false }
    window._scopes[owner] = true
    return owner
end
local function connect(owner, signal, fn)
    local connection = signal:Connect(function(...) if not owner._dead then fn(...) end end)
    table.insert(owner._connections,connection)
    return connection
end
local function animate(owner, object, properties, speed, completed)
    if owner._dead then return end
    local previous=owner._tweens[object]
    if previous then
        local cancel={}
        for property in pairs(properties) do if previous[property] then cancel[previous[property]]=true end end
        for tween in pairs(cancel) do tween:Cancel() end
    end
    local duration = GuiService.ReducedMotionEnabled and 0 or (speed or Theme.Motion.Normal)
    local tween=TweenService:Create(object,TweenInfo.new(duration,Theme.Motion.Style,Enum.EasingDirection.Out),properties)
    local active=owner._tweens[object] or {}
    owner._tweens[object]=active
    for property in pairs(properties) do active[property]=tween end
    tween.Completed:Once(function(playback)
        local current=owner._tweens[object]
        if not current then return end
        for property in pairs(properties) do if current[property]==tween then current[property]=nil end end
        if next(current)==nil then owner._tweens[object]=nil end
        if completed and not owner._dead and playback==Enum.PlaybackState.Completed then completed() end
    end)
    tween:Play()
    return tween
end
local function dispose(owner)
    if owner._dead then return end
    owner._dead=true
    for _,connection in ipairs(owner._connections) do connection:Disconnect() end
    local tweens={}
    for _,properties in pairs(owner._tweens) do for _,tween in pairs(properties) do tweens[tween]=true end end
    for tween in pairs(tweens) do tween:Cancel() end
    for thread in pairs(owner._tasks or {}) do pcall(task.cancel,thread) end
    if owner._tasks then table.clear(owner._tasks) end
    table.clear(owner._connections); table.clear(owner._tweens)
    if owner.Window then owner.Window._scopes[owner]=nil end
end
local function invoke(owner, callback, ...)
    if type(callback)~="function" or owner._dead then return end
    local args=table.pack(...)
    task.spawn(function()
        if owner._dead then return end
        local ok,err=pcall(callback,table.unpack(args,1,args.n))
        if not ok then warn("[HBUI callback] "..tostring(err)) end
    end)
end
local function hover(owner, target, normal)
    normal=normal or C.Input
    connect(owner,target.MouseEnter,function() animate(owner,target,{BackgroundColor3=C.Hover},Theme.Motion.Fast) end)
    connect(owner,target.MouseLeave,function() animate(owner,target,{BackgroundColor3=normal},Theme.Motion.Fast) end)
    connect(owner,target.SelectionGained,function() animate(owner,target,{BackgroundColor3=C.Hover},Theme.Motion.Fast) end)
    connect(owner,target.SelectionLost,function() animate(owner,target,{BackgroundColor3=normal},Theme.Motion.Fast) end)
end
local function contains(haystack, needle)
    return string.find(string.lower(haystack),needle,1,true)~=nil
end
local function gamepad()
    return UIS.PreferredInput==Enum.PreferredInput.Gamepad
end

function Library:CreateWindow(options)
    options=options or {}
    assert(options.Subplace==nil or type(options.Subplace)=="string","Subplace must be a string")
    local player=Players.LocalPlayer
    assert(player,"HBUI must run on the client")
    local self=setmetatable({ _connections={},_tweens={},_scopes={},_tasks={},_toasts={},_dead=false,
        Tabs={},Flags={},Controls={},Options={},Toggles={},_order=0,IsOpen=true,Minimized=false,_query="",_transition=0,
        HubName=Library.HubName, Subplace=options.Subplace or SubplaceCache[game.PlaceId] or "Loading...",
        ToggleKey=options.ToggleKey or Theme.ToggleKey },Window)
    self.Gui=make("ScreenGui",options.Parent or player:WaitForChild("PlayerGui"),{
        Name=options.Name or "HollowHub",ResetOnSpawn=false,DisplayOrder=options.DisplayOrder or 80,
        ZIndexBehavior=Enum.ZIndexBehavior.Sibling,ScreenInsets=Enum.ScreenInsets.CoreUISafeInsets})
    self.Safe=frame(self.Gui,"SafeArea",{Size=UDim2.fromScale(1,1)})
    self.Root=make("CanvasGroup",self.Safe,{Name="Window",BackgroundTransparency=1,BorderSizePixel=0,
        AnchorPoint=Vector2.new(0,0),Position=UDim2.new(),Size=UDim2.fromOffset(L.Width,L.Height),
        GroupTransparency=1,SelectionGroup=true})
    round(self.Root)
    self.Surface=frame(self.Root,"Surface",{Size=UDim2.fromScale(1,1),BackgroundTransparency=0,BackgroundColor3=C.Window})
    round(self.Surface)
    -- The border is a descendant inside the flattened fade, not an effect
    -- attached to the CanvasGroup itself. It cannot linger outside the fade.
    self.Outline=frame(self.Root,"Outline",{Position=UDim2.fromOffset(1,1),Size=UDim2.new(1,-2,1,-2),ZIndex=100})
    round(self.Outline); self.Border=stroke(self.Outline)
    self.Shell=frame(self.Root,"Shell",{Size=UDim2.fromOffset(L.Width,L.Height)})
    self.Root.SelectionBehaviorUp=Enum.SelectionBehavior.Stop
    self.Root.SelectionBehaviorDown=Enum.SelectionBehavior.Stop
    self.Root.SelectionBehaviorLeft=Enum.SelectionBehavior.Stop
    self.Root.SelectionBehaviorRight=Enum.SelectionBehavior.Stop
    self.Sidebar=frame(self.Shell,"Sidebar",{Size=UDim2.new(0,L.Sidebar,1,0),BackgroundColor3=C.Sidebar,BackgroundTransparency=0})
    frame(self.Sidebar,"Divider",{Position=UDim2.new(1,-1,0,0),Size=UDim2.new(0,1,1,0),BackgroundTransparency=0,BackgroundColor3=C.Stroke})
    self.Brand=frame(self.Sidebar,"Brand",{Size=UDim2.new(1,0,0,L.Header)})
    self.Mark=brandMark(self.Brand,UDim2.fromOffset(16,14),UDim2.fromOffset(38,34),options.LogoText)
    self.BrandTitle=text(self.Brand,options.Title or Library.Name,{Position=UDim2.fromOffset(62,15),Size=UDim2.new(1,-72,0,22),FontFace=Theme.Fonts.Bold,TextSize=Theme.Text.Title})
    self.BrandSubtitle=text(self.Brand,self.HubName.." - "..self.Subplace,{Position=UDim2.fromOffset(62,37),Size=UDim2.new(1,-72,0,18),TextSize=Theme.Text.Small,TextColor3=C.Muted})
    if not options.Subplace and not SubplaceCache[game.PlaceId] then
        self._subplaceTask=task.spawn(function()
            local ok,info=pcall(function() return MarketplaceService:GetProductInfo(game.PlaceId) end)
            if self._dead then return end
            local name=ok and type(info)=="table" and type(info.Name)=="string" and info.Name~="" and info.Name
                or ("Place "..tostring(game.PlaceId))
            if ok then SubplaceCache[game.PlaceId]=name end
            self.Subplace=name; self.BrandSubtitle.Text=self.HubName.." - "..name
        end)
    end
    self.Nav=scroll(self.Sidebar,"Navigation",{Position=UDim2.fromOffset(12,L.Header+12),Size=UDim2.new(1,-24,1,-L.Header-96)})
    list(self.Nav,6)
    self.Indicator=frame(self.Sidebar,"ActiveIndicator",{Position=UDim2.fromOffset(12,L.Header+12),Size=UDim2.fromOffset(3,48),BackgroundColor3=C.Accent,BackgroundTransparency=0,ZIndex=4})
    round(self.Indicator,2)
    self.Footer=frame(self.Sidebar,"UserCard",{Position=UDim2.new(0,12,1,-70),Size=UDim2.new(1,-24,0,56),BackgroundColor3=C.Input,BackgroundTransparency=0})
    round(self.Footer); stroke(self.Footer,C.Stroke,.35)
    local footerMark=frame(self.Footer,"Avatar",{Position=UDim2.fromOffset(9,10),Size=UDim2.fromOffset(36,36),BackgroundColor3=C.Window,BackgroundTransparency=0,ClipsDescendants=true})
    round(footerMark,9);stroke(footerMark,C.Stroke,.15)
    text(footerMark,player.DisplayName:sub(1,1),{TextXAlignment=Enum.TextXAlignment.Center,FontFace=Theme.Fonts.Bold})
    self.Avatar=make("ImageLabel",footerMark,{Name="Headshot",BackgroundTransparency=1,Size=UDim2.fromScale(1,1),Image="",ScaleType=Enum.ScaleType.Crop})
    round(self.Avatar,9)
    self.FooterTitle=text(self.Footer,options.FooterTitle or player.DisplayName,{Position=UDim2.fromOffset(54,9),Size=UDim2.new(1,-62,0,19),FontFace=Theme.Fonts.Medium,TextSize=Theme.Text.Small})
    self.FooterSubtitle=text(self.Footer,options.FooterSubtitle or "Status: Active",{Position=UDim2.fromOffset(54,28),Size=UDim2.new(1,-62,0,18),TextSize=Theme.Text.Small,TextColor3=C.Muted})
    self._thumbnailTask=task.spawn(function()
        for _=1,3 do
            local ok,url,ready=pcall(Players.GetUserThumbnailAsync,Players,player.UserId,
                Enum.ThumbnailType.HeadShot,Enum.ThumbnailSize.Size100x100)
            if self._dead then return end
            if ok and ready and type(url)=="string" and url~="" then self.Avatar.Image=url;return end
            task.wait(.5)
        end
    end)
    self.Main=frame(self.Shell,"Main",{Position=UDim2.fromOffset(L.Sidebar,0),Size=UDim2.new(1,-L.Sidebar,1,0)})
    self.Header=frame(self.Main,"UtilityBar",{Size=UDim2.new(1,0,0,L.Header),Active=true})
    self.Menu=button(self.Header,"Menu",{Position=UDim2.fromOffset(8,11),Visible=false})
    round(self.Menu); icon(self.Menu,"sliders",UDim2.fromOffset(13,13),C.Text)
    self.TitleIcon=icon(self.Header,"home",UDim2.fromOffset(22,24),C.Accent,20)
    self.Title=text(self.Header,"Home",{Position=UDim2.fromOffset(54,0),Size=UDim2.new(1,-330,1,0),FontFace=Theme.Fonts.Medium,TextSize=Theme.Text.Title})
    self.SearchShell=frame(self.Header,"Search",{AnchorPoint=Vector2.new(1,.5),Position=UDim2.new(1,-66,.5,0),Size=UDim2.fromOffset(190,38),BackgroundColor3=C.Input,BackgroundTransparency=0})
    round(self.SearchShell); self.SearchStroke=stroke(self.SearchShell,C.Stroke,.45)
    icon(self.SearchShell,"search",UDim2.fromOffset(11,10),C.Dim)
    self.Search=make("TextBox",self.SearchShell,{Name="SearchInput",Position=UDim2.fromOffset(35,0),Size=UDim2.new(1,-42,1,0),
        BackgroundTransparency=1,Text="",PlaceholderText="Search... (Ctrl + K)",PlaceholderColor3=C.Dim,TextColor3=C.Text,
        TextSize=Theme.Text.Small,FontFace=Theme.Fonts.Regular,TextXAlignment=Enum.TextXAlignment.Left,ClearTextOnFocus=false})
    self.MinimizeButton=button(self.Header,"Minimize",{Position=UDim2.new(1,-54,0,11)})
    self.Search.SelectionImageObject=self.MinimizeButton.SelectionImageObject
    round(self.MinimizeButton); self.MinimizeIcon=icon(self.MinimizeButton,"minus",UDim2.fromOffset(13,13),C.Muted)
    hover(self,self.MinimizeButton)
    self.Body=make("CanvasGroup",self.Main,{Name="Content",Position=UDim2.fromOffset(0,L.Header),Size=UDim2.new(1,0,1,-L.Header),BackgroundTransparency=1})
    self.PillBar=scroll(self.Body,"SubTabs",{Position=UDim2.fromOffset(L.Padding,0),Size=UDim2.new(1,-2*L.Padding,0,L.SubTabs),
        AutomaticCanvasSize=Enum.AutomaticSize.X,ScrollingDirection=Enum.ScrollingDirection.X,ScrollBarThickness=0})
    list(self.PillBar,8,true)
    self.Pages=frame(self.Body,"Pages",{Position=UDim2.fromOffset(L.Padding,L.SubTabs+6),Size=UDim2.new(1,-2*L.Padding,1,-L.SubTabs-20),ClipsDescendants=true})
    self.Empty=text(self.Pages,"No matching controls",{Name="EmptyState",Visible=false,TextColor3=C.Muted,
        Size=UDim2.new(1,0,0,60),TextXAlignment=Enum.TextXAlignment.Center,ZIndex=3})
    self.DrawerClose=button(self.Main,"CloseNavigation",{Size=UDim2.fromScale(1,1),BackgroundColor3=C.Window,BackgroundTransparency=.3,Visible=false,ZIndex=8})
    self.Sidebar.ZIndex=10
    self.Restore=button(self.Safe,"Restore",{Text="",Position=UDim2.fromOffset(12,12),Size=UDim2.fromOffset(58,48),Visible=false,ZIndex=30})
    self.BadgeMark=brandMark(self.Restore,UDim2.fromOffset(9,6),UDim2.fromOffset(38,34),options.LogoText)
    round(self.Restore); stroke(self.Restore); hover(self,self.Restore)
    connect(self,self.Restore.Activated,function()
        if os.clock()<(self._suppressBadgeClick or 0) then return end
        self:Open()
    end)
    connect(self,self.Restore.InputBegan,function(input)
        if input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch then
            self._badgeDrag={input=input,start=Vector2.new(input.Position.X,input.Position.Y),position=self.Restore.Position}
        end
    end)
    self.ToastHost=frame(self.Safe,"Notifications",{AnchorPoint=Vector2.new(1,0),Position=UDim2.new(1,-12,0,12),Size=UDim2.fromOffset(286,0),AutomaticSize=Enum.AutomaticSize.Y,ZIndex=50})
    list(self.ToastHost,8)
    connect(self,self.MinimizeButton.Activated,function() self:SetMinimized(not self.Minimized) end)
    connect(self,self.Menu.Activated,function() self:_drawer(not self.Sidebar.Visible) end)
    connect(self,self.DrawerClose.Activated,function() self:_drawer(false) end)
    connect(self,self.Search.Focused,function() animate(self,self.SearchStroke,{Color=C.Accent,Transparency=.25}) end)
    connect(self,self.Search.FocusLost,function() animate(self,self.SearchStroke,{Color=C.Stroke,Transparency=.45}) end)
    connect(self,self.Search:GetPropertyChangedSignal("Text"),function() self:SetSearch(self.Search.Text) end)
    connect(self,self.Nav:GetPropertyChangedSignal("CanvasPosition"),function() self:_indicator(false) end)
    connect(self,self.Safe:GetPropertyChangedSignal("AbsoluteSize"),function() self:_resize() end)
    connect(self,UIS:GetPropertyChangedSignal("PreferredInput"),function()
        local selected=GuiService.SelectedObject
        if not gamepad() and selected and selected:IsDescendantOf(self.Root) then GuiService.SelectedObject=nil end
    end)
    connect(self,self.Header.InputBegan,function(input)
        if input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch then
            local p=input.Position
            if p.X < self.SearchShell.AbsolutePosition.X and not self.Compact then
                self._drag={input=input,start=Vector2.new(p.X,p.Y),position=self.Root.Position}
            end
        end
    end)
    connect(self,UIS.InputChanged,function(input)
        local badge=self._badgeDrag
        if badge and (input.UserInputType==Enum.UserInputType.MouseMovement or input==badge.input) then
            local delta=Vector2.new(input.Position.X,input.Position.Y)-badge.start
            if delta.Magnitude>4 then
                badge.moved=true
                self._suppressBadgeClick=os.clock()+.25
                local area=self.Safe.AbsoluteSize
                self:SetBadgePosition(UDim2.fromOffset(badge.position.X.Scale*area.X+badge.position.X.Offset+delta.X,
                    badge.position.Y.Scale*area.Y+badge.position.Y.Offset+delta.Y),true)
            end
        end
        local drag=self._drag
        if drag and (input.UserInputType==Enum.UserInputType.MouseMovement or input==drag.input) then
            local delta=Vector2.new(input.Position.X,input.Position.Y)-drag.start
            local area=self.Safe.AbsoluteSize; local size=self.Root.AbsoluteSize
            local x=drag.position.X.Scale*area.X+drag.position.X.Offset+delta.X
            local y=drag.position.Y.Scale*area.Y+drag.position.Y.Offset+delta.Y
            self.Root.Position=UDim2.fromOffset(math.clamp(x,4,math.max(4,area.X-size.X-4)),
                math.clamp(y,4,math.max(4,area.Y-size.Y-4)))
            self._badgePosition=self.Root.Position;self._badgeDetached=false
        end
    end)
    connect(self,UIS.InputEnded,function(input)
        if self._badgeDrag and (input==self._badgeDrag.input or input.UserInputType==Enum.UserInputType.MouseButton1) then
            if self._badgeDrag.moved then self._suppressBadgeClick=os.clock()+.25 end
            self._badgeDrag=nil
        end
        if self._drag and (input==self._drag.input or input.UserInputType==Enum.UserInputType.MouseButton1) then self._drag=nil end
        if self._sliderDrag and (input==self._sliderDrag.input or input.UserInputType==Enum.UserInputType.MouseButton1) then self._sliderDrag=nil end
    end)
    connect(self,UIS.InputBegan,function(input,processed)
        if input.KeyCode==Enum.KeyCode.K and (UIS:IsKeyDown(Enum.KeyCode.LeftControl) or UIS:IsKeyDown(Enum.KeyCode.RightControl)) then
            self:Open(); if self.Minimized then self:SetMinimized(false) end
            self.Search:CaptureFocus(); return
        end
        if self._binding then
            if input.UserInputType==Enum.UserInputType.Keyboard then
                local control=self._binding; self._binding=nil
                if input.KeyCode==Enum.KeyCode.Escape then control:_paint() else control:Set(input.KeyCode) end
            end
            return
        end
        if UIS:GetFocusedTextBox() then return end
        if input.KeyCode==self.ToggleKey then if self.Minimized then self:Open() else self:SetOpen(not self.IsOpen) end; return end
        if input.KeyCode==Enum.KeyCode.ButtonB and self.IsOpen then
            if self._dropdown then self._dropdown:Close() elseif self.Compact and self.Sidebar.Visible then self:_drawer(false) else self:Close() end
            return
        end
        if processed or not self.IsOpen or self.Minimized then return end
        for _,control in pairs(self.Controls) do
            if control.Kind=="Keybind" and not control.Disabled and not control._dead and control.Value==input.KeyCode then invoke(control,control.Callback,input.KeyCode) end
        end
    end)
    self:_resize()
    animate(self,self.Root,{GroupTransparency=0},Theme.Motion.Open)
    connect(self,self.Gui.Destroying,function() if not self._dead then self:Destroy() end end)
    return self
end

function Window:_drawer(value)
    if not self.Compact then return end
    self.Sidebar.Visible=value; self.DrawerClose.Visible=value
    if value then self:_indicator(false) end
end
function Window:_indicator(smooth)
    if not self.ActiveTab then self.Indicator.Visible=false; return end
    local b=self.ActiveTab.Button
    local y=b.AbsolutePosition.Y-self.Sidebar.AbsolutePosition.Y
    self.Indicator.Visible=self.Sidebar.Visible and y>=self.Nav.Position.Y.Offset and y+48<=self.Nav.Position.Y.Offset+self.Nav.AbsoluteSize.Y
    if smooth then animate(self,self.Indicator,{Position=UDim2.fromOffset(12,y)}) else self.Indicator.Position=UDim2.fromOffset(12,y) end
end
function Window:_resize()
    local area=self.Safe.AbsoluteSize
    if area.X<1 or area.Y<1 then return end
    self.Compact=area.X<L.CompactWidth
    local width=math.min(L.Width,math.max(1,area.X-L.Margin*2))
    local height=math.min(L.Height,math.max(1,area.Y-L.Margin*2))
    self._minimizeTransition=(self._minimizeTransition or 0)+1
    for _,entry in ipairs({{self.Root,{"Size"}},{self.Body,{"Position","GroupTransparency"}}}) do
        local active=self._tweens[entry[1]]
        if active then
            local cancel={}
            for _,property in ipairs(entry[2]) do if active[property] then cancel[active[property]]=true end end
            for tween in pairs(cancel) do tween:Cancel() end
        end
    end
    self._fullHeight=height
    self.Root.Size=UDim2.fromOffset(width,self.Minimized and L.Header or height)
    self.Shell.Size=UDim2.fromOffset(width,height)
    if not self._positioned then
        self.Root.Position=UDim2.fromOffset((area.X-width)/2,(area.Y-height)/2)
        self._positioned=true
    else
        local p=self.Root.Position
        self.Root.Position=UDim2.fromOffset(math.clamp(p.X.Scale*area.X+p.X.Offset,0,math.max(0,area.X-width)),
            math.clamp(p.Y.Scale*area.Y+p.Y.Offset,0,math.max(0,area.Y-(self.Minimized and L.Header or height))))
    end
    self.Main.Position=UDim2.fromOffset(self.Compact and 0 or L.Sidebar,0)
    self.Main.Size=UDim2.new(1,self.Compact and 0 or -L.Sidebar,1,0)
    self.Sidebar.Visible=not self.Compact; self.DrawerClose.Visible=false
    self.Menu.Visible=self.Compact
    self.TitleIcon.Position=UDim2.fromOffset(self.Compact and 62 or 22,24)
    self.Title.Position=UDim2.fromOffset(self.Compact and 91 or 54,0)
    local searchWidth=width<450 and 132 or 190
    local mainWidth=width-(self.Compact and 0 or L.Sidebar)
    self.Title.Size=UDim2.fromOffset(math.max(0,mainWidth-66-searchWidth-(self.Compact and 91 or 54)-12),L.Header)
    self.SearchShell.Size=UDim2.fromOffset(searchWidth,38)
    self.Search.PlaceholderText=width<450 and "Search..." or "Search... (Ctrl + K)"
    self.Sidebar.Size=UDim2.new(0,L.Sidebar,1,0)
    self.Footer.Visible=not self.Minimized
    self.Nav.Visible=not self.Minimized
    self.Pages.Visible=not self.Minimized
    self.PillBar.Visible=not self.Minimized
    self.Body.Visible=not self.Minimized
    self.Body.GroupTransparency=self.Minimized and 1 or 0
    self.Body.Position=UDim2.fromOffset(0,L.Header+(self.Minimized and Theme.Motion.SlideDistance or 0))
    for _,tab in ipairs(self.Tabs) do for _,group in ipairs(tab.Groups) do group:_reflow() end end
    task.defer(function() if not self._dead then self:_indicator(false) end end)
end
function Window:SetOpen(value)
    assert(not self._dead,"Window destroyed")
    value=not not value
    if self.IsOpen==value then return end
    self.IsOpen=value; self._transition+=1
    local token=self._transition
    self._drag=nil; self._sliderDrag=nil
    if self._dropdown then self._dropdown:Close() end
    if self._binding then self._binding:_paint(); self._binding=nil end
    self.Search:ReleaseFocus()
    if value then
        self.Root.Visible=true; self.Restore.Visible=false
        self._previousSelection=GuiService.SelectedObject
        animate(self,self.Root,{GroupTransparency=0},Theme.Motion.Open,function()
            if token==self._transition and self.IsOpen and gamepad() and self.ActiveTab and not self.Minimized then
                GuiService.SelectedObject=self.ActiveTab.Button
            end
        end)
    else
        self:_positionBadge()
        local selected=GuiService.SelectedObject
        if selected and selected:IsDescendantOf(self.Root) then
            local previous=self._previousSelection
            GuiService.SelectedObject=previous and previous.Parent and previous or nil
        end
        animate(self,self.Root,{GroupTransparency=1},Theme.Motion.Open,function()
            if token==self._transition and not self.IsOpen then self.Root.Visible=false;self.Restore.Visible=true end
        end)
    end
end
function Window:Open()
    if self._badgeDetached and self._badgePosition then
        local area=self.Safe.AbsoluteSize;local p=self._badgePosition
        self.Root.Position=UDim2.fromOffset(math.clamp(p.X.Offset,0,math.max(0,area.X-self.Root.Size.X.Offset)),
            math.clamp(p.Y.Offset,0,math.max(0,area.Y-self._fullHeight)))
    end
    if self.Minimized then self:SetMinimized(false) end
    self:SetOpen(true)
end
function Window:Close() self:SetOpen(false) end
function Window:SetMinimized(value)
    assert(not self._dead,"Window destroyed")
    value=not not value
    if self.Minimized==value then return end
    self.Minimized=value;self._minimizeTransition=(self._minimizeTransition or 0)+1
    local token=self._minimizeTransition
    if value then self:_positionBadge() else self.Restore.Visible=false;self.Root.Visible=self.IsOpen end
    self._drag=nil;self._sliderDrag=nil
    if self._dropdown then self._dropdown:Close() end
    if self.Compact then self:_drawer(false) end
    local selected=GuiService.SelectedObject
    if value and selected and selected:IsDescendantOf(self.Root) then GuiService.SelectedObject=nil end
    self.Nav.Visible=not value;self.Footer.Visible=not value;self.Indicator.Visible=not value and self.Sidebar.Visible
    self.Pages.Visible=true;self.PillBar.Visible=true;self.Body.Visible=true
    animate(self,self.Body,{Position=UDim2.fromOffset(0,L.Header+(value and Theme.Motion.SlideDistance or 0)),
        GroupTransparency=value and 1 or 0},Theme.Motion.Slide,function()
        if token==self._minimizeTransition and self.Minimized then
            self.Body.Visible=false;self.Pages.Visible=false;self.PillBar.Visible=false
            self.Root.Visible=false;self.Restore.Visible=true
        end
    end)
    -- Top-left anchoring means Size changes cannot move AbsolutePosition.
    -- Do not call _resize here: minimize never lays out a new window position.
    animate(self,self.Root,{Size=UDim2.new(self.Root.Size.X,UDim.new(0,value and L.Header or self._fullHeight))},Theme.Motion.Slide)
    self.MinimizeIcon:Destroy()
    self.MinimizeIcon=icon(self.MinimizeButton,self.Minimized and "plus" or "minus",UDim2.fromOffset(13,13),C.Muted)
end
function Window:_positionBadge()
    if not self._badgeDetached then self._badgePosition=self.Root.Position end
    self.Restore.Position=self._badgePosition or self.Root.Position
end
function Window:SetBadgePosition(position,smooth)
    assert(typeof(position)=="UDim2","Badge position must be UDim2")
    local area=self.Safe.AbsoluteSize;local size=self.Restore.AbsoluteSize
    local x=math.clamp(position.X.Scale*area.X+position.X.Offset,0,math.max(0,area.X-size.X))
    local y=math.clamp(position.Y.Scale*area.Y+position.Y.Offset,0,math.max(0,area.Y-size.Y))
    self._badgePosition=UDim2.fromOffset(x,y);self._badgeDetached=true
    if smooth then animate(self,self.Restore,{Position=self._badgePosition},.06) else self.Restore.Position=self._badgePosition end
end
function Window:Notify(options)
    if self._dead then return end
    if type(options)=="string" then options={Title=self.HubName,Content=options} end
    options=options or {}
    for _,item in ipairs(table.clone(self._toasts)) do
        if options.Id and item.Id==options.Id then item:Dismiss(true) end
    end
    while #self._toasts>=4 do self._toasts[1]:Dismiss(true) end
    local toast=scope(self);toast.Id=options.Id;toast._closing=false
    local duration=math.clamp(tonumber(options.Duration) or 3,0.5,15)
    self._toastOrder=(self._toastOrder or 0)+1
    toast.Slot=frame(self.ToastHost,"ToastSlot",{Size=UDim2.new(1,0,0,74),LayoutOrder=self._toastOrder})
    toast.Card=make("CanvasGroup",toast.Slot,{Name="Toast",Size=UDim2.new(1,0,1,0),Position=UDim2.fromOffset(18,0),BackgroundTransparency=1,GroupTransparency=1})
    round(toast.Card)
    local surface=frame(toast.Card,"Surface",{Position=UDim2.fromOffset(1,1),Size=UDim2.new(1,-2,1,-2),BackgroundTransparency=0,BackgroundColor3=C.Card})
    round(surface);stroke(surface,C.ToggleBorder,.45)
    text(surface,options.Title or self.HubName,{Position=UDim2.fromOffset(12,8),Size=UDim2.new(1,-24,0,21),FontFace=Theme.Fonts.Medium})
    text(surface,options.Content or options.Text or "",{Position=UDim2.fromOffset(12,31),Size=UDim2.new(1,-24,0,32),TextColor3=C.Muted,TextSize=Theme.Text.Small,TextWrapped=true,TextTruncate=Enum.TextTruncate.AtEnd})
    local timer=frame(surface,"Timer",{Position=UDim2.new(0,0,1,-2),Size=UDim2.new(1,0,0,2),BackgroundTransparency=.35,BackgroundColor3=C.SliderFill})
    table.insert(self._toasts,toast)
    function toast:Dismiss(immediate)
        if self._closing or self._dead then return end
        self._closing=true
        local items=self.Window._toasts
        for i,item in ipairs(items) do if item==self then table.remove(items,i);break end end
        local function finish() dispose(self);self.Slot:Destroy() end
        if immediate then finish() else animate(self,self.Card,{Position=UDim2.fromOffset(18,0),GroupTransparency=1},Theme.Motion.Normal,finish) end
    end
    animate(toast,toast.Card,{Position=UDim2.new(),GroupTransparency=0},Theme.Motion.Normal)
    animate(toast,timer,{Size=UDim2.new(0,0,0,2)},duration)
    local thread
    thread=task.delay(duration,function() toast._tasks[coroutine.running()]=nil;if not toast._dead then toast:Dismiss() end end)
    toast._tasks[thread]=true
    return toast
end
function Window:SetSearch(query)
    query=tostring(query or "")
    if self.Search.Text~=query then self.Search.Text=query; return end
    self._query=string.lower(query)
    if self._dropdown then self._dropdown:Close() end
    local first
    for _,tab in ipairs(self.Tabs) do
        local matches=false
        for _,group in ipairs(tab.Groups) do
            local groupMatches=false
            for _,section in ipairs(group.Sections) do
                local entire=contains(tab.Name.." "..group.Name.." "..section.Title,self._query)
                local any=false
                for _,control in ipairs(section.Controls) do
                    local show=entire or contains(control.SearchText,self._query)
                    control.Frame.Visible=show; any=any or show
                end
                section.Frame.Visible=entire or any
                groupMatches=groupMatches or section.Frame.Visible
            end
            group.Matches=groupMatches
            group.Pill.Visible=groupMatches or self._query==""
            matches=matches or groupMatches
        end
        tab.Button.Visible=matches or self._query==""
        if matches and not first then first=tab end
    end
    self.Empty.Visible=self._query~="" and first==nil
    if self.ActiveTab and not self.ActiveTab.Button.Visible and first then self:SelectTab(first) end
    if self.ActiveTab and self.ActiveTab.ActiveGroup and not self.ActiveTab.ActiveGroup.Matches and self._query~="" then
        for _,g in ipairs(self.ActiveTab.Groups) do if g.Matches then self.ActiveTab:SelectSubTab(g);break end end
    end
    self:_indicator(false)
end
function Window:CreateTab(options)
    assert(not self._dead,"Window destroyed")
    options=options or {}
    local tab=setmetatable({Window=self,Name=options.Name or "Tab",Icon=options.Icon or "home",Groups={},Sections={}},Tab)
    tab.Button=button(self.Nav,"Tab_"..tab.Name,{Size=UDim2.new(1,-4,0,48),LayoutOrder=#self.Tabs+1,BackgroundColor3=C.Sidebar})
    round(tab.Button)
    tab.Glow=frame(tab.Button,"ActiveTint",{Size=UDim2.fromScale(1,1),BackgroundColor3=C.Accent,BackgroundTransparency=1})
    round(tab.Glow)
    make("UIGradient",tab.Glow,{Transparency=NumberSequence.new({NumberSequenceKeypoint.new(0,.8),NumberSequenceKeypoint.new(1,1)})})
    tab.IconObject=icon(tab.Button,tab.Icon,UDim2.fromOffset(16,15),C.Dim)
    tab.Label=text(tab.Button,tab.Name,{Position=UDim2.fromOffset(46,0),Size=UDim2.new(1,-54,1,0),TextColor3=C.Muted,FontFace=Theme.Fonts.Medium})
    connect(self,tab.Button.Activated,function() self:SelectTab(tab) end)
    connect(self,tab.Button.MouseEnter,function() if self.ActiveTab~=tab then animate(self,tab.Button,{BackgroundColor3=C.Input}) end end)
    connect(self,tab.Button.MouseLeave,function() if self.ActiveTab~=tab then animate(self,tab.Button,{BackgroundColor3=C.Sidebar}) end end)
    table.insert(self.Tabs,tab)
    tab.DefaultGroup=tab:CreateSubTab({Name=options.DefaultSubTab or tab.Name,Icon=tab.Icon})
    if not self.ActiveTab then self:SelectTab(tab) end
    return tab
end
function Window:SelectTab(target)
    if type(target)=="string" then for _,tab in ipairs(self.Tabs) do if tab.Name==target then target=tab;break end end end
    assert(type(target)=="table" and target.Window==self,"Unknown tab")
    if self._dropdown then self._dropdown:Close() end
    for _,tab in ipairs(self.Tabs) do
        local active=tab==target
        animate(self,tab.Button,{BackgroundColor3=active and C.Hover or C.Sidebar})
        animate(self,tab.Glow,{BackgroundTransparency=active and 0 or 1})
        animate(self,tab.Label,{TextColor3=active and C.Text or C.Muted})
        tint(tab.IconObject,active and C.Accent or C.Dim)
        for _,group in ipairs(tab.Groups) do group.Pill.Parent=active and self.PillBar or tab.PillStorage;group.Page.Visible=false end
    end
    self.ActiveTab=target
    self.Title.Text=target.Name; self.TitleIcon:Destroy()
    self.TitleIcon=icon(self.Header,target.Icon,UDim2.fromOffset(self.Compact and 62 or 22,24),C.Accent,20)
    target:SelectSubTab(target.ActiveGroup or target.DefaultGroup)
    self:_drawer(false); self:_indicator(true)
    local y=target.Button.AbsolutePosition.Y-self.Nav.AbsolutePosition.Y
    if y<0 then self.Nav.CanvasPosition+=Vector2.new(0,y)
    elseif y+48>self.Nav.AbsoluteSize.Y then self.Nav.CanvasPosition+=Vector2.new(0,y+48-self.Nav.AbsoluteSize.Y) end
    if gamepad() then GuiService.SelectedObject=target.Button end
end
function Window:Destroy()
    if self._dead then return end
    local selected=GuiService.SelectedObject
    if selected and selected:IsDescendantOf(self.Gui) then
        local previous=self._previousSelection
        GuiService.SelectedObject=previous and previous.Parent and previous or nil
    end
    local scopes={}; for owner in pairs(self._scopes) do table.insert(scopes,owner) end
    for _,owner in ipairs(scopes) do
        if owner.Kind and owner.Destroy then owner:Destroy() else dispose(owner) end
    end
    dispose(self)
    if self._thumbnailTask then pcall(task.cancel,self._thumbnailTask);self._thumbnailTask=nil end
    if self._subplaceTask then pcall(task.cancel,self._subplaceTask);self._subplaceTask=nil end
    self.Gui:Destroy()
    table.clear(self.Flags);table.clear(self.Controls);table.clear(self.Options);table.clear(self.Toggles);table.clear(self.Tabs)
    table.clear(self._toasts)
end

function Tab:CreateSubTab(options)
    options=options or {}
    local w=self.Window
    if not self.PillStorage then self.PillStorage=frame(w.Gui,"HiddenPills",{Visible=false}) end
    local group=setmetatable({Window=w,Tab=self,Name=options.Name or "Overview",Sections={},Matches=true},Group)
    group.Pill=button(self.PillStorage,"Pill_"..group.Name,{Size=UDim2.fromOffset(math.max(92,44+#group.Name*7),38),BackgroundColor3=C.Window,LayoutOrder=#self.Groups+1})
    round(group.Pill)
    group.PillIcon=icon(group.Pill,options.Icon or self.Icon,UDim2.fromOffset(12,10),C.Muted)
    group.PillText=text(group.Pill,group.Name,{Position=UDim2.fromOffset(38,0),Size=UDim2.new(1,-44,1,0),TextSize=Theme.Text.Small,FontFace=Theme.Fonts.Medium})
    group.Bar=frame(group.Pill,"ActiveBar",{Size=UDim2.new(0,3,1,0),BackgroundTransparency=0,BackgroundColor3=C.Accent})
    group.Page=make("CanvasGroup",w.Pages,{Name="Page_"..self.Name.."_"..group.Name,Size=UDim2.fromScale(1,1),BackgroundTransparency=1,Visible=false})
    group.Scroll=scroll(group.Page,"Cards",{Size=UDim2.fromScale(1,1)})
    group.Left=frame(group.Scroll,"LeftColumn",{Size=UDim2.new(.5,-L.Gap/2-2,0,0),AutomaticSize=Enum.AutomaticSize.Y})
    group.Right=frame(group.Scroll,"RightColumn",{Position=UDim2.new(.5,L.Gap/2,0,0),Size=UDim2.new(.5,-L.Gap/2-2,0,0),AutomaticSize=Enum.AutomaticSize.Y})
    list(group.Left,L.Gap);list(group.Right,L.Gap)
    connect(w,group.Pill.Activated,function() self:SelectSubTab(group) end)
    connect(w,group.Scroll:GetPropertyChangedSignal("AbsoluteSize"),function() group:_reflow() end)
    table.insert(self.Groups,group)
    if w.ActiveTab==self then group.Pill.Parent=w.PillBar end
    return group
end
function Tab:SelectSubTab(target)
    if type(target)=="string" then for _,group in ipairs(self.Groups) do if group.Name==target then target=group;break end end end
    assert(type(target)=="table" and target.Tab==self,"Unknown sub-tab")
    if self.Window._dropdown then self.Window._dropdown:Close() end
    self.ActiveGroup=target
    for _,group in ipairs(self.Groups) do
        local active=group==target
        group.Page.Visible=active and self.Window.ActiveTab==self
        group.Bar.Visible=active
        animate(self.Window,group.Pill,{BackgroundColor3=active and C.Hover or C.Window})
        tint(group.PillIcon,active and C.Accent or C.Muted)
        group.PillText.TextColor3=active and C.Text or C.Muted
    end
    target.Page.GroupTransparency=.65
    animate(self.Window,target.Page,{GroupTransparency=0})
    target:_reflow()
end
function Tab:CreateSection(options) return self.DefaultGroup:CreateSection(options) end
function Group:_reflow()
    local one=self.Window.Compact or self.Scroll.AbsoluteSize.X<L.SingleColumnWidth
    self.Left.Size=UDim2.new(one and 1 or .5,one and -4 or -L.Gap/2-2,0,0)
    self.Right.Visible=not one
    for _,section in ipairs(self.Sections) do section.Frame.Parent=(one or section.Column==1) and self.Left or self.Right end
end
function Group:CreateSection(options)
    options=options or {}
    local column=options.Column or ((#self.Sections%2)+1)
    if column=="Left" then column=1 elseif column=="Right" then column=2 end
    assert(column==1 or column==2,"Column must be 1/2 or Left/Right")
    local section=setmetatable({Group=self,Window=self.Window,Title=options.Title or "Section",Column=column,Controls={}},Section)
    self.Window._order+=1
    section.Frame=frame(column==1 and self.Left or self.Right,"Section_"..section.Title,{BackgroundTransparency=0,BackgroundColor3=C.Card,
        Size=UDim2.new(1,0,0,0),AutomaticSize=Enum.AutomaticSize.Y,LayoutOrder=self.Window._order})
    round(section.Frame);stroke(section.Frame,C.Stroke,.45)
    local head=frame(section.Frame,"Header",{Size=UDim2.new(1,0,0,40),BackgroundColor3=C.CardHeader,BackgroundTransparency=0})
    round(head)
    icon(head,options.Icon or "home",UDim2.fromOffset(13,11),C.Accent)
    text(head,section.Title,{Position=UDim2.fromOffset(42,0),Size=UDim2.new(1,-52,1,0),FontFace=Theme.Fonts.Medium})
    section.Body=frame(section.Frame,"Body",{Position=UDim2.fromOffset(0,40),Size=UDim2.new(1,0,0,0),AutomaticSize=Enum.AutomaticSize.Y})
    pad(section.Body,12);list(section.Body,8)
    table.insert(self.Sections,section); self:_reflow()
    return section
end

function Section:_control(options, kind, height)
    local w=self.Window
    assert(not w._dead,"Window destroyed")
    options=options or {}
    if options.Flag then assert(w.Controls[options.Flag]==nil,"Duplicate flag: "..options.Flag) end
    local control=setmetatable(scope(w),Control)
    control._listeners={}
    control.Kind=kind;control.Section=self;control.Name=options.Name or kind;control.Callback=options.Callback
    control.Flag=options.Flag;control.Disabled=false
    if control.Flag then assert(w.Controls[control.Flag]==nil,"Duplicate flag: "..control.Flag) end
    control.SearchText=control.Name
    control.Frame=frame(self.Body,"Control_"..control.Name,{Size=UDim2.new(1,0,0,height or L.ControlHeight),LayoutOrder=#self.Controls+1})
    control.Label=text(control.Frame,control.Name,{Size=UDim2.new(1,0,0,24)})
    table.insert(self.Controls,control)
    local id=control.Flag or control
    w.Controls[id]=control;control._id=id
    if control.Flag then
        local registry=kind=="Toggle" and w.Toggles or w.Options
        registry[control.Flag]=control
    end
    connect(control,control.Frame.Destroying,function() control:Destroy() end)
    return control
end
function Control:_value(value,silent)
    self.Value=value
    if self.Flag then self.Window.Flags[self.Flag]=value end
    if not silent then self:_changed(value) end
end
function Control:_changed(value)
    if self.Kind~="Keybind" then invoke(self,self.Callback,value) end
    for listener in pairs(self._listeners) do invoke(self,listener,value) end
end
function Control:OnChanged(listener)
    assert(type(listener)=="function","OnChanged expects a function")
    assert(not self._dead,"Control destroyed")
    self._listeners[listener]=true
    local listeners=self._listeners
    return {Disconnect=function() listeners[listener]=nil end}
end
function Control:SetValue(value,silent) return self:Set(value,silent) end
function Control:Get() return self.Value end
function Control:SetDisabled(value)
    self.Disabled=not not value
    self.Label.TextColor3=self.Disabled and C.Dim or C.Text
    for _,object in ipairs(self.Frame:GetDescendants()) do
        if object:IsA("GuiButton") then object.Selectable=not self.Disabled;object.Active=not self.Disabled end
    end
    if self.Kind=="Button" then
        self.Hit.BackgroundColor3=self.Disabled and C.Input or C.Button
        self.Hit.TextColor3=self.Disabled and C.Dim or C.ButtonText
    elseif self.Kind=="Keybind" then self.Hit.TextColor3=self.Disabled and C.Dim or C.Text end
    if self.Disabled and self.Close then self:Close() end
end
function Control:Destroy()
    if self._dead then return end
    if self.Window._dropdown==self then self.Window._dropdown=nil end
    if self.Window._binding==self then self.Window._binding=nil end
    if self.Window._sliderDrag and self.Window._sliderDrag.control==self then self.Window._sliderDrag=nil end
    self.Window.Controls[self._id]=nil
    if self.Flag then
        self.Window.Flags[self.Flag]=nil; self.Window.Options[self.Flag]=nil; self.Window.Toggles[self.Flag]=nil
    end
    table.clear(self._listeners)
    for _,connection in ipairs(self._optionConnections or {}) do connection:Disconnect() end
    for i,c in ipairs(self.Section.Controls) do if c==self then table.remove(self.Section.Controls,i);break end end
    dispose(self); self.Frame:Destroy()
end
function Section:AddLabel(value)
    local options=type(value)=="table" and value or {Name=tostring(value or "Label")}
    local control=self:_control(options,"Label",0)
    control.Frame.AutomaticSize=Enum.AutomaticSize.Y
    control.Label.AutomaticSize=Enum.AutomaticSize.Y;control.Label.Size=UDim2.new(1,0,0,20)
    control.Label.TextWrapped=true;control.Label.TextTruncate=Enum.TextTruncate.None
    function control:Set(value) self.Value=tostring(value);self.Label.Text=self.Value;self.SearchText=self.Value end
    control:Set(options.Text or options.Name)
    return control
end
function Section:AddParagraph(options)
    options=options or {}
    local control=self:_control({Name=options.Title or options.Name or "Info"},"Paragraph",0)
    control.Frame.AutomaticSize=Enum.AutomaticSize.Y;list(control.Frame,4)
    control.Label.LayoutOrder=1;control.Label.FontFace=Theme.Fonts.Medium
    control.Label.AutomaticSize=Enum.AutomaticSize.Y;control.Label.Size=UDim2.new(1,0,0,20);control.Label.TextWrapped=true
    control.Content=text(control.Frame,options.Content or options.Text or "",{Name="Content",Size=UDim2.new(1,0,0,20),AutomaticSize=Enum.AutomaticSize.Y,
        TextWrapped=true,TextTruncate=Enum.TextTruncate.None,TextColor3=C.Muted,TextYAlignment=Enum.TextYAlignment.Top,LayoutOrder=2})
    function control:Set(value)
        if type(value)=="table" then self.Label.Text=value.Title or self.Label.Text; self.Content.Text=value.Content or value.Text or self.Content.Text
        else self.Content.Text=tostring(value) end
        self.SearchText=self.Label.Text.." "..self.Content.Text
    end
    control:Set(options)
    return control
end
function Section:AddToggle(options)
    local control=self:_control(options,"Toggle")
    control.Label.Size=UDim2.new(1,-60,1,0)
    control.Hit=button(control.Frame,"Toggle",{Size=UDim2.fromScale(1,1),BackgroundTransparency=1})
    control.Track=frame(control.Hit,"Track",{AnchorPoint=Vector2.new(1,.5),Position=UDim2.new(1,0,.5,0),Size=UDim2.fromOffset(38,22),BackgroundColor3=C.Hover,BackgroundTransparency=0})
    round(control.Track,100);control.TrackStroke=stroke(control.Track)
    control.Knob=frame(control.Track,"Knob",{Position=UDim2.fromOffset(3,3),Size=UDim2.fromOffset(16,16),BackgroundTransparency=0,BackgroundColor3=C.Muted})
    round(control.Knob,100)
    function control:Set(value,silent)
        value=not not value; local changed=self.Value~=value
        self:_value(value,true)
        animate(self,self.Track,{BackgroundColor3=value and C.ToggleOn or C.Hover})
        animate(self,self.TrackStroke,{Color=value and C.ToggleBorder or C.Stroke})
        animate(self,self.Knob,{Position=UDim2.fromOffset(value and 19 or 3,3),BackgroundColor3=value and C.ToggleKnob or C.Dim})
        if changed and not silent then self:_changed(value) end
    end
    connect(control,control.Hit.Activated,function() if not control.Disabled then control:Set(not control.Value) end end)
    control:Set(options.Default==true,true)
    return control
end
local function finite(value) return type(value)=="number" and value==value and math.abs(value)<math.huge end
function Section:AddSlider(options)
    options=options or {}
    assert(finite(options.Min) and finite(options.Max) and options.Max>options.Min,"Slider needs finite Min < Max")
    local increment=options.Increment or 1
    assert(finite(increment) and increment>0,"Increment must be positive")
    local control=self:_control(options,"Slider",64)
    control.Min=options.Min;control.Max=options.Max;control.Increment=increment
    control.Label.Size=UDim2.new(1,-65,0,24)
    control.Readout=text(control.Frame,"",{Position=UDim2.new(1,-65,0,0),Size=UDim2.fromOffset(65,24),TextXAlignment=Enum.TextXAlignment.Right,TextSize=Theme.Text.Small,TextColor3=C.Muted})
    control.Track=button(control.Frame,"SliderTrack",{Position=UDim2.fromOffset(0,24),Size=UDim2.new(1,0,0,40),BackgroundTransparency=1})
    local rail=frame(control.Track,"Rail",{Position=UDim2.new(0,0,.5,-2),Size=UDim2.new(1,0,0,4),BackgroundColor3=C.Hover,BackgroundTransparency=0})
    round(rail,100)
    control.Fill=frame(rail,"Fill",{Size=UDim2.new(0,0,1,0),BackgroundColor3=C.SliderFill,BackgroundTransparency=0});round(control.Fill,100)
    control.Knob=frame(rail,"Knob",{AnchorPoint=Vector2.new(.5,.5),Position=UDim2.fromScale(0,.5),Size=UDim2.fromOffset(14,14),BackgroundColor3=C.Contrast,BackgroundTransparency=0})
    round(control.Knob,100);stroke(control.Knob,C.SliderFill)
    function control:Set(value,silent)
        assert(finite(value),"Slider value must be finite")
        local steps=math.round((value-self.Min)/self.Increment)
        value=math.clamp(self.Min+steps*self.Increment,self.Min,self.Max)
        local changed=self.Value~=value; self:_value(value,true)
        local alpha=(value-self.Min)/(self.Max-self.Min)
        self.Readout.Text=string.format("%.4f",value):gsub("0+$",""):gsub("%.$","")
        animate(self,self.Fill,{Size=UDim2.new(alpha,0,1,0)},Theme.Motion.Fast)
        animate(self,self.Knob,{Position=UDim2.fromScale(alpha,.5)},Theme.Motion.Fast)
        if changed and not silent then self:_changed(value) end
    end
    local function update(x)
        if control.Disabled or rail.AbsoluteSize.X<=0 then return end
        control:Set(control.Min+math.clamp((x-rail.AbsolutePosition.X)/rail.AbsoluteSize.X,0,1)*(control.Max-control.Min))
    end
    connect(control,control.Track.InputBegan,function(input)
        if control.Disabled then return end
        if input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch then
            control.Window._sliderDrag={control=control,input=input};update(input.Position.X)
        elseif input.KeyCode==Enum.KeyCode.Left or input.KeyCode==Enum.KeyCode.DPadLeft then control:Set(control.Value-increment)
        elseif input.KeyCode==Enum.KeyCode.Right or input.KeyCode==Enum.KeyCode.DPadRight then control:Set(control.Value+increment) end
    end)
    connect(control,UIS.InputChanged,function(input)
        local drag=control.Window._sliderDrag
        if drag and drag.control==control and (input==drag.input or input.UserInputType==Enum.UserInputType.MouseMovement) then update(input.Position.X) end
    end)
    control:Set(options.Default or options.Min,true)
    return control
end
function Section:AddDropdown(options)
    options=options or {}
    local control=self:_control(options,"Dropdown",78)
    control.Options={};control._optionConnections={}
    control.Hit=button(control.Frame,"Dropdown",{Position=UDim2.fromOffset(0,30),Size=UDim2.new(1,0,0,44)})
    round(control.Hit);stroke(control.Hit);hover(control,control.Hit)
    control.Readout=text(control.Hit,"Select...",{Position=UDim2.fromOffset(12,0),Size=UDim2.new(1,-45,1,0),TextSize=Theme.Text.Small})
    icon(control.Hit,"chevron",UDim2.new(1,-28,.5,-9),C.Muted)
    control.Choices=scroll(control.Frame,"Options",{Position=UDim2.fromOffset(0,82),Size=UDim2.new(1,0,0,0),Visible=false,BackgroundColor3=C.Input,BackgroundTransparency=0})
    round(control.Choices);stroke(control.Choices);list(control.Choices,2)
    function control:Close()
        self.Opened=false;self.Choices.Visible=false;self.Frame.Size=UDim2.new(1,0,0,78)
        if self.Window._dropdown==self then self.Window._dropdown=nil end
    end
    function control:Open()
        if self.Disabled or #self.Options==0 then return end
        if self.Window._dropdown and self.Window._dropdown~=self then self.Window._dropdown:Close() end
        self.Window._dropdown=self;self.Opened=true;self.Choices.Visible=true
        local h=math.min(5,#self.Options)*46
        self.Choices.Size=UDim2.new(1,0,0,h);self.Frame.Size=UDim2.new(1,0,0,86+h)
        if gamepad() and self.OptionButtons[1] then GuiService.SelectedObject=self.OptionButtons[1] end
    end
    function control:Set(value,silent)
        local found=false
        for _,option in ipairs(self.Options) do if option==value then found=true;break end end
        assert(found or value==nil,"Dropdown value is not in Options")
        local changed=self.Value~=value;self:_value(value,true)
        self.Readout.Text=value==nil and "Select..." or tostring(value)
        for i,b in ipairs(self.OptionButtons) do b.TextColor3=self.Options[i]==value and C.Accent or C.Muted end
        if changed and not silent then self:_changed(value) end
    end
    function control:SetOptions(values,default)
        assert(type(values)=="table","Options must be an array")
        self:Close()
        for _,connection in ipairs(self._optionConnections) do connection:Disconnect() end
        table.clear(self._optionConnections)
        for _,b in ipairs(self.OptionButtons or {}) do b:Destroy() end
        self.Options={};self.OptionButtons={}
        for i,value in ipairs(values) do
            assert(type(value)=="string" or finite(value),"Options must contain strings or finite numbers")
            assert(table.find(self.Options,value)==nil,"Duplicate dropdown option")
            table.insert(self.Options,value)
            local b=button(self.Choices,"Option_"..i,{Text=tostring(value),TextColor3=C.Muted,FontFace=Theme.Fonts.Regular,TextSize=Theme.Text.Small,
                Size=UDim2.new(1,-4,0,44),LayoutOrder=i})
            round(b);table.insert(self.OptionButtons,b)
            table.insert(self._optionConnections,b.Activated:Connect(function()
                if not self._dead and not self.Disabled then self:Set(value);self:Close();if gamepad() then GuiService.SelectedObject=self.Hit end end
            end))
        end
        local nextValue=default
        if nextValue==nil and table.find(self.Options,self.Value) then nextValue=self.Value end
        self:Set(nextValue,true)
    end
    connect(control,control.Hit.Activated,function() if control.Opened then control:Close() else control:Open() end end)
    connect(control,control.Frame.Destroying,function() for _,connection in ipairs(control._optionConnections) do connection:Disconnect() end end)
    control:SetOptions(options.Options or {},options.Default)
    return control
end
function Section:AddKeybind(options)
    options=options or {}
    local control=self:_control(options,"Keybind")
    control.Label.Size=UDim2.new(1,-98,1,0)
    control.Hit=button(control.Frame,"Keybind",{AnchorPoint=Vector2.new(1,0),Position=UDim2.fromScale(1,0),Size=UDim2.fromOffset(90,44),TextColor3=C.Text,TextSize=Theme.Text.Small,FontFace=Theme.Fonts.Medium})
    round(control.Hit);stroke(control.Hit);hover(control,control.Hit)
    function control:_paint() self.Hit.Text=self.Value and self.Value.Name or "None" end
    function control:Set(value,silent)
        assert(value==nil or (typeof(value)=="EnumItem" and value.EnumType==Enum.KeyCode),"Keybind expects Enum.KeyCode")
        if value==Enum.KeyCode.Unknown then value=nil end
        self:_value(value,true);self:_paint()
        -- Callback fires on the bound key, not when configuring the binding.
        if not silent then invoke(self,options.Changed,value);self:_changed(value) end
    end
    connect(control,control.Hit.Activated,function()
        if control.Disabled then return end
        if control.Window._binding then control.Window._binding:_paint() end
        control.Window._binding=control;control.Hit.Text="Press key"
    end)
    control:Set(options.Default,true)
    return control
end
function Section:AddColorPicker(options)
    options=options or {}
    local control=self:_control(options,"ColorPicker",44)
    control.Label.Size=UDim2.new(1,-48,0,44)
    control.Hue=0;control.Saturation=0;control.Brightness=1
    control.Hit=button(control.Frame,"ColorSwatch",{Position=UDim2.new(1,-36,0,9),Size=UDim2.fromOffset(36,26)})
    round(control.Hit);stroke(control.Hit,C.ButtonBorder)
    control.Pane=frame(control.Frame,"Picker",{Position=UDim2.fromOffset(0,48),Size=UDim2.new(1,0,0,options.Hex==false and 152 or 194),Visible=false})
    control.SV=button(control.Pane,"SaturationValue",{Size=UDim2.new(1,0,0,112),BackgroundColor3=Color3.new(1,1,1)})
    round(control.SV)
    control.SVGradient=make("UIGradient",control.SV,{Color=ColorSequence.new(Color3.new(1,1,1),Color3.new(1,0,0))})
    local shade=frame(control.SV,"ValueShade",{Size=UDim2.fromScale(1,1),BackgroundTransparency=0,BackgroundColor3=Color3.new(0,0,0)})
    round(shade)
    make("UIGradient",shade,{Rotation=90,Transparency=NumberSequence.new(1,0)})
    control.Cursor=frame(control.SV,"Cursor",{AnchorPoint=Vector2.new(.5,.5),Size=UDim2.fromOffset(9,9),ZIndex=3})
    round(control.Cursor,100);stroke(control.Cursor,C.Accent)
    control.HueHit=button(control.Pane,"Hue",{Position=UDim2.fromOffset(0,116),Size=UDim2.new(1,0,0,36),BackgroundTransparency=1})
    local hue=frame(control.HueHit,"Spectrum",{Position=UDim2.fromOffset(0,10),Size=UDim2.new(1,0,0,16),BackgroundTransparency=0,BackgroundColor3=Color3.new(1,1,1)})
    round(hue)
    local keys={};for i=0,6 do table.insert(keys,ColorSequenceKeypoint.new(i/6,Color3.fromHSV(i/6,1,1))) end
    make("UIGradient",hue,{Color=ColorSequence.new(keys)})
    control.HueCursor=frame(hue,"Cursor",{AnchorPoint=Vector2.new(.5,.5),Position=UDim2.fromScale(0,.5),Size=UDim2.fromOffset(5,22),BackgroundTransparency=0,BackgroundColor3=C.Accent})
    round(control.HueCursor,2)
    control.Hex=make("TextBox",control.Pane,{Name="Hex",Position=UDim2.fromOffset(0,156),Size=UDim2.new(1,0,0,34),
        BackgroundColor3=C.Input,BorderSizePixel=0,TextColor3=C.Text,FontFace=Theme.Fonts.Regular,TextSize=Theme.Text.Small,
        ClearTextOnFocus=false,Text="#FFFFFF",Visible=options.Hex~=false})
    round(control.Hex);stroke(control.Hex,C.ButtonBorder)
    control.Hex.SelectionImageObject=control.Hit.SelectionImageObject
    function control:_paintColor()
        self.Hit.BackgroundColor3=self.Value
        self.SVGradient.Color=ColorSequence.new(Color3.new(1,1,1),Color3.fromHSV(self.Hue,1,1))
        self.Cursor.Position=UDim2.fromScale(self.Saturation,1-self.Brightness)
        self.HueCursor.Position=UDim2.fromScale(self.Hue,.5)
        self.Hex.Text="#"..self.Value:ToHex():upper()
    end
    function control:Set(value,silent)
        assert(typeof(value)=="Color3","Color picker expects Color3")
        local changed=self.Value~=value
        local h,s,v=value:ToHSV()
        if s>0 then self.Hue=h end
        self.Saturation=s;self.Brightness=v
        self:_value(value,true);self:_paintColor()
        if changed and not silent then self:_changed(value) end
    end
    function control:Close()
        self.Opened=false;self.Pane.Visible=false;self.Frame.Size=UDim2.new(1,0,0,44);self._colorInput=nil
    end
    function control:Open()
        if self.Disabled then return end
        self.Opened=true;self.Pane.Visible=true;self.Frame.Size=UDim2.new(1,0,0,options.Hex==false and 200 or 242)
    end
    local function update(input,mode)
        if control.Disabled then return end
        if mode=="hue" then
            if hue.AbsoluteSize.X<=0 then return end
            control.Hue=math.clamp((input.Position.X-hue.AbsolutePosition.X)/hue.AbsoluteSize.X,0,1)
        else
            if control.SV.AbsoluteSize.X<=0 or control.SV.AbsoluteSize.Y<=0 then return end
            control.Saturation=math.clamp((input.Position.X-control.SV.AbsolutePosition.X)/control.SV.AbsoluteSize.X,0,1)
            control.Brightness=1-math.clamp((input.Position.Y-control.SV.AbsolutePosition.Y)/control.SV.AbsoluteSize.Y,0,1)
        end
        control:Set(Color3.fromHSV(control.Hue,control.Saturation,control.Brightness))
    end
    local function begin(input,mode)
        if control.Disabled then return end
        if input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch then
            control._colorInput={input=input,mode=mode};update(input,mode)
        elseif input.KeyCode==Enum.KeyCode.Left or input.KeyCode==Enum.KeyCode.DPadLeft then
            if mode=="hue" then control.Hue=(control.Hue-.02)%1 else control.Saturation=math.max(0,control.Saturation-.02) end
            control:Set(Color3.fromHSV(control.Hue,control.Saturation,control.Brightness))
        elseif input.KeyCode==Enum.KeyCode.Right or input.KeyCode==Enum.KeyCode.DPadRight then
            if mode=="hue" then control.Hue=(control.Hue+.02)%1 else control.Saturation=math.min(1,control.Saturation+.02) end
            control:Set(Color3.fromHSV(control.Hue,control.Saturation,control.Brightness))
        elseif mode=="sv" and (input.KeyCode==Enum.KeyCode.Up or input.KeyCode==Enum.KeyCode.DPadUp) then
            control.Brightness=math.min(1,control.Brightness+.02);control:Set(Color3.fromHSV(control.Hue,control.Saturation,control.Brightness))
        elseif mode=="sv" and (input.KeyCode==Enum.KeyCode.Down or input.KeyCode==Enum.KeyCode.DPadDown) then
            control.Brightness=math.max(0,control.Brightness-.02);control:Set(Color3.fromHSV(control.Hue,control.Saturation,control.Brightness))
        end
    end
    connect(control,control.Hit.Activated,function() if control.Opened then control:Close() else control:Open() end end)
    connect(control,control.SV.InputBegan,function(input) begin(input,"sv") end)
    connect(control,control.HueHit.InputBegan,function(input) begin(input,"hue") end)
    connect(control,UIS.InputChanged,function(input)
        local drag=control._colorInput
        if drag and (input==drag.input or input.UserInputType==Enum.UserInputType.MouseMovement) then update(input,drag.mode) end
    end)
    connect(control,UIS.InputEnded,function(input)
        if control._colorInput and (input==control._colorInput.input or input.UserInputType==Enum.UserInputType.MouseButton1) then control._colorInput=nil end
    end)
    connect(control,control.Hex.FocusLost,function()
        local hex=control.Hex.Text:match("^%s*#?(%x%x%x%x%x%x)%s*$")
        if hex then control:Set(Color3.fromHex(hex)) else control:_paintColor() end
    end)
    control:Set(options.Default or C.SliderFill,true)
    return control
end
function Section:AddButton(options)
    options=options or {}
    local control=self:_control(options,"Button")
    control.Label.Visible=false
    control.Hit=button(control.Frame,"Button",{Size=UDim2.fromScale(1,1),BackgroundColor3=C.Button,Text=control.Name,TextColor3=C.ButtonText,FontFace=Theme.Fonts.Medium,TextSize=Theme.Text.Body})
    round(control.Hit);stroke(control.Hit,C.ButtonBorder)
    local function active() if not control.Disabled then animate(control,control.Hit,{BackgroundColor3=C.ButtonHover},Theme.Motion.Fast) end end
    local function inactive() animate(control,control.Hit,{BackgroundColor3=control.Disabled and C.Input or C.Button},Theme.Motion.Fast) end
    connect(control,control.Hit.MouseEnter,active);connect(control,control.Hit.SelectionGained,active)
    connect(control,control.Hit.MouseLeave,inactive);connect(control,control.Hit.SelectionLost,inactive)
    connect(control,control.Hit.Activated,function()
        if control.Disabled or control.Busy then return end
        control.Busy=true
        task.spawn(function()
            local ok,err=pcall(function() if control.Callback then control.Callback() end end)
            control.Busy=false
            if not ok then warn("[HBUI button] "..tostring(err)) end
        end)
    end)
    return control
end

return Library
