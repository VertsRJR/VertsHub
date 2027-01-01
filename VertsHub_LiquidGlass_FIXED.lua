
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local GuiService = game:GetService("GuiService")
local RunService = game:GetService("RunService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local WindUI = (function()
-- Liquid Glass UI library (embedded from ui.lua)

local cloneref = cloneref or function(o) return o end
local function GetService(name)
	return cloneref(game:GetService(name))
end

local Players = GetService("Players")
local RunService = GetService("RunService")
local UserInputService = GetService("UserInputService")
local TweenService = GetService("TweenService")
local HttpService = GetService("HttpService")
local Lighting = GetService("Lighting")
local LocalPlayer = Players.LocalPlayer

local GuiService
pcall(function() GuiService = GetService("GuiService") end)

local WindUI = {
	Version = "1.1.0",
	Name = "LiquidGlass",
	Themes = {},
	ThemeOrder = {},
	Theme = nil,
	CurrentThemeName = "Dark",
	Windows = {},
	Window = nil,
	Options = {},
	Transparency = 0.5,
	Acrylic = false,
	NotificationLower = false,
	Font = "BuilderSans",
	Connections = {},
	Unloaded = false,
}

--------------------------------------------------------------------------
-- 基础工具
--------------------------------------------------------------------------
local function Connect(signal, fn)
	local c = signal:Connect(fn)
	table.insert(WindUI.Connections, c)
	return c
end

local function SafeCall(fn, ...)
	if type(fn) ~= "function" then return end
	local ok, err = pcall(fn, ...)
	if not ok then
		warn("[LiquidGlass] callback error: " .. tostring(err))
	end
	return ok, err
end

local function Find(list, value)
	for i, v in ipairs(list) do
		if v == value then return i end
	end
	return nil
end

local function Clamp01(x)
	if x < 0 then return 0 elseif x > 1 then return 1 end
	return x
end

local function ToColor(c, fallback)
	if typeof(c) == "Color3" then return c end
	if type(c) == "string" then
		local ok, col = pcall(Color3.fromHex, c)
		if ok and col then return col end
	end
	return fallback
end

local function GetInset()
	if GuiService then
		local ok, a = pcall(function() return GuiService:GetGuiInset() end)
		if ok and typeof(a) == "Vector2" then return a end
	end
	return Vector2.new(0, 0)
end

local function MousePos()
	local ok, m = pcall(function() return UserInputService:GetMouseLocation() end)
	if not ok or typeof(m) ~= "Vector2" then return Vector2.new(0, 0) end
	return m - GetInset()
end

local function IsTouch()
	local ok, t = pcall(function()
		return UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
	end)
	return ok and t or false
end

local function IsClick(input)
	return input.UserInputType == Enum.UserInputType.MouseButton1
		or input.UserInputType == Enum.UserInputType.Touch
end

local FontCache = {}
local function GetFont(weight)
	weight = weight or "Medium"
	local key = WindUI.Font .. "/" .. weight
	if FontCache[key] ~= nil then return FontCache[key] or nil end
	local ok, f = pcall(function()
		local w = Enum.FontWeight[weight]
		if WindUI.Font:find("rbxasset") then
			return Font.new(WindUI.Font, w)
		end
		return Font.fromName(WindUI.Font, w)
	end)
	if not ok or not f then
		ok, f = pcall(function()
			return Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight[weight])
		end)
	end
	FontCache[key] = (ok and f) or false
	return FontCache[key] or nil
end

--------------------------------------------------------------------------
-- 弹簧动画引擎 (液态感的核心: 带回弹的连续运动, 可随时改目标不打断速度)
--------------------------------------------------------------------------
local Springs = {}
local SpringHooks = {}

local function Pack(v)
	local t = typeof(v)
	if t == "number" then return { v }, t
	elseif t == "UDim2" then return { v.X.Scale, v.X.Offset, v.Y.Scale, v.Y.Offset }, t
	elseif t == "Color3" then return { v.R, v.G, v.B }, t
	elseif t == "Vector2" then return { v.X, v.Y }, t
	elseif t == "UDim" then return { v.Scale, v.Offset }, t
	end
	return nil, t
end

local function Unpack(a, t)
	if t == "number" then return a[1]
	elseif t == "UDim2" then return UDim2.new(a[1], a[2], a[3], a[4])
	elseif t == "Color3" then return Color3.new(Clamp01(a[1]), Clamp01(a[2]), Clamp01(a[3]))
	elseif t == "Vector2" then return Vector2.new(a[1], a[2])
	elseif t == "UDim" then return UDim.new(a[1], a[2])
	end
end

local function SetProp(obj, prop, value)
	obj[prop] = value
end

-- freq: 振动频率 (越大越快), damp: 阻尼比 (<1 回弹, 1 无回弹)
local function Spring(obj, props, freq, damp)
	if obj == nil then return end
	freq = freq or 4
	damp = damp or 1
	local states = Springs[obj]
	for prop, goal in pairs(props) do
		local g, t = Pack(goal)
		if not g then
			if states then states[prop] = nil end
			obj[prop] = goal
		else
			if not states then
				states = {}
				Springs[obj] = states
			end
			local st = states[prop]
			if not st or st.t ~= t then
				local cur = Pack(obj[prop])
				st = { x = cur or g, v = {}, t = t }
				for i = 1, #g do st.v[i] = 0 end
				states[prop] = st
			end
			st.g = g
			st.f = freq
			st.d = damp
		end
	end
end

-- 立即设置 (同时取消这些属性上的弹簧)
local function Set(obj, props)
	local states = Springs[obj]
	for prop, v in pairs(props) do
		if states then states[prop] = nil end
		obj[prop] = v
	end
end

local function StepSprings(dt)
	if dt > 0.05 then dt = 0.05 end
	for obj, states in pairs(Springs) do
		for prop, st in pairs(states) do
			local w = 6.283185 * st.f
			local k, c = w * w, 2 * st.d * w
			-- 子步长保证 w*h <= 0.5, 高频弹簧也不会数值发散
			local n = math.max(1, math.ceil(dt * 240), math.ceil(dt * w * 2))
			local h = dt / n
			local x, v, g = st.x, st.v, st.g
			local done = true
			for i = 1, #g do
				local xi, vi, gi = x[i], v[i], g[i]
				for _ = 1, n do
					vi = vi + (-k * (xi - gi) - c * vi) * h
					xi = xi + vi * h
				end
				if math.abs(xi - gi) > 1e-3 or math.abs(vi) > 1e-2 then
					done = false
				end
				x[i], v[i] = xi, vi
			end
			local value
			if done then
				value = Unpack(g, st.t)
				states[prop] = nil
			else
				value = Unpack(x, st.t)
			end
			if not pcall(SetProp, obj, prop, value) then
				states[prop] = nil
			end
		end
		local hook = SpringHooks[obj]
		if hook then hook(obj) end
		if next(states) == nil then
			Springs[obj] = nil
		end
	end
end

local function Tween(obj, info, props)
	local states = Springs[obj]
	if states then
		for p in pairs(props) do states[p] = nil end
	end
	if type(info) == "number" then
		info = TweenInfo.new(info, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
	end
	local tw = TweenService:Create(obj, info, props)
	tw:Play()
	return tw
end

--------------------------------------------------------------------------
-- 主题绑定 (属性 -> 主题键 / 函数), 切换主题时全部平滑过渡
--------------------------------------------------------------------------
local Bindings = {}
local ThemeListeners = {}

local function Resolve(key, theme)
	theme = theme or WindUI.Theme
	if type(key) == "function" then return key(theme) end
	return theme[key]
end

local function Bind(inst, map)
	local b = Bindings[inst]
	if not b then
		b = {}
		Bindings[inst] = b
	end
	for prop, key in pairs(map) do
		b[prop] = key
		local v = Resolve(key)
		if v ~= nil then
			if Springs[inst] then Springs[inst][prop] = nil end
			inst[prop] = v
		end
	end
end

-- 让已绑定的属性弹向当前解析值 (用于 hover / 选中 / 主题变化)
local function Restyle(inst, freq, damp)
	local b = Bindings[inst]
	if not b then return end
	local goals = {}
	for prop, key in pairs(b) do
		local v = Resolve(key)
		if v ~= nil then
			if Pack(v) then
				goals[prop] = v
			else
				Set(inst, { [prop] = v })
			end
		end
	end
	Spring(inst, goals, freq or 5, damp or 1)
end

local function ApplyTheme(instant)
	for inst in pairs(Bindings) do
		local alive = true
		if typeof(inst) == "Instance" then
			alive = inst.Parent ~= nil
		end
		if not alive then
			Bindings[inst] = nil
		elseif instant then
			for prop, key in pairs(Bindings[inst]) do
				local v = Resolve(key)
				if v ~= nil then Set(inst, { [prop] = v }) end
			end
		else
			Restyle(inst, 1.8, 1)
		end
	end
	for _, fn in ipairs(ThemeListeners) do
		task.spawn(SafeCall, fn, WindUI.CurrentThemeName)
	end
end

--------------------------------------------------------------------------
-- 实例构造
--------------------------------------------------------------------------
local function Create(class, props, children)
	local inst = Instance.new(class)
	local parent, theme
	if props then
		for k, v in pairs(props) do
			if k == "Parent" then
				parent = v
			elseif k == "Theme" then
				theme = v
			elseif k == "Font" and type(v) == "string" then
				local f = GetFont(v)
				if f then inst.FontFace = f end
			else
				inst[k] = v
			end
		end
	end
	if theme then Bind(inst, theme) end
	if children then
		for _, c in ipairs(children) do c.Parent = inst end
	end
	if parent then inst.Parent = parent end
	return inst
end

local function Corner(r, parent)
	return Create("UICorner", { CornerRadius = typeof(r) == "UDim" and r or UDim.new(0, r or 10), Parent = parent })
end

local function Padding(t, b, l, r, parent)
	return Create("UIPadding", {
		PaddingTop = UDim.new(0, t or 0), PaddingBottom = UDim.new(0, b or 0),
		PaddingLeft = UDim.new(0, l or 0), PaddingRight = UDim.new(0, r or 0),
		Parent = parent,
	})
end

local function List(parent, pad, horizontal, props)
	local p = {
		SortOrder = Enum.SortOrder.LayoutOrder,
		Padding = UDim.new(0, pad or 0),
		FillDirection = horizontal and Enum.FillDirection.Horizontal or Enum.FillDirection.Vertical,
		Parent = parent,
	}
	if props then for k, v in pairs(props) do p[k] = v end end
	return Create("UIListLayout", p)
end

local function NS(points)
	local kps = {}
	for _, p in ipairs(points) do
		table.insert(kps, NumberSequenceKeypoint.new(p[1], p[2]))
	end
	return NumberSequence.new(kps)
end

local function CS(points)
	local kps = {}
	for _, p in ipairs(points) do
		table.insert(kps, ColorSequenceKeypoint.new(p[1], p[2]))
	end
	return ColorSequence.new(kps)
end

local function AccentSequence(theme)
	theme = theme or WindUI.Theme
	return CS({ { 0, theme.Accent }, { 1, theme.Accent2 } })
end

--------------------------------------------------------------------------
-- 图标 (Lucide, 支持 "home" / "lucide-home" / "rbxassetid://..." / 数字 id)
--------------------------------------------------------------------------
local IconMap ={["accessibility"]=10709751939,["activity"]=10709752035,["air-vent"]=10709752131,["airplay"]=10709752254,["alarm-check"]=10709752405,["alarm-clock"]=10709752630,["alarm-clock-off"]=10709752508,["alarm-minus"]=10709752732,["alarm-plus"]=10709752825,["album"]=10709752906,["alert-circle"]=10709752996,["alert-octagon"]=10709753064,["alert-triangle"]=10709753149,["align-center"]=10709753570,["align-center-horizontal"]=10709753272,["align-center-vertical"]=10709753421,["align-end-horizontal"]=10709753692,["align-end-vertical"]=10709753808,["align-horizontal-distribute-center"]=10747779791,["align-horizontal-distribute-end"]=10747784534,["align-horizontal-distribute-start"]=10709754118,["align-horizontal-justify-center"]=10709754204,["align-horizontal-justify-end"]=10709754317,["align-horizontal-justify-start"]=10709754436,["align-horizontal-space-around"]=10709754590,["align-horizontal-space-between"]=10709754749,["align-justify"]=10709759610,["align-left"]=10709759764,["align-right"]=10709759895,["align-start-horizontal"]=10709760051,["align-start-vertical"]=10709760244,["align-vertical-distribute-center"]=10709760351,["align-vertical-distribute-end"]=10709760434,["align-vertical-distribute-start"]=10709760612,["align-vertical-justify-center"]=10709760814,["align-vertical-justify-end"]=10709761003,["align-vertical-justify-start"]=10709761176,["align-vertical-space-around"]=10709761324,["align-vertical-space-between"]=10709761434,["anchor"]=10709761530,["angry"]=10709761629,["annoyed"]=10709761722,["aperture"]=10709761813,["apple"]=10709761889,["archive"]=10709762233,["archive-restore"]=10709762058,["armchair"]=10709762327,["arrow-big-down"]=10747796644,["arrow-big-left"]=10709762574,["arrow-big-right"]=10709762727,["arrow-big-up"]=10709762879,["arrow-down"]=10709767827,["arrow-down-circle"]=10709763034,["arrow-down-left"]=10709767656,["arrow-down-right"]=10709767750,["arrow-left"]=10709768114,["arrow-left-circle"]=10709767936,["arrow-left-right"]=10709768019,["arrow-right"]=10709768347,["arrow-right-circle"]=10709768226,["arrow-up"]=10709768939,["arrow-up-circle"]=10709768432,["arrow-up-down"]=10709768538,["arrow-up-left"]=10709768661,["arrow-up-right"]=10709768787,["asterisk"]=10709769095,["at-sign"]=10709769286,["award"]=10709769406,["axe"]=10709769508,["axis-3d"]=10709769598,["baby"]=10709769732,["backpack"]=10709769841,["baggage-claim"]=10709769935,["banana"]=10709770005,["banknote"]=10709770178,["bar-chart"]=10709773755,["bar-chart-2"]=10709770317,["bar-chart-3"]=10709770431,["bar-chart-4"]=10709770560,["bar-chart-horizontal"]=10709773669,["barcode"]=10747360675,["baseline"]=10709773863,["bath"]=10709773963,["battery"]=10709774640,["battery-charging"]=10709774068,["battery-full"]=10709774206,["battery-low"]=10709774370,["battery-medium"]=10709774513,["beaker"]=10709774756,["bed"]=10709775036,["bed-double"]=10709774864,["bed-single"]=10709774968,["beer"]=10709775167,["bell"]=10709775704,["bell-minus"]=10709775241,["bell-off"]=10709775320,["bell-plus"]=10709775448,["bell-ring"]=10709775560,["bike"]=10709775894,["binary"]=10709776050,["bitcoin"]=10709776126,["bluetooth"]=10709776655,["bluetooth-connected"]=10709776240,["bluetooth-off"]=10709776344,["bluetooth-searching"]=10709776501,["bold"]=10747813908,["bomb"]=10709781460,["bone"]=10709781605,["book"]=10709781824,["book-open"]=10709781717,["bookmark"]=10709782154,["bookmark-minus"]=10709781919,["bookmark-plus"]=10709782044,["bot"]=10709782230,["box"]=10709782497,["box-select"]=10709782342,["boxes"]=10709782582,["briefcase"]=10709782662,["brush"]=10709782758,["bug"]=10709782845,["building"]=10709783051,["building-2"]=10709782939,["bus"]=10709783137,["cake"]=10709783217,["calculator"]=10709783311,["calendar"]=10709789505,["calendar-check"]=10709783474,["calendar-check-2"]=10709783392,["calendar-clock"]=10709783577,["calendar-days"]=10709783673,["calendar-heart"]=10709783835,["calendar-minus"]=10709783959,["calendar-off"]=10709788784,["calendar-plus"]=10709788937,["calendar-range"]=10709789053,["calendar-search"]=10709789200,["calendar-x"]=10709789407,["calendar-x-2"]=10709789329,["camera"]=10709789686,["camera-off"]=10747822677,["car"]=10709789810,["carrot"]=10709789960,["cast"]=10709790097,["charge"]=10709790202,["check"]=10709790644,["check-circle"]=10709790387,["check-circle-2"]=10709790298,["check-square"]=10709790537,["chef-hat"]=10709790757,["cherry"]=10709790875,["chevron-down"]=10709790948,["chevron-first"]=10709791015,["chevron-last"]=10709791130,["chevron-left"]=10709791281,["chevron-right"]=10709791437,["chevron-up"]=10709791523,["chevrons-down"]=10709796864,["chevrons-down-up"]=10709791632,["chevrons-left"]=10709797151,["chevrons-left-right"]=10709797006,["chevrons-right"]=10709797382,["chevrons-right-left"]=10709797274,["chevrons-up"]=10709797622,["chevrons-up-down"]=10709797508,["chrome"]=10709797725,["circle"]=10709798174,["circle-dot"]=10709797837,["circle-ellipsis"]=10709797985,["circle-slashed"]=10709798100,["citrus"]=10709798276,["clapperboard"]=10709798350,["clipboard"]=10709799288,["clipboard-check"]=10709798443,["clipboard-copy"]=10709798574,["clipboard-edit"]=10709798682,["clipboard-list"]=10709798792,["clipboard-signature"]=10709798890,["clipboard-type"]=10709798999,["clipboard-x"]=10709799124,["clock"]=10709805144,["clock-1"]=10709799535,["clock-10"]=10709799718,["clock-11"]=10709799818,["clock-12"]=10709799962,["clock-2"]=10709803876,["clock-3"]=10709803989,["clock-4"]=10709804164,["clock-5"]=10709804291,["clock-6"]=10709804435,["clock-7"]=10709804599,["clock-8"]=10709804784,["clock-9"]=10709804996,["cloud"]=10709806740,["cloud-cog"]=10709805262,["cloud-drizzle"]=10709805371,["cloud-fog"]=10709805477,["cloud-hail"]=10709805596,["cloud-lightning"]=10709805727,["cloud-moon"]=10709805942,["cloud-moon-rain"]=10709805838,["cloud-off"]=10709806060,["cloud-rain"]=10709806277,["cloud-rain-wind"]=10709806166,["cloud-snow"]=10709806374,["cloud-sun"]=10709806631,["cloud-sun-rain"]=10709806475,["cloudy"]=10709806859,["clover"]=10709806995,["code"]=10709810463,["code-2"]=10709807111,["codepen"]=10709810534,["codesandbox"]=10709810676,["coffee"]=10709810814,["cog"]=10709810948,["coins"]=10709811110,["columns"]=10709811261,["command"]=10709811365,["compass"]=10709811445,["component"]=10709811595,["concierge-bell"]=10709811706,["connection"]=10747361219,["contact"]=10709811834,["contrast"]=10709811939,["cookie"]=10709812067,["copy"]=10709812159,["copyleft"]=10709812251,["copyright"]=10709812311,["corner-down-left"]=10709812396,["corner-down-right"]=10709812485,["corner-left-down"]=10709812632,["corner-left-up"]=10709812784,["corner-right-down"]=10709812939,["corner-right-up"]=10709813094,["corner-up-left"]=10709813185,["corner-up-right"]=10709813281,["cpu"]=10709813383,["croissant"]=10709818125,["crop"]=10709818245,["cross"]=10709818399,["crosshair"]=10709818534,["crown"]=10709818626,["cup-soda"]=10709818763,["curly-braces"]=10709818847,["currency"]=10709818931,["database"]=10709818996,["delete"]=10709819059,["diamond"]=10709819149,["dice-1"]=10709819266,["dice-2"]=10709819361,["dice-3"]=10709819508,["dice-4"]=10709819670,["dice-5"]=10709819801,["dice-6"]=10709819896,["dices"]=10723343321,["diff"]=10723343416,["disc"]=10723343537,["divide"]=10723343805,["divide-circle"]=10723343636,["divide-square"]=10723343737,["dollar-sign"]=10723343958,["download"]=10723344270,["download-cloud"]=10723344088,["droplet"]=10723344432,["droplets"]=10734883356,["drumstick"]=10723344737,["edit"]=10734883598,["edit-2"]=10723344885,["edit-3"]=10723345088,["egg"]=10723345518,["egg-fried"]=10723345347,["electricity"]=10723345749,["electricity-off"]=10723345643,["equal"]=10723345990,["equal-not"]=10723345866,["eraser"]=10723346158,["euro"]=10723346372,["expand"]=10723346553,["external-link"]=10723346684,["eye"]=10723346959,["eye-off"]=10723346871,["factory"]=10723347051,["fan"]=10723354359,["fast-forward"]=10723354521,["feather"]=10723354671,["figma"]=10723354801,["file"]=10723374641,["file-archive"]=10723354921,["file-audio"]=10723355148,["file-audio-2"]=10723355026,["file-axis-3d"]=10723355272,["file-badge"]=10723355622,["file-badge-2"]=10723355451,["file-bar-chart"]=10723355887,["file-bar-chart-2"]=10723355746,["file-box"]=10723355989,["file-check"]=10723356210,["file-check-2"]=10723356100,["file-clock"]=10723356329,["file-code"]=10723356507,["file-cog"]=10723356830,["file-cog-2"]=10723356676,["file-diff"]=10723357039,["file-digit"]=10723357151,["file-down"]=10723357322,["file-edit"]=10723357495,["file-heart"]=10723357637,["file-image"]=10723357790,["file-input"]=10723357933,["file-json"]=10723364435,["file-json-2"]=10723364361,["file-key"]=10723364605,["file-key-2"]=10723364515,["file-line-chart"]=10723364725,["file-lock"]=10723364957,["file-lock-2"]=10723364861,["file-minus"]=10723365254,["file-minus-2"]=10723365086,["file-output"]=10723365457,["file-pie-chart"]=10723365598,["file-plus"]=10723365877,["file-plus-2"]=10723365766,["file-question"]=10723365987,["file-scan"]=10723366167,["file-search"]=10723366550,["file-search-2"]=10723366340,["file-signature"]=10723366741,["file-spreadsheet"]=10723366962,["file-symlink"]=10723367098,["file-terminal"]=10723367244,["file-text"]=10723367380,["file-type"]=10723367606,["file-type-2"]=10723367509,["file-up"]=10723367734,["file-video"]=10723373884,["file-video-2"]=10723367834,["file-volume"]=10723374172,["file-volume-2"]=10723374030,["file-warning"]=10723374276,["file-x"]=10723374544,["file-x-2"]=10723374378,["files"]=10723374759,["film"]=10723374981,["filter"]=10723375128,["fingerprint"]=10723375250,["flag"]=10723375890,["flag-off"]=10723375443,["flag-triangle-left"]=10723375608,["flag-triangle-right"]=10723375727,["flame"]=10723376114,["flashlight"]=10723376471,["flashlight-off"]=10723376365,["flask-conical"]=10734883986,["flask-round"]=10723376614,["flip-horizontal"]=10723376884,["flip-horizontal-2"]=10723376745,["flip-vertical"]=10723377138,["flip-vertical-2"]=10723377026,["flower"]=10747830374,["flower-2"]=10723377305,["focus"]=10723377537,["folder"]=10723387563,["folder-archive"]=10723384478,["folder-check"]=10723384605,["folder-clock"]=10723384731,["folder-closed"]=10723384893,["folder-cog"]=10723385213,["folder-cog-2"]=10723385036,["folder-down"]=10723385338,["folder-edit"]=10723385445,["folder-heart"]=10723385545,["folder-input"]=10723385721,["folder-key"]=10723385848,["folder-lock"]=10723386005,["folder-minus"]=10723386127,["folder-open"]=10723386277,["folder-output"]=10723386386,["folder-plus"]=10723386531,["folder-search"]=10723386787,["folder-search-2"]=10723386674,["folder-symlink"]=10723386930,["folder-tree"]=10723387085,["folder-up"]=10723387265,["folder-x"]=10723387448,["folders"]=10723387721,["form-input"]=10723387841,["forward"]=10723388016,["frame"]=10723394389,["framer"]=10723394565,["frown"]=10723394681,["fuel"]=10723394846,["function-square"]=10723395041,["gamepad"]=10723395457,["gamepad-2"]=10723395215,["gauge"]=10723395708,["gavel"]=10723395896,["gem"]=10723396000,["ghost"]=10723396107,["gift"]=10723396402,["gift-card"]=10723396225,["git-branch"]=10723396676,["git-branch-plus"]=10723396542,["git-commit"]=10723396812,["git-compare"]=10723396954,["git-fork"]=10723397049,["git-merge"]=10723397165,["git-pull-request"]=10723397431,["git-pull-request-closed"]=10723397268,["git-pull-request-draft"]=10734884302,["glass"]=10723397788,["glass-2"]=10723397529,["glass-water"]=10723397678,["glasses"]=10723397895,["globe"]=10723404337,["globe-2"]=10723398002,["grab"]=10723404472,["graduation-cap"]=10723404691,["grape"]=10723404822,["grid"]=10723404936,["grip-horizontal"]=10723405089,["grip-vertical"]=10723405236,["hammer"]=10723405360,["hand"]=10723405649,["hand-metal"]=10723405508,["hard-drive"]=10723405749,["hard-hat"]=10723405859,["hash"]=10723405975,["haze"]=10723406078,["headphones"]=10723406165,["heart"]=10723406885,["heart-crack"]=10723406299,["heart-handshake"]=10723406480,["heart-off"]=10723406662,["heart-pulse"]=10723406795,["help-circle"]=10723406988,["hexagon"]=10723407092,["highlighter"]=10723407192,["history"]=10723407335,["home"]=10723407389,["hourglass"]=10723407498,["ice-cream"]=10723414308,["image"]=10723415040,["image-minus"]=10723414487,["image-off"]=10723414677,["image-plus"]=10723414827,["import"]=10723415205,["inbox"]=10723415335,["indent"]=10723415494,["indian-rupee"]=10723415642,["infinity"]=10723415766,["info"]=10723415903,["inspect"]=10723416057,["italic"]=10723416195,["japanese-yen"]=10723416363,["joystick"]=10723416527,["key"]=10723416652,["keyboard"]=10723416765,["lamp"]=10723417513,["lamp-ceiling"]=10723416922,["lamp-desk"]=10723417016,["lamp-floor"]=10723417131,["lamp-wall-down"]=10723417240,["lamp-wall-up"]=10723417356,["landmark"]=10723417608,["languages"]=10723417703,["laptop"]=10723423881,["laptop-2"]=10723417797,["lasso"]=10723424235,["lasso-select"]=10723424058,["laugh"]=10723424372,["layers"]=10723424505,["layout"]=10723425376,["layout-dashboard"]=10723424646,["layout-grid"]=10723424838,["layout-list"]=10723424963,["layout-template"]=10723425187,["leaf"]=10723425539,["library"]=10723425615,["life-buoy"]=10723425685,["lightbulb"]=10723425852,["lightbulb-off"]=10723425762,["line-chart"]=10723426393,["link"]=10723426722,["link-2"]=10723426595,["link-2-off"]=10723426513,["list"]=10723433811,["list-checks"]=10734884548,["list-end"]=10723426886,["list-minus"]=10723426986,["list-music"]=10723427081,["list-ordered"]=10723427199,["list-plus"]=10723427334,["list-start"]=10723427494,["list-video"]=10723427619,["list-x"]=10723433655,["loader"]=10723434070,["loader-2"]=10723433935,["locate"]=10723434557,["locate-fixed"]=10723434236,["locate-off"]=10723434379,["lock"]=10723434711,["log-in"]=10723434830,["log-out"]=10723434906,["luggage"]=10723434993,["magnet"]=10723435069,["mail"]=10734885430,["mail-check"]=10723435182,["mail-minus"]=10723435261,["mail-open"]=10723435342,["mail-plus"]=10723435443,["mail-question"]=10723435515,["mail-search"]=10734884739,["mail-warning"]=10734885015,["mail-x"]=10734885247,["mails"]=10734885614,["map"]=10734886202,["map-pin"]=10734886004,["map-pin-off"]=10734885803,["maximize"]=10734886735,["maximize-2"]=10734886496,["medal"]=10734887072,["megaphone"]=10734887454,["megaphone-off"]=10734887311,["meh"]=10734887603,["menu"]=10734887784,["message-circle"]=10734888000,["message-square"]=10734888228,["mic"]=10734888864,["mic-2"]=10734888430,["mic-off"]=10734888646,["microscope"]=10734889106,["microwave"]=10734895076,["milestone"]=10734895310,["minimize"]=10734895698,["minimize-2"]=10734895530,["minus"]=10734896206,["minus-circle"]=10734895856,["minus-square"]=10734896029,["monitor"]=10734896881,["monitor-off"]=10734896360,["monitor-speaker"]=10734896512,["moon"]=10734897102,["more-horizontal"]=10734897250,["more-vertical"]=10734897387,["mountain"]=10734897956,["mountain-snow"]=10734897665,["mouse"]=10734898592,["mouse-pointer"]=10734898476,["mouse-pointer-2"]=10734898194,["mouse-pointer-click"]=10734898355,["move"]=10734900011,["move-3d"]=10734898756,["move-diagonal"]=10734899164,["move-diagonal-2"]=10734898934,["move-horizontal"]=10734899414,["move-vertical"]=10734899821,["music"]=10734905958,["music-2"]=10734900215,["music-3"]=10734905665,["music-4"]=10734905823,["navigation"]=10734906744,["navigation-2"]=10734906332,["navigation-2-off"]=10734906144,["navigation-off"]=10734906580,["network"]=10734906975,["newspaper"]=10734907168,["octagon"]=10734907361,["option"]=10734907649,["outdent"]=10734907933,["package"]=10734909540,["package-2"]=10734908151,["package-check"]=10734908384,["package-minus"]=10734908626,["package-open"]=10734908793,["package-plus"]=10734909016,["package-search"]=10734909196,["package-x"]=10734909375,["paint-bucket"]=10734909847,["paintbrush"]=10734910187,["paintbrush-2"]=10734910030,["palette"]=10734910430,["palmtree"]=10734910680,["paperclip"]=10734910927,["party-popper"]=10734918735,["pause"]=10734919336,["pause-circle"]=10735024209,["pause-octagon"]=10734919143,["pen-tool"]=10734919503,["pencil"]=10734919691,["percent"]=10734919919,["person-standing"]=10734920149,["phone"]=10734921524,["phone-call"]=10734920305,["phone-forwarded"]=10734920508,["phone-incoming"]=10734920694,["phone-missed"]=10734920845,["phone-off"]=10734921077,["phone-outgoing"]=10734921288,["pie-chart"]=10734921727,["piggy-bank"]=10734921935,["pin"]=10734922324,["pin-off"]=10734922180,["pipette"]=10734922497,["pizza"]=10734922774,["plane"]=10734922971,["play"]=10734923549,["play-circle"]=10734923214,["plus"]=10734924532,["plus-circle"]=10734923868,["plus-square"]=10734924219,["podcast"]=10734929553,["pointer"]=10734929723,["pound-sterling"]=10734929981,["power"]=10734930466,["power-off"]=10734930257,["printer"]=10734930632,["puzzle"]=10734930886,["quote"]=10734931234,["radio"]=10734931596,["radio-receiver"]=10734931402,["rectangle-horizontal"]=10734931777,["rectangle-vertical"]=10734932081,["recycle"]=10734932295,["redo"]=10734932822,["redo-2"]=10734932586,["refresh-ccw"]=10734933056,["refresh-cw"]=10734933222,["refrigerator"]=10734933465,["regex"]=10734933655,["repeat"]=10734933966,["repeat-1"]=10734933826,["reply"]=10734934252,["reply-all"]=10734934132,["rewind"]=10734934347,["rocket"]=10734934585,["rocking-chair"]=10734939942,["rotate-3d"]=10734940107,["rotate-ccw"]=10734940376,["rotate-cw"]=10734940654,["rss"]=10734940825,["ruler"]=10734941018,["russian-ruble"]=10734941199,["sailboat"]=10734941354,["save"]=10734941499,["scale"]=10734941912,["scale-3d"]=10734941739,["scaling"]=10734942072,["scan"]=10734942565,["scan-face"]=10734942198,["scan-line"]=10734942351,["scissors"]=10734942778,["screen-share"]=10734943193,["screen-share-off"]=10734942967,["scroll"]=10734943448,["search"]=10734943674,["send"]=10734943902,["separator-horizontal"]=10734944115,["separator-vertical"]=10734944326,["server"]=10734949856,["server-cog"]=10734944444,["server-crash"]=10734944554,["server-off"]=10734944668,["settings"]=10734950309,["settings-2"]=10734950020,["share"]=10734950813,["share-2"]=10734950553,["sheet"]=10734951038,["shield"]=10734951847,["shield-alert"]=10734951173,["shield-check"]=10734951367,["shield-close"]=10734951535,["shield-off"]=10734951684,["shirt"]=10734952036,["shopping-bag"]=10734952273,["shopping-cart"]=10734952479,["shovel"]=10734952773,["shower-head"]=10734952942,["shrink"]=10734953073,["shrub"]=10734953241,["shuffle"]=10734953451,["sidebar"]=10734954301,["sidebar-close"]=10734953715,["sidebar-open"]=10734954000,["sigma"]=10734954538,["signal"]=10734961133,["signal-high"]=10734954807,["signal-low"]=10734955080,["signal-medium"]=10734955336,["signal-zero"]=10734960878,["siren"]=10734961284,["skip-back"]=10734961526,["skip-forward"]=10734961809,["skull"]=10734962068,["slack"]=10734962339,["slash"]=10734962600,["slice"]=10734963024,["sliders"]=10734963400,["sliders-horizontal"]=10734963191,["smartphone"]=10734963940,["smartphone-charging"]=10734963671,["smile"]=10734964441,["smile-plus"]=10734964188,["snowflake"]=10734964600,["sofa"]=10734964852,["sort-asc"]=10734965115,["sort-desc"]=10734965287,["speaker"]=10734965419,["sprout"]=10734965572,["square"]=10734965702,["star"]=10734966248,["star-half"]=10734965897,["star-off"]=10734966097,["stethoscope"]=10734966384,["sticker"]=10734972234,["sticky-note"]=10734972463,["stop-circle"]=10734972621,["stretch-horizontal"]=10734972862,["stretch-vertical"]=10734973130,["strikethrough"]=10734973290,["subscript"]=10734973457,["sun"]=10734974297,["sun-dim"]=10734973645,["sun-medium"]=10734973778,["sun-moon"]=10734973999,["sun-snow"]=10734974130,["sunrise"]=10734974522,["sunset"]=10734974689,["superscript"]=10734974850,["swiss-franc"]=10734975024,["switch-camera"]=10734975214,["sword"]=10734975486,["swords"]=10734975692,["syringe"]=10734975932,["table"]=10734976230,["table-2"]=10734976097,["tablet"]=10734976394,["tag"]=10734976528,["tags"]=10734976739,["target"]=10734977012,["tent"]=10734981750,["terminal"]=10734982144,["terminal-square"]=10734981995,["text-cursor"]=10734982395,["text-cursor-input"]=10734982297,["thermometer"]=10734983134,["thermometer-snowflake"]=10734982571,["thermometer-sun"]=10734982771,["thumbs-down"]=10734983359,["thumbs-up"]=10734983629,["ticket"]=10734983868,["timer"]=10734984606,["timer-off"]=10734984138,["timer-reset"]=10734984355,["toggle-left"]=10734984834,["toggle-right"]=10734985040,["tornado"]=10734985247,["toy-brick"]=10747361919,["train"]=10747362105,["trash"]=10747362393,["trash-2"]=10747362241,["tree-deciduous"]=10747362534,["tree-pine"]=10747362748,["trees"]=10747363016,["trending-down"]=10747363205,["trending-up"]=10747363465,["triangle"]=10747363621,["trophy"]=10747363809,["truck"]=10747364031,["tv"]=10747364593,["tv-2"]=10747364302,["type"]=10747364761,["umbrella"]=10747364971,["underline"]=10747365191,["undo"]=10747365484,["undo-2"]=10747365359,["unlink"]=10747365771,["unlink-2"]=10747397871,["unlock"]=10747366027,["upload"]=10747366434,["upload-cloud"]=10747366266,["usb"]=10747366606,["user"]=10747373176,["user-check"]=10747371901,["user-cog"]=10747372167,["user-minus"]=10747372346,["user-plus"]=10747372702,["user-x"]=10747372992,["users"]=10747373426,["utensils"]=10747373821,["utensils-crossed"]=10747373629,["venetian-mask"]=10747374003,["verified"]=10747374131,["vibrate"]=10747374489,["vibrate-off"]=10747374269,["video"]=10747374938,["video-off"]=10747374721,["view"]=10747375132,["voicemail"]=10747375281,["volume"]=10747376008,["volume-1"]=10747375450,["volume-2"]=10747375679,["volume-x"]=10747375880,["wallet"]=10747376205,["wand"]=10747376565,["wand-2"]=10747376349,["watch"]=10747376722,["waves"]=10747376931,["webcam"]=10747381992,["wifi"]=10747382504,["wifi-off"]=10747382268,["wind"]=10747382750,["wrap-text"]=10747383065,["wrench"]=10747383470,["x"]=10747384394,["x-circle"]=10747383819,["x-octagon"]=10747384037,["x-square"]=10747384217,["zoom-in"]=10747384552,["zoom-out"]=10747384679}

local function GetIcon(icon)
	if icon == nil or icon == "" then return nil end
	if type(icon) == "number" then return "rbxassetid://" .. icon end
	if type(icon) ~= "string" then return nil end
	if icon:find("^rbxasset") or icon:find("^rbxthumb") or icon:find("^http") then return icon end
	if tonumber(icon) then return "rbxassetid://" .. icon end
	local name = icon:gsub("^lucide[%-:]", ""):gsub("^geist:", ""):lower()
	local id = IconMap[name]
	if id then return "rbxassetid://" .. id end
	return nil
end
WindUI.GetIcon = GetIcon

function WindUI:AddIcons(map)
	for k, v in pairs(map or {}) do
		IconMap[tostring(k):lower()] = tonumber(tostring(v):match("%d+"))
	end
end

--------------------------------------------------------------------------
-- 主题 (17 套)
--------------------------------------------------------------------------
local function RGB(r, g, b) return Color3.fromRGB(r, g, b) end
local WHITE, BLACK = RGB(255, 255, 255), RGB(0, 0, 0)

local function Mix(a, b, t)
	return Color3.new(a.R + (b.R - a.R) * t, a.G + (b.G - a.G) * t, a.B + (b.B - a.B) * t)
end

local DarkBase = {
	Dark = true,
	GlassT = 0.12, Panel = WHITE, PanelT = 0.95,
	Element = WHITE, ElementT = 0.94, HoverDelta = 0.04,
	Stroke = WHITE, StrokeT = 0.28, ElementStrokeT = 0.76,
	Text = RGB(240, 242, 248), SubText = RGB(162, 168, 186), Placeholder = RGB(122, 128, 146),
	Field = BLACK, FieldT = 0.72, Shadow = BLACK, ShadowT = 0.28,
	Track = WHITE, TrackT = 0.86, SheenT = 0.9, NoiseT = 0.96,
	Backdrop = BLACK, BackdropT = 0.42,
	Success = RGB(48, 209, 148), Warning = RGB(255, 196, 58), Error = RGB(242, 85, 96),
	-- 主题色只点缀小部件; 大面积 (选中项 / 激活卡片) 用很淡的染色
	InnerT = 0.55, IndicatorT = 0.9, ActiveT = 0.92, SelectT = 0.86,
	GlassShade = RGB(184, 188, 206),
	-- 环境光: 玻璃左上角 / 右下角透出的主题色强度 (透明度, 越小越浓)
	GlowT = 0.85, GlowT2 = 0.91,
	-- 中性色向主题色偏移的比例 (文字 / 次级文字 / 描边 / 卡片底)
	TintText = 0.04, TintSub = 0.12, TintStroke = 0.16, TintFill = 0.1,
}

local LightBase = {
	Dark = false,
	GlassT = 0.1, Panel = WHITE, PanelT = 0.42,
	Element = WHITE, ElementT = 0.22, HoverDelta = 0.1,
	Stroke = WHITE, StrokeT = 0.05, ElementStrokeT = 0.3,
	Text = RGB(24, 26, 36), SubText = RGB(84, 90, 108), Placeholder = RGB(128, 134, 152),
	Field = BLACK, FieldT = 0.94, Shadow = BLACK, ShadowT = 0.72,
	Track = BLACK, TrackT = 0.88, SheenT = 0.55, NoiseT = 0.97,
	Backdrop = BLACK, BackdropT = 0.65,
	Success = RGB(14, 164, 114), Warning = RGB(212, 122, 8), Error = RGB(220, 48, 62),
	InnerT = 0.88, IndicatorT = 0.1, ActiveT = 0.92, SelectT = 0.88,
	GlassShade = RGB(232, 235, 244),
	GlowT = 0.88, GlowT2 = 0.93,
	-- 浅色主题的描边 / 卡片保持纯白, 只给文字带一点色调
	TintText = 0.06, TintSub = 0.08, TintStroke = 0, TintFill = 0,
}

-- 实心主题色上的文字: 白字对比度够用 (>= 3.4) 时优先白字, 否则按 WCAG 对比度取更高者
local ON_DARK = RGB(20, 22, 28)
local function Luminance(c)
	local function lin(v)
		if v <= 0.03928 then return v / 12.92 end
		return ((v + 0.055) / 1.055) ^ 2.4
	end
	return 0.2126 * lin(c.R) + 0.7152 * lin(c.G) + 0.0722 * lin(c.B)
end
local function AutoOnAccent(c)
	local l = Luminance(c)
	local vsWhite = 1.05 / (l + 0.05)
	local vsDark = (l + 0.05) / (Luminance(ON_DARK) + 0.05)
	if vsWhite >= 3.4 or vsWhite >= vsDark then return WHITE end
	return ON_DARK
end

local function MakeTheme(name, base, over)
	local t = {}
	for k, v in pairs(base) do t[k] = v end
	for k, v in pairs(over) do t[k] = v end
	t.Name = name
	if t.OnAccent == nil then t.OnAccent = AutoOnAccent(t.Accent) end
	-- 带色调的中性色: 没有被主题显式指定的灰阶统一向主题色偏一点, 整体更协调
	local function tint(key, amount)
		if over[key] == nil and amount and amount > 0 then
			t[key] = Mix(base[key], t.Accent, amount)
		end
	end
	tint("Text", t.TintText)
	tint("SubText", t.TintSub)
	tint("Placeholder", t.TintSub)
	tint("Stroke", t.TintStroke)
	tint("Element", t.TintFill)
	tint("Panel", t.TintFill)
	tint("Track", t.TintFill)
	return t
end

local function RegisterTheme(t)
	if not WindUI.Themes[t.Name] then
		table.insert(WindUI.ThemeOrder, t.Name)
	end
	WindUI.Themes[t.Name] = t
end

-- 配色原则: 渐变两端取色相相邻 (约 30~45 度) 的两色; 深色底是带明显主题色调的深色 (不是死灰),
-- 再叠一层环境光; 深色主题用偏亮的主题色, 浅色主题用更深一档的主题色以保证对比度
for _, def in ipairs({
	{ "Dark",     DarkBase,  { Accent = RGB(10, 132, 255),  Accent2 = RGB(116, 98, 250),  Glass = RGB(13, 16, 25) } },
	{ "Midnight", DarkBase,  { Accent = RGB(124, 134, 255), Accent2 = RGB(178, 132, 255), Glass = RGB(10, 11, 27) } },
	{ "Aurora",   DarkBase,  { Accent = RGB(52, 222, 182),  Accent2 = RGB(66, 178, 255),  Glass = RGB(8, 19, 24) } },
	{ "Sakura",   DarkBase,  { Accent = RGB(255, 140, 182), Accent2 = RGB(236, 122, 238), Glass = RGB(25, 15, 22) } },
	{ "Ocean",    DarkBase,  { Accent = RGB(56, 190, 250),  Accent2 = RGB(52, 122, 255),  Glass = RGB(8, 17, 30) } },
	{ "Sunset",   DarkBase,  { Accent = RGB(255, 150, 72),  Accent2 = RGB(255, 96, 122),  Glass = RGB(25, 15, 16) } },
	{ "Emerald",  DarkBase,  { Accent = RGB(46, 214, 142),  Accent2 = RGB(32, 202, 184),  Glass = RGB(9, 21, 17) } },
	{ "Amethyst", DarkBase,  { Accent = RGB(186, 128, 255), Accent2 = RGB(238, 118, 246), Glass = RGB(19, 13, 30) } },
	{ "Crimson",  DarkBase,  { Accent = RGB(242, 62, 92),   Accent2 = RGB(248, 98, 84),  Glass = RGB(25, 12, 16) } },
	{ "Gold",     DarkBase,  { Accent = RGB(250, 196, 58),  Accent2 = RGB(255, 152, 62),  Glass = RGB(22, 18, 10) } },
	{ "Cyber",    DarkBase,  { Accent = RGB(32, 220, 240),  Accent2 = RGB(188, 122, 255), Glass = RGB(10, 11, 25) } },
	{ "Mint",     DarkBase,  { Accent = RGB(120, 236, 190), Accent2 = RGB(102, 226, 226), Glass = RGB(10, 21, 20) } },
	{ "Graphite", DarkBase,  { Accent = RGB(232, 234, 240), Accent2 = RGB(160, 164, 176), Glass = RGB(18, 18, 21) } },
	{ "Light",    LightBase, { Accent = RGB(0, 122, 255),   Accent2 = RGB(98, 90, 232),   Glass = RGB(242, 244, 250) } },
	{ "Pearl",    LightBase, { Accent = RGB(212, 82, 118),  Accent2 = RGB(222, 108, 84),  Glass = RGB(250, 244, 243) } },
	{ "Arctic",   LightBase, { Accent = RGB(6, 146, 186),   Accent2 = RGB(40, 102, 236),  Glass = RGB(238, 246, 250) } },
	{ "Lavender", LightBase, { Accent = RGB(124, 58, 237),  Accent2 = RGB(170, 62, 226),  Glass = RGB(245, 242, 253) } },
}) do
	RegisterTheme(MakeTheme(def[1], def[2], def[3]))
end
WindUI.Theme = WindUI.Themes.Dark

-- 玻璃底色透明度: 主题基准 + 用户滑块 + 模糊开启时更通透
local function GlassT(th)
	local t = th.GlassT + (WindUI.Transparency - 0.5) * 0.6 + (WindUI.Acrylic and 0.14 or 0)
	return math.clamp(t, 0, 0.93)
end

function WindUI:SetTheme(name)
	local th = self.Themes[name]
	if not th then return false end
	self.Theme = th
	self.CurrentThemeName = name
	ApplyTheme(false)
	return true
end

function WindUI:GetThemes()
	return self.Themes
end

function WindUI:GetCurrentTheme()
	return self.CurrentThemeName
end

function WindUI:OnThemeChange(fn)
	table.insert(ThemeListeners, fn)
end

-- 兼容 WindUI 主题格式: { Name, Accent, Background, Outline, Text, Placeholder, Button, Icon }
function WindUI:AddTheme(t)
	assert(type(t) == "table" and t.Name, "AddTheme: Name required")
	local glass = ToColor(t.Glass or t.Background, RGB(14, 16, 26))
	local isDark = t.Dark
	if isDark == nil then
		isDark = (glass.R * 0.299 + glass.G * 0.587 + glass.B * 0.114) < 0.55
	end
	local over = { Glass = glass }
	for k, v in pairs(t) do
		if k ~= "Name" and k ~= "Background" then
			over[k] = (typeof(v) == "Color3" or type(v) ~= "string") and v or ToColor(v, v)
		end
	end
	over.Accent = ToColor(t.Accent, RGB(96, 165, 250))
	over.Accent2 = ToColor(t.Accent2, over.Accent)
	if t.Outline then over.Stroke = ToColor(t.Outline, WHITE) end
	if t.Placeholder and not t.SubText then over.SubText = ToColor(t.Placeholder, nil) end
	if t.Text then over.Text = ToColor(t.Text, nil) end
	RegisterTheme(MakeTheme(t.Name, isDark and DarkBase or LightBase, over))
	return self.Themes[t.Name]
end

function WindUI:SetTransparency(alpha)
	self.Transparency = Clamp01(alpha)
	ApplyTheme(false)
end

function WindUI:GetTransparency()
	return self.Transparency
end

function WindUI:SetFont(font)
	self.Font = font
	FontCache = {}
end

function WindUI:Gradient(stops, props)
	local cps, tps = {}, {}
	local keys = {}
	for k in pairs(stops) do table.insert(keys, tonumber(k)) end
	table.sort(keys)
	for _, k in ipairs(keys) do
		local s = stops[tostring(k)] or stops[k]
		table.insert(cps, { k / 100, ToColor(s.Color, WHITE) })
		table.insert(tps, { k / 100, s.Transparency or 0 })
	end
	local g = { Color = CS(cps), Transparency = NS(tps) }
	for k, v in pairs(props or {}) do g[k] = v end
	return g
end

-- 本地化接口 (保留 WindUI 调用形式, 无翻译时原样显示)
function WindUI:Localization() return { Enabled = false } end
function WindUI:SetLanguage() end
function WindUI:SetNotificationLower(v) self.NotificationLower = v and true or false end

--------------------------------------------------------------------------
-- 根 ScreenGui
--------------------------------------------------------------------------
local function ProtectGui(gui)
	pcall(function()
		if syn and syn.protect_gui then syn.protect_gui(gui) end
		if protectgui then protectgui(gui) end
	end)
end

local function MountGui(gui)
	ProtectGui(gui)
	local ok = pcall(function()
		local h = gethui and gethui()
		if not h then error("no gethui") end
		gui.Parent = h
	end)
	if not ok then
		ok = pcall(function() gui.Parent = GetService("CoreGui") end)
	end
	if not ok or not gui.Parent then
		gui.Parent = LocalPlayer:WaitForChild("PlayerGui")
	end
end

local function NewScreenGui(name, order, ignoreInset)
	local gui = Create("ScreenGui", {
		Name = name,
		ResetOnSpawn = false,
		IgnoreGuiInset = ignoreInset and true or false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = order,
	})
	MountGui(gui)
	return gui
end

local Overlay
local function GetOverlay()
	if Overlay and Overlay.Parent then return Overlay end
	Overlay = NewScreenGui("LiquidGlass_Overlay", 10010)
	return Overlay
end

--------------------------------------------------------------------------
-- 玻璃材质组件
--------------------------------------------------------------------------
local ASSET_SHADOW = "rbxassetid://8992230677"
local ASSET_NOISE = "rbxassetid://9968344227"

-- 高光边缘: 静态, 光源固定在左上; 迎光一侧亮, 背光一侧只有很弱的反光
local SPECULAR = NS({ { 0, 0.15 }, { 0.3, 0.6 }, { 0.5, 0.9 }, { 0.75, 0.85 }, { 1, 0.6 } })

local function Rim(parent, transparency, thickness, rotation)
	local stroke = Create("UIStroke", {
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Thickness = thickness or 1,
		Theme = { Color = "Stroke", Transparency = transparency or "StrokeT" },
		Parent = parent,
	})
	local grad = Create("UIGradient", {
		Rotation = rotation or 45,
		Transparency = SPECULAR,
		Parent = stroke,
	})
	return stroke, grad
end

local function Sheen(parent, radius, z)
	local f = Create("Frame", {
		Name = "Sheen",
		Size = UDim2.new(1, 0, 1, 0),
		BackgroundColor3 = WHITE,
		BorderSizePixel = 0,
		ZIndex = z or 1,
		Theme = { BackgroundTransparency = "SheenT" },
		Parent = parent,
	}, {
		Create("UIGradient", {
			Rotation = 90,
			Transparency = NS({ { 0, 0 }, { 0.35, 0.75 }, { 0.6, 1 }, { 1, 1 } }),
		}),
	})
	Corner(radius, f)
	return f
end

local function Shadow(parent, spread, z)
	return Create("ImageLabel", {
		Name = "Shadow",
		Image = ASSET_SHADOW,
		ScaleType = Enum.ScaleType.Slice,
		SliceCenter = Rect.new(99, 99, 99, 99),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 4),
		Size = UDim2.new(1, spread or 90, 1, spread or 90),
		BackgroundTransparency = 1,
		ZIndex = z or 0,
		Theme = { ImageColor3 = "Shadow", ImageTransparency = "ShadowT" },
		Parent = parent,
	})
end

local function Noise(parent, radius, z)
	local n = Create("ImageLabel", {
		Name = "Noise",
		Image = ASSET_NOISE,
		ScaleType = Enum.ScaleType.Tile,
		TileSize = UDim2.new(0, 128, 0, 128),
		Size = UDim2.new(1, 0, 1, 0),
		BackgroundTransparency = 1,
		ZIndex = z or 1,
		Theme = { ImageTransparency = "NoiseT" },
		Parent = parent,
	})
	Corner(radius, n)
	return n
end

-- 标题文字渐变: 正文色 -> 偏主题色
local function TitleSequence(th)
	th = th or WindUI.Theme
	return CS({ { 0, th.Text }, { 1, Mix(th.Text, th.Accent, 0.45) } })
end

-- AbsolutePosition / AbsoluteSize 是经过所有祖先 UIScale 缩放后的屏幕像素,
-- 换算回本地偏移时要除以这个累计缩放
local function EffectiveScale(gui)
	local s = 1
	local node = gui
	while node and node.ClassName ~= "ScreenGui" do
		local sc = node:FindFirstChildWhichIsA("UIScale")
		if sc then s = s * sc.Scale end
		node = node.Parent
	end
	return math.max(s, 0.01)
end

-- 让 frame 的高度跟随 source 的实际高度 (source 为其内部的 AutomaticSize 内容框)。
-- 铺满型子元素 (Size.Y 带比例) 不能放进 AutomaticSize 容器: 它的高度取自容器自身,
-- 带正偏移时每次重算都会把容器再撑高一截 (无限拉长)。外层改为固定高度后就安全了。
local function FollowHeight(frame, source, extra)
	-- 缩放动画期间每帧都会触发, 所以这里要便宜: 用 frame 自身 "屏幕高度 / 本地高度"
	-- 得到累计缩放, 不必逐层向上查找 UIScale
	local function update()
		local cur = frame.Size
		local abs = source.AbsoluteSize.Y
		local s
		if cur.Y.Scale == 0 and cur.Y.Offset > 0 and frame.AbsoluteSize.Y > 0 then
			s = frame.AbsoluteSize.Y / cur.Y.Offset
		else
			s = EffectiveScale(source)
		end
		-- 窗口缩到几乎看不见时不更新, 等动画回来再算
		if s < 0.05 or abs <= 0 then return end
		local h = abs / s + (extra or 0)
		if math.abs(cur.Y.Offset - h) > 0.5 or cur.Y.Scale ~= 0 then
			frame.Size = UDim2.new(cur.X.Scale, cur.X.Offset, 0, h)
		end
	end
	source:GetPropertyChangedSignal("AbsoluteSize"):Connect(update)
	update()
end

-- 点击水波纹 (fx 为裁剪层)
local function Ripple(fx)
	local s = EffectiveScale(fx)
	local m = MousePos()
	local p, sz = fx.AbsolutePosition, fx.AbsoluteSize
	local lx, ly = (m.X - p.X) / s, (m.Y - p.Y) / s
	local w, h = sz.X / s, sz.Y / s
	if lx < 0 or ly < 0 or lx > w or ly > h then lx, ly = w / 2, h / 2 end
	local d = math.max(w, h) * 2.2
	local r = Create("Frame", {
		Name = "Ripple",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0, lx, 0, ly),
		Size = UDim2.new(0, 0, 0, 0),
		BackgroundTransparency = 0.8,
		BorderSizePixel = 0,
		ZIndex = fx.ZIndex,
		Theme = { BackgroundColor3 = function(th) return th.Dark and WHITE or th.Accent end },
		Parent = fx,
	})
	Corner(UDim.new(1, 0), r)
	Tween(r, TweenInfo.new(0.6, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), {
		Size = UDim2.new(0, d, 0, d),
		BackgroundTransparency = 1,
	})
	task.delay(0.65, function() r:Destroy() end)
end

local function IconImage(icon, size, props)
	local p = {
		Name = "Icon",
		Image = GetIcon(icon) or "",
		Size = UDim2.new(0, size or 18, 0, size or 18),
		BackgroundTransparency = 1,
		Theme = { ImageColor3 = "Text" },
	}
	for k, v in pairs(props or {}) do p[k] = v end
	return Create("ImageLabel", p)
end

-- 只有真的含富文本标签时才开 RichText: 富文本排版按主字体行高排回退字体,
-- 中文里笔画偏高的字 (如 "复") 顶部会被截掉 / 压扁
local function HasRichTag(s)
	return type(s) == "string" and s:find("<%/?%a") ~= nil
end

local function Text(props)
	local p = {
		BackgroundTransparency = 1,
		Font = "Medium",
		TextSize = 14,
		LineHeight = 1.1,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Center,
		Theme = { TextColor3 = "Text" },
	}
	for k, v in pairs(props) do p[k] = v end
	if p.RichText == nil then p.RichText = HasRichTag(p.Text) end
	local label = Create("TextLabel", p)
	label:GetPropertyChangedSignal("Text"):Connect(function()
		local rich = HasRichTag(label.Text)
		if label.RichText ~= rich then label.RichText = rich end
	end)
	return label
end

-- 按压 / 悬停的液态缩放
local function PressScale(button, target)
	local scale = Create("UIScale", { Scale = 1, Parent = target or button })
	button.MouseButton1Down:Connect(function()
		Spring(scale, { Scale = 0.96 }, 6, 1)
	end)
	local function release()
		Spring(scale, { Scale = 1 }, 4, 0.45)
	end
	button.MouseButton1Up:Connect(release)
	button.MouseLeave:Connect(release)
	return scale
end

-- 拖拽: began(input) / moved(input) / ended(input)
local function OnDrag(handle, began, moved, ended)
	handle.InputBegan:Connect(function(input)
		if not IsClick(input) then return end
		if began and began(input) == false then return end
		local moveConn, endConn
		moveConn = UserInputService.InputChanged:Connect(function(i)
			if i.UserInputType == Enum.UserInputType.MouseMovement or i == input
				or (input.UserInputType == Enum.UserInputType.Touch and i.UserInputType == Enum.UserInputType.Touch) then
				if moved then moved(i) end
			end
		end)
		endConn = UserInputService.InputEnded:Connect(function(i)
			if i == input or i.UserInputType == Enum.UserInputType.MouseButton1
				or (input.UserInputType == Enum.UserInputType.Touch and i.UserInputType == Enum.UserInputType.Touch) then
				moveConn:Disconnect()
				endConn:Disconnect()
				if ended then ended(i) end
			end
		end)
	end)
end

--------------------------------------------------------------------------
-- 真实背景模糊 (DepthOfField + 贴在镜头前的玻璃 Part)
--------------------------------------------------------------------------
local Acrylic = { Users = 0, Saved = {} }

function Acrylic.EnableDOF()
	if Acrylic.DOF then return end
	for _, obj in ipairs(Lighting:GetChildren()) do
		if obj:IsA("DepthOfFieldEffect") then
			Acrylic.Saved[obj] = obj.Enabled
			obj.Enabled = false
		end
	end
	local dof = Instance.new("DepthOfFieldEffect")
	dof.Name = "LiquidGlassDOF"
	dof.FarIntensity = 0
	dof.InFocusRadius = 0.1
	dof.NearIntensity = 1
	dof.Parent = Lighting
	Acrylic.DOF = dof
end

function Acrylic.DisableDOF()
	if Acrylic.DOF then
		Acrylic.DOF:Destroy()
		Acrylic.DOF = nil
	end
	for obj, en in pairs(Acrylic.Saved) do
		pcall(function() obj.Enabled = en end)
	end
	Acrylic.Saved = {}
end

function Acrylic.New()
	local part = Instance.new("Part")
	part.Name = "LiquidGlassBlur"
	part.Color = BLACK
	part.Material = Enum.Material.Glass
	part.Size = Vector3.new(1, 1, 0)
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Locked = true
	part.CastShadow = false
	part.Transparency = 0.98
	local mesh = Instance.new("SpecialMesh")
	mesh.MeshType = Enum.MeshType.Brick
	mesh.Offset = Vector3.new(0, 0, -1e-6)
	mesh.Parent = part
	return part, mesh
end

function Acrylic.Update(part, mesh, frame)
	local cam = workspace.CurrentCamera
	if not cam then return end
	local pos, size = frame.AbsolutePosition, frame.AbsoluteSize
	local vy = cam.ViewportSize.Y
	local inset = 8 + (math.clamp(vy, 0, 2560) / 2560) * 48
	local tl = pos + Vector2.new(inset / 2, inset / 2)
	local br = pos + size - Vector2.new(inset / 2, inset / 2)
	local function at(x, y)
		local ray = cam:ScreenPointToRay(x, y)
		return ray.Origin + ray.Direction * 0.001
	end
	local p1, p2, p3 = at(tl.X, tl.Y), at(br.X, tl.Y), at(br.X, br.Y)
	local cf = cam.CFrame
	part.CFrame = CFrame.fromMatrix((p1 + p3) / 2, cf.XVector, cf.YVector, cf.ZVector)
	mesh.Scale = Vector3.new((p2 - p1).Magnitude, (p2 - p3).Magnitude, 0)
end

--------------------------------------------------------------------------
-- 悬浮提示
--------------------------------------------------------------------------
local Tooltip = {}
function Tooltip.Get()
	if Tooltip.Frame and Tooltip.Frame.Parent then return Tooltip.Frame end
	local f = Create("Frame", {
		Name = "Tooltip",
		AutomaticSize = Enum.AutomaticSize.XY,
		Size = UDim2.new(0, 0, 0, 0),
		Visible = false,
		ZIndex = 50,
		Theme = { BackgroundColor3 = "Glass", BackgroundTransparency = function(th) return math.min(GlassT(th), 0.25) end },
		Parent = GetOverlay(),
	})
	Corner(8, f)
	Rim(f)
	Padding(6, 6, 10, 10, f)
	Tooltip.Label = Text({ Name = "Label", AutomaticSize = Enum.AutomaticSize.XY, TextSize = 12, ZIndex = 51, Parent = f })
	Tooltip.Frame = f
	return f
end

function Tooltip.Attach(gui, text)
	if not text or text == "" then return end
	local token = 0
	gui.MouseEnter:Connect(function()
		token = token + 1
		local my = token
		task.delay(0.45, function()
			if my ~= token then return end
			local f = Tooltip.Get()
			Tooltip.Label.Text = text
			local m = MousePos()
			f.Position = UDim2.new(0, m.X + 14, 0, m.Y + 16)
			f.Visible = true
			Tooltip.Owner = gui
		end)
	end)
	gui.MouseLeave:Connect(function()
		token = token + 1
		if Tooltip.Owner == gui and Tooltip.Frame then
			Tooltip.Frame.Visible = false
		end
	end)
	gui.MouseMoved:Connect(function()
		if Tooltip.Owner == gui and Tooltip.Frame and Tooltip.Frame.Visible then
			local m = MousePos()
			Tooltip.Frame.Position = UDim2.new(0, m.X + 14, 0, m.Y + 16)
		end
	end)
end

--------------------------------------------------------------------------
-- 通知
--------------------------------------------------------------------------
local NotifyHolder
local function GetNotifyHolder()
	if NotifyHolder and NotifyHolder.Parent then return NotifyHolder end
	NotifyHolder = Create("Frame", {
		Name = "Notifications",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -16, 1, -16),
		Size = UDim2.new(0, 320, 1, -32),
		BackgroundTransparency = 1,
		Parent = GetOverlay(),
	})
	List(NotifyHolder, 10, false, { VerticalAlignment = Enum.VerticalAlignment.Bottom })
	return NotifyHolder
end

local NotifyTypes = {
	Success = { Icon = "check-circle", Color = "Success" },
	Warning = { Icon = "alert-triangle", Color = "Warning" },
	Error = { Icon = "x-circle", Color = "Error" },
	Info = { Icon = "info", Color = "Accent" },
}

function WindUI:Notify(cfg)
	cfg = cfg or {}
	local holder = GetNotifyHolder()
	holder.Position = UDim2.new(1, -16, 1, self.NotificationLower and -8 or -16)
	local kind = NotifyTypes[cfg.Type or ""] or NotifyTypes.Info
	local duration = cfg.Duration
	if duration == nil then duration = 5 end
	local N = { Closed = false }

	local wrap = Create("Frame", {
		Name = "Notification",
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		LayoutOrder = math.floor(tick() * 10) % 1e8,
		Parent = holder,
	})
	-- 卡片固定高度并跟随内容框 (光泽层 / 倒计时条贴底, 不能放进自动高度容器)
	local card = Create("Frame", {
		Name = "Card",
		Size = UDim2.new(1, 0, 0, 60),
		Position = UDim2.new(0, 360, 0, 0),
		Theme = {
			BackgroundColor3 = "Glass",
			BackgroundTransparency = function(th) return math.min(GlassT(th), 0.3) end,
		},
		Parent = wrap,
	})
	Corner(14, card)
	Rim(card)
	Sheen(card, 14, 1)
	local inner = Create("Frame", {
		Name = "Inner",
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		ZIndex = 2,
		Parent = card,
	})
	Padding(12, 16, 14, 14, inner)
	FollowHeight(card, inner)

	local accentKey = kind.Color
	local icon = cfg.Icon or kind.Icon
	local iconBox = Create("Frame", {
		Name = "IconBox",
		Size = UDim2.new(0, 30, 0, 30),
		ZIndex = 2,
		Theme = { BackgroundColor3 = accentKey },
		BackgroundTransparency = 0.82,
		Parent = inner,
	})
	Corner(9, iconBox)
	IconImage(icon, 17, {
		AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.5, 0), ZIndex = 3,
		Theme = { ImageColor3 = accentKey }, Parent = iconBox,
	})

	local body = Create("Frame", {
		Name = "Body",
		Position = UDim2.new(0, 42, 0, 0),
		Size = UDim2.new(1, cfg.CanClose == false and -42 or -66, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		ZIndex = 2,
		Parent = inner,
	})
	List(body, 3)
	Text({ Name = "Title", Text = cfg.Title or "Notification", Font = "SemiBold", TextSize = 15,
		Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, TextWrapped = true, ZIndex = 2, LayoutOrder = 1, Parent = body })
	if cfg.Content and cfg.Content ~= "" then
		Text({ Name = "Content", Text = tostring(cfg.Content), TextSize = 13, Font = "Regular",
			Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, TextWrapped = true, ZIndex = 2, LayoutOrder = 2,
			Theme = { TextColor3 = "SubText" }, Parent = body })
	end
	if cfg.SubContent and cfg.SubContent ~= "" then
		Text({ Name = "SubContent", Text = tostring(cfg.SubContent), TextSize = 12, Font = "Regular",
			Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, TextWrapped = true, ZIndex = 2, LayoutOrder = 3,
			Theme = { TextColor3 = "Placeholder" }, Parent = body })
	end

	local bar
	if duration and duration > 0 then
		local track = Create("Frame", {
			Name = "Timer",
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.new(0, 14, 1, -7),
			Size = UDim2.new(1, -28, 0, 2),
			ZIndex = 2,
			Theme = { BackgroundColor3 = "Track", BackgroundTransparency = "TrackT" },
			Parent = card,
		})
		Corner(1, track)
		bar = Create("Frame", { Name = "Fill", Size = UDim2.new(1, 0, 1, 0), BackgroundColor3 = WHITE, ZIndex = 3, Parent = track })
		Corner(1, bar)
		local g = Create("UIGradient", { Parent = bar })
		Bind(g, { Color = AccentSequence })
	end

	function N:Close()
		if N.Closed then return end
		N.Closed = true
		Spring(card, { Position = UDim2.new(0, 360, 0, 0) }, 3.2, 1)
		task.delay(0.22, function()
			local h = wrap.AbsoluteSize.Y
			wrap.AutomaticSize = Enum.AutomaticSize.None
			wrap.Size = UDim2.new(1, 0, 0, h)
			wrap.ClipsDescendants = true
			Spring(wrap, { Size = UDim2.new(1, 0, 0, 0) }, 4, 1)
			task.delay(0.4, function() wrap:Destroy() end)
		end)
	end

	if cfg.CanClose ~= false then
		local close = Create("ImageButton", {
			Name = "Close",
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, 4, 0, -2),
			Size = UDim2.new(0, 22, 0, 22),
			BackgroundTransparency = 1,
			Image = GetIcon("x") or "",
			ZIndex = 4,
			Theme = { ImageColor3 = "SubText" },
			Parent = inner,
		})
		close.MouseButton1Click:Connect(function() N:Close() end)
	end

	Spring(card, { Position = UDim2.new(0, 0, 0, 0) }, 2.6, 0.72)
	if bar then
		Tween(bar, TweenInfo.new(duration, Enum.EasingStyle.Linear), { Size = UDim2.new(0, 0, 1, 0) })
		task.delay(duration, function() N:Close() end)
	end
	return N
end

--------------------------------------------------------------------------
-- 颜色工具
--------------------------------------------------------------------------
local NamedColors = {
	Red = RGB(239, 68, 68), Orange = RGB(249, 115, 22), Yellow = RGB(234, 179, 8),
	Green = RGB(34, 197, 94), Blue = RGB(59, 130, 246), Purple = RGB(168, 85, 247),
	Pink = RGB(236, 72, 153), Grey = RGB(120, 120, 130), Gray = RGB(120, 120, 130), White = WHITE,
}

local function ResolveColor(c)
	if c == nil then return nil end
	if NamedColors[c] then return NamedColors[c] end
	return ToColor(c, nil)
end

local function ColorToHex(c)
	return string.format("%02X%02X%02X",
		math.floor(c.R * 255 + 0.5), math.floor(c.G * 255 + 0.5), math.floor(c.B * 255 + 0.5))
end

local function ToHSV(c)
	local r, g, b = c.R, c.G, c.B
	local mx, mn = math.max(r, g, b), math.min(r, g, b)
	local d = mx - mn
	local h = 0
	if d > 0 then
		if mx == r then h = ((g - b) / d) % 6
		elseif mx == g then h = (b - r) / d + 2
		else h = (r - g) / d + 4 end
		h = h / 6
	end
	local s = mx > 0 and d / mx or 0
	return h, s, mx
end

local function IsLucide(icon)
	if type(icon) ~= "string" then return false end
	local name = icon:gsub("^lucide[%-:]", ""):lower()
	return IconMap[name] ~= nil
end

--------------------------------------------------------------------------
-- 元素宿主 (Tab / SubTab / Section / Group 共用的元素方法)
--------------------------------------------------------------------------
local HostMethods = {}
local HostMT = { __index = HostMethods }
local Elements = {}

local function NewHost(window, tab, container, obj)
	local h = setmetatable(obj or {}, HostMT)
	h.Window = window
	h.Tab = tab or h
	h.Container = container
	h._order = 0
	return h
end

function HostMethods:_Order()
	self._order = self._order + 1
	return self._order
end

function HostMethods:_Added() end

local function NormalizeArgs(a, b)
	local cfg
	if type(a) == "table" then
		cfg = a
	elseif type(b) == "table" then
		cfg = b
		if cfg.Flag == nil and a ~= nil then cfg.Flag = a end
	elseif a ~= nil then
		cfg = { Title = tostring(a) }
	else
		cfg = {}
	end
	if cfg.Title == nil then cfg.Title = cfg.Name end
	if cfg.Desc == nil then cfg.Desc = cfg.Description or cfg.Content end
	if cfg.Value == nil and cfg.Default ~= nil then cfg.Value = cfg.Default end
	return cfg
end

--------------------------------------------------------------------------
-- 元素基座: 玻璃卡片 + 标题/描述 + 右侧控件区 + 锁定遮罩
--------------------------------------------------------------------------
local function ElementBase(host, cfg, opt)
	opt = opt or {}
	local window, tab = host.Window, host.Tab
	local state = { Hover = false, Press = false }
	local tint = ResolveColor(cfg.Color)
	local E = {
		__type = opt.Type, Type = opt.Type,
		Title = cfg.Title, Desc = cfg.Desc,
		Locked = false, Visible = true,
		Window = window, Tab = tab, Parent = host,
		Callback = cfg.Callback,
		UIElements = {},
	}

	local root = Create("Frame", {
		Name = opt.Type or "Element",
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = host:_Order(),
		Theme = {
			-- Active: 开关打开等 "激活" 状态时卡片染上主题色微光
			BackgroundColor3 = function(th)
				if state.Active then return th.Accent end
				return tint or th.Element
			end,
			BackgroundTransparency = function(th)
				local base = state.Active and th.ActiveT or (tint and 0.78 or th.ElementT)
				if state.Press then return base - th.HoverDelta * 1.8 end
				if state.Hover then return base - th.HoverDelta end
				return base
			end,
		},
		Parent = host.Container,
	})
	Corner(12, root)
	local stroke = Rim(root, function(th)
		local t = th.ElementStrokeT
		if state.Active then t = t - 0.2 end
		if state.Hover then t = t - 0.24 end
		return math.max(t, 0)
	end)
	List(root, 0)

	-- 标题区: 外层 header 为固定高度 (跟随内部自动高度的 inner),
	-- 覆盖层 / 图标块 / 右侧控件都挂在 header 上, 不参与自动高度计算
	local header = Create("Frame", {
		Name = "Header",
		Size = UDim2.new(1, 0, 0, 44),
		BackgroundTransparency = 1,
		LayoutOrder = 1,
		Parent = root,
	})
	local inner = Create("Frame", {
		Name = "Inner",
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		ZIndex = 2,
		Parent = header,
	})
	Padding(13, 13, 14, 14, inner)
	Create("Frame", { Name = "MinHeight", Size = UDim2.new(0, 0, 0, opt.MinHeight or 18), BackgroundTransparency = 1, Parent = inner })
	FollowHeight(header, inner)

	-- 特效层 (水波纹 / 悬停柔光), 铺满标题区并裁剪, 位于文字下方
	local fx = Create("Frame", {
		Name = "FX",
		Size = UDim2.new(1, 0, 1, 0),
		BackgroundTransparency = 1,
		ClipsDescendants = true,
		ZIndex = 1,
		Parent = header,
	})

	local iconOff = 0
	local iconSrc = cfg.Icon or (opt.Type == "Paragraph" and cfg.Image) or nil
	local iconImg
	if iconSrc and GetIcon(iconSrc) then
		if IsLucide(iconSrc) then
			-- iOS 设置页风格的彩色图标块
			local chipColor = ResolveColor(cfg.IconColor)
			local chip = Create("Frame", {
				Name = "IconChip",
				AnchorPoint = Vector2.new(0, 0.5),
				Position = UDim2.new(0, 14, 0.5, 0),
				Size = UDim2.new(0, 30, 0, 30),
				BackgroundColor3 = chipColor or WHITE,
				ZIndex = 2,
				Parent = header,
			})
			Corner(9, chip)
			if not chipColor then
				local g = Create("UIGradient", { Rotation = 45, Parent = chip })
				Bind(g, { Color = AccentSequence })
			end
			Create("Frame", {
				Name = "Gloss",
				Size = UDim2.new(1, 0, 0.5, 0),
				BackgroundColor3 = WHITE,
				BackgroundTransparency = 0.82,
				BorderSizePixel = 0,
				ZIndex = 2,
				Parent = chip,
			}, {
				Create("UIGradient", { Rotation = 90, Transparency = NS({ { 0, 0 }, { 1, 1 } }) }),
			})
			Corner(9, chip:FindFirstChild("Gloss"))
			iconImg = IconImage(iconSrc, 17, {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.new(0.5, 0, 0.5, 0),
				ZIndex = 3,
				Theme = { ImageColor3 = chipColor and function() return WHITE end or "OnAccent" },
				Parent = chip,
			})
			iconOff = 42
		else
			local size = cfg.ImageSize or cfg.IconSize or 20
			if type(size) ~= "number" then size = 20 end
			size = math.min(size, 48)
			iconImg = Create("ImageLabel", {
				Name = "Icon",
				Image = GetIcon(iconSrc) or "",
				AnchorPoint = Vector2.new(0, 0.5),
				Position = UDim2.new(0, 14, 0.5, 0),
				Size = UDim2.new(0, size, 0, size),
				BackgroundTransparency = 1,
				ZIndex = 2,
				Parent = header,
			})
			Corner(8, iconImg)
			iconOff = size + 12
		end
	end

	local right = opt.Right or 0
	local labels = Create("Frame", {
		Name = "Labels",
		Position = UDim2.new(0, iconOff, 0, 0),
		Size = UDim2.new(1, -(iconOff + right + (right > 0 and 14 or 0)), 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Parent = inner,
	})
	List(labels, 3)
	local title = Text({
		Name = "Title",
		Text = cfg.Title or "",
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		TextWrapped = true,
		Visible = cfg.Title ~= nil and cfg.Title ~= "",
		LayoutOrder = 1,
		Parent = labels,
	})
	local desc = Text({
		Name = "Desc",
		Text = cfg.Desc and tostring(cfg.Desc) or "",
		TextSize = 13,
		Font = "Regular",
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		TextWrapped = true,
		Visible = cfg.Desc ~= nil and cfg.Desc ~= "",
		LayoutOrder = 2,
		Theme = { TextColor3 = "SubText" },
		Parent = labels,
	})

	local control
	if right > 0 then
		control = Create("Frame", {
			Name = "Control",
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -14, 0.5, 0),
			Size = UDim2.new(0, right, 0, opt.ControlHeight or 28),
			BackgroundTransparency = 1,
			ZIndex = 4,
			Parent = header,
		})
	end

	local click
	if opt.Clickable then
		click = Create("TextButton", {
			Name = "Click",
			Text = "",
			AutoButtonColor = false,
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 1, 0),
			ZIndex = 3,
			Parent = header,
		})
		click.MouseButton1Down:Connect(function()
			if E.Locked then return end
			state.Press = true
			Restyle(root, 7)
			Ripple(fx)
		end)
		local function up()
			if state.Press then
				state.Press = false
				Restyle(root, 4)
			end
		end
		click.MouseButton1Up:Connect(up)
		click.MouseLeave:Connect(up)
	end

	root.MouseEnter:Connect(function()
		state.Hover = true
		Restyle(root, 6)
		Restyle(stroke, 6)
	end)
	root.MouseLeave:Connect(function()
		state.Hover = false
		state.Press = false
		Restyle(root, 4)
		Restyle(stroke, 4)
	end)

	-- 锁定遮罩
	local lock = Create("TextButton", {
		Name = "Lock",
		Text = "",
		AutoButtonColor = false,
		Size = UDim2.new(1, 0, 1, 0),
		BackgroundTransparency = 1,
		ZIndex = 20,
		Visible = false,
		Theme = { BackgroundColor3 = "Glass" },
		Parent = header,
	})
	Corner(12, lock)
	local lockRow = Create("Frame", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -14, 0.5, 0),
		Size = UDim2.new(0, 0, 0, 20),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundTransparency = 1,
		ZIndex = 21,
		Parent = lock,
	})
	List(lockRow, 6, true, { VerticalAlignment = Enum.VerticalAlignment.Center })
	local lockIcon = IconImage("lock", 15, { ZIndex = 21, ImageTransparency = 1, LayoutOrder = 1, Theme = { ImageColor3 = "Text" }, Parent = lockRow })
	local lockText = Text({
		Name = "Reason", Text = "", TextSize = 12, ZIndex = 21, TextTransparency = 1, LayoutOrder = 2,
		AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.new(0, 0, 1, 0), Parent = lockRow,
	})

	E.ElementFrame = root
	E.UIElements.Main = root
	E.UIElements.Header = header
	E.UIElements.Title = title
	E.UIElements.Desc = desc

	function E:SetTitle(t)
		E.Title = t
		title.Text = t and tostring(t) or ""
		title.Visible = t ~= nil and t ~= ""
	end

	function E:SetDesc(d)
		E.Desc = d
		desc.Text = d and tostring(d) or ""
		desc.Visible = d ~= nil and d ~= ""
	end
	E.SetDescription = E.SetDesc
	E.SetContent = E.SetDesc

	function E:Lock(reason)
		E.Locked = true
		if E._OnLock then E._OnLock() end
		lockText.Text = reason or cfg.LockedTitle or ""
		lock.Visible = true
		Spring(lock, { BackgroundTransparency = 0.42 }, 4, 1)
		Spring(lockIcon, { ImageTransparency = 0.1 }, 4, 1)
		Spring(lockText, { TextTransparency = 0.1 }, 4, 1)
	end

	function E:Unlock()
		E.Locked = false
		Spring(lock, { BackgroundTransparency = 1 }, 4, 1)
		Spring(lockIcon, { ImageTransparency = 1 }, 4, 1)
		Spring(lockText, { TextTransparency = 1 }, 4, 1)
		task.delay(0.35, function()
			if not E.Locked then lock.Visible = false end
		end)
	end

	function E:SetVisible(v)
		E.Visible = v and true or false
		root.Visible = E.Visible
	end

	function E:Highlight()
		Set(stroke, { Color = WindUI.Theme.Accent, Transparency = 0 })
		task.delay(0.15, function() Restyle(stroke, 1.2) end)
	end

	function E:Destroy()
		root:Destroy()
		local i = Find(tab.Elements, E)
		if i then table.remove(tab.Elements, i) end
		i = Find(window.AllElements, E)
		if i then table.remove(window.AllElements, i) end
		if E.Flag then
			window.Flags[E.Flag] = nil
			if WindUI.Options[E.Flag] == E then WindUI.Options[E.Flag] = nil end
		end
	end

	function E:GetValue() return E.Value end
	E.Get = E.GetValue

	function E:OnChanged(fn)
		E.Changed = fn
		SafeCall(fn, E.Value)
	end

	function E._Fire(...)
		SafeCall(E.Callback, ...)
		SafeCall(E.Changed, ...)
	end

	function E._SetActive(on, instant)
		state.Active = on and true or false
		Restyle(root, instant and 60 or 3.5)
		Restyle(stroke, instant and 60 or 3.5)
	end

	table.insert(tab.Elements, E)
	table.insert(window.AllElements, E)

	return E, {
		Root = root, Header = header, Labels = labels, Title = title, Desc = desc,
		Control = control, Click = click, Stroke = stroke, State = state, Icon = iconImg,
	}
end

local function Finalize(E, cfg, host)
	local w = host.Window
	if cfg.Flag then
		E.Flag = cfg.Flag
		w.Flags[cfg.Flag] = E
		WindUI.Options[cfg.Flag] = E
	end
	if cfg.Locked then E:Lock(cfg.LockedTitle) end
	if cfg.Tooltip then Tooltip.Attach(E.ElementFrame, cfg.Tooltip) end
	if cfg.Visible == false then E:SetVisible(false) end
	host:_Added(E)
	return E
end

-- 展开区 (下拉菜单 / 调色板 / 文本域 ...)
local function MakeBody(root, autoSize)
	local body = Create("Frame", {
		Name = "Body",
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = autoSize and Enum.AutomaticSize.Y or Enum.AutomaticSize.None,
		ClipsDescendants = not autoSize,
		BackgroundTransparency = 1,
		LayoutOrder = 2,
		Parent = root,
	})
	return body
end

local function Field(parent, props)
	local p = {
		Name = "Field",
		Theme = { BackgroundColor3 = "Field", BackgroundTransparency = "FieldT" },
		Parent = parent,
	}
	for k, v in pairs(props or {}) do p[k] = v end
	local f = Create("Frame", p)
	Corner(9, f)
	return f
end

local function AccentFill(parent, props)
	local p = { BackgroundColor3 = WHITE, BorderSizePixel = 0, Parent = parent }
	for k, v in pairs(props or {}) do p[k] = v end
	local f = Create("Frame", p)
	local g = Create("UIGradient", { Parent = f })
	Bind(g, { Color = AccentSequence })
	return f, g
end

--------------------------------------------------------------------------
-- Toggle / Checkbox
--------------------------------------------------------------------------
function Elements.Toggle(host, cfg)
	local checkbox = cfg.Type == "Checkbox"
	local E, B = ElementBase(host, cfg, { Type = "Toggle", Right = checkbox and 26 or 48, Clickable = true })
	E.Value = cfg.Value and true or false

	local render
	if checkbox then
		local box = Create("Frame", {
			Name = "Checkbox",
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, 0, 0.5, 0),
			Size = UDim2.new(0, 24, 0, 24),
			Theme = {
				BackgroundColor3 = function(th) return E.Value and th.Accent or th.Track end,
				BackgroundTransparency = function(th) return E.Value and 0 or th.TrackT end,
			},
			Parent = B.Control,
		})
		Corner(7, box)
		Rim(box, "ElementStrokeT")
		local check = IconImage("check", 16, {
			AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.5, 0), ZIndex = 4,
			Theme = { ImageColor3 = "OnAccent" }, Parent = box,
		})
		local scale = Create("UIScale", { Scale = E.Value and 1 or 0, Parent = check })
		render = function(animate)
			if animate then
				Restyle(box, 5)
				Spring(scale, { Scale = E.Value and 1 or 0 }, 4.5, 0.5)
			else
				Restyle(box, 50)
				Set(scale, { Scale = E.Value and 1 or 0 })
			end
		end
	else
		local track = Create("Frame", {
			Name = "Track",
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, 0, 0.5, 0),
			Size = UDim2.new(0, 46, 0, 26),
			Theme = { BackgroundColor3 = "Track", BackgroundTransparency = "TrackT" },
			Parent = B.Control,
		})
		Corner(UDim.new(1, 0), track)
		Rim(track, "ElementStrokeT")
		local fill = AccentFill(track, { Name = "Fill", Size = UDim2.new(1, 0, 1, 0), BackgroundTransparency = E.Value and 0 or 1, ZIndex = 2 })
		Corner(UDim.new(1, 0), fill)
		local knob = Create("Frame", {
			Name = "Knob",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0, E.Value and 33 or 13, 0.5, 0),
			Size = UDim2.new(0, 20, 0, 20),
			BackgroundColor3 = WHITE,
			ZIndex = 4,
			Parent = track,
		})
		Corner(UDim.new(1, 0), knob)
		Create("UIStroke", { Color = BLACK, Transparency = 0.86, Thickness = 1, Parent = knob })
		Create("UIGradient", {
			Rotation = 90,
			Color = CS({ { 0, WHITE }, { 1, RGB(222, 228, 240) } }),
			Parent = knob,
		})
		B.Click.MouseButton1Down:Connect(function()
			if E.Locked then return end
			Spring(knob, { Size = UDim2.new(0, 25, 0, 20) }, 6, 1)
		end)
		render = function(animate)
			local x = E.Value and 33 or 13
			if animate then
				Spring(fill, { BackgroundTransparency = E.Value and 0 or 1 }, 4, 1)
				Spring(knob, { Size = UDim2.new(0, 26, 0, 20) }, 8, 1)
				Spring(knob, { Position = UDim2.new(0, x, 0.5, 0) }, 3.2, 0.6)
				task.delay(0.12, function()
					Spring(knob, { Size = UDim2.new(0, 20, 0, 20) }, 3.6, 0.45)
				end)
			else
				Set(fill, { BackgroundTransparency = E.Value and 0 or 1 })
				Set(knob, { Position = UDim2.new(0, x, 0.5, 0), Size = UDim2.new(0, 20, 0, 20) })
			end
		end
	end

	function E:Set(v, isCallback)
		local nv = v and true or false
		if E._StartKey then
			if nv and not E.Value then E.StartedAt = tick() elseif not nv then E.StartedAt = nil end
			WindUI._ToggleStarts[E._StartKey] = E.StartedAt
		end
		E.Value = nv
		render(true)
		E._SetActive(E.Value)
		local W = host.Window
		if W and W._ToggleChanged then W:_ToggleChanged(E) end
		if isCallback ~= false then E._Fire(E.Value) end
	end
	E.SetValue = E.Set

	B.Click.MouseButton1Click:Connect(function()
		if E.Locked then return end
		E:Set(not E.Value)
	end)

	render(false)
	E._SetActive(E.Value, true)
	-- 登记到窗口: 首页 "运行中的功能" / GetRunning 用
	if host.Window and host.Window._AddToggle then host.Window:_AddToggle(E, host, cfg) end
	return Finalize(E, cfg, host)
end

--------------------------------------------------------------------------
-- Slider
--------------------------------------------------------------------------
function Elements.Slider(host, cfg)
	local v = cfg.Value
	local min, max, def
	if type(v) == "table" then
		min, max, def = v.Min, v.Max, v.Default
	else
		min, max, def = cfg.Min, cfg.Max, v
	end
	min = tonumber(min) or 0
	max = tonumber(max) or 100
	if max <= min then max = min + 1 end
	def = tonumber(def) or min

	local step = tonumber(cfg.Step)
	local decimals = 0
	if cfg.Rounding and not step then
		decimals = cfg.Rounding
		step = 10 ^ (-decimals)
	end
	step = step or 1
	if decimals == 0 then
		local s = tostring(step)
		local dot = s:find("%.")
		if dot then decimals = #s - dot end
	end

	local showBox = cfg.IsTextbox ~= false
	local width = cfg.Width or 200
	local E, B = ElementBase(host, cfg, { Type = "Slider", Right = width, ControlHeight = 28 })
	E.Value = { Min = min, Max = max, Default = def }
	E.Step = step

	local function fmt(x)
		return string.format("%." .. decimals .. "f", x)
	end
	local function quantize(x)
		x = math.clamp(x, min, max)
		x = min + math.floor((x - min) / step + 0.5) * step
		return tonumber(fmt(math.clamp(x, min, max)))
	end
	E.Value.Default = quantize(def)

	local boxW = showBox and 48 or 0
	local area = Create("TextButton", {
		Name = "Area",
		Text = "",
		AutoButtonColor = false,
		BackgroundTransparency = 1,
		Size = UDim2.new(1, -(boxW + (showBox and 12 or 0)), 1, 0),
		Position = UDim2.new(0, 6, 0, 0),
		Parent = B.Control,
	})
	local track = Create("Frame", {
		Name = "Track",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 0, 0.5, 0),
		Size = UDim2.new(1, 0, 0, 6),
		Theme = { BackgroundColor3 = "Track", BackgroundTransparency = "TrackT" },
		Parent = area,
	})
	Corner(UDim.new(1, 0), track)
	local fill = AccentFill(track, { Name = "Fill", Size = UDim2.new(0, 0, 1, 0), ZIndex = 2 })
	Corner(UDim.new(1, 0), fill)
	local knob = Create("Frame", {
		Name = "Knob",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0, 0, 0.5, 0),
		Size = UDim2.new(0, 16, 0, 16),
		BackgroundColor3 = WHITE,
		ZIndex = 4,
		Parent = area,
	})
	Corner(UDim.new(1, 0), knob)
	local knobRing = Create("UIStroke", { Thickness = 2, Transparency = 0.4, Theme = { Color = "Accent" }, Parent = knob })

	local tip, tipLabel
	if cfg.IsTooltip then
		tip = Create("Frame", {
			Name = "Tooltip",
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 0, -6),
			Size = UDim2.new(0, 0, 0, 22),
			AutomaticSize = Enum.AutomaticSize.X,
			Visible = false,
			ZIndex = 8,
			Theme = { BackgroundColor3 = "Accent" },
			Parent = knob,
		})
		Corner(7, tip)
		Padding(0, 0, 8, 8, tip)
		tipLabel = Text({ Size = UDim2.new(0, 0, 1, 0), AutomaticSize = Enum.AutomaticSize.X, TextSize = 12, Font = "SemiBold", ZIndex = 9, Theme = { TextColor3 = "OnAccent" }, Parent = tip })
	end

	local box, boxFocused = nil, false
	if showBox then
		local holder = Field(B.Control, {
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, 0, 0.5, 0),
			Size = UDim2.new(0, boxW, 0, 26),
		})
		box = Create("TextBox", {
			Name = "Value",
			Size = UDim2.new(1, 0, 1, 0),
			BackgroundTransparency = 1,
			Text = fmt(E.Value.Default),
			ClearTextOnFocus = false,
			Font = "SemiBold",
			TextSize = 13,
			TextXAlignment = Enum.TextXAlignment.Center,
			Theme = { TextColor3 = "Text" },
			Parent = holder,
		})
		box.Focused:Connect(function() boxFocused = true end)
	end

	local function render(instant)
		local p = (E.Value.Default - min) / (max - min)
		if instant then
			Set(fill, { Size = UDim2.new(p, 0, 1, 0) })
			Set(knob, { Position = UDim2.new(p, 0, 0.5, 0) })
		else
			Spring(fill, { Size = UDim2.new(p, 0, 1, 0) }, 6, 0.9)
			Spring(knob, { Position = UDim2.new(p, 0, 0.5, 0) }, 6, 0.9)
		end
		if box and not boxFocused then box.Text = fmt(E.Value.Default) end
		if tipLabel then tipLabel.Text = fmt(E.Value.Default) end
	end

	function E:Set(x)
		x = tonumber(x)
		if not x then return end
		E.Value.Default = quantize(x)
		render(false)
		E._Fire(E.Value.Default)
	end
	E.SetValue = E.Set

	function E:GetValue() return E.Value.Default end
	E.Get = E.GetValue

	function E:SetMin(m)
		min = tonumber(m) or min
		E.Value.Min = min
		E:Set(E.Value.Default)
	end

	function E:SetMax(m)
		max = tonumber(m) or max
		E.Value.Max = max
		E:Set(E.Value.Default)
	end

	function E:OnChanged(fn)
		E.Changed = fn
		SafeCall(fn, E.Value.Default)
	end

	if box then
		box.FocusLost:Connect(function()
			boxFocused = false
			local n = tonumber(box.Text)
			if n and not E.Locked then
				E:Set(n)
			else
				box.Text = fmt(E.Value.Default)
			end
		end)
	end

	local function fromX(px)
		local p = (px - track.AbsolutePosition.X) / math.max(track.AbsoluteSize.X, 1)
		local x = quantize(min + Clamp01(p) * (max - min))
		if x ~= E.Value.Default then
			E.Value.Default = x
			render(false)
			E._Fire(x)
		end
	end

	OnDrag(area, function(input)
		if E.Locked then return false end
		Spring(knob, { Size = UDim2.new(0, 22, 0, 22) }, 5, 0.55)
		Spring(track, { Size = UDim2.new(1, 0, 0, 8) }, 5, 1)
		Spring(knobRing, { Transparency = 0 }, 5, 1)
		if tip then tip.Visible = true end
		fromX(input.Position.X)
	end, function(input)
		fromX(input.Position.X)
	end, function()
		Spring(knob, { Size = UDim2.new(0, 16, 0, 16) }, 4, 0.5)
		Spring(track, { Size = UDim2.new(1, 0, 0, 6) }, 5, 1)
		Spring(knobRing, { Transparency = 0.4 }, 5, 1)
		if tip then tip.Visible = false end
	end)

	render(true)
	return Finalize(E, cfg, host)
end

--------------------------------------------------------------------------
-- Dropdown (单选 / 多选 / 搜索)
--------------------------------------------------------------------------
local function ItemKey(item)
	if type(item) == "table" then return tostring(item.Title or item.Name or item.Value or "") end
	return tostring(item)
end

-- 选项右侧的数字输入框
local function ItemNumberBox(parent, opt, key, E)
	local min, max = tonumber(opt.Min) or 0, tonumber(opt.Max) or 100
	local suffix = opt.Suffix or ""
	local function clean(n) return math.floor(math.clamp(n, min, max) * 100 + 0.5) / 100 end
	local function current() return clean(tonumber(opt.Get(key)) or min) end
	local function show() return string.format("%g", current()) .. suffix end

	local focused = false
	local field = Field(parent, {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -34, 0.5, 0),
		Size = UDim2.new(0, 54, 0, 24),
	})
	local focusStroke = Create("UIStroke", {
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Thickness = 1.5,
		Theme = {
			Color = "Accent",
			Transparency = function() return focused and 0.1 or 1 end,
		},
		Parent = field,
	})
	local box = Create("TextBox", {
		Name = "ItemNumber",
		Text = show(),
		ClearTextOnFocus = false,
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 1, 0),
		TextSize = 13,
		Font = "Regular",
		TextXAlignment = Enum.TextXAlignment.Center,
		Theme = { TextColor3 = "Text" },
		Parent = field,
	})
	box.Focused:Connect(function()
		if E.Locked then box:ReleaseFocus() return end
		focused = true
		box.Text = string.format("%g", current())
		Restyle(focusStroke, 6)
	end)
	box.FocusLost:Connect(function()
		focused = false
		Restyle(focusStroke, 4)
		local n = tonumber((box.Text:gsub(",", "."):match("[%d%.]+")))
		if n and not E.Locked then SafeCall(opt.Set, key, clean(n)) end
		box.Text = show()
	end)
end

-- cfg.ItemNumber = { Get = fn(key), Set = fn(key, n), Min, Max, Suffix }: 每个选项右侧带一个数字输入框
function Elements.Dropdown(host, cfg)
	local width = math.clamp(cfg.MenuWidth or 170, 120, 240)
	local E, B = ElementBase(host, cfg, { Type = "Dropdown", Right = width, Clickable = true })
	E.Values = cfg.Values or {}
	E.Multi = cfg.Multi and true or false
	E.AllowNone = cfg.AllowNone
	E.Opened = false

	local function normalize(val)
		if E.Multi then
			local out = {}
			if type(val) == "table" and val.Title == nil then
				if #val > 0 then
					for _, x in ipairs(val) do table.insert(out, x) end
				else
					for k, on in pairs(val) do
						if on == true then table.insert(out, k) end
					end
				end
			elseif val ~= nil then
				table.insert(out, val)
			end
			return out
		end
		if type(val) == "number" and E.Values[val] ~= nil then return E.Values[val] end
		return val
	end
	E.Value = normalize(cfg.Value)

	local function isSelected(item)
		local k = ItemKey(item)
		if E.Multi then
			for _, x in ipairs(E.Value) do
				if ItemKey(x) == k then return true end
			end
			return false
		end
		return E.Value ~= nil and ItemKey(E.Value) == k
	end

	local function displayText()
		if E.Multi then
			if #E.Value == 0 then return "--" end
			local t = {}
			for _, x in ipairs(E.Value) do table.insert(t, ItemKey(x)) end
			return table.concat(t, ", ")
		end
		if E.Value == nil then return "--" end
		return ItemKey(E.Value)
	end

	local field = Field(B.Control, { Size = UDim2.new(1, 0, 1, 0) })
	Rim(field, "ElementStrokeT")
	local display = Text({
		Name = "Display",
		Text = displayText(),
		TextSize = 13,
		Position = UDim2.new(0, 10, 0, 0),
		Size = UDim2.new(1, -36, 1, 0),
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = field,
	})
	local chevron = IconImage("chevron-down", 16, {
		AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -8, 0.5, 0),
		Theme = { ImageColor3 = "SubText" }, Parent = field,
	})

	local body = MakeBody(B.Root, false)
	local menu = Create("Frame", {
		Name = "Menu",
		Size = UDim2.new(1, 0, 1, 0),
		BackgroundTransparency = 1,
		Parent = body,
	})
	Padding(0, 10, 10, 10, menu)
	Create("Frame", {
		Name = "Line",
		Size = UDim2.new(1, 0, 0, 1),
		Theme = { BackgroundColor3 = "Track", BackgroundTransparency = "TrackT" },
		BorderSizePixel = 0,
		Parent = menu,
	})

	local searchH = 0
	local searchBox
	if cfg.SearchBarEnabled or #E.Values > 8 then
		searchH = 38
		local sf = Field(menu, { Position = UDim2.new(0, 0, 0, 7), Size = UDim2.new(1, 0, 0, 28) })
		IconImage("search", 14, {
			AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 9, 0.5, 0),
			Theme = { ImageColor3 = "Placeholder" }, Parent = sf,
		})
		searchBox = Create("TextBox", {
			Name = "Search",
			Text = "",
			PlaceholderText = "Search...",
			ClearTextOnFocus = false,
			BackgroundTransparency = 1,
			Position = UDim2.new(0, 30, 0, 0),
			Size = UDim2.new(1, -36, 1, 0),
			TextSize = 13,
			Font = "Regular",
			TextXAlignment = Enum.TextXAlignment.Left,
			Theme = { TextColor3 = "Text", PlaceholderColor3 = "Placeholder" },
			Parent = sf,
		})
	end

	local list = Create("ScrollingFrame", {
		Name = "List",
		Position = UDim2.new(0, 0, 0, searchH + 6),
		Size = UDim2.new(1, 0, 0, 0),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 2,
		CanvasSize = UDim2.new(0, 0, 0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Theme = { ScrollBarImageColor3 = "SubText" },
		Parent = menu,
	})
	List(list, 2)

	local items = {}
	local function listHeight()
		local n = 0
		for _, it in ipairs(items) do
			if it.Button.Visible then n = n + 1 end
		end
		return math.max(math.min(n * 34, 238), 30)
	end

	local function restyleItems()
		for _, it in ipairs(items) do
			Restyle(it.Button, 6)
			Spring(it.Check, { ImageTransparency = isSelected(it.Item) and 0 or 1 }, 6, 1)
		end
		display.Text = displayText()
	end

	local function resize()
		local lh = listHeight()
		list.Size = UDim2.new(1, 0, 0, lh)
		if E.Opened then
			Spring(body, { Size = UDim2.new(1, 0, 0, lh + searchH + 16) }, 4.2, 0.8)
		end
	end

	function E:Open()
		if E.Locked then return end
		E.Opened = true
		resize()
		Spring(chevron, { Rotation = 180 }, 4.5, 0.65)
	end

	function E:Close()
		E.Opened = false
		Spring(body, { Size = UDim2.new(1, 0, 0, 0) }, 4.5, 1)
		Spring(chevron, { Rotation = 0 }, 4.5, 0.65)
	end
	E._OnLock = function() E:Close() end

	local function choose(item)
		if E.Locked then return end
		if E.Multi then
			local idx
			for i, x in ipairs(E.Value) do
				if ItemKey(x) == ItemKey(item) then idx = i end
			end
			if idx then
				if #E.Value > 1 or E.AllowNone then table.remove(E.Value, idx) end
			else
				table.insert(E.Value, item)
			end
		else
			if E.Value ~= nil and ItemKey(E.Value) == ItemKey(item) then
				if E.AllowNone then E.Value = nil end
			else
				E.Value = item
			end
			E:Close()
		end
		restyleItems()
		if type(item) == "table" and item.Callback then SafeCall(item.Callback, item) end
		E._Fire(E.Value)
	end

	local function build()
		for _, it in ipairs(items) do it.Button:Destroy() end
		items = {}
		for i, item in ipairs(E.Values) do
			local st = { Hover = false }
			local btn = Create("TextButton", {
				Name = "Option",
				Text = "",
				AutoButtonColor = false,
				Size = UDim2.new(1, 0, 0, 32),
				LayoutOrder = i,
				Theme = {
					BackgroundColor3 = function(th) return isSelected(item) and th.Accent or th.Element end,
					BackgroundTransparency = function(th)
						if isSelected(item) then return th.SelectT end
						return st.Hover and (th.Dark and 0.92 or 0.5) or 1
					end,
				},
				Parent = list,
			})
			Corner(8, btn)
			local off = 10
			if type(item) == "table" and item.Icon and GetIcon(item.Icon) then
				IconImage(item.Icon, 16, { AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 10, 0.5, 0), Parent = btn })
				off = 34
			end
			Text({
				Name = "Label",
				Text = ItemKey(item),
				TextSize = 13,
				Position = UDim2.new(0, off, 0, 0),
				Size = UDim2.new(1, -(off + (cfg.ItemNumber and 96 or 30)), 1, 0),
				TextTruncate = Enum.TextTruncate.AtEnd,
				Parent = btn,
			})
			local check = IconImage("check", 15, {
				AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -10, 0.5, 0),
				ImageTransparency = isSelected(item) and 0 or 1,
				Theme = { ImageColor3 = "Accent" }, Parent = btn,
			})
			if cfg.ItemNumber then ItemNumberBox(btn, cfg.ItemNumber, ItemKey(item), E) end
			btn.MouseEnter:Connect(function() st.Hover = true Restyle(btn, 7) end)
			btn.MouseLeave:Connect(function() st.Hover = false Restyle(btn, 5) end)
			btn.MouseButton1Click:Connect(function() choose(item) end)
			if type(item) == "table" and item.Locked then
				btn.Active = false
				btn.AutoButtonColor = false
			end
			table.insert(items, { Button = btn, Check = check, Item = item })
		end
		if searchBox then searchBox.Text = "" end
		restyleItems()
		resize()
	end

	if searchBox then
		searchBox:GetPropertyChangedSignal("Text"):Connect(function()
			local q = searchBox.Text:lower()
			for _, it in ipairs(items) do
				it.Button.Visible = q == "" or ItemKey(it.Item):lower():find(q, 1, true) ~= nil
			end
			resize()
		end)
	end

	B.Click.MouseButton1Click:Connect(function()
		if E.Locked then return end
		if E.Opened then E:Close() else E:Open() end
	end)

	function E:Refresh(values)
		E.Values = values or E.Values
		if E.Multi then
			local keep = {}
			for _, x in ipairs(E.Value) do
				for _, nv in ipairs(E.Values) do
					if ItemKey(nv) == ItemKey(x) then table.insert(keep, nv) break end
				end
			end
			E.Value = keep
		elseif E.Value ~= nil then
			local found
			for _, nv in ipairs(E.Values) do
				if ItemKey(nv) == ItemKey(E.Value) then found = nv break end
			end
			E.Value = found
		end
		build()
	end
	function E:SetValues(values) E:Refresh(values) end

	function E:Select(val)
		E.Value = normalize(val)
		restyleItems()
		E._Fire(E.Value)
	end
	E.Set = E.Select
	E.SetValue = E.Select

	build()
	return Finalize(E, cfg, host)
end

--------------------------------------------------------------------------
-- Input / Textarea
--------------------------------------------------------------------------
function Elements.Input(host, cfg)
	local area = cfg.Type == "Textarea"
	local E, B = ElementBase(host, cfg, { Type = "Input", Right = area and 0 or (cfg.Width or 180) })
	E.Value = tostring(cfg.Value or "")
	local focused = false

	local parent
	if area then
		local body = MakeBody(B.Root, true)
		Padding(0, 12, 14, 14, body)
		parent = body
	end
	local field = Field(parent or B.Control, { Size = area and UDim2.new(1, 0, 0, cfg.Height or 96) or UDim2.new(1, 0, 1, 0) })
	local focusStroke = Create("UIStroke", {
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Thickness = 1.5,
		Theme = {
			Color = "Accent",
			Transparency = function() return focused and 0.1 or 1 end,
		},
		Parent = field,
	})

	local off = 10
	if cfg.InputIcon and GetIcon(cfg.InputIcon) then
		IconImage(cfg.InputIcon, 15, {
			AnchorPoint = Vector2.new(0, area and 0 or 0.5), Position = UDim2.new(0, 9, area and 0 or 0.5, area and 9 or 0),
			Theme = { ImageColor3 = "Placeholder" }, Parent = field,
		})
		off = 30
	end
	local box = Create("TextBox", {
		Name = "Input",
		Text = E.Value,
		PlaceholderText = cfg.Placeholder or "",
		ClearTextOnFocus = cfg.ClearTextOnFocus or false,
		BackgroundTransparency = 1,
		Position = UDim2.new(0, off, 0, area and 8 or 0),
		Size = UDim2.new(1, -(off + 10), 1, area and -16 or 0),
		TextSize = 13,
		Font = "Regular",
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = area and Enum.TextYAlignment.Top or Enum.TextYAlignment.Center,
		MultiLine = area,
		TextWrapped = area,
		Theme = { TextColor3 = "Text", PlaceholderColor3 = "Placeholder" },
		Parent = field,
	})
	if not area then box.TextTruncate = Enum.TextTruncate.AtEnd end

	local function commit(t)
		if cfg.MaxLength and #t > cfg.MaxLength then t = t:sub(1, cfg.MaxLength) end
		if cfg.Numeric and t ~= "" and not tonumber(t) then
			box.Text = E.Value
			return
		end
		E.Value = t
		E._Fire(t)
	end

	box.Focused:Connect(function()
		if E.Locked then box:ReleaseFocus() return end
		focused = true
		Restyle(focusStroke, 6)
	end)
	box.FocusLost:Connect(function()
		focused = false
		Restyle(focusStroke, 4)
		if E.Locked then box.Text = E.Value return end
		if box.Text ~= E.Value or cfg.Finished then commit(box.Text) end
	end)
	if cfg.Finished == false then
		box:GetPropertyChangedSignal("Text"):Connect(function()
			if focused and box.Text ~= E.Value then commit(box.Text) end
		end)
	end

	function E:Set(t)
		t = t == nil and "" or tostring(t)
		E.Value = t
		box.Text = t
		E._Fire(t)
	end
	E.SetValue = E.Set

	function E:SetPlaceholder(p)
		box.PlaceholderText = p or ""
	end

	E.UIElements.Input = box
	return Finalize(E, cfg, host)
end

--------------------------------------------------------------------------
-- Keybind
--------------------------------------------------------------------------
local function KeyName(k)
	if typeof(k) == "EnumItem" then return k.Name end
	if type(k) == "string" and k ~= "" then return k end
	return "F"
end

function Elements.Keybind(host, cfg)
	local E, B = ElementBase(host, cfg, { Type = "Keybind", Right = 96, Clickable = true })
	E.Value = KeyName(cfg.Value)
	E.Picking = false

	local pill = Field(B.Control, {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.new(0, 0, 0, 28),
		AutomaticSize = Enum.AutomaticSize.X,
		ZIndex = 3,
	})
	Padding(0, 0, 12, 12, pill)
	local pillStroke = Rim(pill, function(th) return E.Picking and 0 or th.ElementStrokeT end)
	local label = Text({
		Name = "Key",
		Text = E.Value,
		Font = "SemiBold",
		TextSize = 13,
		Size = UDim2.new(0, 0, 1, 0),
		AutomaticSize = Enum.AutomaticSize.X,
		TextXAlignment = Enum.TextXAlignment.Center,
		ZIndex = 3,
		Parent = pill,
	})

	local function show()
		label.Text = E.Picking and "..." or E.Value
		Restyle(pillStroke, 6)
	end

	function E:Set(k)
		E.Value = KeyName(k)
		show()
		SafeCall(cfg.ChangedCallback, E.Value)
	end
	E.SetValue = E.Set

	B.Click.MouseButton1Click:Connect(function()
		if E.Locked or E.Picking then return end
		E.Picking = true
		show()
		task.wait(0.15)
		local conn
		conn = UserInputService.InputBegan:Connect(function(input)
			local name
			if input.UserInputType == Enum.UserInputType.Keyboard then
				if input.KeyCode == Enum.KeyCode.Escape then
					name = E.Value
				else
					name = input.KeyCode.Name
				end
			elseif input.UserInputType == Enum.UserInputType.MouseButton1 then
				name = "MouseLeft"
			elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
				name = "MouseRight"
			end
			if name then
				conn:Disconnect()
				E.Picking = false
				E:Set(name)
			end
		end)
	end)

	local conn
	conn = Connect(UserInputService.InputBegan, function(input)
		if not B.Root.Parent then conn:Disconnect() return end
		if E.Picking or E.Locked or UserInputService:GetFocusedTextBox() then return end
		local hit = (input.UserInputType == Enum.UserInputType.Keyboard and input.KeyCode.Name == E.Value)
			or (E.Value == "MouseLeft" and input.UserInputType == Enum.UserInputType.MouseButton1)
			or (E.Value == "MouseRight" and input.UserInputType == Enum.UserInputType.MouseButton2)
		if hit then E._Fire(E.Value) end
	end)

	return Finalize(E, cfg, host)
end

--------------------------------------------------------------------------
-- Colorpicker (SV 面板 + 色相条 + 透明度条 + HEX)
--------------------------------------------------------------------------
local RAINBOW = (function()
	local pts = {}
	for i = 0, 6 do table.insert(pts, { i / 6, Color3.fromHSV((i % 6) / 6, 1, 1) }) end
	return CS(pts)
end)()

function Elements.Colorpicker(host, cfg)
	local E, B = ElementBase(host, cfg, { Type = "Colorpicker", Right = 46, Clickable = true })
	local color = ToColor(cfg.Value or cfg.Default, RGB(96, 165, 250))
	local transp = cfg.Transparency
	local h, s, v = ToHSV(color)
	E.Value = color
	E.Transparency = transp
	E.Opened = false

	local swatch = Create("Frame", {
		Name = "Swatch",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.new(0, 42, 0, 26),
		BackgroundColor3 = color,
		BackgroundTransparency = transp or 0,
		Parent = B.Control,
	})
	Corner(8, swatch)
	Rim(swatch)

	local PICK_H = 140
	local body = MakeBody(B.Root, false)
	local panel = Create("Frame", { Name = "Panel", Size = UDim2.new(1, 0, 1, 0), BackgroundTransparency = 1, Parent = body })
	Padding(2, 12, 14, 14, panel)

	local sideW = transp ~= nil and 56 or 30
	local sv = Create("TextButton", {
		Name = "SV",
		Text = "",
		AutoButtonColor = false,
		Size = UDim2.new(1, -sideW, 0, PICK_H),
		BackgroundColor3 = Color3.fromHSV(h, 1, 1),
		Parent = panel,
	})
	Corner(10, sv)
	local white = Create("Frame", { Size = UDim2.new(1, 0, 1, 0), BackgroundColor3 = WHITE, Parent = sv }, {
		Create("UIGradient", { Transparency = NS({ { 0, 0 }, { 1, 1 } }) }),
	})
	Corner(10, white)
	local black = Create("Frame", { Size = UDim2.new(1, 0, 1, 0), BackgroundColor3 = BLACK, ZIndex = 2, Parent = sv }, {
		Create("UIGradient", { Rotation = 90, Transparency = NS({ { 0, 1 }, { 1, 0 } }) }),
	})
	Corner(10, black)
	local svCursor = Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.new(0, 14, 0, 14),
		BackgroundTransparency = 1,
		ZIndex = 5,
		Parent = sv,
	})
	Corner(UDim.new(1, 0), svCursor)
	Create("UIStroke", { Color = WHITE, Thickness = 2, Parent = svCursor })

	local function bar(name, xOff)
		local b = Create("TextButton", {
			Name = name,
			Text = "",
			AutoButtonColor = false,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, xOff, 0, 0),
			Size = UDim2.new(0, 18, 0, PICK_H),
			BackgroundColor3 = WHITE,
			Parent = panel,
		})
		Corner(9, b)
		local cur = Create("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.new(1, 4, 0, 6),
			BackgroundTransparency = 1,
			ZIndex = 5,
			Parent = b,
		})
		Corner(3, cur)
		Create("UIStroke", { Color = WHITE, Thickness = 2, Parent = cur })
		return b, cur
	end

	local hue, hueCursor = bar("Hue", transp ~= nil and -26 or 0)
	Create("UIGradient", { Rotation = 90, Color = RAINBOW, Parent = hue })
	local alpha, alphaCursor, alphaGrad
	if transp ~= nil then
		alpha, alphaCursor = bar("Alpha", 0)
		alphaGrad = Create("UIGradient", { Rotation = 90, Transparency = NS({ { 0, 0 }, { 1, 0.95 } }), Parent = alpha })
	end

	local row = Create("Frame", {
		Name = "Row",
		Position = UDim2.new(0, 0, 0, PICK_H + 10),
		Size = UDim2.new(1, 0, 0, 28),
		BackgroundTransparency = 1,
		Parent = panel,
	})
	List(row, 8, true, { VerticalAlignment = Enum.VerticalAlignment.Center })
	local hexField = Field(row, { Size = UDim2.new(0, 96, 1, 0), LayoutOrder = 1 })
	Text({ Text = "#", TextSize = 13, Position = UDim2.new(0, 9, 0, 0), Size = UDim2.new(0, 10, 1, 0), Theme = { TextColor3 = "Placeholder" }, Parent = hexField })
	local hexBox = Create("TextBox", {
		Name = "Hex",
		Text = ColorToHex(color),
		ClearTextOnFocus = false,
		BackgroundTransparency = 1,
		Position = UDim2.new(0, 20, 0, 0),
		Size = UDim2.new(1, -24, 1, 0),
		TextSize = 13,
		Font = "SemiBold",
		TextXAlignment = Enum.TextXAlignment.Left,
		Theme = { TextColor3 = "Text" },
		Parent = hexField,
	})
	local rgbLabel = Text({
		Name = "RGB", TextSize = 12, Font = "Regular", LayoutOrder = 2,
		Size = UDim2.new(1, -104, 1, 0), Theme = { TextColor3 = "SubText" }, Parent = row,
	})

	local function update(fire)
		color = Color3.fromHSV(h, s, v)
		E.Value = color
		E.Transparency = transp
		sv.BackgroundColor3 = Color3.fromHSV(h, 1, 1)
		swatch.BackgroundColor3 = color
		swatch.BackgroundTransparency = transp or 0
		svCursor.Position = UDim2.new(s, 0, 1 - v, 0)
		hueCursor.Position = UDim2.new(0.5, 0, h, 0)
		if alpha then
			alpha.BackgroundColor3 = color
			alphaCursor.Position = UDim2.new(0.5, 0, transp, 0)
		end
		hexBox.Text = ColorToHex(color)
		rgbLabel.Text = string.format("RGB  %d, %d, %d%s",
			math.floor(color.R * 255 + 0.5), math.floor(color.G * 255 + 0.5), math.floor(color.B * 255 + 0.5),
			transp ~= nil and string.format("   A %d%%", math.floor((1 - transp) * 100 + 0.5)) or "")
		if fire then E._Fire(color, transp) end
	end

	local function rel(gui, input)
		local p, sz = gui.AbsolutePosition, gui.AbsoluteSize
		return Clamp01((input.Position.X - p.X) / math.max(sz.X, 1)), Clamp01((input.Position.Y - p.Y) / math.max(sz.Y, 1))
	end
	local function svMove(input)
		s, v = rel(sv, input)
		v = 1 - v
		update(true)
	end
	OnDrag(sv, function(i) if E.Locked then return false end svMove(i) end, svMove)
	local function hueMove(input)
		local _, y = rel(hue, input)
		h = math.min(y, 0.999)
		update(true)
	end
	OnDrag(hue, function(i) if E.Locked then return false end hueMove(i) end, hueMove)
	if alpha then
		local function alphaMove(input)
			local _, y = rel(alpha, input)
			transp = y
			update(true)
		end
		OnDrag(alpha, function(i) if E.Locked then return false end alphaMove(i) end, alphaMove)
	end

	hexBox.FocusLost:Connect(function()
		local txt = hexBox.Text:gsub("#", "")
		local ok, c = pcall(Color3.fromHex, txt)
		if ok and c and not E.Locked then
			h, s, v = ToHSV(c)
			update(true)
		else
			hexBox.Text = ColorToHex(color)
		end
	end)

	function E:Open()
		if E.Locked then return end
		E.Opened = true
		Spring(body, { Size = UDim2.new(1, 0, 0, PICK_H + 52) }, 4, 0.8)
	end
	function E:Close()
		E.Opened = false
		Spring(body, { Size = UDim2.new(1, 0, 0, 0) }, 4.5, 1)
	end
	E._OnLock = function() E:Close() end

	B.Click.MouseButton1Click:Connect(function()
		if E.Locked then return end
		if E.Opened then E:Close() else E:Open() end
	end)

	function E:Update(c, t)
		c = ToColor(c, color)
		h, s, v = ToHSV(c)
		if t ~= nil then transp = t end
		update(true)
	end
	E.Set = E.Update
	E.SetValue = E.Update
	E.SetValueRGB = E.Update

	update(false)
	return Finalize(E, cfg, host)
end

--------------------------------------------------------------------------
-- Button
--------------------------------------------------------------------------
function Elements.Button(host, cfg)
	local E, B = ElementBase(host, cfg, { Type = "Button", Right = 22, Clickable = true })
	local arrow = IconImage(cfg.RightIcon or "chevron-right", 18, {
		AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, 0, 0.5, 0),
		Theme = { ImageColor3 = "SubText" }, Parent = B.Control,
	})
	B.Click.MouseButton1Click:Connect(function()
		if E.Locked then return end
		Set(arrow, { Position = UDim2.new(1, 5, 0.5, 0) })
		Spring(arrow, { Position = UDim2.new(1, 0, 0.5, 0) }, 3.5, 0.4)
		E:Highlight()
		task.spawn(E._Fire)
	end)
	function E:Fire() E._Fire() end
	return Finalize(E, cfg, host)
end

--------------------------------------------------------------------------
-- Paragraph (可带图片 / 缩略图 / 按钮组)
--------------------------------------------------------------------------
local function PillButton(parent, b, order)
	local primary = b.Variant ~= "Secondary" and b.Variant ~= "Tertiary"
	local btn = Create("TextButton", {
		Name = "Button",
		Text = "",
		AutoButtonColor = false,
		Size = UDim2.new(0, 0, 0, 32),
		AutomaticSize = Enum.AutomaticSize.X,
		LayoutOrder = order or 1,
		Theme = {
			-- 主按钮底色为白, 由子级渐变上色
			BackgroundColor3 = primary and function() return WHITE end or "Element",
			BackgroundTransparency = function(th)
				if b.Variant == "Tertiary" then return 1 end
				return primary and 0 or math.max(th.ElementT - 0.04, 0)
			end,
		},
		Parent = parent,
	})
	Corner(10, btn)
	if primary then
		local g = Create("UIGradient", { Parent = btn })
		Bind(g, { Color = AccentSequence })
	else
		Rim(btn, "ElementStrokeT")
	end
	Padding(0, 0, 14, 14, btn)
	List(btn, 6, true, { VerticalAlignment = Enum.VerticalAlignment.Center })
	if b.Icon and GetIcon(b.Icon) then
		IconImage(b.Icon, 15, { LayoutOrder = 1, Theme = { ImageColor3 = primary and "OnAccent" or "Text" }, Parent = btn })
	end
	Text({
		Text = b.Title or "Button", Font = "SemiBold", TextSize = 13, LayoutOrder = 2,
		Size = UDim2.new(0, 0, 1, 0), AutomaticSize = Enum.AutomaticSize.X,
		Theme = { TextColor3 = primary and "OnAccent" or "Text" }, Parent = btn,
	})
	PressScale(btn)
	return btn
end

function Elements.Paragraph(host, cfg)
	local E, B = ElementBase(host, cfg, { Type = "Paragraph" })
	if cfg.Thumbnail then
		local thumb = Create("ImageLabel", {
			Name = "Thumbnail",
			Image = GetIcon(cfg.Thumbnail) or tostring(cfg.Thumbnail),
			Size = UDim2.new(1, 0, 0, cfg.ThumbnailSize or 120),
			BackgroundTransparency = 1,
			ScaleType = Enum.ScaleType.Crop,
			LayoutOrder = 0,
			Parent = B.Root,
		})
		Corner(12, thumb)
		E.UIElements.Thumbnail = thumb
	end
	if cfg.Buttons and #cfg.Buttons > 0 then
		local row = MakeBody(B.Root, true)
		Padding(0, 12, 14, 14, row)
		List(row, 8, true, { Wraps = true })
		for i, b in ipairs(cfg.Buttons) do
			local btn = PillButton(row, b, i)
			btn.MouseButton1Click:Connect(function()
				if E.Locked then return end
				task.spawn(SafeCall, b.Callback)
			end)
		end
	end
	function E:SetImage(img)
		if B.Icon then B.Icon.Image = GetIcon(img) or "" end
	end
	function E:SetThumbnail(img)
		if E.UIElements.Thumbnail then E.UIElements.Thumbnail.Image = GetIcon(img) or tostring(img) end
	end
	return Finalize(E, cfg, host)
end

--------------------------------------------------------------------------
-- Code
--------------------------------------------------------------------------
function Elements.Code(host, cfg)
	cfg.Title = cfg.Title or "Code"
	local E, B = ElementBase(host, cfg, { Type = "Code", Right = 30, ControlHeight = 30 })
	E.Code = cfg.Code or ""
	local copy = Create("ImageButton", {
		Name = "Copy",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.new(0, 28, 0, 28),
		Image = "",
		Theme = { BackgroundColor3 = "Field", BackgroundTransparency = "FieldT" },
		Parent = B.Control,
	})
	Corner(8, copy)
	local copyIcon = IconImage("copy", 15, {
		AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.5, 0),
		Theme = { ImageColor3 = "SubText" }, Parent = copy,
	})
	local body = MakeBody(B.Root, true)
	Padding(0, 12, 14, 14, body)
	local box = Field(body, { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y })
	Padding(10, 10, 12, 12, box)
	local label = Create("TextLabel", {
		Name = "Code",
		Text = E.Code,
		Font = Enum.Font.Code,
		TextSize = 13,
		RichText = false,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Theme = { TextColor3 = "Text" },
		Parent = box,
	})
	copy.MouseButton1Click:Connect(function()
		pcall(function() (setclipboard or toclipboard)(E.Code) end)
		copyIcon.Image = GetIcon("check") or ""
		task.delay(1.2, function() copyIcon.Image = GetIcon("copy") or "" end)
		SafeCall(cfg.OnCopy)
	end)
	function E:SetCode(code)
		E.Code = code or ""
		label.Text = E.Code
	end
	E.Set = E.SetCode
	return Finalize(E, cfg, host)
end

--------------------------------------------------------------------------
-- ProgressBar
--------------------------------------------------------------------------
function Elements.ProgressBar(host, cfg)
	local v = cfg.Value
	local min, max, cur
	if type(v) == "table" then min, max, cur = v.Min, v.Max, v.Default else min, max, cur = cfg.Min, cfg.Max, v end
	min, max = tonumber(min) or 0, tonumber(max) or 100
	cur = tonumber(cur) or min
	local E, B = ElementBase(host, cfg, { Type = "ProgressBar", Right = 56 })
	local pct = Text({
		Name = "Percent", Font = "SemiBold", TextSize = 13, Size = UDim2.new(1, 0, 1, 0),
		TextXAlignment = Enum.TextXAlignment.Right, Theme = { TextColor3 = "SubText" }, Parent = B.Control,
	})
	local body = MakeBody(B.Root, true)
	Padding(0, 14, 14, 14, body)
	local track = Create("Frame", {
		Name = "Track",
		Size = UDim2.new(1, 0, 0, 8),
		Theme = { BackgroundColor3 = "Track", BackgroundTransparency = "TrackT" },
		Parent = body,
	})
	Corner(UDim.new(1, 0), track)
	local fill = AccentFill(track, { Name = "Fill", Size = UDim2.new(0, 0, 1, 0) })
	Corner(UDim.new(1, 0), fill)

	local function render(instant)
		local p = Clamp01((cur - min) / math.max(max - min, 1e-9))
		E.Value = cur
		pct.Text = tostring(math.floor(p * 100 + 0.5)) .. "%"
		if instant then Set(fill, { Size = UDim2.new(p, 0, 1, 0) })
		else Spring(fill, { Size = UDim2.new(p, 0, 1, 0) }, 2.5, 0.85) end
	end
	function E:Set(x)
		cur = math.clamp(tonumber(x) or cur, min, max)
		render(false)
		E._Fire(cur)
	end
	E.SetValue = E.Set
	function E:Get() return cur end
	E.GetValue = E.Get
	function E:GetPercentage() return (cur - min) / math.max(max - min, 1e-9) * 100 end
	function E:SetRange(a, b) min, max = tonumber(a) or min, tonumber(b) or max render(false) end
	function E:SetMin(a) E:SetRange(a, max) end
	function E:SetMax(b) E:SetRange(min, b) end
	render(true)
	return Finalize(E, cfg, host)
end

--------------------------------------------------------------------------
-- 简单元素: Label / Divider / Space / Image
--------------------------------------------------------------------------
local function SimpleObject(host, frame, kind)
	local O = { __type = kind, Type = kind, ElementFrame = frame }
	function O:Destroy() frame:Destroy() end
	function O:SetVisible(v) frame.Visible = v and true or false end
	host:_Added(O)
	return O
end

function HostMethods:Label(a, b)
	local cfg = NormalizeArgs(a, b)
	local label = Text({
		Name = "Label",
		Text = cfg.Title or cfg.Text or "",
		TextSize = cfg.TextSize or 14,
		Font = "Regular",
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		TextWrapped = true,
		LayoutOrder = self:_Order(),
		Theme = { TextColor3 = cfg.Color and function() return ResolveColor(cfg.Color) end or "SubText" },
		Parent = self.Container,
	})
	Padding(2, 2, 6, 6, label)
	local O = SimpleObject(self, label, "Label")
	function O:Set(t) label.Text = t and tostring(t) or "" end
	O.SetTitle = O.Set
	O.SetText = O.Set
	return O
end

function HostMethods:Divider()
	local holder = Create("Frame", {
		Name = "Divider",
		Size = UDim2.new(1, 0, 0, 9),
		BackgroundTransparency = 1,
		LayoutOrder = self:_Order(),
		Parent = self.Container,
	})
	Create("Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 0, 0.5, 0),
		Size = UDim2.new(1, 0, 0, 1),
		BorderSizePixel = 0,
		Theme = { BackgroundColor3 = "Text" },
		BackgroundTransparency = 0.82,
		Parent = holder,
	}, {
		Create("UIGradient", { Transparency = NS({ { 0, 1 }, { 0.15, 0 }, { 0.85, 0 }, { 1, 1 } }) }),
	})
	return SimpleObject(self, holder, "Divider")
end

function HostMethods:Space(cfg)
	cfg = type(cfg) == "table" and cfg or {}
	local f = Create("Frame", {
		Name = "Space",
		Size = UDim2.new(1, 0, 0, 6 * (cfg.Columns or 1)),
		BackgroundTransparency = 1,
		LayoutOrder = self:_Order(),
		Parent = self.Container,
	})
	return SimpleObject(self, f, "Space")
end

function HostMethods:Image(cfg)
	cfg = type(cfg) == "table" and cfg or { Image = cfg }
	local img = Create("ImageLabel", {
		Name = "Image",
		Image = GetIcon(cfg.Image) or tostring(cfg.Image or ""),
		Size = UDim2.new(1, 0, 0, 100),
		BackgroundTransparency = 1,
		ScaleType = Enum.ScaleType.Crop,
		LayoutOrder = self:_Order(),
		Parent = self.Container,
	})
	Corner(cfg.Radius or 12, img)
	Create("UIAspectRatioConstraint", { AspectRatio = cfg.AspectRatio or (16 / 9), Parent = img })
	local O = SimpleObject(self, img, "Image")
	function O:SetImage(i) img.Image = GetIcon(i) or tostring(i) end
	return O
end

--------------------------------------------------------------------------
-- 元素方法注册 (WindUI 名称 + Fluent / meyyUI 风格别名)
--------------------------------------------------------------------------
local function RegisterElement(name, ctor, aliases)
	local fn = function(self, a, b)
		return ctor(self, NormalizeArgs(a, b))
	end
	HostMethods[name] = fn
	for _, alias in ipairs(aliases or {}) do
		HostMethods[alias] = fn
	end
end

RegisterElement("Toggle", Elements.Toggle, { "AddToggle", "AddSwitch", "CreateToggle", "CreateSwitch" })
RegisterElement("Slider", Elements.Slider, { "AddSlider", "CreateSlider" })
RegisterElement("Dropdown", Elements.Dropdown, { "AddDropdown", "AddSelector", "CreateDropdown" })
RegisterElement("Input", Elements.Input, { "AddInput", "AddTextbox", "CreateInput" })
RegisterElement("Keybind", Elements.Keybind, { "AddKeybind", "CreateKeybind" })
RegisterElement("Colorpicker", Elements.Colorpicker, { "AddColorpicker", "AddColorPicker", "CreateColorpicker" })
RegisterElement("Button", Elements.Button, { "AddButton", "CreateButton" })
RegisterElement("Paragraph", Elements.Paragraph, { "AddParagraph", "CreateParagraph" })
RegisterElement("Code", Elements.Code, { "AddCode" })
RegisterElement("ProgressBar", Elements.ProgressBar, { "AddProgressBar", "Progress" })

function HostMethods:AddMultiDropdown(a, b)
	local cfg = NormalizeArgs(a, b)
	cfg.Multi = true
	return Elements.Dropdown(self, cfg)
end
HostMethods.CreateMultiDropdown = HostMethods.AddMultiDropdown
HostMethods.AddLabel = HostMethods.Label
HostMethods.CreateLabel = HostMethods.Label
HostMethods.AddDivider = HostMethods.Divider
HostMethods.AddSpace = HostMethods.Space

--------------------------------------------------------------------------
-- Section (可折叠, Box = true 时带玻璃底板)
--------------------------------------------------------------------------
function HostMethods:Section(a, b)
	local cfg = type(a) == "string" and { Title = a } or NormalizeArgs(a, b)
	local window, tab = self.Window, self.Tab
	local frame = Create("Frame", {
		Name = "Section",
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		LayoutOrder = self:_Order(),
		Parent = self.Container,
	})
	List(frame, 8)

	local header = Create("TextButton", {
		Name = "Header",
		Text = "",
		AutoButtonColor = false,
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 1,
		Parent = frame,
	})
	Padding(8, 0, 4, 4, header)
	local off = 0
	if cfg.Icon and GetIcon(cfg.Icon) then
		IconImage(cfg.Icon, 18, {
			Position = UDim2.new(0, 0, 0, 1),
			Theme = { ImageColor3 = cfg.IconThemed == false and "Text" or "Accent" }, Parent = header,
		})
		off = 26
	else
		local mark = AccentFill(header, {
			Name = "Mark",
			Position = UDim2.new(0, 0, 0, 2),
			Size = UDim2.new(0, 3, 0, 16),
		})
		Corner(UDim.new(1, 0), mark)
		mark:FindFirstChildWhichIsA("UIGradient").Rotation = 90
		off = 11
	end
	local labels = Create("Frame", {
		Name = "Labels",
		Position = UDim2.new(0, off, 0, 0),
		Size = UDim2.new(1, -(off + 24), 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Parent = header,
	})
	List(labels, 2)
	local xAlign = cfg.TextXAlignment
	if type(xAlign) == "string" then xAlign = Enum.TextXAlignment[xAlign] end
	local title = Text({
		Name = "Title",
		Text = cfg.Title or "",
		Font = "SemiBold",
		TextSize = cfg.TextSize or 15,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		TextWrapped = true,
		TextXAlignment = xAlign or Enum.TextXAlignment.Left,
		LayoutOrder = 1,
		Parent = labels,
	})
	local desc = Text({
		Name = "Desc",
		Text = cfg.Desc or "",
		Font = "Regular",
		TextSize = cfg.DescTextSize or 13,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		TextWrapped = true,
		TextXAlignment = xAlign or Enum.TextXAlignment.Left,
		Visible = cfg.Desc ~= nil and cfg.Desc ~= "",
		LayoutOrder = 2,
		Theme = { TextColor3 = "SubText" },
		Parent = labels,
	})
	local chevron = IconImage("chevron-down", 16, {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 2),
		Visible = false,
		Theme = { ImageColor3 = "SubText" },
		Parent = header,
	})

	local body = Create("Frame", {
		Name = "Body",
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		LayoutOrder = 2,
		Visible = false,
		Parent = frame,
	})
	local inner = Create("Frame", {
		Name = "Inner",
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Parent = body,
	})
	if cfg.Box then
		Bind(inner, { BackgroundColor3 = "Panel", BackgroundTransparency = "PanelT" })
		Corner(14, inner)
		Rim(inner, "ElementStrokeT")
		Padding(8, 8, 8, 8, inner)
	end
	List(inner, 8)

	local S = NewHost(window, tab, inner, {
		_ParentHost = self,
		__type = "Section",
		Title = cfg.Title,
		Opened = cfg.Opened ~= false,
		Count = 0,
		ElementFrame = frame,
		UIElements = { Main = frame, Header = header, Title = title, Body = body },
	})
	local animating = 0

	function S:_Added()
		S.Count = S.Count + 1
		chevron.Visible = true
		chevron.Rotation = S.Opened and 0 or -90
		if S.Opened then body.Visible = true end
	end

	function S:Open()
		if S.Opened then return end
		S.Opened = true
		if S.Count == 0 then return end
		animating = animating + 1
		local my = animating
		body.Visible = true
		body.AutomaticSize = Enum.AutomaticSize.None
		body.ClipsDescendants = true
		Spring(body, { Size = UDim2.new(1, 0, 0, inner.AbsoluteSize.Y / EffectiveScale(body)) }, 3.6, 0.85)
		Spring(chevron, { Rotation = 0 }, 4.5, 0.65)
		task.delay(0.45, function()
			if my == animating and S.Opened then
				Set(body, { Size = UDim2.new(1, 0, 0, 0) })
				body.AutomaticSize = Enum.AutomaticSize.Y
				body.ClipsDescendants = false
			end
		end)
	end

	function S:Close()
		if not S.Opened then return end
		S.Opened = false
		if S.Count == 0 then return end
		animating = animating + 1
		local my = animating
		local hgt = body.AbsoluteSize.Y / EffectiveScale(body)
		body.AutomaticSize = Enum.AutomaticSize.None
		body.ClipsDescendants = true
		Set(body, { Size = UDim2.new(1, 0, 0, hgt) })
		Spring(body, { Size = UDim2.new(1, 0, 0, 0) }, 4, 1)
		Spring(chevron, { Rotation = -90 }, 4.5, 0.65)
		task.delay(0.35, function()
			if my == animating and not S.Opened then body.Visible = false end
		end)
	end

	header.MouseButton1Click:Connect(function()
		if S.Count == 0 then return end
		if S.Opened then S:Close() else S:Open() end
	end)

	function S:SetTitle(t)
		S.Title = t
		title.Text = t or ""
	end
	function S:SetDesc(d)
		desc.Text = d or ""
		desc.Visible = d ~= nil and d ~= ""
	end
	function S:SetVisible(v) frame.Visible = v and true or false end
	function S:Destroy() frame:Destroy() end

	self:_Added(S)
	return S
end
HostMethods.AddSection = HostMethods.Section
HostMethods.CreateSection = HostMethods.Section

--------------------------------------------------------------------------
-- Group (横向并排)
--------------------------------------------------------------------------
function HostMethods:Group()
	local frame = Create("Frame", {
		Name = "Group",
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		LayoutOrder = self:_Order(),
		Parent = self.Container,
	})
	List(frame, 8, true)
	local G = NewHost(self.Window, self.Tab, frame, { __type = "Group", Items = {}, ElementFrame = frame, _ParentHost = self })
	function G:_Added(E)
		local f = E.ElementFrame
		if not f then return end
		table.insert(G.Items, f)
		local n = #G.Items
		for _, item in ipairs(G.Items) do
			item.Size = UDim2.new(1 / n, -8 * (n - 1) / n, item.Size.Y.Scale, item.Size.Y.Offset)
		end
	end
	function G:Destroy() frame:Destroy() end
	self:_Added(G)
	return G
end

--------------------------------------------------------------------------
-- 窗口
--------------------------------------------------------------------------
WindUI.Strings = {
	CloseTitle = "关闭窗口",
	CloseContent = "确定要关闭窗口吗? 关闭后需要重新执行脚本才能再次打开。",
	Cancel = "取消",
	Close = "关闭",
	Hidden = "界面已隐藏",
	Reopen = "按 %s 重新打开",
	Search = "搜索...",
	Anonymous = "匿名用户",
}

local TOPBAR = 52
local SUBBAR = 40

-- 通用对话框 (窗口内 Dialog / 全屏 Popup 共用)
local function ShowDialog(parent, cfg, z, radius)
	z = z or 60
	local D = { Closed = false }
	local layer = Create("Frame", {
		Name = "DialogLayer",
		Size = UDim2.new(1, 0, 1, 0),
		BackgroundTransparency = 1,
		ZIndex = z,
		Parent = parent,
	})
	local backdrop = Create("TextButton", {
		Name = "Backdrop",
		Text = "",
		AutoButtonColor = false,
		Size = UDim2.new(1, 0, 1, 0),
		BackgroundTransparency = 1,
		ZIndex = z,
		Theme = { BackgroundColor3 = "Backdrop" },
		Parent = layer,
	})
	-- 窗口内对话框: 遮罩跟窗口一样圆角 (窗口不再用 CanvasGroup 裁剪)
	if radius then Corner(radius, backdrop) end
	local card = Create("CanvasGroup", {
		Name = "Dialog",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 0),
		Size = UDim2.new(0, cfg.Width or 340, 0, 120),
		GroupTransparency = 1,
		ZIndex = z + 1,
		Theme = {
			BackgroundColor3 = "Glass",
			BackgroundTransparency = function(th) return math.min(GlassT(th), 0.1) end,
		},
		Parent = layer,
	})
	Corner(18, card)
	Sheen(card, 18, z + 1)
	local rimHolder = Create("Frame", {
		Position = UDim2.new(0, 1, 0, 1), Size = UDim2.new(1, -2, 1, -2),
		BackgroundTransparency = 1, ZIndex = z + 2, Parent = card,
	})
	Corner(17, rimHolder)
	Rim(rimHolder)
	local scale = Create("UIScale", { Scale = 0.88, Parent = card })

	local content = Create("Frame", {
		Name = "Content",
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		ZIndex = z + 3,
		Parent = card,
	})
	Padding(20, 18, 20, 20, content)
	List(content, 10)
	FollowHeight(card, content)

	local titleRow = Create("Frame", {
		Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1, LayoutOrder = 1, ZIndex = z + 3, Parent = content,
	})
	local tOff = 0
	if cfg.Icon and GetIcon(cfg.Icon) then
		IconImage(cfg.Icon, 22, { ZIndex = z + 3, Theme = { ImageColor3 = "Accent" }, Parent = titleRow })
		tOff = 32
	end
	Text({
		Text = cfg.Title or "", Font = "SemiBold", TextSize = 18, ZIndex = z + 3,
		Position = UDim2.new(0, tOff, 0, 0), Size = UDim2.new(1, -tOff, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y, TextWrapped = true, Parent = titleRow,
	})
	if cfg.Content and cfg.Content ~= "" then
		Text({
			Text = tostring(cfg.Content), TextSize = 14, Font = "Regular", ZIndex = z + 3, LayoutOrder = 2,
			Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, TextWrapped = true,
			Theme = { TextColor3 = "SubText" }, Parent = content,
		})
	end
	local row = Create("Frame", {
		Size = UDim2.new(1, 0, 0, 32), BackgroundTransparency = 1, LayoutOrder = 3, ZIndex = z + 3, Parent = content,
	})
	List(row, 8, true, { HorizontalAlignment = Enum.HorizontalAlignment.Right })

	function D:Close()
		if D.Closed then return end
		D.Closed = true
		Spring(backdrop, { BackgroundTransparency = 1 }, 4, 1)
		Spring(scale, { Scale = 0.92 }, 5, 1)
		Tween(card, 0.15, { GroupTransparency = 1 })
		task.delay(0.25, function() layer:Destroy() end)
	end

	for i, b in ipairs(cfg.Buttons or {}) do
		local btn = PillButton(row, b, i)
		btn.ZIndex = z + 4
		for _, d in ipairs(btn:GetDescendants()) do
			if d:IsA("GuiObject") then d.ZIndex = z + 4 end
		end
		btn.MouseButton1Click:Connect(function()
			D:Close()
			task.spawn(SafeCall, b.Callback)
		end)
	end

	Spring(backdrop, { BackgroundTransparency = WindUI.Theme.BackdropT }, 4, 1)
	Spring(scale, { Scale = 1 }, 3.4, 0.62)
	Tween(card, 0.2, { GroupTransparency = 0 })
	return D
end

function WindUI:Popup(cfg)
	return ShowDialog(GetOverlay(), cfg or {}, 30)
end

local TabMethods = setmetatable({}, { __index = HostMethods })
local TabMT = { __index = TabMethods }
local WindowMethods = {}
local WindowMT = { __index = WindowMethods }

function WindUI:CreateWindow(cfg)
	cfg = cfg or {}
	if cfg.Theme and self.Themes[cfg.Theme] then
		self.Theme = self.Themes[cfg.Theme]
		self.CurrentThemeName = cfg.Theme
	end
	if cfg.Transparent == true then self.Transparency = 0.72 end
	if cfg.Acrylic then self.Acrylic = true end
	if cfg.Font then self:SetFont(cfg.Font) end

	local size = cfg.Size or UDim2.fromOffset(620, 460)
	local W = setmetatable({
		Title = cfg.Title or "LiquidGlass",
		Author = cfg.Author,
		Icon = cfg.Icon,
		Folder = cfg.Folder or cfg.Title or "LiquidGlass",
		Tabs = {},
		Flags = {},
		AllElements = {},
		Closed = false,
		Destroyed = false,
		IsFullscreen = false,
		Maximized = false,
		Resizable = cfg.Resizable ~= false,
		MinSize = cfg.MinSize or Vector2.new(460, 340),
		MaxSize = cfg.MaxSize or Vector2.new(1200, 860),
		ToggleKey = cfg.ToggleKey or Enum.KeyCode.RightShift,
		SideBarWidth = cfg.SideBarWidth or 190,
		UIElements = {},
		_open = {}, _close = {}, _destroy = {}, _conns = {},
		_sideOrder = 0,
	}, WindowMT)
	-- 侧边栏里标签 / 分隔线 / 分组按创建顺序排列
	local function NextSideOrder()
		W._sideOrder = W._sideOrder + 1
		return W._sideOrder
	end
	table.insert(self.Windows, W)
	self.Window = W
	local R = cfg.Radius or 18
	local sideW = W.SideBarWidth

	local gui = NewScreenGui("LiquidGlass", 10000)
	W.ScreenGui = gui

	local root = Create("Frame", {
		Name = "Window",
		BackgroundTransparency = 1,
		Size = size,
		Position = UDim2.new(0.5, -size.X.Offset / 2, 0.5, -size.Y.Offset / 2),
		Parent = gui,
	})
	local userScale = Create("UIScale", { Name = "UserScale", Scale = 1, Parent = root })
	local scaler = Create("Frame", {
		Name = "Scaler",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 0),
		Size = UDim2.new(1, 0, 1, 0),
		BackgroundTransparency = 1,
		Parent = root,
	})
	-- 动画只缩放不含文字的玻璃外壳 (shell); 内容层 (canvas) 不在缩放节点下, 动画期间隐藏。
	-- 缩放会让所有文字每帧按新像素尺寸重新排版 / 光栅化, 内容一多就掉帧; 平移则很便宜。
	local shell = Create("Frame", {
		Name = "Shell",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 0),
		Size = UDim2.new(1, 0, 1, 0),
		BackgroundTransparency = 1,
		ZIndex = 1,
		Parent = scaler,
	})
	local animScale = Create("UIScale", { Name = "AnimScale", Scale = 0, Parent = shell })
	local shadow = Shadow(shell, 110, 0)
	Bind(shadow, { ImageTransparency = function(t) return W.Closed and 1 or t.ShadowT end })

	-- 内容层: 普通 Frame (不用 CanvasGroup, 它每次变化都要整窗重绘贴图)
	local canvas = Create("Frame", {
		Name = "Canvas",
		Size = UDim2.new(1, 0, 1, 0),
		BackgroundTransparency = 1,
		Visible = false,
		ZIndex = 2,
		Parent = scaler,
	})

	W.Root = root
	W.Size = root.Size
	W.Position = root.Position
	W.UIElements.Main = root
	W.UIElements.Canvas = canvas
	W.UIElements.Shell = shell

	-- 玻璃分层 (都在 shell 里, 没有文字)
	local bgImage = Create("ImageLabel", {
		Name = "BackgroundImage",
		Size = UDim2.new(1, 0, 1, 0),
		BackgroundTransparency = 1,
		Image = cfg.Background and (GetIcon(cfg.Background) or tostring(cfg.Background)) or "",
		ImageTransparency = cfg.BackgroundImageTransparency or 0,
		ScaleType = Enum.ScaleType.Crop,
		Visible = cfg.Background ~= nil,
		ZIndex = 0,
		Parent = shell,
	})
	Corner(R, bgImage)
	local base = Create("Frame", {
		Name = "Glass",
		Size = UDim2.new(1, 0, 1, 0),
		BorderSizePixel = 0,
		ZIndex = 1,
		Theme = { BackgroundColor3 = "Glass", BackgroundTransparency = GlassT },
		Parent = shell,
	})
	Corner(R, base)
	-- 纵向明暗: 顶部亮、底部略暗, 玻璃更有厚度
	local shade = Create("UIGradient", { Rotation = 90, Parent = base })
	Bind(shade, { Color = function(t) return CS({ { 0, WHITE }, { 1, t.GlassShade } }) end })
	-- 环境光: 左上角透出主题色, 右下角透出渐变副色, 中间留空;
	-- 玻璃越透明 (透明度滑块 / 模糊) 光也跟着变淡, 不会盖住后面的画面
	do
		local glow = Create("Frame", {
			Name = "Glow",
			Size = UDim2.new(1, 0, 1, 0),
			BackgroundColor3 = WHITE,
			BorderSizePixel = 0,
			ZIndex = 1,
			Parent = shell,
		})
		Corner(R, glow)
		local glowGrad = Create("UIGradient", { Rotation = 38, Parent = glow })
		W._glowGrad = glowGrad
		Bind(glowGrad, {
			Color = AccentSequence,
			Transparency = function(t)
				local k = 1 - GlassT(t) * 0.6
				local a, b = 1 - (1 - (t.GlowT or 1)) * k, 1 - (1 - (t.GlowT2 or 1)) * k
				return NS({ { 0, a }, { 0.44, 1 }, { 0.6, 1 }, { 1, b } })
			end,
		})
	end

	Noise(shell, R, 1)
	Sheen(shell, R, 2)
	local rimFrame = Create("Frame", {
		Name = "Rim",
		Position = UDim2.new(0, 1, 0, 1),
		Size = UDim2.new(1, -2, 1, -2),
		BackgroundTransparency = 1,
		ZIndex = 50,
		Parent = shell,
	})
	Corner(R - 1, rimFrame)
	Rim(rimFrame, "StrokeT", 1.2)
	-- 高光边内侧再压一道暗线, 形成玻璃边缘的折射厚度
	local innerEdge = Create("Frame", {
		Name = "InnerEdge",
		Position = UDim2.new(0, 2, 0, 2),
		Size = UDim2.new(1, -4, 1, -4),
		BackgroundTransparency = 1,
		ZIndex = 50,
		Parent = shell,
	})
	Corner(R - 2, innerEdge)
	Create("UIStroke", { Color = BLACK, Thickness = 1, Theme = { Transparency = "InnerT" }, Parent = innerEdge })

	------------------------------------------------------------------
	-- 顶栏
	------------------------------------------------------------------
	local topbar = Create("Frame", {
		Name = "Topbar",
		Size = UDim2.new(1, 0, 0, TOPBAR),
		BackgroundTransparency = 1,
		ZIndex = 5,
		Parent = canvas,
	})
	local mac = cfg.Topbar and cfg.Topbar.ButtonsType == "Mac"
	local titleHolder = Create("Frame", {
		Name = "TitleHolder",
		Position = UDim2.new(0, mac and 84 or 18, 0, 0),
		Size = UDim2.new(1, -(mac and 84 or 18) - 150, 1, 0),
		BackgroundTransparency = 1,
		ZIndex = 5,
		Parent = topbar,
	})
	List(titleHolder, 10, true, { VerticalAlignment = Enum.VerticalAlignment.Center })
	local windowIcon
	if cfg.Icon and GetIcon(cfg.Icon) then
		if IsLucide(cfg.Icon) and cfg.IconThemed ~= false then
			-- 主题色渐变图标块
			local chip = Create("Frame", {
				Name = "IconChip",
				Size = UDim2.new(0, 30, 0, 30),
				BackgroundColor3 = WHITE,
				LayoutOrder = 1,
				ZIndex = 5,
				Parent = titleHolder,
			})
			Corner(9, chip)
			Bind(Create("UIGradient", { Rotation = 45, Parent = chip }), { Color = AccentSequence })
			Rim(chip, "StrokeT")
			windowIcon = IconImage(cfg.Icon, 17, {
				AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.5, 0), ZIndex = 6,
				Theme = { ImageColor3 = "OnAccent" }, Parent = chip,
			})
		else
			local isz = cfg.IconSize or 26
			windowIcon = IconImage(cfg.Icon, isz, {
				LayoutOrder = 1, ZIndex = 5,
				Theme = { ImageColor3 = function() return WHITE end },
				Parent = titleHolder,
			})
			Corner(cfg.IconRadius or 8, windowIcon)
		end
	end
	local titles = Create("Frame", {
		Name = "Titles",
		Size = UDim2.new(0, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.XY,
		BackgroundTransparency = 1,
		LayoutOrder = 2,
		ZIndex = 5,
		Parent = titleHolder,
	})
	List(titles, 1)
	local titleLabel = Text({
		Name = "Title", Text = W.Title, Font = "Bold", TextSize = 15, ZIndex = 5, LayoutOrder = 1,
		Size = UDim2.new(0, 0, 0, 18), AutomaticSize = Enum.AutomaticSize.X, Parent = titles,
		Theme = { TextColor3 = function() return WHITE end },
	})
	Bind(Create("UIGradient", { Parent = titleLabel }), { Color = TitleSequence })
	local authorLabel = Text({
		Name = "Author", Text = W.Author or "", Font = "Regular", TextSize = 12, ZIndex = 5, LayoutOrder = 2,
		Size = UDim2.new(0, 0, 0, 14), AutomaticSize = Enum.AutomaticSize.X, Visible = W.Author ~= nil and W.Author ~= "",
		Theme = { TextColor3 = "SubText" }, Parent = titles,
	})
	local tagHolder = Create("Frame", {
		Name = "Tags",
		Size = UDim2.new(0, 0, 0, 22),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundTransparency = 1,
		LayoutOrder = 3,
		ZIndex = 5,
		Parent = titleHolder,
	})
	List(tagHolder, 6, true, { VerticalAlignment = Enum.VerticalAlignment.Center })

	local buttons = Create("Frame", {
		Name = "Buttons",
		AnchorPoint = mac and Vector2.new(0, 0.5) or Vector2.new(1, 0.5),
		Position = mac and UDim2.new(0, 18, 0.5, 0) or UDim2.new(1, -14, 0.5, 0),
		Size = UDim2.new(0, 0, 0, 30),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundTransparency = 1,
		ZIndex = 6,
		Parent = topbar,
	})
	List(buttons, mac and 8 or 6, true, {
		VerticalAlignment = Enum.VerticalAlignment.Center,
		HorizontalAlignment = mac and Enum.HorizontalAlignment.Left or Enum.HorizontalAlignment.Right,
	})
	local customButtons = Create("Frame", {
		Name = "Custom",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = mac and UDim2.new(1, -14, 0.5, 0) or UDim2.new(1, -124, 0.5, 0),
		Size = UDim2.new(0, 0, 0, 30),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundTransparency = 1,
		ZIndex = 6,
		Parent = topbar,
	})
	List(customButtons, 6, true, { VerticalAlignment = Enum.VerticalAlignment.Center, HorizontalAlignment = Enum.HorizontalAlignment.Right })
	W.TopbarButtons = {}

	local MacColors = { Close = RGB(255, 95, 87), Minimize = RGB(254, 188, 46), Fullscreen = RGB(40, 200, 64) }
	local function TopButton(parent, name, icon, order, callback, danger, macStyle)
		local st = { Hover = false }
		local bsize = macStyle and 13 or 30
		local b = Create("TextButton", {
			Name = name,
			Text = "",
			AutoButtonColor = false,
			Size = UDim2.new(0, bsize, 0, bsize),
			LayoutOrder = order or 0,
			ZIndex = 6,
			Theme = macStyle and { BackgroundColor3 = function() return MacColors[name] or WHITE end } or {
				BackgroundColor3 = function(t) return (st.Hover and danger) and t.Error or t.Element end,
				BackgroundTransparency = function(t)
					if st.Hover then return danger and 0.1 or math.max(t.ElementT - 0.1, 0) end
					return t.ElementT
				end,
			},
			Parent = parent,
		})
		Corner(UDim.new(1, 0), b)
		if not macStyle then Rim(b, "ElementStrokeT") end
		local ic = IconImage(icon, macStyle and 9 or 15, {
			AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.5, 0), ZIndex = 7,
			ImageTransparency = macStyle and 1 or 0,
			Theme = { ImageColor3 = function(t)
				if macStyle then return RGB(60, 30, 20) end
				return (st.Hover and danger) and WHITE or t.Text
			end },
			Parent = b,
		})
		b.MouseEnter:Connect(function()
			st.Hover = true
			Restyle(b, 6)
			Restyle(ic, 6)
			if macStyle then Spring(ic, { ImageTransparency = 0 }, 6, 1) end
		end)
		b.MouseLeave:Connect(function()
			st.Hover = false
			Restyle(b, 4)
			Restyle(ic, 4)
			if macStyle then Spring(ic, { ImageTransparency = 1 }, 6, 1) end
		end)
		PressScale(b)
		b.MouseButton1Click:Connect(function() SafeCall(callback) end)
		W.TopbarButtons[name] = b
		return b
	end

	------------------------------------------------------------------
	-- 侧边栏
	------------------------------------------------------------------
	local sidebar = Create("Frame", {
		Name = "Sidebar",
		Position = UDim2.new(0, 10, 0, TOPBAR),
		Size = UDim2.new(0, sideW, 1, -(TOPBAR + 10)),
		ZIndex = 3,
		Theme = { BackgroundColor3 = "Panel", BackgroundTransparency = "PanelT" },
		Parent = canvas,
	})
	Corner(14, sidebar)
	Rim(sidebar, "ElementStrokeT")
	Padding(8, 8, 8, 8, sidebar)
	W.UIElements.Sidebar = sidebar

	local yOff = 0
	local searchBox
	if not cfg.HideSearchBar then
		local sf = Field(sidebar, { Size = UDim2.new(1, 0, 0, 32), ZIndex = 3 })
		IconImage("search", 14, {
			AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 10, 0.5, 0), ZIndex = 3,
			Theme = { ImageColor3 = "Placeholder" }, Parent = sf,
		})
		searchBox = Create("TextBox", {
			Name = "Search",
			Text = "",
			PlaceholderText = WindUI.Strings.Search,
			ClearTextOnFocus = false,
			BackgroundTransparency = 1,
			Position = UDim2.new(0, 31, 0, 0),
			Size = UDim2.new(1, -38, 1, 0),
			TextSize = 13,
			Font = "Regular",
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 3,
			Theme = { TextColor3 = "Text", PlaceholderColor3 = "Placeholder" },
			Parent = sf,
		})
		yOff = 40
	end

	local userH = 0
	local userCfg = cfg.User or {}
	if userCfg.Enabled then
		userH = 56
		local card = Create("TextButton", {
			Name = "User",
			Text = "",
			AutoButtonColor = false,
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.new(0, 0, 1, 0),
			Size = UDim2.new(1, 0, 0, 48),
			ZIndex = 3,
			Theme = { BackgroundColor3 = "Element", BackgroundTransparency = "ElementT" },
			Parent = sidebar,
		})
		Corner(12, card)
		Rim(card, "ElementStrokeT")
		local avatar = Create("ImageLabel", {
			Name = "Avatar",
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(0, 8, 0.5, 0),
			Size = UDim2.new(0, 32, 0, 32),
			ZIndex = 3,
			Theme = { BackgroundColor3 = "Track", BackgroundTransparency = "TrackT" },
			Image = userCfg.Anonymous and (GetIcon("user") or "")
				or ("rbxthumb://type=AvatarHeadShot&id=" .. tostring(LocalPlayer.UserId) .. "&w=150&h=150"),
			Parent = card,
		})
		Corner(UDim.new(1, 0), avatar)
		Text({
			Text = userCfg.Anonymous and WindUI.Strings.Anonymous or LocalPlayer.DisplayName,
			Font = "SemiBold", TextSize = 13, ZIndex = 3, TextTruncate = Enum.TextTruncate.AtEnd,
			Position = UDim2.new(0, 48, 0, 8), Size = UDim2.new(1, -54, 0, 16), Parent = card,
		})
		Text({
			Text = userCfg.Anonymous and "@anonymous" or ("@" .. LocalPlayer.Name),
			Font = "Regular", TextSize = 12, ZIndex = 3, TextTruncate = Enum.TextTruncate.AtEnd,
			Position = UDim2.new(0, 48, 0, 25), Size = UDim2.new(1, -54, 0, 14),
			Theme = { TextColor3 = "SubText" }, Parent = card,
		})
		card.MouseButton1Click:Connect(function() SafeCall(userCfg.Callback) end)
	end

	local tabScroll = Create("ScrollingFrame", {
		Name = "Tabs",
		Position = UDim2.new(0, 0, 0, yOff),
		Size = UDim2.new(1, 0, 1, -(yOff + userH)),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 0,
		CanvasSize = UDim2.new(0, 0, 0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ZIndex = 3,
		Parent = sidebar,
	})
	local indicator = Create("Frame", {
		Name = "Indicator",
		Size = UDim2.new(1, 0, 0, 0),
		Visible = false,
		ZIndex = 3,
		BackgroundColor3 = WHITE,
		Theme = { BackgroundTransparency = "IndicatorT" },
		Parent = tabScroll,
	})
	Corner(10, indicator)
	-- 中性玻璃胶囊 (浅色主题为白色浮起块), 主题色只留给左侧竖条和图标
	Rim(indicator, function(t) return math.max(t.ElementStrokeT - 0.3, 0) end)
	Sheen(indicator, 10, 3)
	local indBar = AccentFill(indicator, {
		Name = "Bar",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 5, 0.5, 0),
		Size = UDim2.new(0, 3, 0.5, 0),
		ZIndex = 4,
	})
	Corner(UDim.new(1, 0), indBar)
	local tabHolder = Create("Frame", {
		Name = "Holder",
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		ZIndex = 4,
		Parent = tabScroll,
	})
	List(tabHolder, 4)
	W.UIElements.TabHolder = tabHolder

	-- 液态指示器: 上下边缘用不同速度的弹簧, 移动时拉长再收拢
	local P = { Top = 0, Bottom = 0 }
	SpringHooks[P] = function(p)
		indicator.Position = UDim2.new(0, 0, 0, p.Top)
		indicator.Size = UDim2.new(1, 0, 0, math.max(p.Bottom - p.Top, 6))
	end
	local indTry = 0
	function W:_MoveIndicator(instant)
		local tab = W.SelectedTab
		if not tab or not tab.Frame.Visible then
			indicator.Visible = false
			return
		end
		local btn = tab.Frame
		if btn.AbsoluteSize.Y <= 0 then
			indTry = indTry + 1
			if indTry < 30 then task.delay(0.03, function() W:_MoveIndicator(instant) end) end
			return
		end
		indTry = 0
		local s = EffectiveScale(tabHolder)
		local top = (btn.AbsolutePosition.Y - tabHolder.AbsolutePosition.Y) / s
		local bottom = top + btn.AbsoluteSize.Y / s
		if instant or not indicator.Visible then
			indicator.Visible = true
			Set(P, { Top = top, Bottom = bottom })
			SpringHooks[P](P)
			return
		end
		if top > P.Top then
			Spring(P, { Bottom = bottom }, 5, 0.75)
			Spring(P, { Top = top }, 2.5, 0.9)
		else
			Spring(P, { Top = top }, 5, 0.75)
			Spring(P, { Bottom = bottom }, 2.5, 0.9)
		end
	end
	tabHolder:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		task.defer(function() W:_MoveIndicator(false) end)
	end)

	------------------------------------------------------------------
	-- 内容区
	------------------------------------------------------------------
	local showTitle = cfg.ShowTabTitle ~= false
	local headerH = showTitle and 40 or 0
	local content = Create("Frame", {
		Name = "Content",
		Position = UDim2.new(0, sideW + 20, 0, TOPBAR - 4),
		Size = UDim2.new(1, -(sideW + 26), 1, -(TOPBAR + 6)),
		BackgroundTransparency = 1,
		ZIndex = 3,
		Parent = canvas,
	})
	W.UIElements.Content = content
	local pageTitle = Text({
		Name = "PageTitle",
		Text = "",
		Font = "Bold",
		TextSize = 21,
		Position = UDim2.new(0, 4, 0, 0),
		Size = UDim2.new(1, -12, 0, 32),
		TextTruncate = Enum.TextTruncate.AtEnd,
		Visible = showTitle,
		ZIndex = 3,
		Theme = { TextColor3 = function() return WHITE end },
		Parent = content,
	})
	Bind(Create("UIGradient", { Parent = pageTitle }), { Color = TitleSequence })

	-- 切换标签时一道斜向流光扫过内容区
	local function Sweep()
		local clip = Create("Frame", {
			Name = "Sweep",
			Size = UDim2.new(1, 0, 1, 0),
			BackgroundTransparency = 1,
			ClipsDescendants = true,
			ZIndex = 20,
			Parent = content,
		})
		local band = Create("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(-0.25, 0, 0.5, 0),
			Size = UDim2.new(0, 140, 1.6, 0),
			Rotation = 14,
			BorderSizePixel = 0,
			ZIndex = 20,
			Theme = { BackgroundColor3 = function(t) return t.Dark and WHITE or t.Accent end },
			BackgroundTransparency = 0.88,
			Parent = clip,
		}, {
			Create("UIGradient", { Transparency = NS({ { 0, 1 }, { 0.5, 0 }, { 1, 1 } }) }),
		})
		Tween(band, TweenInfo.new(0.7, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), {
			Position = UDim2.new(1.25, 0, 0.5, 0),
		})
		task.delay(0.75, function() clip:Destroy() end)
	end
	local pages = Create("Frame", {
		Name = "Pages",
		Position = UDim2.new(0, 0, 0, headerH),
		Size = UDim2.new(1, 0, 1, -headerH),
		BackgroundTransparency = 1,
		ZIndex = 3,
		Parent = content,
	})

	------------------------------------------------------------------
	-- 拖动 / 缩放
	------------------------------------------------------------------
	local dragStart, startPos
	OnDrag(topbar, function(input)
		if W.IsFullscreen then return false end
		dragStart, startPos = input.Position, root.Position
	end, function(input)
		local d = input.Position - dragStart
		local target = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
		Spring(root, { Position = target }, 9, 1)
		W.Position = target
	end)

	local grip = Create("TextButton", {
		Name = "Resize",
		Text = "",
		AutoButtonColor = false,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -2, 1, -2),
		Size = UDim2.new(0, 18, 0, 18),
		BackgroundTransparency = 1,
		ZIndex = 40,
		Visible = W.Resizable,
		Parent = canvas,
	})
	for i, len in ipairs({ 10, 5 }) do
		Create("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0, 11 + (i - 1) * 2, 0, 11 + (i - 1) * 2),
			Size = UDim2.new(0, len, 0, 2),
			Rotation = -45,
			BorderSizePixel = 0,
			ZIndex = 40,
			Theme = { BackgroundColor3 = "SubText" },
			BackgroundTransparency = 0.4,
			Parent = grip,
		})
	end
	local rsStart, rsSize
	OnDrag(grip, function(input)
		if W.IsFullscreen or not W.Resizable then return false end
		rsStart = input.Position
		rsSize = root.AbsoluteSize
	end, function(input)
		local s = math.max(userScale.Scale, 0.01)
		local w = math.clamp((rsSize.X + input.Position.X - rsStart.X) / s, W.MinSize.X, W.MaxSize.X)
		local h = math.clamp((rsSize.Y + input.Position.Y - rsStart.Y) / s, W.MinSize.Y, W.MaxSize.Y)
		root.Size = UDim2.fromOffset(w, h)
		W.Size = root.Size
	end)

	------------------------------------------------------------------
	-- 打开按钮 (隐藏后显示, 可拖动)
	------------------------------------------------------------------
	local openCfg = {
		Title = W.Title, Icon = cfg.Icon or "layers", Enabled = true, OnlyMobile = true,
		OnlyIcon = false, Draggable = true, StrokeThickness = 2, CornerRadius = UDim.new(1, 0),
	}
	for k, v in pairs(cfg.OpenButton or {}) do openCfg[k] = v end
	local openBtn
	-- 悬浮按钮单独一个忽略顶栏留白的 ScreenGui, 坐标从屏幕最顶端算起
	local openGui = NewScreenGui("LiquidGlass_OpenButton", 10005, true)
	W.OpenButtonGui = openGui
	local function BuildOpenButton()
		if openBtn then openBtn:Destroy() end
		local o = openCfg
		openBtn = Create("TextButton", {
			Name = "OpenButton",
			Text = "",
			AutoButtonColor = false,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = o.Position or UDim2.new(0.5, 0, 0, 6),
			Size = UDim2.new(0, 0, 0, 44),
			AutomaticSize = Enum.AutomaticSize.X,
			Visible = false,
			ZIndex = 100,
			Theme = {
				BackgroundColor3 = "Glass",
				BackgroundTransparency = function(t) return math.min(GlassT(t), 0.2) end,
			},
			Parent = openGui,
		})
		Create("UICorner", { CornerRadius = o.CornerRadius or UDim.new(1, 0), Parent = openBtn })
		local stroke = Create("UIStroke", {
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			Thickness = o.StrokeThickness or 2,
			Color = WHITE,
			Parent = openBtn,
		})
		local g = Create("UIGradient", { Parent = stroke })
		if typeof(o.Color) == "ColorSequence" then
			g.Color = o.Color
		elseif type(o.Color) == "table" and o.Color.Color then
			g.Color = o.Color.Color
		else
			Bind(g, { Color = AccentSequence })
		end
		W._openStrokeGrad = g
		Padding(0, 0, 14, o.OnlyIcon and 14 or 18, openBtn)
		List(openBtn, 8, true, { VerticalAlignment = Enum.VerticalAlignment.Center })
		if GetIcon(o.Icon) then
			IconImage(o.Icon, 20, {
				LayoutOrder = 1, ZIndex = 101,
				Theme = { ImageColor3 = IsLucide(o.Icon) and "Text" or function() return WHITE end },
				Parent = openBtn,
			})
		end
		if not o.OnlyIcon then
			Text({
				Text = o.Title or W.Title, Font = "SemiBold", TextSize = 14, LayoutOrder = 2, ZIndex = 101,
				Size = UDim2.new(0, 0, 1, 0), AutomaticSize = Enum.AutomaticSize.X, Parent = openBtn,
			})
		end
		local scale = Create("UIScale", { Scale = 1, Parent = openBtn })
		W._openScale = scale
		local moved, dStart, pStart = false, nil, nil
		OnDrag(openBtn, function(input)
			moved = false
			dStart, pStart = input.Position, openBtn.Position
			Spring(scale, { Scale = 0.94 }, 6, 1)
		end, function(input)
			if o.Draggable == false then return end
			local d = input.Position - dStart
			if math.abs(d.X) + math.abs(d.Y) > 6 then moved = true end
			if moved then
				Spring(openBtn, {
					Position = UDim2.new(pStart.X.Scale, pStart.X.Offset + d.X, pStart.Y.Scale, pStart.Y.Offset + d.Y),
				}, 9, 1)
			end
		end, function()
			Spring(scale, { Scale = 1 }, 4, 0.45)
			if not moved then W:Open() end
		end)
	end
	local function ShouldShowOpenButton()
		if openCfg.Enabled == false then return false end
		if openCfg.OnlyMobile ~= false and not IsTouch() then return false end
		return true
	end
	BuildOpenButton()

	------------------------------------------------------------------
	-- 窗口方法
	------------------------------------------------------------------
	local hintShown = false
	local animToken = 0

	-- 悬浮按钮中心相对窗口中心的偏移 (窗口本地坐标); 最小化时窗口缩进按钮, 打开时从按钮弹出
	local function BubbleOffset()
		if not (openBtn and openBtn.Visible) then return nil end
		local gs = openGui.AbsoluteSize
		-- 图层刚创建时可能还没算出尺寸, 退回用视口尺寸 (悬浮按钮图层本就覆盖整个视口)
		if gs.X <= 0 and workspace.CurrentCamera then gs = workspace.CurrentCamera.ViewportSize end
		local rs = root.AbsoluteSize
		if gs.X <= 0 or rs.X <= 0 then return nil end
		local p = openBtn.Position
		local inset = GetInset()
		-- 悬浮按钮图层覆盖顶栏, 主界面不覆盖, 换算到主界面坐标
		local bx = gs.X * p.X.Scale + p.X.Offset - inset.X
		local by = gs.Y * p.Y.Scale + p.Y.Offset + 22 - inset.Y
		local rp = root.AbsolutePosition
		local s = math.max(userScale.Scale, 0.01)
		return (bx - (rp.X + rs.X / 2)) / s, (by - (rp.Y + rs.Y / 2)) / s
	end

	-- 动画只用 UIScale 缩放 + 位移, 不做整体透明度渐变 (那需要 CanvasGroup, 代价高)
	function W:Open()
		if W.Destroyed then return end
		animToken = animToken + 1
		if W.Closed then
			local dx, dy = BubbleOffset()
			if dx then Set(scaler, { Position = UDim2.new(0.5, dx, 0.5, dy) }) end
		end
		W.Closed = false
		root.Visible = true
		-- 内容等外壳展开到 85% 再显示 (见 _Step)
		if not canvas.Visible then W._reveal = true end
		Spring(animScale, { Scale = 1 }, 3, 0.7)
		Spring(scaler, { Position = UDim2.new(0.5, 0, 0.5, 0) }, 3, 0.85)
		Restyle(shadow, 4)
		if openBtn then openBtn.Visible = false end
		for _, fn in ipairs(W._open) do task.spawn(SafeCall, fn) end
	end

	function W:Close()
		if W.Destroyed or W.Closed then return end
		W.Closed = true
		animToken = animToken + 1
		local my = animToken
		-- 先藏起内容, 只让空的玻璃外壳缩进悬浮按钮
		W._reveal = false
		canvas.Visible = false
		local bubble = ShouldShowOpenButton() and openBtn
		if bubble then
			openBtn.Visible = true
			Set(W._openScale, { Scale = 0.5 })
			Spring(W._openScale, { Scale = 1 }, 3.4, 0.55)
		end
		local dx, dy = BubbleOffset()
		Spring(animScale, { Scale = 0 }, 4.2, 1)
		if dx then Spring(scaler, { Position = UDim2.new(0.5, dx, 0.5, dy) }, 4.2, 1) end
		Restyle(shadow, 6)
		task.delay(0.3, function()
			if my == animToken and W.Closed and not W.Destroyed then root.Visible = false end
		end)
		if not bubble and not hintShown and W.ToggleKey then
			hintShown = true
			WindUI:Notify({
				Title = WindUI.Strings.Hidden,
				Content = string.format(WindUI.Strings.Reopen, W.ToggleKey.Name),
				Duration = 3,
			})
		end
		for _, fn in ipairs(W._close) do task.spawn(SafeCall, fn) end
		return W
	end
	W.Minimize = W.Close

	function W:Toggle()
		if W.Closed then W:Open() else W:Close() end
	end

	function W:Destroy()
		if W.Destroyed then return end
		for _, fn in ipairs(W._destroy) do SafeCall(fn) end
		W.Destroyed = true
		W:_SetAcrylic(false)
		W._reveal = false
		canvas.Visible = false
		Spring(animScale, { Scale = 0 }, 4.2, 1)
		task.delay(0.3, function()
			gui:Destroy()
			openGui:Destroy()
		end)
		for _, c in ipairs(W._conns) do pcall(function() c:Disconnect() end) end
		local i = Find(WindUI.Windows, W)
		if i then table.remove(WindUI.Windows, i) end
		if WindUI.Window == W then WindUI.Window = WindUI.Windows[#WindUI.Windows] end
	end

	function W:OnOpen(fn) table.insert(W._open, fn) end
	function W:OnClose(fn) table.insert(W._close, fn) end
	function W:OnDestroy(fn) table.insert(W._destroy, fn) end

	function W:SetToggleKey(key)
		W.ToggleKey = key
	end

	function W:SetTitle(t)
		W.Title = t
		titleLabel.Text = t or ""
	end

	function W:SetAuthor(a)
		W.Author = a
		authorLabel.Text = a or ""
		authorLabel.Visible = a ~= nil and a ~= ""
	end

	function W:SetIcon(icon)
		if windowIcon then windowIcon.Image = GetIcon(icon) or "" end
	end

	function W:SetSize(s)
		Spring(root, { Size = s }, 3.5, 0.85)
		W.Size = s
	end

	function W:SetBackgroundImage(img)
		bgImage.Image = img and (GetIcon(img) or tostring(img)) or ""
		bgImage.Visible = img ~= nil and img ~= ""
	end

	function W:SetBackgroundImageTransparency(t)
		bgImage.ImageTransparency = t
	end

	function W:SetBackgroundTransparency(t)
		WindUI:SetTransparency(t)
	end

	function W:ToggleTransparency(on)
		WindUI:SetTransparency(on and 0.72 or 0.5)
	end

	function W:GetUIScale() return userScale.Scale end

	function W:SetUIScale(s)
		s = math.clamp(tonumber(s) or 1, 0.3, 2)
		Spring(userScale, { Scale = s }, 3.5, 0.9)
	end

	function W:SetToTheCenter()
		local s = userScale.Scale
		local sz = root.AbsoluteSize
		local target = UDim2.new(0.5, -sz.X / 2, 0.5, -sz.Y / 2)
		if sz.X <= 0 then target = UDim2.new(0.5, -root.Size.X.Offset * s / 2, 0.5, -root.Size.Y.Offset * s / 2) end
		Spring(root, { Position = target }, 3.5, 0.85)
		W.Position = target
	end

	local restoreSize, restorePos
	function W:ToggleFullscreen()
		if not W.IsFullscreen then
			restoreSize, restorePos = root.Size, root.Position
			local vp = gui.AbsoluteSize
			local s = userScale.Scale
			W.IsFullscreen = true
			W.Maximized = true
			Spring(root, {
				Position = UDim2.new(0, 8, 0, 8),
				Size = UDim2.fromOffset((vp.X - 16) / s, (vp.Y - 16) / s),
			}, 3.2, 0.82)
		else
			W.IsFullscreen = false
			W.Maximized = false
			Spring(root, { Position = restorePos, Size = restoreSize }, 3.2, 0.82)
		end
	end

	function W:IsResizable(v)
		W.Resizable = v and true or false
		grip.Visible = W.Resizable
	end

	function W:LockAll()
		for _, E in ipairs(W.AllElements) do if E.Lock then E:Lock() end end
	end
	function W:UnlockAll()
		for _, E in ipairs(W.AllElements) do if E.Unlock then E:Unlock() end end
	end
	function W:GetLocked()
		local t = {}
		for _, E in ipairs(W.AllElements) do if E.Locked then table.insert(t, E) end end
		return t
	end
	function W:GetUnlocked()
		local t = {}
		for _, E in ipairs(W.AllElements) do if not E.Locked then table.insert(t, E) end end
		return t
	end

	function W:DisableTopbarButtons(list)
		for _, name in ipairs(list or {}) do
			local b = W.TopbarButtons[name]
			if b then b.Visible = false end
		end
	end

	function W:CreateTopbarButton(name, icon, callback, order)
		return TopButton(customButtons, name or "Custom", icon, order or 0, callback, false, false)
	end

	function W:EditOpenButton(o)
		for k, v in pairs(o or {}) do openCfg[k] = v end
		local wasVisible = openBtn and openBtn.Visible
		BuildOpenButton()
		openBtn.Visible = wasVisible or false
	end

	function W:Tag(t)
		t = t or {}
		local col = ResolveColor(t.Color)
		local function c(th) return col or th.Accent end
		local tag = Create("Frame", {
			Name = "Tag",
			Size = UDim2.new(0, 0, 0, 22),
			AutomaticSize = Enum.AutomaticSize.X,
			BackgroundTransparency = 0.82,
			ZIndex = 5,
			Theme = { BackgroundColor3 = c },
			Parent = tagHolder,
		})
		Create("UICorner", { CornerRadius = t.Radius and UDim.new(0, t.Radius) or UDim.new(1, 0), Parent = tag })
		Create("UIStroke", { Transparency = 0.55, Theme = { Color = c }, Parent = tag })
		Padding(0, 0, 8, 9, tag)
		List(tag, 4, true, { VerticalAlignment = Enum.VerticalAlignment.Center })
		local icon
		if t.Icon and GetIcon(t.Icon) then
			icon = IconImage(t.Icon, 12, { LayoutOrder = 1, ZIndex = 5, Theme = { ImageColor3 = c }, Parent = tag })
		end
		local label = Text({
			Text = t.Title or "Tag", Font = "SemiBold", TextSize = 12, LayoutOrder = 2, ZIndex = 5,
			Size = UDim2.new(0, 0, 1, 0), AutomaticSize = Enum.AutomaticSize.X, Theme = { TextColor3 = c }, Parent = tag,
		})
		local T = {}
		function T:SetTitle(s) label.Text = s or "" end
		function T:SetColor(newColor)
			col = ResolveColor(newColor)
			Restyle(tag, 5)
			Restyle(label, 5)
			if icon then Restyle(icon, 5) end
		end
		function T:Destroy() tag:Destroy() end
		return T
	end

	function W:Dialog(d)
		return ShowDialog(canvas, d or {}, 60, R)
	end

	function W:Notify(n)
		return WindUI:Notify(n)
	end

	function W:Divider()
		local holder = Create("Frame", {
			Name = "Divider",
			Size = UDim2.new(1, 0, 0, 9),
			BackgroundTransparency = 1,
			LayoutOrder = NextSideOrder(),
			Parent = tabHolder,
		})
		Create("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0.5, 0),
			Size = UDim2.new(1, -16, 0, 1),
			BorderSizePixel = 0,
			BackgroundTransparency = 0.85,
			Theme = { BackgroundColor3 = "Text" },
			Parent = holder,
		})
		return { Destroy = function() holder:Destroy() end }
	end

	-- 侧边栏分组 (Window:Section)
	function W:Section(s)
		s = type(s) == "string" and { Title = s } or s or {}
		local order = NextSideOrder()
		local group = Create("Frame", {
			Name = "SidebarSection",
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundTransparency = 1,
			LayoutOrder = order,
			ZIndex = 4,
			Parent = tabHolder,
		})
		List(group, 4)
		local head = Create("TextButton", {
			Name = "Header",
			Text = "",
			AutoButtonColor = false,
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 26),
			LayoutOrder = 1,
			ZIndex = 4,
			Parent = group,
		})
		local chev = IconImage("chevron-down", 14, {
			AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -6, 0.5, 0), ZIndex = 4,
			Theme = { ImageColor3 = "Placeholder" }, Parent = head,
		})
		local hOff = 8
		if s.Icon and GetIcon(s.Icon) then
			IconImage(s.Icon, 14, {
				AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 8, 0.5, 0), ZIndex = 4,
				Theme = { ImageColor3 = "Placeholder" }, Parent = head,
			})
			hOff = 28
		end
		local headLabel = Text({
			Text = s.Title or "", Font = "SemiBold", TextSize = 12, ZIndex = 4,
			Position = UDim2.new(0, hOff, 0, 0), Size = UDim2.new(1, -(hOff + 26), 1, 0),
			TextTruncate = Enum.TextTruncate.AtEnd, Theme = { TextColor3 = "Placeholder" }, Parent = head,
		})
		local container = Create("Frame", {
			Name = "Tabs",
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundTransparency = 1,
			LayoutOrder = 2,
			ZIndex = 4,
			Parent = group,
		})
		List(container, 4)
		local SS = { Opened = s.Opened ~= false, Tabs = {} }
		local function apply()
			container.Visible = SS.Opened
			Spring(chev, { Rotation = SS.Opened and 0 or -90 }, 4.5, 0.65)
			task.defer(function() W:_MoveIndicator(false) end)
		end
		head.MouseButton1Click:Connect(function()
			SS.Opened = not SS.Opened
			apply()
		end)
		function SS:Tab(c) local t = W:Tab(c, nil, container) table.insert(SS.Tabs, t) return t end
		function SS:Open() SS.Opened = true apply() end
		function SS:Close() SS.Opened = false apply() end
		function SS:SetTitle(t) headLabel.Text = t or "" end
		function SS:Destroy() group:Destroy() end
		container.Visible = SS.Opened
		chev.Rotation = SS.Opened and 0 or -90
		return SS
	end

	------------------------------------------------------------------
	-- Tab
	------------------------------------------------------------------
	function W:Tab(a, b, parentContainer)
		local tcfg = NormalizeArgs(a, b)
		local index = #W.Tabs + 1
		local tab = NewHost(W, nil, nil, {
			__type = "Tab",
			Title = tcfg.Title or ("Tab " .. index),
			Icon = tcfg.Icon,
			Desc = tcfg.Desc,
			Index = index,
			Locked = false,
			Selected = false,
			IsSettings = tcfg.IsSettings == true or tcfg.Settings == true,
			Elements = {},
			SubTabs = {},
			UIElements = {},
			_PageY = 0,
		})
		setmetatable(tab, TabMT)
		local st = { Hover = false }

		local btn = Create("Frame", {
			Name = "Tab",
			Size = UDim2.new(1, 0, 0, 36),
			BackgroundTransparency = 1,
			LayoutOrder = NextSideOrder(),
			ZIndex = 4,
			Parent = parentContainer or tabHolder,
		})
		local hover = Create("Frame", {
			Name = "Hover",
			Size = UDim2.new(1, 0, 1, 0),
			ZIndex = 4,
			Theme = {
				BackgroundColor3 = "Element",
				BackgroundTransparency = function(t)
					if st.Hover and not tab.Selected then return t.Dark and 0.94 or 0.6 end
					return 1
				end,
			},
			Parent = btn,
		})
		Corner(10, hover)
		local tOff = 14
		local icon
		if tcfg.Icon and GetIcon(tcfg.Icon) then
			icon = IconImage(tcfg.Icon, 17, {
				AnchorPoint = Vector2.new(0, 0.5),
				Position = UDim2.new(0, 14, 0.5, 0),
				ZIndex = 5,
				Theme = { ImageColor3 = function(t)
					if not IsLucide(tcfg.Icon) then return WHITE end
					if not tab.Selected then return t.SubText end
					return t.Dark and Mix(t.Accent, WHITE, 0.35) or t.Accent
				end },
				Parent = btn,
			})
			tOff = 40
		end
		local label = Text({
			Name = "Title",
			Text = tab.Title,
			TextSize = 14,
			Position = UDim2.new(0, tOff, 0, 0),
			Size = UDim2.new(1, -(tOff + 8), 1, 0),
			TextTruncate = Enum.TextTruncate.AtEnd,
			ZIndex = 5,
			Theme = {
				TextColor3 = function(t) return tab.Selected and t.Text or t.SubText end,
				TextTransparency = function() return tab.Locked and 0.5 or 0 end,
			},
			Parent = btn,
		})
		local click = Create("TextButton", {
			Name = "Click",
			Text = "",
			AutoButtonColor = false,
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 1, 0),
			ZIndex = 6,
			Parent = btn,
		})
		click.MouseEnter:Connect(function() st.Hover = true Restyle(hover, 6) end)
		click.MouseLeave:Connect(function() st.Hover = false Restyle(hover, 4) end)
		click.MouseButton1Click:Connect(function() W:SelectTab(tab) end)

		local function restyleButton()
			Restyle(hover, 5)
			Restyle(label, 5)
			if icon then Restyle(icon, 5) end
		end
		tab._Restyle = restyleButton

		-- 内容页 (含 meyyUI 风格的固定子标签栏)
		local tabFrame = Create("Frame", {
			Name = "TabPage",
			Size = UDim2.new(1, 0, 1, 0),
			BackgroundTransparency = 1,
			Visible = false,
			ZIndex = 3,
			Parent = pages,
		})
		local subBar = Create("ScrollingFrame", {
			Name = "SubTabBar",
			Size = UDim2.new(1, -8, 0, SUBBAR - 6),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ScrollBarThickness = 0,
			CanvasSize = UDim2.new(0, 0, 0, 0),
			AutomaticCanvasSize = Enum.AutomaticSize.X,
			Visible = false,
			ZIndex = 30,
			Parent = tabFrame,
		})
		List(subBar, 6, true, { VerticalAlignment = Enum.VerticalAlignment.Center })
		Padding(0, 0, 2, 2, subBar)
		local page = Create("ScrollingFrame", {
			Name = "Page",
			Size = UDim2.new(1, 0, 1, 0),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ScrollBarThickness = 3,
			ScrollBarImageTransparency = 0.45,
			CanvasSize = UDim2.new(0, 0, 0, 0),
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
			ZIndex = 3,
			Theme = { ScrollBarImageColor3 = "Accent" },
			Parent = tabFrame,
		})
		Padding(4, 16, 2, 10, page)
		List(page, 8)

		tab.Frame = btn
		tab.Container = page
		tab.UIElements.Main = btn
		tab.UIElements.Page = page
		tab.UIElements.Container = tabFrame
		tab.UIElements.SubTabBar = subBar
		tab._SubBar = subBar
		table.insert(W.Tabs, tab)

		if tcfg.Locked then tab:Lock() end
		if index == 1 then W:SelectTab(tab) end
		return tab
	end
	W.AddTab = W.Tab
	W.CreateTab = W.Tab

	function W:SelectTab(t)
		local tab = type(t) == "number" and W.Tabs[t] or t
		if type(tab) ~= "table" or tab.Locked then return end
		local same = W.SelectedTab == tab
		W.SelectedTab = tab
		W.CurrentTab = tab.Index
		for _, other in ipairs(W.Tabs) do
			other.Selected = other == tab
			other.UIElements.Container.Visible = other == tab
			other._Restyle()
		end
		if not same then
			local page = tab.UIElements.Page
			Set(page, { Position = UDim2.new(0, 0, 0, tab._PageY + 22) })
			Spring(page, { Position = UDim2.new(0, 0, 0, tab._PageY) }, 3, 0.72)
			pageTitle.Text = tab.Title
			Set(pageTitle, { TextTransparency = 1, Position = UDim2.new(0, 14, 0, 0) })
			Spring(pageTitle, { TextTransparency = 0 }, 3, 1)
			Spring(pageTitle, { Position = UDim2.new(0, 4, 0, 0) }, 3, 0.8)
			if W._hasSelected then Sweep() end
		end
		W._hasSelected = true
		W:_MoveIndicator(false)
		if W._onTab then task.spawn(SafeCall, W._onTab, tab.Index) end
	end

	function W:OnTabChange(fn) W._onTab = fn end
	W.OnChange = W.OnTabChange

	function W:_SetPageTitle(tab)
		if W.SelectedTab == tab then pageTitle.Text = tab.Title end
	end

	-- 搜索: 过滤标签 + 当前标签下的元素
	function W:_Search(q)
		q = (q or ""):lower()
		for _, tab in ipairs(W.Tabs) do
			local titleHit = q == "" or tab.Title:lower():find(q, 1, true) ~= nil
			local anyHit = false
			for _, E in ipairs(tab.Elements) do
				local hit = q == ""
					or tostring(E.Title or ""):lower():find(q, 1, true) ~= nil
					or tostring(E.Desc or ""):lower():find(q, 1, true) ~= nil
				if hit then anyHit = true end
				E._SearchHit = hit
			end
			for _, E in ipairs(tab.Elements) do
				local show = E._SearchHit or (titleHit and not anyHit)
				E.ElementFrame.Visible = show and E.Visible ~= false
			end
			tab.Frame.Visible = titleHit or anyHit
		end
		task.defer(function() W:_MoveIndicator(false) end)
	end
	if searchBox then
		searchBox:GetPropertyChangedSignal("Text"):Connect(function() W:_Search(searchBox.Text) end)
	end

	------------------------------------------------------------------
	-- 背景模糊
	------------------------------------------------------------------
	function W:_SetAcrylic(on)
		if on and not W._blurPart and not W.Destroyed then
			local ok = pcall(function()
				local part, mesh = Acrylic.New()
				part.Parent = workspace.CurrentCamera or workspace
				W._blurPart, W._blurMesh = part, mesh
			end)
			if ok then
				Acrylic.Users = Acrylic.Users + 1
				pcall(Acrylic.EnableDOF)
			end
		elseif not on and W._blurPart then
			pcall(function() W._blurPart:Destroy() end)
			W._blurPart, W._blurMesh = nil, nil
			Acrylic.Users = math.max(Acrylic.Users - 1, 0)
			if Acrylic.Users == 0 then pcall(Acrylic.DisableDOF) end
		end
	end

	------------------------------------------------------------------
	-- 每帧: 内容显现 / 高光跟随鼠标 / 模糊跟随
	------------------------------------------------------------------
	function W:_Step(dt)
		if W.Destroyed then return end
		local visible = root.Visible and not W.Closed
		if visible then
			-- 外壳快展开完时显示内容, 再做一个只平移的小入场 (平移不触发文字重排)
			if W._reveal and animScale.Scale >= 0.85 then
				W._reveal = false
				Set(canvas, { Position = UDim2.new(0, 0, 0, 8) })
				canvas.Visible = true
				Spring(canvas, { Position = UDim2.new(0, 0, 0, 0) }, 4, 0.8)
			end
		end
		-- 环境光缓慢绕窗口流转 (只改渐变角度, 不触发任何排版)
		if visible and W._glowGrad and W.AmbientFlow ~= false then
			W._glowGrad.Rotation = (W._glowGrad.Rotation + dt * 9) % 360
		end
		if W._blurPart then
			W._blurPart.Transparency = visible and 0.98 or 1
			if visible then pcall(Acrylic.Update, W._blurPart, W._blurMesh, shell) end
		end
		if openBtn and openBtn.Visible and W._openStrokeGrad then
			W._openStrokeGrad.Rotation = (W._openStrokeGrad.Rotation + dt * 90) % 360
		end
	end

	------------------------------------------------------------------
	-- 顶栏按钮
	------------------------------------------------------------------
	local closeFn = function()
		W:Dialog({
			Title = WindUI.Strings.CloseTitle,
			Content = WindUI.Strings.CloseContent,
			Icon = "alert-triangle",
			Buttons = {
				{ Title = WindUI.Strings.Cancel, Variant = "Secondary" },
				{ Title = WindUI.Strings.Close, Variant = "Primary", Callback = function() W:Destroy() end },
			},
		})
	end
	if mac then
		TopButton(buttons, "Close", "x", 1, closeFn, true, true)
		TopButton(buttons, "Minimize", "minus", 2, function() W:Close() end, false, true)
		TopButton(buttons, "Fullscreen", "maximize-2", 3, function() W:ToggleFullscreen() end, false, true)
	else
		TopButton(buttons, "Minimize", "minus", 1, function() W:Close() end)
		TopButton(buttons, "Fullscreen", "maximize-2", 2, function() W:ToggleFullscreen() end)
		TopButton(buttons, "Close", "x", 3, closeFn, true)
	end

	table.insert(W._conns, Connect(UserInputService.InputBegan, function(input)
		if W.Destroyed or not W.ToggleKey then return end
		if UserInputService:GetFocusedTextBox() then return end
		if input.KeyCode == W.ToggleKey then W:Toggle() end
	end))

	W.ConfigManager = WindUI._NewConfigManager(W)
	W._radius = R
	W:_InitDashboard(cfg)

	-- 小屏自适应缩放 + 居中
	task.defer(function()
		local vp = gui.AbsoluteSize
		if (vp.X <= 0 or vp.Y <= 0) and workspace.CurrentCamera then vp = workspace.CurrentCamera.ViewportSize end
		local w, h = size.X.Offset, size.Y.Offset
		if cfg.AutoScale ~= false and vp.X > 0 and w > 0 then
			local s = math.min(1, (vp.X - 24) / w, (vp.Y - 24) / h)
			userScale.Scale = math.max(s, 0.45)
		end
		local s = userScale.Scale
		root.Position = UDim2.new(0.5, -w * s / 2, 0.5, -h * s / 2)
		W.Position = root.Position
	end)

	if WindUI.Acrylic then W:_SetAcrylic(true) end
	ApplyTheme(true)
	W:Open()
	task.delay(1.5, function()
		if not W.Destroyed and W.ConfigManager then pcall(function() W.ConfigManager:LoadAutoLoad() end) end
	end)
	return W
end

function WindUI:ToggleAcrylic(on)
	self.Acrylic = on and true or false
	for _, W in ipairs(self.Windows) do W:_SetAcrylic(self.Acrylic) end
	ApplyTheme(false)
end

function WindUI:Destroy()
	for i = #self.Windows, 1, -1 do self.Windows[i]:Destroy() end
	for _, c in ipairs(self.Connections) do pcall(function() c:Disconnect() end) end
	if Overlay then Overlay:Destroy() end
	self.Unloaded = true
end

--------------------------------------------------------------------------
-- Tab 方法 + SubTab (meyyUI 效果)
--------------------------------------------------------------------------
function TabMethods:Select()
	self.Window:SelectTab(self)
end

function TabMethods:SetTitle(t)
	self.Title = t or ""
	local label = self.Frame:FindFirstChild("Title")
	if label then label.Text = self.Title end
	self.Window:_SetPageTitle(self)
end

function TabMethods:SetIcon(icon)
	local img = self.Frame:FindFirstChild("Icon")
	if img then img.Image = GetIcon(icon) or "" end
end

function TabMethods:Lock()
	self.Locked = true
	self._Restyle()
end

function TabMethods:Unlock()
	self.Locked = false
	self._Restyle()
end

function TabMethods:ScrollToTop()
	Spring(self.UIElements.Page, { CanvasPosition = Vector2.new(0, 0) }, 3, 1)
end

-- 子标签栏固定在内容区顶部 (不随页面滚动); 添加第一个子标签时页面整体下移让位;
-- 所有子页面共用一个容器叠放在页面最上方, 只显示当前选中的那个
function TabMethods:SubTab(a, b)
	local cfg = NormalizeArgs(a, b)
	local tab = self
	local W = tab.Window
	local page = tab.UIElements.Page
	if #tab.SubTabs == 0 then
		tab._PageY = SUBBAR
		tab._SubBar.Visible = true
		Set(page, { Position = UDim2.new(0, 0, 0, SUBBAR), Size = UDim2.new(1, 0, 1, -SUBBAR) })
		tab._SubHolder = Create("Frame", {
			Name = "SubPagesHolder",
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundTransparency = 1,
			LayoutOrder = -50,
			Parent = page,
		})
		List(tab._SubHolder, 0)
	end

	local index = #tab.SubTabs + 1
	local subPage = Create("Frame", {
		Name = "SubPage",
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Visible = index == 1,
		LayoutOrder = index,
		Parent = tab._SubHolder,
	})
	List(subPage, 8)

	local sub = NewHost(W, tab, subPage, {
		__type = "SubTab",
		Title = cfg.Title or "Tab",
		Index = index,
		Selected = index == 1,
		Page = subPage,
	})

	local btn = Create("TextButton", {
		Name = "SubTab",
		Text = "",
		AutoButtonColor = false,
		Size = UDim2.new(0, cfg.Width or 96, 1, -4),
		LayoutOrder = index,
		ZIndex = 30,
		Theme = {
			BackgroundColor3 = function(t) return sub.Selected and t.Accent or t.Element end,
			BackgroundTransparency = function(t)
				if sub.Selected then return 0.15 end
				return t.ElementT
			end,
		},
		Parent = tab._SubBar,
	})
	Corner(8, btn)
	Rim(btn, "ElementStrokeT", 1.2)
	local tOff = 0
	if cfg.Icon and GetIcon(cfg.Icon) then
		IconImage(cfg.Icon, 14, {
			AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 10, 0.5, 0), ZIndex = 31,
			Theme = { ImageColor3 = function(t) return sub.Selected and t.OnAccent or t.Text end },
			Parent = btn,
		})
		tOff = 18
	end
	local label = Text({
		Name = "Title",
		Text = sub.Title,
		Font = "Bold",
		TextSize = 12,
		Position = UDim2.new(0, 4 + tOff, 0, 0),
		Size = UDim2.new(1, -(8 + tOff), 1, 0),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 31,
		Theme = { TextColor3 = function(t) return sub.Selected and t.OnAccent or t.Text end },
		Parent = btn,
	})
	-- 注意: 不能用 sub.Button 作字段名, 会盖住 HostMethods.Button (控件方法)
	sub.UIElements = { Button = btn, Page = subPage }

	local function restyle(s)
		Restyle(s.UIElements.Button, 3.5)
		for _, d in ipairs(s.UIElements.Button:GetDescendants()) do
			if Bindings[d] then Restyle(d, 3.5) end
		end
	end

	function sub:Select()
		for _, s in ipairs(tab.SubTabs) do
			s.Selected = s == sub
			s.Page.Visible = s == sub
			restyle(s)
		end
		tab.SelectedSubTab = sub
	end

	function sub:SetTitle(t)
		sub.Title = t or ""
		label.Text = sub.Title
	end

	function sub:Destroy()
		btn:Destroy()
		subPage:Destroy()
		local i = Find(tab.SubTabs, sub)
		if i then table.remove(tab.SubTabs, i) end
	end

	btn.MouseButton1Click:Connect(function() sub:Select() end)
	PressScale(btn)
	table.insert(tab.SubTabs, sub)
	if index == 1 then tab.SelectedSubTab = sub end
	return sub
end
TabMethods.AddSubTab = TabMethods.SubTab
TabMethods.CreateSubTab = TabMethods.SubTab

function TabMethods:SelectSubTab(i)
	local s = type(i) == "number" and self.SubTabs[i] or i
	if s then s:Select() end
end

--------------------------------------------------------------------------
-- 信息面板: 首页仪表盘 / 运行中的功能 / 语言面板 / 性能采样
-- CreateWindow 传 Home = {...} 就会在第一个标签生成首页; 传 Language = {...} 顶栏出现语言按钮
--------------------------------------------------------------------------
do
	local StatsService
	pcall(function() StatsService = GetService("Stats") end)

	-- 界面内置文字 (CreateWindow 的 Labels 可逐项覆盖, 用于多语言)
	local DefaultLabels = {
		Home = "首页", Running = "运行中的功能", RunningShort = "运行中", Manage = "管理",
		NoRunning = "暂无运行中的功能", NoRunningHint = "在任意页面打开开关, 这里会实时显示",
		StopAll = "全部停止", ConfirmStop = "再点一次确认", StoppedAll = "已停止全部功能",
		Uptime = "已运行", Session = "本次运行", Settings = "常驻设置",
		Fps = "帧率", Ping = "延迟", Players = "玩家", Memory = "内存", Locate = "定位",
		Morning = "早上好", Noon = "中午好", Afternoon = "下午好", Evening = "晚上好", Night = "夜深了",
		Resources = "资源", World = "世界状态", Server = "服务器", Gain = "本次",
		Copied = "已复制", JobId = "服务器 ID", None = "无", Health = "血量", Energy = "能量",
		Online = "在线", ClickToManage = "点击管理", Features = "个功能", Language = "语言",
	}
	WindUI.DefaultLabels = DefaultLabels
	-- 库加载一次算一次运行; 换语言 / 换海重建窗口时 "本次运行" 和各功能的运行时长都接着算
	WindUI.SessionStart = WindUI.SessionStart or tick()
	WindUI._ToggleStarts = WindUI._ToggleStarts or {}

	local function MergeLabels(over)
		local t = {}
		for k, v in pairs(DefaultLabels) do t[k] = v end
		for k, v in pairs(type(over) == "table" and over or {}) do
			if type(v) == "string" and v ~= "" then t[k] = v end
		end
		return t
	end

	local function FormatTime(sec)
		sec = math.max(0, math.floor(tonumber(sec) or 0))
		local h, m, s = math.floor(sec / 3600), math.floor(sec % 3600 / 60), sec % 60
		if h > 0 then return string.format("%d:%02d:%02d", h, m, s) end
		return string.format("%02d:%02d", m, s)
	end

	local function Commas(n)
		local s = tostring(math.floor(math.abs(n)))
		local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
		return (n < 0 and "-" or "") .. out
	end

	local function Abbrev(n)
		n = tonumber(n) or 0
		local a = math.abs(n)
		local s
		if a >= 1e12 then s = string.format("%.2fT", a / 1e12)
		elseif a >= 1e9 then s = string.format("%.2fB", a / 1e9)
		elseif a >= 1e6 then s = string.format("%.2fM", a / 1e6)
		elseif a >= 1e4 then s = string.format("%.1fK", a / 1e3)
		else s = Commas(a) end
		s = s:gsub("%.00([TBMK])", "%1"):gsub("(%.%d)0([TBMK])", "%1%2")
		return (n < 0 and "-" or "") .. s
	end
	WindUI.FormatTime, WindUI.Abbrev, WindUI.Commas = FormatTime, Abbrev, Commas

	------------------------------------------------------------------
	-- 性能采样 (FPS / Ping / 内存), 所有窗口共用, 第一个窗口创建时启动
	------------------------------------------------------------------
	local Perf = { Fps = 60, Ping = 0, Memory = 0, FpsHist = {}, PingHist = {}, Interval = 1 }
	WindUI.Perf = Perf
	local function StartPerf()
		if Perf.Conn then return end
		local frames, last, wait = 0, os.clock(), 1
		local function push(list, v)
			list[#list + 1] = v
			if #list > 32 then table.remove(list, 1) end
		end
		Perf.Conn = Connect(RunService.RenderStepped, function()
			frames = frames + 1
			local now = os.clock()
			if now - last < wait then return end
			Perf.Fps = math.floor(frames / (now - last) + 0.5)
			frames, last = 0, now
			wait = math.max(tonumber(Perf.Interval) or 2, 0.25)
			local ok, p = pcall(function() return StatsService.Network.ServerStatsItem["Data Ping"]:GetValue() end)
			if ok and type(p) == "number" then
				Perf.Ping = math.floor(p + 0.5)
			else
				local ok2, np = pcall(function() return LocalPlayer:GetNetworkPing() end)
				Perf.Ping = (ok2 and type(np) == "number") and math.floor(np * 2000 + 0.5) or 0
			end
			local ok3, mem = pcall(function() return StatsService:GetTotalMemoryUsageMb() end)
			if ok3 and type(mem) == "number" then Perf.Memory = math.floor(mem + 0.5) end
			push(Perf.FpsHist, Perf.Fps)
			push(Perf.PingHist, Perf.Ping)
		end)
	end

	local function FpsColor(t, fps)
		if fps >= 50 then return t.Success elseif fps >= 30 then return t.Warning end
		return t.Error
	end
	local function PingColor(t, ping)
		if ping <= 90 then return t.Success elseif ping <= 180 then return t.Warning end
		return t.Error
	end

	------------------------------------------------------------------
	-- 小工具
	------------------------------------------------------------------
	local StatusColors = {
		blue = RGB(96, 165, 250), cyan = RGB(34, 211, 238), gold = RGB(250, 204, 21), green = RGB(74, 222, 128),
		orange = RGB(251, 146, 60), pink = RGB(244, 114, 182), purple = RGB(192, 132, 252), gray = RGB(148, 163, 184),
		red = RGB(248, 113, 113), yellow = RGB(250, 204, 21), white = RGB(226, 232, 240),
	}
	local function Tint(name, key)
		return function(t)
			if type(name) == "string" then
				local c = StatusColors[name:lower()] or NamedColors[name]
				if c then return c end
			elseif typeof(name) == "Color3" then
				return name
			end
			return t[key or "Accent"]
		end
	end

	-- 反复重建的小部件 (运行中芯片 / 面板行) 销毁前解除主题绑定, 避免绑定表越积越多
	local function Unbind(inst)
		Bindings[inst] = nil
		Springs[inst] = nil
		for _, d in ipairs(inst:GetDescendants()) do
			Bindings[d] = nil
			Springs[d] = nil
		end
	end
	local function ClearChildren(parent)
		for _, c in ipairs(parent:GetChildren()) do
			if c:IsA("GuiObject") then
				Unbind(c)
				c:Destroy()
			end
		end
	end

	-- Text 的封装: 没给尺寸时默认整行宽 + 自动高度
	local function Label(props)
		if props.Size == nil then
			props.Size = UDim2.new(1, 0, 0, 0)
			if props.AutomaticSize == nil then props.AutomaticSize = Enum.AutomaticSize.Y end
		end
		return Text(props)
	end

	-- 玻璃卡片 (不放铺满型子元素时可以 AutomaticSize)
	local function Card(parent, props)
		props = props or {}
		local class = props.Class or "Frame"
		local st = { Hover = false }
		local p = {
			BorderSizePixel = 0,
			Theme = {
				BackgroundColor3 = "Element",
				BackgroundTransparency = function(t)
					return st.Hover and math.max(t.ElementT - t.HoverDelta * 0.6, 0) or t.ElementT
				end,
			},
			Parent = parent,
		}
		if class == "TextButton" then
			p.Text = ""
			p.AutoButtonColor = false
		end
		for k, v in pairs(props) do
			if k ~= "Class" and k ~= "Shine" then p[k] = v end
		end
		local f = Create(class, p)
		Corner(14, f)
		local stroke = Rim(f, function(t)
			return st.Hover and math.max(t.ElementStrokeT - 0.32, 0) or t.ElementStrokeT
		end)
		-- 玻璃反光: 一道斜向柔光带, 鼠标在卡片上移动时跟着横向滑动
		-- (内部用列表布局 / 自动高度的卡片传 Shine = false, 铺满的反光层会被当成列表项)
		local shine = props.Shine ~= false and Create("Frame", {
			Name = "Shine", Size = UDim2.fromScale(1, 1), BackgroundColor3 = WHITE, BackgroundTransparency = 1,
			BorderSizePixel = 0, Parent = f,
		})
		local sg = shine and Create("UIGradient", {
			Rotation = 18,
			Transparency = NS({ { 0, 1 }, { 0.3, 1 }, { 0.5, 0 }, { 0.7, 1 }, { 1, 1 } }),
			Parent = shine,
		})
		if shine then Corner(14, shine) end
		local function track(x)
			local w = f.AbsoluteSize.X
			if not sg or w <= 0 then return end
			local rel = math.clamp((x - f.AbsolutePosition.X) / w, 0, 1)
			Spring(sg, { Offset = Vector2.new(rel - 0.5, 0) }, 3, 1)
		end
		f.MouseEnter:Connect(function(x)
			st.Hover = true
			Restyle(f, 6)
			Restyle(stroke, 6)
			if sg then
				Set(sg, { Offset = Vector2.new(math.clamp((x - f.AbsolutePosition.X) / math.max(f.AbsoluteSize.X, 1), 0, 1) - 0.5, 0) })
				Spring(shine, { BackgroundTransparency = WindUI.Theme.Dark and 0.93 or 0.6 }, 4, 1)
			end
		end)
		f.MouseMoved:Connect(track)
		f.MouseLeave:Connect(function()
			st.Hover = false
			Restyle(f, 4)
			Restyle(stroke, 4)
			if shine then Spring(shine, { BackgroundTransparency = 1 }, 3, 1) end
		end)
		return f
	end

	-- 数字滚动: 数值变化时从旧值滚到新值
	local function Counter(label, fmt)
		local nv = Instance.new("NumberValue")
		local C = {}
		nv.Changed:Connect(function(v)
			if label.Parent then label.Text = fmt(v) end
		end)
		function C:Set(v)
			v = tonumber(v)
			if not v then return end
			if C.Value == nil then
				C.Value = v
				nv.Value = v
				label.Text = fmt(v)
				return
			end
			if v == C.Value then
				if not C.Tw then label.Text = fmt(v) end -- 主题变了也要刷新颜色
				return
			end
			C.Value = v
			if C.Tw then C.Tw:Cancel() end
			local tw = TweenService:Create(nv, TweenInfo.new(0.7, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { Value = v })
			C.Tw = tw
			tw.Completed:Connect(function()
				if C.Tw == tw then
					C.Tw = nil
					if label.Parent then label.Text = fmt(v) end
				end
			end)
			tw:Play()
		end
		return C
	end

	-- 循环呼吸光圈 (挂在小圆点下面)
	local function Pulse(dot, size, color, period)
		local halo = Create("Frame", {
			Name = "Pulse", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(1, 1), BorderSizePixel = 0, BackgroundTransparency = 0.35,
			Theme = { BackgroundColor3 = color }, Parent = dot,
		})
		Corner(UDim.new(1, 0), halo)
		TweenService:Create(halo, TweenInfo.new(period or 1.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, -1), {
			Size = UDim2.fromOffset(size, size), BackgroundTransparency = 1,
		}):Play()
		return halo
	end

	-- 彩色小图标块
	local function Chip(parent, icon, size, color, props)
		local p = {
			Size = UDim2.fromOffset(size, size),
			BorderSizePixel = 0,
			BackgroundTransparency = 0.82,
			Theme = { BackgroundColor3 = color },
			Parent = parent,
		}
		for k, v in pairs(props or {}) do p[k] = v end
		local chip = Create("Frame", p)
		Corner(math.floor(size * 0.3), chip)
		local ic = IconImage(icon, math.floor(size * 0.52), {
			AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
			Theme = { ImageColor3 = color }, Parent = chip,
		})
		return chip, ic
	end

	local function SectionTitle(parent, text, order)
		local row = Create("Frame", {
			Name = "SectionTitle", Size = UDim2.new(1, 0, 0, 24), BackgroundTransparency = 1,
			LayoutOrder = order, Parent = parent,
		})
		local bar, grad = AccentFill(row, {
			AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 2, 0.5, 0), Size = UDim2.fromOffset(4, 14),
		})
		grad.Rotation = 90
		Corner(2, bar)
		Label({ Text = text, Font = "Bold", TextSize = 14, Position = UDim2.fromOffset(14, 0), Size = UDim2.new(1, -14, 1, 0), Parent = row })
		return row
	end

	-- 血量 / 能量条
	local function Bar(parent, order, labelText, color)
		local holder = Create("Frame", {
			Size = UDim2.new(1, 0, 0, 28), BackgroundTransparency = 1, LayoutOrder = order, Parent = parent,
		})
		Label({
			Text = labelText, TextSize = 11, Font = "SemiBold", Size = UDim2.new(0.5, 0, 0, 14),
			Theme = { TextColor3 = "SubText" }, Parent = holder,
		})
		local val = Label({
			Text = "", TextSize = 11, Font = "SemiBold", AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0),
			Size = UDim2.new(0.5, 0, 0, 14), TextXAlignment = Enum.TextXAlignment.Right, Parent = holder,
		})
		local track = Create("Frame", {
			Position = UDim2.fromOffset(0, 18), Size = UDim2.new(1, 0, 0, 6), BorderSizePixel = 0,
			Theme = { BackgroundColor3 = "Track", BackgroundTransparency = "TrackT" }, Parent = holder,
		})
		Corner(UDim.new(1, 0), track)
		local fill = Create("Frame", {
			Size = UDim2.fromScale(0, 1), BorderSizePixel = 0, Theme = { BackgroundColor3 = color }, Parent = track,
		})
		Corner(UDim.new(1, 0), fill)
		Create("UIGradient", { Transparency = NS({ { 0, 0.3 }, { 1, 0 } }), Parent = fill })
		local glint = Create("Frame", {
			Name = "Glint", Size = UDim2.fromScale(1, 1), BackgroundColor3 = WHITE, BackgroundTransparency = 0.45,
			BorderSizePixel = 0, Parent = fill,
		})
		Corner(UDim.new(1, 0), glint)
		local gg = Create("UIGradient", {
			Transparency = NS({ { 0, 1 }, { 0.42, 1 }, { 0.5, 0 }, { 0.58, 1 }, { 1, 1 } }),
			Offset = Vector2.new(-1, 0), Parent = glint,
		})
		TweenService:Create(gg, TweenInfo.new(1.3, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, false, 2.4), {
			Offset = Vector2.new(1, 0),
		}):Play()
		local B = {}
		function B:Set(cur, max)
			cur, max = tonumber(cur) or 0, math.max(tonumber(max) or 1, 1)
			Spring(fill, { Size = UDim2.fromScale(math.clamp(cur / max, 0, 1), 1) }, 2.5, 1)
			val.Text = Abbrev(math.floor(cur)) .. " / " .. Abbrev(math.floor(max))
		end
		return B
	end

	-- 迷你柱状图 (FPS / 延迟历史)
	local function Spark(parent, n)
		local holder = Create("Frame", {
			Name = "Spark", AnchorPoint = Vector2.new(1, 1), Position = UDim2.new(1, -12, 1, -12),
			Size = UDim2.new(0.5, -12, 0, 18), BackgroundTransparency = 1, Parent = parent,
		})
		local bars = {}
		for i = 1, n do
			local b = Create("Frame", {
				AnchorPoint = Vector2.new(0, 1), Position = UDim2.new((i - 1) / n, 1, 1, 0),
				Size = UDim2.new(1 / n, -2, 0.1, 0), BorderSizePixel = 0, BackgroundTransparency = 0.5,
				BackgroundColor3 = WindUI.Theme.Accent, Visible = false, Parent = holder,
			})
			Corner(2, b)
			bars[i] = b
		end
		local S = {}
		function S:Set(hist, maxv, colorFn)
			local count = #hist
			local top = maxv or 1
			for _, v in ipairs(hist) do top = math.max(top, v) end
			for i = 1, n do
				local v = hist[count - n + i]
				local b = bars[i]
				if v then
					b.Visible = true
					b.Size = UDim2.new(1 / n, -2, math.clamp(v / top, 0.08, 1), 0)
					if colorFn then b.BackgroundColor3 = colorFn(v) end
					b.BackgroundTransparency = (i == n) and 0.05 or 0.45
				else
					b.Visible = false
				end
			end
		end
		return S
	end

	local function StatTile(parent, order, icon, label, color)
		local tile = Card(parent, { LayoutOrder = order })
		Chip(tile, icon, 26, color, { Position = UDim2.fromOffset(12, 12) })
		Label({
			Text = label, TextSize = 12, Font = "SemiBold", Position = UDim2.fromOffset(46, 12), Size = UDim2.new(1, -54, 0, 26),
			TextTruncate = Enum.TextTruncate.AtEnd, Theme = { TextColor3 = "SubText" }, Parent = tile,
		})
		local value = Label({
			Text = "--", Font = "Bold", TextSize = 21, Position = UDim2.fromOffset(12, 44), Size = UDim2.new(1, -24, 0, 26),
			TextTruncate = Enum.TextTruncate.AtEnd, Parent = tile,
		})
		return tile, value
	end

	local function Badge(parent, b, order)
		local text, icon, color = b, nil, nil
		if type(b) == "table" then text, icon, color = b.Text or b.Title, b.Icon, b.Color end
		local chip = Create("Frame", {
			Size = UDim2.fromOffset(0, 24), AutomaticSize = Enum.AutomaticSize.X, LayoutOrder = order, BorderSizePixel = 0,
			Theme = { BackgroundColor3 = "Field", BackgroundTransparency = "FieldT" }, Parent = parent,
		})
		Corner(UDim.new(1, 0), chip)
		Rim(chip, "ElementStrokeT")
		Padding(0, 0, (icon and GetIcon(icon)) and 8 or 10, 10, chip)
		List(chip, 5, true, { VerticalAlignment = Enum.VerticalAlignment.Center })
		if icon and GetIcon(icon) then
			IconImage(icon, 12, { LayoutOrder = 1, Theme = { ImageColor3 = Tint(color) }, Parent = chip })
		end
		Label({
			Text = tostring(text or ""), Font = "SemiBold", TextSize = 12, LayoutOrder = 2,
			Size = UDim2.new(0, 0, 1, 0), AutomaticSize = Enum.AutomaticSize.X, Parent = chip,
		})
		return chip
	end

	local function Greeting(L)
		local h = tonumber(os.date("%H")) or 12
		if h < 5 then return L.Night elseif h < 11 then return L.Morning elseif h < 13 then return L.Noon
		elseif h < 18 then return L.Afternoon end
		return L.Evening
	end

	local function SubOf(host)
		local h = host
		for _ = 1, 8 do
			if not h then return nil end
			if h.__type == "SubTab" then return h end
			h = h._ParentHost
		end
	end

	local function Alive(E)
		return E.ElementFrame ~= nil and E.ElementFrame.Parent ~= nil
	end

	------------------------------------------------------------------
	-- 开关登记 / 运行中的功能
	------------------------------------------------------------------
	function WindowMethods:_AddToggle(E, host, cfg)
		self._toggles = self._toggles or {}
		table.insert(self._toggles, E)
		local tab = E.Tab
		E.IsSetting = (tab and tab.IsSettings) or cfg.IsSetting == true
		if tab then tab._toggleN = (tab._toggleN or 0) + 1 end
		local sub = SubOf(host)
		-- 开始时间按控件位置记在库里, 界面重建 (换海 / 换语言, 标题会变) 后运行时长不归零
		local key = table.concat({
			tostring(self.Title),
			tostring(tab and tab.Index or 0),
			tostring(sub and sub.Index or 0),
			tostring(cfg.Flag or (tab and tab._toggleN) or #self._toggles),
		}, "/")
		E._StartKey = key
		local starts = WindUI._ToggleStarts
		E.StartedAt = E.Value and (starts[key] or tick()) or nil
		starts[key] = E.StartedAt
		if E.Value then self:_RunningDirty() end
	end

	function WindowMethods:_ToggleChanged()
		self:_RunningDirty()
	end

	function WindowMethods:_RunningDirty()
		if self._dirty then return end
		self._dirty = true
		task.defer(function()
			self._dirty = false
			if not self.Destroyed then self:_RefreshRunning() end
		end)
	end

	-- 打开着的开关 (默认不含 IsSettings 标签页里的常驻开关)
	function WindowMethods:GetRunning(includeSettings)
		local out = {}
		local list = self._toggles or {}
		for i = #list, 1, -1 do
			local E = list[i]
			if not Alive(E) and E.ElementFrame and not E.ElementFrame:IsDescendantOf(game) then
				table.remove(list, i)
			elseif E.Value and Alive(E) and (includeSettings or not E.IsSetting) then
				out[#out + 1] = E
			end
		end
		table.sort(out, function(a, b) return (a.StartedAt or 0) < (b.StartedAt or 0) end)
		return out
	end

	function WindowMethods:GetSettingsOn()
		local out = {}
		for _, E in ipairs(self._toggles or {}) do
			if E.Value and E.IsSetting and Alive(E) then out[#out + 1] = E end
		end
		return out
	end

	function WindowMethods:OnRunningChanged(fn)
		self._runListeners = self._runListeners or {}
		table.insert(self._runListeners, fn)
	end

	function WindowMethods:_RefreshRunning()
		local list = self:GetRunning()
		local n = #list
		if self._homeBadge then
			self._homeBadge.Visible = n > 0
			self._homeBadgeText.Text = tostring(n)
		end
		for _, fn in ipairs(self._runListeners or {}) do SafeCall(fn, list) end
		if self._drawer and self._drawer.Open then self._drawer:Render() end
	end

	function WindowMethods:StopAll(includeSettings)
		for _, E in ipairs(self:GetRunning(includeSettings)) do
			SafeCall(function() E:Set(false) end)
		end
	end

	function WindowMethods:OnTick(fn)
		self._tickers = self._tickers or {}
		table.insert(self._tickers, fn)
	end

	function WindowMethods:IsOpen()
		return not self.Closed
	end

	-- "刷怪 / 任务" 这种所在位置
	function WindowMethods:PathOf(E)
		local parts = {}
		if E.Tab and E.Tab.Title then parts[1] = tostring(E.Tab.Title) end
		local sub = SubOf(E.Parent)
		if sub and sub.Title then parts[#parts + 1] = tostring(sub.Title) end
		return table.concat(parts, " / ")
	end

	-- 跳到控件所在页面并滚动到它
	function WindowMethods:Locate(E)
		if not E or not Alive(E) then return end
		self:CloseRunningPanel()
		if self.Closed then self:Open() end
		local tab = E.Tab
		if tab and tab.UIElements then self:SelectTab(tab) end
		local sub = SubOf(E.Parent)
		if sub and sub.Select then sub:Select() end
		local h = E.Parent
		for _ = 1, 8 do
			if not h then break end
			if h.__type == "Section" and h.Opened == false and h.Open then h:Open() end
			h = h._ParentHost
		end
		task.delay(0.2, function()
			local page = tab and tab.UIElements and tab.UIElements.Page
			if not page or not Alive(E) then return end
			local s = EffectiveScale(page)
			local y = page.CanvasPosition.Y + (E.ElementFrame.AbsolutePosition.Y - page.AbsolutePosition.Y) / s - 40
			local maxY = math.max(page.AbsoluteCanvasSize.Y / s - page.AbsoluteWindowSize.Y / s, 0)
			Spring(page, { CanvasPosition = Vector2.new(0, math.clamp(y, 0, maxY)) }, 3, 1)
			task.delay(0.3, function()
				if Alive(E) and E.Highlight then E:Highlight() end
			end)
		end)
	end

	------------------------------------------------------------------
	-- 运行中功能面板 (从窗口右侧滑出)
	------------------------------------------------------------------
	local function MiniSwitch(parent)
		local track = Create("TextButton", {
			Text = "", AutoButtonColor = false, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -12, 0.5, 0),
			Size = UDim2.fromOffset(38, 22), BackgroundColor3 = WHITE, BorderSizePixel = 0, Parent = parent,
		})
		Corner(UDim.new(1, 0), track)
		local grad = Create("UIGradient", { Color = AccentSequence(), Parent = track })
		local knob = Create("Frame", {
			AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 18, 0.5, 0), Size = UDim2.fromOffset(18, 18),
			BackgroundColor3 = WHITE, BorderSizePixel = 0, Parent = track,
		})
		Corner(UDim.new(1, 0), knob)
		return track, knob, grad
	end

	local function MakeDrawer(W)
		local L = W.Labels
		local D = { Open = false, Rows = {} }
		local layer = Create("TextButton", {
			Name = "RunningPanel", Text = "", AutoButtonColor = false,
			Size = UDim2.fromScale(1, 1), BackgroundColor3 = BLACK, BackgroundTransparency = 1,
			ClipsDescendants = true, Visible = false, ZIndex = 55, Parent = W.UIElements.Canvas,
		})
		Corner(W._radius or 18, layer)
		local panel = Create("TextButton", {
			Name = "Panel", Text = "", AutoButtonColor = false,
			AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 360, 0, 0), Size = UDim2.new(0, 330, 1, 0),
			BorderSizePixel = 0,
			Theme = { BackgroundColor3 = "Glass", BackgroundTransparency = function(t) return math.min(GlassT(t), 0.05) end },
			Parent = layer,
		})
		Corner(W._radius or 18, panel)
		Rim(panel, "StrokeT", 1.2)

		-- 头部
		local head = Create("Frame", { Size = UDim2.new(1, 0, 0, 68), BackgroundTransparency = 1, Parent = panel })
		Chip(head, "activity", 34, "Success", { AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 16, 0.5, 0) })
		Label({ Text = L.Running, Font = "Bold", TextSize = 15, Position = UDim2.fromOffset(60, 13), Size = UDim2.new(1, -110, 0, 22), Parent = head })
		local subtitle = Label({
			Text = "", TextSize = 12, Position = UDim2.fromOffset(60, 36), Size = UDim2.new(1, -110, 0, 16),
			Theme = { TextColor3 = "SubText" }, Parent = head,
		})
		local close = Create("TextButton", {
			Text = "", AutoButtonColor = false, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -14, 0.5, 0),
			Size = UDim2.fromOffset(30, 30), BorderSizePixel = 0,
			Theme = { BackgroundColor3 = "Element", BackgroundTransparency = "ElementT" }, Parent = head,
		})
		Corner(UDim.new(1, 0), close)
		Rim(close, "ElementStrokeT")
		IconImage("x", 15, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Parent = close })
		PressScale(close)
		Create("Frame", {
			AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 16, 1, 0), Size = UDim2.new(1, -32, 0, 1),
			BorderSizePixel = 0, BackgroundTransparency = 0.88, Theme = { BackgroundColor3 = "Text" }, Parent = head,
		})

		local list = Create("ScrollingFrame", {
			Position = UDim2.fromOffset(0, 68), Size = UDim2.new(1, 0, 1, -68 - 64),
			BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 3, ScrollBarImageTransparency = 0.45,
			CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
			ScrollingDirection = Enum.ScrollingDirection.Y, Theme = { ScrollBarImageColor3 = "Accent" }, Parent = panel,
		})
		Padding(10, 12, 14, 14, list)
		List(list, 6)

		-- 底部 "全部停止" (点两次确认)
		local foot = Create("Frame", {
			AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromScale(0, 1), Size = UDim2.new(1, 0, 0, 64),
			BackgroundTransparency = 1, Parent = panel,
		})
		local stopAll = Create("TextButton", {
			Text = "", AutoButtonColor = false, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.new(1, -28, 0, 38), BorderSizePixel = 0, BackgroundTransparency = 0.86,
			Theme = { BackgroundColor3 = "Error" }, Parent = foot,
		})
		Corner(11, stopAll)
		Create("UIStroke", { Transparency = 0.6, Theme = { Color = "Error" }, Parent = stopAll })
		local stopRow = Create("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(0, 20),
			AutomaticSize = Enum.AutomaticSize.X, BackgroundTransparency = 1, Parent = stopAll,
		})
		List(stopRow, 7, true, { VerticalAlignment = Enum.VerticalAlignment.Center })
		IconImage("power", 15, { LayoutOrder = 1, Theme = { ImageColor3 = "Error" }, Parent = stopRow })
		local stopText = Label({
			Text = L.StopAll, Font = "Bold", TextSize = 14, LayoutOrder = 2,
			Size = UDim2.new(0, 0, 1, 0), AutomaticSize = Enum.AutomaticSize.X, Theme = { TextColor3 = "Error" }, Parent = stopRow,
		})
		PressScale(stopAll)
		local armed, armToken = false, 0
		stopAll.MouseButton1Click:Connect(function()
			if #W:GetRunning() == 0 then return end
			if not armed then
				armed = true
				armToken = armToken + 1
				local my = armToken
				stopText.Text = L.ConfirmStop
				Tween(stopAll, 0.15, { BackgroundTransparency = 0.7 })
				task.delay(3, function()
					if armed and my == armToken then
						armed = false
						stopText.Text = L.StopAll
						Tween(stopAll, 0.2, { BackgroundTransparency = 0.86 })
					end
				end)
				return
			end
			armed = false
			stopText.Text = L.StopAll
			Tween(stopAll, 0.2, { BackgroundTransparency = 0.86 })
			W:StopAll(false)
			WindUI:Notify({ Title = W.Title, Content = L.StoppedAll, Type = "Success", Duration = 3 })
		end)

		local settingsOpen = false

		local function Row(E, order, isSetting)
			local row = Create("Frame", {
				Name = "Row", Size = UDim2.new(1, 0, 0, 56), LayoutOrder = order, BorderSizePixel = 0,
				Theme = { BackgroundColor3 = "Element", BackgroundTransparency = "ElementT" }, Parent = list,
			})
			Corner(11, row)
			Rim(row, "ElementStrokeT")
			local color = isSetting and "Accent" or "Success"
			local dot = Create("Frame", {
				AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 14, 0.5, 0), Size = UDim2.fromOffset(8, 8),
				BorderSizePixel = 0, Theme = { BackgroundColor3 = color }, Parent = row,
			})
			Corner(UDim.new(1, 0), dot)
			local halo = Create("Frame", {
				AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(8, 8),
				BorderSizePixel = 0, BackgroundTransparency = 0.5, Theme = { BackgroundColor3 = color }, Parent = dot,
			})
			Corner(UDim.new(1, 0), halo)
			Label({
				Text = tostring(E.Title or "?"), Font = "SemiBold", TextSize = 13, Position = UDim2.fromOffset(32, 10),
				Size = UDim2.new(1, -124, 0, 18), TextTruncate = Enum.TextTruncate.AtEnd, Parent = row,
			})
			local sub = Label({
				Text = W:PathOf(E), TextSize = 11, Position = UDim2.fromOffset(32, 30), Size = UDim2.new(1, -124, 0, 14),
				TextTruncate = Enum.TextTruncate.AtEnd, Theme = { TextColor3 = "SubText" }, Parent = row,
			})
			local locate = Create("TextButton", {
				Text = "", AutoButtonColor = false, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -58, 0.5, 0),
				Size = UDim2.fromOffset(28, 28), BorderSizePixel = 0, BackgroundTransparency = 1,
				Theme = { BackgroundColor3 = "Text" }, Parent = row,
			})
			Corner(8, locate)
			IconImage("locate-fixed", 15, {
				AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
				Theme = { ImageColor3 = "SubText" }, Parent = locate,
			})
			locate.MouseEnter:Connect(function() Tween(locate, 0.12, { BackgroundTransparency = 0.9 }) end)
			locate.MouseLeave:Connect(function() Tween(locate, 0.15, { BackgroundTransparency = 1 }) end)
			locate.MouseButton1Click:Connect(function() W:Locate(E) end)
			Tooltip.Attach(locate, L.Locate)
			local sw, knob, grad = MiniSwitch(row)
			sw.MouseButton1Click:Connect(function()
				Tween(knob, 0.2, { Position = UDim2.new(0, 2, 0.5, 0) })
				grad.Enabled = false
				sw.BackgroundColor3 = WindUI.Theme.Track
				sw.BackgroundTransparency = WindUI.Theme.TrackT
				task.delay(0.18, function() SafeCall(function() E:Set(false) end) end)
			end)
			D.Rows[#D.Rows + 1] = { E = E, Sub = sub, Halo = halo, Setting = isSetting }
			return row
		end

		function D:Render()
			ClearChildren(list)
			D.Rows = {}
			local run = W:GetRunning(false)
			local sets = W:GetSettingsOn()
			subtitle.Text = string.format("%d %s", #run, L.Features)
			local order = 0
			if #run == 0 then
				local empty = Create("Frame", { Size = UDim2.new(1, 0, 0, 150), BackgroundTransparency = 1, LayoutOrder = 0, Parent = list })
				IconImage("moon", 34, {
					AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 26),
					Theme = { ImageColor3 = "Placeholder" }, Parent = empty,
				})
				Label({
					Text = L.NoRunning, Font = "SemiBold", TextSize = 14, Position = UDim2.fromOffset(0, 72), Size = UDim2.new(1, 0, 0, 20),
					TextXAlignment = Enum.TextXAlignment.Center, Parent = empty,
				})
				Label({
					Text = L.NoRunningHint, TextSize = 12, Position = UDim2.fromOffset(0, 96), Size = UDim2.new(1, 0, 0, 34),
					TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Center, TextYAlignment = Enum.TextYAlignment.Top,
					Theme = { TextColor3 = "SubText" }, Parent = empty,
				})
			end
			for _, E in ipairs(run) do
				order = order + 1
				Row(E, order, false)
			end
			if #sets > 0 then
				order = order + 1
				local head2 = Create("TextButton", {
					Text = "", AutoButtonColor = false, BackgroundTransparency = 1,
					Size = UDim2.new(1, 0, 0, 30), LayoutOrder = order, Parent = list,
				})
				Label({
					Text = string.format("%s  ·  %d", L.Settings, #sets), Font = "Bold", TextSize = 12,
					Position = UDim2.fromOffset(4, 0), Size = UDim2.new(1, -30, 1, 0),
					Theme = { TextColor3 = "SubText" }, Parent = head2,
				})
				IconImage("chevron-down", 14, {
					AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -6, 0.5, 0), Rotation = settingsOpen and 0 or -90,
					Theme = { ImageColor3 = "SubText" }, Parent = head2,
				})
				head2.MouseButton1Click:Connect(function()
					settingsOpen = not settingsOpen
					D:Render()
				end)
				if settingsOpen then
					for _, E in ipairs(sets) do
						order = order + 1
						Row(E, order, true)
					end
				end
			end
			D:Tick()
		end

		local pulse = false
		function D:Tick()
			pulse = not pulse
			local now = tick()
			for _, r in ipairs(D.Rows) do
				if r.Sub.Parent then
					local path = W:PathOf(r.E)
					if r.E.StartedAt and not r.Setting then
						r.Sub.Text = string.format("%s  ·  %s %s", path, L.Uptime, FormatTime(now - r.E.StartedAt))
					end
					r.Halo.Size = UDim2.fromOffset(8, 8)
					r.Halo.BackgroundTransparency = 0.45
					if pulse then
						Tween(r.Halo, TweenInfo.new(0.9, Enum.EasingStyle.Quad), { Size = UDim2.fromOffset(18, 18), BackgroundTransparency = 1 })
					end
				end
			end
		end

		function D:Show()
			D.Open = true
			layer.Visible = true
			D:Render()
			Tween(layer, 0.25, { BackgroundTransparency = 0.55 })
			Set(panel, { Position = UDim2.new(1, 360, 0, 0) })
			Spring(panel, { Position = UDim2.new(1, 0, 0, 0) }, 3, 0.85)
		end

		function D:Hide()
			if not D.Open then return end
			D.Open = false
			Tween(layer, 0.2, { BackgroundTransparency = 1 })
			Spring(panel, { Position = UDim2.new(1, 360, 0, 0) }, 4, 1)
			task.delay(0.3, function()
				if not D.Open then layer.Visible = false end
			end)
		end

		layer.MouseButton1Click:Connect(function() D:Hide() end)
		close.MouseButton1Click:Connect(function() D:Hide() end)
		return D
	end

	function WindowMethods:OpenRunningPanel()
		if self.Destroyed then return end
		if not self._drawer then self._drawer = MakeDrawer(self) end
		if self.Closed then self:Open() end
		self._drawer:Show()
	end

	function WindowMethods:CloseRunningPanel()
		if self._drawer then self._drawer:Hide() end
	end

	------------------------------------------------------------------
	-- 语言面板 (顶栏按钮)
	------------------------------------------------------------------
	function WindowMethods:_BuildLanguage(lc)
		local W = self
		if type(lc) ~= "table" or type(lc.Options) ~= "table" or #lc.Options == 0 then return end
		local current = lc.Value
		local layer = Create("TextButton", {
			Name = "LanguagePanel", Text = "", AutoButtonColor = false, Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1, Visible = false, ZIndex = 58, Parent = W.UIElements.Canvas,
		})
		local panel = Create("TextButton", {
			Text = "", AutoButtonColor = false,
			AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -14, 0, TOPBAR - 4), Size = UDim2.new(0, 220, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y, BorderSizePixel = 0,
			Theme = { BackgroundColor3 = "Glass", BackgroundTransparency = function(t) return math.min(GlassT(t), 0.04) end },
			Parent = layer,
		})
		Corner(14, panel)
		Rim(panel, "StrokeT", 1.2)
		Padding(6, 6, 6, 6, panel)
		List(panel, 2)
		local scale = Create("UIScale", { Scale = 1, Parent = panel })
		local head = Label({
			Text = W.Labels.Language, Font = "Bold", TextSize = 12, Size = UDim2.new(1, 0, 0, 26), LayoutOrder = 0,
			Theme = { TextColor3 = "SubText" }, Parent = panel,
		})
		Padding(0, 0, 8, 0, head)

		local P, rows = {}, {}
		local function paint()
			for _, r in ipairs(rows) do
				r.Check.Visible = r.Code == current
				Restyle(r.Btn, 6)
			end
		end
		function P.Open()
			layer.Visible = true
			paint()
			Set(scale, { Scale = 0.92 })
			Spring(scale, { Scale = 1 }, 4, 0.6)
		end
		function P.Close()
			layer.Visible = false
		end
		for i, o in ipairs(lc.Options) do
			local st = { Hover = false }
			local r = { Code = o.Code }
			local btn = Create("TextButton", {
				Text = "", AutoButtonColor = false, Size = UDim2.new(1, 0, 0, 40), LayoutOrder = i, BorderSizePixel = 0,
				Theme = {
					BackgroundColor3 = function(t) return (r.Code == current) and t.Accent or t.Text end,
					BackgroundTransparency = function(t)
						if r.Code == current then return 0.82 end
						return st.Hover and 0.92 or 1
					end,
				},
				Parent = panel,
			})
			Corner(9, btn)
			local hasSub = o.Sub ~= nil and o.Sub ~= ""
			Label({
				Text = tostring(o.Name or o.Code), Font = "SemiBold", TextSize = 13,
				Position = UDim2.fromOffset(12, hasSub and 4 or 0), Size = UDim2.new(1, -44, 0, hasSub and 18 or 40), Parent = btn,
			})
			if hasSub then
				Label({
					Text = tostring(o.Sub), TextSize = 11, Position = UDim2.fromOffset(12, 21), Size = UDim2.new(1, -44, 0, 14),
					Theme = { TextColor3 = "SubText" }, Parent = btn,
				})
			end
			r.Check = IconImage("check", 15, {
				AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -12, 0.5, 0),
				Theme = { ImageColor3 = "Accent" }, Parent = btn,
			})
			r.Btn = btn
			btn.MouseEnter:Connect(function() st.Hover = true Restyle(btn, 6) end)
			btn.MouseLeave:Connect(function() st.Hover = false Restyle(btn, 4) end)
			btn.MouseButton1Click:Connect(function()
				local changed = current ~= o.Code
				current = o.Code
				paint()
				P.Close()
				if changed then task.spawn(SafeCall, lc.Callback, o.Code) end
			end)
			rows[i] = r
		end
		paint()
		layer.MouseButton1Click:Connect(P.Close)
		W._langPanel = P
		W:CreateTopbarButton("Language", "languages", function()
			if layer.Visible then P.Close() else P.Open() end
		end, 0)
		W:OnClose(P.Close)
		return P
	end

	------------------------------------------------------------------
	-- 首页仪表盘
	------------------------------------------------------------------
	local function BuildHome(W, H)
		local L = W.Labels
		local page = W.HomeTab.UIElements.Page
		local layout = page:FindFirstChildOfClass("UIListLayout")
		if layout then layout.Padding = UDim.new(0, 10) end
		local order = 0
		local function nextOrder() order = order + 1 return order end

		-- 角色卡 ---------------------------------------------------------
		local hero = Card(page, { Name = "Hero", Size = UDim2.new(1, 0, 0, 150), LayoutOrder = nextOrder() })
		-- 极光: 两层主题色柔光反向缓慢漂移
		local wash = Create("Frame", { Size = UDim2.fromScale(1, 1), BorderSizePixel = 0, BackgroundColor3 = WHITE, Parent = hero })
		Corner(14, wash)
		local washGrad = Create("UIGradient", { Rotation = 25, Transparency = NS({ { 0, 0.84 }, { 0.5, 0.96 }, { 1, 1 } }), Parent = wash })
		Bind(washGrad, { Color = AccentSequence })
		local wash2 = Create("Frame", { Size = UDim2.fromScale(1, 1), BorderSizePixel = 0, BackgroundColor3 = WHITE, Parent = hero })
		Corner(14, wash2)
		local washGrad2 = Create("UIGradient", { Rotation = 200, Transparency = NS({ { 0, 0.88 }, { 0.45, 0.97 }, { 1, 1 } }), Parent = wash2 })
		Bind(washGrad2, { Color = function(t) return CS({ { 0, t.Accent2 }, { 1, t.Accent } }) end })
		TweenService:Create(washGrad, TweenInfo.new(7, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {
			Offset = Vector2.new(0.3, 0.1), Rotation = 45,
		}):Play()
		TweenService:Create(washGrad2, TweenInfo.new(9, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {
			Offset = Vector2.new(-0.25, -0.1), Rotation = 175,
		}):Play()

		local ring = Create("Frame", {
			AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 18, 0.5, 0), Size = UDim2.fromOffset(96, 96),
			BorderSizePixel = 0, BackgroundColor3 = WHITE, Parent = hero,
		})
		Corner(UDim.new(1, 0), ring)
		local ringGrad = Create("UIGradient", { Parent = ring })
		Bind(ringGrad, { Color = AccentSequence })
		local avatar = Create("ImageLabel", {
			AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(88, 88),
			Image = string.format("rbxthumb://type=AvatarHeadShot&id=%d&w=150&h=150", LocalPlayer.UserId),
			BorderSizePixel = 0, Theme = { BackgroundColor3 = "Glass" }, Parent = ring,
		})
		Corner(UDim.new(1, 0), avatar)
		local online = Create("Frame", {
			AnchorPoint = Vector2.new(1, 1), Position = UDim2.new(0, 112, 0.5, 46), Size = UDim2.fromOffset(16, 16),
			BorderSizePixel = 0, ZIndex = 3, Theme = { BackgroundColor3 = "Success" }, Parent = hero,
		})
		Corner(UDim.new(1, 0), online)
		Pulse(online, 30, "Success", 1.8)
		Create("UIStroke", { Thickness = 3, Theme = { Color = "Glass" }, Parent = online })

		-- 右侧: 本次运行 + 血量 / 能量
		local rightCol = Create("Frame", {
			AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -18, 0.5, 0), Size = UDim2.new(0, 190, 1, -30),
			BackgroundTransparency = 1, Parent = hero,
		})
		List(rightCol, 4, false, { VerticalAlignment = Enum.VerticalAlignment.Center })
		local sessionRow = Create("Frame", { Size = UDim2.new(1, 0, 0, 40), BackgroundTransparency = 1, LayoutOrder = 1, Parent = rightCol })
		Label({
			Text = L.Session, TextSize = 11, Font = "SemiBold", Size = UDim2.new(1, 0, 0, 14),
			TextXAlignment = Enum.TextXAlignment.Right, Theme = { TextColor3 = "SubText" }, Parent = sessionRow,
		})
		local sessionVal = Label({
			Text = "00:00", Font = "Heavy", TextSize = 22, Position = UDim2.fromOffset(0, 14), Size = UDim2.new(1, 0, 0, 26),
			TextXAlignment = Enum.TextXAlignment.Right, Parent = sessionRow,
		})
		local hpBar = Bar(rightCol, 2, L.Health, "Success")
		local enBar = Bar(rightCol, 3, L.Energy, "Accent")

		-- 中间: 问候 / 名字 / 徽章
		local mid = Create("Frame", {
			Position = UDim2.fromOffset(132, 0), Size = UDim2.new(1, -132 - 222, 1, 0), BackgroundTransparency = 1, Parent = hero,
		})
		List(mid, 3, false, { VerticalAlignment = Enum.VerticalAlignment.Center })
		local greetRow = Create("Frame", { Size = UDim2.new(1, 0, 0, 18), BackgroundTransparency = 1, LayoutOrder = 1, Parent = mid })
		local greetIcon = IconImage("sun", 14, {
			AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 0, 0.5, 0), Theme = { ImageColor3 = Tint("gold") }, Parent = greetRow,
		})
		local greet = Label({
			Text = "", TextSize = 13, Position = UDim2.fromOffset(20, 0), Size = UDim2.new(1, -20, 1, 0),
			Theme = { TextColor3 = "SubText" }, Parent = greetRow,
		})
		local nameLabel = Label({
			Text = LocalPlayer.DisplayName, Font = "Heavy", TextSize = 24, LayoutOrder = 2, Size = UDim2.new(1, 0, 0, 28),
			TextTruncate = Enum.TextTruncate.AtEnd, Theme = { TextColor3 = function() return WHITE end }, Parent = mid,
		})
		Bind(Create("UIGradient", { Parent = nameLabel }), { Color = TitleSequence })
		Label({
			Text = "@" .. LocalPlayer.Name, TextSize = 12, LayoutOrder = 3, TextTruncate = Enum.TextTruncate.AtEnd,
			Theme = { TextColor3 = "Placeholder" }, Parent = mid,
		})
		Create("Frame", { Size = UDim2.fromOffset(0, 4), BackgroundTransparency = 1, LayoutOrder = 4, Parent = mid })
		local badges = Create("Frame", {
			Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, LayoutOrder = 5, Parent = mid,
		})
		List(badges, 5, true, { Wraps = true })

		local lastBadgeKey
		local function refreshBadges()
			local blist = {}
			if type(H.Badges) == "function" then
				local ok, res = pcall(H.Badges)
				if ok and type(res) == "table" then blist = res end
			elseif type(H.Badges) == "table" then
				blist = H.Badges
			end
			local keyParts = {}
			for i, b in ipairs(blist) do keyParts[i] = type(b) == "table" and tostring(b.Text or b.Title) or tostring(b) end
			local key = table.concat(keyParts, "|")
			if key == lastBadgeKey then return end
			lastBadgeKey = key
			ClearChildren(badges)
			for i, b in ipairs(blist) do
				if i > 6 then break end
				Badge(badges, b, i)
			end
			-- 最多两行, 放不下从后往前藏 (次要的排在后面)
			local stamp = key
			task.defer(function()
				local kids = {}
				for _, c in ipairs(badges:GetChildren()) do
					if c:IsA("GuiObject") then kids[#kids + 1] = c end
				end
				table.sort(kids, function(a, b) return a.LayoutOrder < b.LayoutOrder end)
				for _ = 1, 8 do
					if lastBadgeKey ~= stamp or #kids <= 1 then break end
					if badges.AbsoluteSize.Y <= (24 * 2 + 5 + 1) * EffectiveScale(badges) then break end
					local last = table.remove(kids)
					Unbind(last)
					last:Destroy()
					task.wait()
				end
			end)
		end

		-- 窄窗口时藏掉右侧, 名字区占满
		local lastW = 0
		local function relayout()
			local s = EffectiveScale(hero)
			local w = hero.AbsoluteSize.X / s
			if w <= 0 or math.abs(w - lastW) < 4 then return end
			lastW = w
			local wide = w >= 480
			rightCol.Visible = wide
			mid.Size = UDim2.new(1, wide and -(132 + 222) or -(132 + 14), 1, 0)
			lastBadgeKey = nil
			refreshBadges()
		end
		hero:GetPropertyChangedSignal("AbsoluteSize"):Connect(relayout)

		-- 性能 4 格 -------------------------------------------------------
		local statsRow = Create("Frame", {
			Name = "Stats", Size = UDim2.new(1, 0, 0, 92), BackgroundTransparency = 1, LayoutOrder = nextOrder(), Parent = page,
		})
		Create("UIGridLayout", {
			CellSize = UDim2.new(0.25, -6, 1, 0), CellPadding = UDim2.fromOffset(8, 0),
			SortOrder = Enum.SortOrder.LayoutOrder, Parent = statsRow,
		})
		local fpsTile, fpsVal = StatTile(statsRow, 1, "gauge", L.Fps, "Success")
		local fpsSpark = Spark(fpsTile, 14)
		local pingTile, pingVal = StatTile(statsRow, 2, "wifi", L.Ping, "Accent")
		local pingSpark = Spark(pingTile, 14)
		local plTile, plVal = StatTile(statsRow, 3, "users", L.Players, "Accent2")
		local plSub = Label({
			Text = "", TextSize = 11, Position = UDim2.new(0, 12, 1, -26), Size = UDim2.new(1, -24, 0, 14),
			TextTruncate = Enum.TextTruncate.AtEnd, Theme = { TextColor3 = "SubText" }, Parent = plTile,
		})
		local memTile, memVal = StatTile(statsRow, 4, "cpu", L.Memory, "Warning")
		local memSub = Label({
			Text = "", TextSize = 11, Position = UDim2.new(0, 12, 1, -26), Size = UDim2.new(1, -24, 0, 14),
			TextTruncate = Enum.TextTruncate.AtEnd, Theme = { TextColor3 = "SubText" }, Parent = memTile,
		})
		local function unitFmt(unit)
			return function(v)
				return string.format('%d<font size="13" color="#%s">%s</font>', math.floor(v + 0.5), WindUI.Theme.SubText:ToHex(), unit)
			end
		end
		local fpsC = Counter(fpsVal, unitFmt(" FPS"))
		local pingC = Counter(pingVal, unitFmt(" ms"))
		local memC = Counter(memVal, unitFmt(" MB"))

		-- 运行中的功能 ----------------------------------------------------
		local run = Card(page, {
			Class = "TextButton", Name = "Running", Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
			LayoutOrder = nextOrder(), Shine = false,
		})
		Padding(14, 14, 14, 14, run)
		List(run, 10)
		local runHead = Create("Frame", { Size = UDim2.new(1, 0, 0, 34), BackgroundTransparency = 1, LayoutOrder = 1, Parent = run })
		local runChip = Chip(runHead, "activity", 34, "Success", { AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.fromScale(0, 0.5) })
		local runChipIcon = runChip:FindFirstChild("Icon")
		Label({ Text = L.Running, Font = "Bold", TextSize = 15, Position = UDim2.fromOffset(46, -2), Size = UDim2.new(1, -150, 0, 21), Parent = runHead })
		local runSub = Label({
			Text = "", TextSize = 12, Position = UDim2.fromOffset(46, 19), Size = UDim2.new(1, -150, 0, 15),
			TextTruncate = Enum.TextTruncate.AtEnd, Theme = { TextColor3 = "SubText" }, Parent = runHead,
		})
		local manage = Create("Frame", {
			AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.fromScale(1, 0.5), Size = UDim2.fromOffset(0, 30),
			AutomaticSize = Enum.AutomaticSize.X, BorderSizePixel = 0, BackgroundTransparency = 0.84,
			Theme = { BackgroundColor3 = "Accent" }, Parent = runHead,
		})
		Corner(9, manage)
		Padding(0, 0, 12, 10, manage)
		List(manage, 4, true, { VerticalAlignment = Enum.VerticalAlignment.Center })
		Label({
			Text = L.Manage, Font = "Bold", TextSize = 13, LayoutOrder = 1, Size = UDim2.new(0, 0, 1, 0),
			AutomaticSize = Enum.AutomaticSize.X, Theme = { TextColor3 = "Accent" }, Parent = manage,
		})
		IconImage("chevron-right", 14, { LayoutOrder = 2, Theme = { ImageColor3 = "Accent" }, Parent = manage })

		local chips = Create("Frame", {
			Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, LayoutOrder = 2, Parent = run,
		})
		List(chips, 6, true, { Wraps = true })
		local chipRefs = {}

		local function renderRunning(rlist)
			rlist = rlist or W:GetRunning()
			local any = #rlist > 0
			runSub.Text = any and string.format("%d %s  ·  %s", #rlist, L.Features, L.ClickToManage) or L.NoRunningHint
			Bind(runChip, { BackgroundColor3 = any and "Success" or "Placeholder" })
			if runChipIcon then Bind(runChipIcon, { ImageColor3 = any and "Success" or "Placeholder" }) end
			ClearChildren(chips)
			chipRefs = {}
			if not any then
				local empty = Create("Frame", {
					Size = UDim2.new(1, 0, 0, 34), BorderSizePixel = 0,
					Theme = { BackgroundColor3 = "Field", BackgroundTransparency = "FieldT" }, Parent = chips,
				})
				Corner(9, empty)
				IconImage("moon", 14, {
					AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 12, 0.5, 0), Theme = { ImageColor3 = "Placeholder" }, Parent = empty,
				})
				Label({
					Text = L.NoRunning, TextSize = 12, Position = UDim2.fromOffset(34, 0), Size = UDim2.new(1, -40, 1, 0),
					Theme = { TextColor3 = "SubText" }, Parent = empty,
				})
				return
			end
			for i, E in ipairs(rlist) do
				if i > 12 then
					local more = Create("Frame", {
						Size = UDim2.fromOffset(0, 28), AutomaticSize = Enum.AutomaticSize.X, LayoutOrder = i, BorderSizePixel = 0,
						BackgroundTransparency = 0.84, Theme = { BackgroundColor3 = "Accent" }, Parent = chips,
					})
					Corner(UDim.new(1, 0), more)
					Padding(0, 0, 10, 10, more)
					Label({
						Text = "+" .. (#rlist - 12), Font = "Bold", TextSize = 12, Size = UDim2.new(0, 0, 1, 0),
						AutomaticSize = Enum.AutomaticSize.X, Theme = { TextColor3 = "Accent" }, Parent = more,
					})
					break
				end
				local chip = Create("TextButton", {
					Text = "", AutoButtonColor = false, Size = UDim2.fromOffset(0, 28), AutomaticSize = Enum.AutomaticSize.X,
					LayoutOrder = i, BorderSizePixel = 0, BackgroundTransparency = 0.86,
					Theme = { BackgroundColor3 = "Success" }, Parent = chips,
				})
				Corner(UDim.new(1, 0), chip)
				Create("UIStroke", { Transparency = 0.7, Theme = { Color = "Success" }, Parent = chip })
				Padding(0, 0, 10, 12, chip)
				List(chip, 6, true, { VerticalAlignment = Enum.VerticalAlignment.Center })
				local dot = Create("Frame", {
					Size = UDim2.fromOffset(7, 7), LayoutOrder = 1, BorderSizePixel = 0,
					Theme = { BackgroundColor3 = "Success" }, Parent = chip,
				})
				Corner(UDim.new(1, 0), dot)
				Pulse(dot, 16, "Success", 1.4)
				Label({
					Text = tostring(E.Title or "?"), Font = "SemiBold", TextSize = 12, LayoutOrder = 2,
					Size = UDim2.new(0, 0, 1, 0), AutomaticSize = Enum.AutomaticSize.X, Parent = chip,
				})
				local up = Label({
					Text = "", TextSize = 11, LayoutOrder = 3, Size = UDim2.new(0, 0, 1, 0),
					AutomaticSize = Enum.AutomaticSize.X, Theme = { TextColor3 = "SubText" }, Parent = chip,
				})
				chip.MouseButton1Click:Connect(function() W:OpenRunningPanel() end)
				chipRefs[#chipRefs + 1] = { E = E, Up = up }
			end
		end
		run.MouseButton1Click:Connect(function() W:OpenRunningPanel() end)
		W:OnRunningChanged(renderRunning)
		renderRunning()

		-- 资源 ------------------------------------------------------------
		local resRefs = {}
		if type(H.Resources) == "table" and #H.Resources > 0 then
			SectionTitle(page, L.Resources, nextOrder())
			local cols = math.min(#H.Resources, 3)
			local rows = math.ceil(#H.Resources / cols)
			local grid = Create("Frame", {
				Size = UDim2.new(1, 0, 0, rows * 84 + (rows - 1) * 8), BackgroundTransparency = 1, LayoutOrder = nextOrder(), Parent = page,
			})
			Create("UIGridLayout", {
				CellSize = UDim2.new(1 / cols, -math.ceil(8 * (cols - 1) / cols), 0, 84), CellPadding = UDim2.fromOffset(8, 8),
				SortOrder = Enum.SortOrder.LayoutOrder, Parent = grid,
			})
			for i, r in ipairs(H.Resources) do
				local tile = Card(grid, { LayoutOrder = i })
				Chip(tile, r.Icon or "gem", 26, Tint(r.Color, r.ColorKey), { Position = UDim2.fromOffset(12, 12) })
				Label({
					Text = tostring(r.Name or ""), TextSize = 12, Font = "SemiBold", Position = UDim2.fromOffset(46, 12),
					Size = UDim2.new(1, -54, 0, 26), TextTruncate = Enum.TextTruncate.AtEnd, Theme = { TextColor3 = "SubText" }, Parent = tile,
				})
				local val = Label({
					Text = "--", Font = "Bold", TextSize = 20, Position = UDim2.fromOffset(12, 42), Size = UDim2.new(1, -24, 0, 22),
					TextTruncate = Enum.TextTruncate.AtEnd, Parent = tile,
				})
				local gain = Label({
					Text = "", Font = "SemiBold", TextSize = 11, Position = UDim2.fromOffset(12, 64), Size = UDim2.new(1, -24, 0, 14),
					TextTruncate = Enum.TextTruncate.AtEnd, Theme = { TextColor3 = "SubText" }, Parent = tile,
				})
				local start
				if type(r.Value) == "function" then
					local ok, v = pcall(r.Value)
					if ok then start = tonumber(v) end
				end
				resRefs[i] = { R = r, Val = val, Gain = gain, Start = start, C = Counter(val, function(x) return (r.Format and r.Format(x)) or Abbrev(x) end) }
			end
		end

		-- 世界状态 --------------------------------------------------------
		local statRefs = {}
		if type(H.Status) == "table" and #H.Status > 0 then
			SectionTitle(page, L.World, nextOrder())
			local CELL_H = 52
			local rows = math.ceil(#H.Status / 2)
			local grid = Create("Frame", {
				Size = UDim2.new(1, 0, 0, rows * CELL_H + (rows - 1) * 6), BackgroundTransparency = 1, LayoutOrder = nextOrder(), Parent = page,
			})
			Create("UIGridLayout", {
				CellSize = UDim2.new(0.5, -4, 0, CELL_H), CellPadding = UDim2.fromOffset(8, 6),
				SortOrder = Enum.SortOrder.LayoutOrder, Parent = grid,
			})
			for i, s in ipairs(H.Status) do
				local cell = Card(grid, { LayoutOrder = i })
				local dot = Create("Frame", {
					AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 14, 0, 16), Size = UDim2.fromOffset(6, 6),
					BorderSizePixel = 0, Theme = { BackgroundColor3 = Tint(s.Color) }, Parent = cell,
				})
				Corner(UDim.new(1, 0), dot)
				Label({
					Text = tostring(s.Name or ""), TextSize = 11, Font = "SemiBold", Position = UDim2.fromOffset(26, 8),
					Size = UDim2.new(1, -38, 0, 16), TextTruncate = Enum.TextTruncate.AtEnd, Theme = { TextColor3 = "SubText" }, Parent = cell,
				})
				local val = Label({
					Text = "--", TextSize = 13, Font = "Bold", Position = UDim2.fromOffset(14, 26),
					Size = UDim2.new(1, -28, 0, 18), TextTruncate = Enum.TextTruncate.AtEnd, Parent = cell,
				})
				statRefs[i] = { S = s, Val = val }
			end
		end

		-- 服务器 ----------------------------------------------------------
		SectionTitle(page, L.Server, nextOrder())
		local srv = Card(page, { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = nextOrder(), Shine = false })
		Padding(12, 12, 14, 14, srv)
		List(srv, 10)
		local jobRow = Create("Frame", { Size = UDim2.new(1, 0, 0, 34), BackgroundTransparency = 1, LayoutOrder = 1, Parent = srv })
		Chip(jobRow, "server", 34, "Accent", { AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.fromScale(0, 0.5) })
		Label({
			Text = L.JobId, TextSize = 11, Font = "SemiBold", Position = UDim2.fromOffset(46, -1), Size = UDim2.new(1, -92, 0, 17),
			Theme = { TextColor3 = "SubText" }, Parent = jobRow,
		})
		local jobId = (game.JobId ~= "" and game.JobId) or "Studio"
		local jobLabel = Label({
			Text = jobId, TextSize = 12, Position = UDim2.fromOffset(46, 17), Size = UDim2.new(1, -92, 0, 16),
			TextTruncate = Enum.TextTruncate.AtEnd, Parent = jobRow,
		})
		pcall(function() jobLabel.FontFace = Font.fromEnum(Enum.Font.RobotoMono) end)
		local copy = Create("TextButton", {
			Text = "", AutoButtonColor = false, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.fromScale(1, 0.5),
			Size = UDim2.fromOffset(32, 32), BorderSizePixel = 0,
			Theme = { BackgroundColor3 = "Field", BackgroundTransparency = "FieldT" }, Parent = jobRow,
		})
		Corner(9, copy)
		Rim(copy, "ElementStrokeT")
		local copyIcon = IconImage("copy", 14, {
			AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Theme = { ImageColor3 = "SubText" }, Parent = copy,
		})
		PressScale(copy)
		copy.MouseButton1Click:Connect(function()
			local fn = setclipboard or toclipboard
			if fn then pcall(fn, jobId) end
			copyIcon.Image = GetIcon("check") or ""
			WindUI:Notify({ Title = L.JobId, Content = L.Copied, Type = "Success", Duration = 2 })
			task.delay(1.5, function() copyIcon.Image = GetIcon("copy") or "" end)
		end)

		if type(H.Actions) == "table" and #H.Actions > 0 then
			local actions = Create("Frame", {
				Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, LayoutOrder = 2, Parent = srv,
			})
			List(actions, 8, true, { Wraps = true })
			for i, a in ipairs(H.Actions) do
				local btn = PillButton(actions, a, i)
				btn.MouseButton1Click:Connect(function() task.spawn(SafeCall, a.Callback) end)
			end
		end
		Create("Frame", { Size = UDim2.new(1, 0, 0, 2), BackgroundTransparency = 1, LayoutOrder = nextOrder(), Parent = page })

		-- 定时刷新 (只在首页可见时) ----------------------------------------
		local slow, rot = 0, 0
		local function update(force)
			if not force and (W.Closed or W.SelectedTab ~= W.HomeTab) then return end
			local th = WindUI.Theme
			local now = tick()
			slow = slow + 1

			greet.Text = Greeting(L) .. ","
			local hour = tonumber(os.date("%H")) or 12
			local gi, gc = "moon", "blue"
			if hour >= 5 and hour < 9 then gi, gc = "sunrise", "orange"
			elseif hour >= 9 and hour < 17 then gi, gc = "sun", "gold"
			elseif hour >= 17 and hour < 20 then gi, gc = "sunset", "orange" end
			if greetIcon.Name ~= gi then
				greetIcon.Name = gi
				greetIcon.Image = GetIcon(gi) or ""
				Bind(greetIcon, { ImageColor3 = Tint(gc) })
			end
			sessionVal.Text = FormatTime(now - (WindUI.SessionStart or now))
			if rot >= 360 then
				rot = rot - 360
				ringGrad.Rotation = rot
			end
			rot = rot + 24
			Tween(ringGrad, TweenInfo.new(0.5, Enum.EasingStyle.Linear), { Rotation = rot })

			local char = LocalPlayer.Character
			local hum = char and char:FindFirstChildOfClass("Humanoid")
			if hum then hpBar:Set(hum.Health, hum.MaxHealth) else hpBar:Set(0, 1) end
			local cur, max
			if type(H.Energy) == "function" then
				local ok, a, b = pcall(H.Energy)
				if ok then cur, max = a, b end
			end
			if cur == nil and char then
				local e = char:FindFirstChild("Energy")
				if e then
					cur = e.Value
					local okm, m = pcall(function() return e.MaxValue end)
					max = okm and m or 100
				end
			end
			enBar:Set(cur or 0, max or 100)

			local sub = th.SubText:ToHex()
			fpsC:Set(Perf.Fps)
			Bind(fpsVal, { TextColor3 = function(t) return FpsColor(t, Perf.Fps) end })
			fpsSpark:Set(Perf.FpsHist, 60, function(v) return FpsColor(WindUI.Theme, v) end)
			pingC:Set(Perf.Ping)
			Bind(pingVal, { TextColor3 = function(t) return PingColor(t, Perf.Ping) end })
			pingSpark:Set(Perf.PingHist, 120, function(v) return PingColor(WindUI.Theme, v) end)
			plVal.Text = string.format('%d<font size="13" color="#%s"> / %d</font>', #Players:GetPlayers(), sub, Players.MaxPlayers)
			plSub.Text = "UID " .. LocalPlayer.UserId
			memC:Set(Perf.Memory)
			memSub.Text = os.date("%H:%M:%S")

			for _, c in ipairs(chipRefs) do
				if c.E.StartedAt and c.Up.Parent then c.Up.Text = FormatTime(now - c.E.StartedAt) end
			end

			if slow % 2 == 1 or force then
				refreshBadges()
				for _, ref in ipairs(resRefs) do
					local v
					if type(ref.R.Value) == "function" then
						local ok, res = pcall(ref.R.Value)
						v = ok and tonumber(res) or nil
					end
					if v then
						ref.C:Set(v)
						if ref.Start == nil then ref.Start = v end
						local d = v - ref.Start
						if d ~= 0 then
							local col = (d > 0 and th.Success or th.Error):ToHex()
							ref.Gain.Text = string.format('<font color="#%s">%s%s</font>  %s', col, d > 0 and "+" or "", Abbrev(d), L.Gain)
						else
							ref.Gain.Text = Commas(v)
						end
					else
						ref.C.Value = nil
						ref.Val.Text = "--"
					end
				end
				for _, ref in ipairs(statRefs) do
					-- 有的值要请求服务器, 各自开线程取, 上一次没回来就跳过
					if not ref.Busy and type(ref.S.Value) == "function" then
						ref.Busy = true
						task.spawn(function()
							local ok, v = pcall(ref.S.Value)
							ref.Busy = false
							local txt = (ok and v ~= nil) and tostring(v) or "?"
							if ref.Val.Parent and ref.Val.Text ~= txt then
								ref.Val.Text = txt
								ref.Val.TextSize = 13
								for _ = 1, 2 do
									if ref.Val.TextFits then break end
									ref.Val.TextSize = ref.Val.TextSize - 1
								end
							end
						end)
					end
				end
			end
		end
		W:OnTick(update)
		task.defer(function()
			relayout()
			update(true)
		end)
	end

	------------------------------------------------------------------
	-- CreateWindow 末尾调用: 文字 / 首页 / 语言 / 刷新循环
	------------------------------------------------------------------
	function WindowMethods:_InitDashboard(cfg)
		local W = self
		W.Labels = MergeLabels(cfg.Labels)
		W.NotifyGui = GetOverlay()
		W.SessionStart = WindUI.SessionStart
		W._toggles = W._toggles or {}
		W._tickers = W._tickers or {}
		W._runListeners = W._runListeners or {}
		W.Opened = true
		W:OnOpen(function() W.Opened = true end)
		W:OnClose(function()
			W.Opened = false
			W:CloseRunningPanel()
		end)
		StartPerf()

		if cfg.Language then
			local ok, err = pcall(W._BuildLanguage, W, cfg.Language)
			if not ok then warn("[LiquidGlass] language panel error: " .. tostring(err)) end
		end

		if type(cfg.Home) == "table" then
			W.HomeTab = W:Tab({ Title = W.Labels.Home, Icon = cfg.HomeIcon or "layout-dashboard" })
			-- 侧栏首页标签右侧: 运行中功能数量
			local badge = Create("Frame", {
				Name = "Badge", AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -10, 0.5, 0),
				Size = UDim2.fromOffset(0, 18), AutomaticSize = Enum.AutomaticSize.X, Visible = false, ZIndex = 5,
				BorderSizePixel = 0, BackgroundTransparency = 0.8, Theme = { BackgroundColor3 = "Success" }, Parent = W.HomeTab.Frame,
			})
			Corner(UDim.new(1, 0), badge)
			Padding(0, 0, 7, 7, badge)
			W._homeBadge = badge
			W._homeBadgeText = Label({
				Text = "0", Font = "Bold", TextSize = 11, Size = UDim2.new(0, 0, 1, 0), AutomaticSize = Enum.AutomaticSize.X,
				ZIndex = 5, Theme = { TextColor3 = "Success" }, Parent = badge,
			})
			local ok, err = pcall(BuildHome, W, cfg.Home)
			if not ok then warn("[LiquidGlass] home error: " .. tostring(err)) end
			W:SelectTab(W.HomeTab)
		end

		task.spawn(function()
			while not W.Destroyed do
				for _, fn in ipairs(W._tickers) do SafeCall(fn) end
				if W._drawer and W._drawer.Open then W._drawer:Tick() end
				task.wait(0.5)
			end
		end)
	end
end


--------------------------------------------------------------------------
-- 配置系统 (Window.ConfigManager)
--------------------------------------------------------------------------
local function Sanitize(name)
	return (tostring(name):gsub("[^%w%-_ ]", "_"))
end

local function Serialize(E)
	local t = E.__type
	if t == "Toggle" or t == "Input" or t == "Keybind" then
		return { __type = t, value = E.Value }
	elseif t == "Slider" then
		return { __type = t, value = E.Value.Default }
	elseif t == "Dropdown" then
		local v = E.Value
		if E.Multi then
			local out = {}
			for _, x in ipairs(v) do table.insert(out, ItemKey(x)) end
			v = out
		elseif v ~= nil then
			v = ItemKey(v)
		end
		return { __type = t, value = v }
	elseif t == "Colorpicker" then
		return { __type = t, value = ColorToHex(E.Value), transparency = E.Transparency }
	end
	return nil
end

local function Apply(E, entry)
	local t = E.__type
	if t == "Colorpicker" then
		local ok, c = pcall(Color3.fromHex, entry.value)
		if ok and c then E:Update(c, entry.transparency) end
	elseif t == "Dropdown" then
		E:Select(entry.value)
	elseif E.Set then
		E:Set(entry.value)
	end
end

function WindUI._NewConfigManager(W)
	local CM = { Window = W, Configs = {} }
	CM.Path = "WindUI/" .. Sanitize(W.Folder) .. "/config"
	pcall(function()
		if not isfolder("WindUI") then makefolder("WindUI") end
		if not isfolder("WindUI/" .. Sanitize(W.Folder)) then makefolder("WindUI/" .. Sanitize(W.Folder)) end
		if not isfolder(CM.Path) then makefolder(CM.Path) end
	end)

	function CM:CreateConfig(name)
		name = Sanitize(name or "default")
		if CM.Configs[name] then return CM.Configs[name] end
		local C = { Name = name, Elements = {} }
		local file = CM.Path .. "/" .. name .. ".json"
		function C:Register(flag, element) C.Elements[flag] = element end
		function C:GetData()
			local data = {}
			for flag, E in pairs(W.Flags) do data[flag] = Serialize(E) end
			for flag, E in pairs(C.Elements) do data[flag] = Serialize(E) end
			return { __version = 1, __elements = data }
		end
		function C:Save()
			local ok = pcall(function() writefile(file, HttpService:JSONEncode(C:GetData())) end)
			return ok
		end
		function C:Load()
			local ok, data = pcall(function() return HttpService:JSONDecode(readfile(file)) end)
			if not ok or type(data) ~= "table" then return false end
			for flag, entry in pairs(data.__elements or {}) do
				local E = C.Elements[flag] or W.Flags[flag]
				if E and type(entry) == "table" then pcall(Apply, E, entry) end
			end
			return true
		end
		function C:Delete()
			CM.Configs[name] = nil
			return pcall(function() delfile(file) end)
		end
		function C:SetAsCurrent() W.CurrentConfig = C end
		function C:SetAutoLoad(v)
			pcall(function() writefile(CM.Path .. "/autoload.txt", v and name or "") end)
		end
		CM.Configs[name] = C
		return C
	end
	CM.Config = CM.CreateConfig

	function CM:GetConfig(name) return CM.Configs[Sanitize(name)] end

	function CM:AllConfigs()
		local out = {}
		pcall(function()
			for _, f in ipairs(listfiles(CM.Path)) do
				local n = tostring(f):match("([^/\\]+)%.json$")
				if n then table.insert(out, n) end
			end
		end)
		table.sort(out)
		return out
	end

	function CM:DeleteConfig(name)
		return CM:CreateConfig(name):Delete()
	end

	function CM:GetAutoLoad()
		local ok, n = pcall(function() return readfile(CM.Path .. "/autoload.txt") end)
		if ok and type(n) == "string" and n ~= "" then return n end
		return nil
	end

	function CM:LoadAutoLoad()
		local n = CM:GetAutoLoad()
		if n then return CM:CreateConfig(n):Load() end
		return false
	end

	return CM
end

function WindowMethods:SetCurrentConfig(C)
	self.CurrentConfig = C
end

--------------------------------------------------------------------------
-- 内置设置页: 主题 / 透明度 / 模糊 / 缩放 / 快捷键 / 配置管理
--------------------------------------------------------------------------
function WindowMethods:CreateSettingsTab(opts)
	opts = opts or {}
	local W = self
	local CM = W.ConfigManager
	local tab = W:Tab({ Title = opts.Title or "设置", Icon = opts.Icon or "settings" })

	local look = tab:Section({ Title = "外观", Icon = "palette" })
	look:Dropdown({
		Title = "主题配色",
		Desc = "共 " .. #WindUI.ThemeOrder .. " 套, 切换时平滑过渡",
		Values = WindUI.ThemeOrder,
		Value = WindUI.CurrentThemeName,
		SearchBarEnabled = true,
		Callback = function(v) WindUI:SetTheme(v) end,
	})
	look:Slider({
		Title = "玻璃透明度",
		Value = { Min = 0, Max = 100, Default = math.floor(WindUI.Transparency * 100 + 0.5) },
		Step = 1,
		Callback = function(v) WindUI:SetTransparency(v / 100) end,
	})
	look:Toggle({
		Title = "背景模糊 (Acrylic)",
		Desc = "真实模糊游戏画面, 需要画质 ≥ 8",
		Value = WindUI.Acrylic,
		Callback = function(v) WindUI:ToggleAcrylic(v) end,
	})
	look:Slider({
		Title = "界面缩放 (%)",
		Value = { Min = 50, Max = 150, Default = math.floor(W:GetUIScale() * 100 + 0.5) },
		Step = 5,
		Callback = function(v) W:SetUIScale(v / 100) end,
	})
	look:Keybind({
		Title = "显示 / 隐藏快捷键",
		Value = W.ToggleKey and W.ToggleKey.Name or "RightShift",
		ChangedCallback = function(k)
			pcall(function() W:SetToggleKey(Enum.KeyCode[k]) end)
		end,
	})

	if CM then
		local cfgSec = tab:Section({ Title = "配置", Icon = "folder" })
		local nameInput = cfgSec:Input({ Title = "配置名", Placeholder = "default", InputIcon = "file" })
		local list = cfgSec:Dropdown({ Title = "已保存的配置", Values = CM:AllConfigs(), AllowNone = true })
		local function selected()
			local n = nameInput.Value
			if n == nil or n == "" then n = list.Value end
			return n
		end
		local function refresh() list:Refresh(CM:AllConfigs()) end
		local row1 = cfgSec:Group()
		row1:Button({ Title = "保存", Icon = "save", Callback = function()
			local n = selected()
			if not n or n == "" then
				WindUI:Notify({ Title = "配置", Content = "请先输入或选择配置名", Type = "Warning" })
				return
			end
			local ok = CM:CreateConfig(n):Save()
			refresh()
			WindUI:Notify({ Title = "配置", Content = ok and ("已保存: " .. n) or "保存失败 (执行器不支持文件读写?)", Type = ok and "Success" or "Error" })
		end })
		row1:Button({ Title = "加载", Icon = "download", Callback = function()
			local n = selected()
			if not n or n == "" then return end
			local ok = CM:CreateConfig(n):Load()
			WindUI:Notify({ Title = "配置", Content = ok and ("已加载: " .. n) or "加载失败", Type = ok and "Success" or "Error" })
		end })
		local row2 = cfgSec:Group()
		row2:Button({ Title = "删除", Icon = "trash-2", Callback = function()
			local n = selected()
			if not n or n == "" then return end
			CM:DeleteConfig(n)
			refresh()
			WindUI:Notify({ Title = "配置", Content = "已删除: " .. n })
		end })
		row2:Button({ Title = "刷新列表", Icon = "refresh-cw", Callback = refresh })
		cfgSec:Toggle({
			Title = "自动加载",
			Desc = "下次执行脚本时自动加载所选配置",
			Value = CM:GetAutoLoad() ~= nil,
			Callback = function(v)
				local n = selected()
				if n and n ~= "" then CM:CreateConfig(n):SetAutoLoad(v) end
			end,
		})
	end
	return tab
end

--------------------------------------------------------------------------
-- 主循环
--------------------------------------------------------------------------
Connect(RunService.RenderStepped, function(dt)
	StepSprings(dt)
	local wins = WindUI.Windows
	for i = #wins, 1, -1 do
		local W = wins[i]
		if W and W._Step then W:_Step(dt) end
	end
end)

return WindUI

end)()


do
	local FOLDER = "CatHub"
	local useFolder = false
	pcall(function()
		if type(makefolder) == "function" and type(isfolder) == "function" then
			if not isfolder(FOLDER) then makefolder(FOLDER) end
			useFolder = isfolder(FOLDER) == true
		end
	end)
	shared.WindowUI_path = function(name)
		if useFolder then return FOLDER .. "/" .. name end
		return name
	end
	if useFolder and type(isfile) == "function" and type(readfile) == "function" and type(writefile) == "function" then
		for _, name in ipairs({ "WindowUI_Save.json", "WindowUI_Hub.file" }) do
			pcall(function()
				local new = shared.WindowUI_path(name)
				if isfile(name) and not isfile(new) then
					writefile(new, readfile(name))
				end
			end)
		end
	end
end

shared.WindowUI_itemList = function()
	local RS = game:GetService("ReplicatedStorage")
	local out = {}
	local ok = pcall(function()
		local IRS = require(RS:WaitForChild("ItemReplicationService", 5))
		local IC = require(RS:WaitForChild("ItemConfig", 5))
		local items = IRS:GetItems(IRS.KEYS.QUANTITY)
		local n = 0
		local function add(it)
			n = n + 1
			if n % 200 == 0 then task.wait() end
			if type(it) ~= "table" or not it.Value or it.Value <= 0 then return end
			local okc, c = pcall(function() return IC.match(it.ItemId):unwrap() end)
			if not okc or not c or not c.Display then return end
			local cat = c.Display.Category
			local key = c.Index and c.Index.StorageKey
			local name
			if cat == "Blox Fruit" then name = key or c.Display.Name else name = c.Display.Name or key end
			local rar = c.Display.Rarity or c.Rarity or (c.Index and c.Index.Rarity)
			out[#out + 1] = { Name = name or ("ItemId_" .. tostring(it.ItemId)), Type = cat, Count = it.Value, Rarity = rar }
		end
		if type(items) == "function" then
			for a, b in items do add(type(b) == "table" and b or a) end
		else
			for _, it in pairs(items) do add(it) end
		end
	end)
	if ok and #out > 0 then return out end
	return nil
end

local FULL_SIZE = UDim2.new(0.7, 0, 0.7, 0)
local TITLE_HEIGHT = 34
local MIN_SIZE = UDim2.new(0.7, 0, 0, TITLE_HEIGHT + 12)
local TOP_BAR = math.max(GuiService:GetGuiInset().Y, 58)
local MAX_SIZE = UDim2.new(0.96, 0, 1, -(TOP_BAR + 14))
local MAX_POSITION = UDim2.new(0.5, 0, 0, TOP_BAR + 4)

local function round(obj, radius)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius or 8)
	c.Parent = obj
end

local mode = "normal"
local effectParts = {}
local edgeGradients = {}
local shimmers = {}
local blobs = {}

local windowShown = true

RunService.RenderStepped:Connect(function(dt)
	if mode ~= "effects" or not windowShown then return end
	local now = os.clock()

	for i = #edgeGradients, 1, -1 do
		local g = edgeGradients[i]
		if g.Parent then
			g.Rotation = (g.Rotation + 50 * dt) % 360
		else
			table.remove(edgeGradients, i)
		end
	end

	for i = #shimmers, 1, -1 do
		local sh = shimmers[i]
		if sh.grad.Parent then
			local u = ((now + sh.phase) % 4) / 4
			if u < 0.45 then
				sh.grad.Offset = Vector2.new(-1 + (u / 0.45) * 2, 0)
			else
				sh.grad.Offset = Vector2.new(-1, 0)
			end
		else
			table.remove(shimmers, i)
		end
	end

	for _, blob in ipairs(blobs) do
		blob.frame.Position = UDim2.new(
			0.5 + 0.4 * math.sin(now * 0.45 + blob.phase), 0,
			0.5 + 0.4 * math.cos(now * 0.35 + blob.phase * 1.3), 0
		)
	end
end)

local function glass(obj, bgTransparency, edgeTransparency, glossTransparency)
	obj.BackgroundTransparency = bgTransparency

	local sheen = Instance.new("UIGradient")
	sheen.Name = "GlassSheen"
	sheen.Rotation = 45
	sheen.Color = ColorSequence.new(Color3.fromRGB(255, 255, 255), Color3.fromRGB(200, 200, 214))
	sheen.Parent = obj

	if glossTransparency ~= false then
	local corner = obj:FindFirstChildOfClass("UICorner")
	local gloss = Instance.new("Frame")
	gloss.Name = "Gloss"
	gloss.Size = UDim2.new(1, -8, 0.5, -2)
	gloss.Position = UDim2.new(0, 4, 0, 2)
	gloss.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	gloss.BorderSizePixel = 0
	gloss.Active = false
	gloss.Parent = obj

	local glossCorner = Instance.new("UICorner")
	glossCorner.CornerRadius = corner and corner.CornerRadius or UDim.new(0, 8)
	glossCorner.Parent = gloss

	local glossFade = Instance.new("UIGradient")
	glossFade.Rotation = 90
	glossFade.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, glossTransparency or 0.82),
		NumberSequenceKeypoint.new(1, 1),
	})
	glossFade.Parent = gloss

	local function glint(posX, posY, color, alpha)
		local g = Instance.new("Frame")
		g.Name = "Glint"
		g.AnchorPoint = Vector2.new(0, posY)
		g.Position = UDim2.new(posX, 0, posY, posY == 1 and -3 or 3)
		g.Size = UDim2.new(0.3, 0, 0, 2)
		g.BackgroundColor3 = color
		g.BorderSizePixel = 0
		g.Active = false
		g.Visible = false
		g.Parent = obj
		table.insert(effectParts, g)

		local gc = Instance.new("UICorner")
		gc.CornerRadius = UDim.new(1, 0)
		gc.Parent = g

		local gf = Instance.new("UIGradient")
		gf.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.5, alpha),
			NumberSequenceKeypoint.new(1, 1),
		})
		gf.Parent = g
	end
	glint(0.14, 0, Color3.fromRGB(255, 255, 255), 0.15)
	glint(0.58, 1, Color3.fromRGB(170, 225, 255), 0.45)

	local shimmer = Instance.new("Frame")
	shimmer.Name = "Shimmer"
	shimmer.Size = UDim2.new(1, 0, 1, 0)
	shimmer.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	shimmer.BorderSizePixel = 0
	shimmer.Active = false
	shimmer.Visible = false
	shimmer.Parent = obj
	table.insert(effectParts, shimmer)

	local shimmerCorner = Instance.new("UICorner")
	shimmerCorner.CornerRadius = corner and corner.CornerRadius or UDim.new(0, 8)
	shimmerCorner.Parent = shimmer

	local band = Instance.new("UIGradient")
	band.Rotation = 25
	band.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.4, 1),
		NumberSequenceKeypoint.new(0.5, 0.78),
		NumberSequenceKeypoint.new(0.6, 1),
		NumberSequenceKeypoint.new(1, 1),
	})
	band.Offset = Vector2.new(-1, 0)
	band.Parent = shimmer
	table.insert(shimmers, { grad = band, phase = math.random() * 4 })
	end

	local stroke = Instance.new("UIStroke")
	stroke.Name = "GlassEdge"
	stroke.Color = Color3.fromRGB(255, 255, 255)
	stroke.Thickness = 1.5
	stroke.Transparency = edgeTransparency or 0.5
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = obj

	local edge = Instance.new("UIGradient")
	edge.Rotation = math.random(0, 359)
	edge.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 255, 255)),
		ColorSequenceKeypoint.new(0.35, Color3.fromRGB(165, 225, 255)),
		ColorSequenceKeypoint.new(0.65, Color3.fromRGB(255, 190, 235)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 255, 255)),
	})
	edge.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.5, 0.8),
		NumberSequenceKeypoint.new(1, 0),
	})
	edge.Enabled = false
	edge.Parent = stroke
	table.insert(effectParts, edge)
	table.insert(edgeGradients, edge)

	if obj:IsA("TextButton") then
		obj.TextStrokeTransparency = 0.75
	end
end

local scrollDragged = false
local TAP_MAX_MOVE = 12

local function isPressInput(input)
	return input.UserInputType == Enum.UserInputType.MouseButton1
		or input.UserInputType == Enum.UserInputType.Touch
end

local function onTap(gui, fn)
	local startPos
	local movedFlag = false
	gui.InputBegan:Connect(function(input)
		if isPressInput(input) then
			local sp = Vector2.new(input.Position.X, input.Position.Y)
			startPos = sp
			movedFlag = false
			if input.UserInputType == Enum.UserInputType.Touch then
				input.Changed:Connect(function()
					if startPos == sp
						and (Vector2.new(input.Position.X, input.Position.Y) - sp).Magnitude > TAP_MAX_MOVE then
						movedFlag = true
					end
				end)
			end
		end
	end)
	gui.InputEnded:Connect(function(input)
		if startPos and isPressInput(input) then
			local sp = startPos
			startPos = nil
			local moved = (Vector2.new(input.Position.X, input.Position.Y) - sp).Magnitude
			if moved <= TAP_MAX_MOVE and not movedFlag and not scrollDragged then
				fn(sp)
			end
		end
	end)
end

local function liquidClick(button, radius, fast)
	local scale = Instance.new("UIScale")
	scale.Parent = button

	local clip = nil
	local activeRipples = 0

	local stroke = button:FindFirstChild("GlassEdge")
	local baseBg = button.BackgroundTransparency
	local baseEdge = stroke and stroke.Transparency or 0.5
	local baseThick = stroke and stroke.Thickness or 1.5

	local pressScale = fast and 0.94 or 0.9
	local pressTween = TweenInfo.new(fast and 0.05 or 0.1, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local springTween = fast
		and TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		or TweenInfo.new(0.7, Enum.EasingStyle.Elastic, Enum.EasingDirection.Out)
	local fadeTween = TweenInfo.new(fast and 0.12 or 0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local rippleTween = TweenInfo.new(fast and 0.3 or 1.2, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)

	local function release()
		TweenService:Create(scale, springTween, { Scale = 1 }):Play()
		TweenService:Create(button, fadeTween, { BackgroundTransparency = baseBg }):Play()
		if stroke then
			TweenService:Create(stroke, fadeTween, { Thickness = baseThick, Transparency = baseEdge }):Play()
		end
	end

	onTap(button, function(startPos)
		TweenService:Create(scale, pressTween, { Scale = pressScale }):Play()
		TweenService:Create(button, pressTween, { BackgroundTransparency = math.max(baseBg - 0.25, 0) }):Play()
		if stroke then
			TweenService:Create(stroke, pressTween, { Thickness = baseThick * 2.2, Transparency = 0.05 }):Play()
		end
		task.delay(pressTween.Time, release)

		local size = button.AbsoluteSize
		if size.X <= 0 or size.Y <= 0 then return end
		local inset = GuiService:GetGuiInset()
		local rel = startPos + inset - button.AbsolutePosition
		local px = math.clamp(rel.X / size.X, 0, 1)
		local py = math.clamp(rel.Y / size.Y, 0, 1)

		if not clip then
			clip = Instance.new("CanvasGroup")
			clip.Name = "Ripples"
			clip.Size = UDim2.new(1, 0, 1, 0)
			clip.BackgroundTransparency = 1
			clip.Active = false
			clip.Parent = button
			round(clip, radius or 8)
		end
		local myClip = clip
		activeRipples += 1

		local ripple = Instance.new("Frame")
		ripple.AnchorPoint = Vector2.new(0.5, 0.5)
		ripple.Position = UDim2.new(px, 0, py, 0)
		ripple.Size = UDim2.fromOffset(0, 0)
		ripple.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
		ripple.BackgroundTransparency = 0.45
		ripple.BorderSizePixel = 0
		ripple.Active = false
		ripple.Parent = myClip

		local rc = Instance.new("UICorner")
		rc.CornerRadius = UDim.new(1, 0)
		rc.Parent = ripple

		local d = math.max(size.X, size.Y) * 2.6
		local t = TweenService:Create(ripple, rippleTween, {
			Size = UDim2.fromOffset(d, d),
			BackgroundTransparency = 1,
		})
		t:Play()
		t.Completed:Connect(function()
			ripple:Destroy()
			activeRipples -= 1
			if activeRipples <= 0 and clip == myClip then
				clip = nil
				myClip:Destroy()
			end
		end)
	end)
end

local gui = Instance.new("ScreenGui")
gui.Name = "WindowUI"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = playerGui

local main = Instance.new("Frame")
main.Name = "Main"
main.Size = FULL_SIZE
main.AnchorPoint = Vector2.new(0.5, 0)
main.Position = UDim2.new(0.5, 0, 0.15, 0)
main.BackgroundColor3 = Color3.fromRGB(30, 30, 36)
main.BorderSizePixel = 0
main.ClipsDescendants = true
main.Parent = gui
round(main, 24)
glass(main, 0.4, 0.35, 0.88)

local mainScale = Instance.new("UIScale")
mainScale.Parent = main

local windowCircleTween = TweenInfo.new(0.6, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local clickLayer, clickCount = nil, 0

onTap(main, function(pos)
	local size = main.AbsoluteSize
	if size.X <= 0 or size.Y <= 0 then return end
	local inset = GuiService:GetGuiInset()
	local rel = pos + inset - main.AbsolutePosition
	local px = math.clamp(rel.X / size.X, 0, 1)
	local py = math.clamp(rel.Y / size.Y, 0, 1)

	if not clickLayer then
		clickLayer = Instance.new("CanvasGroup")
		clickLayer.Name = "ClickCircle"
		clickLayer.Size = UDim2.new(1, 0, 1, 0)
		clickLayer.BackgroundTransparency = 1
		clickLayer.Active = false
		clickLayer.ZIndex = 100
		clickLayer.Parent = main
		round(clickLayer, 24)
	end
	local myLayer = clickLayer
	clickCount += 1

	local circle = Instance.new("Frame")
	circle.AnchorPoint = Vector2.new(0.5, 0.5)
	circle.Position = UDim2.new(px, 0, py, 0)
	circle.Size = UDim2.fromOffset(0, 0)
	circle.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	circle.BackgroundTransparency = 0.45
	circle.BorderSizePixel = 0
	circle.Active = false
	circle.Parent = myLayer

	local cc = Instance.new("UICorner")
	cc.CornerRadius = UDim.new(1, 0)
	cc.Parent = circle

	local d = math.max(size.X, size.Y) * 1.6
	local t = TweenService:Create(circle, windowCircleTween, {
		Size = UDim2.fromOffset(d, d),
		BackgroundTransparency = 1,
	})
	t:Play()
	t.Completed:Connect(function()
		circle:Destroy()
		clickCount -= 1
		if clickCount <= 0 and clickLayer == myLayer then
			clickLayer = nil
			myLayer:Destroy()
		end
	end)
end)

local lightHolder = Instance.new("CanvasGroup")
lightHolder.Name = "LiquidLight"
lightHolder.Size = UDim2.new(1, 0, 1, 0)
lightHolder.BackgroundTransparency = 1
lightHolder.Active = false
lightHolder.Visible = false
lightHolder.Parent = main
table.insert(effectParts, lightHolder)
round(lightHolder, 24)

local blobColors = {
	Color3.fromRGB(90, 170, 255),
	Color3.fromRGB(255, 120, 200),
	Color3.fromRGB(160, 120, 255),
	Color3.fromRGB(90, 230, 200),
}
for i, color in ipairs(blobColors) do
	local blob = Instance.new("Frame")
	blob.Name = "Blob" .. i
	blob.Size = UDim2.fromOffset(0, 0)
	blob.AnchorPoint = Vector2.new(0.5, 0.5)
	blob.BackgroundTransparency = 1
	blob.Active = false
	blob.Parent = lightHolder

	for _, d in ipairs({ 300, 240, 180, 120, 70 }) do
		local layer = Instance.new("Frame")
		layer.AnchorPoint = Vector2.new(0.5, 0.5)
		layer.Position = UDim2.new(0.5, 0, 0.5, 0)
		layer.Size = UDim2.fromOffset(d, d)
		layer.BackgroundColor3 = color
		layer.BackgroundTransparency = 0.93
		layer.BorderSizePixel = 0
		layer.Active = false
		layer.Parent = blob

		local lc = Instance.new("UICorner")
		lc.CornerRadius = UDim.new(1, 0)
		lc.Parent = layer
	end
	table.insert(blobs, { frame = blob, phase = i * 1.7 })
end

local sizeLimit = Instance.new("UISizeConstraint")
sizeLimit.MaxSize = Vector2.new(800, 600)
sizeLimit.Parent = main

local titleBar = Instance.new("Frame")
titleBar.Name = "TitleBar"
titleBar.Size = UDim2.new(1, -12, 0, TITLE_HEIGHT)
titleBar.Position = UDim2.new(0, 6, 0, 6)
titleBar.BackgroundColor3 = Color3.fromRGB(45, 45, 55)
titleBar.BorderSizePixel = 0
titleBar.Parent = main
round(titleBar, 17)
glass(titleBar, 0.55, 0.5, 0.85)

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -330, 1, 0)
title.Position = UDim2.new(0, 16, 0, 0)
title.BackgroundTransparency = 1
title.Text = "Kitty Hub"
title.Font = Enum.Font.SourceSansBold
title.TextSize = 20
title.TextColor3 = Color3.fromRGB(255, 255, 255)
title.TextXAlignment = Enum.TextXAlignment.Left
title.TextStrokeTransparency = 0.7
title.TextTruncate = Enum.TextTruncate.AtEnd
title.Parent = titleBar

local function makeButton(text, xOffset, color, width, textSize)
	local b = Instance.new("TextButton")
	b.Size = UDim2.new(0, width or 26, 0, 26)
	b.Position = UDim2.new(1, xOffset, 0, 4)
	b.BackgroundColor3 = color
	b.Text = text
	b.Font = Enum.Font.GothamBold
	b.TextSize = textSize or 16
	b.TextColor3 = Color3.fromRGB(255, 255, 255)
	b.AutoButtonColor = true
	b.Parent = titleBar
	round(b, 13)
	glass(b, 0.3, 0.4, 0.8)
	liquidClick(b, 13, true)
	return b
end

local minimizeBtn = makeButton("-", -112, Color3.fromRGB(230, 170, 50))
local maximizeBtn = makeButton("Expand", -82, Color3.fromRGB(70, 150, 230), 44, 13)
local closeBtn = makeButton("X", -34, Color3.fromRGB(220, 70, 70))

local timerLabel = Instance.new("TextLabel")
timerLabel.Name = "OpenTimer"
timerLabel.AnchorPoint = Vector2.new(1, 0)
timerLabel.Position = UDim2.new(1, -120, 0, 0)
timerLabel.Size = UDim2.new(0, 104, 1, 0)
timerLabel.BackgroundTransparency = 1
timerLabel.Font = Enum.Font.GothamMedium
timerLabel.TextSize = 13
timerLabel.TextColor3 = Color3.fromRGB(215, 215, 225)
timerLabel.TextXAlignment = Enum.TextXAlignment.Right
timerLabel.Text = "Uptime: 00:00:00"
timerLabel.Parent = titleBar

local openedAt = os.clock()
task.spawn(function()
	while timerLabel.Parent do
		local t = math.floor(os.clock() - openedAt)
		timerLabel.Text = string.format("Uptime: %02d:%02d:%02d", t // 3600, (t // 60) % 60, t % 60)
		task.wait(1)
	end
end)

local fpsLabel = Instance.new("TextLabel")
fpsLabel.Name = "FpsLabel"
fpsLabel.AnchorPoint = Vector2.new(1, 0)
fpsLabel.Position = UDim2.new(1, -228, 0, 0)
fpsLabel.Size = UDim2.new(0, 76, 1, 0)
fpsLabel.BackgroundTransparency = 1
fpsLabel.Font = Enum.Font.GothamMedium
fpsLabel.TextSize = 13
fpsLabel.TextColor3 = Color3.fromRGB(215, 215, 225)
fpsLabel.TextXAlignment = Enum.TextXAlignment.Right
fpsLabel.Text = "FPS: --"
fpsLabel.Parent = titleBar

do
	local frames, last = 0, os.clock()
	local fpsConn
	fpsConn = RunService.RenderStepped:Connect(function()
		if not fpsLabel.Parent then
			fpsConn:Disconnect()
			return
		end
		frames += 1
		local now = os.clock()
		if now - last >= 0.5 then
			fpsLabel.Text = "FPS: " .. math.floor(frames / (now - last) + 0.5)
			frames = 0
			last = now
		end
	end)
end

local content = Instance.new("Frame")
content.Name = "Content"
content.Size = UDim2.new(1, -20, 1, -TITLE_HEIGHT - 28)
content.Position = UDim2.new(0, 10, 0, TITLE_HEIGHT + 18)
content.BackgroundTransparency = 1
content.Parent = main

local sidebar = Instance.new("Frame")
sidebar.Name = "Sidebar"
sidebar.Size = UDim2.new(0, 120, 1, 0)
sidebar.BackgroundColor3 = Color3.fromRGB(38, 38, 46)
sidebar.BorderSizePixel = 0
sidebar.Parent = content
round(sidebar, 18)
glass(sidebar, 0.65, 0.6, false)

local sideScroll = Instance.new("ScrollingFrame")
sideScroll.Name = "SideScroll"
sideScroll.Size = UDim2.new(1, 0, 1, 0)
sideScroll.BackgroundTransparency = 1
sideScroll.BorderSizePixel = 0
sideScroll.ScrollBarThickness = 3
sideScroll.ScrollingDirection = Enum.ScrollingDirection.Y
sideScroll.ScrollingEnabled = false
sideScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
sideScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
sideScroll.Active = true
sideScroll.Parent = sidebar

local sidePad = Instance.new("UIPadding")
sidePad.PaddingTop = UDim.new(0, 10)
sidePad.PaddingLeft = UDim.new(0, 10)
sidePad.PaddingRight = UDim.new(0, 10)
sidePad.PaddingBottom = UDim.new(0, 10)
sidePad.Parent = sideScroll

local sideLayout = Instance.new("UIListLayout")
sideLayout.Padding = UDim.new(0, 8)
sideLayout.SortOrder = Enum.SortOrder.LayoutOrder
sideLayout.Parent = sideScroll

local pages = Instance.new("Frame")
pages.Name = "Pages"
pages.Size = UDim2.new(1, -130, 1, 0)
pages.Position = UDim2.new(0, 130, 0, 0)
pages.BackgroundColor3 = Color3.fromRGB(38, 38, 46)
pages.BorderSizePixel = 0
pages.Parent = content
round(pages, 18)
glass(pages, 0.65, 0.6, 0.88)

local pageClickLayer, pageClickCount = nil, 0

local function pageCircle(pos)
	local size = pages.AbsoluteSize
	if size.X <= 0 or size.Y <= 0 then return end
	local inset = GuiService:GetGuiInset()
	local rel = pos + inset - pages.AbsolutePosition
	local px = math.clamp(rel.X / size.X, 0, 1)
	local py = math.clamp(rel.Y / size.Y, 0, 1)

	if not pageClickLayer then
		pageClickLayer = Instance.new("CanvasGroup")
		pageClickLayer.Name = "PageClickCircle"
		pageClickLayer.Size = UDim2.new(1, 0, 1, 0)
		pageClickLayer.BackgroundTransparency = 1
		pageClickLayer.Active = false
		pageClickLayer.ZIndex = 100
		pageClickLayer.Parent = pages
		round(pageClickLayer, 18)
	end
	local myLayer = pageClickLayer
	pageClickCount += 1

	local circle = Instance.new("Frame")
	circle.AnchorPoint = Vector2.new(0.5, 0.5)
	circle.Position = UDim2.new(px, 0, py, 0)
	circle.Size = UDim2.fromOffset(0, 0)
	circle.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	circle.BackgroundTransparency = 0.45
	circle.BorderSizePixel = 0
	circle.Active = false
	circle.Parent = myLayer

	local cc = Instance.new("UICorner")
	cc.CornerRadius = UDim.new(1, 0)
	cc.Parent = circle

	local d = math.max(size.X, size.Y) * 1.6
	local t = TweenService:Create(circle, windowCircleTween, {
		Size = UDim2.fromOffset(d, d),
		BackgroundTransparency = 1,
	})
	t:Play()
	t.Completed:Connect(function()
		circle:Destroy()
		pageClickCount -= 1
		if pageClickCount <= 0 and pageClickLayer == myLayer then
			pageClickLayer = nil
			myLayer:Destroy()
		end
	end)
end

onTap(pages, pageCircle)

do
	local active = nil
	local coastConn = nil

	local function visiblePage()
		for _, c in ipairs(pages:GetChildren()) do
			if c:IsA("ScrollingFrame") and c.Visible then return c end
		end
		return nil
	end

	local function overGui(gui, p)
		local pos, size = gui.AbsolutePosition, gui.AbsoluteSize
		return p.X >= pos.X and p.X <= pos.X + size.X and p.Y >= pos.Y and p.Y <= pos.Y + size.Y
	end

	local function scrollTargetAt(p)
		if overGui(pages, p) then return visiblePage() end
		if overGui(sidebar, p) then return sideScroll end
		return nil
	end

	local function maxScroll(page)
		return math.max(page.AbsoluteCanvasSize.Y - page.AbsoluteWindowSize.Y, 0)
	end

	-- Persistent scrollbar: remains visible when content exceeds the window; drag it to scroll.
	local barTrack = Instance.new("Frame")
	barTrack.Name = "AlwaysScrollBar"
	barTrack.AnchorPoint = Vector2.new(1, 0)
	barTrack.Position = UDim2.new(1, -5, 0, 48)
	barTrack.Size = UDim2.new(0, 10, 1, -60)
	barTrack.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	barTrack.BackgroundTransparency = 0.85
	barTrack.BorderSizePixel = 0
	barTrack.Active = false
	barTrack.ZIndex = 50
	barTrack.Visible = false
	barTrack.Parent = pages
	round(barTrack, 5)

	local barThumb = Instance.new("Frame")
	barThumb.Name = "Thumb"
	barThumb.BackgroundColor3 = Color3.fromRGB(235, 240, 255)
	barThumb.BackgroundTransparency = 0.1
	barThumb.BorderSizePixel = 0
	barThumb.Active = false
	barThumb.ZIndex = 51
	barThumb.Parent = barTrack
	round(barThumb, 5)

	local function barMetrics(page)
		local trackH = math.max(barTrack.AbsoluteSize.Y, 1)
		local win = math.max(page.AbsoluteWindowSize.Y, 1)
		local canvas = math.max(page.AbsoluteCanvasSize.Y, 1)
		local thumbH = math.clamp(trackH * win / canvas, 40, trackH)
		return trackH, thumbH
	end

	RunService.RenderStepped:Connect(function()
		if not main.Visible then return end
		local page = visiblePage()
		if not page or maxScroll(page) <= 1 then
			barTrack.Visible = false
			return
		end
		local trackH, thumbH = barMetrics(page)
		local frac = math.clamp(page.CanvasPosition.Y / maxScroll(page), 0, 1)
		barThumb.Size = UDim2.new(1, 0, 0, thumbH)
		barThumb.Position = UDim2.new(0, 0, 0, (trackH - thumbH) * frac)
		barTrack.Visible = true
	end)

	local function setScroll(page, y)
		page.CanvasPosition = Vector2.new(0, math.clamp(y, 0, maxScroll(page)))
	end

	local function stopCoast()
		if coastConn then coastConn:Disconnect() coastConn = nil end
	end

	local function startCoast(page, velocity)
		stopCoast()
		coastConn = RunService.Heartbeat:Connect(function(dt)
			if not page.Parent or math.abs(velocity) < 15 then
				stopCoast()
				return
			end
			local before = page.CanvasPosition.Y
			setScroll(page, before + velocity * dt)
			if page.CanvasPosition.Y == before then stopCoast() return end
			velocity *= 0.94 ^ (dt * 60)
		end)
	end

	UserInputService.InputBegan:Connect(function(input)
		if not isPressInput(input) or not main.Visible then return end
		local p = Vector2.new(input.Position.X, input.Position.Y) + GuiService:GetGuiInset()
		local page = scrollTargetAt(p)
		if not page then return end
		local rh = shared.WindowUI_resizeHandle
		if rh and rh.Visible and overGui(rh, p) then return end
		stopCoast()
		-- Press the scrollbar on the right and drag it up or down.
		local onBar = false
		if page ~= sideScroll and maxScroll(page) > 0 then
			local right = page.AbsolutePosition.X + page.AbsoluteSize.X
			local tp, ts = barTrack.AbsolutePosition, barTrack.AbsoluteSize
			onBar = barTrack.Visible
				and p.X >= right - 24 and p.X <= right + 10
				and p.Y >= tp.Y - 6 and p.Y <= tp.Y + ts.Y + 6
		end
		active = {
			input = input, page = page, started = false, bar = onBar,
			startY = input.Position.Y, startCanvas = page.CanvasPosition.Y,
			lastY = input.Position.Y, lastT = os.clock(), velocity = 0,
		}
		if onBar then
			active.started = true
			scrollDragged = true
		end
	end)

	UserInputService.InputChanged:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseWheel then
			if main.Visible then
				local page = scrollTargetAt(UserInputService:GetMouseLocation())
				if page then
					stopCoast()
					setScroll(page, page.CanvasPosition.Y - input.Position.Z * 60)
				end
			end
			return
		end

		if not active then return end
		if shared.WindowUI_stripDrag then return end
		local isTouch = active.input.UserInputType == Enum.UserInputType.Touch
		if isTouch then
			if input ~= active.input then return end
		elseif input.UserInputType ~= Enum.UserInputType.MouseMovement then
			return
		end

		local y = input.Position.Y
		if active.bar then
			-- Dragging the scrollbar down scrolls the content down, scaled by content height / window height.
			local pg = active.page
			local trackH, thumbH = barMetrics(pg)
			local ratio = math.max(maxScroll(pg) / math.max(trackH - thumbH, 1), 1)
			setScroll(pg, active.startCanvas + (y - active.startY) * ratio)
			return
		end
		local dy = active.startY - y
		if not active.started and math.abs(dy) > TAP_MAX_MOVE then
			active.started = true
			scrollDragged = true
		end
		if active.started then
			setScroll(active.page, active.startCanvas + dy)
			local now = os.clock()
			local dt = now - active.lastT
			if dt > 0 then
				local v = (active.lastY - y) / dt
				active.velocity = active.velocity * 0.5 + v * 0.5
			end
			active.lastY, active.lastT = y, now
		end
	end)

	UserInputService.InputEnded:Connect(function(input)
		if not active then return end
		local isTouch = active.input.UserInputType == Enum.UserInputType.Touch
		if (isTouch and input == active.input)
			or (not isTouch and input.UserInputType == Enum.UserInputType.MouseButton1) then
			local a = active
			active = nil
			if a.started then
				if not a.bar and os.clock() - a.lastT < 0.1 then startCoast(a.page, a.velocity) end
				task.delay(0.15, function() scrollDragged = false end)
			end
		end
	end)
end

local ACTIVE_COLOR = Color3.fromRGB(60, 120, 220)
local INACTIVE_COLOR = Color3.fromRGB(55, 55, 68)

local function makePage(name)
	local page = Instance.new("ScrollingFrame")
	page.Name = name
	page.Size = UDim2.new(1, 0, 1, 0)
	page.BackgroundTransparency = 1
	page.BorderSizePixel = 0
	page.ScrollBarThickness = 0
	page.ScrollingDirection = Enum.ScrollingDirection.Y
	page.ScrollingEnabled = false
	page.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
	page.Active = true
	page.AutomaticCanvasSize = Enum.AutomaticSize.Y
	page.CanvasSize = UDim2.new(0, 0, 0, 0)
	page.Visible = false
	page.Parent = pages
	onTap(page, pageCircle)

	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 12)
	pad.PaddingLeft = UDim.new(0, 12)
	pad.PaddingRight = UDim.new(0, 12)
	pad.PaddingBottom = UDim.new(0, 12)
	pad.Parent = page

	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 10)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = page

	local header = Instance.new("TextLabel")
	header.Size = UDim2.new(1, 0, 0, 26)
	header.BackgroundTransparency = 1
	header.Text = name
	header.Font = Enum.Font.GothamBold
	header.TextSize = 18
	header.TextColor3 = Color3.fromRGB(255, 255, 255)
	header.TextXAlignment = Enum.TextXAlignment.Left
	header.LayoutOrder = 0
	header.TextStrokeTransparency = 0.7
	header.Parent = page

	return page
end

local function onClick(button, fn)
	local startPos
	local lastFire = 0
	local function fire()
		if scrollDragged then return end
		local now = os.clock()
		if now - lastFire < 0.25 then return end
		lastFire = now
		fn()
	end
	local function isPress(input)
		return input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch
	end
	button.InputBegan:Connect(function(input)
		if isPress(input) then
			startPos = Vector2.new(input.Position.X, input.Position.Y)
		end
	end)
	button.InputEnded:Connect(function(input)
		if startPos and isPress(input) then
			local endPos = Vector2.new(input.Position.X, input.Position.Y)
			local moved = (endPos - startPos).Magnitude
			startPos = nil
			if moved <= 14 then fire() end
		end
	end)
	button.MouseButton1Click:Connect(fire)
end

do
	local HttpService = game:GetService("HttpService")
	local FILE = shared.WindowUI_path("WindowUI_Save.json")
	local S = { data = {}, toggles = {}, rows = {}, used = {}, seq = 0, pending = false }
	shared.WindowUI_save = S
	S.jobKeys = { ["Farming Quests/Obtain Saber"] = true, ["Farming Quests/Second Sea Requirements"] = true, ["Farming Quests/Third Sea Requirements"] = true, ["Progression/Level Farm"] = true, ["Progression/Fight Selected Boss"] = true }
	S.canFile = type(writefile) == "function" and type(readfile) == "function" and type(isfile) == "function"

	if S.canFile then
		local ok, raw = pcall(function()
			if isfile(FILE) then return readfile(FILE) end
		end)
		if ok and type(raw) == "string" then
			local ok2, t = pcall(function() return HttpService:JSONDecode(raw) end)
			if ok2 and type(t) == "table" then S.data = t end
		end
	else
		warn("[WindowUI] save system off: this executor has no writefile/readfile/isfile.")
	end
	for _, e in pairs(S.data) do
		if type(e) == "table" and type(e.t) == "number" and e.t > S.seq then S.seq = e.t end
	end

	function S.flush()
		if not S.canFile then return end
		local ok, err = pcall(function() writefile(FILE, HttpService:JSONEncode(S.data)) end)
		if not ok then warn("[WindowUI] save failed: " .. tostring(err)) end
	end

	function S.set(key, value)
		S.seq += 1
		S.data[key] = { v = value, t = S.seq }
		if not S.pending then
			S.pending = true
			task.delay(0.6, function()
				S.pending = false
				S.flush()
			end)
		end
	end

	function S.makeKey(page, name)
		local key = page.Name .. "/" .. name
		local n = (S.used[key] or 0) + 1
		S.used[key] = n
		if n > 1 then key = key .. "#" .. n end
		return key
	end

	function S.clear()
		S.data = {}
		S.seq = 0
		if S.canFile then pcall(function() writefile(FILE, "{}") end) end
	end

	function S.restore(toast)
		task.spawn(function()
			local list = {}
			for _, r in ipairs(S.rows) do
				local e = S.data[r.key]
				if type(e) == "table" and e.v ~= nil then list[#list + 1] = { t = e.t or 0, v = e.v, apply = r.apply, key = r.key } end
			end
			for _, tg in ipairs(S.toggles) do
				local e = S.data[tg.key]
				if type(e) == "table" and e.v ~= nil then list[#list + 1] = { t = e.t or 0, v = e.v, apply = tg.apply, key = tg.key } end
			end
			table.sort(list, function(a, b) return a.t < b.t end)

			for idx, item in ipairs(list) do
				if string.find(item.key, "Auto Select Team", 1, true) then
					pcall(item.apply, item.v)
					table.remove(list, idx)
					break
				end
			end
			if shared.WindowUI_waitTeam and shared.WindowUI_team and shared.WindowUI_team ~= 1 then
				pcall(shared.WindowUI_waitTeam, 90)
			end
			if #list > 0 then
				local t0 = os.clock()
				while os.clock() - t0 < 600 do
					local ch = player.Character
					if ch and ch:FindFirstChild("HumanoidRootPart") and ch:FindFirstChildOfClass("Humanoid") then break end
					task.wait(0.25)
				end
			end

			local function tryApply(item)
				local ok, res = pcall(item.apply, item.v)
				return ok and res ~= false
			end
			local jobs, pending = {}, {}
			for _, item in ipairs(list) do
				if S.jobKeys[item.key] then
					jobs[#jobs + 1] = item
				elseif not tryApply(item) then
					pending[#pending + 1] = item
				end
			end
			if #jobs > 0 then
				task.wait(0.3)
				for _, item in ipairs(jobs) do
					if not tryApply(item) then pending[#pending + 1] = item end
					task.wait()
				end
			end
			local tries = 0
			while #pending > 0 and tries < 120 do
				tries = tries + 1
				task.wait(1)
				local still = {}
				for _, item in ipairs(pending) do
					local cur = S.data[item.key]
					if type(cur) == "table" and cur.t == item.t then
						if not tryApply(item) then still[#still + 1] = item end
					end
				end
				pending = still
			end
			for _, item in ipairs(pending) do
				warn("[WindowUI] could not restore: " .. item.key)
			end
		end)
	end
end

do
	local entry = shared.WindowUI_save and shared.WindowUI_save.data["Progression Settings/Auto Select Team"]
	local mode = type(entry) == "table" and entry.v or nil
	if mode == 2 or mode == 3 then
		shared.WindowUI_team = mode
		task.spawn(function()
			local lp = Players.LocalPlayer
			local want = (mode == 2) and "Pirates" or "Marines"
			local t0 = os.clock()
			local function timeLeft() return os.clock() - t0 < 600 end
			local function stillWanted() return shared.WindowUI_team == mode end
			local function hasTeam()
				local t = lp.Team
				return t ~= nil and (t.Name == "Pirates" or t.Name == "Marines")
			end

			repeat task.wait() until (game:IsLoaded() and lp:FindFirstChild("DataLoaded")) or os.clock() - t0 > 30
			local commF, choose
			repeat
				pcall(function()
					local remotes = game:GetService("ReplicatedStorage"):FindFirstChild("Remotes")
					commF = remotes and remotes:FindFirstChild("CommF_")
					local gui = lp:FindFirstChild("PlayerGui")
					local main = gui and (gui:FindFirstChild("Main (minimal)") or gui:FindFirstChild("Main"))
					choose = main and main:FindFirstChild("ChooseTeam")
				end)
				if not (commF and choose) then task.wait(0.2) end
			until (commF and choose) or os.clock() - t0 > 60 or not stillWanted()
			if not commF and not choose then return end

			local settle = os.clock()
			repeat task.wait(0.25)
			until hasTeam() or (choose and choose.Visible) or os.clock() - settle > 5
			if hasTeam() then return end

			local VIM = game:GetService("VirtualInputManager")
			local GuiService = game:GetService("GuiService")
			local tries = 0
			while timeLeft() and stillWanted() and not hasTeam() do
				tries += 1
				if tries % 2 == 1 then
					pcall(function()
						local b = choose.Container[want].Frame.TextButton
						b.Selectable = true
						GuiService.SelectedObject = b
						VIM:SendKeyEvent(true, "Return", false, b)
						VIM:SendKeyEvent(false, "Return", false, b)
					end)
				else
					pcall(function()
						commF:InvokeServer("SetTeam2", want)
					end)
				end
				task.wait(1)
			end
			pcall(function() GuiService.SelectedObject = nil end)
		end)
	end
end

local function addButton(page, text, callback)
	local b = Instance.new("TextButton")
	b.Size = UDim2.new(1, 0, 0, 36)
	b.BackgroundColor3 = INACTIVE_COLOR
	b.Text = text
	b.Font = Enum.Font.GothamMedium
	b.TextSize = 15
	b.TextColor3 = Color3.fromRGB(255, 255, 255)
	b.Parent = page
	b.LayoutOrder = #page:GetChildren()
	round(b, 18)
	glass(b, 0.45, 0.45, 0.78)
	liquidClick(b, 18)
	onClick(b, function()
		if callback then
			local ok, err = pcall(callback)
			if not ok then warn("[WindowUI] button error: " .. tostring(err)) end
		end
	end)
	return b
end

local function addToggle(page, text, default, callback)
	local state = default
	local saveKey = shared.WindowUI_save.makeKey(page, text)
	shared.WindowUI_toggleStates = shared.WindowUI_toggleStates or {}
	shared.WindowUI_toggleStates[saveKey] = state
	local b = Instance.new("TextButton")
	b.Size = UDim2.new(1, 0, 0, 36)
	b.BackgroundColor3 = INACTIVE_COLOR
	b.Font = Enum.Font.GothamMedium
	b.TextSize = 15
	b.TextColor3 = Color3.fromRGB(255, 255, 255)
	b.Parent = page
	b.LayoutOrder = #page:GetChildren()
	round(b, 18)
	glass(b, 0.45, 0.45, 0.78)
	liquidClick(b, 18)

	local function refresh()
		b.Text = text .. ":  " .. (state and "ON" or "OFF")
		b.BackgroundColor3 = state and Color3.fromRGB(50, 160, 90) or INACTIVE_COLOR
	end
	refresh()

	local function setState(newState, byUser, fromSave)
		if newState == state then return end
		local old = state
		state = newState
		refresh()
		if callback then
			local ok, err = pcall(callback, state)
			if not ok then
				if fromSave then
					local want = newState
					task.spawn(function()
						for _ = 1, 600 do
							task.wait(1)
							if state ~= want then return end
							if pcall(callback, want) then return end
						end
						warn("[WindowUI] toggle could not start: " .. text)
					end)
				else
					state = old
					refresh()
					warn("[WindowUI] toggle error (" .. text .. "): " .. tostring(err))
				end
			end
		end
		shared.WindowUI_toggleStates[saveKey] = state
		local S = shared.WindowUI_save
		if state == newState and (byUser or (not state and S.jobKeys[saveKey])) then
			S.set(saveKey, state)
		end
	end

	onClick(b, function()
		setState(not state, true)
	end)
	local S = shared.WindowUI_save
	S.toggles[#S.toggles + 1] = { key = saveKey, apply = function(v) setState(v == true, false, true) return true end }
	return b, setState
end

local noticePage = makePage("Announcements")
local mainPage = makePage("Progression Settings")
do
	-- Weapon selection (top of Progression Settings); defaults to Melee. Equip the selected type when farming enemies or bosses.
	local WEAPONS = {
		{ label = "Melee", tip = "Melee" },
		{ label = "Sword", tip = "Sword" },
		{ label = "Fruit", tip = "Blox Fruit" },
	}
	shared.WindowUI_weaponTip = "Melee"
	local S = shared.WindowUI_save
	local weaponKey = S.makeKey(mainPage, "Select Weapon")
	local headBtn, listFrame
	local function setWeapon(i, silent)
		local w = WEAPONS[i]
		if not w then return end
		shared.WindowUI_weaponTip = w.tip
		if headBtn then headBtn.Text = "Selected Weapon:  " .. w.label end
		if not silent then
			S.set(weaponKey, i)
			-- If a weapon is already equipped, switch directly to the selected type; do not wait for death or a quest.
			pcall(function()
				local c = player.Character
				local hum = c and c:FindFirstChildOfClass("Humanoid")
				local held = c and c:FindFirstChildOfClass("Tool")
				if not hum or hum.Health <= 0 or not held or held.ToolTip == w.tip then return end
				for _, tool in ipairs(player.Backpack:GetChildren()) do
					if tool:IsA("Tool") and tool.ToolTip == w.tip then
						hum:EquipTool(tool)
						return
					end
				end
			end)
		end
	end
	headBtn = addButton(mainPage, "Selected Weapon:  " .. WEAPONS[1].label, function()
		listFrame.Visible = not listFrame.Visible
	end)
	listFrame = Instance.new("Frame")
	listFrame.Name = "WeaponList"
	listFrame.Size = UDim2.new(1, 0, 0, 0)
	listFrame.AutomaticSize = Enum.AutomaticSize.Y
	listFrame.BackgroundTransparency = 1
	listFrame.Visible = false
	local listLayout = Instance.new("UIListLayout")
	listLayout.Padding = UDim.new(0, 6)
	listLayout.SortOrder = Enum.SortOrder.LayoutOrder
	listLayout.Parent = listFrame
	listFrame.Parent = mainPage
	listFrame.LayoutOrder = #mainPage:GetChildren()
	for i, w in ipairs(WEAPONS) do
		addButton(listFrame, w.label, function()
			setWeapon(i)
			listFrame.Visible = false
		end)
	end
	S.rows[#S.rows + 1] = { key = weaponKey, apply = function(v)
		if WEAPONS[v] then setWeapon(v, true) end
	end }
end
local farmPage = makePage("Progression")
do
	local SEA_BY_ID = {
		[2753915549] = 1, [85211729168715] = 1,
		[4442272183] = 2, [79091703265657] = 2,
		[7449423635] = 3, [100117331123089] = 3,
	}
	shared.WindowUI_sea = SEA_BY_ID[game.PlaceId] or SEA_BY_ID[game.GameId] or 1
	shared.WindowUI_seaPageName = ({ "First Sea Tasks", "Second Sea Tasks", "Third Sea Tasks" })[shared.WindowUI_sea]
end
do
	-- Areas that require entering through a fixed entrance and leaving through a fixed exit. All movement (boss fights, quests, fruit/chest/berry collection) uses this:
	-- If the target is inside and the player is outside, fly to the entry and wait until teleported in.
	-- If the player is inside and the target is outside, fly to the exit and wait until teleported out.
	local ZONES = {
		{
			sea = 1, name = "Underwater City",
			inZone = function(p) return p.X > 58000 and p.X < 64000 and p.Z > 0 and p.Z < 3500 end,
			entry = Vector3.new(4050.31104, -1.68800354, -1814.12402),
			exit = Vector3.new(61170.0469, -2, 1952.83398),
		},
		{
			-- Second Sea Cursed Ship: level 1250–1349 quest and Cursed Captain.
			sea = 2, name = "Cursed Ship",
			inZone = function(p) return p.X > -1500 and p.X < 3500 and p.Z > 30000 and p.Z < 36000 end,
			entry = Vector3.new(-6496.89795, 89.0350037, -116.509003),
			exit = Vector3.new(920.478027, 154.901001, 32838.9648),
		},
	}
	-- Third Sea Submerged Island (logic based on devaurorabananacat):
	-- If the target is on the island (within 3,000 studs of its center) and the player is outside, fly to the submarine NPC at Tiki Outpost, then invoke TravelToSubmergedIsland + SetLastSpawnPoint.
	-- If the player is on the island and the target is outside, fly to the island's teleport point, then invoke InitiateTeleport "Tiki Outpost".
	do
		local RS = game:GetService("ReplicatedStorage")
		local SUB_CENTER = Vector3.new(11538.599609375, -2154.7021484375, 9827.3125)
		local SUB_RADIUS = 3000
		local SUB_ENTRY = Vector3.new(-16269.4082, 23.9799957, 1371.66235)
		local SUB_EXIT = Vector3.new(11427.9189, -2156.36401, 9726.24023)
		local busy = false
		local function netRemote(name)
			local mods = RS:FindFirstChild("Modules")
			local net = mods and mods:FindFirstChild("Net")
			return net and net:FindFirstChild(name)
		end
		local function runOnce(fn)
			if busy then return end
			busy = true
			task.spawn(function()
				pcall(fn)
				task.wait(1.5)
				busy = false
			end)
		end
		table.insert(ZONES, {
			sea = 3, name = "Submerged Island",
			inZone = function(p) return (p - SUB_CENTER).Magnitude <= SUB_RADIUS end,
			entry = SUB_ENTRY,
			exit = SUB_EXIT,
			atDist = 8,
			onAtEntry = function()
				runOnce(function()
					local rf = netRemote("RF/SubmarineWorkerSpeak")
					if rf then rf:InvokeServer("TravelToSubmergedIsland") end
					local remotes = RS:FindFirstChild("Remotes")
					local commF = remotes and remotes:FindFirstChild("CommF_")
					if commF then commF:InvokeServer("SetLastSpawnPoint", "SubmergedIsland") end
				end)
			end,
			onAtExit = function()
				runOnce(function()
					local rf = netRemote("RF/SubmarineTransportation")
					if rf then
						rf:InvokeServer("GetAvailableLocations")
						rf:InvokeServer("InitiateTeleport", "Tiki Outpost")
					end
				end)
			end,
		})
	end
	shared.WindowUI_zones = ZONES
	shared.WindowUI_zoneGoal = function(fromPos, destPos)
		if not fromPos or not destPos then return nil end
		for _, z in ipairs(ZONES) do
			if z.sea == shared.WindowUI_sea then
				local fromIn, destIn = z.inZone(fromPos), z.inZone(destPos)
				local near = z.atDist
				if fromIn and not destIn and z.exit then
					if near and z.onAtExit and (z.exit - fromPos).Magnitude <= near then z.onAtExit() end
					return z.exit, "exit", z
				end
				if destIn and not fromIn and z.entry then
					if near and z.onAtEntry and (z.entry - fromPos).Magnitude <= near then z.onAtEntry() end
					return z.entry, "entry", z
				end
			end
		end
		return nil
	end
end
local prePage = makePage(shared.WindowUI_seaPageName)
local playerPage = makePage("Player")
local espPage = makePage("ESP")
local settingsPage = makePage("Settings")

local tabs = {}
local tabCount = 0
local sharedWindow = WindUI:CreateWindow({
    Title = "Verts Hub",
    Author = "Verts",
    Icon = "layers",
    Folder = "VertsHub",
    Size = UDim2.fromOffset(900, 620),
    MinSize = Vector2.new(560, 380),
    Resizable = true,
    ToggleKey = Enum.KeyCode.RightShift,
    Theme = "Dark",
    Transparent = true,
})
local liquidTabs = {}
shared.WindowUI_LiquidGlass = sharedWindow
shared.WindowUI_liquidTabs = liquidTabs

local lastSub = {}
local function showPage(name)
    local data = tabs[name]
    if not data then return end
    sharedWindow:SelectTab(data.windTab)
    for tabName, entry in pairs(tabs) do
        if tabName ~= name then entry.page.Visible = false end
    end
    local remembered = lastSub[name]
    if remembered and remembered.Parent then
        data.page.Visible = false
        remembered.Visible = true
    else
        data.page.Visible = true
    end
end

local function addTab(name, page)
    if tabs[name] then return end
    tabCount += 1
    local tab = sharedWindow:Tab({ Title = name, Icon = "layout-dashboard" })
    liquidTabs[name] = tab
    -- Use the original page and all its existing controls/callbacks inside the new UI.
    local host = tab.UIElements.Container
    local builtInPage = tab.UIElements.Page
    if builtInPage then builtInPage.Visible = false end
    if tab.UIElements.SubTabBar then tab.UIElements.SubTabBar.Visible = false end
    page.Parent = host
    page.Position = UDim2.new(0, 0, 0, 0)
    page.Size = UDim2.new(1, 0, 1, 0)
    page.Visible = false
    page.ZIndex = 5
    tabs[name] = { button = nil, page = page, windTab = tab, host = host }
    if tabCount == 1 then
        page.Visible = true
        sharedWindow:SelectTab(tab)
    end
end

shared.WindowUI_nav = {}
do
	local N = shared.WindowUI_nav
	local groups = {}
	shared.WindowUI_navGroups = groups
	local function titleOf(page)
		for _, ch in ipairs(page:GetChildren()) do
			if ch:IsA("TextLabel") and ch.LayoutOrder == 0 then return ch end
		end
	end
	local STEP = 92
	local strips = {}
	local hookSwipe

	local function switchSub(e, toPage)
		local pos = e.strip.CanvasPosition.X
		e.page.Visible = false
		toPage.Visible = true
		for _, o in ipairs(strips) do
			if o.g == e.g and o.page == toPage and o.strip.Parent then
				local function apply()
					if not o.strip.Parent then return end
					local winW = o.strip.AbsoluteSize.X
					local maxX = math.max(o.strip.CanvasSize.X.Offset - winW, 0)
					local x = pos
					for i, it in ipairs(o.g.list) do
						if it.page == toPage then
							local bx = (i - 1) * STEP
							if bx < x then x = bx end
							if bx + 84 > x + winW then x = bx + 84 - winW end
						end
					end
					o.strip.CanvasPosition = Vector2.new(math.clamp(x, 0, maxX), 0)
				end
				apply()
				task.defer(apply)
			end
		end
	end
	local function rebuild(g)
		for _, e in ipairs(g.list) do
			local header = titleOf(e.page)
			if header then
				header.Text = g.title
				for _, ch in ipairs(header:GetChildren()) do
					if ch:IsA("GuiObject") then ch:Destroy() end
				end
				for i = #strips, 1, -1 do
					if not strips[i].strip.Parent then table.remove(strips, i) end
				end
				local x0 = math.max(header.TextBounds.X, 40) + 18
				local strip = Instance.new("ScrollingFrame")
				strip.BackgroundTransparency = 1
				strip.BorderSizePixel = 0
				strip.ScrollBarThickness = 0
				strip.ScrollingDirection = Enum.ScrollingDirection.X
				strip.ScrollingEnabled = false
				strip.AutomaticCanvasSize = Enum.AutomaticSize.None
				strip.CanvasSize = UDim2.new(0, #g.list * STEP, 0, 0)
				strip.Position = UDim2.new(0, x0, 0, 0)
				strip.Size = UDim2.new(1, -x0, 1, 0)
				strip.Parent = header
				local entry = { strip = strip, header = header, page = e.page, g = g }
				strips[#strips + 1] = entry
				hookSwipe(strip, entry)
				for i, o in ipairs(g.list) do
					local b = Instance.new("TextButton")
					b.Position = UDim2.new(0, (i - 1) * STEP, 0, 0)
					b.Size = UDim2.new(0, 84, 0, 26)
					b.BackgroundColor3 = (o.page == e.page) and ACTIVE_COLOR or INACTIVE_COLOR
					b.Text = o.label
					b.Font = Enum.Font.GothamBold
					b.TextSize = 14
					b.TextColor3 = Color3.fromRGB(255, 255, 255)
					b.Parent = strip
					hookSwipe(b, entry)
					round(b, 13)
					onClick(b, function()
						if o.page == e.page then return end
						switchSub(entry, o.page)
					end)
				end
			end
		end
	end

	do
		local drag = nil
		local SWIPE_MIN = 40

		local function pointer(input)
			if input.UserInputType == Enum.UserInputType.Touch then
				return input.Position.X, input.Position.Y
			end
			local m = UserInputService:GetMouseLocation()
			return m.X, m.Y
		end

		local function finishDrag(d)
			if drag ~= d then return end
			drag = nil
			shared.WindowUI_stripDrag = nil
			if not d.started then return end
			local strip = d.e.strip
			local max = math.max(strip.CanvasSize.X.Offset - strip.AbsoluteSize.X, 0)
			local dx = d.startX - d.lastX
			if max <= 0 and math.abs(dx) >= SWIPE_MIN and strip.Parent and d.e.page.Visible then
				local list, at = d.e.g.list, nil
				for i, o in ipairs(list) do
					if o.page == d.e.page then at = i end
				end
				local nextEntry = at and list[at + (dx > 0 and 1 or -1)]
				if nextEntry then
					switchSub(d.e, nextEntry.page)
				end
			end
			task.delay(0.15, function() scrollDragged = false end)
		end

		local function moveDrag(d, x, y)
			if drag ~= d or d.cancelled then return end
			d.lastX = x
			local dx = d.startX - x
			if not d.started and math.abs(dx) > TAP_MAX_MOVE then
				if math.abs(y - d.startY) > math.abs(dx) then
					d.cancelled = true
					return
				end
				d.started = true
				scrollDragged = true
				shared.WindowUI_stripDrag = true
			end
			if d.started then
				local strip = d.e.strip
				local max = math.max(strip.CanvasSize.X.Offset - strip.AbsoluteSize.X, 0)
				if max > 0 then
					strip.CanvasPosition = Vector2.new(math.clamp(d.startCanvas + dx, 0, max), 0)
				end
			end
		end

		hookSwipe = function(gui, e)
			gui.InputBegan:Connect(function(input)
				if not isPressInput(input) or drag or not e.strip.Parent or not e.page.Visible then return end
				local x, y = pointer(input)
				local d = { input = input, e = e, startX = x, startY = y, lastX = x, t = os.clock(),
					startCanvas = e.strip.CanvasPosition.X, started = false, cancelled = false }
				drag = d
				if input.UserInputType == Enum.UserInputType.Touch then
					input.Changed:Connect(function()
						if drag ~= d then return end
						if input.UserInputState == Enum.UserInputState.End or input.UserInputState == Enum.UserInputState.Cancel then
							finishDrag(d)
						else
							moveDrag(d, input.Position.X, input.Position.Y)
						end
					end)
				end
			end)
		end

		UserInputService.InputChanged:Connect(function(input)
			if not drag then return end
			if drag.input.UserInputType == Enum.UserInputType.MouseButton1 and input.UserInputType == Enum.UserInputType.MouseMovement then
				local x, y = pointer(drag.input)
				moveDrag(drag, x, y)
			elseif drag.input.UserInputType == Enum.UserInputType.Touch and input == drag.input then
				moveDrag(drag, input.Position.X, input.Position.Y)
			end
		end)

		UserInputService.InputBegan:Connect(function(input)
			if not isPressInput(input) or not main.Visible then return end
			task.defer(function()
				if drag and (drag.input == input or os.clock() - (drag.t or os.clock()) < 3) then return end
				local p = Vector2.new(input.Position.X, input.Position.Y) + GuiService:GetGuiInset()
				for i = #strips, 1, -1 do
					local e = strips[i]
					local h = e.header
					if e.strip.Parent and h.Parent and e.page.Visible then
						local pos, size = h.AbsolutePosition, h.AbsoluteSize
						if p.X >= pos.X and p.X <= pos.X + size.X and p.Y >= pos.Y and p.Y <= pos.Y + size.Y then
							local x, y = pointer(input)
							drag = { input = input, e = e, startX = x, startY = y, lastX = x, t = os.clock(),
								startCanvas = e.strip.CanvasPosition.X, started = false, cancelled = false }
							return
						end
					end
				end
			end)
		end)
		UserInputService.InputEnded:Connect(function(input)
			if not drag then return end
			if (drag.input.UserInputType == Enum.UserInputType.Touch and input == drag.input)
				or (drag.input.UserInputType == Enum.UserInputType.MouseButton1 and input.UserInputType == Enum.UserInputType.MouseButton1) then
				finishDrag(drag)
			end
		end)
	end
	function N.add(title, page, label, isTabPage)
		local g = groups[title]
		if not g then
			g = { title = title, list = {} }
			groups[title] = g
		end
		g.list[#g.list + 1] = { page = page, label = label }
		if not isTabPage then
			shared.WindowUI_subPages[#shared.WindowUI_subPages + 1] = page
		end
		-- Keep the existing horizontal sub-page selector and move its page into Liquid Glass.
		local hostTab = liquidTabs[title]
		if hostTab then
			page.Parent = hostTab.UIElements.Container
			page.Position = UDim2.new(0, 0, 0, 0)
			page.Size = UDim2.new(1, 0, 1, 0)
			page.ZIndex = 5
			page.Visible = false
		end
		rebuild(g)
	end
end

local FARM_GAME_IDS = {
	[2753915549] = true,
	[7449423635] = true,
	[4442272183] = true,
	[79091703265657] = true,
	[85211729168715] = true,
	[100117331123089] = true,
}
local isFarmGame = FARM_GAME_IDS[game.PlaceId] == true or FARM_GAME_IDS[game.GameId] == true
addTab("Announcements", noticePage)
if isFarmGame then
	shared.WindowUI_shopPage = makePage("Shop")
	addTab("Progression Settings", mainPage)
	addTab("Farm", farmPage)
	shared.WindowUI_fruitPage = makePage("Fruit")
	shared.WindowUI_chestPage = makePage("Chests")
	shared.WindowUI_questPage = makePage("Farming Quests")
	addTab("Other", shared.WindowUI_fruitPage)
	shared.WindowUI_itemPage = makePage("Items")
	shared.WindowUI_hopPage = makePage("Server Hop")
	do
		local N = shared.WindowUI_nav
		N.add("Farm", farmPage, "Farm", true)
		N.add("Farm", shared.WindowUI_questPage, "Tasks")
		N.add("Farm", shared.WindowUI_hopPage, "Server Hop")
		N.add("Other", shared.WindowUI_fruitPage, "Fruit", true)
		N.add("Other", shared.WindowUI_chestPage, "Chests")
		N.add("Other", shared.WindowUI_shopPage, "Shop")
		N.add("Other", shared.WindowUI_itemPage, "Items")
	end
end
addTab("Player", playerPage)
shared.WindowUI_nav.add("Player", playerPage, "Movement", true)
shared.WindowUI_nav.add("Player", espPage, "ESP")
if isFarmGame then
	shared.WindowUI_webhookPage = makePage("webhook")
	addTab("webhook", shared.WindowUI_webhookPage)
end
addTab("Settings", settingsPage)

-- Finalize the first Liquid Glass tab after all tabs have been registered.
pcall(function()
    local first = sharedWindow and sharedWindow.Tabs and sharedWindow.Tabs[1]
    if first then
        sharedWindow:SelectTab(first)
        local firstEntry = tabs["Announcements"]
        if firstEntry and firstEntry.page then
            firstEntry.page.Visible = true
            firstEntry.page.Parent = first.UIElements.Container
            firstEntry.page.Size = UDim2.new(1, 0, 1, 0)
            firstEntry.page.Position = UDim2.new(0, 0, 0, 0)
            firstEntry.page.ZIndex = 5
        end
    end
end)

local speedEnabled = false
local speedValue = 50
local originalSpeed = 16
local SPEED_MIN, SPEED_MAX, SPEED_STEP = 1, 300, 10

local jumpEnabled = false
local jumpValue = 100
local originalJumpPower, originalJumpHeight = 50, 7.2
local JUMP_MIN, JUMP_MAX, JUMP_STEP = 1, 500, 10

local function getHumanoid()
	local char = player.Character
	return char and char:FindFirstChildOfClass("Humanoid")
end

local function jumpHeightFor(power)
	return power ^ 2 / (2 * workspace.Gravity)
end

local function applySpeed(restore)
	local hum = getHumanoid()
	if not hum then return end
	if speedEnabled then
		hum.WalkSpeed = speedValue
	elseif restore then
		hum.WalkSpeed = originalSpeed
	end
end

local function applyJump(restore)
	local hum = getHumanoid()
	if not hum then return end
	if jumpEnabled then
		if hum.UseJumpPower then
			hum.JumpPower = jumpValue
		else
			hum.JumpHeight = jumpHeightFor(jumpValue)
		end
	elseif restore then
		hum.JumpPower = originalJumpPower
		hum.JumpHeight = originalJumpHeight
	end
end

local function hookHumanoid(char)
	local hum = char:WaitForChild("Humanoid")
	hum:GetPropertyChangedSignal("WalkSpeed"):Connect(function()
		if speedEnabled and hum.WalkSpeed ~= speedValue then
			hum.WalkSpeed = speedValue
		end
	end)
	hum:GetPropertyChangedSignal("JumpPower"):Connect(function()
		if jumpEnabled and hum.UseJumpPower and hum.JumpPower ~= jumpValue then
			hum.JumpPower = jumpValue
		end
	end)
	hum:GetPropertyChangedSignal("JumpHeight"):Connect(function()
		local h = jumpHeightFor(jumpValue)
		if jumpEnabled and not hum.UseJumpPower and math.abs(hum.JumpHeight - h) > 0.001 then
			hum.JumpHeight = h
		end
	end)
	applySpeed()
	applyJump()
end
if player.Character then task.spawn(hookHumanoid, player.Character) end
player.CharacterAdded:Connect(hookHumanoid)

local function addValueRow(page, name, minV, maxV, step, getValue, setValue)
	local row = Instance.new("Frame")
	row.Name = name .. "Row"
	row.Size = UDim2.new(1, 0, 0, 36)
	row.BackgroundTransparency = 1
	row.LayoutOrder = #page:GetChildren()
	row.Parent = page

	local box
	local saveKey = shared.WindowUI_save.makeKey(page, name)

	local function change(v, silent)
		setValue(math.clamp(math.floor(v + 0.5), minV, maxV))
		if box and not box:IsFocused() then
			box.Text = name .. ":  " .. getValue()
		end
		if not silent then shared.WindowUI_save.set(saveKey, getValue()) end
	end
	local S = shared.WindowUI_save
	S.rows[#S.rows + 1] = { key = saveKey, apply = function(v)
		if type(v) == "number" then change(v, true) end
	end }

	local function stepButton(text, anchorX, direction)
		local b = Instance.new("TextButton")
		b.AnchorPoint = Vector2.new(anchorX, 0)
		b.Position = UDim2.new(anchorX, 0, 0, 0)
		b.Size = UDim2.new(0, 56, 1, 0)
		b.BackgroundColor3 = INACTIVE_COLOR
		b.Text = text
		b.Font = Enum.Font.GothamBold
		b.TextSize = 20
		b.TextColor3 = Color3.fromRGB(255, 255, 255)
		b.Parent = row
		round(b, 18)
		glass(b, 0.45, 0.45, 0.78)
		liquidClick(b, 18)

		local holdId = 0
		local function stop() holdId += 1 end
		b.InputBegan:Connect(function(input)
			if input.UserInputType ~= Enum.UserInputType.MouseButton1
				and input.UserInputType ~= Enum.UserInputType.Touch then
				return
			end
			holdId += 1
			local id = holdId
			change(getValue() + direction * step)
			task.spawn(function()
				task.wait(0.4)
				while holdId == id do
					change(getValue() + direction * step)
					task.wait(0.05)
				end
			end)
		end)
		b.InputEnded:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1
				or input.UserInputType == Enum.UserInputType.Touch then
				stop()
			end
		end)
		b.MouseLeave:Connect(stop)
		return b
	end

	stepButton("-", 0, -1)
	stepButton("+", 1, 1)

	box = Instance.new("TextBox")
	box.Name = name .. "Box"
	box.Position = UDim2.new(0, 62, 0, 0)
	box.Size = UDim2.new(1, -124, 1, 0)
	box.BackgroundColor3 = INACTIVE_COLOR
	box.Font = Enum.Font.GothamMedium
	box.TextSize = 15
	box.TextColor3 = Color3.fromRGB(255, 255, 255)
	box.PlaceholderText = "Enter" .. name
	box.ClearTextOnFocus = false
	box.Text = name .. ":  " .. getValue()
	box.Parent = row
	round(box, 18)
	glass(box, 0.55, 0.5, 0.78)

	box.Focused:Connect(function()
		box.Text = tostring(getValue())
	end)
	box.FocusLost:Connect(function()
		local typed = tonumber(box.Text:match("%d+%.?%d*"))
		box.Text = name .. ":  " .. getValue()
		if typed then
			change(typed)
		end
	end)
end

addToggle(playerPage, "Speed Toggle", false, function(state)
	if state then
		local hum = getHumanoid()
		if hum then originalSpeed = hum.WalkSpeed end
	end
	speedEnabled = state
	applySpeed(true)
end)

addValueRow(playerPage, "Speed", SPEED_MIN, SPEED_MAX, SPEED_STEP,
	function() return speedValue end,
	function(v) speedValue = v; applySpeed() end)

addToggle(playerPage, "Jump Toggle", false, function(state)
	if state then
		local hum = getHumanoid()
		if hum then
			originalJumpPower = hum.JumpPower
			originalJumpHeight = hum.JumpHeight
		end
	end
	jumpEnabled = state
	applyJump(true)
end)

addValueRow(playerPage, "Jump Height", JUMP_MIN, JUMP_MAX, JUMP_STEP,
	function() return jumpValue end,
	function(v) jumpValue = v; applyJump() end)

local flyEnabled = false
local flySpeed = 100 -- Unit: studs/second
local FLY_MIN, FLY_MAX, FLY_STEP = 10, 250, 10
local flyConn = nil
local flyObjects = {}

local FLY_STATES = {
	Enum.HumanoidStateType.Climbing, Enum.HumanoidStateType.FallingDown,
	Enum.HumanoidStateType.Flying, Enum.HumanoidStateType.Freefall,
	Enum.HumanoidStateType.GettingUp, Enum.HumanoidStateType.Jumping,
	Enum.HumanoidStateType.Landed, Enum.HumanoidStateType.Physics,
	Enum.HumanoidStateType.PlatformStanding, Enum.HumanoidStateType.Ragdoll,
	Enum.HumanoidStateType.Running, Enum.HumanoidStateType.RunningNoPhysics,
	Enum.HumanoidStateType.Seated, Enum.HumanoidStateType.StrafingNoPhysics,
	Enum.HumanoidStateType.Swimming,
}

local function setFlyStates(hum, enabled)
	for _, st in ipairs(FLY_STATES) do
		pcall(function() hum:SetStateEnabled(st, enabled) end)
	end
end

local function stopFly()
	if flyConn then
		flyConn:Disconnect()
		flyConn = nil
	end
	for _, obj in ipairs(flyObjects) do
		obj:Destroy()
	end
	flyObjects = {}

	local char = player.Character
	local hum = getHumanoid()
	if hum then
		setFlyStates(hum, true)
		hum.PlatformStand = false
		hum:ChangeState(Enum.HumanoidStateType.RunningNoPhysics)
	end
	local animate = char and char:FindFirstChild("Animate")
	if animate then animate.Disabled = false end
end

do
	local walkToken = 0
	local walkOn = false
	local waterCache = nil
	local lastDeepSearch = 0

	local function getWaterBase()
		if waterCache and waterCache.Parent then return waterCache end
		waterCache = nil
		local map = workspace:FindFirstChild("Map")
		local wb = map and map:FindFirstChild("WaterBase-Plane")
		if not wb and os.clock() - lastDeepSearch > 3 then
			lastDeepSearch = os.clock()
			wb = workspace:FindFirstChild("WaterBase-Plane", true)
		end
		waterCache = wb
		return wb
	end

	local function setWalk(state)
		walkToken += 1
		walkOn = state
		if not state then
			pcall(function()
				local wb = getWaterBase()
				if wb then wb.Size = Vector3.new(1000, 80, 1000) end
			end)
			return
		end
		local myToken = walkToken
		task.spawn(function()
			local warned = false
			local startTime = os.clock()
			while myToken == walkToken do
				local ok, wb = pcall(getWaterBase)
				if ok and wb then
					pcall(function()
						wb.CanCollide = true
						wb.Size = Vector3.new(1000, 112, 1000)
					end)
				end
				task.wait(0.2)
			end
		end)
	end
	shared.WindowUI_walkWater = { set = setWalk, isOn = function() return walkOn end }

	local sources = {}
	local autoOn = false
	local autoClipOn = false
	local function applyWalk(state)
		local sw = shared.WindowUI_walkSwitch
		if sw then sw(state) else setWalk(state) end
	end
	local function update()
		local any = next(sources) ~= nil
		if any and not walkOn and not autoOn then
			autoOn = true
			applyWalk(true)
		elseif not any and autoOn then
			autoOn = false
			applyWalk(false)
		end
		local clip = false
		for key in pairs(sources) do
			if key ~= "fly" then clip = true break end
		end
		if clip ~= autoClipOn then
			autoClipOn = clip
			local f = shared.WindowUI_noclipAuto
			if f then pcall(f, clip) end
		end
	end
	shared.WindowUI_flyWater = {
		acquire = function(key) sources[key] = true; update() end,
		release = function(key) sources[key] = nil; update() end,
	}
end

local function startFly()
	if flyConn then return end
	local char = player.Character
	local hum = getHumanoid()
	if not char or not hum then return end
	local root = char:FindFirstChild("UpperTorso")
		or char:FindFirstChild("Torso")
		or char:FindFirstChild("HumanoidRootPart")
	if not root then return end

	local animate = char:FindFirstChild("Animate")
	if animate then animate.Disabled = true end
	for _, track in ipairs(hum:GetPlayingAnimationTracks()) do
		track:AdjustSpeed(0)
	end
	setFlyStates(hum, false)
	hum:ChangeState(Enum.HumanoidStateType.Swimming)
	hum.PlatformStand = true

	local bg = Instance.new("BodyGyro")
	bg.P = 9e4
	bg.MaxTorque = Vector3.new(9e9, 9e9, 9e9)
	bg.CFrame = root.CFrame
	bg.Parent = root
	local bv = Instance.new("BodyVelocity")
	bv.Velocity = Vector3.new(0, 0.1, 0)
	bv.MaxForce = Vector3.new(9e9, 9e9, 9e9)
	bv.Parent = root
	flyObjects = { bg, bv }

	flyConn = RunService.Heartbeat:Connect(function(dt)
		if not hum.Parent then return end
		bg.CFrame = workspace.CurrentCamera.CFrame
		bv.Velocity = Vector3.new(0, 0, 0)
		if hum.MoveDirection.Magnitude > 0 then
			-- Speed is in studs/second: move speed * dt each frame, independent of frame rate.
			char:TranslateBy(hum.MoveDirection * flySpeed * dt)
		end
	end)
end

player.CharacterAdded:Connect(function()
	if flyConn then
		flyConn:Disconnect()
		flyConn = nil
	end
	flyObjects = {}
	if flyEnabled then
		task.wait(0.7)
		if flyEnabled then startFly() end
	end
end)

local setNoclipSwitch

addToggle(playerPage, "Fly Toggle", false, function(state)
	flyEnabled = state
	if state then
		shared.WindowUI_flyWater.acquire("fly")
		startFly()
	else
		stopFly()
		shared.WindowUI_flyWater.release("fly")
	end
end)

addValueRow(playerPage, "Fly Speed", FLY_MIN, FLY_MAX, FLY_STEP,
	function() return flySpeed end,
	function(v) flySpeed = v end)

local noclipConn = nil
local noclipOriginal = {}

local function setNoclip(state)
	if noclipConn then
		noclipConn:Disconnect()
		noclipConn = nil
	end
	if state then
		noclipConn = RunService.Stepped:Connect(function()
			local char = player.Character
			if not char then return end
			for _, part in ipairs(char:GetDescendants()) do
				if part:IsA("BasePart") then
					if noclipOriginal[part] == nil then
						noclipOriginal[part] = part.CanCollide
					end
					part.CanCollide = false
				end
			end
		end)
	else
		for part, original in pairs(noclipOriginal) do
			if part.Parent then
				part.CanCollide = original
			end
		end
		noclipOriginal = {}
	end
end

player.CharacterAdded:Connect(function()
	noclipOriginal = {}
end)

shared.WindowUI_noclipUser = false
shared.WindowUI_noclipAuto = function(on)
	if shared.WindowUI_noclipUser then return end
	setNoclip(on)
end

setNoclipSwitch = select(2, addToggle(playerPage, "Noclip Toggle", false, function(state)
	shared.WindowUI_noclipUser = state
	setNoclip(state)
	if shared.WindowUI_noclipMirror then shared.WindowUI_noclipMirror(state) end
end))

if isFarmGame then
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local STATS = {
		{ "Melee", "Melee" },
		{ "Defense", "Defense" },
		{ "Sword", "Sword" },
		{ "Fruit", "Demon Fruit" },
		{ "Gun", "Gun" },
	}
	local chosen = {}
	local autoOn = false
	local loopToken = 0

	local pointsPage = makePage("Stats")

	local function headerButton(page, text, onPress)
		local header
		for _, ch in ipairs(page:GetChildren()) do
			if ch:IsA("TextLabel") and ch.LayoutOrder == 0 then header = ch break end
		end
		if not header then return end
		local b = Instance.new("TextButton")
		b.AnchorPoint = Vector2.new(0, 0.5)
		b.Position = UDim2.new(0, math.max(header.TextBounds.X, 40) + 18, 0.5, 0)
		b.Size = UDim2.new(0, 84, 0, 26)
		b.BackgroundColor3 = ACTIVE_COLOR
		b.Text = text
		b.Font = Enum.Font.GothamBold
		b.TextSize = 14
		b.TextColor3 = Color3.fromRGB(255, 255, 255)
		b.Parent = header
		round(b, 13)
		onClick(b, onPress)
		return b
	end

	shared.WindowUI_nav.add("Player", pointsPage, "Stats")

	local dropBtn = Instance.new("TextButton")
	dropBtn.Size = UDim2.new(1, 0, 0, 36)
	dropBtn.BackgroundColor3 = INACTIVE_COLOR
	dropBtn.Font = Enum.Font.GothamMedium
	dropBtn.TextSize = 15
	dropBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
	dropBtn.LayoutOrder = 1
	dropBtn.Parent = pointsPage
	round(dropBtn, 18)
	glass(dropBtn, 0.45, 0.45, 0.78)
	liquidClick(dropBtn, 18)

	local optionsFrame = Instance.new("Frame")
	optionsFrame.Size = UDim2.new(1, 0, 0, 0)
	optionsFrame.AutomaticSize = Enum.AutomaticSize.Y
	optionsFrame.BackgroundTransparency = 1
	optionsFrame.Visible = false
	optionsFrame.LayoutOrder = 2
	optionsFrame.Parent = pointsPage
	local optLayout = Instance.new("UIListLayout")
	optLayout.Padding = UDim.new(0, 6)
	optLayout.SortOrder = Enum.SortOrder.LayoutOrder
	optLayout.Parent = optionsFrame

	local optionButtons = {}
	local refreshDropdown
	local CHOSEN_KEY = "Stats/Stat Selection"
	local function saveChosen()
		local list = {}
		for _, st in ipairs(STATS) do
			if chosen[st[2]] then list[#list + 1] = st[2] end
		end
		local sv = shared.WindowUI_save
		if sv then sv.set(CHOSEN_KEY, list) end
	end
	function refreshDropdown()
		local names = {}
		for _, st in ipairs(STATS) do
			local picked = chosen[st[2]] == true
			if picked then table.insert(names, st[1]) end
			local ob = optionButtons[st[2]]
			if ob then
				ob.Text = (picked and "✓  " or "      ") .. st[1]
				ob.BackgroundColor3 = picked and Color3.fromRGB(50, 160, 90) or INACTIVE_COLOR
			end
		end
		local label = #names > 0 and table.concat(names, "、") or "Not Selected"
		dropBtn.Text = "Stat Selection:  " .. label .. (optionsFrame.Visible and "  ▲" or "  ▼")
	end

	for idx, st in ipairs(STATS) do
		local ob = Instance.new("TextButton")
		ob.Size = UDim2.new(1, 0, 0, 32)
		ob.BackgroundColor3 = INACTIVE_COLOR
		ob.Font = Enum.Font.GothamMedium
		ob.TextSize = 14
		ob.TextColor3 = Color3.fromRGB(255, 255, 255)
		ob.LayoutOrder = idx
		ob.Parent = optionsFrame
		round(ob, 14)
		optionButtons[st[2]] = ob
		onClick(ob, function()
			chosen[st[2]] = (not chosen[st[2]]) or nil
			refreshDropdown()
			saveChosen()
		end)
	end

	onClick(dropBtn, function()
		optionsFrame.Visible = not optionsFrame.Visible
		refreshDropdown()
	end)
	refreshDropdown()

	do
		local sv = shared.WindowUI_save
		if sv then
			sv.rows[#sv.rows + 1] = { key = CHOSEN_KEY, apply = function(v)
				chosen = {}
				if type(v) == "table" then
					for _, statName in ipairs(v) do chosen[statName] = true end
				end
				refreshDropdown()
			end }
		end
	end

	local function getPoints()
		local data = player:FindFirstChild("Data")
		local pts = data and data:FindFirstChild("Points")
		return pts and tonumber(pts.Value) or 0
	end

	local function chosenList()
		local list = {}
		for _, st in ipairs(STATS) do
			if chosen[st[2]] then table.insert(list, st[2]) end
		end
		return list
	end

	addToggle(pointsPage, "Allocate Stats", false, function(state)
		loopToken += 1
		autoOn = state
		if not state then return end
		local myToken = loopToken
		task.spawn(function()
			while autoOn and myToken == loopToken do
				local list = chosenList()
				local points = getPoints()
				if #list > 0 and points > 0 then
					local remotes = ReplicatedStorage:FindFirstChild("Remotes")
					local commF = remotes and remotes:FindFirstChild("CommF_")
					if commF then
						local each = math.max(1, math.floor(points / #list))
						for _, statName in ipairs(list) do
							if points <= 0 or not autoOn or myToken ~= loopToken then break end
							local amount = math.min(each, points)
							pcall(function()
								commF:InvokeServer("AddPoint", statName, amount)
							end)
							points -= amount
						end
					end
				end
				task.wait(0.5)
			end
		end)
	end)
end

local modeButtons = {}

local function setMode(m)
	mode = m
	for _, part in ipairs(effectParts) do
		if part.Parent then
			if part:IsA("UIGradient") then
				part.Enabled = (m == "effects")
			else
				part.Visible = (m == "effects")
			end
		end
	end
	for name, btn in pairs(modeButtons) do
		btn.BackgroundColor3 = (name == m) and Color3.fromRGB(50, 160, 90) or INACTIVE_COLOR
	end
end

modeButtons.normal = addButton(settingsPage, "Normal Mode", function() setMode("normal") end)
modeButtons.effects = addButton(settingsPage, "Effects Mode", function() setMode("effects") end)
setMode("normal")

local function askConfirm(message, onYes, onNo)
	local overlay = Instance.new("CanvasGroup")
	overlay.Name = "ConfirmOverlay"
	overlay.Size = UDim2.new(1, 0, 1, 0)
	overlay.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
	overlay.BackgroundTransparency = 0.45
	overlay.BorderSizePixel = 0
	overlay.Active = true
	overlay.ZIndex = 200
	overlay.Parent = main
	round(overlay, 24)

	local panel = Instance.new("Frame")
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.new(0.5, 0, 0.5, 0)
	panel.Size = UDim2.new(0, 260, 0, 140)
	panel.BackgroundColor3 = Color3.fromRGB(45, 45, 55)
	panel.BorderSizePixel = 0
	panel.Parent = overlay
	round(panel, 20)
	glass(panel, 0.3, 0.4, 0.85)

	local text = Instance.new("TextLabel")
	text.Position = UDim2.new(0, 14, 0, 12)
	text.Size = UDim2.new(1, -28, 0, 60)
	text.BackgroundTransparency = 1
	text.Text = message
	text.Font = Enum.Font.GothamMedium
	text.TextSize = 16
	text.TextWrapped = true
	text.TextColor3 = Color3.fromRGB(255, 255, 255)
	text.Parent = panel

	local function choiceButton(label, color, xScale, xOffset, callback)
		local b = Instance.new("TextButton")
		b.Position = UDim2.new(xScale, xOffset, 1, -52)
		b.Size = UDim2.new(0.5, -18, 0, 40)
		b.BackgroundColor3 = color
		b.Text = label
		b.Font = Enum.Font.GothamBold
		b.TextSize = 16
		b.TextColor3 = Color3.fromRGB(255, 255, 255)
		b.AutoButtonColor = false
		b.Parent = panel
		round(b, 16)
		glass(b, 0.3, 0.4, 0.8)
		liquidClick(b, 16)
		b.MouseButton1Click:Connect(function()
			overlay:Destroy()
			if callback then callback() end
		end)
	end

	choiceButton("Confirm", Color3.fromRGB(50, 160, 90), 0, 12, onYes)
	choiceButton("Cancel", Color3.fromRGB(110, 110, 125), 0.5, 6, onNo)
end

local DELTA_HIDER_SOURCE = [==[

if identifyexecutor() ~= "Delta" then 
    warn("You are not using Delta.")
    return
end

local i = 0

for _, v in pairs(gethui():GetChildren()) do
    if v:IsA("ScreenGui") then

        local ImageButton = v:FindFirstChildOfClass("ImageButton");

        if ImageButton and tostring(ImageButton.Image):find("Logo.png", 1, true) then
            v.Enabled = false
            i = i + 1
        end

        if v:FindFirstChild("Console") and v:FindFirstChild("IsTween") and v:FindFirstChild("Executor") then
            v.Enabled = false
            i = i + 1
        end

        if i == 2 then 
            break
        end

    end
end

return i
]==]

local function hideDelta()
	local chunk, err = loadstring(DELTA_HIDER_SOURCE)
	if not chunk then
		error("loadstring: " .. tostring(err))
	end
	local count = chunk()
	if count == nil then
		return nil
	end

	for _, v in pairs(gethui():GetChildren()) do
		if v:IsA("ScreenGui") and v.Enabled and v ~= gui then
			local iconButton
			for _, d in ipairs(v:GetDescendants()) do
				if d:IsA("ImageButton") and d.Visible and tostring(d.Image) ~= ""
					and d.AbsoluteSize.X > 0 and d.AbsoluteSize.X <= 160 and d.AbsoluteSize.Y <= 160 then
					iconButton = d
					break
				end
			end
			if iconButton then
				print("[WindowUI] hid extra icon gui: " .. v.Name .. " | " .. tostring(iconButton.Image))
				v.Enabled = false
				count = count + 1
			end
		end
	end

	return count
end

local currentToast = nil

local function showToast(message)
	if currentToast then
		currentToast:Destroy()
	end

	local toast = Instance.new("Frame")
	toast.Name = "Toast"
	toast.AnchorPoint = Vector2.new(0.5, 0)
	toast.Position = UDim2.new(0.5, 0, 0, TOP_BAR - 24)
	toast.Size = UDim2.new(0, 250, 0, 48)
	toast.BackgroundColor3 = Color3.fromRGB(45, 45, 55)
	toast.BorderSizePixel = 0
	toast.ZIndex = 300
	toast.Parent = gui
	round(toast, 16)
	glass(toast, 0.2, 0.4, 0.85)
	currentToast = toast

	local text = Instance.new("TextLabel")
	text.Position = UDim2.new(0, 14, 0, 0)
	text.Size = UDim2.new(1, -44, 1, 0)
	text.BackgroundTransparency = 1
	text.Text = message
	text.Font = Enum.Font.GothamMedium
	text.TextSize = 14
	text.TextWrapped = true
	text.TextXAlignment = Enum.TextXAlignment.Left
	text.TextColor3 = Color3.fromRGB(255, 255, 255)
	text.ZIndex = 301
	text.Parent = toast

	local closeX = Instance.new("TextButton")
	closeX.AnchorPoint = Vector2.new(1, 0)
	closeX.Position = UDim2.new(1, -6, 0, 6)
	closeX.Size = UDim2.new(0, 22, 0, 22)
	closeX.BackgroundColor3 = Color3.fromRGB(220, 70, 70)
	closeX.Text = "X"
	closeX.Font = Enum.Font.GothamBold
	closeX.TextSize = 12
	closeX.TextColor3 = Color3.fromRGB(255, 255, 255)
	closeX.AutoButtonColor = false
	closeX.ZIndex = 302
	closeX.Parent = toast
	round(closeX, 11)
	liquidClick(closeX, 11)
	closeX.MouseButton1Click:Connect(function()
		toast:Destroy()
	end)

	TweenService:Create(toast, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Position = UDim2.new(0.5, 0, 0, TOP_BAR + 6) }):Play()

	task.delay(3, function()
		if toast.Parent then
			toast:Destroy()
		end
	end)
end
shared.WindowUI_toast = showToast

do
	local DISCORD_LINK = "https://discord.gg/ZNu5Tw5KyS"
	local DISCORD_PNG_B64 = "iVBORw0KGgoAAAANSUhEUgAAAIAAAACACAYAAADDPmHLAAAhN0lEQVR42u19eZhdRbXvb1XVHs7QQ9KZOgmZ5wSZEuYZQUVBVBDEexVUvHKf+Lh6neUijuh9Du+qn6JPLnpFkYAiTiAyBQggCRDIHEKm7k4n6aS7T59p711V6/2xz0maJnOfPt0JZ33f/iDJ2edU1fqt31q1qmoVUJOa1KQmNalJTWpSk5rUpCY1qUlNalKTmtSkJjU5yoWOlIYyM5XaW34MEfEQapsEwOVnqLTtiAVAaVBFqY1MRGZvnxnsgd5XG5hZltsOwA5VQKghqnBLRBbAbqUvWcLJyZPR5PtY4Dg4Np/HfxFRJzOL0mcHo82CiCwzD48ifDQM9fPFotmSz3sbiajQ97Ol/g0pQNAgK333oPS18M2befiwYTjB83Ca4+AkAPMBDAeQLH3kOQBvBdAJANUe0BJgAWAYgAcALCj92QJoA7AkirA0CPTTnZ3qhQkTaNc+GMIOFoAHBQC9lP6ajq9axXWTJmGBUjhbKZwF4ITS4AIANm4xvL3DYM1am1230ejP3JAalk7imRUrcM7cudDV9LvleGQpIE8CFmXzOPV7P873zJginbHNgieMF97E8VL0eqUTwItaY5HWWLRxI56bPZt6DjQmRw0AetE7elt6RwePr6vDha6LswFcCGDcbkCs1bxynS2sXmtMa5t12juMMBE7JIhyeeBdFzuFf/1QIhGG5lrPU3cws9xbnDBA/ZFEZLTmL0qJr33j+4Wdjy82TZ5rmZnZdUQ0eqTgcc1Cz5ohxJwZMjF7huo91q0AHgpDLOrpwUMjRlBLH2ZAtdwEVcHa6bVKz42vq0te6Lp4F4BzAdQBwPqN2i5bbvIr1hjauNnKXV1WaQ0pJZGjAMchEDGI4mbnCjb87i2pcPJEmW9txZxx42JX0KdffftXjtIPNCZ7e69M7wSAW1sxfNw4rHt1k3Vv/FKP01AnXWYGM8BMiCJGpAGtmZUD29QowkkTpZ4zQ+D4eTI1dZIqM0QPgMfCEL/v6ck/NGJEqi8YeCBZgQbQ2ncjeO1arp8wAed6Hi4H8C4AaQB44aVIP7PUFFav086WNivDkJWjBDkuwVEAUXlA46csQgC5PHDScbLzpk8lh1mLW6SkL1eTOqOIb1EK//HV7+Q7n3/JDksmGLaXmoj2PGyByBCikBFpy65L+phxUs+aLsPTTlLJ449VTum1LIDfBwHu2bwZD86YQUFvQxoIVqCBoMbynzMZnp1K4UohcB2AsQDwwstR9MwSE76wXIvt261jmZTrAK5LEGLvCt+bCEHI5k34/a+mo8kTZbBlC6YnEoikxDDHwTQArFxMUgoT2RgmKR0lcGqv+fq+xsNoi2fYmIikJB1ikwY2cgTbA6xwAwSPrtuirzjtmE2tW03jxz+Xs8mE8Kzdf4N7A8JaQhgywgggYjN6lAhPmKvsqQuUc8Kxyi29ssZa3JXL4a76elq9rzEeMgAoN+zuu1lecgnO9318BsB5AOSrm7Re/A8TPfeCpo2btWII5XsEx4nZ9WAU3lekBDI9wEXnqvDjH0m4AFYBGFFyKf4AGX4GQFCK8o+77Y6C/svDWtWlAHOIJF0GA0CIIqAYMACOJk+UesHx0l5wtp9qHg0ACAE8UCzih7feiodvuYVsJUFAlVR+EPCVroubAMwNI+CZJVHx8ac0v/ByJCINz3MJnkeHrfS9NV+QNd+8KRWNGyv9DZuMzvSw3bjZZK1F464uzrRutUJJJLVl29rGGWPZJ0AxIKkUmDJgCaSZWUvJxXFjZYMSJLRBYVyzsI0NqPM96pk62WnwHKunTFaqpc0UPvuVnAIL58BhxcGDIQgZQcCc8KHnzVbRBWc56oxTnDIrrAhDfNXz6LeVAgFVSvla83VS4qcduyw/+mQU/PXhSG/vsAlHkUz4BEEMWxGl9+FrC/geQikhOrvZWAvHaAaIhBQEIQAGg0Bw3Zj9GX0aUhp8KsV/YWh2v2MtYCwDYKskiASFwxpIGgNbDOFKUeE+URzjGEMoFhnGsh0zUhQuOt8R556h/BHDJRmDjypFP6sECKgSyi8W+XLPw8J7/xhkfn1voCKNhO8Lch2A+bXBUcWj2JJPtcxwVMwuRHtY5jXttVz+x310KO4Vidd+pmydzBxTtmYI2hOzDJSI0jwhjAhBYNlRKLz/Cr/47re7wwONK3yH7ukvCKgfyhcAeOtWjGhuxsp16036kzdlZTqtHCktrMWADs7egFCt36vmb72WFSSyuSj43tfSetpkWdi2DfNGj8aOUn7lsMxM9KtdRNzcjB9pgxH/96cF7fvSEcLCmOoOUAzIo/O3yr9nDCCEgedK7wc/KzCAEaNH41slxR+2HsVhWr8kIlMo8IUArrjvz2F+w2aT8j0MKN2/0cVawPcZr27i9H1/CQsAPlCI+AIi0r0yiAMLgFKih9d2cL3v4ydbt5ngrvuKqqFekjZc09JAg8AA6RThfxYWZVu70b7CT9d2cH2sGqZqMIAgIju9CZ8FMOUndwSR1uQeIfsfjnhhAFIwjCH3tl8EAYAp05vw2cN1BeIQrV8AsN3dPAPAp59+TueXvhQl0imqUX8VxdiYBZYui5KLl+gCgE+XdGJLOhowBiAi4vp6/DAMoX5+ZwFJX8kDpUFrMhDxACOZkOL2/8kjiuDU1+NHpXUCGhAAlAO/bJYvAnDh/Q8ExfbtnHBdW/WouCbxzMB1Gds6kLjrvqAbwJuDgK8gInMoAaE4SOUTAF6+nN1UCj/c2Wn13fcHqEtLMqamjEFzBQZIpwT+8NfA29lpreviGzc/yupQAsKDZYA48JturgYw/e77gqhYpISUNcc/2CIEQ2vh/2phUAAw7aaz8LFDCQjFwVj/l78MbmnhJteV39qwyeT+9lgo69KEmvUPjdxAKgk8vChU6zeagpT4WksLN5UCQqoEA4hbbiHb3IwbAIz61cIgYpZuf1fAalLZyaGU0rtzYWABNDQ344ZSQCj6BYASgmxLCzcJgRvWbzLFpct0KpWsZfyGGgskE8DzL2t/3atGC4GPt3QfHAscCCGilO+/AcDwO+8JIiJyatY/VFNEJH9zbxABaGpOHxwLiANZf3f3Hut//kXtJ5O1pM/QjQUIz78cua9sMNHBssD+0CGJiFMpfBzA8F/fExRAomb9Q54FhPzNvUFwsCwg9mP9ZjmzKyU+0LHT8ksrdDqZqPn+I4EFlr6k3Vc3mbwQuKG1lUfsjwXE/nz/9BDvAzBl4f1BIQjJEbUFnyEvRAxryf3z30ICMHz4CHNZiQXkoQDA3s0sXRef785Y/dhTGqkkHfLO15pUX4yJWWDxPyK5s9OGvkuf3ryZEwDM3lhA7IX+JRHx27L6XAAz/r4oCvMFTkhZs/4jRaRk9OTYeeCRKATEjOHDccG+9L3P4CCdVp9iBj34cGgSvqCa7z/S8gKSFi2OFACkUvhYyQ3wfgFQOu9uurp4CoBzlyzT+fbtNhXv7q0N7BEzF2DAcRhbtxlv8XNRAcD5mQzPLtUyEPtjABEjxn4QQOKvDwdGSCm4NvU7Ql2BpD//LQwBJFIpfHhvOu8LAPPoo6yUEu/v6rZ2+UrjJvza1O9IdQO+B7yywaR27rJaCLxzb8Gg6Bv8zT8VZwOY/OiTulAIyKsFf0d2MJjLs3zg0bAIYNrwUTi/r95fFwSmfVwDQDy2OLSuU0v7Huks4HmCljyv42DQs1f0PV4uStZPRGRW7eA6ABduabW6pdUmPLcW/B3pwaDnAhtbjPPqRhMA4uK2tszI0rYx6s0AAgCOSeBsAGMWPRNFYQQlRE37R7oIAWhD8sFHoxyAkU1Nde8oe4jXuYBEwr4XAJ57IYLr1uj/aHEDCU9g2QrtAmDXxWVlggAAsZv+V+2oE0K8ZUub1ZtbjOO5NGTov3d1jaEuQ62tzIBSjB0dJrm5xTKABTt2cF3ZDZTLk2HChMZzAYx+4pkwF0UkB5v+iQAp4lIwxgC69AAEUTr3P5RoVsq4toDWcTvjw5wEKQYfDEIAQUjiyWfCIoDmREKfU3YDuwHg+urNAPDySisdh2iwrL98FDoMCd09jELB6FQKXJ+GrkvBkuCoJ2tsNlcGw+AOLEDI5YHujLFErOvS4LoUdCoJWyjYKJNlBCFBSho0IMQ5AYElL2oNAKmUurz8bwqA5iXsQOBt3RkbbdykHc8VGIzTPkIAWhMKRWunTpbBKSc4+vhjpRw/VnlEVjCDcjmYTS2Gly4zvOjpCNkcvPhoWnXbKyUhm2OkkmzOOFkFp5woMXOakqkUJBEEW8Fbt2m9bgPbRxaFZs164yZ8qRzHVj22ilPDQNs263d1wzQ24IwlS9gBoAkAtnfzjJH1WPHUP7T+5vdzbmO9ENVe+pUyLv02rAHhB6/06MzTXJJiv7WMuX27Kd79h5AfeSLykwkpgIE/pVSuFtKTY3PafFX84JWON65Zlcu+7kvCJ58Ng1/eHapt2zmRTlU/uyoF0N1j+TM3JKOzTnWoI4NjRzbQGgEADT5OZYZ6aWVkhRCi2gVk44pfzDOnifA/v5yy55zhOlJAWYvdlUZ6P6W/pzGjZOIT1yX8//1Rv5gvmAJDDCjNliuDFIrWXn+Na79wY8If16yUtaB9tbNkSO6Zp7h13/1KUpxykiwUigKyyq6LAQgh6B/P6zwznIYE3rp7Gui6OIcIWLPOCMepLjqFAPIFwtxZMrr50wnRNFz45QMnQsRP78i6HCMIAVgGjIU470zX/+wNiWyxaML+FT05sBSLlj9xnWcvfrPnWAtpef/tLCu6dIzL+8KNycRZp1LY2W1ZSaqqG3BdwisbjEMEdhycBQBi+XJ2AZza1Q27dZuVrkNVrbUTRoThjRx+8caETPhCGRszwkGBpzRTMAbitAXOyOuv8U02p1kOwMCWXdQV7/Ty553pKW1KiqeDf9/auFLa9dcmMXuG1LkCVy2IZQYcBezosGrbDkQAFrS2clKMGRNMBTB15Vod5gssq0lNRIQwtPb6axMmnRbSGBwWNUoZW9hF57nuguOdXC5X2YEVBBSKhGmTqHD1e3zf2sNrpxAEMOB7cD9xXUI4im1V2ZYYQcjuKxs0ARjlecFEUV/vnQ3Ae2mFDoiEQJU2fsb1fhknn6jMScepeFBl/9gEgPzg+zypFOvDqJZygKmU4Wv/yZflFOrhxhpxtS9gwngp33y2a3J5VC8eIIBI0MsrogCAn0p55wjHwcnMwMYtRipV3fQvs7WXXOSCuf9hpxBx7DJhnPROPFaF+QIqwgJEQDEkTJ+ignkzlWTu//eWg8m3nO8YZwDAur98gFLAhhYrmAHfxwIBYL42MFu3WeVU6QKZsu8fO1roWdNVCZmV8XMAxDlnOsIYYyvxnUIAQWD43NOVAiArYSCiVPt7/Fgpp0wUQRBWL1voKMK2bVYaAwNgvgAwp6VV654eVkpWZ/mXCAhDxuwZyrouFNvKDEDZMufMkE5jA0Hr/mffjCGkkoS5sxX6Q/2vs8Y4iHTeNM8RxcByNYJBZkDFU265qUVrAHMEANW6lUlrltWq9EVEMNryMeOEAVDRtDMDSKeEaWwQBWOp30C1FkgmSY9sKqWAKmypUycJFoKrduKOBCOMWG7aYjUAJQBwa7shy0TVSgAxM5QCJhwjZCUHtexblYI7ZqRIRZHpPwNYoKlRRJ4nKloFsdyuYY2UkJKqXHpWUGu7FQDimyi2tFquaiMYIEGUTMiBquvPltn0txg6ERBpi6ZhIikFXOZKMgCXp5gFAFG1goByENu6NQ5mhNaItndYq2T11/8HsM8kBclK8CoBA7TQRGWFOADLao15HAcQdnVaqQ20CEIrOztZSVlNxROMYd61y+R6Re8VG1YL6FzBhkL0D9TxKppA+w6b1wbhQFQJjzQEQLKa1iclsKuTRRBYKTp2ci6bZytlFTeAxidY0dJmZaXRTQREIbh9GxtH9T+0lgLoylg3mzUVJazyWG9usbkoYkuiei4gTmuz3bGT8yKT5XQYwalmrd84UCNav9EQgIpNgcqD2tquTSbLnuznhQ57pk3AxhYOuYI3npTQZF/ZoJWUQnAVGYCIEUZwerKcFrs6bY4HYYOC5xLWrjcy02N1pdxA+TteWm6QzzOJShxqIQYzqSUvaEtUmckaM0ACCELLq9cZxx2E/Zdsgc4uzoq2dlbacFW3K5UPL27vsPLpJVqX59uVGFRjYJ56VivflxU50WwtkPAJzyyN3HzBRpWIA6yNY5Vly3XU0mal51T/BhJtGC1t1hHGWI+o+rvVrAUSCUF//XvoBCEi6uflS9YyBAHPLI3CVa8YSniVYxXHAba2s/P3x3XQX7DynnLO+r6/RnCcwTl8S0Rk2bpi/QbeoZQYlGtQfI+w7lUj/vhAYASBD7fyqLUMIQiFgi3e8ZsikgkpbQU7ZC2jLi3Ewj8W/V2dNhDy8EFgSkvJjzwRRi+t0O5g1F2KYzCB9RtshwgiHjZYlb+MYTQ2SPHr3xWdlWu1VgqI960eqt8nEIF/+suAt+3ghOtUdm9gHDkzsllyvndbwRBgyquPh9bfOKjc3GqKt98ZOOmUFINXap8RhmgUQghnMI//x2lhIb/9XwW1fqO2Su3e83dApRize+uV/fmvirmHn4j8+joxIDWMyzV5ly03ydt+WSAAury2fyCwldsqJdDWbrtv+kY+DCOhBvrauQPoHySEI7SxFjSYAIi3KuUKoP+4tWAXPR3lhIgtjEtWUwZE74coHtBiAPPjOwrm938Jk/V1gswA3ltkDFCXJvz5bxHdfGu+0J2xWso9i0amTxvLbS+1lZev0sEXv57zcgWqd5xBvmeBAG2spav/JdPBLJuYNQ/mGZbymYAgtPa0+U7+iksdOWWScrH38mYcBFY/+7y299wfyo1brIotvzojKiWQLwgMa7Dh5Zd65qxTlEynhYO9Lz7w1m0m/MMDofn7Y9oVkpSjeJDPXTITKSKyHXTlR7ozQsg6ZnvI140MxPSEiBDv5rHhm2Y7ds4sYaZOlNLz4DFAnV02WLHaRstWaNnWbj1HkfA9VL2EXa9DLDxqBEUnHqdo2iQZjG0WaQLYWtgNm2247lXjLF0WoScLVZcW2NuNpoOBACJB1poeuuq6TBEgbyiVgBUCYCYUi0AYGVaKUF6stoaZISi+fbxSl1AfPmAFAaEmFIsWzMyOIiqt7pOOmKUUlEhQfNPXUDptTQRmW1QA1FCr/xvTIyPhA8mkiDeM8J4JbDl4HOzj68yAYUBJRl2aQBDEzCjdQg1KxmcsreWhV2Qz3ojpqHgpcmieu7YMwLw+esXQG8sSC/GQbeO+MCCGqvJrUiV3y8y1OiBvUCGKt4SZGgu8MbUPhhYEiohqAHjD6R8EgCJhLAoxAGoF4d44Eod/lpEXI5rI05pRI4E3EvsTRaHB+LGiQYxoUukoskANAm8osZaRTEpPGWMHRfW9S6m9UesRlvdCDlY201hjhbXoqnYQGK+lE3qyzNlsvAQxFMqpVQv48RZ8QjYHZHNcKilX/YYQsEsc00zCVhF+QgDZHOA6HF73Aa/n7Rc6GsxRpoeh9Z4agEcTFgh7yshoTcj0MJhteNnFTvSv13qh48DkcgdfbaQSILSWMXWyTKuGBlkf6QipJB3ybpzD+eEwAo6dLcxHP+DzhPGyHgBf+jajn3xWhw89Fumt261HIOn78e6ZI9lFCIo3qkYaCHIAE5sxI6h44bmeOus0hdEjpQOApk+V0U/uCOzGLewoOfCrhfFGFoYj4alpkyn0XHA+T14ywaVqnAMIgNDymad40YTx8blAbUBjRknn8kskv/sdnvvs81G06CkdrFxj1K4u4yglyXPjLVmD6S8PNa4xhlAIgTC0dnij0POPk/ot5yeS82YhJXoVjpISmDJRiTNONtG6V0PHkQO7lCAlkM8TXJeLs6ZLJmbObmlD6vs/zhZXv2K8xob4kOBAblULQ7bHzVPhle907czpykd8RhFCYJUQaATQHGng6ec0Hn8qzK5aZ1Q2xy4RCdclOAoob6ca7OXg8mMtIdJx3QNmtvV1Ipx0jCieeYpyzz/bTboOAGADgKIxmF06iqdXrtHRPfeHcunLWqYSQg7UARFBcYO7ug3PmqaKN16fShwzFnkKQz7dcXA7gJm3/7qY+9ODoSeEUL7PA7K3rjQPRb7AUIr1GSc70WUXOzR5gnIAbIwiPGGtzXqemALgdACNuTzwwktR8ZklUbB+Ezs7OowbhCyFEOQoguOUy7Ttoc++/+2Pkvv+lzkupaNNrHBrLXsumZFNQk+ZLMNTTlT+Scc7bioBAMgBeCoIsFkIKMfB2QAmrFqnC7/7U2SXvqiTDDjJxMBVO423zhGs4eiSt6jg2qsTaQBroggfIgDo6OD6piZ8F8CHX14Z8W2/CIJNLdavr4t3sAyEDy5v+sjlGb4HPf94VXz7hSo1Z6ZDANoBLMoX8ajnIC0lrgJwPErbwza1MFauiYorVuuopc2qtm2WggCOtSyIBAkBOA5BEENKUQJGvHW8BIv9hGtxgEREYCZobUEkEEa2tAHUshBkEx7pxkaKpk4SYt4spebOct0J4/fMsAC8aAz+GEVQvo83ATgVwKhVaw1+9+egZ8mL2gOEm0xgQMcYIGR6LE88RhSvv8Z3585SEsDPd+7EJ0eMoAyV7goyABAEfJXr4rsAmv/718X8Hx4IHSGEk0zw7oqdAwkEQaxPfJOyF5ztqNNPdgSACMD7iWhhTw/P9TxcWLKg+QCOKX/Hth2Wt++w/OpmW9y6jU1bu3Z27kKUy9lENs9RFLEriIQ2sNYyEdG+7ky2QhArCWEZ1nEQ1aXJkZKyzaPIGTtG8tgxJCdPEF7zaIdGjnjN61sALIkiLAoCPFRXRyuiiC9XCndaC3fR02H00OM6Wr3WuMZCpZI0YIovF6nMFwhsbXDpW93o2qv9NICtYYhPeh7dVeqvLO+uoVKG0O7YwWNHjMB3AFy1+hVt7vhNEK5Yrf1kQpLjDJxbKKM1n2dYtrZpuCxe9S43uuhct0FrXO44dG/5s0uWcHLatGheMu2c7kgcV7KuZgANfb+3dasJuzNwlSPR0hru7MqwYIu05deeySeQJYlsYx3ZY8a7w7W2qE9zNH6sdPbS3G4AWwGsigwWRQGeWrUKK+bPp3z5A0HAV7su7lx4f9B1/4Oh29XNniPj2U0ljsLtj+6jiJDLWztvtix+6GrPmTFVOQB+29GR/+TIkam20t2BTESsSj6ZYxywIqI2AO/L5/X9s6ap79x6k2p+8JEw+s3vAruri71UUkCIyiO3vA0smQSklGJru0kISRZAGIbYVGq0AmCIKA/gH6UHN9/M4qOfwvA6RHM8z5kqJSbIGBiN45rljHHNSAHgGVPcpv1hEEBj6f87S2FTDsBaAEZbPKs11kcB1rdne1bdeVvdzltuIduHQcp1BHWxiDYAQTIh3F2dSI4YJqB1HFwPFJNaS8j0WAxrRPDh9/t00Xluci9Wr4hIv9bpvbYTu9lg69aeUWPGpL8E4GNBCOf2O4vZx56KvCCAk0oNDIURAUFImDiOur77tVQjgF8Q0TW9XVWpjaVia+Dy3+9NFm/mxDiGby142LBouvScNHRcL6+3aB3DywRRtrPTWScEiAjFCROosK/vLimcSkGFLd/IVW4rM/8CwAdu/FK20NKKhOdVfrx231mQY3geovPOcArXvt+v91xEAG5rb89+tbm5bntvq3991LOPzpUHNpfjU5JJfB3ABZu2GNxxV5BZtlwnLZNKJSubrBECyObZfPumlJ05XfZsy2LO6DS2l0G5j7ZSLyvuHenxvt45WOl11aro9b22F3Pu6x3OZDC9vh7Ln12qi1/9Tj7R2CBUpc4ulHMJuTwgiPXxx6qea67yGiaMlwLAI/k8vpBK0bN9dbn3sHffnScAoleQ+CHXxecATF+xWvO9fwqD51/WDphkJYKacuCy4ASR/cKNybQx+JJS9PX9deAgFEh9aP6gPFKvKSsf5u9KIjLGmG8IIT5/87dy2WUrbDqVRL/HKL6lhAFic+I8Fb7nUtebO1MJAOvCELd6Ht3ei6Hs/vpAh2IFRGR37eKGhgb8mxC4HsColWss7rm/WHxhuVZgoXwfhx0jEBGiyAY/+T/1qmk4NixcgblXzIXeG3UNdSm70nU7kZ7ehBfb2s24T3wuR64nnMNJ9pR9fLEIAFafcKyK3nOJl5g7SwLAdmvx4+5ufG/4cOrura+DWac4ZFQDQHt7z+iRI9PXl4GwfLXm3/8p7Hl5pU4EETkJn6DUwU8fpQS6MsxXXuZ1/fMV3rAwxHs9jxb2x/qHAAgkEZlikS/3PCz85W+D7ML7g1RDPdHBzKbK07n4BBLDdxHOnSMLl7/DTc+ZqWRZ8Tt2ZH88ZkzdtgPRfb8B0AvZshxJ9gVC+3bgvr8Us089G8muDPuuS+S7VCoMtW90ByFh9EjkfvDNdEoILCSi9x7Jyi/Lo4+yOu880sy80BhcfsPns4XtHUh4zt7T7eXTRsyEYsgIQ9iGehTPPMXRl13s148ZBexD8eUZ0iHRC/WT4noBgUePHInrhcBVAGYWisDDi8LiY09G/Mom41pDMpkQUNLG0Zndk48TgpDLGf2tL6fNzKkys359dt7UqemOg6WxIc4CAgB3dWFSYyNeevFljZtuzfkN9XJ3QEiIVw1jFwgUihZSQk+ZKMPzz3TovLPcRJwxxBprcVclFN9vAOwLCMuXszt9Ov7JdfERAKcBwIrVkX3kCZN77gUtOjPsS4L0fIKSDCmBzi7Gey5xs9dc5afD0Fzpeeruo8H6+7qCMOT/5Tj44Q9+Vuj622NRw7BGImPiexGLAUMba8aMlNEJx0pz7hnKnzvLKSerng5D/L916/CrefMorITiKwaAfc0YAKA7z6fXJ3AtgEsBjMoXgKUvRsFTz2m9crVR3RnrRJrE5AnU+aNvp4cBuIeIruibrDhKQKCISLMx9wRavPvfvtRT3LgFCUdaW98gw3kzpTltvhSnLXATTpx73A7g/kwB/92QpMV9cg92yAbFzEzMLHtPv3p6eFQQ8HXM/DQza2bmQpH58cVB+I3v5Xra2pmZ+blNXTys77tHEQAEM1NbG49k5h1rXtH6K/+Z61y0OAzyBS6LZuaHgoCvbW/n0fsb0yOp06/JuXd0FOdozf/OzIvLYGDm55h5WJ/EC45GEABAGPLJzLyrl9IXh5r/PZPh2X1dx1ExHvtCcCbDs8KQP96a4RFHu/L7UDjCkOeHIX8qk+FZexkrdTSyYG9WeF0Hj9oO7z+93FfpVTcAGgIDISoRzR6hIBClgK52QrsmNalJTWpSk5rUpCY1qUlNalKTmtSkJjWpSU1qMlDy/wEetWmjGOiUtAAAAABJRU5ErkJggg=="

	local function b64decode(data)
		local chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
		local lookup = {}
		for i = 1, #chars do lookup[string.byte(chars, i)] = i - 1 end
		local out, n, buf, bits = {}, 0, 0, 0
		for i = 1, #data do
			local v = lookup[string.byte(data, i)]
			if v then
				buf = buf * 64 + v
				bits = bits + 6
				if bits >= 8 then
					bits = bits - 8
					local div = 2 ^ bits
					local byte = math.floor(buf / div)
					buf = buf % div
					n = n + 1
					out[n] = string.char(byte)
				end
			end
		end
		return table.concat(out)
	end

	local function loadDiscordImage()
		if type(writefile) ~= "function" or type(getcustomasset) ~= "function" then return nil end
		local ok, asset = pcall(function()
			local iconPath = shared.WindowUI_path("WindowUI_discord_icon2.png")
			writefile(iconPath, b64decode(DISCORD_PNG_B64))
			return getcustomasset(iconPath)
		end)
		if ok and type(asset) == "string" and asset ~= "" then return asset end
		return nil
	end

	local dcBtn = Instance.new("TextButton")
	dcBtn.Name = "DiscordButton"
	dcBtn.Size = UDim2.new(0, 28, 0, 28)
	dcBtn.Position = UDim2.new(0, 16 + title.TextBounds.X + 12, 0, 3)
	dcBtn.BackgroundTransparency = 1
	dcBtn.Text = ""
	dcBtn.AutoButtonColor = true
	dcBtn.ZIndex = 5
	dcBtn.Parent = titleBar
	round(dcBtn, 14)
	liquidClick(dcBtn, 14, true)

	title:GetPropertyChangedSignal("TextBounds"):Connect(function()
		dcBtn.Position = UDim2.new(0, 16 + title.TextBounds.X + 12, 0, 3)
	end)

	local function fillIcon(dcBtn)
		local dcAsset = loadDiscordImage()
		if dcAsset then
			local img = Instance.new("ImageLabel")
			img.AnchorPoint = Vector2.new(0.5, 0.5)
			img.Position = UDim2.new(0.5, 0, 0.5, 0)
			img.Size = UDim2.new(1, 0, 1, 0)
			img.BackgroundTransparency = 1
			img.Image = dcAsset
			img.ZIndex = 6
			img.Active = false
			img.Parent = dcBtn
		else
			local disc = Instance.new("Frame")
			disc.Size = UDim2.new(1, 0, 1, 0)
			disc.BackgroundColor3 = Color3.fromRGB(88, 101, 242)
			disc.BorderSizePixel = 0
			disc.ZIndex = 5
			disc.Active = false
			disc.Parent = dcBtn
			local dc = Instance.new("UICorner")
			dc.CornerRadius = UDim.new(1, 0)
			dc.Parent = disc
			local body = Instance.new("Frame")
			body.AnchorPoint = Vector2.new(0.5, 0.5)
			body.Position = UDim2.new(0.5, 0, 0.5, 1)
			body.Size = UDim2.new(0, 18, 0, 13)
			body.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
			body.BorderSizePixel = 0
			body.ZIndex = 6
			body.Active = false
			body.Parent = dcBtn
			local bc = Instance.new("UICorner")
			bc.CornerRadius = UDim.new(0, 6)
			bc.Parent = body

			for _, x in ipairs({ 0.3, 0.7 }) do
				local eye = Instance.new("Frame")
				eye.AnchorPoint = Vector2.new(0.5, 0.5)
				eye.Position = UDim2.new(x, 0, 0.55, 0)
				eye.Size = UDim2.new(0, 4, 0, 5)
				eye.BackgroundColor3 = Color3.fromRGB(88, 101, 242)
				eye.BorderSizePixel = 0
				eye.ZIndex = 7
				eye.Active = false
				eye.Parent = body
				local ec = Instance.new("UICorner")
				ec.CornerRadius = UDim.new(1, 0)
				ec.Parent = eye
			end
		end

	end
	fillIcon(dcBtn)

	local function copyToClipboard(text)
		local fn = (type(setclipboard) == "function" and setclipboard)
			or (type(toclipboard) == "function" and toclipboard)
			or (type(set_clipboard) == "function" and set_clipboard)
			or (type(Clipboard) == "table" and type(Clipboard.set) == "function" and Clipboard.set)
			or (type(syn) == "table" and type(syn.write_clipboard) == "function" and syn.write_clipboard)
		if not fn then return false end
		return (pcall(fn, text))
	end

	local function copyDiscordLink()
		if copyToClipboard(DISCORD_LINK) then
			showToast("Discord server link copied")
		else
			showToast("Copy failed: this executor does not support the clipboard")
		end
	end

	dcBtn.MouseButton1Click:Connect(copyDiscordLink)

	local tip = Instance.new("TextLabel")
	tip.Size = UDim2.new(1, 0, 0, 24)
	tip.BackgroundTransparency = 1
	tip.Text = "Join the group for updates"
	tip.Font = Enum.Font.GothamBold
	tip.TextSize = 16
	tip.TextColor3 = Color3.fromRGB(255, 255, 255)
	tip.TextXAlignment = Enum.TextXAlignment.Left
	tip.LayoutOrder = 1
	tip.Parent = noticePage

	local row = Instance.new("Frame")
	row.Size = UDim2.new(1, 0, 0, 36)
	row.BackgroundTransparency = 1
	row.LayoutOrder = 2
	row.Parent = noticePage

	local rowIcon = Instance.new("TextButton")
	rowIcon.Size = UDim2.new(0, 34, 0, 34)
	rowIcon.Position = UDim2.new(0, 0, 0, 1)
	rowIcon.BackgroundTransparency = 1
	rowIcon.Text = ""
	rowIcon.AutoButtonColor = false
	rowIcon.Parent = row
	fillIcon(rowIcon)

	local rowLink = Instance.new("TextButton")
	rowLink.Size = UDim2.new(1, -44, 0, 34)
	rowLink.Position = UDim2.new(0, 44, 0, 1)
	rowLink.BackgroundTransparency = 1
	rowLink.RichText = true
	rowLink.Text = "<u>" .. DISCORD_LINK .. "</u>"
	rowLink.Font = Enum.Font.GothamMedium
	rowLink.TextSize = 15
	rowLink.TextColor3 = Color3.fromRGB(125, 145, 255)
	rowLink.TextXAlignment = Enum.TextXAlignment.Left
	rowLink.AutoButtonColor = false
	rowLink.Parent = row

	onClick(rowIcon, copyDiscordLink)
	onClick(rowLink, copyDiscordLink)
end

local deltaHidden = false
local hideDeltaBtn
hideDeltaBtn = addButton(settingsPage, "Hide Delta", function()
	if deltaHidden then
		showToast("Already hidden; cannot hide it again")
		return
	end

	askConfirm("Are you sure you want to hide the Delta icon?", function()
		task.spawn(function()
			local ok, result = pcall(hideDelta)
			if not ok then
				hideDeltaBtn.Text = "Hide Delta (Failed)"
				warn("[WindowUI] Hide Delta failed: " .. tostring(result))
			elseif result == nil then
				hideDeltaBtn.Text = "Hide Delta (Not Delta)"
			elseif result > 0 then
				deltaHidden = true
				hideDeltaBtn.Text = "Hide Delta (Hidden)"
			else
				hideDeltaBtn.Text = "Hide Delta (Icon Not Found)"
			end
		end)
	end)
end)

local FPS_BOOST_SOURCE = [=====[

local sleep = (task and task.wait) or wait
local spawnFn = (task and task.spawn) or spawn or function(f) f() end

local OPAQUE_VALUE = 0
local DEFAULT_TRANSPARENCY_VALUE = 1

local Defaults = {
    Profile = "A",
    WorkBudgetMs = 3,

    GraphicsLevel = 1,
    MeshOptimize = true,
    DisableShadows = true,
    PartCastShadow = false,
    DisableEffects = true,
    DisableHighlights = true,
    PostEffects = 2,
    RemoveTextures = true,
    SmoothMaterials = false,
    LowWater = true,
    RemoveGrass = true,
    DisableAllLights = true,
    GraySky = true,
    GraySkyFFlag = true,
    Disable3DRendering = false,

    StripOtherAccessories = true,
    LocalCharEffects = true,
    ReduceAnimations = true,
    AnimFreezeDistance = 0,
    AnimInterval = 1.0,
    AnimBudgetMs = 0.5,

    MapMode = "hide",
    MapTranslucency = 0.85,
    HideNPCs = true,
    HideOtherPlayers = true,
    HideLocalCharacter = true,

    TuneStreaming = false,
    StreamingRadius = 512,
    ModelLOD = false,

    HideChat = true,
    HidePlayerList = true,
    HideEmotes = true,

    MasterVolume = 0,
    AutoTranslation = false,
    ExperienceLanguage = "en",
    ChatTranslation = false,
    FriendNotifications = false,
    OpaqueBackground = true,
    PerformanceStats = false,
    Haptics = false,
    ReduceMotion = true,
    HideNames = true,
    HideMyBadges = true,
    ExtraGameSettings = {},

    BloxFruits = "auto",
    BF_AllyVFX = false,
    BF_CameraShake = false,
    BF_DamageCounter = true,
    BF_ReduceMotion = true,
    BF_FastMode = true,
    BF_RowNames = {},
    BF_Debug = false,
    BF_SkillVFX = "full",
    BF_VFXKeepNames = { "Locations", "CannonBall" },
    BF_GameOptimizer = true,
    BF_PreOptimizeUnloaded = true,

    OptimizeNewObjects = true,
    Notify = true,
    PrintReport = true,
}

local env = (getgenv and getgenv()) or _G
if env.__FpsBoostCleanup then
    pcall(env.__FpsBoostCleanup)
end
local alive = true
local conns = {}
env.__FpsBoostCleanup = function()
    alive = false
    for _, c in ipairs(conns) do
        pcall(function() c:Disconnect() end)
    end
end

local User = (getgenv and getgenv().FpsBoostConfig) or {}
if type(User) ~= "table" then User = {} end
local C = {}
for k, v in pairs(Defaults) do
    if User[k] ~= nil then
        C[k] = User[k]
    else
        C[k] = v
    end
end
if type(C.ExtraGameSettings) ~= "table" then C.ExtraGameSettings = {} end
if type(C.BF_RowNames) ~= "table" then C.BF_RowNames = {} end
if type(C.BF_VFXKeepNames) ~= "table" then C.BF_VFXKeepNames = {} end

local vfxMode = string.lower(tostring(C.BF_SkillVFX or "off"))
if vfxMode ~= "light" and vfxMode ~= "full" then vfxMode = "off" end
local vfxKeep = {}
for _, name in ipairs(C.BF_VFXKeepNames) do
    vfxKeep[tostring(name)] = true
end

local postLevel = tonumber(C.PostEffects) or 0
local mapMode = string.lower(tostring(C.MapMode or "off"))
if mapMode ~= "hide" and mapMode ~= "translucent" then mapMode = "off" end
local mapTranslucency = tonumber(C.MapTranslucency) or 0.85
if mapTranslucency < 0 then mapTranslucency = 0 elseif mapTranslucency > 1 then mapTranslucency = 1 end
local hideAny = (mapMode ~= "off") or C.HideNPCs == true
    or C.HideOtherPlayers == true or C.HideLocalCharacter == true

local Workspace = game:GetService("Workspace")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local StarterGui = game:GetService("StarterGui")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local LocalPlayer = Players.LocalPlayer
local Terrain = Workspace:FindFirstChildOfClass("Terrain")

local GameSettings
pcall(function() GameSettings = UserSettings():GetService("UserGameSettings") end)

local GRAY = Color3.fromRGB(128, 128, 128)

local lastDt = 1 / 60

local function scaledBudget(ms, minSeconds)
    local full = (tonumber(ms) or 1) / 1000
    local b
    if lastDt < 0.021 then
        b = full
    elseif lastDt < 0.034 then
        b = full / 3
    else
        b = minSeconds
    end
    if b < minSeconds then b = minSeconds end
    return b
end

local worldOrigin = nil

local function report(label, ok, detail)
    if not C.PrintReport then return end
    print("[FpsBoost] " .. (ok and "[Success] " or "[Skipped] ") .. label .. (detail and ("：" .. detail) or ""))
end

local function safeCall(label, f, ...)
    local ok, err = pcall(f, ...)
    if not ok then
        print("[FpsBoost] " .. label .. "  error: " .. tostring(err))
    end
end

local function normalize(s)
    return (tostring(s):lower():gsub("[^%w]", ""))
end

local function setGameSetting(label, propNames, value)
    if not GameSettings then
        report(label, false, "Cannot access UserGameSettings")
        return
    end
    for _, name in ipairs(propNames) do
        local ok = pcall(function() GameSettings[name] = value end)
        if ok then
            report(label, true, name .. " = " .. tostring(value))
            return
        end
    end
    report(label, false, "No writable properties (" .. table.concat(propNames, "/") .. "); different versions/executors may not expose these properties")
end

local function applyRobloxSettings()
    if C.MasterVolume ~= "keep" then
        local v = tonumber(C.MasterVolume)
        if v then
            if v < 0 then v = 0 elseif v > 1 then v = 1 end
            setGameSetting("Volume", { "MasterVolume" }, v)
        end
    end
    if C.PerformanceStats ~= "keep" then
        setGameSetting("Performance Stats", { "PerformanceStatsVisible" }, C.PerformanceStats == true)
    end
    if C.Haptics ~= "keep" then
        setGameSetting("Haptics", { "HapticStrength" }, (C.Haptics == true) and 1 or 0)
    end
    if C.ReduceMotion ~= "keep" then
        setGameSetting("Reduce Motion", { "ReducedMotion" }, C.ReduceMotion == true)
    end
    if C.OpaqueBackground ~= "keep" then
        setGameSetting("Background Transparency", { "PreferredTransparency" },
            (C.OpaqueBackground == true) and OPAQUE_VALUE or DEFAULT_TRANSPARENCY_VALUE)
    end
    if C.ChatTranslation ~= "keep" then
        setGameSetting("Automatic Chat Translation", { "ChatTranslationEnabled" }, C.ChatTranslation == true)
    end
    if C.AutoTranslation ~= "keep" then
        report("Auto Translate", false, "No known script interface; configure this in Roblox Settings or add the property name to ExtraGameSettings")
    end
    if C.ExperienceLanguage ~= "keep" then
        report("Experience Language", false, "No known script interface; configure this in Roblox Settings or add the property name to ExtraGameSettings")
    end
    for name, value in pairs(C.ExtraGameSettings) do
        setGameSetting("Custom Setting " .. tostring(name), { tostring(name) }, value)
    end
end

local function applyGlobalSettings()
    if C.GraphicsLevel ~= "keep" then
        local lvl = math.floor(tonumber(C.GraphicsLevel) or 1)
        if lvl < 1 then lvl = 1 elseif lvl > 10 then lvl = 10 end
        local okR = pcall(function()
            settings().Rendering.QualityLevel = Enum.QualityLevel["Level" .. string.format("%02d", lvl)]
        end)
        local okS = pcall(function()
            GameSettings.SavedQualityLevel = Enum.SavedQualitySetting["QualityLevel" .. lvl]
        end)
        local okG = pcall(function() GameSettings.GraphicsQualityLevel = lvl end)
        report("Graphics Quality", okR or okS or okG, "Level " .. lvl)
    end

    if C.MeshOptimize then
        local ok = pcall(function()
            settings().Rendering.MeshPartDetailLevel = Enum.MeshPartDetailLevel.Level04
        end)
        report("Mesh Detail", ok, ok and "Lowest" or nil)
    end

    if postLevel >= 1 then
        pcall(function() Lighting.EnvironmentDiffuseScale = 0 end)
        pcall(function() Lighting.EnvironmentSpecularScale = 0 end)
    end
    if postLevel >= 2 then
        pcall(function() SoundService.AmbientReverb = Enum.ReverbType.NoReverb end)
        if sethiddenproperty then
            pcall(sethiddenproperty, Lighting, "Technology", Enum.Technology.Compatibility)
        end
    end

    if C.DisableShadows then
        pcall(function() Lighting.GlobalShadows = false end)
        pcall(function() Lighting.ShadowSoftness = 0 end)
    end
    if C.SmoothMaterials then
        pcall(function() game:GetService("MaterialService").Use2022Materials = false end)
    end
    if C.DisableEffects then
        pcall(function() Workspace.GlobalWind = Vector3.new(0, 0, 0) end)
    end

    if Terrain then
        if C.LowWater then
            pcall(function() Terrain.WaterWaveSize = 0 end)
            pcall(function() Terrain.WaterWaveSpeed = 0 end)
            pcall(function() Terrain.WaterReflectance = 0 end)
            pcall(function() Terrain.WaterTransparency = 0 end)
        end
        if C.RemoveGrass then
            if sethiddenproperty then
                local ok = pcall(sethiddenproperty, Terrain, "Decoration", false)
                report("Remove terrain grass", ok)
            else
                report("Remove terrain grass", false, "Executor does not provide sethiddenproperty")
            end
        end
        if C.DisableEffects or postLevel >= 2 or C.GraySky then
            local clouds = Terrain:FindFirstChildOfClass("Clouds")
            if clouds then
                pcall(function() clouds.Enabled = false end)
            end
        end
    end

    if C.Disable3DRendering then
        local ok = pcall(function() RunService:Set3dRenderingEnabled(false) end)
        report("Disable 3D Rendering", ok)
    end

    if C.HideChat then
        pcall(function() StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Chat, false) end)
    end
    if C.HidePlayerList then
        pcall(function() StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, false) end)
    end
    if C.HideEmotes then
        pcall(function() StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.EmotesMenu, false) end)
    end
end

local function tuneStreaming()
    if C.ModelLOD then
        local ok = pcall(function() Workspace.LevelOfDetail = Enum.ModelLevelOfDetail.StreamingMesh end)
        report("workspace.LevelOfDetail", ok, ok and "StreamingMesh" or nil)
    end

    if not C.TuneStreaming then return end
    local okEnabled, enabled = pcall(function() return Workspace.StreamingEnabled end)
    if not (okEnabled and enabled == true) then
        report("Streaming Radius", false, "StreamingEnabled is disabled in this game")
        return
    end

    local desired = tonumber(C.StreamingRadius) or 512
    local okMin, minRadius = pcall(function() return Workspace.StreamingMinRadius end)
    if okMin and type(minRadius) == "number" and desired < minRadius then
        desired = minRadius
    end
    local okCur, current = pcall(function() return Workspace.StreamingTargetRadius end)
    if okCur and type(current) == "number" and current > desired then
        local ok = pcall(function() Workspace.StreamingTargetRadius = desired end)
        report("Streaming Radius", ok, current .. " -> " .. desired)
    end
end

local function grayifySky(v)
    v.SkyboxBk = ""
    v.SkyboxDn = ""
    v.SkyboxFt = ""
    v.SkyboxLf = ""
    v.SkyboxRt = ""
    v.SkyboxUp = ""
    v.StarCount = 0
    v.CelestialBodiesShown = false
end

local function flattenAtmosphere(v)
    v.Density = 0
    v.Haze = 0
    v.Glare = 0
end

local function applyGraySky()
    if C.GraySky then
        if not Lighting:FindFirstChildOfClass("Sky") then
            pcall(function()
                local s = Instance.new("Sky")
                s.Name = "FpsBoostBlankSky"
                grayifySky(s)
                s.Parent = Lighting
            end)
        end
        pcall(function() Lighting.FogColor = GRAY end)
        report("Gray Sky (No FFlag)", true, "Applied: cleared skybox, flattened atmosphere, and set fog to gray; check the actual scene")
    end

    if C.GraySkyFFlag then
        if setfflag then
            local ok1 = pcall(setfflag, "FFlagDebugSkyGray", "True")
            local ok2 = pcall(setfflag, "DebugSkyGray", "True")
            report("Gray Sky (FFlag)", ok1 or ok2, "Wrote FFlagDebugSkyGray; changes made while running often require rejoining")
        else
            report("Gray Sky (FFlag)", false, "Executor does not provide setfflag; use the executor's built-in FFlag settings")
        end
    end
end

local function optimizeLightingObject(v)
    if v:IsA("Sky") then
        if C.GraySky then grayifySky(v) end
    elseif v:IsA("Atmosphere") then
        if C.GraySky or postLevel >= 2 then flattenAtmosphere(v) end
    elseif v:IsA("PostEffect") then
        if postLevel >= 2 then
            v.Enabled = false
        elseif postLevel >= 1 and (v:IsA("BlurEffect") or v:IsA("BloomEffect")
                or v:IsA("DepthOfFieldEffect") or v:IsA("SunRaysEffect")) then
            v.Enabled = false
        end
    end
end

local animList = {}
local animSet = setmetatable({}, { __mode = "k" })
local frozenSpeed = setmetatable({}, { __mode = "k" })

local function findRootPart(model)
    return model.PrimaryPart or model:FindFirstChild("HumanoidRootPart")
end

local function registerAnimator(a)
    if animSet[a] then return end
    if not a:IsDescendantOf(Workspace) then return end
    local holder = a.Parent and a.Parent.Parent
    if not holder or holder == Workspace then return end
    local localChar = LocalPlayer and LocalPlayer.Character
    if localChar and (holder == localChar or holder:IsDescendantOf(localChar)) then return end

    local rec = { a = a, holder = holder, frozen = nil }
    if holder:IsA("Model") then
        rec.isModel = true
        rec.root = findRootPart(holder)
    elseif holder:IsA("BasePart") then
        rec.root = holder
    else
        return
    end
    animSet[a] = true
    animList[#animList + 1] = rec
end

local function setTracksFrozen(a, freeze)
    for _, track in ipairs(a:GetPlayingAnimationTracks()) do
        if freeze then
            local speed = track.Speed
            if speed ~= 0 then
                frozenSpeed[track] = speed
                track:AdjustSpeed(0)
            end
        else
            local orig = frozenSpeed[track]
            if orig ~= nil then
                track:AdjustSpeed(orig)
                frozenSpeed[track] = nil
            end
        end
    end
end

local function processAnimRec(rec, camPos, freezeDist, resumeDist, localChar)
    local holder = rec.holder
    if localChar and (holder == localChar or holder:IsDescendantOf(localChar)) then
        if rec.frozen ~= false then
            setTracksFrozen(rec.a, false)
            rec.frozen = false
        end
        return
    end

    local root = rec.root
    local pos
    if root and root.Parent then
        pos = root.Position
    elseif rec.isModel then
        rec.root = findRootPart(holder)
        pos = holder:GetPivot().Position
    else
        return
    end

    local dist = (pos - camPos).Magnitude
    if dist > freezeDist then
        setTracksFrozen(rec.a, true)
        rec.frozen = true
    elseif dist < resumeDist and rec.frozen ~= false then
        setTracksFrozen(rec.a, false)
        rec.frozen = false
    end
end

local function animationLoop()
    local cursor = 1
    while alive and C.ReduceAnimations do
        local cam = Workspace.CurrentCamera
        local camPos = cam and cam.CFrame.Position
        if not camPos then
            sleep(1)
        else
            local freezeDist = tonumber(C.AnimFreezeDistance) or 150
            local resumeDist = freezeDist * 0.85
            local localChar = LocalPlayer and LocalPlayer.Character
            local budget = scaledBudget(C.AnimBudgetMs, 0.0002)
            local started = os.clock()
            local n = 0
            while cursor <= #animList do
                local rec = animList[cursor]
                local a = rec.a
                if not a.Parent or not a:IsDescendantOf(Workspace) then
                    animSet[a] = nil
                    animList[cursor] = animList[#animList]
                    animList[#animList] = nil
                else
                    pcall(processAnimRec, rec, camPos, freezeDist, resumeDist, localChar)
                    cursor = cursor + 1
                end
                n = n + 1
                if n % 8 == 0 and os.clock() - started > budget then break end
            end
            if cursor > #animList then
                cursor = 1
                sleep(tonumber(C.AnimInterval) or 1)
            else
                sleep()
            end
        end
    end
end

local KIND = {}
local function addKind(kind, list)
    for _, cn in ipairs(list) do
        KIND[cn] = kind
    end
end

local needAllParts = hideAny or C.SmoothMaterials == true or C.PartCastShadow == true
if needAllParts then
    addKind("part", { "Part", "MeshPart", "UnionOperation", "NegateOperation", "WedgePart",
        "CornerWedgePart", "TrussPart", "Seat", "VehicleSeat", "SpawnLocation" })
elseif C.RemoveTextures or C.MeshOptimize then
    addKind("part", { "MeshPart", "UnionOperation", "NegateOperation" })
end
if C.DisableEffects then
    addKind("emitter", { "ParticleEmitter", "Trail", "Beam", "Smoke", "Fire", "Sparkles" })
    addKind("explosion", { "Explosion" })
end
if C.DisableHighlights then
    addKind("highlight", { "Highlight" })
end
if C.RemoveTextures then
    addKind("decal", { "Decal", "Texture" })
    addKind("surface", { "SurfaceAppearance" })
end
if C.DisableAllLights or C.DisableShadows then
    addKind("light", { "PointLight", "SpotLight", "SurfaceLight" })
end
if C.ReduceAnimations then
    addKind("animator", { "Animator" })
end
if C.HideNames == true then
    addKind("humanoid", { "Humanoid" })
end
if C.StripOtherAccessories then
    addKind("clothing", { "Accessory", "Shirt", "Pants", "ShirtGraphic", "CharacterMesh" })
end

local INSTANT = { emitter = true, explosion = true, highlight = true, light = true }

local EFFECT_CLASS = {
    ParticleEmitter = true, Trail = true, Beam = true, Smoke = true, Fire = true, Sparkles = true,
    PointLight = true, SpotLight = true, SurfaceLight = true, Highlight = true, Explosion = true,
}

local ZERO_LIFETIME = NumberRange.new(0)
local INVISIBLE_SEQ = NumberSequence.new(1)

local function killEffect(v)
    local cn = v.ClassName
    if cn == "ParticleEmitter" then
        v.Enabled = false
        v.Lifetime = ZERO_LIFETIME
    elseif cn == "Trail" or cn == "Beam" then
        v.Enabled = false
        v.Transparency = INVISIBLE_SEQ
    elseif cn == "Smoke" or cn == "Fire" or cn == "Sparkles" then
        v.Enabled = false
    elseif cn == "PointLight" or cn == "SpotLight" or cn == "SurfaceLight" then
        v.Enabled = false
        v.Brightness = 0
    elseif cn == "Highlight" then
        v.Enabled = false
    elseif cn == "Explosion" then
        v.Visible = false
    end
end

local modelClass = setmetatable({}, { __mode = "k" })
local modelNeg = setmetatable({}, { __mode = "k" })

local function classifyModel(m)
    local cached = modelClass[m]
    if cached then return cached end
    local t = modelNeg[m]
    if t and os.clock() - t < 5 then return nil end
    if m:FindFirstChildOfClass("Humanoid") then
        local result
        if LocalPlayer and m == LocalPlayer.Character then
            result = "local"
        elseif Players:GetPlayerFromCharacter(m) then
            result = "player"
        else
            result = "npc"
        end
        modelClass[m] = result
        return result
    end
    modelNeg[m] = os.clock()
    return nil
end

local function classifyPart(v)
    local m = v.Parent
    while m and m ~= Workspace do
        if m:IsA("Camera") then return "ignore" end
        if m:IsA("Model") then
            local c = classifyModel(m)
            if c then return c end
        end
        m = m.Parent
    end
    return "map"
end

local function hidePart(v, cat)
    if cat == "map" then
        if mapMode == "hide" then
            v.Transparency = 1
        elseif mapMode == "translucent" then
            if v.Transparency < mapTranslucency then
                v.Transparency = mapTranslucency
            end
        end
    elseif cat == "npc" then
        if C.HideNPCs then v.Transparency = 1 end
    elseif cat == "player" then
        if C.HideOtherPlayers then v.Transparency = 1 end
    elseif cat == "local" then
        if C.HideLocalCharacter then v.Transparency = 1 end
    end
end

local function optimizePart(v)
    if v.Transparency >= 1 then return end

    if hideAny then
        local cat = classifyPart(v)
        if cat == "ignore" then return end
        hidePart(v, cat)
        if v.Transparency >= 1 then return end
    end

    if C.SmoothMaterials then
        if v.Material ~= Enum.Material.SmoothPlastic then
            v.Material = Enum.Material.SmoothPlastic
        end
        if v.Reflectance ~= 0 then
            v.Reflectance = 0
        end
    end
    if C.PartCastShadow and v.CastShadow then
        v.CastShadow = false
    end

    local cn = v.ClassName
    if cn == "MeshPart" then
        if C.RemoveTextures and v.TextureID ~= "" then
            v.TextureID = ""
        end
        if C.MeshOptimize and v.RenderFidelity ~= Enum.RenderFidelity.Performance then
            v.RenderFidelity = Enum.RenderFidelity.Performance
        end
    elseif C.MeshOptimize and (cn == "UnionOperation" or cn == "NegateOperation") then
        if v.RenderFidelity ~= Enum.RenderFidelity.Performance then
            v.RenderFidelity = Enum.RenderFidelity.Performance
        end
    end
end

local function optimizeInstance(v)
    local kind = KIND[v.ClassName]
    if not kind then return end

    if kind == "part" then
        optimizePart(v)
    elseif kind == "emitter" or kind == "explosion" or kind == "highlight" then
        killEffect(v)
    elseif kind == "decal" then
        if v.Transparency < 1 then
            local p = v.Parent
            if p and p:IsA("BasePart") then
                if p.Transparency >= 1 then return end
                if classifyPart(p) ~= "map" then return end
            end
            v.Transparency = 1
        end
    elseif kind == "surface" then
        v:Destroy()
    elseif kind == "light" then
        if C.DisableAllLights then
            killEffect(v)
        elseif C.DisableShadows and v.Shadows then
            v.Shadows = false
        end
    elseif kind == "animator" then
        registerAnimator(v)
    elseif kind == "humanoid" then
        if v.DisplayDistanceType ~= Enum.HumanoidDisplayDistanceType.None then
            v.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
        end
        v.NameDisplayDistance = 0
        v.HealthDisplayDistance = 0
    elseif kind == "clothing" then
        local parent = v.Parent
        local owner = parent and Players:GetPlayerFromCharacter(parent)
        if owner and owner ~= LocalPlayer then
            v:Destroy()
        end
    end
end

local function optimizeLocalCharObject(v)
    if EFFECT_CLASS[v.ClassName] then
        killEffect(v)
    elseif v:IsA("ForceField") then
        v.Visible = false
    end
end

local function hookLocalCharacter(char)
    for _, v in ipairs(char:GetDescendants()) do
        pcall(optimizeLocalCharObject, v)
    end
    conns[#conns + 1] = char.DescendantAdded:Connect(function(v)
        pcall(optimizeLocalCharObject, v)
    end)
end

local queue = {}
local qHead, qTail = 1, 0
local processedTotal = 0

local done = setmetatable({}, { __mode = "k" })

local function processOne(v, kind)
    if kind ~= "animator" then
        if done[v] then return end
        done[v] = true
    end
    pcall(optimizeInstance, v)
    processedTotal = processedTotal + 1
end

local SPLIT_DEPTH = 2
local rootStack, depthStack, rootTop = {}, {}, 0
local scanList, scanCount, scanIndex = nil, 0, 1
local scanDone = true

local function startScan(root)
    rootTop = 1
    rootStack[1] = root
    depthStack[1] = 0
    scanList, scanCount, scanIndex = nil, 0, 1
    scanDone = false
end

local function onWorkspaceAdded(v)
    local kind = KIND[v.ClassName]
    if not kind then return end
    if worldOrigin and v:IsDescendantOf(worldOrigin) then
        if vfxMode ~= "off" or not INSTANT[kind] then return end
    end
    if INSTANT[kind] then
        processOne(v, kind)
    elseif kind == "animator" or not done[v] then
        qTail = qTail + 1
        queue[qTail] = v
    end
end

local function currentBudget()
    return scaledBudget(C.WorkBudgetMs, 0.001)
end

local function workStep(budget)
    local started = os.clock()
    local n = 0

    while qHead <= qTail do
        local v = queue[qHead]
        queue[qHead] = nil
        qHead = qHead + 1
        if v and v.Parent then
            local kind = KIND[v.ClassName]
            if kind then processOne(v, kind) end
        end
        n = n + 1
        if n % 16 == 0 and os.clock() - started > budget then return end
    end
    qHead, qTail = 1, 0

    while not scanDone do
        if scanList and scanIndex <= scanCount then
            local v = scanList[scanIndex]
            scanList[scanIndex] = nil
            scanIndex = scanIndex + 1
            local kind = KIND[v.ClassName]
            if kind and v.Parent then
                processOne(v, kind)
            end
            n = n + 1
            if n % 64 == 0 and os.clock() - started > budget then return end
        elseif rootTop > 0 then
            scanList = nil
            local root = rootStack[rootTop]
            local depth = depthStack[rootTop]
            rootStack[rootTop] = nil
            depthStack[rootTop] = nil
            rootTop = rootTop - 1
            if root.Parent then
                local kind = KIND[root.ClassName]
                if kind then processOne(root, kind) end
                if depth < SPLIT_DEPTH then
                    local ok, kids = pcall(function() return root:GetChildren() end)
                    if ok and kids then
                        for i = 1, #kids do
                            rootTop = rootTop + 1
                            rootStack[rootTop] = kids[i]
                            depthStack[rootTop] = depth + 1
                        end
                    end
                else
                    local ok, list = pcall(function() return root:GetDescendants() end)
                    if ok and list then
                        scanList, scanCount, scanIndex = list, #list, 1
                    end
                end
            end
            if os.clock() - started > budget then return end
        else
            scanList = nil
            scanDone = true
        end
    end
end

local function queueWorker()
    while alive do
        if qHead <= qTail or not scanDone then
            workStep(currentBudget())
        end
        sleep(0.03)
    end
end

local function hideCoreNotifications()
    local ok, CoreGui = pcall(function() return game:GetService("CoreGui") end)
    if not ok or not CoreGui then
        report("Friend/Badge Notifications", false, "Cannot access CoreGui")
        return
    end
    local rg = CoreGui:WaitForChild("RobloxGui", 10)
    local frame = rg and rg:WaitForChild("NotificationFrame", 10)
    if not frame then
        report("Friend/Badge Notifications", false, "Notification container not found in CoreGui")
        return
    end
    pcall(function() frame.Visible = false end)
    conns[#conns + 1] = frame:GetPropertyChangedSignal("Visible"):Connect(function()
        if frame.Visible then
            pcall(function() frame.Visible = false end)
        end
    end)
    report("Friend/Badge Notifications", true, "CoreGui notification container hidden (other system notifications will also be hidden)")
end

local BF_PLACE_IDS = { [2753915549] = true, [4442272183] = true, [7449423635] = true }

local BF_KEYWORDS = {
    AllyVFX = { "allyvfx", "allyeffect", "allyfx", "ally" },
    CameraShake = { "camerashake", "screenshake", "shake" },
    DamageCounter = { "damagecounter", "damagenumber", "damagetext", "damage" },
    ReduceMotion = { "reducemotion", "reducedmotion", "motion" },
    FastMode = { "fastmode" },
}

local function isBloxFruits()
    if C.BloxFruits == true then return true end
    if C.BloxFruits == false then return false end
    return BF_PLACE_IDS[game.PlaceId] == true or game.GameId == 994732206
end

local function activateButton(btn)
    if firesignal then
        if pcall(firesignal, btn.Activated) then return true end
    end
    if getconnections then
        local ok = pcall(function()
            for _, c in ipairs(getconnections(btn.Activated)) do
                if c.Fire then
                    c:Fire()
                elseif c.Function then
                    c.Function()
                end
            end
        end)
        if ok then return true end
    end
    if firesignal then
        if pcall(firesignal, btn.MouseButton1Click) then return true end
    end
    return false
end

local function findBFRow(list, name)
    local override = C.BF_RowNames[name]
    if override then
        local r = list:FindFirstChild(override)
        if r then return r end
    end
    local keys = BF_KEYWORDS[name]
    local rows = list:GetChildren()
    for _, kw in ipairs(keys) do
        for _, row in ipairs(rows) do
            if normalize(row.Name):find(kw, 1, true) then return row end
        end
    end
    for _, kw in ipairs(keys) do
        for _, row in ipairs(rows) do
            for _, d in ipairs(row:GetDescendants()) do
                if d:IsA("TextLabel") and normalize(d.Text):find(kw, 1, true) then return row end
            end
        end
    end
    return nil
end

local function applyBloxFruitsSettings()
    if not isBloxFruits() then return end

    local order = { "FastMode", "ReduceMotion", "CameraShake", "AllyVFX", "DamageCounter" }
    local wanted = {}
    for _, name in ipairs(order) do
        local v = C["BF_" .. name]
        if v ~= "keep" then
            wanted[#wanted + 1] = { name = name, enable = (v == true) }
        end
    end
    if #wanted == 0 then return end

    local pg = LocalPlayer and LocalPlayer:WaitForChild("PlayerGui", 60)
    local main = pg and pg:WaitForChild("Main", 120)
    local menu = main and main:WaitForChild("SettingsMenu", 30)
    local content = menu and menu:WaitForChild("Content", 30)
    local list = content and content:WaitForChild("ScrollingFrame", 30)
    if not list then
        report("Blox Fruits Settings", false, "Settings menu not found（PlayerGui.Main.SettingsMenu.Content.ScrollingFrame）")
        return
    end

    if C.BF_Debug then
        for _, row in ipairs(list:GetChildren()) do
            print("[FpsBoost] Blox Fruits Settings row：" .. row.Name)
        end
    end

    for _, item in ipairs(wanted) do
        local label = "Blox Fruits " .. item.name .. " = " .. (item.enable and "On" or "Off")
        local row = findBFRow(list, item.name)
        if not row then
            report(label, false, "Matching settings row not found; enable BF_Debug to inspect row names, then specify BF_RowNames")
        else
            local btn = row:FindFirstChild(item.enable and "FirstButton" or "SecondButton")
            if btn and activateButton(btn) then
                report(label, true, "Row Name " .. row.Name)
            else
                report(label, false, "Row " .. row.Name .. "  does not contain a clickable button")
            end
        end
    end
end

local function insideKept(v)
    local p = v
    while p and p ~= worldOrigin do
        if vfxKeep[p.Name] then return true end
        p = p.Parent
    end
    return false
end

local function handleVFX(v)
    local cn = v.ClassName
    local isEffect = EFFECT_CLASS[cn]
    local isVisual = (vfxMode == "full") and (cn == "Decal" or cn == "Texture" or v:IsA("BasePart"))
    if not isEffect and not isVisual then return end
    if insideKept(v) then return end
    if isEffect then
        killEffect(v)
    elseif v.LocalTransparencyModifier < 1 then
        v.LocalTransparencyModifier = 1
    end
end

local function hookWorldOrigin()
    local wo = Workspace:FindFirstChild("_WorldOrigin")
    local waited = 0
    while alive and not wo and waited < 60 do
        sleep(1)
        waited = waited + 1
        wo = Workspace:FindFirstChild("_WorldOrigin")
    end
    if not alive then return end
    if not wo then
        report("Blox Fruits Skill Effects", false, "Not found within 60 seconds:  workspace._WorldOrigin")
        return
    end
    worldOrigin = wo
    if vfxMode == "off" then
        report("Blox Fruits Skill Effects", true, "Mode off: effects are not processed; the skill-effects folder is skipped in the background")
        return
    end
    conns[#conns + 1] = wo.DescendantAdded:Connect(function(v)
        pcall(handleVFX, v)
    end)
    local list = wo:GetDescendants()
    for i = 1, #list do
        pcall(handleVFX, list[i])
        if i % 200 == 0 then
            sleep()
        end
    end
    report("Blox Fruits Skill Effects", true, "Mode " .. vfxMode .. "; now monitoring  workspace._WorldOrigin")
end

local function callGameOptimizer()
    local ps = LocalPlayer and LocalPlayer:WaitForChild("PlayerScripts", 30)
    local actor = ps and ps:WaitForChild("OptimizerClientActor", 30)
    if not actor then
        report("Blox Fruits Built-in Optimizer", false, "PlayerScripts.OptimizerClientActor not found")
        return
    end
    local ok = pcall(function() actor:SendMessage("Optimize", true) end)
    report("Blox Fruits Built-in Optimizer", ok, ok and "Optimize command sent" or nil)
end

spawnFn(function()
    safeCall("Roblox Settings", applyRobloxSettings)
    safeCall("Global Graphics Quality", applyGlobalSettings)
    safeCall("Streaming / LOD", tuneStreaming)
    safeCall("Gray Sky", applyGraySky)

    sleep(1.5)

    conns[#conns + 1] = RunService.Heartbeat:Connect(function(dt)
        lastDt = dt
    end)

    if C.OptimizeNewObjects then
        conns[#conns + 1] = Workspace.DescendantAdded:Connect(onWorkspaceAdded)
        conns[#conns + 1] = Lighting.DescendantAdded:Connect(function(v)
            pcall(optimizeLightingObject, v)
        end)
    end

    for _, v in ipairs(Lighting:GetDescendants()) do
        pcall(optimizeLightingObject, v)
    end

    if C.LocalCharEffects and LocalPlayer then
        if LocalPlayer.Character then
            safeCall("Local Character Effects", hookLocalCharacter, LocalPlayer.Character)
        end
        conns[#conns + 1] = LocalPlayer.CharacterAdded:Connect(hookLocalCharacter)
    end

    if next(KIND) ~= nil then
        startScan(Workspace)
    end
    spawnFn(queueWorker)

    if C.ReduceAnimations then
        spawnFn(animationLoop)
    end
    if C.FriendNotifications == false or C.HideMyBadges == true then
        spawnFn(function() safeCall("Friend/Badge Notifications", hideCoreNotifications) end)
    end
    spawnFn(function() safeCall("Blox Fruits Settings", applyBloxFruitsSettings) end)

    local isBF = isBloxFruits()
    if isBF then
        spawnFn(function() safeCall("Blox Fruits Skill Effects", hookWorldOrigin) end)
    end
    if isBF and C.BF_GameOptimizer then
        spawnFn(function() safeCall("Blox Fruits Built-in Optimizer", callGameOptimizer) end)
    end

    local waited = 0
    while alive and not scanDone and waited < 180 do
        sleep(0.25)
        waited = waited + 0.25
    end

    report("Scene Processing", true, "Total modified: " .. processedTotal .. "  objects")
    if C.Notify then
        pcall(function()
            StarterGui:SetCore("SendNotification", {
                Title = "Kitty Hub graphics optimization (profile " .. tostring(C.Profile) .. "）",
                Text = "Scene processing complete; modified " .. processedTotal .. "  objects",
                Duration = 6,
            })
        end)
    end

    if alive and scanDone and isBF and C.BF_PreOptimizeUnloaded and next(KIND) ~= nil then
        local unloaded = game:GetService("ReplicatedStorage"):FindFirstChild("Unloaded")
        if unloaded then
            local before = processedTotal
            startScan(unloaded)
            waited = 0
            while alive and not scanDone and waited < 600 do
                sleep(0.5)
                waited = waited + 0.5
            end
            report("Preprocess unloaded islands", scanDone, "Modified " .. (processedTotal - before) .. "  objects")
        else
            report("Preprocess unloaded islands", false, "ReplicatedStorage.Unloaded not found")
        end
    end
end)
]=====]

local fpsBoosted = false
local fpsBoostBtn
fpsBoostBtn = addButton(settingsPage, "FPS Boost by chilicly", function()
	if fpsBoosted then
		showToast("FPS boost is already enabled")
		return
	end
	askConfirm("Enabling FPS Boost removes the map and characters; rejoin to restore the map. Are you sure?", function()
		if fpsBoosted then return end
		fpsBoosted = true
		fpsBoostBtn.Text = "FPS Boost by chilicly (Enabling...)"
		task.spawn(function()
			local chunk, err = loadstring(FPS_BOOST_SOURCE)
			if not chunk then
				fpsBoosted = false
				fpsBoostBtn.Text = "FPS Boost by chilicly (Failed)"
				warn("[WindowUI] FPS boost loadstring: " .. tostring(err))
				return
			end
			local ok, result = pcall(chunk)
			if ok then
				fpsBoostBtn.Text = "FPS Boost by chilicly (Enabled)"
			else
				fpsBoosted = false
				fpsBoostBtn.Text = "FPS Boost by chilicly (Failed)"
				warn("[WindowUI] FPS boost failed: " .. tostring(result))
			end
		end)
	end)
end)

local fpsCapEnabled = false
local fpsCapValue = 60
local FPSCAP_MIN, FPSCAP_MAX, FPSCAP_STEP = 1, 999, 5

local function applyFpsCap(value)
	if not setfpscap then
		showToast("Your executor does not support setfpscap; cannot cap FPS")
		return false
	end
	local ok = pcall(setfpscap, value)
	if not ok then
		showToast("Failed to set FPS cap")
	end
	return ok
end

addToggle(settingsPage, "FPS Cap Toggle", false, function(state)
	fpsCapEnabled = state
	if state then
		applyFpsCap(fpsCapValue)
	else
		applyFpsCap(0)
	end
end)

addValueRow(settingsPage, "FPS Cap", FPSCAP_MIN, FPSCAP_MAX, FPSCAP_STEP,
	function() return fpsCapValue end,
	function(v)
		fpsCapValue = v
		if fpsCapEnabled then applyFpsCap(fpsCapValue) end
	end)

gui.DisplayOrder = 1000

local colorGui = Instance.new("ScreenGui")
colorGui.Name = "ScreenColorLayer"
colorGui.ResetOnSpawn = false
colorGui.IgnoreGuiInset = true
colorGui.DisplayOrder = 999
colorGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
colorGui.Parent = playerGui

local colorFrame = Instance.new("Frame")
colorFrame.Size = UDim2.new(1, 0, 1, 0)
colorFrame.BorderSizePixel = 0
colorFrame.Active = false
colorFrame.Visible = false
colorFrame.Parent = colorGui

local screenMode = nil
local whiteBtn, blackBtn

local function setScreenMode(m)
	screenMode = m
	if m == "white" then
		colorFrame.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	elseif m == "black" then
		colorFrame.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
	end
	colorFrame.Visible = (m ~= nil)
	whiteBtn.Text = "White Screen:  " .. (m == "white" and "ON" or "OFF")
	blackBtn.Text = "Black Screen:  " .. (m == "black" and "ON" or "OFF")
	whiteBtn.BackgroundColor3 = (m == "white") and Color3.fromRGB(50, 160, 90) or INACTIVE_COLOR
	blackBtn.BackgroundColor3 = (m == "black") and Color3.fromRGB(50, 160, 90) or INACTIVE_COLOR
end

whiteBtn = addButton(settingsPage, "White Screen: OFF", function()
	if screenMode == "white" then
		setScreenMode(nil)
	else
		setScreenMode("white")
	end
end)
blackBtn = addButton(settingsPage, "Black Screen: OFF", function()
	if screenMode == "black" then
		setScreenMode(nil)
	else
		setScreenMode("black")
	end
end)

local setAutoAttack, setBringNpc

do
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local LocalPlayer = player

	local M1_RANGE = 500
	local FASTATTACK_MOBS = false
	local FASTATTACK_PLAYERS = false
	local attackLoopRunning = false
	local USE_ENCRYPTED_CHANNEL = true

	local RegisterAttack, RegisterHit, RemoteSeed
	local State = { FoundRemote = nil, FoundRemoteId = nil }
	local remoteWatchStarted = false
	local autoAttackToken = 0

	local function setupRemotes()
		if RegisterAttack and RegisterHit then return true end
		local modules = ReplicatedStorage:WaitForChild("Modules", 5)
		local Net = modules and modules:WaitForChild("Net", 5)
		if not Net then return false end
		RegisterAttack = Net:WaitForChild("RE/RegisterAttack", 5)
		RegisterHit = Net:WaitForChild("RE/RegisterHit", 5)
		RemoteSeed = Net:FindFirstChild("seed")
		if not (RegisterAttack and RegisterHit) then return false end

		if not remoteWatchStarted then
			remoteWatchStarted = true
			task.spawn(function()
				local folders = {
					ReplicatedStorage:FindFirstChild("Util"),
					ReplicatedStorage:FindFirstChild("Common"),
					ReplicatedStorage:FindFirstChild("Remotes"),
					ReplicatedStorage:FindFirstChild("Assets"),
					ReplicatedStorage:FindFirstChild("FX"),
				}
				local function checkChild(child)
					if child:IsA("RemoteEvent") and child:GetAttribute("Id") then
						State.FoundRemoteId = child:GetAttribute("Id")
						State.FoundRemote = child
					end
				end
				for _, folder in ipairs(folders) do
					if folder then
						for _, child in ipairs(folder:GetChildren()) do checkChild(child) end
						folder.ChildAdded:Connect(checkChild)
					end
				end
			end)
		end
		return true
	end

	local function GetTargets()
		local char = LocalPlayer.Character
		local root = char and char:FindFirstChild("HumanoidRootPart")
		if not root then return {} end
		local targets = {}
		local myPos = root.Position
		local function collect(container, include)
			if not container or not include then return end
			local bossOnly = shared.WindowUI_bossOnlyTarget
			for _, model in ipairs(container:GetChildren()) do
				if model == char then continue end
				-- When fighting a boss, target only the boss, not nearby NPCs.
				if bossOnly and container.Name == "Enemies" and model.Name ~= bossOnly then continue end
				local tRoot = model:FindFirstChild("HumanoidRootPart")
				local tHum = model:FindFirstChildOfClass("Humanoid")
				if tRoot and tHum and tHum.Health > 0 then
					if (tRoot.Position - myPos).Magnitude < M1_RANGE then
						table.insert(targets, { Model = model, Root = tRoot, Head = model:FindFirstChild("Head") or tRoot })
					end
				end
			end
		end
		collect(workspace:FindFirstChild("Enemies"), FASTATTACK_MOBS)
		collect(workspace:FindFirstChild("Characters"), FASTATTACK_PLAYERS)
		return targets
	end

	local function PerformAttack(useEncryptedChannel)
		local char = LocalPlayer.Character
		if not char then return end
		local hasTool = char:FindFirstChildOfClass("Tool") or char:FindFirstChild("EquippedWeapon")
		if not hasTool then return end
		local targets = GetTargets()
		if #targets == 0 then return end
		local mainTarget = targets[1]
		local hitList = {}
		for i, target in ipairs(targets) do table.insert(hitList, { target.Model, target.Root }) end
		pcall(function()
			RegisterAttack:FireServer(0)
			RegisterHit:FireServer(mainTarget.Head, hitList)
		end)
		if useEncryptedChannel and State.FoundRemote and State.FoundRemoteId then
			pcall(function()
				local seedValue = RemoteSeed and RemoteSeed:InvokeServer() or 1
				local encryptedId = bit32.bxor(State.FoundRemoteId + 909090, seedValue * 2)
				local rawName = "RE/RegisterHit"
				local timestamp = math.floor(workspace:GetServerTimeNow() / 10 % 10) + 1
				local encryptedName = string.gsub(rawName, ".", function(c) return string.char(bit32.bxor(string.byte(c), timestamp)) end)
				State.FoundRemote:FireServer(encryptedName, encryptedId, mainTarget.Head, hitList)
			end)
		end
	end

	local function ensureAttackLoop()
		if attackLoopRunning then return end
		attackLoopRunning = true
		task.spawn(function()
			if not setupRemotes() then
				attackLoopRunning = false
				return
			end
			while FASTATTACK_MOBS or FASTATTACK_PLAYERS do
				local startTime = tick()
				pcall(PerformAttack, USE_ENCRYPTED_CHANNEL)
				local elapsed = tick() - startTime
				task.wait(math.max(0.05 - elapsed, 0.001))
			end
			attackLoopRunning = false
		end)
	end

	setAutoAttack = select(2, addToggle(mainPage, "Auto Attack", false, function(state)
		FASTATTACK_MOBS = state
		if state then ensureAttackLoop() end
	end))

	addToggle(mainPage, "Attack Players", false, function(state)
		FASTATTACK_PLAYERS = state
		if state then ensureAttackLoop() end
	end)

	local auraToken = 0
	local JOB_KEYS = { "Progression/Level Farm", "Progression/Fight Selected Boss", "Farming Quests/Obtain Saber", "Farming Quests/Second Sea Requirements", "Farming Quests/Third Sea Requirements" }
	local function anyJobOn()
		local st = shared.WindowUI_toggleStates or {}
		for _, k in ipairs(JOB_KEYS) do
			if st[k] then return true end
		end
		for _, k in ipairs(shared.WindowUI_itemJobKeys or {}) do
			if st[k] then return true end
		end
		return false
	end
	addToggle(mainPage, "Auto Enable Aura", false, function(state)
		auraToken += 1
		if not state then return end
		local myToken = auraToken
		task.spawn(function()
			while myToken == auraToken do
				pcall(function()
					if not anyJobOn() then return end
					local char = player.Character
					if not char then return end
					local hasAura = char:FindFirstChild("HasBuso")
					if not hasAura then
						for _, c in ipairs(char:GetChildren()) do
							if string.match(c.Name, "_BusoLayer1") then hasAura = c break end
						end
					end
					if not hasAura then
						local remotes = game:GetService("ReplicatedStorage"):FindFirstChild("Remotes")
						local commF = remotes and remotes:FindFirstChild("CommF_")
						if commF then
							commF:InvokeServer("Buso")
							task.wait(2)
						end
					end
				end)
				task.wait(1)
			end
		end)
	end)
end

do
	local BRING_RANGE = 300
	local BRING_FEET_OFFSET = 17
	local BRING_SIM_RADIUS = 250
	local bringCount = 2

	local bringMobsEnabled = false
	shared.WindowUI_bringState = function() return bringMobsEnabled end
	local function IsNoBringMob(enemy)
		local name = enemy.Name
		return name == "Ice Admiral" or name == "Tyrant of the Skies" or name:find("Snowman", 1, true) ~= nil
	end
	local bringMobsConnection = nil
	local bringMobsCache = {}
	local bringStats = { enemies = 0, inRange = 0, moved = 0, blocked = 0, hasEnemiesFolder = false }
	local simAt = 0
	local _RunService = RunService
	local _Workspace = workspace
	local LocalPlayer = player

	local function GetBringMobsParts(enemy)
		local c = bringMobsCache[enemy]
		if c and c.hum and c.hum.Parent and c.root and c.root.Parent then
			return c
		end
		local hum = enemy:FindFirstChildOfClass("Humanoid")
		local root = enemy:FindFirstChild("HumanoidRootPart")
		if not hum or not root then
			bringMobsCache[enemy] = nil
			return nil
		end
		c = { hum = hum, root = root, bodyPos = nil, changed = nil, held = false }
		bringMobsCache[enemy] = c
		return c
	end

	local function BringMobsHold(enemy, c, feet)
		if not c.held then
			c.held = true
			c.changed = {}
			local bp = c.root:FindFirstChild("BringBodyPos")
			if not bp then
				bp = Instance.new("BodyPosition")
				bp.Name = "BringBodyPos"
				bp.MaxForce = Vector3.new(1000000, 1000000, 1000000)
				bp.P = 8000
				bp.D = 600
				bp.Position = c.root.Position
				bp.Parent = c.root
			end
			c.bodyPos = bp
		end
		for _, part in ipairs(enemy:GetDescendants()) do
			if part:IsA("BasePart") and part.CanCollide then
				part.CanCollide = false
				c.changed[#c.changed + 1] = part
			end
		end
		pcall(function() c.hum.WalkSpeed = 0 end)
		pcall(function() c.hum.JumpPower = 0 end)
		pcall(function() c.hum.JumpHeight = 0 end)
		pcall(function() c.hum.UseJumpPower = true end)
		c.root.AssemblyLinearVelocity = Vector3.zero
		c.root.AssemblyAngularVelocity = Vector3.zero
		if c.bodyPos then c.bodyPos.Position = feet end
	end

	local function BringMobsRelease(c)
		if not c.held then return end
		c.held = false
		pcall(function()
			if c.bodyPos and c.bodyPos.Parent then c.bodyPos:Destroy() end
		end)
		c.bodyPos = nil
		for _, part in ipairs(c.changed or {}) do
			pcall(function() part.CanCollide = true end)
		end
		c.changed = nil
	end

	local function ReleaseAllBringMobs()
		for _, c in pairs(bringMobsCache) do
			BringMobsRelease(c)
		end
	end

	local function StartBringMobs()
		if bringMobsConnection then return end

		bringMobsConnection = _RunService.Heartbeat:Connect(function()
			if not bringMobsEnabled then return end

			pcall(function()
				local char = LocalPlayer.Character
				if not char then return end

				local hrp = char:FindFirstChild("HumanoidRootPart")
				if not hrp then return end

				local hum = char:FindFirstChild("Humanoid")
				if not hum or hum.Health <= 0 then return end

				local now = os.clock()
				if sethiddenproperty and now - simAt > 3 then
					simAt = now
					pcall(sethiddenproperty, LocalPlayer, "SimulationRadius", BRING_SIM_RADIUS)
					pcall(sethiddenproperty, LocalPlayer, "MaxSimulationRadius", BRING_SIM_RADIUS)
				end

				local feet = hrp.Position - Vector3.new(0, BRING_FEET_OFFSET, 0)
				local enemies = _Workspace:FindFirstChild("Enemies")
				bringStats.hasEnemiesFolder = enemies ~= nil
				if not enemies then return end

				local enemyList = enemies:GetChildren()
				bringStats.enemies = #enemyList
				local onlyFn = shared.WindowUI_bringOnly
				local candidates = {}
				for i = 1, #enemyList do
					local enemy = enemyList[i]
					local bossOnly = shared.WindowUI_bossOnlyTarget
					if enemy:IsA("Model") and not IsNoBringMob(enemy) and (not onlyFn or onlyFn(enemy))
						and (not bossOnly or enemy.Name == bossOnly) then
						local c = GetBringMobsParts(enemy)
						if c and c.hum.Health > 0 then
							local distance = (c.root.Position - feet).Magnitude
							if distance <= BRING_RANGE then
								candidates[#candidates + 1] = { enemy = enemy, c = c, distance = distance }
							end
						end
					end
				end
				table.sort(candidates, function(x, y) return x.distance < y.distance end)
				local inRangeNow = math.min(#candidates, bringCount)
				local picked = {}
				for i = 1, inRangeNow do
					local cand = candidates[i]
					picked[cand.c] = true
					BringMobsHold(cand.enemy, cand.c, feet)
					if cand.distance > 1 then
						cand.c.root.CFrame = CFrame.new(feet)
						bringStats.moved += 1
					end
				end
				for enemy, c in pairs(bringMobsCache) do
					if c.held and not picked[c] then
						BringMobsRelease(c)
					end
					if not enemy.Parent then bringMobsCache[enemy] = nil end
				end
				bringStats.inRange = inRangeNow
			end)
		end)
	end

	local function StopBringMobs()
		bringMobsEnabled = false

		if bringMobsConnection then
			bringMobsConnection:Disconnect()
			bringMobsConnection = nil
		end
		ReleaseAllBringMobs()
		bringMobsCache = {}
	end

	setBringNpc = select(2, addToggle(mainPage, "bring npc", false, function(state)
		if state then
			bringStats.enemies, bringStats.inRange, bringStats.moved, bringStats.blocked = 0, 0, 0, 0
			bringMobsEnabled = true
			StartBringMobs()
		else
			StopBringMobs()
		end
	end))

	addValueRow(mainPage, "Bring Amount", 1, 10, 1,
		function() return bringCount end,
		function(v) bringCount = v end)

	local setNoclipMirror
	setNoclipMirror = select(2, addToggle(mainPage, "Noclip Toggle", false, function(state)
		if setNoclipSwitch then setNoclipSwitch(state) end
	end))
	shared.WindowUI_noclipMirror = setNoclipMirror

	shared.WindowUI_dodge = shared.WindowUI_dodge or { enabled = false }
	shared.WindowUI_dodge.mode = shared.WindowUI_dodge.mode or 1
	local LAP_TIME = 2
	shared.WindowUI_dodge.unit = function()
		local t = os.clock()
		if shared.WindowUI_dodge.mode == 2 then
			local a = t * math.pi * 2 / LAP_TIME
			return math.cos(a), math.sin(a)
		end
		local CORNERS = { { 1, 1 }, { -1, 1 }, { -1, -1 }, { 1, -1 } }
		local p = CORNERS[math.floor(t / (LAP_TIME / 4)) % 4 + 1]
		return p[1], p[2]
	end
	addToggle(mainPage, "Spin", false, function(state)
		shared.WindowUI_dodge.enabled = state
	end)
	do
		local MODE_NAMES = { "Cross", "Spin" }
		local modeKey = shared.WindowUI_save.makeKey(mainPage, "Dodge Mode")
		local modeBtn
		local function setMode(v, silent)
			shared.WindowUI_dodge.mode = v
			if modeBtn then modeBtn.Text = "Dodge Mode:  " .. MODE_NAMES[v] end
			if not silent then shared.WindowUI_save.set(modeKey, v) end
		end
		modeBtn = addButton(mainPage, "Dodge Mode:  " .. MODE_NAMES[shared.WindowUI_dodge.mode], function()
			setMode(shared.WindowUI_dodge.mode % #MODE_NAMES + 1)
		end)
		local S = shared.WindowUI_save
		S.rows[#S.rows + 1] = { key = modeKey, apply = function(v)
			if v == 1 or v == 2 then setMode(v, true) end
		end }
	end

	do
		local TEAM_LABELS = { "Off", "Pirate", "Marine" }
		local TEAM_NAMES = { false, "Pirates", "Marines" }
		shared.WindowUI_team = shared.WindowUI_team or 1
		local teamKey = shared.WindowUI_save.makeKey(mainPage, "Auto Select Team")
		local teamBtn
		local function setTeamMode(v, silent)
			shared.WindowUI_team = v
			if teamBtn then teamBtn.Text = "Auto Select Team:  " .. TEAM_LABELS[v] end
			if not silent then shared.WindowUI_save.set(teamKey, v) end
		end
		teamBtn = addButton(mainPage, "Auto Select Team:  " .. TEAM_LABELS[shared.WindowUI_team], function()
			setTeamMode(shared.WindowUI_team % #TEAM_LABELS + 1)
		end)
		local S = shared.WindowUI_save
		S.rows[#S.rows + 1] = { key = teamKey, apply = function(v)
			if v == 1 or v == 2 or v == 3 then setTeamMode(v, true) end
		end }
		local tries = 0
		local function pickOnce()
			local chosen = false
			pcall(function()
				local t = player.Team
				if t and (t.Name == "Pirates" or t.Name == "Marines") then
					tries = 0
					chosen = true
					return
				end
				local want = TEAM_NAMES[shared.WindowUI_team]
				if not want then tries = 0 return end
				local remotes = game:GetService("ReplicatedStorage"):FindFirstChild("Remotes")
				local commF = remotes and remotes:FindFirstChild("CommF_")
				if not commF then return end
				tries += 1
				commF:InvokeServer(tries % 2 == 1 and "SetTeam2" or "SetTeam", want)
			end)
			return chosen
		end
		shared.WindowUI_waitTeam = function(timeout)
			local t0 = os.clock()
			while os.clock() - t0 < (timeout or 90) do
				if pickOnce() then return true end
				if not TEAM_NAMES[shared.WindowUI_team] then return false end
				task.wait(0.5)
			end
			return false
		end
		task.spawn(function()
			while true do
				task.wait(1.5)
				pickOnce()
			end
		end)
	end

	do
		local SCRIPT_URL = "https://raw.githubusercontent.com/catzhimly/hub/refs/heads/main/cathub"
		local DEFAULT_AUTO_EXECUTE = true
		local FLAG_FILE = shared.WindowUI_path("WindowUI_Hub.file")
		local HOP_FILE = shared.WindowUI_path("WindowUI_Hop.file")
		local HOP_WINDOW = 180
		local ALIVE_FILE = shared.WindowUI_path("WindowUI_Alive.file")
		local ALIVE_WINDOW = 30
		local AEnv = (getgenv and getgenv()) or _G

		local QueueFunction, QueueApiName = nil, "none"
		if type(queue_on_teleport) == "function" then
			QueueFunction, QueueApiName = queue_on_teleport, "queue_on_teleport"
		elseif type(queueonteleport) == "function" then
			QueueFunction, QueueApiName = queueonteleport, "queueonteleport"
		elseif type(syn) == "table" and type(syn.queue_on_teleport) == "function" then
			QueueFunction, QueueApiName = syn.queue_on_teleport, "syn.queue_on_teleport"
		end

		local function ReadAutoExecute()
			if type(AEnv) == "table" and type(AEnv.WindowUI_AutoExecute) == "boolean" then
				return AEnv.WindowUI_AutoExecute
			end
			if isfile and isfile(FLAG_FILE) then
				local success, content = pcall(function() return readfile(FLAG_FILE) end)
				if success and type(content) == "string" and content ~= "" then
					return content == "true"
				end
			end
			return DEFAULT_AUTO_EXECUTE
		end
		local autoExecute = ReadAutoExecute()

		local function SaveAutoExecute(value)
			autoExecute = value
			if type(AEnv) == "table" then AEnv.WindowUI_AutoExecute = value end
			pcall(function() writefile(FLAG_FILE, value and "true" or "false") end)
		end

		local GATE_TEMPLATE = [==[
    local fresh, why = false, "no hop signal (left the game and joined again?)"
    pcall(function()
        local g = (getgenv and getgenv()) or _G
        local now = os.time()
        local hasFiles = isfile and readfile and writefile
        if type(g.WindowUI_HopAt) == "number" and math.abs(now - g.WindowUI_HopAt) <= @WIN@ then fresh = true why = "hop flag" end
        if hasFiles and isfile(@HOP@) then
            local t = tonumber(readfile(@HOP@))
            if t and math.abs(now - t) <= @WIN@ then fresh = true why = "hop file" end
            pcall(writefile, @HOP@, "")
        end
        if hasFiles and isfile(@ALIVE@) then
            local okA, raw = pcall(readfile, @ALIVE@)
            if okA and type(raw) == "string" then
                local ts, job = string.match(raw, "^(%d+)|(.*)$")
                ts = tonumber(ts)
                if ts and (job ~= game.JobId or job == "" or game.JobId == "") and now - ts >= -5 and now - ts <= @AWIN@ then fresh = true why = "left another server just now" end
            end
        end
        local okJ, jd = pcall(function() return game:GetService("Players").LocalPlayer:GetJoinData() end)
        if okJ and type(jd) == "table" and type(jd.SourcePlaceId) == "number" and jd.SourcePlaceId ~= 0 then fresh = true why = "join data" end
        if not hasFiles and g.WindowUI_HopAt == nil then fresh = true why = "cannot tell (no file api)" end
        g.WindowUI_HopAt = nil
    end)
    warn("[WindowUI] auto-inject: " .. (fresh and "running (" .. why .. ")" or "skipped - " .. why))
    task.spawn(function()
        for _ = 1, 20 do
            local okN = pcall(function()
                game:GetService("StarterGui"):SetCore("SendNotification", {
                    Title = "Kitty Hub Auto Execute",
                    Text = (fresh and "Run: " or "Skip: ") .. why,
                    Duration = 6,
                })
            end)
            if okN then return end
            task.wait(0.5)
        end
    end)
    if not fresh then return end]==]
		local GATE_CODE = GATE_TEMPLATE
			:gsub("@WIN@", function() return tostring(HOP_WINDOW) end)
			:gsub("@HOP@", function() return string.format("%q", HOP_FILE) end)
			:gsub("@ALIVE@", function() return string.format("%q", ALIVE_FILE) end)
			:gsub("@AWIN@", function() return tostring(ALIVE_WINDOW) end)

		local function BuildScriptLoadstring()
			local failLabel = "Auto-execute failed: "
			local lines = {
				"getgenv().WindowUI_AutoExecute = true",
				"task.spawn(function()",
				"    repeat task.wait() until game:IsLoaded()",
				string.format("    local off = false pcall(function() if isfile and isfile(%q) and readfile(%q) == 'false' then off = true end end)", FLAG_FILE, FLAG_FILE),
				"    if off then return end",
				GATE_CODE,
				"    getgenv().WindowUI_AutoExecute = true",
				string.format("    local url = %q", SCRIPT_URL),
				"    local src, lastErr = nil, nil",
				"    for attempt = 1, 3 do",
				"        local ok, fetched = pcall(function() return game:HttpGet(url) end)",
				'        if ok and type(fetched) == "string" and #fetched > 0 then',
				"            src = fetched",
				"            break",
				"        end",
				"        lastErr = fetched",
				"        task.wait(2)",
				"    end",
				"    if src then",
				"        local fn, loadErr = loadstring(src)",
				"        if fn then",
				"            local runOk, runErr = pcall(fn)",
				"            if not runOk then lastErr = runErr end",
				"        else",
				"            lastErr = loadErr",
				"        end",
				"    end",
				"    if lastErr then",
				string.format('        pcall(function() game:GetService("StarterGui"):SetCore("SendNotification", { Title = "Kitty Hub", Text = %q .. tostring(lastErr), Duration = 12 }) end)', failLabel),
				"    end",
				"end)",
			}
			return table.concat(lines, "\n")
		end
		local ScriptLoadstring = BuildScriptLoadstring()

		local LastQueuedSource = nil
		local function QueueReExecute(markHop)
			if autoExecute == false then return false end
			if not QueueFunction then return false end
			if markHop then
				pcall(function() AEnv.WindowUI_HopAt = os.time() end)
				pcall(function() writefile(HOP_FILE, tostring(os.time())) end)
			end
			if LastQueuedSource == ScriptLoadstring then return true end
			local ok = select(1, pcall(QueueFunction, ScriptLoadstring))
			if ok then LastQueuedSource = ScriptLoadstring end
			return ok
		end
		print(string.format("[WindowUI] queue api: %s | auto execute: %s", QueueApiName, tostring(autoExecute)))

		pcall(function()
			player.OnTeleport:Connect(function(state)
				if state ~= Enum.TeleportState.Failed then
					QueueReExecute(true)
				end
			end)
		end)

		;(addToggle(settingsPage, "Auto Re-execute", DEFAULT_AUTO_EXECUTE, function(state)
			SaveAutoExecute(state)
			if state then
				if not QueueFunction then
					return
				end
				QueueReExecute()
				showToast("Auto-execute enabled")
			else
				showToast("Auto-execute disabled")
			end
		end)).LayoutOrder = 9000

		task.spawn(function()
			task.wait()
			if autoExecute then
				if not QueueFunction then
					return
				end
				pcall(function() writefile(FLAG_FILE, "true") end)
				QueueReExecute()
				task.spawn(function()
					while true do
						pcall(function() writefile(ALIVE_FILE, tostring(os.time()) .. "|" .. tostring(game.JobId)) end)
						task.wait(2)
					end
				end)
			else
				pcall(function() writefile(FLAG_FILE, "false") end)
			end
		end)
	end

	local setWalkSwitch
	setWalkSwitch = select(2, addToggle(mainPage, "Walk on Water", false, function(state)
		shared.WindowUI_walkWater.set(state)
	end))
	shared.WindowUI_walkSwitch = setWalkSwitch

	shared.WindowUI_flySpeed = 190
	do
		local SPEED_MIN, SPEED_MAX, SPEED_DEFAULT = 1, 350, 190
		local name = "Fly Speed"
		local S = shared.WindowUI_save
		local saveKey = S.makeKey(mainPage, name)

		local row = Instance.new("Frame")
		row.Name = name .. "Row"
		row.Size = UDim2.new(1, 0, 0, 36)
		row.BackgroundTransparency = 1
		row.LayoutOrder = #mainPage:GetChildren()
		row.Parent = mainPage

		local box = Instance.new("TextBox")
		box.Name = name .. "Box"
		box.AnchorPoint = Vector2.new(1, 0)
		box.Position = UDim2.new(1, 0, 0, 0)
		box.Size = UDim2.new(0, 130, 1, 0)
		box.BackgroundColor3 = INACTIVE_COLOR
		box.Font = Enum.Font.GothamMedium
		box.TextSize = 15
		box.TextColor3 = Color3.fromRGB(255, 255, 255)
		box.PlaceholderText = "Enter" .. name
		box.ClearTextOnFocus = false
		box.Parent = row
		round(box, 18)
		glass(box, 0.55, 0.5, 0.78)

		local track = Instance.new("Frame")
		track.Name = "Track"
		track.Active = true
		track.Position = UDim2.new(0, 12, 0.5, -4)
		track.Size = UDim2.new(1, -160, 0, 8)
		track.BackgroundColor3 = INACTIVE_COLOR
		track.Parent = row
		round(track, 4)
		local fill = Instance.new("Frame")
		fill.Name = "Fill"
		fill.Size = UDim2.new(0, 0, 1, 0)
		fill.BackgroundColor3 = ACTIVE_COLOR
		fill.BorderSizePixel = 0
		fill.Parent = track
		round(fill, 4)
		local knob = Instance.new("Frame")
		knob.Name = "Knob"
		knob.AnchorPoint = Vector2.new(0.5, 0.5)
		knob.Size = UDim2.new(0, 20, 0, 20)
		knob.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
		knob.BorderSizePixel = 0
		knob.ZIndex = 2
		knob.Parent = track
		round(knob, 10)

		local function refresh()
			local v = shared.WindowUI_flySpeed
			local rel = (v - SPEED_MIN) / (SPEED_MAX - SPEED_MIN)
			fill.Size = UDim2.new(rel, 0, 1, 0)
			knob.Position = UDim2.new(rel, 0, 0.5, 0)
			if not box:IsFocused() then box.Text = name .. ":  " .. v end
		end
		local function setSpeed(v, silent)
			shared.WindowUI_flySpeed = math.clamp(math.floor(v + 0.5), SPEED_MIN, SPEED_MAX)
			refresh()
			if not silent then S.set(saveKey, shared.WindowUI_flySpeed) end
		end
		S.rows[#S.rows + 1] = { key = saveKey, apply = function(v)
			if type(v) == "number" then setSpeed(v, true) end
		end }
		refresh()

		local dragging = false
		local function fromX(x)
			local rel = math.clamp((x - track.AbsolutePosition.X) / math.max(track.AbsoluteSize.X, 1), 0, 1)
			shared.WindowUI_flySpeed = math.clamp(math.floor(SPEED_MIN + rel * (SPEED_MAX - SPEED_MIN) + 0.5), SPEED_MIN, SPEED_MAX)
			refresh()
		end
		track.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				dragging = true
				fromX(input.Position.X)
			end
		end)
		UserInputService.InputChanged:Connect(function(input)
			if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
				fromX(input.Position.X)
			end
		end)
		UserInputService.InputEnded:Connect(function(input)
			if dragging and (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) then
				dragging = false
				S.set(saveKey, shared.WindowUI_flySpeed)
			end
		end)

		box.Focused:Connect(function() box.Text = tostring(shared.WindowUI_flySpeed) end)
		box.FocusLost:Connect(function()
			local typed = tonumber(box.Text:match("%d+%.?%d*"))
			if typed then setSpeed(typed) else refresh() end
			refresh()
		end)
	end
	do
		local note = Instance.new("TextLabel")
		note.Name = "FlySpeedNote"
		note.Size = UDim2.new(1, 0, 0, 20)
		note.BackgroundTransparency = 1
		note.Font = Enum.Font.GothamMedium
		note.TextSize = 13
		note.TextColor3 = Color3.fromRGB(190, 200, 215)
		note.TextXAlignment = Enum.TextXAlignment.Left
		note.Text = "Default speed: 190 (drag the slider or click the number on the right and type a speed from 1 to 350)."
		note.LayoutOrder = #mainPage:GetChildren()
		note.Parent = mainPage
	end
end

if isFarmGame then
(function() -- Split into a separate function to avoid exceeding 200 local variables in the main function.
	local ReplicatedStorage = game:GetService("ReplicatedStorage")

	local FARM_SPEED = 195
	local FARM_DWELL = 2
	local STAGE2_EXTRA_HEIGHT = 15.74

	local function stage2Point(x, y, z)
		return Vector3.new(x, y + STAGE2_EXTRA_HEIGHT, z)
	end

	local STAGES = {
		{
			minLevel = 1,
			questPos = Vector3.new(1052.55, 14.88, 1552.44),
			questName = "BanditQuest1",
			questIndex = 1,
			keyword = "bandit",
			mobName = "Bandit",
			points = {
				Vector3.new(1114.37, 30.33, 1590.79),
				Vector3.new(1145.05, 30.33, 1677.90),
				Vector3.new(1208.48, 30.33, 1670.11),
				Vector3.new(1251.74, 30.33, 1624.91),
				Vector3.new(1206.52, 30.33, 1565.38),
				Vector3.new(1309.83, 30.33, 1588.09),
				Vector3.new(1281.66, 30.33, 1534.83),
			},
		},
		{
			minLevel = 10,
			questPos = Vector3.new(-1681.92, 50.14, 178.89),
			questName = "JungleQuest",
			questIndex = 1,
			keyword = "monkey",
			mobName = "Monkey",
			points = {
				stage2Point(-1450.63, 30.50, 307.06),
				stage2Point(-1300.36, 18.46, 84.38),
				stage2Point(-1521.08, 30.50, 160.71),
				stage2Point(-1635.37, 30.50, 24.50),
				stage2Point(-1758.92, 30.50, -28.26),
				stage2Point(-1867.08, 30.50, 23.44),
			},
		},
		{
			minLevel = 15,
			questPos = Vector3.new(-1681.92, 50.14, 178.89),
			questName = "JungleQuest",
			questIndex = 2,
			keyword = "gorilla",
			mobName = "Gorilla",
			points = {
				stage2Point(-1401.53, 26.70, -464.20),
				stage2Point(-1386.77, 13.97, -579.97),
				stage2Point(-1197.51, 16.70, -684.85),
				stage2Point(-1267.82, 13.97, -466.18),
			},
		},
		{
			minLevel = 30,
			questPos = Vector3.new(-1150.24, 17.37, 3860.15),
			questName = "BuggyQuest1",
			questIndex = 1,
			keyword = "pirate",
			mobName = "Pirate",
			points = {
				stage2Point(-1125.57, 17.37, 3962.17),
				stage2Point(-1177.78, 17.37, 4024.27),
				stage2Point(-1320.00, 17.37, 3971.52),
				stage2Point(-1289.63, 17.37, 3885.28),
			},
		},
		{
			minLevel = 40,
			questPos = Vector3.new(-1150.24, 17.37, 3860.15),
			questName = "BuggyQuest1",
			questIndex = 2,
			keyword = "brute",
			mobName = "Brute",
			points = {
				stage2Point(-945.51, 27.22, 4386.89),
				stage2Point(-1095.00, 27.22, 4443.90),
				stage2Point(-1088.79, 27.22, 4346.48),
				stage2Point(-1309.74, 27.22, 4403.89),
				stage2Point(-1440.57, 27.22, 4356.64),
				stage2Point(-1349.72, 27.22, 4284.39),
			},
		},
		{
			minLevel = 60,
			questPos = Vector3.new(920.31, 5.97, 4204.49),
			questName = "DesertQuest",
			questIndex = 1,
			keyword = "desert bandit",
			mobName = "Desert Bandit",
			points = {
				stage2Point(905.75, 5.97, 4466.55),
				stage2Point(865.15, 5.97, 4537.11),
				stage2Point(938.21, 5.97, 4545.50),
				stage2Point(996.67, 5.97, 4493.83),
			},
		},
		{
			minLevel = 75,
			questPos = Vector3.new(920.31, 5.97, 4204.49),
			questName = "DesertQuest",
			questIndex = 2,
			keyword = "desert officer",
			mobName = "Desert Officer",
			points = {
				stage2Point(1524.04, 13.80, 4098.80),
				stage2Point(1607.35, 13.80, 4112.16),
				stage2Point(1611.55, 13.80, 4189.05),
				stage2Point(1544.36, 13.80, 4240.69),
			},
		},
		{
			minLevel = 90,
			questPos = Vector3.new(1400.21, 78.10, -1307.74),
			questName = "SnowQuest",
			questIndex = 1,
			keyword = "snow bandit",
			mobName = "Snow Bandit",
			points = {
				stage2Point(1265.80, 78.10, -1392.94),
				stage2Point(1429.79, 78.10, -1442.70),
				stage2Point(1364.06, 78.10, -1428.58),
				stage2Point(1515.27, 78.10, -1505.88),
				stage2Point(1506.83, 78.10, -1396.99),
			},
		},
		{
			minLevel = 100,
			questPos = Vector3.new(1400.21, 78.10, -1307.74),
			questName = "SnowQuest",
			questIndex = 2,
			keyword = "snowman",
			mobName = "Snowman",
			points = {
				stage2Point(1147.48, 97.46, -1541.57),
				stage2Point(1120.00, 97.46, -1675.63),
				stage2Point(1268.43, 97.46, -1655.02),
				stage2Point(1248.41, 97.46, -1555.21),
			},
		},
		{
			minLevel = 120,
			questPos = Vector3.new(-4698.36, 5.95, 4222.84),
			questName = "MarineQuest2",
			questIndex = 1,
			keyword = "chief petty",
			mobName = "Chief Petty Officer",
			points = {
				stage2Point(-4826.77, 14.28, 4195.07),
				stage2Point(-4937.32, 5.95, 3996.16),
				stage2Point(-4766.42, 14.28, 4298.16),
				stage2Point(-4807.37, 14.28, 4446.29),
				stage2Point(-4651.75, 5.95, 4530.23),
			},
		},
		{
			minLevel = 150,
			questPos = Vector3.new(-5404.98, 410.80, -691.11),
			questName = "SkyQuest",
			questIndex = 1,
			keyword = "sky bandit",
			mobName = "Sky Bandit",
			points = {
				stage2Point(-5229.61, 279.46, -1071.94),
				stage2Point(-5159.39, 279.26, -920.01),
				stage2Point(-4966.26, 279.46, -1130.74),
				stage2Point(-5014.64, 279.45, -986.33),
			},
		},
		{
			minLevel = 175,
			questPos = Vector3.new(-5404.98, 410.80, -691.11),
			questName = "SkyQuest",
			questIndex = 2,
			keyword = "dark master",
			mobName = "Dark Master",
			points = {
				stage2Point(-5266.24, 501.58, -459.05),
				stage2Point(-5201.32, 501.58, -345.85),
				stage2Point(-5284.11, 501.58, -224.83),
				stage2Point(-5412.61, 501.58, -368.47),
			},
		},
		{
			minLevel = 190,
			questPos = Vector3.new(5204.91, 19.62, 736.0),
			questName = "PrisonerQuest",
			questIndex = 1,
			keyword = "prisoner",
			mobName = "Prisoner",
			points = {
				stage2Point(5052.37, 10.39, 568.21),
				stage2Point(5197.53, 9.57, 413.92),
				stage2Point(5282.44, 9.57, 392.91),
				stage2Point(5372.14, 10.39, 463.86),
				stage2Point(5450.61, 10.39, 506.76),
			},
		},
		{
			minLevel = 210,
			questPos = Vector3.new(5204.91, 19.62, 736.0),
			questName = "PrisonerQuest",
			questIndex = 2,
			keyword = "dangerous prisoner",
			mobName = "Dangerous Prisoner",
			points = {
				stage2Point(5274.37, 19.94, 680.62),
				stage2Point(5388.52, 19.94, 675.91),
				stage2Point(5392.6, 19.94, 797.79),
				stage2Point(5276.56, 19.94, 797.46),
			},
		},
		{
			minLevel = 250,
			questPos = Vector3.new(-1346.4, 12.55, -2926.32),
			questName = "ColosseumQuest",
			questIndex = 1,
			keyword = "toga warrior",
			mobName = "Toga Warrior",
			points = {
				stage2Point(-1536.91, 12.28, -2786.52),
				stage2Point(-1619.62, 12.28, -2673.38),
				stage2Point(-1692.13, 12.28, -2634.27),
				stage2Point(-1829.52, 12.28, -2667.69),
				stage2Point(-1823.41, 12.28, -2736.07),
			},
		},
		{
			minLevel = 275,
			questPos = Vector3.new(-1346.4, 12.55, -2926.32),
			questName = "ColosseumQuest",
			questIndex = 2,
			keyword = "gladiator",
			mobName = "Gladiator",
			points = {
				stage2Point(-1117.5, 12.28, -3013.79),
				stage2Point(-1255.96, 12.28, -3061.62),
				stage2Point(-1239.75, 12.28, -3237.94),
				stage2Point(-1145.65, 12.28, -3330.58),
				stage2Point(-1209.63, 12.28, -3380.41),
			},
		},
		{
			minLevel = 300,
			questPos = Vector3.new(-5318.07, 18.54, 8485.59),
			questName = "MagmaQuest",
			questIndex = 1,
			keyword = "military soldier",
			mobName = "Military Soldier",
			points = {
				stage2Point(-5270.47, 18.54, 8548.07),
				stage2Point(-5341.61, 18.54, 8628.83),
				stage2Point(-5411.45, 18.54, 8424.49),
				stage2Point(-5654.39, 18.54, 8325.09),
			},
		},
		{
			minLevel = 325,
			questPos = Vector3.new(-5318.07, 18.54, 8485.59),
			questName = "MagmaQuest",
			questIndex = 2,
			keyword = "military spy",
			mobName = "Military Spy",
			points = {
				stage2Point(-5922.76, 77.39, 8735.72),
				stage2Point(-5764.28, 77.39, 8817.35),
				stage2Point(4040.57, 2.09, -1814.77),
				stage2Point(4046.51, -3.99, -1800.98),
			},
		},
		{
			minLevel = 375,
			questPos = Vector3.new(60912.77, 25.01, 1443.2),
			questName = "FishmanQuest",
			questIndex = 1,
			keyword = "fishman warrior",
			mobName = "Fishman Warrior",
			preSteps = {
				{ pos = Vector3.new(4050.31104, -1.68800354, -1814.12402), untilCity = true, unlessInCity = true },
				{ pos = Vector3.new(61403.95, 25.01, 1632.32) },
			},
			points = {
				stage2Point(60823.59, 25.0, 1418.21),
				stage2Point(60735.75, 25.0, 1330.87),
			},
		},
		{
			minLevel = 400,
			questPos = Vector3.new(60912.77, 25.01, 1443.2),
			questName = "FishmanQuest",
			questIndex = 2,
			keyword = "fishman commando",
			mobName = "Fishman Commando",
			preSteps = {
				{ pos = Vector3.new(4050.31104, -1.68800354, -1814.12402), untilCity = true, unlessInCity = true },
				{ pos = Vector3.new(61403.95, 25.01, 1632.32) },
			},
			points = {
				stage2Point(61841.19, 25.0, 1394.73),
				stage2Point(61936.78, 25.0, 1223.77),
				stage2Point(62001.82, 25.0, 1377.58),
			},
		},
		{
			minLevel = 450,
			questPos = Vector3.new(-4384.33, 1087.2, -446.92),
			questName = "SkyExp1Quest",
			questIndex = 1,
			keyword = "guard",
			mobName = "God's Guard",
			points = {
				stage2Point(-4181.55, 1087.2, -278.51),
				stage2Point(-4082.0, 1087.2, -415.09),
				stage2Point(-4220.42, 1087.2, -554.31),
			},
		},
		{
			minLevel = 475,
			questPos = Vector3.new(-5951.59, 5469.23, 2086.71),
			questName = "SkyExp1Quest",
			questIndex = 2,
			keyword = "shanda",
			mobName = "Shanda",
			preSteps = {
				{ pos = Vector3.new(-4233.25, 1092.53, -365.78), clicks = 3 },
				{ pos = Vector3.new(-4203.21, 1092.53, -367.57), clicks = 5 },
			},
			points = {
				stage2Point(-5888.99, 5469.23, 1906.6),
				stage2Point(-5998.42, 5469.23, 1739.33),
				stage2Point(-6007.95, 5469.23, 1850.77),
			},
		},
		{
			minLevel = 525,
			questPos = Vector3.new(-7030.36, 5591.98, 1351.84),
			questName = "SkyExp2Quest",
			questIndex = 1,
			keyword = "royal squad",
			mobName = "Royal Squad",
			points = {
				stage2Point(-6888.64, 5552.62, 1268.74),
				stage2Point(-6700.92, 5549.54, 1309.38),
				stage2Point(-6708.3, 5549.54, 1163.3),
				stage2Point(-6797.13, 5549.54, 1095.81),
			},
		},
		{
			minLevel = 550,
			questPos = Vector3.new(-7134.89, 5540.65, 1046.58),
			questName = "SkyExp2Quest",
			questIndex = 2,
			keyword = "royal soldier",
			mobName = "Royal Soldier",
			points = {
				stage2Point(-7156.14, 5540.65, 921.75),
				stage2Point(-6941.8, 5540.65, 843.96),
				stage2Point(-6935.91, 5540.65, 962.85),
			},
		},
		{
			minLevel = 625,
			questPos = Vector3.new(5260.06, 76.16, 4088.29),
			questName = "FountainQuest",
			questIndex = 1,
			keyword = "galley pirate",
			mobName = "Galley Pirates",
			points = {
				stage2Point(5381.94, 76.16, 3981.61),
				stage2Point(5462.83, 76.16, 4116.26),
				stage2Point(5683.38, 76.16, 4062.1),
				stage2Point(5717.1, 76.16, 3932.84),
				stage2Point(5829.06, 76.16, 3966.86),
			},
		},
		{
			minLevel = 650,
			questPos = Vector3.new(5260.06, 76.16, 4088.29),
			questName = "FountainQuest",
			questIndex = 2,
			keyword = "galley captain",
			mobName = "Galley Captain",
			points = {
				stage2Point(5397.02, 76.16, 4692.68),
				stage2Point(5389.67, 76.16, 4844.27),
				stage2Point(5535.42, 76.16, 4884.91),
				stage2Point(5641.89, 76.16, 4750.83),
				stage2Point(5758.95, 76.16, 4711.14),
				stage2Point(5847.1, 76.16, 4834.45),
			},
		},
	}

	local SecondSeaMobs = {
		{Level = 700,  NPC = "Area 1 Quest Giver",     QuestName = "Area1Quest",        QuestIndex = 1, Mob = "Raider"},
		{Level = 725,  NPC = "Area 1 Quest Giver",     QuestName = "Area1Quest",        QuestIndex = 2, Mob = "Mercenary"},
		{Level = 775,  NPC = "Area 2 Quest Giver",     QuestName = "Area2Quest",        QuestIndex = 1, Mob = "Swan Pirate"},
		{Level = 800,  NPC = "Area 2 Quest Giver",     QuestName = "Area2Quest",        QuestIndex = 2, Mob = "Factory Staff"},
		{Level = 875,  NPC = "Marine Quest Giver",     QuestName = "MarineQuest3",      QuestIndex = 1, Mob = "Marine Lieutenant"},
		{Level = 900,  NPC = "Marine Quest Giver",     QuestName = "MarineQuest3",      QuestIndex = 2, Mob = "Marine Captain"},
		{Level = 950,  NPC = "Graveyard Quest Giver",  QuestName = "ZombieQuest",       QuestIndex = 1, Mob = "Zombie"},
		{Level = 975,  NPC = "Graveyard Quest Giver",  QuestName = "ZombieQuest",       QuestIndex = 2, Mob = "Vampire"},
		{Level = 1000, NPC = "Snow Quest Giver",       QuestName = "SnowMountainQuest", QuestIndex = 1, Mob = "Snow Trooper"},
		{Level = 1050, NPC = "Snow Quest Giver",       QuestName = "SnowMountainQuest", QuestIndex = 2, Mob = "Winter Warrior"},
		{Level = 1100, NPC = "Ice Quest Giver",        QuestName = "IceSideQuest",      QuestIndex = 1, Mob = "Lab Subordinate"},
		{Level = 1125, NPC = "Ice Quest Giver",        QuestName = "IceSideQuest",      QuestIndex = 2, Mob = "Horned Warrior"},
		{Level = 1175, NPC = "Fire Quest Giver",       QuestName = "FireSideQuest",     QuestIndex = 1, Mob = "Magma Ninja"},
		{Level = 1200, NPC = "Fire Quest Giver",       QuestName = "FireSideQuest",     QuestIndex = 2, Mob = "Lava Pirate"},
		{Level = 1250, NPC = "Rear Crew Quest Giver",  QuestName = "ShipQuest1",        QuestIndex = 1, Mob = "Ship Deckhand"},
		{Level = 1275, NPC = "Rear Crew Quest Giver",  QuestName = "ShipQuest1",        QuestIndex = 2, Mob = "Ship Engineer"},
		{Level = 1300, NPC = "Front Crew Quest Giver", QuestName = "ShipQuest2",        QuestIndex = 1, Mob = "Ship Steward"},
		{Level = 1325, NPC = "Front Crew Quest Giver", QuestName = "ShipQuest2",        QuestIndex = 2, Mob = "Ship Officer"},
		{Level = 1350, NPC = "Frost Quest Giver",      QuestName = "FrostQuest",        QuestIndex = 1, Mob = "Arctic Warrior"},
		{Level = 1375, NPC = "Frost Quest Giver",      QuestName = "FrostQuest",        QuestIndex = 2, Mob = "Snow Lurker"},
		{Level = 1425, NPC = "Forgotten Quest Giver",  QuestName = "ForgottenQuest",    QuestIndex = 1, Mob = "Sea Soldier"},
		{Level = 1450, NPC = "Forgotten Quest Giver",  QuestName = "ForgottenQuest",    QuestIndex = 2, Mob = "Water Fighter"}
	}

	local SECOND_SEA_STAGES = {}
	for _, e in ipairs(SecondSeaMobs) do
		table.insert(SECOND_SEA_STAGES, {
			minLevel = e.Level,
			questName = e.QuestName,
			questIndex = e.QuestIndex,
			keyword = string.lower(e.Mob),
			mobName = e.Mob,
			npcName = e.NPC,
		})
	end

	local ThirdSeaQuests = {
		{Level = 1500, Island = "Port Town", NPC = "Pirate Port Quest Giver", QuestName = "PiratePortQuest", QuestIndex = 1, Monster = "Pirate Millionaire"},
		{Level = 1525, Island = "Port Town", NPC = "Pirate Port Quest Giver", QuestName = "PiratePortQuest", QuestIndex = 2, Monster = "Pistol Billionaire"},
		{Level = 1575, Island = "Hydra Island", NPC = "Dragon Crew Quest Giver", QuestName = "DragonCrewQuest", QuestIndex = 1, Monster = "Dragon Crew Warrior"},
		{Level = 1600, Island = "Hydra Island", NPC = "Dragon Crew Quest Giver", QuestName = "DragonCrewQuest", QuestIndex = 2, Monster = "Dragon Crew Archer"},
		{Level = 1625, Island = "Hydra Island", NPC = "Hydra Town Quest Giver", QuestName = "VenomCrewQuest", QuestIndex = 1, Monster = "Hydra Enforcer"},
		{Level = 1650, Island = "Hydra Island", NPC = "Hydra Town Quest Giver", QuestName = "VenomCrewQuest", QuestIndex = 2, Monster = "Venomous Assailant"},
		{Level = 1700, Island = "Great Tree", NPC = "Marine Tree Quest Giver", QuestName = "MarineTreeIsland", QuestIndex = 1, Monster = "Marine Commodore"},
		{Level = 1725, Island = "Great Tree", NPC = "Marine Tree Quest Giver", QuestName = "MarineTreeIsland", QuestIndex = 2, Monster = "Marine Rear Admiral"},
		{Level = 1775, Island = "Floating Turtle", NPC = "Turtle Adventure Quest Giver", QuestName = "DeepForestIsland3", QuestIndex = 1, Monster = "Fishman Raider"},
		{Level = 1800, Island = "Floating Turtle", NPC = "Turtle Adventure Quest Giver", QuestName = "DeepForestIsland3", QuestIndex = 2, Monster = "Fishman Captain"},
		{Level = 1825, Island = "Floating Turtle", NPC = "Deep Forest Quest Giver", QuestName = "DeepForestIsland", QuestIndex = 1, Monster = "Forest Pirate"},
		{Level = 1850, Island = "Floating Turtle", NPC = "Deep Forest Quest Giver", QuestName = "DeepForestIsland", QuestIndex = 2, Monster = "Mythological Pirate"},
		{Level = 1900, Island = "Floating Turtle", NPC = "Deep Forest Area 2 Quest Giver", QuestName = "DeepForestIsland2", QuestIndex = 1, Monster = "Jungle Pirate"},
		{Level = 1925, Island = "Floating Turtle", NPC = "Deep Forest Area 2 Quest Giver", QuestName = "DeepForestIsland2", QuestIndex = 2, Monster = "Musketeer Pirate"},
		{Level = 1975, Island = "Haunted Castle", NPC = "Haunted Castle Quest Giver 1", QuestName = "HauntedQuest1", QuestIndex = 1, Monster = "Reborn Skeleton"},
		{Level = 2000, Island = "Haunted Castle", NPC = "Haunted Castle Quest Giver 1", QuestName = "HauntedQuest1", QuestIndex = 2, Monster = "Living Zombie"},
		{Level = 2025, Island = "Haunted Castle", NPC = "Haunted Castle Quest Giver 2", QuestName = "HauntedQuest2", QuestIndex = 1, Monster = "Demonic Soul"},
		{Level = 2050, Island = "Haunted Castle", NPC = "Haunted Castle Quest Giver 2", QuestName = "HauntedQuest2", QuestIndex = 2, Monster = "Posessed Mummy"},
		{Level = 2075, Island = "Sea of Treats", NPC = "Peanut Quest Giver", QuestName = "NutsIslandQuest", QuestIndex = 1, Monster = "Peanut Scout"},
		{Level = 2100, Island = "Sea of Treats", NPC = "Peanut Quest Giver", QuestName = "NutsIslandQuest", QuestIndex = 2, Monster = "Peanut President"},
		{Level = 2125, Island = "Sea of Treats", NPC = "Ice Cream Quest Giver", QuestName = "IceCreamIslandQuest", QuestIndex = 1, Monster = "Ice Cream Chef"},
		{Level = 2150, Island = "Sea of Treats", NPC = "Ice Cream Quest Giver", QuestName = "IceCreamIslandQuest", QuestIndex = 2, Monster = "Ice Cream Commander"},
		{Level = 2200, Island = "Sea of Treats", NPC = "Cake Quest Giver 1", QuestName = "CakeQuest1", QuestIndex = 1, Monster = "Cookie Crafter"},
		{Level = 2225, Island = "Sea of Treats", NPC = "Cake Quest Giver 1", QuestName = "CakeQuest1", QuestIndex = 2, Monster = "Cake Guard"},
		{Level = 2250, Island = "Sea of Treats", NPC = "Cake Quest Giver 2", QuestName = "CakeQuest2", QuestIndex = 1, Monster = "Baking Staff"},
		{Level = 2275, Island = "Sea of Treats", NPC = "Cake Quest Giver 2", QuestName = "CakeQuest2", QuestIndex = 2, Monster = "Head Baker"},
		{Level = 2300, Island = "Sea of Treats", NPC = "Chocolate Quest Giver 1", QuestName = "ChocQuest1", QuestIndex = 1, Monster = "Cocoa Warrior"},
		{Level = 2325, Island = "Sea of Treats", NPC = "Chocolate Quest Giver 1", QuestName = "ChocQuest1", QuestIndex = 2, Monster = "Chocolate Bar Battler"},
		{Level = 2350, Island = "Sea of Treats", NPC = "Chocolate Quest Giver 2", QuestName = "ChocQuest2", QuestIndex = 1, Monster = "Sweet Thief"},
		{Level = 2375, Island = "Sea of Treats", NPC = "Chocolate Quest Giver 2", QuestName = "ChocQuest2", QuestIndex = 2, Monster = "Candy Rebel"},
		{Level = 2400, Island = "Sea of Treats", NPC = "Candy Cane Quest Giver", QuestName = "CandyQuest1", QuestIndex = 1, Monster = "Candy Pirate"},
		{Level = 2425, Island = "Sea of Treats", NPC = "Candy Cane Quest Giver", QuestName = "CandyQuest1", QuestIndex = 2, Monster = "Snow Demon"},
		{Level = 2450, Island = "Tiki Outpost", NPC = "Tiki Quest Giver 1", QuestName = "TikiQuest1", QuestIndex = 1, Monster = "Isle Outlaw"},
		{Level = 2475, Island = "Tiki Outpost", NPC = "Tiki Quest Giver 1", QuestName = "TikiQuest1", QuestIndex = 2, Monster = "Island Boy"},
		{Level = 2500, Island = "Tiki Outpost", NPC = "Tiki Quest Giver 2", QuestName = "TikiQuest2", QuestIndex = 1, Monster = "Sun-kissed Warrior"},
		{Level = 2525, Island = "Tiki Outpost", NPC = "Tiki Quest Giver 2", QuestName = "TikiQuest2", QuestIndex = 2, Monster = "Isle Champion"},
		{Level = 2550, Island = "Tiki Outpost", NPC = "Tiki Quest Giver 3", QuestName = "TikiQuest3", QuestIndex = 1, Monster = "Serpent Hunter"},
		{Level = 2575, Island = "Tiki Outpost", NPC = "Tiki Quest Giver 3", QuestName = "TikiQuest3", QuestIndex = 2, Monster = "Skull Slayer"},
		{Level = 2600, Island = "Submerged Island", NPC = "Submerged Quest Giver 1", QuestName = "SubmergedQuest1", QuestIndex = 1, Monster = "Reef Bandit"},
		{Level = 2625, Island = "Submerged Island", NPC = "Submerged Quest Giver 1", QuestName = "SubmergedQuest1", QuestIndex = 2, Monster = "Coral Pirate"},
		{Level = 2650, Island = "Submerged Island", NPC = "Submerged Quest Giver 2", QuestName = "SubmergedQuest2", QuestIndex = 1, Monster = "Sea Chanter"},
		{Level = 2675, Island = "Submerged Island", NPC = "Submerged Quest Giver 2", QuestName = "SubmergedQuest2", QuestIndex = 2, Monster = "Ocean Prophet"},
		{Level = 2700, Island = "Submerged Island", NPC = "Submerged Quest Giver 3", QuestName = "SubmergedQuest3", QuestIndex = 1, Monster = "High Disciple"},
		{Level = 2725, Island = "Submerged Island", NPC = "Submerged Quest Giver 3", QuestName = "SubmergedQuest3", QuestIndex = 2, Monster = "Grand Devotee"},
	}

	local THIRD_SEA_STAGES = {}
	for _, e in ipairs(ThirdSeaQuests) do
		table.insert(THIRD_SEA_STAGES, {
			minLevel = e.Level,
			questName = e.QuestName,
			questIndex = e.QuestIndex,
			keyword = string.lower(e.Monster),
			mobName = e.Monster,
			npcName = e.NPC,
		})
	end

	local SEA1_CAP_LEVEL = 625

	local SEA2_CAP_LEVEL = 1450

	local farmToken = 0
	local mover = { target = nil, arrived = false }
	shared.WindowUI_mover = mover

	local function getLevel()
		local data = player:FindFirstChild("Data")
		local lv = data and data:FindFirstChild("Level")
		return lv and tonumber(lv.Value) or nil
	end

	local function isSecondSea()
		return game.PlaceId == 4442272183 or game.PlaceId == 79091703265657
			or game.GameId == 4442272183 or game.GameId == 79091703265657
			or shared.WindowUI_sea == 2
	end

	local function isThirdSea()
		return game.PlaceId == 7449423635 or game.PlaceId == 100117331123089
			or game.GameId == 7449423635 or game.GameId == 100117331123089
			or shared.WindowUI_sea == 3
	end

	local function pickFrom(list, level)
		local best = list[1]
		for _, st in ipairs(list) do
			if level >= st.minLevel then best = st end
		end
		return best
	end

	local function pickStageAuto()
		local level = getLevel() or 1
		if isThirdSea() then
			return pickFrom(THIRD_SEA_STAGES, level)
		end
		if isSecondSea() then
			if level > SEA2_CAP_LEVEL then level = SEA2_CAP_LEVEL end
			return pickFrom(SECOND_SEA_STAGES, level)
		end
		if level > SEA1_CAP_LEVEL then level = SEA1_CAP_LEVEL end
		return pickFrom(STAGES, level)
	end

	-- "Test" task selection: located on the Webhook (Account) page (only names in that page's list are available); farm the selected task.
	-- Select "Automatic" or a name not in the list to use the original level-based selection.
	local testStage = nil

	local function pickStage()
		if testStage then return testStage end
		return pickStageAuto()
	end

	shared.WindowUI_buildTestPicker = function(wp)
		local list = isThirdSea() and THIRD_SEA_STAGES or (isSecondSea() and SECOND_SEA_STAGES or STAGES)
		local S = shared.WindowUI_save
		local testKey = S.makeKey(wp, "Test")
		local headBtn, listFrame
		local function label(st)
			return "Lv" .. tostring(st.minLevel) .. "  " .. tostring(st.mobName)
		end
		local function setTest(st, silent)
			testStage = st
			if headBtn then headBtn.Text = "Test:  " .. (st and label(st) or "Automatic (By Level)") end
			if not silent then S.set(testKey, st and st.mobName or "") end
		end
		headBtn = addButton(wp, "Test: Automatic (By Level)", function()
			listFrame.Visible = not listFrame.Visible
		end)
		headBtn.LayoutOrder = 90000
		listFrame = Instance.new("Frame")
		listFrame.Name = "TestQuestList"
		listFrame.Size = UDim2.new(1, 0, 0, 0)
		listFrame.AutomaticSize = Enum.AutomaticSize.Y
		listFrame.BackgroundTransparency = 1
		listFrame.Visible = false
		local lay = Instance.new("UIListLayout")
		lay.Padding = UDim.new(0, 6)
		lay.SortOrder = Enum.SortOrder.LayoutOrder
		lay.Parent = listFrame
		listFrame.Parent = wp
		listFrame.LayoutOrder = 90001
		addButton(listFrame, "Automatic (By Level)", function()
			setTest(nil)
			listFrame.Visible = false
		end)
		for _, st in ipairs(list) do
			addButton(listFrame, label(st), function()
				setTest(st)
				listFrame.Visible = false
			end)
		end
		S.rows[#S.rows + 1] = { key = testKey, apply = function(v)
			if type(v) ~= "string" or v == "" then setTest(nil, true) return end
			for _, st in ipairs(list) do
				if st.mobName == v then setTest(st, true) return end
			end
		end }
	end

	local function holdAt(root, pos)
		root.CFrame = CFrame.new(pos) * (mover.facing or root.CFrame.Rotation)
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
	end

	local autoNoclip = false

	shared.WindowUI_respawnUntil = 0
	player.CharacterAdded:Connect(function()
		shared.WindowUI_respawnUntil = os.clock() + 1
		mover.arrived = false
	end)

	local CITY_EXIT_POS = Vector3.new(61170.0469, -2, 1952.83398)
	local CITY_ENTRY_POS = Vector3.new(4050.31104, -1.68800354, -1814.12402)
	local CITY_EXIT_WAIT = 2
	local function posInCity(pos)
		return pos ~= nil and pos.X > 58000 and pos.X < 64000 and pos.Z > 0 and pos.Z < 3500
	end
	local exitPhase = nil
	local exitWaitUntil = 0

	RunService.Heartbeat:Connect(function(dt)
		if os.clock() < (shared.WindowUI_respawnUntil or 0) then return end
		if shared.WindowUI_fruitBusy or shared.WindowUI_berryBusy or shared.WindowUI_chestBusy then return end
		local realTarget = mover.dodgeTarget or mover.target
		local wantFly = realTarget ~= nil and player.Character ~= nil
		if wantFly ~= autoNoclip then
			autoNoclip = wantFly
			local fw = shared.WindowUI_flyWater
			if fw then
				if wantFly then fw.acquire("mover") else fw.release("mover") end
			end
		end
		local target = realTarget
		local exiting = false

		-- Entering or leaving Underwater City / Cursed Ship: go to the entrance/exit and wait for teleportation.
		do
			local c0 = player.Character
			local r0 = c0 and c0:FindFirstChild("HumanoidRootPart")
			if realTarget and r0 and shared.WindowUI_zoneGoal then
				local zg = shared.WindowUI_zoneGoal(r0.Position, realTarget)
				if zg then target, exiting = zg, true end
			end
		end

		if not target then return end
		local c = player.Character
		local root = c and c:FindFirstChild("HumanoidRootPart")
		local hum = c and c:FindFirstChildOfClass("Humanoid")
		if not root or not hum or hum.Health <= 0 then return end

		if exiting then
			local delta = target - root.Position
			local step = (shared.WindowUI_flySpeed or FARM_SPEED) * dt
			if delta.Magnitude <= step then
				holdAt(root, target)
			else
				holdAt(root, root.Position + delta.Unit * step)
			end
			mover.arrived = false
			return
		end
		if mover.dodgeTarget or mover.arrived then
			holdAt(root, target)
			return
		end
		local delta = target - root.Position
		local step = (mover.speedOverride or shared.WindowUI_flySpeed or FARM_SPEED) * dt
		if delta.Magnitude <= step then
			holdAt(root, target)
			mover.arrived = true
			mover.speedOverride = nil
		else
			holdAt(root, root.Position + delta.Unit * step)
		end
	end)

	RunService:BindToRenderStep("WindowUI_face", Enum.RenderPriority.Camera.Value + 1, function()
		local facing = mover.facing
		if not facing or not mover.target or shared.WindowUI_fruitBusy or shared.WindowUI_berryBusy or shared.WindowUI_chestBusy then return end
		local c = player.Character
		local root = c and c:FindFirstChild("HumanoidRootPart")
		if not root then return end
		root.CFrame = CFrame.new(root.Position) * facing
		if mover.arrived then
			local cam = workspace.CurrentCamera
			if cam then
				local look = facing.LookVector
				local camPos = root.Position - look * 10
				cam.CFrame = CFrame.lookAt(camPos, camPos + look)
			end
		end
	end)

	local function findQuestGui()
		local node = playerGui
		for _, name in ipairs({ "HUDRoot", "Root", "HUD", "CoreSafeArea", "QuestWindow" }) do
			node = node and node:FindFirstChild(name)
		end
		if node then return node end
		local any = playerGui:FindFirstChild("QuestWindow", true)
		if any and any:IsA("GuiObject") then return any end
		return nil
	end

	local function questActive()
		local q = findQuestGui()
		return q ~= nil and q.Visible == true
	end

	local function questText()
		local q = findQuestGui()
		if not q then return "" end
		for _, d in ipairs(q:GetDescendants()) do
			if d:IsA("TextLabel") and string.match(d.Text, "%(%d+%s*/%s*%d+%)") then
				return d.Text
			end
		end
		return ""
	end

	local function questFinished()
		local q = findQuestGui()
		if not q or not q.Visible then return true end
		for _, d in ipairs(q:GetDescendants()) do
			if d:IsA("TextLabel") and d.Visible then
				local cur, max = string.match(d.Text, "%((%d+)%s*/%s*(%d+)%)")
				if cur and max and tonumber(max) > 0 and tonumber(cur) >= tonumber(max) then
					return true
				end
			end
		end
		return false
	end

	local function questMatches(stage)
		local text = string.lower(questText())
		if text == "" then return true end
		return string.find(text, stage.keyword, 1, true) ~= nil
	end

	local function equipMelee()
		if os.clock() < (shared.WindowUI_respawnUntil or 0) then return end
		local tip = shared.WindowUI_weaponTip or "Melee"
		local c = player.Character
		local hum = c and c:FindFirstChildOfClass("Humanoid")
		if not hum or hum.Health <= 0 then return end
		local held = c:FindFirstChildOfClass("Tool")
		if held and held.ToolTip == tip then return end
		for _, tool in ipairs(player.Backpack:GetChildren()) do
			if tool:IsA("Tool") and tool.ToolTip == tip then
				hum:EquipTool(tool)
				return
			end
		end
	end

	local function equipByName(word)
		local c = player.Character
		local hum = c and c:FindFirstChildOfClass("Humanoid")
		if not hum or hum.Health <= 0 then return false end
		local function isIt(t)
			return t:IsA("Tool") and string.find(string.lower(t.Name), word, 1, true) ~= nil
		end
		for _, t in ipairs(c:GetChildren()) do
			if isIt(t) then return true end
		end
		for _, t in ipairs(player.Backpack:GetChildren()) do
			if isIt(t) then
				hum:EquipTool(t)
				return true
			end
		end
		return false
	end

	local function equipTorch() return equipByName("torch") end
	local function equipCup() return equipByName("cup") end
	local function equipRelic() return equipByName("relic") end

	-- Check the inventory (same method used by the webhook); this is not a Tool equipped or stored in the Backpack.
	local function readInventoryList()
		local list = shared.WindowUI_itemList and shared.WindowUI_itemList()
		if list then return list end
		local remotes = ReplicatedStorage:FindFirstChild("Remotes")
		local commF = remotes and remotes:FindFirstChild("CommF_")
		if not commF then return nil end
		local ok, inv = pcall(function() return commF:InvokeServer("getInventory") end)
		if ok and type(inv) == "table" and next(inv) ~= nil then return inv end
		return nil
	end

	local function hasTool(word)
		local function isIt(t)
			return t:IsA("Tool") and string.find(string.lower(t.Name), word, 1, true) ~= nil
		end
		local c = player.Character
		if c then
			for _, t in ipairs(c:GetChildren()) do
				if isIt(t) then return true end
			end
		end
		for _, t in ipairs(player.Backpack:GetChildren()) do
			if isIt(t) then return true end
		end
		return false
	end

	local function hasSaber()
		local inv = readInventoryList()
		if inv then
			for _, it in pairs(inv) do
				if type(it) == "table" and it.Name and string.lower(tostring(it.Name)) == "saber" then
					return true
				end
			end
			return false
		end
		return hasTool("saber")
	end

	local function getCommF()
		local remotes = ReplicatedStorage:FindFirstChild("Remotes")
		return remotes and remotes:FindFirstChild("CommF_")
	end

	local function startQuestRemote(stage)
		local args = {
			[1] = "StartQuest",
			[2] = stage.questName,
			[3] = stage.questIndex,
		}
		return pcall(function()
			return game:GetService("ReplicatedStorage").Remotes.CommF_:InvokeServer(unpack(args))
		end)
	end

	local function abandonQuestRemote()
		local commF = getCommF()
		if not commF then return false end
		return pcall(function()
			return commF:InvokeServer("AbandonQuest")
		end)
	end

	local setSaberSwitch
	local saberToken = 0

	local function interactNearby(radius, onlyNearest, npcName)
		local function belongsTo(d, name)
			if d:IsA("ProximityPrompt") and (d.ObjectText == name or d.ActionText == name) then return true end
			local a = d.Parent
			while a and a ~= workspace do
				if a.Name == name then return true end
				a = a.Parent
			end
			return false
		end
		local c = player.Character
		local root = c and c:FindFirstChild("HumanoidRootPart")
		if not root then return 0 end
		local found, around = {}, {}
		for _, d in ipairs(workspace:GetDescendants()) do
			local isPrompt = d:IsA("ProximityPrompt")
			if isPrompt or d:IsA("ClickDetector") then
				local holder = d.Parent
				local p
				if holder and holder:IsA("BasePart") then
					p = holder.Position
				elseif holder and holder:IsA("Attachment") then
					p = holder.WorldPosition
				elseif holder and holder:IsA("Model") then
					p = holder:GetPivot().Position
				end
				if p then
					local dist = (p - root.Position).Magnitude
					if dist <= radius and (not npcName or belongsTo(d, npcName)) then
						table.insert(found, { obj = d, prompt = isPrompt, dist = dist })
					elseif dist <= 80 then
						table.insert(around, d:GetFullName() .. "  (" .. math.floor(dist) .. " studs)")
					end
				end
			end
		end
		table.sort(found, function(x, y) return x.dist < y.dist end)

		local pressed = 0
		for _, f in ipairs(found) do
			if (onlyNearest or npcName) and pressed >= 1 then break end
			local d = f.obj
			if f.prompt then
				pcall(function()
					d.HoldDuration = 0
					d.RequiresLineOfSight = false
					if d.MaxActivationDistance < radius then d.MaxActivationDistance = radius end
				end)
				if fireproximityprompt then
					if pcall(fireproximityprompt, d) then pressed += 1 end
				else
					if pcall(function() d:InputHoldBegin(); task.wait(0.05); d:InputHoldEnd() end) then
						pressed += 1
					end
				end
			elseif fireclickdetector then
				if pcall(fireclickdetector, d) then pressed += 1 end
			end
		end

		if pressed == 0 then
			warn("[WindowUI] interactNearby: nothing pressed within " .. radius .. " studs. Nearby (" .. #found
				.. " in range, fireproximityprompt=" .. tostring(fireproximityprompt ~= nil) .. "):\n"
				.. (#around > 0 and table.concat(around, "\n") or "(no prompt or click detector within 80 studs)"))
		end
		return pressed
	end

	local function saberClick(times, alive)
		local vim
		pcall(function() vim = game:GetService("VirtualInputManager") end)
		for _ = 1, times do
			if not alive() then return end
			local cam = workspace.CurrentCamera
			local vp = cam and cam.ViewportSize or Vector2.new(800, 600)
			local x, y = vp.X / 2, vp.Y / 2
			local c = player.Character
			local root = c and c:FindFirstChild("HumanoidRootPart")
			if mover.facing and root and cam then
				local sp, onScreen = cam:WorldToViewportPoint(root.Position + mover.facing.LookVector * 30)
				if onScreen then x, y = sp.X, sp.Y end
			end
			local ok = false
			if vim then
				ok = pcall(function()
					vim:SendMouseButtonEvent(x, y, 0, true, game, 0)
					vim:SendMouseButtonEvent(x, y, 0, false, game, 0)
				end)
			end
			if not ok and mouse1click then pcall(mouse1click) end
			task.wait(0.5)
		end
	end

	local BOSS_HEIGHT = 15.8
	local DODGE_X, DODGE_Z = 30, 30

	local deepBossCache = {}

	local function findBossModel(name, deepSearch)
		local enemies = workspace:FindFirstChild("Enemies")
		local m = enemies and enemies:FindFirstChild(name)
		if not m then
			local far = game:GetService("ReplicatedStorage"):FindFirstChild(name)
			if far and far:IsA("Model") then m = far end
		end
		if not m then
			local cached = deepBossCache[name]
			if cached and cached.Parent then m = cached end
		end
		if not m and deepSearch then
			local any = workspace:FindFirstChild(name, true)
			if any and any:IsA("Model") then m = any end
		end
		return m
	end

	local function bossIsAlive(m)
		if not m or not m.Parent then return false end
		local hum = m:FindFirstChildOfClass("Humanoid")
		return hum ~= nil and hum.Health > 0
	end

	local SKILL_DEBUG = true
	local SKILL_IGNORE = { "idle", "walk", "run", "jump", "fall", "swim", "climb", "sit", "land", "tool", "stand", "move" }
	local seenAnims = {}
	local lastAnimBeat = 0
	local function nameIsIgnored(str)
		str = string.lower(tostring(str or ""))
		for _, w in ipairs(SKILL_IGNORE) do
			if string.find(str, w, 1, true) then return true end
		end
		return false
	end
	local function bossUsingSkill(m)
		local hum = m and m:FindFirstChildOfClass("Humanoid")
		local animator = hum and (hum:FindFirstChildOfClass("Animator") or m:FindFirstChildWhichIsA("Animator", true))
		if not animator then
			if SKILL_DEBUG and not seenAnims["~noanimator"] then
				seenAnims["~noanimator"] = true
				print("[WindowUI] boss " .. tostring(m and m.Name) .. " has no Animator, the dodge cannot be triggered")
			end
			return false
		end
		local ok, tracks = pcall(function() return animator:GetPlayingAnimationTracks() end)
		if not ok then return false end
		if SKILL_DEBUG and os.clock() - lastAnimBeat > 10 then
			lastAnimBeat = os.clock()
			print("[WindowUI] boss animations playing right now: " .. #tracks)
		end
		local using = false
		for _, track in ipairs(tracks) do
			local anim = track.Animation
			local ignored = nameIsIgnored(track.Name)
				or (anim and (nameIsIgnored(anim.Name) or (anim.Parent and nameIsIgnored(anim.Parent.Name))))
			local pr = track.Priority
			local isAction = pr == Enum.AnimationPriority.Action or pr == Enum.AnimationPriority.Action2
				or pr == Enum.AnimationPriority.Action3 or pr == Enum.AnimationPriority.Action4
			local skill = (not ignored) and (isAction or not track.Looped)
			if SKILL_DEBUG then
				local key = track.Name .. "|" .. tostring(anim and anim.AnimationId)
				if not seenAnims[key] then
					seenAnims[key] = true
					print("[WindowUI] boss animation: " .. track.Name .. "  id=" .. tostring(anim and anim.AnimationId)
						.. "  priority=" .. tostring(pr) .. "  looped=" .. tostring(track.Looped) .. "  counted as skill=" .. tostring(skill))
				end
			end
			if skill then using = true end
		end
		return using
	end

	local bossFighting = 0
	local fightingBossName = nil

	player.CharacterAdded:Connect(function()
		task.wait(1.05)
		for _ = 1, 6 do
			if not (bossFighting > 0 or mover.target ~= nil) then return end
			pcall(equipMelee)
			local c = player.Character
			local held = c and c:FindFirstChildOfClass("Tool")
			if held and held.ToolTip == (shared.WindowUI_weaponTip or "Melee") then return end
			task.wait(0.5)
		end
	end)

	-- Dodge boss skills (based on Banana Cat's Auto Dodge Skill). Automatically enabled during boss fights, independent of the Spin toggle:
	-- When a boss uses a skill, BodyGyro / BodyPosition / KiBlastFireShort objects appear beneath its parts.
	-- These objects are removed when the skill ends. Therefore, listen for DescendantAdded under Enemies.
		-- As soon as one appears, fly DODGE_UP studs above the boss, wait for the object to disappear (up to DODGE_MAX_TIME seconds), then return.
	local SKILL_MARKERS = { BodyGyro = true, BodyPosition = true, KiBlastFireShort = true }
	local DODGE_UP = 200
	local DODGE_MAX_TIME = 14
	local bossSkillDodging = false
	task.spawn(function()
		local enemies = workspace:WaitForChild("Enemies")
		enemies.DescendantAdded:Connect(function(obj)
			if bossSkillDodging then return end
			if bossFighting <= 0 or not fightingBossName then return end
			if not SKILL_MARKERS[obj.Name] then return end
			local p = obj.Parent
			local model = p and p.Parent
			if not model or model.Name ~= fightingBossName then return end
			bossSkillDodging = true
			local t0 = os.clock()
			repeat
				task.wait()
			until not obj.Parent or os.clock() - t0 > DODGE_MAX_TIME or bossFighting <= 0
			if model.Name == "rip_indra" then
				-- rip_indra: after the skill ends, wait above for 1 second before descending to attack.
				task.wait(1)
			else
				if os.clock() - t0 < 2 then
					task.wait(0.5)
				end
				-- After the skill ends, wait an extra 0.5 seconds above before descending to attack.
				task.wait(0.5)
			end
			bossSkillDodging = false
		end)
	end)

	-- Some bosses cannot be approached directly; use the entrance point first (the same point used for FishmanQuest in Progression).
	local BOSS_ENTRY = {
		["Fishman Lord"] = {
			entry = Vector3.new(4050.31104, -1.68800354, -1814.12402),
			-- After reaching the entrance, keep checking whether the character has entered Underwater City; once inside, fly directly to the boss.
			skipIf = function(p) return p.X > 58000 and p.X < 64000 and p.Z > 0 and p.Z < 3500 end,
			timeout = 15,
		},
		-- Don Swan: enter through entry and leave through exit after the fight (without skipIf, no area check is performed; reaching the entrance and waiting for wait seconds counts as entry).
		["Don Swan"] = {
			entry = Vector3.new(-287.85, 305.93, 592.80),
			exit = Vector3.new(2284.47, 15.25, 910.49),
			wait = 3,
		},
	}
	local function goBossEntry(name, alive)
		local e = BOSS_ENTRY[name]
		if not e then return end
		if not e.skipIf then
			-- For entrances without area checks: if already near the boss (already inside), skip the entrance.
			local bm = findBossModel(name, false)
			local br = bossIsAlive(bm) and (bm:FindFirstChild("HumanoidRootPart") or bm.PrimaryPart)
			local myC = player.Character
			local myR = myC and myC:FindFirstChild("HumanoidRootPart")
			if br and myR then
				local d = Vector3.new(myR.Position.X - br.Position.X, 0, myR.Position.Z - br.Position.Z).Magnitude
				if d < 300 then return end
			end
			mover.target = e.entry
			mover.arrived = false
			while alive() and not mover.arrived do
				if mover.target ~= e.entry then
					mover.target = e.entry
					mover.arrived = false
				end
				task.wait(0.1)
			end
			local untilT = os.clock() + (e.wait or 3)
			while alive() and os.clock() < untilT do task.wait(0.1) end
			if alive() then
				mover.target = nil
				mover.arrived = false
			end
			return
		end
		local c = player.Character
		local root = c and c:FindFirstChild("HumanoidRootPart")
		if not root or (e.skipIf and e.skipIf(root.Position)) then return end
		local function inCity()
			local c2 = player.Character
			local r2 = c2 and c2:FindFirstChild("HumanoidRootPart")
			return r2 ~= nil and e.skipIf(r2.Position)
		end
		mover.target = e.entry
		mover.arrived = false
		-- Fly to the entrance point first (no time limit; continue until reached, even if far away).
		while alive() and not mover.arrived and not inCity() do
			if mover.target ~= e.entry then
				mover.target = e.entry
				mover.arrived = false
			end
			task.wait(0.1)
		end
		-- After reaching the entrance, check whether Underwater City has been entered; wait at most timeout seconds.
		local deadline = os.clock() + (e.timeout or 15)
		while alive() and not inCity() and os.clock() < deadline do
			task.wait(0.1)
		end
		if not alive() then return end
		if inCity() then
			-- Once inside the city, clear the entrance target and let fightBoss fly directly to the boss.
			mover.target = nil
			mover.arrived = false
		end
	end

	-- For bosses that require leaving through a specified point after the fight (e.g. Don Swan), fly to the exit point and wait briefly.
	function mover.goBossExit(name, alive)
		local e = BOSS_ENTRY[name]
		if not e or not e.exit then return end
		showToast("Boss fight: " .. name .. " defeated; leaving through the exit")
		mover.target = e.exit
		mover.arrived = false
		while alive() and not mover.arrived do
			if mover.target ~= e.exit then
				mover.target = e.exit
				mover.arrived = false
			end
			task.wait(0.1)
		end
		local untilT = os.clock() + (e.exitWait or 3)
		while alive() and os.clock() < untilT do task.wait(0.1) end
	end

	local BOSS_NEAR = 80
	local DODGE_DOWN_SPEED = 195
	local function fightBoss(name, alive, dodgeY, dodgeXOffset, noBring, dodgeZOffset)
		bossFighting += 1
		fightingBossName = name
		shared.WindowUI_bossOnlyTarget = name
		pcall(equipMelee)
		goBossEntry(name, alive)
		if setBringNpc then setBringNpc(not noBring) end
		if setAutoAttack then setAutoAttack(true) end
		local seen = false
		local lastDeep = 0
		local lastToast = os.clock()
		local dodging = false
		local dodgeOn = false
		local wasDead = false
		local floorY = nil -- rip_indra: record the current height after flying beside the boss; do not descend below it afterward.
		while alive() do
			dodgeOn = true
			-- rip_indra: if defeated during the fight, end this attempt; the outer routine will talk to King Red Head again before retrying.
			if name == "rip_indra" then
				local dC = player.Character
				local dH = dC and dC:FindFirstChildOfClass("Humanoid")
				if dH and dH.Health <= 0 then
					shared.WindowUI_indraTalked = nil
					shared.WindowUI_indraKilled = nil
					showToast("Boss Fight: rip_indra: defeated during the fight; talk to King Red Head again after respawning.")
					break
				end
			end
			-- Entrance without area detection (Don Swan): if the character dies, re-enter through the entrance after respawning.
			do
				local ei = BOSS_ENTRY[name]
				if ei and not ei.skipIf then
					local myC = player.Character
					local myH = myC and myC:FindFirstChildOfClass("Humanoid")
					if myH and myH.Health <= 0 then
						wasDead = true
					elseif wasDead and myH and myH.Health > 0 and os.clock() >= (shared.WindowUI_respawnUntil or 0) then
						wasDead = false
						if setBringNpc then setBringNpc(false) end
						shared.WindowUI_bossOnlyTarget = name
						goBossEntry(name, alive)
						if not alive() then break end
						if setBringNpc then setBringNpc(not noBring) end
						mover.arrived = false
					end
				end
			end
			-- If the character dies while fighting a boss that requires an entrance (Fishman Lord), use the entrance again after respawning if not inside the city.
			local entryInfo = BOSS_ENTRY[name]
			if entryInfo and entryInfo.skipIf and os.clock() >= (shared.WindowUI_respawnUntil or 0) then
				local myC = player.Character
				local myR = myC and myC:FindFirstChild("HumanoidRootPart")
				local myH = myC and myC:FindFirstChildOfClass("Humanoid")
				if myR and myH and myH.Health > 0 and not entryInfo.skipIf(myR.Position) then
					if setBringNpc then setBringNpc(false) end
					shared.WindowUI_bossOnlyTarget = name
					goBossEntry(name, alive)
					if not alive() then break end
					if setBringNpc then setBringNpc(not noBring) end
					mover.arrived = false
				end
			end
			-- Do not fly toward the boss until inside the city (still respawning, defeated, or entrance teleport failed); try the entrance again next cycle.
			if entryInfo and entryInfo.skipIf then
				local myC = player.Character
				local myR = myC and myC:FindFirstChild("HumanoidRootPart")
				local myH = myC and myC:FindFirstChildOfClass("Humanoid")
				if not myR or not myH or myH.Health <= 0 or not entryInfo.skipIf(myR.Position) then
					task.wait(0.1)
					continue
				end
			end
			local deep = os.clock() - lastDeep > 3
			if deep then lastDeep = os.clock() end
			local m = findBossModel(name, deep)
			if bossIsAlive(m) then
				local root = m:FindFirstChild("HumanoidRootPart") or m.PrimaryPart
				if root then
					-- Far from the boss (still travelling): attack only the boss, not NPCs. Near the boss (within horizontal distance BOSS_NEAR): attack NPCs too.
					do
						local myC = player.Character
						local myR = myC and myC:FindFirstChild("HumanoidRootPart")
						local near = false
						if myR then
							local d = Vector3.new(myR.Position.X - root.Position.X, 0, myR.Position.Z - root.Position.Z).Magnitude
							near = d <= BOSS_NEAR
						end
						shared.WindowUI_bossOnlyTarget = (not near) and name or nil
					end
					if not seen then
						seen = true
						mover.arrived = false
						showToast("Boss fight: found " .. name .. "，start attacking")
					end
					if dodgeOn and bossSkillDodging then
						if not dodging then
							dodging = true
							if setBringNpc then setBringNpc(false) end
							-- Dodge upward: teleport directly up.
							mover.speedOverride = nil
							mover.arrived = true
						end
						mover.target = root.Position + Vector3.new(0, DODGE_UP, 0)
					else
						if dodging then
							dodging = false
							if setBringNpc and not noBring then setBringNpc(true) end
							-- After dodging, descend without teleporting; fly down at DODGE_DOWN_SPEED.
							mover.speedOverride = DODGE_DOWN_SPEED
							mover.arrived = false
						end
						local ty = root.Position.Y + BOSS_HEIGHT
						if name == "rip_indra" then
							if floorY and ty < floorY then ty = floorY end
							if mover.arrived and not floorY then
								local myC2 = player.Character
								local myR2 = myC2 and myC2:FindFirstChild("HumanoidRootPart")
								if myR2 then floorY = myR2.Position.Y end
							end
						end
						mover.target = Vector3.new(root.Position.X, ty, root.Position.Z)
					end
				end
			elseif seen then
				if name == "rip_indra" then shared.WindowUI_indraKilled = os.clock() end
				break
			elseif os.clock() - lastToast > 20 then
				lastToast = os.clock()
				showToast("Boss fight: waiting " .. name .. " spawn")
			end
			task.wait(dodgeOn and 0.05 or 0.2)
		end
		if setAutoAttack then setAutoAttack(false) end
		if setBringNpc then setBringNpc(false) end
		shared.WindowUI_bossOnlyTarget = nil
		mover.speedOverride = nil
		-- Use the exit only if the boss was actually defeated (seen and loop ended normally); do not exit if stopped midway.
		if seen and alive() then mover.goBossExit(name, alive) end
		fightingBossName = nil
		bossFighting -= 1
	end

	task.spawn(function()
		local DODGE_RANGE = 70
		local NPC_DODGE = 20
		local centerIsBoss = false
		local DODGE_RANGE_BOSS = 150
		local dodgeUntil = 0
		local active, center, dodgeY, home, bringWasOn = false, nil, nil, nil, false
		local function endDodge()
			active = false
			mover.dodgeTarget = nil
			local c = player.Character
			local root = c and c:FindFirstChild("HumanoidRootPart")
			if home and root and not mover.target then
				root.CFrame = CFrame.new(home) * root.CFrame.Rotation
				root.AssemblyLinearVelocity = Vector3.zero
			end
			home = nil
			if bringWasOn and setBringNpc then setBringNpc(true) end
			bringWasOn = false
		end
		while true do
			task.wait(active and 0.05 or 0.1)
			local ok = pcall(function()
				if not shared.WindowUI_dodge.enabled then
					if active then endDodge() end
					return
				end
				local c = player.Character
				local myRoot = c and c:FindFirstChild("HumanoidRootPart")
				local myHum = c and c:FindFirstChildOfClass("Humanoid")
				if not myRoot or not myHum or myHum.Health <= 0 then
					if active then endDodge() end
					return
				end
				local enemies = workspace:FindFirstChild("Enemies")
				if enemies then
					local checkPos = center or myRoot.Position
					for _, m in ipairs(enemies:GetChildren()) do
						if m:IsA("Model") and not (bossFighting > 0 and m.Name == fightingBossName) and bossIsAlive(m) then
							local r = m:FindFirstChild("HumanoidRootPart") or m.PrimaryPart
							local isBoss = shared.WindowUI_isBoss and shared.WindowUI_isBoss(m.Name)
							if r and (r.Position - checkPos).Magnitude <= (isBoss and DODGE_RANGE_BOSS or DODGE_RANGE) and bossUsingSkill(m) then
								center = r.Position
								centerIsBoss = isBoss == true
								dodgeUntil = os.clock() + 1
								if not active then
									active = true
									dodgeY = (mover.target and mover.target.Y) or myRoot.Position.Y
									home = myRoot.Position
									bringWasOn = shared.WindowUI_bringState and shared.WindowUI_bringState() or false
									if setBringNpc then setBringNpc(false) end
								end
								break
							end
						end
					end
				end
				if active then
					if os.clock() < dodgeUntil and center then
						local cx, cz = shared.WindowUI_dodge.unit()
						mover.dodgeTarget = Vector3.new(center.X + (centerIsBoss and DODGE_X or NPC_DODGE) * cx, dodgeY, center.Z + (centerIsBoss and DODGE_Z or NPC_DODGE) * cz)
					else
						center = nil
						endDodge()
					end
				end
			end)
			if not ok and active then endDodge() end
		end
	end)

	-- Step progress saving: after each step, write the number of completed steps to the file.
	-- When the feature is disabled and re-enabled (or after rejoining), continue with the step after the last one recorded in the file.
	-- The file also stores the account UserId, so progress from another account will not be loaded.
	mover.prog = {}
	function mover.prog.fileOf(key)
		return shared.WindowUI_path("WindowUI_Progress_" .. key .. ".file")
	end
	function mover.prog.uid()
		local ok, v = pcall(function() return player.UserId end)
		return ok and tostring(v) or "0"
	end
	function mover.prog.read(key, tag)
		if type(isfile) ~= "function" or type(readfile) ~= "function" then return 0 end
		local f = mover.prog.fileOf(key)
		local ok, has = pcall(isfile, f)
		if not (ok and has) then return 0 end
		local ok2, raw = pcall(readfile, f)
		if not (ok2 and type(raw) == "string") then return 0 end
		local id, n, _, fileTag = string.match(raw, "^(%d+)|(%d+)|(%d+)|?(.*)$")
		if id ~= mover.prog.uid() then return 0 end
		-- For progress with a marker (e.g. kill count tied to server JobId), reset it if the marker changes (server hop).
		if tag and fileTag ~= tag then return 0 end
		return tonumber(n) or 0
	end
	function mover.prog.write(key, n, tag)
		if type(writefile) ~= "function" then return end
		pcall(writefile, mover.prog.fileOf(key), mover.prog.uid() .. "|" .. tostring(n) .. "|" .. tostring(os.time()) .. "|" .. tostring(tag or ""))
	end
	function mover.prog.clear(key)
		local f = mover.prog.fileOf(key)
		if type(delfile) == "function" then
			if type(isfile) == "function" then
				local ok, has = pcall(isfile, f)
				if ok and has then pcall(delfile, f) end
			end
		elseif type(writefile) == "function" then
			pcall(writefile, f, "")
		end
	end

	-- Saber prerequisites: door / torch / cup / Sick Man / Rich Man / Mob Leader / Relic (everything before the final step).
	local SaberKit = {}
	SaberKit.PREREQ_STEPS = {
		{ pos = Vector3.new(-1206.94165, 25.51968, 219.002655), wait = 0.5 },
		{ pos = Vector3.new(-1474.72, 60.84, 58.98), wait = 0.5 },
		{ pos = Vector3.new(-1703.92, 30.83, 472.79), wait = 0.5 },
		{ pos = Vector3.new(-1524.33, 24.54, -615.54), wait = 0.5 },
		{ pos = Vector3.new(-1300.05, 6.02, -802.66), wait = 0.5 },
		{ pos = Vector3.new(-1679.42, 20.54, 170.97) },
		{ pos = Vector3.new(1122.02, -0.02, 4387.93), face = { 0.00, 105.22, 0.00 }, torch = true, clicks = 1, wait = 5 },
		{ pos = Vector3.new(1109.74, 6.09, 4402.37) },
		{ pos = Vector3.new(1329.57, 48.36, -1287.90), face = { -41.69, 19.50, 3.50 }, cup = true, wait = 1 },
		{ pos = Vector3.new(1500.79, 78.03, -1300.38), interact = true, radius = 40, npc = "Sick Man", remote = { "ProQuestProgress", "SickMan" }, wait = 1 },
		{ pos = Vector3.new(-940.49, 27.30, 4114.55), interact = true, radius = 40, nearest = true, npc = "Rich Man", remote = { "ProQuestProgress", "RichSon" }, wait = 1 },
		{ pos = Vector3.new(-2877.00, 4.11 + 15.79, 5430.50), boss = "Mob Leader", dodgeXOffset = DODGE_X, dodgeZOffset = DODGE_Z },
		{ pos = Vector3.new(-940.49, 27.30, 4114.55), interact = true, radius = 40, nearest = true, npc = "Rich Man", remote = { "ProQuestProgress", "RichSon" }, wait = 1 },
		{ pos = Vector3.new(-1461.51, 42.10, 45.95), face = { -0.00, 39.80, -0.00 }, relic = true, clicks = 1 },
	}

	-- Final step: fight Saber Expert directly.
	SaberKit.BOSS_STEPS = {
		{ boss = "Saber Expert", dodgeXOffset = DODGE_X, dodgeZOffset = DODGE_Z },
	}

	-- Saber prerequisite progress file: create it when prerequisites are completed; delete it once Saber is in the inventory.
	SaberKit.FILE = shared.WindowUI_path("WindowUI_SaberPrereq.file")

	function SaberKit.fileExists()
		if type(isfile) ~= "function" then return false end
		local ok, res = pcall(isfile, SaberKit.FILE)
		if not (ok and res) then return false end
		if type(readfile) == "function" then
			local ok2, content = pcall(readfile, SaberKit.FILE)
			if ok2 and content == "" then return false end -- If delfile is unavailable, clear the file instead of deleting it.
		end
		return true
	end

	function SaberKit.markDone()
		mover.prog.clear("saber")
		if type(writefile) == "function" then
			pcall(writefile, SaberKit.FILE, "done|" .. tostring(os.time()))
		end
	end

	function SaberKit.deleteFile()
		mover.prog.clear("saber")
		if not SaberKit.fileExists() then return end
		if type(delfile) == "function" then
			pcall(delfile, SaberKit.FILE)
		elseif type(writefile) == "function" then
			pcall(writefile, SaberKit.FILE, "")
		end
	end

	-- Saber is in the inventory list, Backpack, or equipped.
	function SaberKit.hasAny()
		return hasSaber() or hasTool("saber")
	end

	-- Prerequisites are complete if the progress file exists or the Jungle.Final door is open (Relic placed).
	function SaberKit.prereqDone()
		local doorOpen = false
		if type(doorsaber) == "function" then
			local ok, res = pcall(doorsaber)
			doorOpen = ok and res == true
		end
		if doorOpen then
			if not SaberKit.fileExists() then SaberKit.markDone() end
			return true
		end
		return SaberKit.fileExists()
	end

	-- Check whether Saber Expert has spawned and is alive in the server.
	function SaberKit.bossUp()
		local ok, res = pcall(function() return bossIsAlive(findBossModel("Saber Expert", false)) end)
		return ok and res == true
	end

	-- If the progress file exists but Saber is already in the Backpack/inventory, delete the progress file.
	task.spawn(function()
		while true do
			task.wait(10)
			if SaberKit.fileExists() then
				local ok, has = pcall(SaberKit.hasAny)
				if ok and has then SaberKit.deleteFile() end
			end
		end
	end)

	mover.runSteps = function(tag, steps, alive, progressKey)
			local startAt = 1
			if progressKey then
				local saved = mover.prog.read(progressKey)
				if saved > 0 and saved < #steps then
					startAt = saved + 1
					showToast(tag .. ": Loading progress; completed " .. saved .. "  steps, from stage " .. startAt .. "  steps")
				end
			end
			for i = startAt, #steps do
				local step = steps[i]
				if not alive() then return end
				showToast(tag .. ": Stage " .. i .. " / " .. #steps .. "  steps")

				mover.facing = step.face and CFrame.fromOrientation(
					math.rad(step.face[1]), math.rad(step.face[2]), math.rad(step.face[3])) or nil
				if step.pos then
					mover.target = step.pos
					mover.arrived = false
					while alive() and not mover.arrived do task.wait(0.1) end
					if not alive() then return end
				end

				local remoteDone = false
				if step.remote then
					task.wait(0.4)
					local commF = getCommF()
					if commF then
						local ok, res = pcall(function() return commF:InvokeServer(table.unpack(step.remote)) end)
						print("[WindowUI] step " .. i .. " remote " .. tostring(step.remote[2]) .. " -> ok=" .. tostring(ok) .. ", result=" .. tostring(res))
						remoteDone = ok
					end
				end
				if step.travel then
					task.wait(0.4)
					local commF = getCommF()
					if commF then
						local ok, res = pcall(function() return commF:InvokeServer(step.travel) end)
						print("[WindowUI] step " .. i .. " travel " .. tostring(step.travel) .. " -> ok=" .. tostring(ok) .. ", result=" .. tostring(res))
					end
				end
				if step.interact and (not remoteDone or step.interactAlso) then
					task.wait(0.4)
					local n = interactNearby(step.radius or 25, step.nearest, step.npc)
					if n == 0 and step.npc then
						warn("[WindowUI] step " .. i .. ": no prompt found for NPC '" .. step.npc .. "', pressing the closest one instead")
						n = interactNearby(step.radius or 25, true)
					end
				end
				if step.talk then
					task.wait(0.4)
					interactNearby(25)
					task.wait(1.5)
				end
				if step.torch then
					task.wait(0.4)
					equipTorch()
					task.wait(0.4)
				end
				if step.relic then
					task.wait(0.4)
					equipRelic()
					task.wait(0.4)
				end
				if step.cup then
					task.wait(0.4)
					equipCup()
				end
				if step.key then
					task.wait(0.4)
					if not equipByName("key") then
						return false
					end
				end
				if step.clickUntil then
					task.wait(0.4)
					local lastToast = os.clock()
					while alive() and not hasTool(step.clickUntil) do
						saberClick(1, alive)
						if os.clock() - lastToast > 20 then
							lastToast = os.clock()
							showToast(tag .. ": Still clicking; wait for this to appear in the Backpack: " .. step.clickUntil)
						end
					end
					if not alive() then return end
				end
				if step.clicks then
					task.wait(0.4)
					saberClick(step.clicks, alive)
				end
				if step.boss then
					fightBoss(step.boss, alive, step.dodgeY, step.dodgeXOffset, nil, step.dodgeZOffset)
					if not alive() then return end
				end
				if step.toast then showToast(step.toast) end
				if step.wait then
					local untilTime = os.clock() + step.wait
					while alive() and os.clock() < untilTime do task.wait(0.1) end
				end
				-- This step is complete: save progress to the file (a step interrupted midway does not count as complete).
				if not alive() then return end
				if progressKey then mover.prog.write(progressKey, i) end
			end
		if progressKey then mover.prog.clear(progressKey) end
		return true
	end

	-- Shared by Obtain Saber / Second Sea Requirements / Third Sea Requirements:
	-- 1) If the required level has not been reached, continue the original function (Level Farm as usual); start only after reaching the required level.
	-- 2) If multiple tasks meet their level requirements, queue by priority: Obtain Saber > Second Sea Requirements > Third Sea Requirements; finish one before starting the next.
	-- 3) Pause Level Farm while doing these tasks; automatically resume it when all are complete, flying directly back to the farming area.
	shared.WindowUI_seaQueue = shared.WindowUI_seaQueue or {}
	shared.WindowUI_jobBusy = function()
		return (shared.WindowUI_seaRunning ~= nil) or (next(shared.WindowUI_seaQueue) ~= nil)
	end
	-- When toggling, interrupt only this task's movement; do not clear another task's active route.
	shared.WindowUI_stopMove = function(label)
		if not shared.WindowUI_seaRunning or shared.WindowUI_seaOwner == label then
			mover.target = nil
			mover.facing = nil
		end
	end
	local function startJob(alive, needLevel, label)
		if (getLevel() or 0) < needLevel then
			showToast(label .. ": Reach " .. needLevel .. "; automatically start at this level; continue the original function for now")
			while alive() and (getLevel() or 0) < needLevel do task.wait(2) end
		end
		if not alive() then return false end
		local q = shared.WindowUI_seaQueue
		local myPr = ({ ["Obtain Saber"] = 1, ["Second Sea Requirements"] = 2, ["Third Sea Requirements"] = 3 })[label] or 9
		local ticket = {}
		q[ticket] = myPr
		local function mustWait()
			if shared.WindowUI_seaRunning then return true end
			for t, pr in pairs(q) do
				if t ~= ticket and pr < myPr then return true end
			end
			return false
		end
		if mustWait() then
			showToast(label .. ": Level requirement reached; another task is running, queued and waiting")
			while alive() and mustWait() do task.wait(0.2) end
		end
		q[ticket] = nil
		if not alive() then return false end
		shared.WindowUI_seaRunning = true
		shared.WindowUI_seaOwner = label
		if mover.setRip then mover.setRip(false) end
		if mover.stopItems then mover.stopItems() end
		if shared.WindowUI_pauseFarm then shared.WindowUI_pauseFarm(label) end
		showToast(label .. ": Level requirement reached; starting.")
		local t0 = os.clock()
		while alive() and os.clock() - t0 < 1.5 do task.wait(0.1) end
		if not alive() then
			shared.WindowUI_seaRunning = nil
			return false
		end
		return true
	end

	if shared.WindowUI_sea == 1 and shared.WindowUI_questPage then
	local saberBtn
	saberBtn, setSaberSwitch = addToggle(shared.WindowUI_questPage, "Obtain Saber", false, function(state)
		saberToken += 1
		shared.WindowUI_stopMove("Obtain Saber")
		if not state then
			if setAutoAttack then setAutoAttack(false) end
			if setBringNpc then setBringNpc(false) end
			return
		end
		if SaberKit.hasAny() then
			SaberKit.deleteFile()
			showToast("Saber is already in inventory")
			task.defer(function() setSaberSwitch(false) end)
			return
		end
		local myToken = saberToken
		local function alive() return myToken == saberToken end

		task.spawn(function()
			-- A) Prerequisites are incomplete: complete the Obtain Saber prerequisites first, then save the progress file.
			if not SaberKit.prereqDone() then
				if not startJob(alive, 200, "Obtain Saber") then return end
				local done = mover.runSteps("Obtain Saber", SaberKit.PREREQ_STEPS, alive, "saber")
				shared.WindowUI_seaRunning = nil
				if not alive() then return end
				if not done then setSaberSwitch(false) return end
				SaberKit.markDone()
			end

			-- B) Prerequisites complete: if Saber Expert has not spawned, continue the original function without occupying or pausing it; fight once spawned.
			local lastToast = 0
			while alive() do
				if SaberKit.bossUp() then
					if not startJob(alive, 200, "Obtain Saber") then return end
					mover.runSteps("Obtain Saber", SaberKit.BOSS_STEPS, alive)
					shared.WindowUI_seaRunning = nil
					if not alive() then return end
					-- After the fight, wait until Saber is obtained (in Backpack or inventory).
					local t0 = os.clock()
					while alive() and not SaberKit.hasAny() and os.clock() - t0 < 10 do task.wait(1) end
					if not alive() then return end
					if SaberKit.hasAny() then
						SaberKit.deleteFile()
						showToast("Obtain Saber: Saber obtained, feature disabled; resuming the original function")
						setSaberSwitch(false)
						return
					end
					showToast("Obtain Saber: Saber not obtained yet; keep waiting for Saber Expert to spawn")
				elseif os.clock() - lastToast > 60 then
					lastToast = os.clock()
					showToast("Obtain Saber: Prerequisites complete, but Saber Expert has not spawned; continue the original function and fight automatically once it spawns.")
				end
				task.wait(2)
			end
		end)
	end)
	saberBtn.LayoutOrder = 1
	end

	if shared.WindowUI_questPage then
		local SEA1_PLACES = { [2753915549] = true, [85211729168715] = true }
		local sea2Token = 0
		local sea2Btn, setSea2
		-- CommF_ argument used to talk to the Experienced Captain; if yours differs, change only this line.
		local SEA2_CAPTAIN_REMOTE = { "DressrosaQuestProgress", "Dialogue" }
		local SEA2_STEPS = {
			{ pos = Vector3.new(4875.81, 10.62, 719.20), remote = { "DressrosaQuestProgress", "Detective" }, interact = true, interactAlso = true, radius = 40, nearest = true, wait = 1 },
			{ pos = Vector3.new(1291.34, 23.65, -1359.42), face = { 0.00, 46.05, -0.00 }, key = true, clicks = 1, wait = 1 },
			{ boss = "Ice Admiral", dodgeXOffset = DODGE_X, dodgeZOffset = DODGE_Z },
			{ pos = Vector3.new(-1133.93, 9.78, 1718.48), toast = "Second Sea unlocked" },
			-- Talk to the Experienced Captain (CommF_), then travel to Second Sea.
			{ npc = "Experienced Captain", remote = SEA2_CAPTAIN_REMOTE, interact = true, interactAlso = true, radius = 40, nearest = true, wait = 1.5 },
			{ travel = "TravelDressrosa", toast = "Second Sea requirements: travel to Second Sea", wait = 8 },
		}
		sea2Btn, setSea2 = addToggle(shared.WindowUI_questPage, "Second Sea Requirements", false, function(state)
			sea2Token += 1
			shared.WindowUI_stopMove("Second Sea Requirements")
			if not state then
				if setAutoAttack then setAutoAttack(false) end
				if setBringNpc then setBringNpc(false) end
				return
			end
			if not SEA1_PLACES[game.PlaceId] then
				if shared.WindowUI_sea == 2 and shared.WindowUI_setFarmSwitch then
					pcall(shared.WindowUI_setFarmSwitch, true, true)
				end
				showToast("Second Sea unlocked")
				task.defer(function() setSea2(false) end)
				return
			end
			local myToken = sea2Token
			local function alive() return myToken == sea2Token end

			task.spawn(function()
				if not startJob(alive, 700, "Second Sea Requirements") then return end
				mover.runSteps("Second Sea Requirements", SEA2_STEPS, alive)
				shared.WindowUI_seaRunning = nil
				if not alive() then return end
				setSea2(false)
			end)
		end)
		sea2Btn.LayoutOrder = 2
		mover.setSea2 = setSea2

		local sea3Token = 0
		local sea3Btn, setSea3
		local runSea3
		do
			local BARTILO_NPC = Vector3.new(-456.29, 73.02, 299.90)
			local TREVOR_POS = Vector3.new(-339.80, 331.86, 643.84)
			local PLATES_START = Vector3.new(-1835.65, 10.43, 1679.75)
			-- King Red Head's position (use these coordinates if the NPC model cannot be found).
			local KING_RED_HEAD_POS = Vector3.new(-1926.79, 12.17, 1739.81)
			-- After accepting Bartilo's quest, fly here before fighting Swan Pirates.
			mover.sw = {}
			mover.sw.SPOT = Vector3.new(937.886108, 87.6374817, 1222.07812)
			local TREVOR_FRUITS = { "Quake", "Love", "Spider", "Creation", "Sound", "Phoenix", "Blizzard" }

			local function ask(...)
				local commF = getCommF()
				if not commF then return nil end
				local args = table.pack(...)
				local ok, res = pcall(function() return commF:InvokeServer(table.unpack(args, 1, args.n)) end)
				if ok then return res end
				return nil
			end
			local function myRoot()
				local c = player.Character
				return c and c:FindFirstChild("HumanoidRootPart")
			end
			-- The flight method is the same as Level Farm's moveTo: set a target and wait until it is reached.
			local function goTo(pos, alive)
				mover.sw.clip(true)
				mover.target = pos
				mover.arrived = false
				while alive() and not mover.arrived do task.wait(0.1) end
			end
			local function near(pos, dist)
				local r = myRoot()
				return r ~= nil and (r.Position - pos).Magnitude <= dist
			end
			local function fruitTools()
				local list = {}
				for _, holder in ipairs({ player:FindFirstChild("Backpack"), player.Character }) do
					if holder then
						for _, tool in ipairs(holder:GetChildren()) do
							if tool:IsA("Tool") and string.find(tool.Name, "Fruit", 1, true) then
								for _, base in ipairs(TREVOR_FRUITS) do
									if string.find(tool.Name, base, 1, true) == 1 then list[#list + 1] = tool break end
								end
							end
						end
					end
				end
				return list
			end
			-- Check whether the inventory has a fruit Trevor wants; this uses the same method as reading inventory fruits for the webhook.
			-- Try shared.WindowUI_itemList (the game's item list) first, then getInventory if unavailable.
			-- Only consider items of type Blox Fruit / Fruit; lowercase names and remove 'fruit', spaces, and hyphens before comparing.
			function mover.sw.readInventory()
				local list = shared.WindowUI_itemList and shared.WindowUI_itemList()
				if list then return list end
				local inv = ask("getInventory")
				if type(inv) == "table" and next(inv) ~= nil then return inv end
				return nil
			end
			function mover.sw.fruitKey(raw)
				if type(raw) ~= "string" then return nil end
				local k = string.lower(raw)
				k = string.gsub(k, "fruit", "")
				k = string.gsub(k, "[%s_%-%(%)]", "")
				return k
			end
			local function pickTrevorFruit()
				local inv = mover.sw.readInventory()
				if type(inv) ~= "table" then return nil end
				local have = {}
				for _, it in pairs(inv) do
					if type(it) == "table" and it.Name and (it.Type == "Blox Fruit" or it.Type == "Fruit") then
						local c = tonumber(it.Count) or 1
						if c > 0 then have[#have + 1] = it.Name end
					end
				end
				-- Choose in TREVOR_FRUITS order; both "Quake" and "Quake-Quake" count.
				for _, base in ipairs(TREVOR_FRUITS) do
					local want = mover.sw.fruitKey(base)
					local want2 = mover.sw.fruitKey(base .. "-" .. base)
					for _, n in ipairs(have) do
						local k = mover.sw.fruitKey(n)
						if k == want or k == want2 then return n end
					end
				end
				return nil
			end
			local function questIsSwanPirates()
				local ok, res = pcall(function()
					local q = player.PlayerGui.Main.Quest
					local title = string.lower(q.Container.QuestTitle.Title.Text)
					return q.Visible and string.find(title, "swan pirate", 1, true) ~= nil
				end)
				return ok and res == true
			end

			-- Farm minor enemies (50 Swan Pirates) using the same method as the main farming function.
			-- Ignore singular/plural differences in names; fly above the nearest enemy, then enable Bring NPC + Auto Attack. If none are present, wait at the farming location.
			mover.sw.MOB_H = 15.74
			mover.sw.kills = 0      -- Number of Swan Pirates defeated.
			mover.sw.KILL_GOAL = 50
			mover.sw.clipOn = false
			-- Enable noclip while flying; track its current state to avoid toggling it repeatedly.
			function mover.sw.clip(v)
				if mover.sw.clipOn == v then return end
				mover.sw.clipOn = v
				if setNoclipSwitch then setNoclipSwitch(v) end
			end
			-- Use the quest panel's "(x/50)" title to verify the kill count when available.
			function mover.sw.panelKills()
				local ok, x = pcall(function()
					local q = player.PlayerGui.Main.Quest
					if not q.Visible then return nil end
					return tonumber(string.match(q.Container.QuestTitle.Title.Text, "(%d+)%s*/%s*%d+"))
				end)
				if ok then return x end
				return nil
			end
			function mover.sw.normN(n)
				n = string.lower(tostring(n)):gsub("[^%w]", "")
				return (n:gsub("s$", ""))
			end
			function mover.sw.mobRootOf(m)
				return m and (m:FindFirstChild("HumanoidRootPart") or m.PrimaryPart)
			end
			function mover.sw.nearestMob(name, skipped)
				local me = myRoot()
				if not me then return nil end
				local wanted = mover.sw.normN(name)
				-- Search nearby enemies (workspace.Enemies) first; if none are found, search for distant enemies that have not spawned yet (ReplicatedStorage).
				-- This lets the character fly directly above the nearest enemy instead of staying idle when no enemy is nearby.
				for _, container in ipairs({ workspace:FindFirstChild("Enemies"), game:GetService("ReplicatedStorage") }) do
					local best, bestD
					if container then
						for _, m in ipairs(container:GetChildren()) do
							if m:IsA("Model") and mover.sw.normN(m.Name) == wanted and not (skipped and skipped[m]) and bossIsAlive(m) then
								local r = mover.sw.mobRootOf(m)
								if r then
									local d = (r.Position - me.Position).Magnitude
									if not bestD or d < bestD then best, bestD = m, d end
								end
							end
						end
					end
					if best then return best end
				end
				return nil
			end
			function mover.sw.spawnPosOf(name)
				local me = myRoot()
				local origin = workspace:FindFirstChild("_WorldOrigin")
				local spawns = origin and origin:FindFirstChild("EnemySpawns")
				if not spawns then return nil end
				local wanted = mover.sw.normN(name)
				local best, bestD
				for _, v in ipairs(spawns:GetChildren()) do
					if string.find(mover.sw.normN(v.Name), wanted, 1, true) then
						local ok, p = pcall(function()
							if v:IsA("BasePart") then return v.Position end
							return v:GetPivot().Position
						end)
						if ok and p then
							local d = me and (p - me.Position).Magnitude or 0
							if not bestD or d < bestD then best, bestD = p, d end
						end
					end
				end
				return best and (best + Vector3.new(0, mover.sw.MOB_H, 0)) or nil
			end
			-- For minor enemies, use only the Level Farm flight method.
			-- Enable noclip, fly above the enemy (+mover.sw.MOB_H), record the height on arrival to prevent falling, and enable Bring NPC only after arrival.
			function mover.sw.farmMob(name, alive, shouldStop)
				local wanted = mover.sw.normN(name)
				shared.WindowUI_bringOnly = function(e) return mover.sw.normN(e.Name) == wanted end
				pcall(equipMelee)
				mover.sw.clip(true)
				if setAutoAttack then setAutoAttack(true) end
				-- Track kills by attaching a Died event to each matching enemy; increment by one on death and save it to the progress file.
				local hooked = setmetatable({}, { __mode = "k" })
				local function hookKills()
					local enemies = workspace:FindFirstChild("Enemies")
					if not enemies then return end
					for _, m in ipairs(enemies:GetChildren()) do
						if m:IsA("Model") and not hooked[m] and mover.sw.normN(m.Name) == wanted then
							local hum = m:FindFirstChildOfClass("Humanoid")
							if hum and hum.Health > 0 then
								hooked[m] = true
								hum.Died:Connect(function()
									mover.sw.kills += 1
									mover.prog.write("swan", mover.sw.kills, game.JobId)
								end)
							end
						end
					end
				end
				local current, lastPos, floorY
				local waiting = false
				-- As with Level Farm, if the enemy's health is still full after one second, skip it and target the next one.
				local SKIP_AFTER = 1
				local skipped = setmetatable({}, { __mode = "k" })
				local mobSince, checkedMob
				while alive() and not shouldStop() do
					hookKills()
					if not (current and bossIsAlive(current)) then
						current = mover.sw.nearestMob(name, skipped)
						floorY = nil
						if current then
							waiting = false
							mover.arrived = false
						end
					end
					local r = mover.sw.mobRootOf(current)
					if current and r then
						local ty = r.Position.Y + mover.sw.MOB_H
						if floorY and ty < floorY then ty = floorY end
						lastPos = Vector3.new(r.Position.X, ty, r.Position.Z)
						mover.target = lastPos
						if mover.arrived and not floorY then
							local myr = myRoot()
							if myr then floorY = myr.Position.Y end
						end
						if setBringNpc then setBringNpc(mover.arrived == true) end
					else
						if setBringNpc then setBringNpc(false) end
						if not waiting then
							local p = lastPos or mover.sw.spawnPosOf(name)
							if p then
								waiting = true
								mover.target = p
								mover.arrived = false
							end
						end
					end
					if current and r and bossIsAlive(current) and mover.arrived then
						mobSince = mobSince or os.clock()
						if checkedMob ~= current and os.clock() - mobSince >= SKIP_AFTER then
							checkedMob = current
							local hum = current:FindFirstChildOfClass("Humanoid")
							if hum and hum.Health >= hum.MaxHealth then
								skipped[current] = true
								current, mobSince = nil, nil
							end
						end
					else
						mobSince = nil
					end
					task.wait(0.1)
				end
				if setBringNpc then setBringNpc(false) end
				if setAutoAttack then setAutoAttack(false) end
				shared.WindowUI_bringOnly = nil
			end

			local function findPlate()
				local ok, plates = pcall(function() return workspace.Map.Dressrosa.BartiloPlates end)
				if not ok or not plates then return nil end
				for n = 1, 8 do
					local plate = plates:FindFirstChild("Plate" .. n)
					if plate and plate.BrickColor == BrickColor.new("Sand yellow") then return plate end
				end
				return nil
			end
			local function huntMob(name, alive)
				if not bossIsAlive(findBossModel(name, false)) then
					local spawnPos
					local origin = workspace:FindFirstChild("_WorldOrigin")
					local spawns = origin and origin:FindFirstChild("EnemySpawns")
					if spawns then
						for _, v in ipairs(spawns:GetChildren()) do
							if string.find(string.lower(v.Name), string.lower(name), 1, true) then
								local ok, p = pcall(function() if v:IsA("BasePart") then return v.Position end return v:GetPivot().Position end)
								if ok and p then spawnPos = p break end
							end
						end
					end
					if spawnPos then
						mover.target = spawnPos + Vector3.new(0, 30, 0)
						mover.arrived = false
						local giveUp = os.clock() + 15
						while alive() and os.clock() < giveUp and not bossIsAlive(findBossModel(name, false)) do task.wait(0.3) end
					else
						task.wait(1)
					end
				end
				if alive() and bossIsAlive(findBossModel(name, false)) then
					fightBoss(name, alive, nil, DODGE_X, nil, DODGE_Z)
				end
			end
			local function killBoss(name, alive)
				if bossIsAlive(findBossModel(name, true)) then
					fightBoss(name, alive, nil, DODGE_X, nil, DODGE_Z)
				else
					task.wait(2)
				end
			end

			-- Temporarily disable "Store Fruit" while giving fruit to Trevor (otherwise it will be stored automatically), then re-enable it.
			local storeSuspended = false
			local function suspendStore()
				local fs = shared.WindowUI_fruitSave
				if fs and not storeSuspended and fs.get() then
					storeSuspended = true
					fs.set(false)
				end
			end
			local function resumeStore()
				if not storeSuspended then return end
				storeSuspended = false
				local fs = shared.WindowUI_fruitSave
				if fs then fs.set(true) end
			end

			runSea3 = function(alive)
				local lastToast = 0
				local function say(msg)
					if os.clock() - lastToast > 10 then lastToast = os.clock() showToast("Third Sea requirements: " .. msg) end
				end

				-- Third Sea Requirements have 7 stages; save the completed stage count to the progress file after each stage.
				local STAGE_NAMES = {
					"Accept quest + defeat 50 Swan Pirates", "Defeat Jeremy", "Activate floor switches", "Give fruit to Trevor",
					"Defeat Don Swan", "Defeat rip_indra", "Travel to Third Sea",
				}
				local function stageOf(bart, trevor, zq, zou)
					if trevor == 0 and zq == 1 and zou == 0 then return 7 end
					if bart ~= 3 then
						if bart == 0 then return 1 end
						if bart == 1 then return 2 end
						if bart == 2 then return 3 end
						return nil
					end
					if trevor ~= 0 then return 4 end
					if not zq then return 5 end
					if zq == 0 then return 6 end
					return nil
				end
				local savedDone = mover.prog.read("sea3")
				if savedDone > 0 and savedDone < #STAGE_NAMES then
					showToast("Third Sea requirements: loading progress; completed " .. savedDone .. " stages; resume from stage " .. (savedDone + 1) .. "  stages: "" .. STAGE_NAMES[savedDone + 1] .. ""; continue")
				end
				local lastStage = nil
				mover.sw.kills = mover.prog.read("swan", game.JobId)
				local swanStarted = false
				local swanSpotDone = false

				-- After defeating rip_indra, wait at least INDRA_ANIM_MIN seconds and until the camera returns to Custom before treating the animation as finished; wait no longer than INDRA_ANIM_MAX seconds.
				local INDRA_ANIM_MIN = 5 -- Minimum animation duration; increase it if needed.
				local INDRA_ANIM_MAX = 40
				local function indraAnimBusy()
					local k = shared.WindowUI_indraKilled
					if not k then return false end
					local el = os.clock() - k
					if el >= INDRA_ANIM_MAX then return false end
					if el < INDRA_ANIM_MIN then return true end
					local cam = workspace.CurrentCamera
					return cam ~= nil and cam.CameraType ~= Enum.CameraType.Custom
				end

				while alive() do
					if shared.WindowUI_sea == 3 then
						mover.prog.clear("sea3")
						return true
					end
					local bart = ask("BartiloQuestProgress", "Bartilo")
					local trevor = ask("TalkTrevor", "1")
					local zq = ask("ZQuestProgress", "Check")
					local zou = ask("ZQuestProgress", "Zou")
					if trevor == 0 then resumeStore() end

					-- Current stage: whenever the stage changes, save the number of completed stages.
					local curStage = stageOf(bart, trevor, zq, zou)
					if curStage and curStage ~= lastStage then
						if lastStage == nil and curStage < savedDone + 1 then
							showToast("Third Sea Requirements: In-game progress is behind the saved file; use in-game progress, starting at stage " .. curStage .. " stages")
						end
						lastStage = curStage
						if curStage ~= 1 then
							mover.sw.kills = 0
							mover.prog.clear("swan")
							swanStarted = false
						end
						mover.prog.write("sea3", curStage - 1)
						showToast("Third Sea requirements: stage " .. curStage .. " / " .. #STAGE_NAMES .. "  stages: "" .. STAGE_NAMES[curStage] .. """)
					end

					-- Enable noclip while flying (it is temporarily disabled during the floor-switch step).
					if curStage ~= 3 then mover.sw.clip(true) end

					if trevor == 0 and zq == 1 and zou == 0 and not indraAnimBusy() then
						showToast("Third Sea requirements: travel to Third Sea")
						ask("TravelZou")
						task.wait(5)
						return true
					elseif bart ~= 3 then
						if bart == 0 then
							local ui = mover.sw.panelKills()
							if ui and ui > mover.sw.kills then mover.sw.kills = ui end
							if mover.sw.kills >= mover.sw.KILL_GOAL then
								-- After defeating all 50, return to Bartilo and accept the second quest.
								say("Defeated " .. mover.sw.kills .. "  defeated; return to accept the second quest")
								if not near(BARTILO_NPC, 8) then
									goTo(BARTILO_NPC, alive)
								else
									ask("StartQuest", "BartiloQuest", 2)
									task.wait(1)
								end
							elseif swanStarted or questIsSwanPirates() then
								-- Once the quest is accepted, keep farming until all 50 are defeated; do not return to accept the quest again.
								if not swanSpotDone then
									say("Rise by 8, then go to the farming area")
									local meRoot = myRoot()
									if meRoot then goTo(meRoot.Position + Vector3.new(0, 8, 0), alive) end
									goTo(mover.sw.SPOT, alive)
									swanSpotDone = true
									if not alive() then return false end
								end
								say("Defeat Swan Pirates (defeated " .. mover.sw.kills .. " / " .. mover.sw.KILL_GOAL .. ")")
								local lastCheck = 0
								mover.sw.farmMob("Swan Pirate", alive, function()
									local n = mover.sw.panelKills()
									if n and n > mover.sw.kills then mover.sw.kills = n end
									if mover.sw.kills >= mover.sw.KILL_GOAL then return true end
									if os.clock() - lastCheck < 2 then return false end
									lastCheck = os.clock()
									local b = ask("BartiloQuestProgress", "Bartilo")
									return b ~= nil and b ~= 0
								end)
							elseif not near(BARTILO_NPC, 8) then
								say("Go accept Bartilo's quest")
								goTo(BARTILO_NPC, alive)
							else
								ask("StartQuest", "BartiloQuest", 1)
								-- Accept the quest from the NPC, then go fight the minor enemies one second later.
								task.wait(1)
								swanStarted = true
								swanSpotDone = false
								showToast("Third Sea requirements: quest accepted; defeat Swan Pirates")
							end
						elseif bart == 1 then
							say("Defeat Jeremy")
							killBoss("Jeremy", alive)
						elseif bart == 2 then
							say("Activate floor switches")
							while alive() and ask("BartiloQuestProgress", "Bartilo") ~= 3 do
								local root = myRoot()
								if not root then
									task.wait(0.5)
								elseif (root.Position - PLATES_START).Magnitude > 100 then
									goTo(PLATES_START, alive)
								else
									local plate = findPlate()
									if plate then
										mover.sw.clip(false)
										mover.target = nil
										root.CFrame = plate.CFrame
										task.wait()
										if type(firetouchinterest) == "function" then
											firetouchinterest(plate, root, 0)
											firetouchinterest(plate, root, 1)
										end
									end
									task.wait(0.1)
								end
							end
						else
							task.wait(1)
						end
					elseif trevor ~= 0 then
						suspendStore()
						if #fruitTools() >= 1 then
							say("Give fruit to Trevor")
							if not near(TREVOR_POS, 5) then
								goTo(TREVOR_POS, alive)
							else
								if ask("TalkTrevor", "1") ~= 1 then
									local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
									if hum then
										for _, tool in ipairs(fruitTools()) do pcall(function() hum:EquipTool(tool) end) end
									end
									ask("TalkTrevor", "1")
									ask("TalkTrevor", "2")
									ask("TalkTrevor", "3")
								end
								task.wait(1)
							end
						else
							local fruit = pickTrevorFruit()
							if fruit then
								showToast("Third Sea requirements: take from storage: " .. fruit .. " give to Trevor")
								ask("LoadFruit", fruit)
								task.wait(1.5)
							else
								showToast("Third Sea Requirements: No fruit in the inventory can be given to Trevor (Quake/Love/Spider/Creation/Sound/Phoenix/Blizzard), Put one in the inventory first")
								task.wait(5)
							end
						end
					elseif not zq then
						if bossIsAlive(findBossModel("Don Swan", true)) then
							say("Defeat Don Swan")
						else
							say("Waiting for Don Swan to spawn")
						end
						killBoss("Don Swan", alive)
					elseif zq == 0 and shared.WindowUI_indraKilled then
						-- If rip_indra has already been defeated, do not fight or talk to him again; wait for the animation to finish, then travel to Third Sea.
						say("rip_indra defeated; wait for the animation, then travel to Third Sea")
						while alive() and indraAnimBusy() do task.wait(0.5) end
						if alive() then
							task.wait(1)
							showToast("Third Sea requirements: travel to Third Sea")
							ask("TravelZou")
							task.wait(5)
						end
					elseif zq == 0 then
						-- The first time rip_indra is targeted after joining a game, talk to King Red Head before fighting rip_indra.
						-- (shared is cleared after leaving and rejoining the game, so talk again after rejoining; only once per session.)
						if not shared.WindowUI_indraTalked then
							-- If just defeated, wait to respawn first.
							while alive() do
								local dC = player.Character
								local dH = dC and dC:FindFirstChildOfClass("Humanoid")
								if myRoot() and dH and dH.Health > 0 and os.clock() >= (shared.WindowUI_respawnUntil or 0) then break end
								task.wait(0.5)
							end
							say("Talk to King Red Head")
							local talkPos = KING_RED_HEAD_POS
							for _, folder in ipairs({ workspace:FindFirstChild("NPCs"), game:GetService("ReplicatedStorage"):FindFirstChild("NPCs") }) do
								local npc = folder and folder:FindFirstChild("King Red Head")
								if npc then
									local okP, pos = pcall(function() return npc:GetPivot().Position end)
									if okP and pos then talkPos = pos break end
								end
							end
							if not near(talkPos, 8) then
								goTo(talkPos, alive)
							end
							if alive() and near(talkPos, 12) then
								ask("ZQuestProgress", "Begin")
								task.wait(1)
								shared.WindowUI_indraTalked = true
							end
						else
							say("Defeat rip_indra")
							killBoss("rip_indra", alive)
						end
					else
						task.wait(1)
					end
					task.wait(0.3)
				end
				return false
			end
		end

		sea3Btn, setSea3 = addToggle(shared.WindowUI_questPage, "Third Sea Requirements", false, function(state)
			sea3Token += 1
			shared.WindowUI_stopMove("Third Sea Requirements")
			if not state then
				mover.sw.clip(false)
				if setAutoAttack then setAutoAttack(false) end
				if setBringNpc then setBringNpc(false) end
				return
			end
			if shared.WindowUI_sea == 3 then
				showToast("Third Sea unlocked")
				task.defer(function() setSea3(false) end)
				return
			end
			local myToken = sea3Token
			local function alive() return myToken == sea3Token end

			task.spawn(function()
				if shared.WindowUI_sea == 1 then
					-- Still in First Sea: Third Sea requirements will not complete Second Sea requirements. Enable "Second Sea Requirements" separately first.
					if not alive() then return end
					showToast("Third Sea requirements: you are in First Sea; reach Second Sea first (enable Second Sea requirements)")
					setSea3(false)
					return
				end
				if not startJob(alive, 1500, "Third Sea Requirements") then return end
				local done = runSea3(alive)
				resumeStore()
				shared.WindowUI_seaRunning = nil
				if not alive() then return end
				if done then showToast("Third Sea requirements: completed") end
				setSea3(false)
			end)
		end)
		sea3Btn.LayoutOrder = 3
		mover.setSea3 = setSea3
	end

	local farmFn
	farmFn = function(state)
		if state and not shared.WindowUI_farmInternal and shared.WindowUI_jobBusy and shared.WindowUI_jobBusy() then
			-- If Obtain Saber / Second Sea Requirements / Third Sea Requirements are running or queued, do not start Level Farm; it starts automatically after they finish.
			shared.WindowUI_farmPaused = os.clock()
			shared.WindowUI_farmPausedBy = (shared.WindowUI_seaRunning and shared.WindowUI_seaOwner) or "Prerequisite Tasks"
			farmToken += 1
			return
		end
		if not shared.WindowUI_farmInternal then shared.WindowUI_farmPaused = nil end
		farmToken += 1
		mover.target = nil
		if not state then
			if setAutoAttack then setAutoAttack(false) end
			if setBringNpc then setBringNpc(false) end
			if setNoclipSwitch then setNoclipSwitch(false) end
			return
		end
		if shared.WindowUI_shopStop then pcall(shared.WindowUI_shopStop) end
		if mover.stopItems then mover.stopItems() end
		if setNoclipSwitch then setNoclipSwitch(true) end
		local myToken = farmToken
		local function alive() return myToken == farmToken end

		if setBringNpc then setBringNpc(false) end
		if setAutoAttack then setAutoAttack(false) end

		local stage = pickStage()
		local function stageChanged() return pickStage() ~= stage end

		local function moveTo(pos, abortFn)
			mover.target = pos
			mover.arrived = false
			while alive() and not mover.arrived do
				if abortFn and abortFn() then return end
				task.wait(0.1)
			end
		end

		local MOB_HEIGHT = STAGE2_EXTRA_HEIGHT
		local function mobRoot(m) return m and (m:FindFirstChild("HumanoidRootPart") or m.PrimaryPart) end
		local function normName(n)
			n = string.lower(tostring(n)):gsub("[^%w]", "")
			return (n:gsub("s$", ""))
		end
		local SKIP_AFTER = 1
		local skippedMobs = setmetatable({}, { __mode = "k" })
		local function nearestMob(name)
			local c = player.Character
			local me = c and c:FindFirstChild("HumanoidRootPart")
			if not me then return nil end
			local wanted = normName(name)
			local function best(container)
				local bestMob, bestDist
				if container then
					for _, m in ipairs(container:GetChildren()) do
						if m:IsA("Model") and normName(m.Name) == wanted and not skippedMobs[m] and bossIsAlive(m) then
							local r = mobRoot(m)
							if r then
								local d = (r.Position - me.Position).Magnitude
								if not bestDist or d < bestDist then bestMob, bestDist = m, d end
							end
						end
					end
				end
				return bestMob
			end
			return best(workspace:FindFirstChild("Enemies")) or best(game:GetService("ReplicatedStorage"))
		end

		local function findAreaPos(st)
			local c = player.Character
			local me = c and c:FindFirstChild("HumanoidRootPart")
			local wanted = normName(st.mobName)
			local best, bestDist
			local origin = workspace:FindFirstChild("_WorldOrigin")
			local spawns = origin and origin:FindFirstChild("EnemySpawns")
			if spawns then
				for _, v in ipairs(spawns:GetChildren()) do
					if string.find(normName(v.Name), wanted, 1, true) then
						local pos
						if v:IsA("BasePart") then pos = v.Position
						elseif v:IsA("Model") then pos = v:GetPivot().Position end
						if pos then
							local d = me and (pos - me.Position).Magnitude or 0
							if not bestDist or d < bestDist then best, bestDist = pos, d end
						end
					end
				end
			end
			if best then return best + Vector3.new(0, STAGE2_EXTRA_HEIGHT, 0) end
			if st.npcName then
				for _, folder in ipairs({ workspace:FindFirstChild("NPCs"), ReplicatedStorage:FindFirstChild("NPCs") }) do
					local npc = folder and folder:FindFirstChild(st.npcName)
					if npc then
						local okP, pos = pcall(function() return npc:GetPivot().Position end)
						if okP and pos then return pos + Vector3.new(0, STAGE2_EXTRA_HEIGHT, 0) end
					end
				end
			end
			return nil
		end

		local function huntStageMob(st, abortFn)
			local current
			local wantedName = normName(st.mobName)
			shared.WindowUI_bringOnly = function(e) return normName(e.Name) == wantedName end
			local waitingAtSpawn = false
			local assigned = false
			local mobSince = nil
			local floorY = nil
			local pulsedFor = nil
			local checkedMob = nil
			shared.WindowUI_lastHuntPos = shared.WindowUI_lastHuntPos or {}
			local huntKey = wantedName
			while alive() and not abortFn() do
				if not (current and bossIsAlive(current)) then
					current = nearestMob(st.mobName)
					if current then
						waitingAtSpawn = false
						mover.arrived = false
						mobSince = nil
					end
					floorY = nil
				end
				local r = mobRoot(current)
				if current and r then
					local ty = r.Position.Y + MOB_HEIGHT
					if floorY and ty < floorY then ty = floorY end
					mover.target = Vector3.new(r.Position.X, ty, r.Position.Z)
					shared.WindowUI_lastHuntPos[huntKey] = mover.target
				elseif not waitingAtSpawn then
					local lastPos = shared.WindowUI_lastHuntPos[huntKey]
					if lastPos then
						waitingAtSpawn = true
						mover.target = lastPos
					else
						local waitPos = (st.points and st.points[1]) or findAreaPos(st)
						if waitPos then
							waitingAtSpawn = true
							mover.target = waitPos
							mover.arrived = false
						end
					end
				end
				if (current and r) or waitingAtSpawn then assigned = true end
				if current and r and mover.arrived and not floorY then
					local myc = player.Character
					local myr = myc and myc:FindFirstChild("HumanoidRootPart")
					if myr then floorY = myr.Position.Y end
				end
				if shared.WindowUI_dodge and shared.WindowUI_dodge.enabled then
					if setBringNpc then
						if current and r and mover.arrived and pulsedFor ~= current then
							pulsedFor = current
							setBringNpc(true)
							task.wait(0.1)
							setBringNpc(false)
						else
							setBringNpc(false)
						end
					end
				else
					pulsedFor = nil
					if setBringNpc then setBringNpc(assigned and mover.arrived) end
				end
				if current and r and bossIsAlive(current) and mover.arrived then
					mobSince = mobSince or os.clock()
					if checkedMob ~= current and os.clock() - mobSince >= SKIP_AFTER then
						checkedMob = current
						local hum = current:FindFirstChildOfClass("Humanoid")
						if hum and hum.Health >= hum.MaxHealth then
							skippedMobs[current] = true
							current, mobSince = nil, nil
						end
					end
				else
					mobSince = nil
				end
				task.wait(0.1)
			end
			shared.WindowUI_bringOnly = nil
		end

		local function clickScreen(times)
			local vim
			pcall(function() vim = game:GetService("VirtualInputManager") end)
			for _ = 1, times do
				if not alive() then return end
				local cam = workspace.CurrentCamera
				local vp = cam and cam.ViewportSize or Vector2.new(800, 600)
				local x, y = vp.X / 2, vp.Y / 2
				local ok = false
				if vim then
					ok = pcall(function()
						vim:SendMouseButtonEvent(x, y, 0, true, game, 0)
						vim:SendMouseButtonEvent(x, y, 0, false, game, 0)
					end)
				end
				if not ok and mouse1click then pcall(mouse1click) end
				task.wait(0.5)
			end
		end

		local PRE_STEP_FAR = 1500
		local function leaveUnderwaterCity(st) end

		local function goToQuest(st)
			leaveUnderwaterCity(st)
			if not alive() then return end
			if st.preSteps then
				local c = player.Character
				local root = c and c:FindFirstChild("HumanoidRootPart")
				local far = root ~= nil and (root.Position - st.questPos).Magnitude > PRE_STEP_FAR
				local rp = root and root.Position
				local inCity = rp ~= nil and (
					(rp.X > 58000 and rp.X < 64000 and rp.Z > 0 and rp.Z < 3500)
					or (st.questPos and (rp - st.questPos).Magnitude < 2500)
				)
				for _, step in ipairs(st.preSteps) do
					if step.unlessInCity and inCity then
					elseif step.always or step.unlessInCity or far then
						if not alive() then return end
						moveTo(step.pos)
						if step.untilCity then
							local deadline = os.clock() + 15
							while alive() and os.clock() < deadline do
								local c2 = player.Character
								local r2 = c2 and c2:FindFirstChild("HumanoidRootPart")
								local p2 = r2 and r2.Position
								if p2 and p2.X > 58000 and p2.X < 64000 and p2.Z > 0 and p2.Z < 3500 then break end
								task.wait(0.1)
							end
						end
						if step.wait then
							local untilTime = os.clock() + step.wait
							while alive() and os.clock() < untilTime do task.wait(0.1) end
						end
						if step.clicks and step.clicks > 0 then
							task.wait(0.5)
							clickScreen(step.clicks)
							task.wait(1)
						end
					end
				end
			end
		end

		-- When resuming Level Farm after Saber/Second Sea/Third Sea tasks, fly to the farming area first because the character may still be at the previous location.
		local AREA_FAR = 250
		local function flyToFarmArea(st)
			local pos = (st.points and st.points[1]) or findAreaPos(st) or st.questPos
			if not pos then return end
			local c = player.Character
			local root = c and c:FindFirstChild("HumanoidRootPart")
			if not root or (root.Position - pos).Magnitude <= AREA_FAR then return end
			if setAutoAttack then setAutoAttack(false) end
			if setBringNpc then setBringNpc(false) end
			moveTo(pos)
		end

		-- Levels 2600–3000: talk to the Submarine Worker before accepting the quest.
		local SUB_WORKER = "Submarine Worker"
		local function needsSubmarineWorker(st)
			local lv = st and st.minLevel
			return lv ~= nil and lv >= 2600 and lv <= 3000
		end
		-- Go to Submerged Island: use the same area-teleport logic (fly to the submarine point at Tiki Outpost, then invoke TravelToSubmergedIsland).
		local function talkToSubmarineWorker()
			local z
			for _, zz in ipairs(shared.WindowUI_zones or {}) do
				if zz.name == "Submerged Island" then z = zz break end
			end
			if not z then return end
			local c = player.Character
			local root = c and c:FindFirstChild("HumanoidRootPart")
			if not root or z.inZone(root.Position) then return end
			showToast("Level farm: go to Submerged Island first")
			moveTo(z.entry)
			if not alive() then return end
			z.onAtEntry()
			task.wait(3)
		end

		task.spawn(function()
			while alive() do
				pcall(equipMelee)
				task.wait(1)
			end
		end)

		task.spawn(function()

			local questTaken = false
			local pointIdx = 1
			while alive() do
				if stageChanged() then
					stage = pickStage()
					questTaken = false
					pointIdx = 1
				end

				if not questTaken then
					if setAutoAttack then setAutoAttack(false) end
					if setBringNpc then setBringNpc(false) end
					if needsSubmarineWorker(stage) and not (questActive() and not questFinished() and questMatches(stage)) then
						talkToSubmarineWorker()
						if not alive() then return end
					end
					for attempt = 1, 5 do
						if not alive() then return end
						if questActive() and not questFinished() and not questMatches(stage) then
							abandonQuestRemote()
							task.wait(0.2)
							local tGone = os.clock()
							while alive() and questActive() and not questFinished() and os.clock() - tGone < 1 do task.wait(0.05) end
						end
						if questActive() and not questFinished() then
							questTaken = true
							break
						end
						startQuestRemote(stage)
						local t0 = os.clock()
						while alive() and os.clock() - t0 < 2.5 do
							if questActive() and not questFinished() then
								questTaken = true
								break
							end
							task.wait(0.03)
						end
						if questTaken then break end
					end
					if questTaken then
						goToQuest(stage)
						if not alive() then return end
						flyToFarmArea(stage)
						if not alive() then return end
						if setAutoAttack then setAutoAttack(true) end
					elseif alive() then
						task.wait(3)
					end
				else
					local function leave() return questFinished() or stageChanged() end
					if stage.mobName and stage.mobName ~= "" then
						huntStageMob(stage, leave)
						if not alive() then return end
						questTaken = false
					else
					local points = stage.points
					moveTo(points[pointIdx], leave)
					if not alive() then return end
					if not leave() and setBringNpc then setBringNpc(true) end

					if leave() then
						questTaken = false
					else
						local untilTime = os.clock() + FARM_DWELL
						while alive() and os.clock() < untilTime and not leave() do
							task.wait(0.1)
						end
						if leave() then
							questTaken = false
						else
							pointIdx = pointIdx % #points + 1
						end
					end
					end
				end
				task.wait(0.1)
			end
		end)
	end
	local _, setFarmSwitch = addToggle(farmPage, "Level Farm", false, farmFn)
	shared.WindowUI_setFarmSwitch = setFarmSwitch

	shared.WindowUI_pauseFarm = function(by)
		local st = shared.WindowUI_toggleStates or {}
		if not st["Progression/Level Farm"] then return end
		if shared.WindowUI_farmPaused then
			if by then shared.WindowUI_farmPausedBy = by end
			return
		end
		shared.WindowUI_farmPaused = os.clock()
		shared.WindowUI_farmPausedBy = by
		shared.WindowUI_farmInternal = true
		pcall(farmFn, false)
		shared.WindowUI_farmInternal = nil
	end
	do
		local PRIORITY_KEYS = { "Progression/Fight Selected Boss", "Server Hop / Hunt Developer" }
		task.spawn(function()
			while true do
				task.wait(1)
				local t = shared.WindowUI_farmPaused
				if t and os.clock() - t > 2 then
					local st = shared.WindowUI_toggleStates or {}
					if not st["Progression/Level Farm"] then
						shared.WindowUI_farmPaused = nil
					else
						local busy = (shared.WindowUI_coreFighting or shared.WindowUI_raidOn or shared.WindowUI_shopActive or shared.WindowUI_seaRunning or (shared.WindowUI_seaQueue and next(shared.WindowUI_seaQueue) ~= nil)) and true or false
						for _, k in ipairs(PRIORITY_KEYS) do if st[k] then busy = true end end
						for _, k in ipairs(shared.WindowUI_itemJobKeys or {}) do if st[k] then busy = true end end
						if not busy then
							shared.WindowUI_farmPaused = nil
							shared.WindowUI_farmInternal = true
							pcall(farmFn, true)
							shared.WindowUI_farmInternal = nil
							local by = shared.WindowUI_farmPausedBy
							shared.WindowUI_farmPausedBy = nil
						end
					end
				end
			end
		end)
	end

	local BOSS_LIST = {
		"The Gorilla King", "Bobby", "The Saw", "Yeti", "Mob Leader", "Vice Admiral", "Warden", "Chief Warden",
		"Swan", "Magma Admiral", "Fishman Lord", "Wysper", "Thunder God", "Cyborg", "Saber Expert", "Greybeard",
		"Diamond", "Jeremy", "Fajita", "Don Swan", "Smoke Admiral", "Cursed Captain", "Darkbeard",
		"Order", "Awakened Ice Admiral", "Tide Keeper", "Stone", "Island Empress", "Kilo Admiral",
		"Captain Elephant", "Beautiful Pirate", "Longma", "Cake Queen", "Soul Reaper", "Dough King",
		"rip_indra", "Diablo", "Urban", "Deandre",
		"The Gorrila King", "Chef",
	}
	local BOSS_SET = {}
	for _, n in ipairs(BOSS_LIST) do BOSS_SET[string.lower(n)] = true end
	shared.WindowUI_isBoss = function(n) return BOSS_SET[string.lower(tostring(n))] == true end

	shared.WindowUI_hideBoss = {}
	if shared.WindowUI_sea == 2 then shared.WindowUI_hideBoss["rip_indra"] = true end

	local selectedBoss = nil
	local bossToken = 0
	local setBossSwitch
	local bossSelectBtn

	local function listServerBosses()
		local result, seen = {}, {}
		local containers = {}
		local enemiesFolder = workspace:FindFirstChild("Enemies")
		if enemiesFolder then table.insert(containers, enemiesFolder) end
		table.insert(containers, game:GetService("ReplicatedStorage"))
		for _, container in ipairs(containers) do
			for _, m in ipairs(container:GetChildren()) do
				if m:IsA("Model") and BOSS_SET[string.lower(m.Name)] and not shared.WindowUI_hideBoss[string.lower(m.Name)] and not seen[m.Name] and bossIsAlive(m) then
					seen[m.Name] = true
					table.insert(result, { name = m.Name, model = m })
				end
			end
		end
		for name, m in pairs(deepBossCache) do
			if not seen[name] and not shared.WindowUI_hideBoss[string.lower(name)] and m.Parent and bossIsAlive(m) then
				seen[name] = true
				table.insert(result, { name = name, model = m })
			end
		end
		table.sort(result, function(a, b) return a.name < b.name end)
		return result
	end

	task.spawn(function()
		local reported = {}
		while true do
			if farmPage.Visible or shared.WindowUI_killAllOn then
				local ok = pcall(function()
					local found = {}
					local n = 0
					for _, d in ipairs(game:GetService("ReplicatedStorage"):GetDescendants()) do
						n += 1
						if n % 2000 == 0 then task.wait() end
						if d:IsA("Model") and BOSS_SET[string.lower(d.Name)] and bossIsAlive(d) then
							found[d.Name] = d
							if not reported[d.Name] then
								reported[d.Name] = true
								print("[WindowUI] boss " .. d.Name .. " found in " .. d:GetFullName())
							end
						end
					end
					deepBossCache = found
				end)
			end
			task.wait(8)
		end
	end)

	local bossListFrame = Instance.new("Frame")
	bossListFrame.Name = "ServerBossList"
	bossListFrame.Size = UDim2.new(1, 0, 0, 0)
	bossListFrame.AutomaticSize = Enum.AutomaticSize.Y
	bossListFrame.BackgroundTransparency = 1
	bossListFrame.Visible = false

	local bossListLayout = Instance.new("UIListLayout")
	bossListLayout.Padding = UDim.new(0, 6)
	bossListLayout.SortOrder = Enum.SortOrder.Name
	bossListLayout.Parent = bossListFrame

	local lastBossSignature = nil
	local function bossDistanceText(model)
		local c = player.Character
		local myRoot = c and c:FindFirstChild("HumanoidRootPart")
		local r = model and (model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart)
		if myRoot and r then
			return "  [" .. math.floor((r.Position - myRoot.Position).Magnitude) .. "m]"
		end
		return ""
	end

	local function updateBossButtonText(bosses)
		local here = false
		for _, b in ipairs(bosses) do
			if b.name == selectedBoss then here = true end
		end
		bossSelectBtn.Text = "Select Boss: " .. (selectedBoss and (selectedBoss .. (here and "" or " (Not Spawned)")) or "Not Selected")
			.. "  (" .. #bosses .. ")"
	end

	local function refreshBossList(force)
		local bosses = listServerBosses()
		updateBossButtonText(bosses)
		local names = {}
		for _, b in ipairs(bosses) do table.insert(names, b.name) end
		local signature = table.concat(names, "|") .. "#" .. tostring(selectedBoss)
		if not force and signature == lastBossSignature then
			for _, b in ipairs(bosses) do
				local item = bossListFrame:FindFirstChild(b.name)
				if item and item:IsA("TextButton") then item.Text = b.name .. bossDistanceText(b.model) end
			end
			return
		end
		lastBossSignature = signature

		for _, c in ipairs(bossListFrame:GetChildren()) do
			if c:IsA("TextButton") or c:IsA("TextLabel") then c:Destroy() end
		end
		for _, b in ipairs(bosses) do
			local item = Instance.new("TextButton")
			item.Name = b.name
			item.Size = UDim2.new(1, 0, 0, 32)
			item.BackgroundColor3 = (b.name == selectedBoss) and Color3.fromRGB(50, 160, 90) or Color3.fromRGB(70, 70, 86)
			item.Text = b.name .. bossDistanceText(b.model)
			item.Font = Enum.Font.GothamMedium
			item.TextSize = 14
			item.TextColor3 = Color3.fromRGB(255, 255, 255)
			item.TextTruncate = Enum.TextTruncate.AtEnd
			item.Parent = bossListFrame
			round(item, 16)
			glass(item, 0.45, 0.45, 0.78)
			liquidClick(item, 16)
			onClick(item, function()
				if selectedBoss == b.name then
					selectedBoss = nil
				else
					selectedBoss = b.name
				end
				refreshBossList(true)
				bossListFrame.Visible = false
			end)
		end
		if #bosses == 0 then
			local empty = Instance.new("TextLabel")
			empty.Name = "~empty"
			empty.Size = UDim2.new(1, 0, 0, 28)
			empty.BackgroundTransparency = 1
			empty.Text = "There are currently no bosses in this server"
			empty.Font = Enum.Font.GothamMedium
			empty.TextSize = 14
			empty.TextColor3 = Color3.fromRGB(215, 215, 225)
			empty.Parent = bossListFrame
		end
	end

	bossSelectBtn = addButton(farmPage, "Select Boss: Not Selected", function()
		if not bossListFrame.Visible then
			refreshBossList(true)
		end
		bossListFrame.Visible = not bossListFrame.Visible
	end)
	bossListFrame.Parent = farmPage
	bossListFrame.LayoutOrder = #farmPage:GetChildren()

	task.spawn(function()
		while true do
			if farmPage.Visible then pcall(refreshBossList, false) end
			task.wait(2)
		end
	end)
	pcall(refreshBossList, true)

	local setKillAll
	_, setBossSwitch = addToggle(farmPage, "Fight Selected Boss", false, function(state)
		if state and setKillAll then setKillAll(false) end
		bossToken += 1
		mover.target = nil
		mover.facing = nil
		if not state then
			if setAutoAttack then setAutoAttack(false) end
			if setBringNpc then setBringNpc(false) end
			return
		end
		if not selectedBoss then
			showToast("Select a boss above first")
			task.defer(function() if setBossSwitch then setBossSwitch(false) end end)
			return
		end
		if shared.WindowUI_pauseFarm then shared.WindowUI_pauseFarm() end
		if setSaberSwitch then setSaberSwitch(false) end
		if mover.setSea2 then mover.setSea2(false) end if mover.setSea3 then mover.setSea3(false) end if mover.setRip then mover.setRip(false) end
		if mover.stopItems then mover.stopItems() end

		local name = selectedBoss
		local myToken = bossToken
		local function alive() return myToken == bossToken end
		task.spawn(function()
			showToast("Boss fight: going after " .. name)
			fightBoss(name, alive, nil, DODGE_X, true, DODGE_Z)
			if not alive() then return end
			showToast("Boss fight: " .. name .. " defeated")
			setBossSwitch(false)
		end)
	end)


	-- At the bottom of the Farm page: Defeat All Bosses. Target the nearest boss in the server, then find the next nearest after defeating it.
	-- If no boss is present, wait in place for one to spawn.
	do
		local killAllToken = 0
		local killAllBtn
		killAllBtn, setKillAll = addToggle(farmPage, "Defeat All Bosses", false, function(state)
			killAllToken += 1
			shared.WindowUI_killAllOn = state or nil
			mover.target = nil
			mover.facing = nil
			if not state then
				if setAutoAttack then setAutoAttack(false) end
				if setBringNpc then setBringNpc(false) end
				return
			end
			if shared.WindowUI_pauseFarm then shared.WindowUI_pauseFarm() end
			if setSaberSwitch then setSaberSwitch(false) end
			if setBossSwitch then setBossSwitch(false) end
			if mover.setSea2 then mover.setSea2(false) end
			if mover.setSea3 then mover.setSea3(false) end
			if mover.setRip then mover.setRip(false) end
			if mover.stopItems then mover.stopItems() end

			local myToken = killAllToken
			local function alive() return myToken == killAllToken end
			task.spawn(function()
				local idlePos = nil
				while alive() do
					local c = player.Character
					local me = c and c:FindFirstChild("HumanoidRootPart")
					local hum = c and c:FindFirstChildOfClass("Humanoid")
					if not me or not hum or hum.Health <= 0 or os.clock() < (shared.WindowUI_respawnUntil or 0) then
						task.wait(0.5)
						continue
					end
					local best, bestDist = nil, math.huge
					for _, b in ipairs(listServerBosses()) do
						local r = b.model and (b.model:FindFirstChild("HumanoidRootPart") or b.model.PrimaryPart)
						local d = r and (r.Position - me.Position).Magnitude or (math.huge / 2)
						if not best or d < bestDist then best, bestDist = b, d end
					end
					if best then
						idlePos = nil
						local name = best.name
						local t0 = os.clock()
						-- If it does not appear within 20 seconds or another player defeats it, move to the next one.
						local function bossAlive()
							if not alive() then return false end
							if os.clock() - t0 > 20 and not bossIsAlive(findBossModel(name, false)) then return false end
							return true
						end
						fightBoss(name, bossAlive, nil, DODGE_X, true, DODGE_Z)
						if not alive() then return end
						task.wait(1)
					else
						-- No boss is currently in the server; wait in place for one to spawn.
						if setAutoAttack then setAutoAttack(false) end
						if setBringNpc then setBringNpc(false) end
						if not idlePos then
							idlePos = me.Position
							mover.target = idlePos
							mover.arrived = false
						end
						task.wait(2)
					end
				end
			end)
		end)
		killAllBtn.LayoutOrder = 100000
	end

	if shared.WindowUI_hopPage then
		local ripToken = 0
		local ripBtn
		local setRip
		local ripOn = false
		shared.WindowUI_ripApi = { isOn = function() return ripOn end }
		local RIP_NAMES = { "rip_indra True Form", "rip_indra" }
		local function findRip()
			for _, n in ipairs(RIP_NAMES) do
				if bossIsAlive(findBossModel(n, true)) then return n end
			end
		end
		ripBtn, setRip = addToggle(shared.WindowUI_hopPage, "Hunt Developer", false, function(state)
			ripOn = state
			ripToken += 1
			mover.target = nil
			mover.facing = nil
			if not state then
				if setAutoAttack then setAutoAttack(false) end
				if setBringNpc then setBringNpc(false) end
				return
			end
			if shared.WindowUI_sea == 2 then
				showToast("No developer found in Second Sea")
				task.defer(function() setRip(false) end)
				return
			end
			if shared.WindowUI_pauseFarm then shared.WindowUI_pauseFarm() end
			if setSaberSwitch then setSaberSwitch(false) end
			if setBossSwitch then setBossSwitch(false) end
			if mover.setSea2 then mover.setSea2(false) end
			if mover.setSea3 then mover.setSea3(false) end
			if mover.stopItems then mover.stopItems() end

			local myToken = ripToken
			local function alive() return myToken == ripToken end
			task.spawn(function()
				repeat task.wait(0.5) until game:IsLoaded() or not alive()
				repeat task.wait(0.5) until not alive() or (player.Character and player.Character:FindFirstChild("HumanoidRootPart"))
				local killed, emptySince = false, nil
				while alive() do
					local n = findRip()
					if n then
						emptySince = nil
						showToast("Developer hunt: found " .. n .. "，; going to fight")
						fightBoss(n, alive, nil, DODGE_X, true, DODGE_Z)
						if not alive() then return end
						killed = true
						task.wait(3)
					else
						if killed then break end
						if not emptySince then
							emptySince = os.clock()
							showToast("Developer hunt: not found in this server; hopping in 8 seconds")
						end
						if os.clock() - emptySince >= 8 then
							emptySince = nil
							local hop = shared.WindowUI_hopNow
							if not hop then
								showToast("Developer hunt: server hop is not ready")
								break
							end
							hop(alive)
						end
						task.wait(0.5)
					end
				end
				if not alive() then return end
				if killed then showToast("Developer hunt: finished") end
				setRip(false)
			end)
		end)
		ripBtn.LayoutOrder = 25
		mover.setRip = setRip
	end

	;(function()
		local page = shared.WindowUI_fruitPage
		if not page then return end

		local RAID_CENTER = Vector3.new(-5543, 313, -2964)
		local RAID_RADIUS = 1000
		local RAID_WAIT = 10

		local function mobAlive(m)
			if not m or not m.Parent then return false end
			local hrp = m:FindFirstChild("HumanoidRootPart")
			local hum = m:FindFirstChildOfClass("Humanoid")
			return hrp ~= nil and hum ~= nil and hum.Health > 0
		end

		local function scanRaid(folder)
			if not folder then return nil end
			for _, m in ipairs(folder:GetChildren()) do
				if m:IsA("Model") then
					local n = m.Name
					if n ~= "Oni2" and n ~= "rip_indra True Form"
						and not string.find(n, "Boss") and not string.find(n, "Friend") and not string.find(n, "Wraith")
						and mobAlive(m)
						and (m.HumanoidRootPart.Position - RAID_CENTER).Magnitude < RAID_RADIUS then
						return m
					end
				end
			end
			return nil
		end

		local function findRaidMob()
			return scanRaid(workspace:FindFirstChild("Enemies")) or scanRaid(game:GetService("ReplicatedStorage"))
		end

		local JOB_KEYS = { "Progression/Level Farm", "Progression/Fight Selected Boss", "Farming Quests/Obtain Saber", "Farming Quests/Second Sea Requirements", "Farming Quests/Third Sea Requirements", "Server Hop / Hunt Developer" }
		local function setJob(key, state)
			if key == "Progression/Level Farm" then if setFarmSwitch then setFarmSwitch(state) end
			elseif key == "Progression/Fight Selected Boss" then if setBossSwitch then setBossSwitch(state) end
			elseif key == "Farming Quests/Obtain Saber" then if setSaberSwitch then setSaberSwitch(state) end
			elseif key == "Farming Quests/Second Sea Requirements" then if mover.setSea2 then mover.setSea2(state) end
			elseif key == "Farming Quests/Third Sea Requirements" then if mover.setSea3 then mover.setSea3(state) end
			elseif key == "Server Hop / Hunt Developer" then if mover.setRip then mover.setRip(state) end
			elseif shared.WindowUI_setItemJob then shared.WindowUI_setItemJob(key, state) end
		end
		local function runningJobs()
			local st = shared.WindowUI_toggleStates or {}
			local list = {}
			for _, k in ipairs(JOB_KEYS) do if st[k] then list[#list + 1] = k end end
			for _, k in ipairs(shared.WindowUI_itemJobKeys or {}) do if st[k] then list[#list + 1] = k end end
			return list
		end
		local function build(kind)
		local label = (kind == "factory") and "Auto Factory Raid" or "Pirate Raid"
		local token = 0
		local fightingCore = false

		addToggle(page, label, false, function(state)
			token += 1
			if kind == "raid" then shared.WindowUI_raidOn = state or nil end
			if kind == "raid" or fightingCore then
				mover.target = nil
				mover.facing = nil
			end
			if not state then
				if kind == "raid" or fightingCore then
					if setAutoAttack then setAutoAttack(false) end
					if setBringNpc then setBringNpc(false) end
				end
				return
			end
			if kind == "raid" then
				if shared.WindowUI_pauseFarm then shared.WindowUI_pauseFarm() end
				if setSaberSwitch then setSaberSwitch(false) end
				if setBossSwitch then setBossSwitch(false) end
				if mover.setSea2 then mover.setSea2(false) end if mover.setSea3 then mover.setSea3(false) end if mover.setRip then mover.setRip(false) end
				if mover.stopItems then mover.stopItems() end
			end

			local myToken = token
			local function alive() return myToken == token end

			task.spawn(function()
				showToast(label .. ": Started")
				if kind == "factory" then
					local lastWait = os.clock()
					while alive() do
						local core = findBossModel("Core", false)
						if bossIsAlive(core) then
							local saved = runningJobs()
							showToast("Auto Factory: attacking the factory")
							fightingCore = true
							shared.WindowUI_coreFighting = true
							if setFarmSwitch then setFarmSwitch(false) end
							if setSaberSwitch then setSaberSwitch(false) end
							if setBossSwitch then setBossSwitch(false) end
							if mover.setSea2 then mover.setSea2(false) end if mover.setSea3 then mover.setSea3(false) end if mover.setRip then mover.setRip(false) end
							if mover.stopItems then mover.stopItems() end
							local fightStart = os.clock()
							pcall(fightBoss, "Core", alive, nil, DODGE_X, true, DODGE_Z)
							fightingCore = false
							shared.WindowUI_coreFighting = nil
							if alive() then
								mover.target = nil
								mover.facing = nil
								if setAutoAttack then setAutoAttack(false) end
								if setBringNpc then setBringNpc(false) end
								for _, k in ipairs(saved) do pcall(setJob, k, true) end
								if os.clock() - fightStart < 3 and bossIsAlive(findBossModel("Core", false)) then
									task.wait(10)
								end
							end
							lastWait = os.clock()
						end
						task.wait(1)
					end
				else
					pcall(equipMelee)
					if setBringNpc then setBringNpc(false) end
					if setAutoAttack then setAutoAttack(true) end
					local detect, lastSeen, lastMob = false, 0, nil
					while alive() do
						if shared.WindowUI_coreFighting then
							lastSeen = os.clock()
							task.wait(0.2)
							continue
						end
						local mob = findRaidMob()
						if mob then
							if setAutoAttack then setAutoAttack(true) end
							detect = true
							lastSeen = os.clock()
							local root = mob:FindFirstChild("HumanoidRootPart")
							if mob ~= lastMob then
								lastMob = mob
								mover.arrived = false
							end
							mover.target = root.Position + Vector3.new(0, BOSS_HEIGHT, 0)
						elseif detect and os.clock() - lastSeen >= RAID_WAIT then
							detect, lastMob = false, nil
							showToast("Pirate Raid: no pirates left; waiting for next wave")
						end
						task.wait(0.2)
					end
				end
			end)
		end)
		end
		build("factory")
		build("raid")
	end)()

	;(function()
		local page = shared.WindowUI_itemPage
		if not page then return end
		local ReplicatedStorage = game:GetService("ReplicatedStorage")
		local CollectionService = game:GetService("CollectionService")
		local loadFn = loadstring or load
		if type(loadFn) ~= "function" or type(setfenv) ~= "function" or type(getfenv) ~= "function" then
			warn("[WindowUI] Items: this executor has no loadstring / setfenv")
			return
		end

		local Settings = { ["Select Weapon"] = "Melee", ["Select Method Hop CDK1"] = {} }

		local function commF()
			local remotes = ReplicatedStorage:FindFirstChild("Remotes")
			return remotes and remotes:FindFirstChild("CommF_")
		end
		local CommF = {
			InvokeServer = function(_, ...)
				local cf = commF()
				if not cf then error("CommF_ not found") end
				return cf:InvokeServer(...)
			end,
		}

		local LABELS = {
			["Auto Trade Bone"] = "Auto Bone Gacha",
			["Auto Buy Legendary Sword"] = "Auto Buy Legendary Sword",
			["Auto Buy Haki Color"] = "Auto Buy Aura Color",
			["Hop Server [ Haki color or Legendary Sword]"] = "Hop Server After Purchase (Legendary Sword / Aura Color)",
			["Auto Get Rainbow Haki"] = "Obtain Rainbow Haki",
			["Auto Soul Guitar"] = "Obtain Soul Guitar",
			["Auto CDK"] = "Obtain Cursed Dual Katana",
			["Auto Yama"] = "Obtain Yama",
			["Auto Tushita"] = "Obtain Tushita",
			["Auto TTK"] = "Obtain Triple Katana",
			["Auto Craft Item Shark Anchor"] = "Craft Shark Anchor",
			["Auto Yoru Mini"] = "Obtain Dark Dagger",
			["Auto Yoru Mini (Hop Server)"] = "Hop Servers for Dark Dagger",
		}
		local PAGE_OF = {
			["Hop Server [ Haki color or Legendary Sword]"] = shared.WindowUI_hopPage,
			["Auto Yoru Mini (Hop Server)"] = shared.WindowUI_hopPage,
			["Auto Get Rainbow Haki"] = shared.WindowUI_questPage,
		}
		local TWIN_PAGE_OF = {
			["Auto Buy Haki Color"] = shared.WindowUI_hopPage,
			["Auto Buy Legendary Sword"] = shared.WindowUI_hopPage,
		}
		local TWIN_LABEL = {
			["Auto Buy Haki Color"] = "Auto Buy Aura Color",
			["Auto Buy Legendary Sword"] = "Auto Buy Legendary Sword",
		}
		local HOP_ORDER = {
			["Auto Buy Haki Color"] = 10,
			["Auto Buy Legendary Sword"] = 20,
			["Hop Server [ Haki color or Legendary Sword]"] = 60,
			["Auto Yoru Mini (Hop Server)"] = 70,
		}
		local MOVER_JOBS = {
			["Auto Get Rainbow Haki"] = true, ["Auto Soul Guitar"] = true, ["Auto CDK"] = true, ["Auto Yama"] = true,
			["Auto Tushita"] = true, ["Auto TTK"] = true,
			["Auto Craft Item Shark Anchor"] = true, ["Auto Yoru Mini"] = true,
		}
		local jobKeys = {}
		for title in pairs(MOVER_JOBS) do jobKeys[#jobKeys + 1] = (PAGE_OF[title] or page).Name .. "/" .. LABELS[title] end
		shared.WindowUI_itemJobKeys = jobKeys

		local function itemJobOn()
			for title in pairs(MOVER_JOBS) do
				if Settings[title] then return true end
			end
			return false
		end

		local function B()
			local list = shared.WindowUI_itemList and shared.WindowUI_itemList()
			if list then return list end
			local ok, inv = pcall(function() return CommF:InvokeServer("getInventory") end)
			if ok and type(inv) == "table" then return inv end
			return {}
		end

		local invCache, invTime = nil, 0
		local function CheckItemInventory(name)
			if not invCache or tick() - invTime > 1 then
				invCache = {}
				for _, it in pairs(B()) do invCache[it.Name] = true end
				invTime = tick()
			end
			return invCache[name] == true
		end
		local function CheckCountItem(name, need)
			for _, it in pairs(B()) do
				if it.Name == name and it.Count and it.Count >= need then return true end
			end
			return false
		end

		local function IsMobAlive(m)
			return m and m.Parent and m:FindFirstChild("HumanoidRootPart") and m:FindFirstChildWhichIsA("Humanoid")
				and m.Humanoid.Health > 0 or false
		end
		local function DetectItemPlr(name)
			if player.Character and player.Character:FindFirstChild(name) or player.Backpack:FindFirstChild(name) then
				return true
			end
		end
		local function sizepart(m)
			if not m or not m.Parent or not m:FindFirstChild("HumanoidRootPart") then return end
			if player:DistanceFromCharacter(m.HumanoidRootPart.Position) <= 50 then
				for _, p in ipairs(m:GetDescendants()) do
					if (p:IsA("Part") or p:IsA("MeshPart")) and p.CanCollide then p.CanCollide = false end
				end
			end
		end
		local function DetectMob(names)
			local best, bestD = nil, math.huge
			local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
			if not root then return nil end
			for _, m in ipairs(workspace.Enemies:GetChildren()) do
				if (typeof(names) == "table" and table.find(names, m.Name) or m.Name == names) and IsMobAlive(m) then
					local d = (m.HumanoidRootPart.Position - root.Position).Magnitude
					if d < bestD then bestD, best = d, m end
				end
			end
			return best
		end
		local function CheckNameBoss(names)
			for _, m in ipairs(ReplicatedStorage:GetChildren()) do
				if (typeof(names) == "table" and table.find(names, m.Name) or m.Name == names) and IsMobAlive(m) then return m end
			end
			for _, m in ipairs(workspace.Enemies:GetChildren()) do
				if (typeof(names) == "table" and table.find(names, m.Name) or m.Name == names) and IsMobAlive(m) then return m end
			end
		end
		local function equiptool(name)
			local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
			if name and hum and player.Backpack:FindFirstChild(name) and not hum.Sit then
				hum:EquipTool(player.Backpack:FindFirstChild(name))
			end
		end
		local function NameWeapon(tip, wantTool)
			local function find(c)
				if not c then return nil end
				for _, tool in ipairs(c:GetChildren()) do
					if tool:IsA("Tool") and tool.ToolTip == tip then return wantTool and tool or tool.Name end
				end
			end
			return find(player.Backpack) or find(player.Character)
		end

		local TableMobSpawn = {}
		local function stripLv(s) return (string.gsub(s, " %p?Lv%.? %d+%p?", "")) end
		local function DetectPartSpawnMob(name, skipIgnored)
			local plain = string.find(name, "Lv.") and stripLv(name) or name
			local function match(part)
				if not part:IsA("Part") then return false end
				local n = string.find(part.Name, "Lv.") and stripLv(part.Name) or part.Name
				return (n == name or n == plain) and (not skipIgnored or not part:FindFirstChild("Ignored"))
			end
			for _, part in pairs(TableMobSpawn) do
				if match(part) then return part end
			end
			local spawns = workspace:FindFirstChild("_WorldOrigin") and workspace._WorldOrigin:FindFirstChild("EnemySpawns")
			if spawns then
				for _, part in ipairs(spawns:GetChildren()) do
					if match(part) then table.insert(TableMobSpawn, part) return part end
				end
			end
			if type(getnilinstances) == "function" then
				for _, part in pairs(getnilinstances()) do
					if match(part) then table.insert(TableMobSpawn, part) return part end
				end
			end
			return nil
		end
		local function DeleteIgnoredMobSpawn()
			for _, part in pairs(TableMobSpawn) do
				if part:FindFirstChild("Ignored") then part.Ignored:Destroy() end
			end
		end
		local N = {}
		local envTable
		local function DetectNameTablePart(list)
			local used = envTable and rawget(envTable, "N") or N
			for _, n in next, list, nil do
				if not table.find(used, n) then return n end
			end
		end

		local ELITE = { "Diablo", "Urban", "Deandre" }
		local function DetectEliteHunter()
			for _, m in ipairs(ReplicatedStorage:GetChildren()) do
				if m:IsA("Model") and table.find(ELITE, m.Name) and IsMobAlive(m) then return m end
			end
			for _, m in ipairs(workspace.Enemies:GetChildren()) do
				if m:IsA("Model") and table.find(ELITE, m.Name) and IsMobAlive(m) then return m end
			end
		end

		local function PathFindChest()
			local spawns = workspace._WorldOrigin.PlayerSpawns.Pirates:GetChildren()
			for _, c in ipairs(spawns) do
				if c:IsA("Model") and c:FindFirstChild("Part") and not c:FindFirstChild("Ignored") then return c end
			end
		end
		local function GetNearestChest()
			local best, bestD = nil, math.huge
			for _, c in ipairs(CollectionService:GetTagged("_ChestTagged")) do
				if not c:GetAttribute("IsDisabled") and not c:FindFirstChild("Ignored") then
					local d = player:DistanceFromCharacter(c.Position)
					if d < bestD then bestD, best = d, c end
				end
			end
			return best
		end

		local function GetPirateRaid(inStorage)
			local list = (inStorage and ReplicatedStorage or workspace.Enemies):GetChildren()
			for _, m in ipairs(list) do
				if m:IsA("Model") and m.Name ~= "Oni2" and not string.find(m.Name, "Boss") and not string.find(m.Name, "Friend")
					and not string.find(m.Name, "Wraith") and m.Name ~= "rip_indra True Form" and IsMobAlive(m)
					and (m.HumanoidRootPart.Position - Vector3.new(-5543, 313, -2964)).Magnitude < 1000 then
					return m
				end
			end
		end

		local function DetectButtons()
			for _, b in ipairs(workspace.Map["Boat Castle"].Summoner.Circle:GetChildren()) do
				if b:IsA("Part") and b.Part.BrickColor.Name ~= "Lime green" then return b end
			end
		end
		local LEG_HAKI = { "Winter Sky", "Pure Red", "Snow White" }
		local function IsMisisngLegHaki(asList)
			local list = asList and {} or nil
			local text
			for _, c in pairs(CommF:InvokeServer("getColors")) do
				if table.find(LEG_HAKI, c.HiddenName) and not c.Unlocked then
					if list then table.insert(list, c.HiddenName) else text = text and (text .. ", " .. c.HiddenName) or c.HiddenName end
				end
			end
			return list or text
		end

		local function toTarget(cf)
			if typeof(cf) ~= "CFrame" then return end
			local pos = cf.Position
			local old = mover.target
			if not old or (old - pos).Magnitude > 6 then mover.arrived = false end
			mover.facing = nil
			mover.target = pos
		end
		local function ClickM1()
			if setAutoAttack then setAutoAttack(true) end
		end
		local function BringMob()
			if setBringNpc then setBringNpc(true) end
		end
		local function stopFighting()
			mover.target = nil
			mover.facing = nil
			mover.arrived = false
			if setAutoAttack then setAutoAttack(false) end
			if setBringNpc then setBringNpc(false) end
		end

		local function TouchPadHaki()
			local pad = DetectButtons()
			if not pad then return end
			local function equipSkin(skin)
				ReplicatedStorage.Modules.Net:FindFirstChild("RF/FruitCustomizerRF")
					:InvokeServer({ StorageName = skin, Type = "AuraSkin", Context = "Equip" })
			end
			local color = pad.BrickColor.Name
			if color == "Hot pink" then
				equipSkin("Winter Sky")
				toTarget(pad.CFrame)
				task.wait(2)
			elseif color == "Really red" then
				equipSkin("Pure Red")
				CommF:InvokeServer("activateColor", "Pure Red")
				toTarget(pad.CFrame)
				task.wait(2)
			elseif color == "Oyster" then
				equipSkin("Snow White")
				CommF:InvokeServer("activateColor", "Snow White")
				toTarget(pad.CFrame)
				task.wait(2)
			end
		end

		local function hopServer()
			local hop = shared.WindowUI_hopNow
			if not hop then
				showToast("Server-hop function not found")
				task.wait(2)
				return
			end
			hop(function()
				return itemJobOn() or Settings["Hop Server [ Haki color or Legendary Sword]"] == true
			end, 40)
		end

		local env_values = {
			t = player,
			A = { CreateNoti = function(o) showToast(tostring(o and (o.Desc or o.Title) or "")) end },
			Settings = Settings,
			SaveSettings = function(name, value) Settings[name] = value end,
			CommF = CommF,
			B = B,
			N = N,
			TableMobSpawn = TableMobSpawn,
			toTarget = toTarget,
			ClickM1 = ClickM1,
			BringMob = BringMob,
			UsedualFlock = function() end,
			sizepart = sizepart,
			IsMobAlive = IsMobAlive,
			DetectItemPlr = DetectItemPlr,
			DetectMob = DetectMob,
			CheckNameBoss = CheckNameBoss,
			equiptool = equiptool,
			NameWeapon = NameWeapon,
			CheckItemInventory = CheckItemInventory,
			CheckCountItem = CheckCountItem,
			DetectPartSpawnMob = DetectPartSpawnMob,
			DeleteIgnoredMobSpawn = DeleteIgnoredMobSpawn,
			DetectNameTablePart = DetectNameTablePart,
			DetectEliteHunter = DetectEliteHunter,
			PathFindChest = PathFindChest,
			GetNearestChest = GetNearestChest,
			GetPirateRaid = GetPirateRaid,
			DetectButtons = DetectButtons,
			IsMisisngLegHaki = IsMisisngLegHaki,
			TouchPadHaki = TouchPadHaki,
			HopServer = hopServer,
			SpecialHop = function() hopServer() end,
			TweenManager = { CancelCurrent = function() end },
			PrepareMultiSelectList = function(list) return list end,
			f = 0,
			e = { "Reborn Skeleton", "Demonic Soul", "Living Zombie", "Posessed Mummy" },
			NPCManager = setmetatable({}, {
				__index = function(_, k)
					return require(ReplicatedStorage:WaitForChild("NPCManager"))[k]
				end,
			}),
		}

		local setters = {}
		local function stopOtherJobs(except)
			for title in pairs(MOVER_JOBS) do
				if title ~= except and setters[title] then setters[title](false) end
			end
		end
		local function stopExternalJobs(keepFarm)
			if shared.WindowUI_shopStop then pcall(shared.WindowUI_shopStop) end
			if keepFarm then
				if shared.WindowUI_pauseFarm then shared.WindowUI_pauseFarm() end
			elseif setFarmSwitch then
				setFarmSwitch(false)
			end
			if setSaberSwitch then setSaberSwitch(false) end
			if setBossSwitch then setBossSwitch(false) end
			if mover.setSea2 then mover.setSea2(false) end if mover.setSea3 then mover.setSea3(false) end if mover.setRip then mover.setRip(false) end
		end
		shared.WindowUI_setItemJob = function(key, state)
			for title in pairs(MOVER_JOBS) do
				if (PAGE_OF[title] or page).Name .. "/" .. LABELS[title] == key and setters[title] then
					setters[title](state)
					return
				end
			end
		end
		shared.WindowUI_stopAllJobs = function() stopOtherJobs(nil) stopExternalJobs() end
		mover.stopItems = function() stopOtherJobs(nil) end

		local GetItemsSection = {}
		function GetItemsSection.CreateToggle(opts, cb)
			local title = opts.Title
			if title == "Auto Yoru Mini (Hop Server)"
				or title == "Hop Server [ Haki color or Legendary Sword]" then
				Settings[title] = false
				return
			end
			local label = LABELS[title] or title
			local isJob = MOVER_JOBS[title] == true
			local busy = false
			local setA, setB
			local function onChange(state, from)
				if busy then return end
				busy = true
				Settings[title] = state
				if isJob then
					stopFighting()
					if state then
						stopOtherJobs(title)
						stopExternalJobs(true)
					end
				end
				local ok, err = pcall(cb, state)
				if from == "A" and setB then setB(state) elseif from == "B" and setA then setA(state) end
				busy = false
				if not ok then error(err, 0) end
			end
			local bA, bB
			bA, setA = addToggle(PAGE_OF[title] or page, label, false, function(state) onChange(state, "A") end)
			if PAGE_OF[title] == shared.WindowUI_hopPage and HOP_ORDER[title] then bA.LayoutOrder = HOP_ORDER[title] end
			if TWIN_PAGE_OF[title] then
				bB, setB = addToggle(TWIN_PAGE_OF[title], TWIN_LABEL[title] or label, false, function(state) onChange(state, "B") end)
				if HOP_ORDER[title] then bB.LayoutOrder = HOP_ORDER[title] end
			end
			setters[title] = setA
		end
		local CDK_HOP_LABELS = {
			["Find Cake Queen"] = "Find Cake Queen",
			["Hop Raid Castle [ Delay 20s Hop Because check Raids Castle ]"] = "Check Pirate Raid Every 20 Seconds",
		}
		function GetItemsSection.CreateDropdown(opts)
			local chosen = Settings[opts.Title]
			local names = {}
			for name in pairs(opts.List) do names[#names + 1] = name end
			table.sort(names)
			local KEY = page.Name .. "/Cursed Dual Katana Server Hop Method"

			local dropBtn = Instance.new("TextButton")
			dropBtn.Size = UDim2.new(1, 0, 0, 36)
			dropBtn.BackgroundColor3 = INACTIVE_COLOR
			dropBtn.Font = Enum.Font.GothamMedium
			dropBtn.TextSize = 15
			dropBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
			dropBtn.Parent = page
			dropBtn.LayoutOrder = #page:GetChildren()
			round(dropBtn, 18)
			glass(dropBtn, 0.45, 0.45, 0.78)
			liquidClick(dropBtn, 18)

			local optionsFrame = Instance.new("Frame")
			optionsFrame.Size = UDim2.new(1, 0, 0, 0)
			optionsFrame.AutomaticSize = Enum.AutomaticSize.Y
			optionsFrame.BackgroundTransparency = 1
			optionsFrame.Visible = false
			optionsFrame.Parent = page
			optionsFrame.LayoutOrder = #page:GetChildren()
			local optLayout = Instance.new("UIListLayout")
			optLayout.Padding = UDim.new(0, 6)
			optLayout.SortOrder = Enum.SortOrder.LayoutOrder
			optLayout.Parent = optionsFrame

			local optionButtons = {}
			local function refresh()
				local picked = {}
				for _, name in ipairs(names) do
					local on = chosen[name] == true
					if on then picked[#picked + 1] = CDK_HOP_LABELS[name] or name end
					local ob = optionButtons[name]
					if ob then
						ob.Text = (on and "✓  " or "      ") .. (CDK_HOP_LABELS[name] or name)
						ob.BackgroundColor3 = on and Color3.fromRGB(50, 160, 90) or INACTIVE_COLOR
					end
				end
				local txt = #picked > 0 and table.concat(picked, "、") or "Not Selected"
				dropBtn.Text = "CDK Server Hop Method:  " .. txt .. (optionsFrame.Visible and "  ▲" or "  ▼")
			end
			local function save()
				local list = {}
				for _, name in ipairs(names) do
					if chosen[name] then list[#list + 1] = name end
				end
				local sv = shared.WindowUI_save
				if sv then sv.set(KEY, list) end
			end
			for idx, name in ipairs(names) do
				local ob = Instance.new("TextButton")
				ob.Size = UDim2.new(1, 0, 0, 32)
				ob.BackgroundColor3 = INACTIVE_COLOR
				ob.Font = Enum.Font.GothamMedium
				ob.TextSize = 14
				ob.TextColor3 = Color3.fromRGB(255, 255, 255)
				ob.LayoutOrder = idx
				ob.Parent = optionsFrame
				round(ob, 14)
				optionButtons[name] = ob
				onClick(ob, function()
					chosen[name] = (not chosen[name]) or nil
					refresh()
					save()
				end)
			end
			onClick(dropBtn, function()
				optionsFrame.Visible = not optionsFrame.Visible
				refresh()
			end)
			refresh()
			local sv = shared.WindowUI_save
			if sv then
				sv.rows[#sv.rows + 1] = { key = KEY, apply = function(v)
					for k in pairs(chosen) do chosen[k] = nil end
					if type(v) == "table" then
						for _, name in ipairs(v) do chosen[name] = true end
					end
					refresh()
				end }
			end
		end
		env_values.GetItemsSection = GetItemsSection

		local NO_NPC_WAIT = 3
		local BUY_TRIES = 3
		local function swordSet()
			local set = {}
			for _, it in pairs(B()) do
				if it.Name and (it.Type == nil or it.Type == "Sword") then set[it.Name] = true end
			end
			return set
		end
		local function colorSet()
			local set = {}
			local ok, list = pcall(function() return CommF:InvokeServer("getColors") end)
			if ok and type(list) == "table" then
				for _, c in pairs(list) do
					if type(c) == "table" and c.Unlocked then set[tostring(c.HiddenName or c.Name or "?")] = true end
				end
			end
			return set
		end
		local LEGEND_SWORDS = { "Shisui", "Saddi", "Wando" }
		local function findSwordName(v, depth)
			depth = depth or 0
			if depth > 3 then return nil end
			local t = type(v)
			if t == "string" then
				local low = string.lower(v)
				for _, n in ipairs(LEGEND_SWORDS) do
					if string.find(low, string.lower(n), 1, true) then return n end
				end
			elseif t == "table" then
				for k, x in pairs(v) do
					local r = findSwordName(k, depth + 1) or findSwordName(x, depth + 1)
					if r then return r end
				end
			end
			return nil
		end
		local function swordNameFromNpc(npc)
			if not npc then return nil end
			for _, v in pairs(npc:GetAttributes()) do
				local r = findSwordName(v)
				if r then return r end
			end
			for _, o in ipairs(npc:GetDescendants()) do
				local r
				if o:IsA("ProximityPrompt") then
					r = findSwordName(o.ObjectText) or findSwordName(o.ActionText)
				elseif o:IsA("TextLabel") or o:IsA("TextButton") then
					r = findSwordName(o.Text)
				elseif o:IsA("StringValue") then
					r = findSwordName(o.Value)
				end
				r = r or findSwordName(o.Name)
				if r then return r end
			end
			return nil
		end
		local function buyAndCompare(getSet, invokeBuy, nameOf)
			local before = getSet()
			local ok, res = pcall(invokeBuy)
			if not ok then return nil end
			if res ~= nil then warn("[WindowUI] Auto-buy remote returned: " .. tostring(res)) end
			task.wait(0.6)
			local new = {}
			for name in pairs(getSet()) do
				if not before[name] then new[#new + 1] = name end
			end
			if #new > 0 then return "bought", table.concat(new, ", ") end
			return "owned", nameOf and nameOf(res) or nil
		end
		local DEALERS = {
			{ key = "Auto Buy Legendary Sword", npc = "Legendary Sword Dealer", label = "Legendary Sword",
				buy = function(npc)
					return buyAndCompare(swordSet, function() return CommF:InvokeServer("LegendarySwordDealer", "2") end,
						function(res) return findSwordName(res) or swordNameFromNpc(npc) end)
				end },
			{ key = "Auto Buy Haki Color", npc = "Barista Cousin", label = "Aura Color",
				buy = function()
					return buyAndCompare(colorSet, function() return CommF:InvokeServer("BaristaCousin", "2") end)
				end },
		}
		local dealerState = {}
		for _, d in ipairs(DEALERS) do dealerState[d.key] = { state = "wait" } end

		local function findDealerNpc(name)
			local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
			local best, bestDist
			for _, folder in ipairs({ workspace:FindFirstChild("NPCs"), ReplicatedStorage:FindFirstChild("NPCs") }) do
				if folder then
					for _, npc in ipairs(folder:GetChildren()) do
						local hrp = npc.Name == name and npc:FindFirstChild("HumanoidRootPart")
						if hrp and npc:GetAttribute("NPCLoaded") ~= false and npc:GetAttribute("NPCReady") ~= false then
							local d = root and (root.Position - hrp.Position).Magnitude or 0
							if not bestDist or d < bestDist then best, bestDist = npc, d end
						end
					end
				end
			end
			if best then return best end
			local okM, mgr = pcall(function() return require(ReplicatedStorage:WaitForChild("NPCManager", 2)) end)
			if okM and mgr then
				local okN, npc = pcall(function() return mgr.getNPCsByName(name)[1]._modelState._instance end)
				if okN and npc and npc:FindFirstChild("HumanoidRootPart") then return npc end
			end
			return nil
		end

		shared.WindowUI_buyApi = {
			isOn = function() return Settings["Auto Buy Haki Color"] == true or Settings["Auto Buy Legendary Sword"] == true end,
			status = function()
				for _, d in ipairs(DEALERS) do
					if Settings[d.key] == true and dealerState[d.key].state == "wait" then return "wait" end
				end
				return "done"
			end,
		}

		task.spawn(function()
			while true do
				task.wait(0.25)
				pcall(function()
					for _, d in ipairs(DEALERS) do
						local st = dealerState[d.key]
						if Settings[d.key] ~= true then
							st.state, st.missingSince, st.tries = "wait", nil, nil
						elseif st.state == "wait" and not st.buying then
							local dealerNpc = findDealerNpc(d.npc)
							if dealerNpc then
								st.missingSince = nil
								st.buying = true
								task.spawn(function()
									local ok, kind, names = pcall(d.buy, dealerNpc)
									if ok and kind == "bought" then
										st.state = "done"
										if d.key == "Auto Buy Legendary Sword" then
											showToast("Legendary Sword purchased (" .. tostring(names) .. "）")
										else
											showToast("Purchased " .. d.label .. ": " .. tostring(names))
										end
									elseif ok and kind == "owned" then
										st.state = "done"
										if d.key == "Auto Buy Legendary Sword" then
											showToast("Already owned (" .. tostring(names or "Legendary Sword") .. "); cannot be purchased")
										else
											showToast("Already owned " .. d.label .. "，continue server hopping")
										end
									else
										st.tries = (st.tries or 0) + 1
										if st.tries >= BUY_TRIES then
											st.state = "done"
											showToast("Auto-buy" .. d.label .. ": Purchase failed; continue server hopping")
										end
									end
									st.buying = false
								end)
							else
								st.missingSince = st.missingSince or os.clock()
								if os.clock() - st.missingSince >= NO_NPC_WAIT then
									st.state = "absent"
									if d.key == "Auto Buy Legendary Sword" then
										showToast("Hidden dealer NPC not found")
									else
										showToast("Auto-buy" .. d.label .. ": This server does not have " .. d.npc)
									end
								end
							end
						end
					end
				end)
			end
		end)

		task.spawn(function()
			while true do
				task.wait(1)
				pcall(function()
					if Settings["Auto Trade Bone"] then CommF:InvokeServer("Bones", "Buy", 1, 1) end
				end)
			end
		end)

		local DEV_SRC = [=====[
GetItemsSection.CreateToggle(
	{ Title = "Auto Trade Bone", Desc = nil, Default = Settings["Auto Trade Bone"] or false },
	function(g)
		SaveSettings("Auto Trade Bone", g)
	end
)
GetItemsSection.CreateToggle(
	{ Title = "Auto Buy Legendary Sword", Desc = nil, Default = Settings["Auto Buy Legendary Sword"] or false },
	function(g)
		SaveSettings("Auto Buy Legendary Sword", g)
	end
)
GetItemsSection.CreateToggle(
	{ Title = "Auto Buy Haki Color", Desc = nil, Default = Settings["Auto Buy Haki Color"] or false },
	function(g)
		SaveSettings("Auto Buy Haki Color", g)
	end
)
GetItemsSection.CreateToggle(
	{
		Title = "Hop Server [ Haki color or Legendary Sword]",
		Desc = nil,
		Default = Settings["Hop Server [ Haki color or Legendary Sword]"] or false,
	},
	function(g)
		SaveSettings("Hop Server [ Haki color or Legendary Sword]", g)
	end
)
local g = { "Stone", "Hydra Leader", "Kilo Admiral", "Captain Elephant", "Beautiful Pirate" }
function DetectQuestRainBowHaki(R)
	if not R then
		for R, R in next, g, nil do
			if
				game:GetService("Players").LocalPlayer.PlayerGui.Main.Quest.Visible
				and (string.find(game.Players.LocalPlayer.PlayerGui.Main.Quest.Container.QuestTitle.Title.Text, R))
			then
				return false
			end
		end
		for R, R in next, g, nil do
			if
				not string.find(game.Players.LocalPlayer.PlayerGui.Main.Quest.Container.QuestTitle.Title.Text, R)
				or not game:GetService("Players").LocalPlayer.PlayerGui.Main.Quest.Visible
			then
				return true
			end
		end
	else
		for R, R in next, g, nil do
			if string.find(game.Players.LocalPlayer.PlayerGui.Main.Quest.Container.QuestTitle.Title.Text, R) then
				return R
			end
		end
	end
end
function GetRainBowHaki()
	if game.ReplicatedStorage.Remotes.CommF_:InvokeServer("HornedMan") == 1 then
		A.CreateNoti({ Title = "Kitty Hub", Desc = "Rainbow Aura obtained", ShowTime = 5 })
		wait(5)
		return
	end
	local g = workspace.NPCs:FindFirstChild("Horned Man")
		or (game:GetService("ReplicatedStorage").NPCs:FindFirstChild("Horned Man"))
		or NPCManager.getNPCsByName("Horned Man")[1]._modelState._instance
	if DetectQuestRainBowHaki() then
		if t:DistanceFromCharacter(g.HumanoidRootPart.Position) > 8 then
			toTarget(g.HumanoidRootPart.CFrame)
		else
			wait(2)
			game.ReplicatedStorage.Remotes.CommF_:InvokeServer("HornedMan", "Bet")
		end
	else
		local g = CheckNameBoss(DetectQuestRainBowHaki(true))
		if g then
			repeat
				task.wait()
				sizepart(g)
				if Settings["Select Weapon"] == "Blox Fruit" then
					toTarget(g.HumanoidRootPart.CFrame * CFrame.new(-7, 20, 0))
				else
					toTarget(g.HumanoidRootPart.CFrame * CFrame.new(7, 20, 0))
				end
				ClickM1(g)
				UsedualFlock()
			until not IsMobAlive(g) or not Settings["Auto Get Rainbow Haki"]
		else
			A.CreateNoti({ Title = "Kitty Hub", Desc = "Waiting for Boss to spawn", ShowTime = 5 })
			wait(5)
		end
	end
end
GetItemsSection.CreateToggle(
	{ Title = "Auto Get Rainbow Haki", Desc = nil, Default = Settings["Auto Get Rainbow Haki"] or false },
	function(g)
		if g then
			spawn(function()
				while Settings["Auto Get Rainbow Haki"] and (task.wait(0.1)) do
					local R, R = pcall(function()
						GetRainBowHaki()
					end)
				end
			end)
		end
		SaveSettings("Auto Get Rainbow Haki", g)
	end
)
function CountZombie(g)
	local R = 0
	for m, m in pairs(game.workspace.Enemies:GetChildren()) do
		R = if m.Name == "Living Zombie" and m.Humanoid.Health > 0 then if not g then R + 1 else R else R
	end
	return R
end
BlankTablets = { "Segment6", "Segment2", "Segment8", "Segment9", "Segment5" }
Trophy =
	{ Segment1 = "Trophy1", Segment3 = "Trophy2", Segment4 = "Trophy3", Segment7 = "Trophy4", Segment10 = "Trophy5" }
Pipes = {
	Part1 = "Really black",
	Part2 = "Really black",
	Part3 = "Dusty Rose",
	Part4 = "Storm blue",
	Part5 = "Really black",
	Part6 = "Parsley green",
	Part7 = "Really black",
	Part8 = "Dusty Rose",
	Part9 = "Really black",
	Part10 = "Storm blue",
}
function DetectHighHealthMob(g)
	local R, m = 0
	for l, S in pairs(game.Workspace.Enemies:GetChildren()) do
		if (typeof(g) == "table" and (table.find(g, S.Name)) or S.Name == g) and (IsMobAlive(S)) then
			l = S.Humanoid.Health
			if l > R then
				R, m = l, S
			end
		end
	end
	return m
end
function GuitarPuzzleProgress()
	if not CommF:InvokeServer("GuitarPuzzleProgress", "Check") then
		if
			game.Lighting.Sky.MoonTextureId == "http://www.roblox.com/asset/?id=9709149431"
			and (game.Lighting.ClockTime > 16 or game.Lighting.ClockTime < 5)
		then
			if t:DistanceFromCharacter(Vector3.new(-8654.314453125, 140.9499053955078, 6167.5283203125)) > 50 then
				toTarget(CFrame.new(-8654.314453125, 140.9499053955078, 6167.5283203125))
			end
			CommF:InvokeServer("gravestoneEvent", 2)
			CommF:InvokeServer("gravestoneEvent", 2, true)
			task.wait(1)
		else
			A.CreateNoti({ Title = "Kitty Hub", Desc = "Hop servers to find a Full Moon", ShowTime = 5 })
			SpecialHop("FullMoon")
		end
	else
		if t.PlayerGui.Main.Dialogue.Visible then
			game:GetService("VirtualUser"):Button1Down(Vector2.new(0, 0))
			game:GetService("VirtualUser"):Button1Down(Vector2.new(0, 0))
		end
		if not CommF:InvokeServer("GuitarPuzzleProgress", "Check").Swamp then
			if
				(
					CFrame.new(-10171.7607421875, 138.62667846679688, 6008.0654296875).Position
					- t.Character.HumanoidRootPart.Position
				).Magnitude > 100
			then
				toTarget(CFrame.new(-10171.7607421875, 158.62667846679688, 6008.0654296875))
			elseif CountZombie() == 6 then
				repeat
					task.wait()
					local g = (DetectHighHealthMob("Living Zombie"))
					repeat
						task.wait()
						g = DetectHighHealthMob("Living Zombie")
						sizepart(g)
						UsedualFlock()
						ClickM1(g)
						if Settings["Select Weapon"] == "Blox Fruit" then
							toTarget(g.HumanoidRootPart.CFrame * CFrame.new(-7, 20, 0))
						else
							toTarget(g.HumanoidRootPart.CFrame * CFrame.new(7, 20, 0))
						end
					until not IsMobAlive(g)
				until CountZombie() == 0
			end
			return
		elseif not CommF:InvokeServer("GuitarPuzzleProgress", "Check").Gravestones then
			if t:DistanceFromCharacter(Vector3.new(-8761.4765625, 142.10487365722656, 6086.07861328125)) > 50 then
				toTarget(CFrame.new(-8761.4765625, 142.10487365722656, 6086.07861328125))
			else
				local g = {
					game.workspace.Map["Haunted Castle"].Placard1.Right.ClickDetector,
					game.workspace.Map["Haunted Castle"].Placard2.Right.ClickDetector,
					game.workspace.Map["Haunted Castle"].Placard3.Left.ClickDetector,
					game.workspace.Map["Haunted Castle"].Placard4.Right.ClickDetector,
					game.workspace.Map["Haunted Castle"].Placard5.Left.ClickDetector,
					game.workspace.Map["Haunted Castle"].Placard6.Left.ClickDetector,
					game.workspace.Map["Haunted Castle"].Placard7.Left.ClickDetector,
				}
				for R, R in pairs(g) do
					fireclickdetector(R)
				end
			end
		elseif not CommF:InvokeServer("GuitarPuzzleProgress", "Check").Ghost then
			if t:DistanceFromCharacter(Vector3.new(-9755.6591796875, 271.0661315917969, 6290.61474609375)) > 50 then
				toTarget(CFrame.new(-9755.6591796875, 271.0661315917969, 6290.61474609375))
			end
			CommF:InvokeServer("GuitarPuzzleProgress", "Ghost")
			task.wait(3)
		elseif not CommF:InvokeServer("GuitarPuzzleProgress", "Check").Trophies then
			if t:DistanceFromCharacter(Vector3.new(-9530.0126953125, 6.104853630065918, 6054.83349609375)) > 50 then
				toTarget(CFrame.new(-9530.0126953125, 6.104853630065918, 6054.83349609375))
			end
			local g = game.workspace.Map["Haunted Castle"].Tablet
			for R, m in pairs(BlankTablets) do
				R = g[m]
				if R.Line.Position.X ~= -9707.86328125 then
					repeat
						task.wait()
						fireclickdetector(R.ClickDetector)
					until R.Line.Position.X == -9707.86328125
				end
			end
			for R, m in pairs(Trophy) do
				local l = tostring(game.workspace.Map["Haunted Castle"].Trophies.Quest[m].Handle.CFrame):split(", ")[4]
				m = if l == "1" or l == "-1" then "90" else "180"
				if not string.find(tostring(g[R].Line.Rotation.Z), m) then
					repeat
						task.wait()
						fireclickdetector(g[R].ClickDetector)
					until string.find(tostring(g[R].Line.Rotation.Z), m)
				end
			end
		elseif not CommF:InvokeServer("GuitarPuzzleProgress", "Check").Pipes then
			for g, R in pairs(Pipes) do
				local m = game.workspace.Map["Haunted Castle"]["Lab Puzzle"].ColorFloor.Model[g]
				if m.BrickColor.Name ~= R then
					repeat
						task.wait()
						fireclickdetector(m.ClickDetector)
					until m.BrickColor.Name == R
				end
			end
		end
	end
end
function DetectRequestSoulGuitar()
	local g, R, m = {}
	if not CheckCountItem("Ectoplasm", 250) then
		m, g, R =
			"TravelDressrosa",
			{ "Ship Deckhand", "Ship Steward", "Ship Officer", "Ship Engineer" },
			getgenv().CheckPlaceId2
	elseif not CheckCountItem("Bones", 500) then
		m, g, R =
			"TravelZou",
			{ "Reborn Skeleton", "Demonic Soul", "Living Zombie", "Posessed Mummy" },
			getgenv().CheckPlaceId
	end
	return g, R, m
end
function AutoSoulGuitar()
	if
		game:GetService("ReplicatedStorage").Remotes.CommF_:InvokeServer("soulGuitarBuy", true)
		== "[You already own this item.]"
	then
		A.CreateNoti({ Title = "Kitty Hub", Desc = "You already own this item", ShowTime = 5 })
		task.wait(5)
		return
	end
	if t.Data.Fragments.Value < 5000 then
		A.CreateNoti({ Title = "Kitty Hub", Desc = "F currency has reached 5,000 or more", ShowTime = 5 })
		wait(5)
		return
	end
	if CheckCountItem("Dark Fragment", 1) and (CheckCountItem("Ectoplasm", 250)) and (CheckCountItem("Bones", 500)) then
		game:GetService("ReplicatedStorage").Remotes.CommF_:InvokeServer("soulGuitarBuy", true)
		game:GetService("ReplicatedStorage").Remotes.CommF_:InvokeServer("soulGuitarBuy")
		if game.PlaceId == getgenv().CheckPlaceId then
			GuitarPuzzleProgress()
		else
			game:GetService("ReplicatedStorage").Remotes.CommF_:InvokeServer("TravelZou")
		end
		return
	end
	if not CheckCountItem("Dark Fragment", 1) then
		if game.PlaceId == getgenv().CheckPlaceId2 then
			if CheckNameBoss("Darkbeard") then
				local g = CheckNameBoss("Darkbeard")
				if g then
					repeat
						task.wait()
						sizepart(g)
						if Settings["Select Weapon"] == "Blox Fruit" then
							toTarget(g.HumanoidRootPart.CFrame * CFrame.new(-7, 20, 0))
						else
							toTarget(g.HumanoidRootPart.CFrame * CFrame.new(7, 20, 0))
						end
						UsedualFlock()
						ClickM1(g)
					until not IsMobAlive(g) or not Settings["Auto Soul Guitar"]
				end
			elseif
				t.Character:FindFirstChild("Fist of Darkness") or (t.Backpack:FindFirstChild("Fist of Darkness"))
			then
				if
					(
						game:GetService("Workspace").Map.DarkbeardArena.Summoner.Detection.Position
						- t.Character.HumanoidRootPart.Position
					).Magnitude <= 5
				then
					equiptool("Fist of Darkness")
					firetouchinterest(
						game.Players.LocalPlayer.Character["Fist of Darkness"].Handle,
						game:GetService("Workspace").Map.DarkbeardArena.Summoner.Detection,
						0
					)
					firetouchinterest(
						game.Players.LocalPlayer.Character["Fist of Darkness"].Handle,
						game:GetService("Workspace").Map.DarkbeardArena.Summoner.Detection,
						1
					)
					firetouchinterest(
						t.Character.HumanoidRootPart,
						game:GetService("Workspace").Map.DarkbeardArena.Summoner.Detection,
						0
					)
					firetouchinterest(
						t.Character.HumanoidRootPart,
						game:GetService("Workspace").Map.DarkbeardArena.Summoner.Detection,
						1
					)
				else
					toTarget(game:GetService("Workspace").Map.DarkbeardArena.Summoner.Detection.CFrame)
				end
			else
				local g = GetNearestChest()
				if g then
					local R
					repeat
						task.wait()
						if
							(game.Players.LocalPlayer.Character.HumanoidRootPart.Position - g.Position).Magnitude <= 5
						then
							if not R then
								R = (tick())
							elseif tick() - R >= 5 then
								Instance.new("IntValue", g).Name = "Ignored"
								wait(0.5)
							end
							game:GetService("VirtualInputManager"):SendKeyEvent(true, "Space", false, game)
							wait()
							game:GetService("VirtualInputManager"):SendKeyEvent(false, "Space", false, game)
							TweenManager.CancelCurrent()
						end
						toTarget(g.CFrame, true)
					until not g
						or not g.Parent
						or not Settings["Auto Soul Guitar"]
						or (t.Character:FindFirstChild("Fist of Darkness"))
						or (t.Backpack:FindFirstChild("Fist of Darkness"))
						or (g:GetAttribute("IsDisabled"))
						or (g:FindFirstChild("Ignored"))
						or not g:FindFirstChild("TouchInterest")
				else
					local g = PathFindChest()
					if g then
						toTarget(g.Part.CFrame)
						if
							(g.Part.Position - t.Character.HumanoidRootPart.Position).Magnitude <= 100
							or (GetNearestChest())
						then
							Instance.new("IntValue", g).Name = "Ignored"
						end
					else
						for g, g in pairs(game:GetService("Workspace")._WorldOrigin.PlayerSpawns.Pirates:GetChildren()) do
							if g:FindFirstChild("Ignored") then
								g:FindFirstChild("Ignored"):Destroy()
							end
						end
					end
				end
			end
		else
			game:GetService("ReplicatedStorage").Remotes.CommF_:InvokeServer("TravelDressrosa")
		end
	else
		local g, R, m = DetectRequestSoulGuitar()
		if game.PlaceId == R then
			local R = DetectMob(g)
			if R then
				repeat
					task.wait()
					sizepart(R)
					BringMob(R)
					UsedualFlock()
					ClickM1(R)
					if Settings["Select Weapon"] == "Blox Fruit" then
						toTarget(R.HumanoidRootPart.CFrame * CFrame.new(-7, 20, 0))
					else
						toTarget(R.HumanoidRootPart.CFrame * CFrame.new(7, 20, 0))
					end
				until not IsMobAlive(R) or not Settings["Auto Soul Guitar"]
			elseif typeof(g) == "table" then
				if #N >= #g then
					N = {}
					return
				end
				local R = DetectPartSpawnMob(DetectNameTablePart(g))
				if R then
					table.insert(N, DetectNameTablePart(g))
					repeat
						wait()
						toTarget(R.CFrame * CFrame.new(0, 60, 0))
					until (R.Position - t.Character.HumanoidRootPart.Position).Magnitude <= 100
						or (DetectMob(g))
						or not Settings["Auto Soul Guitar"]
					wait(1)
				end
			else
				local R = DetectPartSpawnMob(g, true)
				if R then
					Instance.new("IntValue", R).Name = "Ignored"
					repeat
						wait()
						toTarget(R.CFrame * CFrame.new(0, 60, 0))
					until (R.Position - t.Character.HumanoidRootPart.Position).Magnitude <= 100
						or (DetectMob(g))
						or not Settings["Auto Soul Guitar"]
					wait(1)
				else
					DeleteIgnoredMobSpawn()
				end
			end
		else
			game:GetService("ReplicatedStorage").Remotes.CommF_:InvokeServer(m)
		end
	end
end
GetItemsSection.CreateToggle(
	{ Title = "Auto Soul Guitar", Desc = nil, Default = Settings["Auto Soul Guitar"] or false },
	function(g)
		if g then
			spawn(function()
				while Settings["Auto Soul Guitar"] and (task.wait(0.1)) do
					local R, R = pcall(function()
						AutoSoulGuitar()
					end)
				end
			end)
		end
		SaveSettings("Auto Soul Guitar", g)
	end
)
StartGood = true
function QuestGood3()
	AllNPCS = {}
	for g, g in pairs(game:GetService("Workspace").NPCs:GetChildren()) do
		table.insert(AllNPCS, g)
	end
	for g, g in pairs(game:GetService("ReplicatedStorage").NPCs:GetChildren()) do
		table.insert(AllNPCS, g)
	end
	for g, g in pairs(AllNPCS) do
		if g.Name:match("Luxury Boat Dealer") then
			t.Character.HumanoidRootPart.CFrame = g.HumanoidRootPart.CFrame
			game:GetService("ReplicatedStorage").Remotes.CommF_
				:InvokeServer(unpack({ [1] = "CDKQuest", [2] = "BoatQuest", [3] = g }))
		end
	end
end
function QuestGood4()
	if
		(game.Players.LocalPlayer.Character.HumanoidRootPart.Position - Vector3.new(
			-5543.5327148438,
			313.80062866211,
			-2964.2585449219
		)).magnitude > 1000
	then
		toTarget(CFrame.new(-5543.5327148438, 313.80062866211, -2964.2585449219))
	else
		local g = GetPirateRaid() or (GetPirateRaid(true))
		if g then
			repeat
				task.wait()
				equiptool(NameWeapon("Sword"))
				sizepart(g)
				ClickM1(g)
				if Settings["Select Weapon"] == "Blox Fruit" then
					toTarget(g.HumanoidRootPart.CFrame * CFrame.new(-7, 20, 0))
				else
					toTarget(g.HumanoidRootPart.CFrame * CFrame.new(7, 20, 0))
				end
			until not IsMobAlive(g)
		else
			if
				(Settings["Select Method Hop CDK1"] or {})["Hop Raid Castle [ Delay 20s Hop Because check Raids Castle ]"]
			then
				A.CreateNoti({
					Title = "Kitty Hub",
					Desc = "Wait 20 seconds and check for a Pirate Raid; hop if none is found",
					ShowTime = 5,
				})
				local g = tick()
				repeat
					wait()
				until GetPirateRaid() or (GetPirateRaid(true)) or tick() - g >= 20
				if not (GetPirateRaid() or (GetPirateRaid(true))) then
					SpecialHop("Raid Castle")
				end
			else
				A.CreateNoti({ Title = "Kitty Hub", Desc = "Waiting for Pirate Raid", ShowTime = 5 })
			end
			wait(5)
		end
	end
end
function TourchGood5()
	return if game:GetService("Workspace").Map.HeavenlyDimension.Torch1.ProximityPrompt.Enabled
		then "1"
		else if game:GetService("Workspace").Map.HeavenlyDimension.Torch2.ProximityPrompt.Enabled
			then "2"
			else if game:GetService("Workspace").Map.HeavenlyDimension.Torch3.ProximityPrompt.Enabled
				then "3"
				else nil
end
function DetectMobCDK()
	for g, g in pairs(game.Workspace.Enemies:GetChildren()) do
		if
			g:IsA("Model")
			and (g:FindFirstChild("Humanoid"))
			and g.Humanoid.Health > 0
			and t:DistanceFromCharacter(g.HumanoidRootPart.Position) < 300
		then
			return g
		end
	end
end
function DetectMobHell()
	local g, R, m = next, game.Workspace.Enemies:GetChildren()
	for l, l in g, R, m do
		if
			l:IsA("Model")
			and (l:FindFirstChild("Humanoid"))
			and l.Humanoid.Health > 0
			and t:DistanceFromCharacter(l.HumanoidRootPart.Position) < 300
		then
			return l
		end
	end
end
function Questgood5()
	if
		(
			game:GetService("Workspace")._WorldOrigin.Locations["Heavenly Dimension"].Position
			- t.Character.HumanoidRootPart.Position
		).Magnitude < 1000
	then
		if game:GetService("Workspace").Map.HeavenlyDimension.Exit.BrickColor == BrickColor.new("Cloudy grey") then
			game.Players.LocalPlayer.Character.HumanoidRootPart.CFrame =
				game:GetService("Workspace").Map.HeavenlyDimension.Exit.CFrame
			toTarget(game:GetService("Workspace").Map.HeavenlyDimension.Exit.CFrame)
			return
		end
		if DetectMobCDK() then
			repeat
				task.wait()
				local g = DetectMobHell()
				sizepart(g)
				equiptool(NameWeapon("Sword"))
				toTarget(g.HumanoidRootPart.CFrame * CFrame.new(7, 20, 0))
				getgenv().ClickM1(g)
			until not DetectMobCDK()
		else
			local g = TourchGood5()
			if g then
				repeat
					task.wait()
					if
						(
							t.Character.HumanoidRootPart.Position
							- game:GetService("Workspace").Map.HeavenlyDimension["Torch" .. g].Position
						).Magnitude > 5
					then
						toTarget(game:GetService("Workspace").Map.HeavenlyDimension["Torch" .. g].CFrame)
					else
						fireproximityprompt(
							game:GetService("Workspace").Map.HeavenlyDimension["Torch" .. g].ProximityPrompt,
							0
						)
						fireproximityprompt(
							game:GetService("Workspace").Map.HeavenlyDimension["Torch" .. g].ProximityPrompt,
							1
						)
					end
				until DetectMobCDK()
				t.Character.HumanoidRootPart.CFrame = t.Character.HumanoidRootPart.CFrame * CFrame.new(0, 50, 0)
			end
		end
	elseif CheckNameBoss("Cake Queen") then
		local g = CheckNameBoss("Cake Queen")
		repeat
			task.wait()
			sizepart(g)
			equiptool(NameWeapon("Sword"))
			ClickM1(g)
			if Settings["Select Weapon"] == "Blox Fruit" then
				toTarget(g.HumanoidRootPart.CFrame * CFrame.new(-7, 20, 0))
			else
				toTarget(g.HumanoidRootPart.CFrame * CFrame.new(7, 20, 0))
			end
		until not IsMobAlive(g) or not Settings["Auto CDK"]
		TweenManager.CancelCurrent()
	else
		if Settings["Select Method Hop CDK1"] and Settings["Select Method Hop CDK1"]["Find Cake Queen"] then
			A.CreateNoti({ Title = "Kitty Hub", Desc = "Hop servers to find Cake Queen", ShowTime = 5 })
			HopServer()
		else
			A.CreateNoti({ Title = "Kitty Hub", Desc = "Waiting for Cake Queen", ShowTime = 5 })
		end
		wait(5)
	end
end
function QuestEvil3()
	local g, R, m = next, game.workspace.Enemies:GetChildren()
	local l
	for S, S in g, R, m do
		l = if S:IsA("Model")
				and S.Name == "Marine Commodore"
				and (S:FindFirstChild("HumanoidRootPart"))
				and S.Humanoid.Health > 0
			then S
			else l
	end
	if not l then
		GetPart = DetectPartSpawnMob("Marine Commodore")
		toTarget(GetPart.CFrame * CFrame.new(0, 60, 0))
	else
		repeat
			task.wait()
			toTarget(l.HumanoidRootPart.CFrame * CFrame.new(0, 0, 3))
		until t.Character.Humanoid.Health <= 0
	end
end
function DetectMobPhaze()
	local g, R, m = next, game.workspace.Enemies:GetChildren()
	local l
	for S, S in g, R, m do
		l = if S:IsA("Model")
				and (S:FindFirstChild("HumanoidRootPart"))
				and (S:FindFirstChild("HazeESP"))
				and (S:FindFirstChild("Humanoid"))
				and S.Humanoid.Health > 0
			then S
			else l
	end
	return l
end
function checknearstpartmobspawn()
	local g, R, m = next, game:GetService("Players").LocalPlayer.QuestHaze:GetChildren()
	for l, l in g, R, m do
		if l.Value > 0 then
			return l.Name
		end
	end
end
function QuestEvil4()
	if DetectMob(checknearstpartmobspawn()) then
		local g = DetectMob(checknearstpartmobspawn())
		repeat
			task.wait()
			sizepart(g)
			BringMob(g)
			equiptool(NameWeapon("Sword"))
			ClickM1(g)
			if Settings["Select Weapon"] == "Blox Fruit" then
				toTarget(g.HumanoidRootPart.CFrame * CFrame.new(-7, 20, 0))
			else
				toTarget(g.HumanoidRootPart.CFrame * CFrame.new(7, 20, 0))
			end
		until not g or not g.Parent or g.Humanoid.Health == 0
	else
		GetPart = DetectPartSpawnMob(checknearstpartmobspawn())
		toTarget(GetPart.CFrame * CFrame.new(0, 15, 0))
	end
end
function TourchEvil5()
	return if game:GetService("Workspace").Map.HellDimension.Torch1.ProximityPrompt.Enabled
		then "1"
		else if game:GetService("Workspace").Map.HellDimension.Torch2.ProximityPrompt.Enabled
			then "2"
			else if game:GetService("Workspace").Map.HellDimension.Torch3.ProximityPrompt.Enabled then "3" else nil
end
function QuestEvil5()
	if
		(
			game:GetService("Workspace")._WorldOrigin.Locations["Hell Dimension"].Position
			- t.Character.HumanoidRootPart.Position
		).Magnitude > 1000
	then
		if not CheckNameBoss("Soul Reaper") then
			if not t.Character:FindFirstChild("Hallow Essence") and not t.Backpack:FindFirstChild("Hallow Essence") then
				local g = DetectMob(e)
				if g then
					repeat
						task.wait()
						sizepart(g)
						BringMob(g)
						equiptool(NameWeapon("Sword"))
						ClickM1(g)
						if Settings["Select Weapon"] == "Blox Fruit" then
							toTarget(g.HumanoidRootPart.CFrame * CFrame.new(-7, 20, 0))
						else
							toTarget(g.HumanoidRootPart.CFrame * CFrame.new(7, 20, 0))
						end
					until not IsMobAlive(g) or not Settings["Auto CDK"]
				elseif typeof(e) == "table" then
					if #N >= #e then
						N = {}
						return
					end
					local g = DetectPartSpawnMob(DetectNameTablePart(e))
					if g then
						table.insert(N, DetectNameTablePart(e))
						repeat
							wait()
							toTarget(g.CFrame * CFrame.new(0, 60, 0))
						until (g.Position - t.Character.HumanoidRootPart.Position).Magnitude <= 100
							or (DetectMob(e))
							or not Settings["Auto CDK"]
						wait(1)
					end
				else
					local g = DetectPartSpawnMob(e, true)
					if g then
						Instance.new("IntValue", g).Name = "Ignored"
						repeat
							wait()
							toTarget(g.CFrame * CFrame.new(0, 60, 0))
						until (g.Position - t.Character.HumanoidRootPart.Position).Magnitude <= 100
							or (DetectMob(e))
							or not Settings["Auto CDK"]
						wait(1)
					else
						DeleteIgnoredMobSpawn()
					end
				end
			elseif
				(
					t.Character.HumanoidRootPart.Position
					- game:GetService("Workspace").Map["Haunted Castle"].Summoner.Detection.Position
				).Magnitude > 8
			then
				toTarget(game:GetService("Workspace").Map["Haunted Castle"].Summoner.Detection.CFrame)
			else
				equiptool("Hallow Essence", true)
			end
		else
			local g = CheckNameBoss("Soul Reaper")
			repeat
				task.wait()
				toTarget(g.HumanoidRootPart.CFrame * CFrame.new(0, 0, 3))
			until t.Character.Humanoid.Health <= 0
				or (
						game:GetService("Workspace")._WorldOrigin.Locations["Hell Dimension"].Position
						- t.Character.HumanoidRootPart.Position
					).Magnitude
					< 1000
			TweenManager.CancelCurrent()
			g = tick()
			repeat
				task.wait()
			until tick() - g >= 5
				or (
						game:GetService("Workspace")._WorldOrigin.Locations["Hell Dimension"].Position
						- t.Character.HumanoidRootPart.Position
					).Magnitude
					< 1000
		end
	else
		if game:GetService("Workspace").Map.HellDimension.Exit.BrickColor == BrickColor.new("Olivine") then
			game.Players.LocalPlayer.Character.HumanoidRootPart.CFrame =
				game:GetService("Workspace").Map.HellDimension.Exit.CFrame
			toTarget(game:GetService("Workspace").Map.HellDimension.Exit.CFrame)
			return
		end
		if DetectMobCDK() then
			repeat
				task.wait()
				local g = DetectMobHell()
				sizepart(g)
				toTarget(g.HumanoidRootPart.CFrame * CFrame.new(7, 20, 0))
				equiptool(NameWeapon("Sword"))
				getgenv().ClickM1(g)
			until not DetectMobCDK()
		else
			local g = TourchEvil5()
			if g then
				repeat
					task.wait()
					if
						(
							t.Character.HumanoidRootPart.Position
							- game:GetService("Workspace").Map.HellDimension["Torch" .. g].Position
						).Magnitude > 5
					then
						toTarget(game:GetService("Workspace").Map.HellDimension["Torch" .. g].CFrame)
					else
						fireproximityprompt(
							game:GetService("Workspace").Map.HellDimension["Torch" .. g].ProximityPrompt,
							0
						)
						fireproximityprompt(
							game:GetService("Workspace").Map.HellDimension["Torch" .. g].ProximityPrompt,
							1
						)
					end
				until DetectMobCDK()
				t.Character.HumanoidRootPart.CFrame = t.Character.HumanoidRootPart.CFrame * CFrame.new(0, 50, 0)
			end
		end
	end
end
function CheckMasterSword(g, R)
	local m, l, S = next, B()
	for I, I in m, l, S do
		if I.Type == "Sword" and I.Name == g and I.Mastery >= R then
			return true
		end
	end
	return false
end
function GetCDK()
	if not CheckItemInventory("Tushita") or not CheckItemInventory("Yama") then
		A.CreateNoti({ Title = "Kitty Hub", Desc = "Obtain Tushita and Yama", ShowTime = 5 })
		wait(5)
		return
	end
	if CheckItemInventory("Tushita") and (CheckItemInventory("Yama")) then
		if not CheckMasterSword("Yama", 350) or not CheckMasterSword("Tushita", 350) then
			A.CreateNoti({ Title = "Kitty Hub", Desc = "Mastery is already above 350", ShowTime = 5 })
			wait(5)
			return
		end
		if
			not t.Character:FindFirstChild("Tushita")
			and not t.Backpack:FindFirstChild("Tushita")
			and not t.Character:FindFirstChild("Yama")
			and not t.Backpack:FindFirstChild("Yama")
		then
			game:GetService("ReplicatedStorage").Remotes.CommF_:InvokeServer("LoadItem", "Tushita")
			return
		end
		getgenv().Good = game.ReplicatedStorage.Remotes.CommF_:InvokeServer("CDKQuest", "Progress", "Good").Good
		getgenv().Evil = game.ReplicatedStorage.Remotes.CommF_:InvokeServer("CDKQuest", "Progress", "Good").Evil
		local g = if getgenv().Good == 4 and getgenv().Evil == 3
			then "Pedestal2"
			else if getgenv().Good == 3 and getgenv().Evil == 4 then "Pedestal1" else nil
		if g then
			if
				(game:GetService("Workspace").Map.Turtle.Cursed[g].Position - t.Character.HumanoidRootPart.Position).Magnitude
				< 10
			then
				fireproximityprompt(game:GetService("Workspace").Map.Turtle.Cursed[g].ProximityPrompt)
			else
				toTarget(game:GetService("Workspace").Map.Turtle.Cursed[g].CFrame)
			end
		end
		if t.PlayerGui.Main.Dialogue.Visible then
			game:GetService("VirtualUser"):Button1Down(Vector2.new(0, 0))
			game:GetService("VirtualUser"):Button1Down(Vector2.new(0, 0))
		end
		if getgenv().Good == 4 and getgenv().Evil == 4 then
			if
				(
					game:GetService("Workspace").Map.Turtle.Cursed.Pedestal3.Position
					- t.Character.HumanoidRootPart.Position
				).Magnitude > 10
			then
				toTarget(game:GetService("Workspace").Map.Turtle.Cursed.Pedestal3.CFrame)
			elseif game:GetService("Workspace").Map.Turtle.Cursed.PlacedGem.Transparency == 0 then
				if not game.Workspace.Enemies:FindFirstChild("Cursed Skeleton Boss") then
					toTarget(CFrame.new(-12341.66796875, 603.3455810546875, -6550.6064453125))
				else
					local g, R, m = next, game.Workspace.Enemies:GetChildren()
					for l, l in g, R, m do
						if l:IsA("Model") and l.Name == "Cursed Skeleton Boss" and l.Humanoid.Health > 0 then
							repeat
								task.wait()
								sizepart(l)
								equiptool(NameWeapon("Sword"))
								ClickM1(l)
								if Settings["Select Weapon"] == "Blox Fruit" then
									toTarget(l.HumanoidRootPart.CFrame * CFrame.new(-7, 20, 0))
								else
									toTarget(l.HumanoidRootPart.CFrame * CFrame.new(7, 20, 0))
								end
							until not l or not l.Parent or l.Humanoid.Health <= 0
						end
					end
				end
			else
				fireproximityprompt(game:GetService("Workspace").Map.Turtle.Cursed.Pedestal3.ProximityPrompt)
			end
		end
		if getgenv().Good ~= 4 and getgenv().Good ~= -2 then
			game:GetService("ReplicatedStorage").Remotes.CommF_:InvokeServer("CDKQuest", "StartTrial", "Good")
			if getgenv().Good == -3 then
				QuestGood3()
			elseif getgenv().Good == -4 then
				QuestGood4()
			elseif getgenv().Good == -5 then
				Questgood5()
			end
		else
			game:GetService("ReplicatedStorage").Remotes.CommF_:InvokeServer("CDKQuest", "StartTrial", "Evil")
			if getgenv().Evil == -3 then
				QuestEvil3()
			elseif getgenv().Evil == -4 then
				QuestEvil4()
			elseif getgenv().Evil == -5 then
				spawn(function()
					game:GetService("ReplicatedStorage").Remotes.CommF_:InvokeServer("Bones", "Buy", 1, 1)
				end)
				QuestEvil5()
			end
		end
	end
end
MethodHopCDk = { ["Find Cake Queen"] = false, ["Hop Raid Castle [ Delay 20s Hop Because check Raids Castle ]"] = false }
GetItemsSection.CreateDropdown(
	{
		Title = "Select Method Hop CDK1",
		List = PrepareMultiSelectList(MethodHopCDk, Settings["Select Method Hop CDK1"]),
		Search = true,
		Selected = true,
		Default = Settings["Select Method Hop CDK1"] or nil,
	},
	function(g, R)
		SaveSettings("Select Method Hop CDK1", g, R)
	end
)
GetItemsSection.CreateToggle({ Title = "Auto CDK", Desc = nil, Default = Settings["Auto CDK"] or false }, function(g)
	if g then
		spawn(function()
			while Settings["Auto CDK"] and (task.wait(0.1)) do
				local R, R = pcall(function()
					GetCDK()
				end)
			end
		end)
	end
	SaveSettings("Auto CDK", g)
end)
function GetYama()
	if game.ReplicatedStorage.Remotes.CommF_:InvokeServer("EliteHunter", "Progress") < 30 then
		local g = DetectEliteHunter()
		if
			not string.find(game.Players.LocalPlayer.PlayerGui.Main.Quest.Container.QuestTitle.Title.Text, g.Name)
			or not game:GetService("Players").LocalPlayer.PlayerGui.Main.Quest.Visible
		then
			game:GetService("ReplicatedStorage").Remotes.CommF_:InvokeServer("AbandonQuest")
			game:GetService("ReplicatedStorage").Remotes.CommF_:InvokeServer("EliteHunter")
		else
			repeat
				task.wait()
				sizepart(g)
				if Settings["Select Weapon"] == "Blox Fruit" then
					toTarget(g.HumanoidRootPart.CFrame * CFrame.new(-7, 20, 0))
				else
					toTarget(g.HumanoidRootPart.CFrame * CFrame.new(7, 20, 0))
				end
				UsedualFlock()
				ClickM1(g)
			until not IsMobAlive(g) or not Settings["Auto Yama"]
		end
	else
		if
			not game.Workspace.Map:FindFirstChild("Waterfall")
			or not game.Workspace.Map.Waterfall:FindFirstChild("SealedKatana")
		then
			toTarget((CFrame.new(5251.900390625, 17.18115234375, 453.6025390625)))
			return
		end
		if
			(game.Workspace.Map.Waterfall.SealedKatana.WorldPivot.Position - t.Character.HumanoidRootPart.Position).Magnitude
			> 50
		then
			toTarget(game.Workspace.Map.Waterfall.SealedKatana.WorldPivot)
		elseif game.Workspace.Enemies:FindFirstChild("Ghost") then
			local g = DetectMob("Ghost")
			if g then
				repeat
					task.wait()
					sizepart(g)
					BringMob(g)
					UsedualFlock()
					ClickM1(g)
					if Settings["Select Weapon"] == "Blox Fruit" then
						toTarget(g.HumanoidRootPart.CFrame * CFrame.new(-7, 20, 0))
					else
						toTarget(g.HumanoidRootPart.CFrame * CFrame.new(7, 20, 0))
					end
				until not IsMobAlive(g) or not Settings["Auto Yama"]
			end
		else
			fireclickdetector(workspace.Map.Waterfall.SealedKatana.Hitbox.ClickDetector)
		end
	end
end
GetItemsSection.CreateToggle({ Title = "Auto Yama", Desc = nil, Default = Settings["Auto Yama"] or false }, function(g)
	if g then
		spawn(function()
			while Settings["Auto Yama"] and (task.wait(0.1)) do
				local R, R = pcall(function()
					GetYama()
				end)
			end
		end)
	end
	SaveSettings("Auto Yama", g)
end)
function checkTorch()
	local g, R, m, l =
		if not game:GetService("Workspace").Map.Turtle.QuestTorches.Torch1.Particles.Main.Enabled
			then "1"
			else if not game:GetService("Workspace").Map.Turtle.QuestTorches.Torch2.Particles.Main.Enabled
				then "2"
				else if not game:GetService("Workspace").Map.Turtle.QuestTorches.Torch3.Particles.Main.Enabled
					then "3"
					else if not game:GetService("Workspace").Map.Turtle.QuestTorches.Torch4.Particles.Main.Enabled
						then "4"
						else if not game:GetService("Workspace").Map.Turtle.QuestTorches.Torch5.Particles.Main.Enabled
							then "5"
							else nil,
		next,
		game:GetService("Workspace").Map.Turtle.QuestTorches:GetChildren()
	for S, S in R, m, l do
		if S:IsA("MeshPart") and (string.find(S.Name, g)) and not S.Particles.Main.Enabled then
			return S
		end
	end
end
function GetHitBoxTouch()
	local g = workspace.Map:FindFirstChild("Waterfall")
		and (game.Workspace.Map.Waterfall:FindFirstChild("IslandModel"))
		and (workspace.Map.Waterfall.IslandModel:FindFirstChild("Hitbox", true))
	if g then
		return g
	end
	local g, R, m = next, getnilinstances()
	for l, l in g, R, m do
		if l.Name == "Hitbox" then
			if (l.Position - Vector3.new(5713.53759765625, 38.38311767578125, 255.2017059326172)).Magnitude == 0 then
				return l
			end
		end
	end
end
function GetTushita()
	local g = game.ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("CommF_")
	if g:InvokeServer("TushitaProgress").OpenedDoor then
		if CheckNameBoss("Longma") then
			local R = CheckNameBoss("Longma")
			if R then
				repeat
					task.wait()
					sizepart(R)
					if Settings["Select Weapon"] == "Blox Fruit" then
						toTarget(R.HumanoidRootPart.CFrame * CFrame.new(-7, 20, 0))
					else
						toTarget(R.HumanoidRootPart.CFrame * CFrame.new(7, 20, 0))
					end
					UsedualFlock()
					ClickM1(R)
				until not IsMobAlive(R) or not Settings["Auto Tushita"]
			end
		end
	else
		local R = GetHitBoxTouch()
		if not R then
			toTarget((CFrame.new(5677.541015625, 28.533447265625, 357.9483642578125)))
			return
		end
		if R:FindFirstChild("TouchInterest") then
			if not t.Character:FindFirstChild("Holy Torch") and not t.Backpack:FindFirstChild("Holy Torch") then
				toTarget(R.CFrame)
			else
				equiptool("Holy Torch")
				if checkTorch() then
					for R = 1, 5, 1 do
						g:InvokeServer("TushitaProgress", "Torch", R)
					end
					wait(2)
				end
			end
		else
			A.CreateNoti({ Title = "Kitty Hub", Desc = "Rip Indra has not spawned", ShowTime = 5 })
			wait(5)
		end
	end
end
GetItemsSection.CreateToggle(
	{ Title = "Auto Tushita", Desc = nil, Default = Settings["Auto Tushita"] or false },
	function(g)
		if g then
			spawn(function()
				while Settings["Auto Tushita"] and (task.wait()) do
					local R, R = pcall(function()
						GetTushita()
					end)
				end
			end)
		end
		SaveSettings("Auto Tushita", g)
	end
)
GetItemsSection.CreateToggle({ Title = "Auto TTK", Desc = nil, Default = Settings["Auto TTK"] or false }, function(g)
	if g then
		spawn(function()
			while Settings["Auto TTK"] and (task.wait(0.1)) do
				pcall(function()
					if not CheckMasterSword("Oroshi", 300) then
						if not DetectItemPlr("Oroshi") then
							game:GetService("ReplicatedStorage").Remotes.CommF_:InvokeServer("LoadItem", "Oroshi")
						end
					elseif not CheckMasterSword("Saishi", 300) then
						if not DetectItemPlr("Saishi") then
							game:GetService("ReplicatedStorage").Remotes.CommF_:InvokeServer("LoadItem", "Saishi")
						end
					elseif not CheckMasterSword("Shizu", 300) then
						if not DetectItemPlr("Shizu") then
							game:GetService("ReplicatedStorage").Remotes.CommF_:InvokeServer("LoadItem", "Shizu")
						end
					elseif not DetectItemPlr("True Triple Katana") then
						game:GetService("ReplicatedStorage").Remotes.CommF_:InvokeServer("MysteriousMan", "2")
						game:GetService("ReplicatedStorage").Remotes.CommF_
							:InvokeServer("LoadItem", "True Triple Katana")
					end
					local R = DetectMob(e)
					if R then
						repeat
							task.wait()
							sizepart(R)
							BringMob(R)
							equiptool(NameWeapon("Sword"))
							ClickM1(R)
							if Settings["Select Weapon"] == "Blox Fruit" then
								toTarget(R.HumanoidRootPart.CFrame * CFrame.new(-7, 20, 0))
							else
								toTarget(R.HumanoidRootPart.CFrame * CFrame.new(7, 20, 0))
							end
						until not IsMobAlive(R) or not Settings["Auto TTK"]
					elseif typeof(e) == "table" then
						if #N >= #e then
							N = {}
							return
						end
						local R = DetectPartSpawnMob(DetectNameTablePart(e))
						if R then
							table.insert(N, DetectNameTablePart(e))
							repeat
								wait()
								toTarget(R.CFrame * CFrame.new(0, 60, 0))
							until (R.Position - t.Character.HumanoidRootPart.Position).Magnitude <= 100
								or (DetectMob(e))
								or not Settings["Auto TTK"]
							wait(1)
						end
					else
						local R = DetectPartSpawnMob(e, true)
						if R then
							Instance.new("IntValue", R).Name = "Ignored"
							repeat
								wait()
								toTarget(R.CFrame * CFrame.new(0, 60, 0))
							until (R.Position - t.Character.HumanoidRootPart.Position).Magnitude <= 100
								or (DetectMob(e))
								or not Settings["Auto TTK"]
							wait(1)
						else
							DeleteIgnoredMobSpawn()
						end
					end
				end)
			end
		end)
	end
	SaveSettings("Auto TTK", g)
end)
function doorcup()
	local g, R, m = next, game:GetService("Workspace").Map.Desert.Burn:GetChildren()
	for l, l in g, R, m do
		if l:IsA("Part") and not l.CanCollide then
			return true
		end
	end
	return false
end
function doorsaber()
	local g, R, m = next, game:GetService("Workspace").Map.Jungle.Final:GetChildren()
	for l, l in g, R, m do
		if l:IsA("Part") and not l.CanCollide then
			return true
		end
	end
	return false
end
function doortourch()
	local g, R, m = next, game:GetService("Workspace").Map.Jungle.QuestPlates:GetChildren()
	for l, l in g, R, m do
		if l:IsA("Model") then
			if l.Button:FindFirstChild("TouchInterest") then
				return l
			end
		end
	end
end
function SaberSword()
	if t.Data.Level.Value >= 200 then
		if not doorsaber() then
			if game:GetService("Workspace").Map.Jungle.QuestPlates.Door.CanCollide then
				toTarget(doortourch().Button.CFrame)
			elseif doorcup() then
				if
					game.ReplicatedStorage.Remotes.CommF_:InvokeServer("ProQuestProgress", "RichSon") ~= 0
					and game.ReplicatedStorage.Remotes.CommF_:InvokeServer("ProQuestProgress", "RichSon") ~= 1
				then
					if not t.Character:FindFirstChild("Cup") and not t.Backpack:FindFirstChild("Cup") then
						if
							(t.Character.HumanoidRootPart.Position - CFrame.new(
								1112.46521,
								4.92147732,
								4364.55469,
								-0.743286014,
								-4.82822775E-11,
								-0.668973804,
								4.62103383E-10,
								1,
								-5.85609283E-10,
								0.668973804,
								-7.444102E-10,
								-0.743286014
							).Position).Magnitude < 5
						then
							toTarget(
								CFrame.new(
									1113.66992,
									7.5484705,
									4365.27832,
									-0.78613919,
									-2.19578524E-8,
									-0.618049502,
									1.02977182E-9,
									1,
									-3.68374984E-8,
									0.618049502,
									-2.95958493E-8,
									-0.78613919
								)
							)
							firetouchinterest(
								game:GetService("Workspace").Map.Desert.Cup,
								game.Players.LocalPlayer.Character.HumanoidRootPart,
								0
							)
							firetouchinterest(
								game:GetService("Workspace").Map.Desert.Cup,
								game.Players.LocalPlayer.Character.HumanoidRootPart,
								1
							)
							return
						end
						toTarget(
							CFrame.new(
								1112.46521,
								4.92147732,
								4364.55469,
								-0.743286014,
								-4.82822775E-11,
								-0.668973804,
								4.62103383E-10,
								1,
								-5.85609283E-10,
								0.668973804,
								-7.444102E-10,
								-0.743286014
							)
						)
					else
						equiptool("Cup")
						if
							t.Backpack:FindFirstChild("Cup")
								and (t.Backpack.Cup.Handle:FindFirstChild("TouchInterest"))
							or t.Character:FindFirstChild("Cup")
								and (t.Character.Cup.Handle:FindFirstChild("TouchInterest"))
						then
							toTarget(
								CFrame.new(
									1395.77307,
									37.4733238,
									-1324.34631,
									-0.999978602,
									-6.53588605E-9,
									0.00654155109,
									-6.57083277E-9,
									1,
									-5.32077493E-9,
									-0.00654155109,
									-5.3636442E-9,
									-0.999978602
								)
							)
						elseif
							t.Backpack:FindFirstChild("Cup")
								and not t.Backpack.Cup.Handle:FindFirstChild("TouchInterest")
							or t.Character:FindFirstChild("Cup")
								and not t.Character.Cup.Handle:FindFirstChild("TouchInterest")
						then
							if
								(t.Character.HumanoidRootPart.Position - Vector3.new(
									1457.8768310547,
									88.377502441406,
									-1390.6892089844
								)).Magnitude > 8
							then
								toTarget(CFrame.new(1457.8768310547, 88.377502441406, -1390.6892089844))
							else
								game:GetService("ReplicatedStorage").Remotes.CommF_
									:InvokeServer("ProQuestProgress", "SickMan")
							end
						end
					end
				elseif game.ReplicatedStorage.Remotes.CommF_:InvokeServer("ProQuestProgress", "RichSon") == 0 then
					local g = CheckNameBoss("Mob Leader")
					if g then
						repeat
							task.wait()
							sizepart(g)
							if Settings["Select Weapon"] == "Blox Fruit" then
								toTarget(g.HumanoidRootPart.CFrame * CFrame.new(-7, 20, 0))
							else
								toTarget(g.HumanoidRootPart.CFrame * CFrame.new(7, 20, 0))
							end
							UsedualFlock()
							ClickM1(g)
						until not IsMobAlive(g) or not Settings["Auto Saber"]
					end
				elseif game.ReplicatedStorage.Remotes.CommF_:InvokeServer("ProQuestProgress", "RichSon") == 1 then
					if not t.Character:FindFirstChild("Relic") and not t.Backpack:FindFirstChild("Relic") then
						if
							(t.Character.HumanoidRootPart.Position - CFrame.new(
								-1404.07996,
								29.8520069,
								5.26677656,
								0.888123989,
								-4.0340602E-9,
								0.459603906,
								7.5884703E-9,
								1,
								-5.8864642E-9,
								-0.459603906,
								8.71560069E-9,
								0.888123989
							)).Magnitude > 8
						then
							toTarget(
								CFrame.new(
									-1404.07996,
									29.8520069,
									5.26677656,
									0.888123989,
									-4.0340602E-9,
									0.459603906,
									7.5884703E-9,
									1,
									-5.8864642E-9,
									-0.459603906,
									8.71560069E-9,
									0.888123989
								)
							)
						else
							game.ReplicatedStorage.Remotes.CommF_:InvokeServer("ProQuestProgress", "RichSon")
						end
					else
						equiptool("Relic")
						toTarget(CFrame.new(-1405.3677978516, 29.977333068848, 4.5685839653015))
					end
				end
			elseif not t.Character:FindFirstChild("Torch") and not t.Backpack:FindFirstChild("Torch") then
				toTarget(game:GetService("Workspace").Map.Jungle.Torch.CFrame)
			else
				equiptool("Torch")
				if
					(t.Character.HumanoidRootPart.Position - CFrame.new(
						1115.23499,
						4.92147732,
						4349.36963,
						-0.670654476,
						-2.18307523E-8,
						0.74176991,
						-9.06980624E-9,
						1,
						2.1230365E-8,
						-0.74176991,
						7.51052998E-9,
						-0.670654476
					).Position).Magnitude < 5
				then
					toTarget(
						CFrame.new(
							1114.59863,
							4.92147732,
							4350.64258,
							-0.508235395,
							1.00975717E-9,
							0.861218214,
							7.77848985E-9,
							1,
							3.41788708E-9,
							-0.861218214,
							8.43606784E-9,
							-0.508235395
						)
					)
					firetouchinterest(
						game.Players.LocalPlayer.Character.Torch.Handle,
						game:GetService("Workspace").Map.Desert.Burn.Fire,
						0
					)
					firetouchinterest(
						game.Players.LocalPlayer.Character.Torch.Handle,
						game:GetService("Workspace").Map.Desert.Burn.Fire,
						1
					)
					return
				end
				toTarget(
					CFrame.new(
						1115.23499,
						4.92147732,
						4349.36963,
						-0.670654476,
						-2.18307523E-8,
						0.74176991,
						-9.06980624E-9,
						1,
						2.1230365E-8,
						-0.74176991,
						7.51052998E-9,
						-0.670654476
					)
				)
			end
		else
			local g = CheckNameBoss("Saber Expert")
			if g then
				repeat
					task.wait()
					sizepart(g)
					if Settings["Select Weapon"] == "Blox Fruit" then
						toTarget(g.HumanoidRootPart.CFrame * CFrame.new(-7, 20, 0))
					else
						toTarget(g.HumanoidRootPart.CFrame * CFrame.new(7, 20, 0))
					end
					UsedualFlock()
					ClickM1(g)
				until not IsMobAlive(g) or not Settings["Auto Saber"]
			end
		end
	end
end
function autoCraftSharkAnchor()
	if CheckItemInventory("Shark Anchor") then
		A.CreateNoti({ Title = "Kitty Hub", Desc = "Shark Anchor completed", ShowTime = 5 })
		wait(5)
		return
	end
	if not CheckItemInventory("Monster Magnet") then
		if
			not CheckItemInventory("Shark Tooth Necklace")
			and (CheckCountItem("Mutant Tooth", 1))
			and (CheckCountItem("Shark Tooth", 5))
		then
			game:GetService("ReplicatedStorage").Modules.Net
				:FindFirstChild("RF/Craft")
				:InvokeServer(unpack({ [1] = "Craft", [2] = "ToothNecklace", [3] = 1, [4] = {} }))
		elseif
			not CheckItemInventory("Terror Jaw")
			and (CheckCountItem("Mutant Tooth", 2))
			and (CheckCountItem("Shark Tooth", 5))
			and (CheckCountItem("Terror Eyes", 1))
			and (CheckCountItem("Fool's Gold", 10))
		then
			game:GetService("ReplicatedStorage").Modules.Net
				:FindFirstChild("RF/Craft")
				:InvokeServer(unpack({ [1] = "Craft", [2] = "TerrorJaw", [3] = 1, [4] = {} }))
		elseif
			CheckItemInventory("Shark Tooth Necklace")
			and (CheckItemInventory("Terror Jaw"))
			and (CheckCountItem("Terror Eyes", 2))
			and (CheckCountItem("Shark Tooth", 10))
			and (CheckCountItem("Electric Wing", 10))
			and (CheckCountItem("Fool's Gold", 20))
		then
			game:GetService("ReplicatedStorage").Modules.Net
				:FindFirstChild("RF/Craft")
				:InvokeServer(unpack({ [1] = "Craft", [2] = "SharkAnchor", [3] = 1, [4] = {} }))
		end
	end
end
GetItemsSection.CreateToggle(
	{ Title = "Auto Craft Item Shark Anchor", Desc = nil, Default = Settings["Auto Craft Item Shark Anchor"] or false },
	function(g)
		if g then
			spawn(function()
				while Settings["Auto Craft Item Shark Anchor"] and (wait(0.1)) do
					pcall(function()
						autoCraftSharkAnchor()
					end)
				end
			end)
		end
		SaveSettings("Auto Craft Item Shark Anchor", g)
	end
)
function AutoYorumini()
	if CheckItemInventory("Dark Dagger") then
		A.CreateNoti({ Title = "Kitty Hub", Desc = "You already have the Dark Dagger", ShowTime = 5 })
		return
	end
	local g = CheckNameBoss("rip_indra True Form")
	if g then
		repeat
			task.wait()
			sizepart(g)
			if Settings["Select Weapon"] == "Blox Fruit" then
				toTarget(g.HumanoidRootPart.CFrame * CFrame.new(-7, 20, 0))
			else
				toTarget(g.HumanoidRootPart.CFrame * CFrame.new(7, 20, 0))
			end
			UsedualFlock()
			ClickM1(g)
		until not IsMobAlive(g) or not Settings["Auto Yoru Mini"]
	elseif not DetectItemPlr("God's Chalice") then
		elitehunter = DetectEliteHunter()
		if elitehunter then
			local g = elitehunter
			if g then
				if
					not string.find(
						game.Players.LocalPlayer.PlayerGui.Main.Quest.Container.QuestTitle.Title.Text,
						g.Name
					) or not game:GetService("Players").LocalPlayer.PlayerGui.Main.Quest.Visible
				then
					game:GetService("ReplicatedStorage").Remotes.CommF_:InvokeServer("AbandonQuest")
					game:GetService("ReplicatedStorage").Remotes.CommF_:InvokeServer("EliteHunter")
				else
					repeat
						task.wait()
						sizepart(g)
						if Settings["Select Weapon"] == "Blox Fruit" then
							toTarget(g.HumanoidRootPart.CFrame * CFrame.new(-7, 20, 0))
						else
							toTarget(g.HumanoidRootPart.CFrame * CFrame.new(7, 20, 0))
						end
						UsedualFlock()
						ClickM1(g)
					until not IsMobAlive(g) or not Settings["Auto Yoru Mini"]
				end
			end
		else
			local g = Settings["Value Collect Chest to Hop"] or 20
			if f and f >= g and Settings["Auto Yoru Mini (Hop Server)"] then
				HopServer()
				return
			end
			g = GetNearestChest()
			if g then
				f += 1
				local R
				repeat
					task.wait()
					if (game.Players.LocalPlayer.Character.HumanoidRootPart.Position - g.Position).Magnitude <= 5 then
						if not R then
							R = (tick())
						elseif tick() - R >= 5 then
							Instance.new("IntValue", g).Name = "Ignored"
							wait(0.5)
						end
						game:GetService("VirtualInputManager"):SendKeyEvent(true, "Space", false, game)
						wait()
						game:GetService("VirtualInputManager"):SendKeyEvent(false, "Space", false, game)
						TweenManager.CancelCurrent()
					end
					toTarget(g.CFrame, true)
				until not g
					or not g.Parent
					or not Settings["Auto Yoru Mini"]
					or (g:GetAttribute("IsDisabled"))
					or (g:FindFirstChild("Ignored"))
					or not g:FindFirstChild("TouchInterest")
			else
				local g = PathFindChest()
				if g then
					toTarget(g.Part.CFrame)
					if
						(g.Part.Position - t.Character.HumanoidRootPart.Position).Magnitude <= 100
						or (GetNearestChest())
					then
						Instance.new("IntValue", g).Name = "Ignored"
					end
				else
					for g, g in pairs(game:GetService("Workspace")._WorldOrigin.PlayerSpawns.Pirates:GetChildren()) do
						if g:FindFirstChild("Ignored") then
							g:FindFirstChild("Ignored"):Destroy()
						end
					end
				end
			end
		end
	else
		f = Settings["Value Collect Chest to Hop"] or 20
		if not IsMisisngLegHaki() and (DetectButtons()) then
			TouchPadHaki()
		elseif not DetectButtons() then
			equiptool("God's Chalice")
			toTarget(game:GetService("Workspace").Map["Boat Castle"].Summoner.Detection.CFrame)
		end
	end
end
GetItemsSection.CreateToggle(
	{
		Title = "Auto Yoru Mini",
		Desc = "u need have 3 haki legendary,\10it will auto chest, kill Elite Hunter Find Chalice,\10Summon And Kill Rip Indra",
		Default = Settings["Auto Yoru Mini"] or false,
	},
	function(g)
		if g then
			spawn(function()
				while Settings["Auto Yoru Mini"] and (wait(0.1)) do
					pcall(function()
						AutoYorumini()
					end)
				end
			end)
		end
		SaveSettings("Auto Yoru Mini", g)
	end
)
GetItemsSection.CreateToggle(
	{
		Title = "Auto Yoru Mini (Hop Server)",
		Desc = "u can change value hop chest in Tab Farming Other",
		Default = Settings["Auto Yoru Mini"] or false,
	},
	function(g)
		SaveSettings("Auto Yoru Mini (Hop Server)", g)
	end
)
]=====]
		local fn, compileErr = loadFn(DEV_SRC, "=Items")
		if not fn then
			warn("[WindowUI] Items: compile error: " .. tostring(compileErr))
			showToast("Items: Code failed to load")
			return
		end
		local base = getfenv(fn)
		local env = setmetatable({}, {
			__index = function(_, k)
				local v = env_values[k]
				if v ~= nil then return v end
				return base[k]
			end,
		})
		envTable = env
		setfenv(fn, env)
		local ok, err = pcall(fn)
		if not ok then
			warn("[WindowUI] Items: " .. tostring(err))
			showToast("Items: Loading error")
		end
	end)()

end)()
end

local VirtualUser = game:GetService("VirtualUser")
local antiAfkToken = 0
local ANTI_AFK_INTERVAL = 600

local function antiAfkClick()
	pcall(function()
		VirtualUser:CaptureController()
		VirtualUser:ClickButton2(Vector2.new(0, 0))
	end)
end

addToggle(settingsPage, "Anti-AFK (click once every 10 minutes)", false, function(state)
	antiAfkToken += 1
	if not state then return end
	local myToken = antiAfkToken
	showToast("Anti-AFK enabled")
	task.spawn(function()
		while true do
			task.wait(ANTI_AFK_INTERVAL)
			if myToken ~= antiAfkToken then return end
			antiAfkClick()
		end
	end)
end)

local function newEspGroup(filter, color)
	local g = { data = {}, conns = {} }

	local function clearPlayer(plr)
		local o = g.data[plr]
		if not o then return end
		if o.conn then o.conn:Disconnect() end
		if o.hl then o.hl:Destroy() end
		if o.bb then o.bb:Destroy() end
		g.data[plr] = nil
	end

	local function build(plr, char)
		local o = g.data[plr]
		if not o then return end
		if o.hl then o.hl:Destroy() o.hl = nil end
		if o.bb then o.bb:Destroy() o.bb = nil end

		local root = char:WaitForChild("HumanoidRootPart", 10)
		if not root or g.data[plr] ~= o then return end

		local hl = Instance.new("Highlight")
		hl.Name = "EspHighlight"
		hl.FillColor = color
		hl.FillTransparency = 0.55
		hl.OutlineColor = Color3.fromRGB(255, 255, 255)
		hl.OutlineTransparency = 0
		hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
		hl.Adornee = char
		hl.Parent = char

		local bb = Instance.new("BillboardGui")
		bb.Name = "EspTag"
		bb.Adornee = root
		bb.AlwaysOnTop = true
		bb.Size = UDim2.new(0, 140, 0, 30)
		bb.StudsOffset = Vector3.new(0, 3.5, 0)
		bb.Parent = root

		local label = Instance.new("TextLabel")
		label.Size = UDim2.new(1, 0, 1, 0)
		label.BackgroundTransparency = 1
		label.Font = Enum.Font.GothamBold
		label.TextSize = 14
		label.TextColor3 = Color3.fromRGB(255, 255, 255)
		label.TextStrokeTransparency = 0.3
		label.Text = plr.DisplayName
		label.Parent = bb

		o.hl, o.bb, o.label, o.root = hl, bb, label, root
	end

	local function setup(plr)
		if g.data[plr] or not filter(plr) then return end
		local o = {}
		g.data[plr] = o
		o.conn = plr.CharacterAdded:Connect(function(char)
			task.spawn(build, plr, char)
		end)
		if plr.Character then
			task.spawn(build, plr, plr.Character)
		end
	end

	function g.refresh()
		if not g.enabled then return end
		for _, plr in ipairs(Players:GetPlayers()) do
			if filter(plr) then
				setup(plr)
			else
				clearPlayer(plr)
			end
		end
		for plr in pairs(g.data) do
			if not plr.Parent or not filter(plr) then
				clearPlayer(plr)
			end
		end
	end

	function g.set(state)
		g.enabled = state
		for _, c in ipairs(g.conns) do c:Disconnect() end
		g.conns = {}
		for plr in pairs(g.data) do clearPlayer(plr) end
		if not state then return end

		g.refresh()
		g.conns[#g.conns + 1] = Players.PlayerAdded:Connect(setup)
		g.conns[#g.conns + 1] = Players.PlayerRemoving:Connect(clearPlayer)

		local acc = 0
		g.conns[#g.conns + 1] = RunService.Heartbeat:Connect(function(dt)
			acc += dt
			if acc < 0.25 then return end
			acc = 0
			local myChar = player.Character
			local myRoot = myChar and myChar:FindFirstChild("HumanoidRootPart")
			for plr, o in pairs(g.data) do
				if o.label and o.root and o.root.Parent then
					if myRoot then
						local d = (o.root.Position - myRoot.Position).Magnitude
						o.label.Text = plr.DisplayName .. "  [" .. math.floor(d) .. "m]"
					else
						o.label.Text = plr.DisplayName
					end
				end
			end
		end)
	end

	return g
end

local selectedPlayer = nil
shared.WindowUI_selListeners = {}
shared.WindowUI_fireSel = function()
	for _, f in ipairs(shared.WindowUI_selListeners) do pcall(f) end
end
local espAll = newEspGroup(function(plr) return plr ~= player end, Color3.fromRGB(255, 60, 60))
local espSel = newEspGroup(function(plr) return plr == selectedPlayer end, Color3.fromRGB(255, 210, 60))

local selectBtn
local playerList = Instance.new("Frame")
playerList.Name = "ServerPlayerList"
playerList.Size = UDim2.new(1, 0, 0, 0)
playerList.AutomaticSize = Enum.AutomaticSize.Y
playerList.BackgroundTransparency = 1
playerList.Visible = false

local playerListLayout = Instance.new("UIListLayout")
playerListLayout.Padding = UDim.new(0, 6)
playerListLayout.SortOrder = Enum.SortOrder.Name
playerListLayout.Parent = playerList

local function updateSelectText()
	selectBtn.Text = "Select Player: " .. (selectedPlayer and selectedPlayer.DisplayName or "Not Selected")
end

local function rebuildPlayerList()
	for _, c in ipairs(playerList:GetChildren()) do
		if c:IsA("TextButton") or c:IsA("TextLabel") then c:Destroy() end
	end
	local count = 0
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= player then
			count += 1
			local item = Instance.new("TextButton")
			item.Name = string.lower(plr.DisplayName) .. "_" .. plr.UserId
			item.Size = UDim2.new(1, 0, 0, 32)
			item.BackgroundColor3 = (plr == selectedPlayer) and Color3.fromRGB(50, 160, 90) or Color3.fromRGB(70, 70, 86)
			item.Text = plr.DisplayName .. "  (@" .. plr.Name .. ")"
			item.Font = Enum.Font.GothamMedium
			item.TextSize = 14
			item.TextColor3 = Color3.fromRGB(255, 255, 255)
			item.TextTruncate = Enum.TextTruncate.AtEnd
			item.Parent = playerList
			round(item, 16)
			glass(item, 0.45, 0.45, 0.78)
			liquidClick(item, 16)
			onClick(item, function()
				if selectedPlayer == plr then
					selectedPlayer = nil
				else
					selectedPlayer = plr
				end
				updateSelectText()
				espSel.refresh()
				rebuildPlayerList()
				playerList.Visible = false
				shared.WindowUI_fireSel()
			end)
		end
	end
	if count == 0 then
		local empty = Instance.new("TextLabel")
		empty.Name = "~empty"
		empty.Size = UDim2.new(1, 0, 0, 28)
		empty.BackgroundTransparency = 1
		empty.Text = "No other players in this server"
		empty.Font = Enum.Font.GothamMedium
		empty.TextSize = 14
		empty.TextColor3 = Color3.fromRGB(215, 215, 225)
		empty.Parent = playerList
	end
end

selectBtn = addButton(espPage, "Select Player: Not Selected", function()
	if not playerList.Visible then
		rebuildPlayerList()
	end
	playerList.Visible = not playerList.Visible
end)
playerList.Parent = espPage
playerList.LayoutOrder = #espPage:GetChildren()

Players.PlayerAdded:Connect(function()
	task.defer(rebuildPlayerList)
end)
Players.PlayerRemoving:Connect(function(plr)
	if selectedPlayer == plr then
		selectedPlayer = nil
		updateSelectText()
		espSel.refresh()
		shared.WindowUI_fireSel()
	end
	task.delay(0.2, rebuildPlayerList)
end)
rebuildPlayerList()

addToggle(espPage, "ESP Selected Player", false, function(state)
	if state and not selectedPlayer then
		showToast("Select a player above first")
	end
	espSel.set(state)
end)

addToggle(espPage, "ESP All Players", false, espAll.set)

shared.WindowUI_getSelected = function() return selectedPlayer end
shared.WindowUI_selectPlayer = function(plr)
	selectedPlayer = plr
	updateSelectText()
	espSel.refresh()
	rebuildPlayerList()
	shared.WindowUI_fireSel()
end

;(function()
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local page = makePage("Teleport")
	shared.WindowUI_nav.add("Player", page, "Teleport")

	if isFarmGame then
		local function travel(arg)
			local remotes = ReplicatedStorage:FindFirstChild("Remotes")
			local cf = remotes and remotes:FindFirstChild("CommF_")
			if not cf then return end
			local ok, err = pcall(function() return cf:InvokeServer(arg) end)
			if not ok then warn("[WindowUI] Teleport remote failed: " .. tostring(err)) end
		end
		addButton(page, "Teleport to First Sea", function() travel("TravelMain") end)
		addButton(page, "Teleport to Second Sea", function() travel("TravelDressrosa") end)
		addButton(page, "Teleport to Third Sea", function() travel("TravelZou") end)
	end

	local FLY_SPEED = 190
	local ORBIT_RADIUS = 12
	local ORBIT_TURN = 2.5
	local ORBIT_HEIGHT = 3
	local flyConn, flySet = nil, nil

	local function stopFlight()
		if flyConn then flyConn:Disconnect() flyConn = nil end
		if setNoclipSwitch then setNoclipSwitch(false) end
		local fw = shared.WindowUI_flyWater
		if fw then fw.release("tp") end
	end

	local function startFlight()
		stopFlight()
		local sel = shared.WindowUI_getSelected()
		if not sel or not sel.Parent then
			showToast("Select a player first")
			if flySet then flySet(false) end
			return
		end
		if shared.WindowUI_stopAllJobs then pcall(shared.WindowUI_stopAllJobs) end
		local mover = shared.WindowUI_mover
		if mover then mover.target = nil mover.arrived = false end
		if setNoclipSwitch then setNoclipSwitch(true) end
		local fw = shared.WindowUI_flyWater
		if fw then fw.acquire("tp") end
		showToast("Teleport: moving toward " .. sel.DisplayName)

		local angle, startedAround = nil, nil
		local circling = false
		flyConn = RunService.Heartbeat:Connect(function(dt)
			local target = shared.WindowUI_getSelected()
			if not target or not target.Parent then
				showToast("Teleport: selected player is no longer here; stopped")
				if flySet then flySet(false) end
				return
			end
			local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
			local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
			local hrp = target.Character and target.Character:FindFirstChild("HumanoidRootPart")
			if not root or not hrp or not hum or hum.Health <= 0 then return end
			if startedAround ~= target then
				startedAround = target
				circling = false
				local off = root.Position - hrp.Position
				angle = math.atan2(off.Z, off.X)
			end
			if circling then angle += ORBIT_TURN * dt end
			local goal = hrp.Position + Vector3.new(math.cos(angle) * ORBIT_RADIUS, ORBIT_HEIGHT, math.sin(angle) * ORBIT_RADIUS)
			local delta = goal - root.Position
			local step = FLY_SPEED * dt
			local pos
			if delta.Magnitude <= step then
				pos = goal
				circling = true
			else
				pos = root.Position + delta.Unit * step
			end
			root.CFrame = CFrame.lookAt(pos, Vector3.new(hrp.Position.X, pos.Y, hrp.Position.Z))
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
		end)
	end

	local selBtn
	local list = Instance.new("Frame")
	list.Name = "TeleportPlayerList"
	list.Size = UDim2.new(1, 0, 0, 0)
	list.AutomaticSize = Enum.AutomaticSize.Y
	list.BackgroundTransparency = 1
	list.Visible = false
	local listLayout = Instance.new("UIListLayout")
	listLayout.Padding = UDim.new(0, 6)
	listLayout.SortOrder = Enum.SortOrder.Name
	listLayout.Parent = list

	local function updateText()
		local sel = shared.WindowUI_getSelected()
		selBtn.Text = "Select Player: " .. (sel and sel.DisplayName or "Not Selected")
	end

	local function rebuild()
		for _, c in ipairs(list:GetChildren()) do
			if c:IsA("TextButton") or c:IsA("TextLabel") then c:Destroy() end
		end
		local sel = shared.WindowUI_getSelected()
		local count = 0
		for _, plr in ipairs(Players:GetPlayers()) do
			if plr ~= player then
				count += 1
				local item = Instance.new("TextButton")
				item.Name = string.lower(plr.DisplayName) .. "_" .. plr.UserId
				item.Size = UDim2.new(1, 0, 0, 32)
				item.BackgroundColor3 = (plr == sel) and Color3.fromRGB(50, 160, 90) or Color3.fromRGB(70, 70, 86)
				item.Text = plr.DisplayName .. "  (@" .. plr.Name .. ")"
				item.Font = Enum.Font.GothamMedium
				item.TextSize = 14
				item.TextColor3 = Color3.fromRGB(255, 255, 255)
				item.TextTruncate = Enum.TextTruncate.AtEnd
				item.Parent = list
				round(item, 16)
				glass(item, 0.45, 0.45, 0.78)
				liquidClick(item, 16)
				onClick(item, function()
					if shared.WindowUI_getSelected() == plr then
						shared.WindowUI_selectPlayer(nil)
					else
						shared.WindowUI_selectPlayer(plr)
					end
					list.Visible = false
				end)
			end
		end
		if count == 0 then
			local empty = Instance.new("TextLabel")
			empty.Name = "~empty"
			empty.Size = UDim2.new(1, 0, 0, 28)
			empty.BackgroundTransparency = 1
			empty.Text = "No other players in this server"
			empty.Font = Enum.Font.GothamMedium
			empty.TextSize = 14
			empty.TextColor3 = Color3.fromRGB(215, 215, 225)
			empty.Parent = list
		end
	end

	selBtn = addButton(page, "Select Player: Not Selected", function()
		if not list.Visible then rebuild() end
		list.Visible = not list.Visible
	end)
	list.Parent = page
	list.LayoutOrder = #page:GetChildren()
	local _, setFly = addToggle(page, "Teleport to Selected Player", false, function(state)
		if state then startFlight() else stopFlight() end
	end)
	flySet = setFly

	local sl = shared.WindowUI_selListeners
	sl[#sl + 1] = function() updateText() rebuild() end
	Players.PlayerAdded:Connect(function() task.defer(rebuild) end)
	Players.PlayerRemoving:Connect(function() task.delay(0.2, rebuild) end)
	updateText()
	rebuild()
end)()

if isFarmGame then
	(function()
		local ReplicatedStorage = game:GetService("ReplicatedStorage")
		local page = shared.WindowUI_shopPage
		local mover = shared.WindowUI_mover

		local function commF()
			local remotes = ReplicatedStorage:FindFirstChild("Remotes")
			return remotes and remotes:FindFirstChild("CommF_")
		end
		local function invoke(...)
			local args = table.pack(...)
			local cf = commF()
			if not cf then
				return false
			end
			local ok, res = pcall(function() return cf:InvokeServer(table.unpack(args, 1, args.n)) end)
			if not ok then warn("[WindowUI] Shop remote failed: " .. tostring(res)) end
			return ok, res
		end

		local function addLabel(text)
			local l = Instance.new("TextLabel")
			l.Size = UDim2.new(1, 0, 0, 24)
			l.BackgroundTransparency = 1
			l.Font = Enum.Font.GothamBold
			l.TextSize = 15
			l.TextColor3 = Color3.fromRGB(168, 216, 255)
			l.TextXAlignment = Enum.TextXAlignment.Left
			l.Text = text
			l.LayoutOrder = #page:GetChildren()
			l.Parent = page
		end

		local REDEEM_CODES = {
			"EASTEREXP",
			"BANEXPLOIT",
			"NOMOREHACKS",
			"WildDares",
			"BossBuild",
			"GetPranked",
			"EARN_FRUITS",
			"Sub2UncleKizaru",
			"FIGHT4FRUIT",
			"kittgaming",
			"TRIPLEABUSE",
			"Sub2CaptainMaui",
			"Sub2Fer999",
			"Enyu_is_Pro",
			"Magicbus",
			"JCWK",
			"Starcodeheo",
			"Bluxxy",
			"SUB2GAMERROBOT_EXP1",
			"Sub2NoobMaster123",
			"Sub2Daigrock",
			"Axiore",
			"TantaiGaming",
			"StrawHatMaine",
			"Sub2OfficialNoobie",
			"TheGreatAce",
			"SEATROLLIN",
			"24NOADMIN",
			"ADMIN_TROLL",
			"NEWTROLL",
			"SECRET_ADMIN",
			"staffbattle",
			"NOEXPLOIT",
			"NOOB2ADMIN",
			"CODESLIDE",
			"fruitconcepts",
		}
		addButton(page, "Redeem Codes", function()
			task.spawn(function()
				local remotes = ReplicatedStorage:FindFirstChild("Remotes")
				local redeem = remotes and remotes:FindFirstChild("Redeem")
				if not redeem then return end
				for _, code in ipairs(REDEEM_CODES) do
					pcall(function() redeem:InvokeServer(code) end)
					task.wait(0.1)
				end
				showToast("Attempted to redeem all codes")
			end)
		end)
		addButton(page, "Buy Dual Flintlock", function() invoke("BuyItem", "Dual Flintlock") end)
		addButton(page, "Reroll Race", function() invoke("BlackbeardReward", "Reroll", "2") end)
		addButton(page, "Reset Stats", function()
			invoke("BlackbeardReward", "Refund", "1")
			invoke("BlackbeardReward", "Refund", "2")
		end)
		addButton(page, "Change Race to Cyborg", function() invoke("CyborgTrainer", "Buy") end)
		addButton(page, "Change Race to Ghoul", function()
			invoke("Ectoplasm", "BuyCheck", 4)
			invoke("Ectoplasm", "Change", 4)
		end)

		addLabel("Fighting Style Shop")

		local function findNpc(name)
			local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
			if not root then return nil end
			local best, bestDist
			for _, folder in ipairs({ workspace:FindFirstChild("NPCs"), ReplicatedStorage:FindFirstChild("NPCs") }) do
				if folder then
					for _, npc in ipairs(folder:GetChildren()) do
						local hrp = npc.Name == name and npc:FindFirstChild("HumanoidRootPart")
						if hrp and npc:GetAttribute("NPCLoaded") ~= false and npc:GetAttribute("NPCReady") ~= false then
							local d = (root.Position - hrp.Position).Magnitude
							if not bestDist or d < bestDist then best, bestDist = npc, d end
						end
					end
				end
			end
			if best then return best end
			local okM, mgr = pcall(function() return require(ReplicatedStorage:WaitForChild("NPCManager", 2)) end)
			if okM and mgr then
				local okN, npc = pcall(function() return mgr.getNPCsByName(name)[1]._modelState._instance end)
				if okN then return npc end
			end
			return nil
		end

		local FIGHTING = {
			{ title = "Dark Step",       npc = "Dark Step Teacher",     buy = function() invoke("BuyBlackLeg") end },
			{ title = "Water Kung Fu",  npc = "Water Kung-fu Teacher", buy = function() invoke("BuyFishmanKarate") end },
			{ title = "Electro",         npc = "Mad Scientist",         buy = function() invoke("BuyElectro") end },
			{ title = "Dragon Breath",   npc = "Sabi",                  buy = function()
				invoke("BlackbeardReward", "DragonClaw", "1")
				invoke("BlackbeardReward", "DragonClaw", "2")
			end },
			{ title = "Superhuman",      npc = "Martial Arts Master",   buy = function() invoke("BuySuperhuman") end },
			{ title = "Death Step",      npc = "Phoeyu, the Reformed",  buy = function() invoke("BuyDeathStep") end },
			{ title = "Sharkman Karate", npc = "Sharkman Teacher",      buy = function() invoke("BuySharkmanKarate") end },
			{ title = "Electric Claw",   npc = "Previous Hero",         buy = function() invoke("BuyElectricClaw") end },
			{ title = "Dragon Talon",    npc = "Uzoth",                 buy = function() invoke("BuyDragonTalon") end },
			{ title = "Godhuman",       npc = "Ancient Monk",          buy = function() invoke("BuyGodhuman") end },
			{ title = "Sanguine Art",    npc = "Shafi",                 buy = function() invoke("BuySanguineArt") end },
		}

		local setters = {}
		local activeTitle = nil
		local token = 0

		shared.WindowUI_shopStop = function()
			for _, set in pairs(setters) do set(false) end
		end

		for _, item in ipairs(FIGHTING) do
			local _, setState = addToggle(page, item.title, false, function(state)
				token += 1
				if not state then
					if activeTitle == item.title then
						activeTitle = nil
						shared.WindowUI_shopActive = nil
						if mover then mover.target = nil end
					end
					return
				end
				for title, set in pairs(setters) do
					if title ~= item.title then set(false) end
				end
				if shared.WindowUI_pauseFarm then shared.WindowUI_pauseFarm() end
				shared.WindowUI_shopActive = true
				activeTitle = item.title
				local myToken = token
				task.spawn(function()
					local lastBuy = 0
					while token == myToken do
						pcall(function()
							local npc = findNpc(item.npc)
							local hrp = npc and npc:FindFirstChild("HumanoidRootPart")
							local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
							if not hrp or not root or not mover then return end
							if (root.Position - hrp.Position).Magnitude < 8 and os.clock() - lastBuy > 0.5 then
								lastBuy = os.clock()
								item.buy()
							end
							local goal = (hrp.CFrame * CFrame.new(0, 4, 4)).Position
							if not mover.target or (mover.target - goal).Magnitude > 1 then
								mover.target = goal
								mover.arrived = false
							end
						end)
						task.wait(0.1)
					end
				end)
			end)
			setters[item.title] = setState
		end

		addLabel("Ability Shop")
		addButton(page, "Geppo [ 10,000 Beli ]", function() invoke("BuyHaki", "Geppo") end)
		addButton(page, "Aura [ 25,000 Beli ]", function() invoke("BuyHaki", "Buso") end)
		addButton(page, "Instinct [ 750,000 Beli ]", function() invoke("KenTalk", "Buy") end)
		addButton(page, "Soru [ 100,000 Beli ]", function() invoke("BuyHaki", "Soru") end)
	end)()
end

if isFarmGame then
	local fruitPage = shared.WindowUI_fruitPage
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local HttpService = game:GetService("HttpService")

	local FruitData = {
		["rbxassetid://15124425041"] = { Name = "Rocket Fruit", Image = "rbxassetid://124904243114736", Rarity = "Common" },
		["rbxassetid://15123685330"] = { Name = "Spin Fruit", Image = "rbxassetid://125987181378388", Rarity = "Common" },
		["rbxassetid://15123613404"] = { Name = "Blade Fruit", Image = "rbxassetid://133974387882071", Rarity = "Common" },
		["rbxassetid://15123689268"] = { Name = "Spring Fruit", Image = "rbxassetid://134013067789926", Rarity = "Common" },
		["rbxassetid://15123595806"] = { Name = "Bomb Fruit", Image = "rbxassetid://139922914635788", Rarity = "Common" },
		["rbxassetid://15123677932"] = { Name = "Smoke Fruit", Image = "rbxassetid://99523390558254", Rarity = "Common" },
		["rbxassetid://15124220207"] = { Name = "Spike Fruit", Image = "rbxassetid://124890777809197", Rarity = "Common" },
		["rbxassetid://121545956771325"] = { Name = "Flame Fruit", Image = "rbxassetid://97880651761965", Rarity = "Uncommon" },
		["rbxassetid://15100433167"] = { Name = "Ice Fruit", Image = "rbxassetid://136877468840396", Rarity = "Uncommon" },
		["rbxassetid://15123673019"] = { Name = "Sand Fruit", Image = "rbxassetid://93883477293511", Rarity = "Uncommon" },
		["rbxassetid://15123618591"] = { Name = "Dark Fruit", Image = "rbxassetid://115322940089418", Rarity = "Uncommon" },
		["rbxassetid://77885466312115"] = { Name = "Eagle Fruit", Image = "rbxassetid://74870738047722", Rarity = "Uncommon" },
		["rbxassetid://15112600534"] = { Name = "Diamond Fruit", Image = "rbxassetid://119743790291961", Rarity = "Uncommon" },
		["rbxassetid://15123640714"] = { Name = "Light Fruit", Image = "rbxassetid://71526210186918", Rarity = "Rare" },
		["rbxassetid://15123668008"] = { Name = "Rubber Fruit", Image = "rbxassetid://122402408521248", Rarity = "Rare" },
		["rbxassetid://15123662036"] = { Name = "Ghost Fruit", Image = "rbxassetid://115906333233054", Rarity = "Rare" },
		["rbxassetid://15123645682"] = { Name = "Magma Fruit", Image = "rbxassetid://119356630077347", Rarity = "Rare" },
		["rbxassetid://15123659214"] = { Name = "Quake Fruit", Image = "rbxassetid://136765989753584", Rarity = "Legendary" },
		["rbxassetid://15123606541"] = { Name = "Buddha Fruit", Image = "rbxassetid://99168481648562", Rarity = "Legendary" },
		["rbxassetid://15123643097"] = { Name = "Love Fruit", Image = "rbxassetid://93996455419183", Rarity = "Legendary" },
		["rbxassetid://15123681598"] = { Name = "Spider Fruit", Image = "rbxassetid://131967190012072", Rarity = "Legendary" },
		["rbxassetid://116828771482820"] = { Name = "Creation Fruit", Image = "rbxassetid://116575631037600", Rarity = "Legendary" },
		["rbxassetid://15123679712"] = { Name = "Sound Fruit", Image = "rbxassetid://114098174367759", Rarity = "Legendary" },
		["rbxassetid://15123654553"] = { Name = "Phoenix Fruit", Image = "rbxassetid://106988656246811", Rarity = "Legendary" },
		["rbxassetid://15123656798"] = { Name = "Portal Fruit", Image = "rbxassetid://94632418000932", Rarity = "Legendary" },
		["rbxassetid://15123670514"] = { Name = "Rumble Fruit", Image = "rbxassetid://112807922264832", Rarity = "Legendary" },
		["rbxassetid://15123652069"] = { Name = "Pain Fruit", Image = "rbxassetid://72125923104449", Rarity = "Legendary" },
		["rbxassetid://15123587371"] = { Name = "Blizzard Fruit", Image = "rbxassetid://136766547178278", Rarity = "Legendary" },
		["rbxassetid://15123633312"] = { Name = "Gravity Fruit", Image = "rbxassetid://84292144182069", Rarity = "Mythical" },
		["rbxassetid://15123648309"] = { Name = "Mammoth Fruit", Image = "rbxassetid://117344163367778", Rarity = "Mythical" },
		["rbxassetid://15694681122"] = { Name = "T-Rex Fruit", Image = "rbxassetid://111080443643455", Rarity = "Mythical" },
		["rbxassetid://15123624401"] = { Name = "Dough Fruit", Image = "rbxassetid://108984363494229", Rarity = "Mythical" },
		["rbxassetid://15123675904"] = { Name = "Shadow Fruit", Image = "rbxassetid://117499868462830", Rarity = "Mythical" },
		["rbxassetid://10773719142"] = { Name = "Venom Fruit", Image = "rbxassetid://97423516356340", Rarity = "Mythical" },
		["rbxassetid://15123616275"] = { Name = "Control Fruit", Image = "rbxassetid://96155264810651", Rarity = "Mythical" },
		["rbxassetid://118054805452821"] = { Name = "Gas Fruit", Image = "rbxassetid://99827714105845", Rarity = "Mythical" },
		["rbxassetid://11911905519"] = { Name = "Spirit Fruit", Image = "rbxassetid://74999669338772", Rarity = "Mythical" },
		["rbxassetid://703949232107"] = { Name = "Tiger Fruit", Image = "rbxassetid://135188150527869", Rarity = "Mythical" },
		["rbxassetid://115276580506154"] = { Name = "Yeti Fruit", Image = "rbxassetid://79585045368547", Rarity = "Mythical" },
		["rbxassetid://15487764876"] = { Name = "Kitsune Fruit", Image = "rbxassetid://110190562050491", Rarity = "Mythical" },
		["rbxassetid://95749033139458"] = { Name = "Dragon Fruit", Image = "rbxassetid://122384981573934", Rarity = "Mythical" },
	}

	local FruitByName = {}
	for _, d in pairs(FruitData) do
		FruitByName[d.Name:gsub(" Fruit$", ""):lower()] = d
	end
	local RarityColor = {
		Common = "rgb(179, 179, 179)", Uncommon = "rgb(92, 140, 211)", Rare = "rgb(140, 82, 255)",
		Legendary = "rgb(213, 43, 228)", Mythical = "rgb(238, 47, 50)",
	}

	local function identifyFruit(tool)
		local original = tool:GetAttribute("OriginalName") or tool:GetAttribute("FruitName")
		if typeof(original) == "string" then
			local key = original:gsub(" Fruit$", ""):lower()
			if FruitByName[key] then return FruitByName[key] end
		end
		local toolName = tool.Name:gsub(" Fruit$", ""):lower()
		local firstHalf = toolName:match("^(.-)%-")
		if firstHalf and FruitByName[firstHalf] then return FruitByName[firstHalf] end
		if FruitByName[toolName] then return FruitByName[toolName] end
		for _, d in ipairs(tool:GetDescendants()) do
			local id = nil
			if d:IsA("Animation") then id = d.AnimationId
			elseif d:IsA("SpecialMesh") or d:IsA("MeshPart") then id = d.MeshId end
			if id and FruitData[id] then return FruitData[id] end
		end
		return nil
	end

	local function renderPart(obj)
		if obj:IsA("BasePart") then return obj end
		local handle = obj:FindFirstChild("Handle")
		if handle and handle:IsA("BasePart") then return handle end
		if obj:IsA("Model") and obj.PrimaryPart then return obj.PrimaryPart end
		return obj:FindFirstChildWhichIsA("BasePart")
	end

	local function collectWorldFruits()
		local fruits, seen = {}, {}
		local function scan(container)
			for _, obj in ipairs(container:GetChildren()) do
				if not seen[obj] and string.find(obj.Name, "Fruit") and obj:FindFirstChild("Handle") then
					seen[obj] = true
					fruits[#fruits + 1] = obj
				end
			end
		end
		scan(workspace)
		local folder = workspace:FindFirstChild("Fruits")
		if folder then scan(folder) end
		return fruits
	end

	local function myRootPart()
		local c = player.Character
		return c and c:FindFirstChild("HumanoidRootPart")
	end

	local fruitEspOn = false
	local function fruitEspClear()
		for _, fruit in ipairs(collectWorldFruits()) do
			local part = renderPart(fruit)
			local b = part and part:FindFirstChild("Fruit ESP")
			if b then pcall(function() b:Destroy() end) end
		end
	end
	local function fruitEspUpdate()
		local me = myRootPart()
		for _, fruit in ipairs(collectWorldFruits()) do
			local part = renderPart(fruit)
			if part then
				local data = identifyFruit(fruit)
				local name, image, color = fruit.Name, nil, "rgb(200,200,200)"
				if data then
					name, image, color = data.Name, data.Image, RarityColor[data.Rarity] or "rgb(255,255,255)"
				end
				local dist = me and math.floor((part.Position - me.Position).Magnitude) or 0
				local bill = part:FindFirstChild("Fruit ESP")
				if not bill then
					bill = Instance.new("BillboardGui")
					bill.Name = "Fruit ESP"
					bill.Size = UDim2.new(0, 200, 0, 34)
					bill.StudsOffset = Vector3.new(0, 2, 0)
					bill.Adornee = part
					bill.AlwaysOnTop = true
					bill.MaxDistance = math.huge
					bill.LightInfluence = 0
					bill.ResetOnSpawn = false
					bill.Parent = part
				end
				local lbl = bill:FindFirstChild("Label")
				if not lbl then
					lbl = Instance.new("TextLabel")
					lbl.Name = "Label"
					lbl.Font = Enum.Font.FredokaOne
					lbl.TextSize = 10
					lbl.RichText = true
					lbl.Size = UDim2.new(1, 0, 1, 0)
					lbl.BackgroundTransparency = 1
					lbl.TextStrokeTransparency = 0
					lbl.TextColor3 = Color3.fromRGB(255, 255, 255)
					lbl.Parent = bill
				end
				lbl.Text = string.format("<font color='%s'>%s</font> <font color='rgb(255,220,40)'>[%dm]</font>", color, name, dist)
				if image then
					local img = bill:FindFirstChild("ItemImage")
					if not img then
						img = Instance.new("ImageLabel")
						img.Name = "ItemImage"
						img.BackgroundTransparency = 1
						img.BorderSizePixel = 0
						img.Position = UDim2.fromOffset(80, -28)
						img.Size = UDim2.fromOffset(40, 40)
						img.Parent = bill
					end
					img.Image = image
				end
			end
		end
	end
	task.spawn(function()
		while task.wait(0.5) do
			if fruitEspOn then pcall(fruitEspUpdate) end
		end
	end)
	addToggle(espPage, "Fruit ESP", false, function(state)
		fruitEspOn = state
		if not state then pcall(fruitEspClear) end
	end)

	local function rollFruitOnce()
		local response
		local ok = pcall(function()
			response = ReplicatedStorage:WaitForChild("Modules"):WaitForChild("Net"):WaitForChild("RF/GachaNetworkRF")
				:InvokeServer({ Context = "Purchase", BoxName = "ZiolesGacha" })
		end)
		if not ok then
			return
		end
		if response ~= nil then
			local text = tostring(response)
			if type(response) == "table" then
				local okJ, enc = pcall(function() return HttpService:JSONEncode(response) end)
				if okJ then text = enc end
			end
			showToast("Fruit Roll Result: " .. text)
		end
	end
	local gachaGen = 0
	addToggle(fruitPage, "Auto Roll Fruit", false, function(state)
		gachaGen += 1
		if not state then return end
		local myGen = gachaGen
		task.spawn(function()
			while gachaGen == myGen do
				rollFruitOnce()
				for _ = 1, 7200 do
					if gachaGen ~= myGen then return end
					task.wait(1)
				end
			end
		end)
	end)
	addButton(fruitPage, "Roll Fruit Once", function()
		task.spawn(rollFruitOnce)
	end)

	local storeOn = false
	local storeBlackList, storeFails = {}, {}
	task.spawn(function()
		while true do
			if storeOn then
				pcall(function()
					local containers = {}
					local backpack = player:FindFirstChild("Backpack")
					if backpack then containers[#containers + 1] = backpack end
					if player.Character then containers[#containers + 1] = player.Character end
					for _, container in ipairs(containers) do
						for _, tool in ipairs(container:GetChildren()) do
							if not storeOn then return end
							if tool:IsA("Tool") and string.find(tool.Name, "Fruit", 1, true) then
								local key = tool:GetAttribute("OriginalName") or tool.Name
								if not storeBlackList[key] then
									local home = tool.Parent
									local fd = identifyFruit(tool)
									pcall(function()
										ReplicatedStorage.Remotes.CommF_:InvokeServer("StoreFruit", key, tool)
									end)
									task.wait(0.2)
									if tool.Parent == home then
										storeFails[key] = (storeFails[key] or 0) + 1
										if storeFails[key] >= 3 then storeBlackList[key] = true end
									else
										storeFails[key] = nil
										if shared.WindowUI_fruitStored then
											local fname = (fd and fd.Name) or key
											local frar = fd and fd.Rarity or "Unknown"
											task.spawn(function() pcall(shared.WindowUI_fruitStored, fname, frar) end)
										end
									end
								end
							end
						end
					end
				end)
			end
			task.wait(0.5)
		end
	end)
	local _, setStoreSwitch = addToggle(fruitPage, "Store Fruit", false, function(state)
		storeOn = state
		if state then storeBlackList, storeFails = {}, {} end
	end)
	-- Temporarily disable/restore Store Fruit for other features (Third Sea Requirements giving fruit to Trevor).
	shared.WindowUI_fruitSave = {
		get = function() return storeOn end,
		set = function(v) setStoreSwitch(v == true) end,
	}

	local FRUIT_FLY_SPEED = 190
	local pickOn = false
	local flightVel, flightForce, flightAtt = nil, nil, nil
	local orbitOffset, nextOrbit = nil, 0
	local moving = false

	local function clearFlight()
		if flightVel then flightVel:Destroy(); flightVel = nil end
		if flightForce then flightForce:Destroy(); flightForce = nil end
		if flightAtt then flightAtt:Destroy(); flightAtt = nil end
	end
	local function setupFlight(hrp)
		clearFlight()
		local fw = shared.WindowUI_flyWater
		if fw then fw.acquire("fruit") end
		flightAtt = Instance.new("Attachment")
		flightAtt.Name = "WindowUI_FruitAtt"
		flightAtt.Parent = hrp
		flightVel = Instance.new("LinearVelocity")
		flightVel.Name = "WindowUI_FruitVel"
		flightVel.MaxForce = math.huge
		flightVel.VelocityConstraintMode = Enum.VelocityConstraintMode.Vector
		flightVel.VectorVelocity = Vector3.zero
		flightVel.Attachment0 = flightAtt
		flightVel.Parent = hrp
		local mass = 0
		for _, part in ipairs(hrp.Parent:GetDescendants()) do
			if part:IsA("BasePart") and not part.Massless then mass += part:GetMass() end
		end
		flightForce = Instance.new("VectorForce")
		flightForce.Name = "WindowUI_FruitAntiGrav"
		flightForce.ApplyAtCenterOfMass = true
		flightForce.Attachment0 = flightAtt
		flightForce.Force = Vector3.new(0, mass * workspace.Gravity, 0)
		flightForce.Parent = hrp
	end
	local function setCharCollide(char, on)
		for _, part in ipairs(char:GetDescendants()) do
			if part:IsA("BasePart") then
				if not on then
					part.CanCollide = false
				else
					local n = part.Name
					if n == "HumanoidRootPart" or n == "UpperTorso" or n == "LowerTorso" or n == "Head" then
						part.CanCollide = true
					end
				end
			end
		end
	end
	local function stopFlight()
		clearFlight()
		local fw = shared.WindowUI_flyWater
		if fw then fw.release("fruit") end
		orbitOffset, nextOrbit = nil, 0
		local char = player.Character
		if char then
			setCharCollide(char, true)
			local hum = char:FindFirstChildOfClass("Humanoid")
			local hrp = char:FindFirstChild("HumanoidRootPart")
			if hum then
				hum.PlatformStand = false
				hum:ChangeState(Enum.HumanoidStateType.Running)
			end
			if hrp then
				hrp.AssemblyLinearVelocity = Vector3.zero
				hrp.AssemblyAngularVelocity = Vector3.zero
			end
		end
	end

	local pickRarity = { Mythical = true, Legendary = true, Rare = true, Uncommon = true, Common = true, Unknown = true }
	local hopPickSources = {}
	local function fruitWanted(v)
		if not (pickOn or next(hopPickSources) ~= nil) then return false end
		local data = identifyFruit(v)
		return pickRarity[data and data.Rarity or "Unknown"] == true
	end

	local function setFruitBusy(v)
		v = v == true
		if (shared.WindowUI_fruitBusy == true) == v then return end
		shared.WindowUI_fruitBusy = v
		if not v and shared.WindowUI_mover then
			shared.WindowUI_mover.arrived = false
		end
	end

	local function closestFruit(hrp)
		local best, bestDist = nil, math.huge
		for _, v in ipairs(collectWorldFruits()) do
			local handle = v:FindFirstChild("Handle")
			if handle and handle.Position.Y >= 0 and fruitWanted(v) then
				local d = (handle.Position - hrp.Position).Magnitude
				if d < bestDist then best, bestDist = handle, d end
			end
		end
		return best, bestDist
	end

	local FRUIT_CITY_EXIT = Vector3.new(61170.0469, -2, 1952.83398)
	local FRUIT_CITY_ENTRY = Vector3.new(4050.31104, -1.68800354, -1814.12402)
	local FRUIT_CITY_WAIT = 2
	local function fruitPosInCity(pos)
		return pos ~= nil and pos.X > 58000 and pos.X < 64000 and pos.Z > 0 and pos.Z < 3500
	end
	local fruitExitPhase = nil
	local fruitExitUntil = 0

	local jumpTimer = 0
	RunService.RenderStepped:Connect(function(dt)
		if not (pickOn or next(hopPickSources) ~= nil) then
			fruitExitPhase = nil
			if moving then
				moving = false
				stopFlight()
			end
			setFruitBusy(false)
			return
		end
		local char = player.Character
		local hrp = char and char:FindFirstChild("HumanoidRootPart")
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if not hrp or not hum or hum.Health <= 0 then
			setFruitBusy(false)
			return
		end
		if os.clock() < (shared.WindowUI_respawnUntil or 0) then return end
		local handle, dist = closestFruit(hrp)
		if handle then
			setFruitBusy(true)
			moving = true
			hum.PlatformStand = true
			hum:ChangeState(Enum.HumanoidStateType.Physics)
			setCharCollide(char, false)

			-- Entering or leaving Underwater City / Cursed Ship: go to the entrance/exit and wait for teleportation.
			local zg = shared.WindowUI_zoneGoal and shared.WindowUI_zoneGoal(hrp.Position, handle.Position)
			if zg then
				if not flightVel or flightVel.Parent ~= hrp then setupFlight(hrp) end
				local speed = shared.WindowUI_flySpeed or FRUIT_FLY_SPEED
				local toZ = zg - hrp.Position
				if toZ.Magnitude <= speed * dt + 0.5 then
					hrp.CFrame = CFrame.new(zg)
					flightVel.VectorVelocity = Vector3.zero
				else
					flightVel.VectorVelocity = toZ.Unit * speed
				end
				return
			end

			if dist <= 8 then
				hrp.CFrame = handle.CFrame + Vector3.new(0, 3, 0)
				if flightVel then flightVel.VectorVelocity = Vector3.zero end
				hum.Jump = true
			else
				if not flightVel or flightVel.Parent ~= hrp then setupFlight(hrp) end
				local now = os.clock()
				if not orbitOffset or now >= nextOrbit then
					local d = Vector3.new(math.random() * 2 - 1, math.random() * 2 - 1, math.random() * 2 - 1)
					if d.Magnitude > 0 then d = d.Unit end
					orbitOffset = d * math.random(1, 20)
					nextOrbit = now + 0.05
				end
				local moveTarget = handle.Position + orbitOffset
				local dir = moveTarget - hrp.Position
				if dir.Magnitude > 0.1 then
					flightVel.VectorVelocity = dir.Unit * (shared.WindowUI_flySpeed or FRUIT_FLY_SPEED)
				else
					flightVel.VectorVelocity = Vector3.zero
				end
				local lookAt = Vector3.new(moveTarget.X, hrp.Position.Y, moveTarget.Z)
				if (lookAt - hrp.Position).Magnitude > 0.1 then
					hrp.CFrame = CFrame.new(hrp.Position, lookAt)
				end
				jumpTimer += dt
				if jumpTimer >= 0.3 then
					jumpTimer = 0
					hum.Jump = true
				end
			end
		else
			if moving then
				moving = false
				stopFlight()
			end
			fruitExitPhase = nil
			setFruitBusy(false)
		end
	end)
	addToggle(fruitPage, "Collect Fruits", false, function(state)
		pickOn = state
		if not state then
			if moving then
				moving = false
				stopFlight()
			end
			setFruitBusy(false)
		end
	end)

	local RARITIES = {
		{ "Mythical", "Mythical" }, { "Legendary", "Legendary" }, { "Rare", "Rare" },
		{ "Uncommon", "Uncommon" }, { "Common", "Common" }, { "Unknown", "Unknown" },
	}
	local rarityUI = { setters = {}, refreshers = {} }
	local function makeRarityUI(page, listName)
		local rarityList = Instance.new("Frame")
		rarityList.Name = listName
		rarityList.Size = UDim2.new(1, 0, 0, 0)
		rarityList.AutomaticSize = Enum.AutomaticSize.Y
		rarityList.BackgroundTransparency = 1
		rarityList.Visible = false
		local rarityLayout = Instance.new("UIListLayout")
		rarityLayout.Padding = UDim.new(0, 6)
		rarityLayout.SortOrder = Enum.SortOrder.LayoutOrder
		rarityLayout.Parent = rarityList
		local rarityBtn
		local function refreshRarityBtn()
			local names = {}
			for _, r in ipairs(RARITIES) do
				if pickRarity[r[1]] then names[#names + 1] = r[2]:match("^(%S+)") end
			end
			rarityBtn.Text = "Rarity Filter:  " .. (#names > 0 and table.concat(names, "、") or "None Selected (Don't Collect)") .. (rarityList.Visible and "  ▲" or "  ▼")
		end
		rarityUI.refreshers[#rarityUI.refreshers + 1] = refreshRarityBtn
		rarityBtn = addButton(page, "Rarity Filter", function()
			rarityList.Visible = not rarityList.Visible
			refreshRarityBtn()
		end)
		rarityList.Parent = page
		rarityList.LayoutOrder = #page:GetChildren()
		for _, r in ipairs(RARITIES) do
			local _, setState = addToggle(rarityList, r[2], pickRarity[r[1]] == true, function(state)
				pickRarity[r[1]] = state
				for _, set in ipairs(rarityUI.setters[r[1]] or {}) do set(state, true) end
				for _, f in ipairs(rarityUI.refreshers) do f() end
			end)
			rarityUI.setters[r[1]] = rarityUI.setters[r[1]] or {}
			table.insert(rarityUI.setters[r[1]], setState)
		end
		refreshRarityBtn()
		return rarityBtn, rarityList
	end
	makeRarityUI(fruitPage, "Fruit Rarity")

	shared.WindowUI_fruitApi = {
		makeRarityUI = makeRarityUI,
		setPick = function(name, on) hopPickSources[name] = on and true or nil end,
		hasWanted = function()
			for _, v in ipairs(collectWorldFruits()) do
				local handle = v:FindFirstChild("Handle")
				if handle and handle.Position.Y >= 0 then
					local data = identifyFruit(v)
					if pickRarity[data and data.Rarity or "Unknown"] == true then return true, v, (data and data.Name or v.Name) end
				end
			end
			return false, nil, nil
		end,
	}
end

if isFarmGame then
	(function()
		local chestPage = shared.WindowUI_chestPage
		if not chestPage then return end
		local CollectionService = game:GetService("CollectionService")

		local CHEST_SPEED = 190
		local NEAR = 5
		local STUCK_AFTER = 5
		local SPAWN_NEAR = 100
		local CITY_EXIT_POS = Vector3.new(61170.0469, -2, 1952.83398)
		local CITY_EXIT_WAIT = 2
		local function inCityPos(pos)
			return pos ~= nil and pos.X > 58000 and pos.X < 64000 and pos.Z > 0 and pos.Z < 3500
		end

		local chestOn = false
		local busy = false
		local target = nil
		local nearSince = nil
		local nextScan = 0
		local nextCollide = 0
		local exitPhase, exitUntil = nil, 0
		local ignoredChests = setmetatable({}, { __mode = "k" })
		local ignoredSpawns = setmetatable({}, { __mode = "k" })

		local function setCollide(char, on)
			for _, part in ipairs(char:GetDescendants()) do
				if part:IsA("BasePart") then
					if not on then
						part.CanCollide = false
					else
						local n = part.Name
						if n == "HumanoidRootPart" or n == "UpperTorso" or n == "LowerTorso" or n == "Head" then
							part.CanCollide = true
						end
					end
				end
			end
		end

		local function setBusy(v)
			if busy == v then return end
			busy = v
			shared.WindowUI_chestBusy = v or nil
			local fw = shared.WindowUI_flyWater
			if fw then
				pcall(function()
					if v then fw.acquire("chest") else fw.release("chest") end
				end)
			end
			if not v then
				if shared.WindowUI_mover then shared.WindowUI_mover.arrived = false end
				local char = player.Character
				if char then setCollide(char, true) end
			end
		end

		local function chestValid(c)
			return c and c.Parent and not c:GetAttribute("IsDisabled") and not ignoredChests[c]
		end

		local function nearestChest(hrp)
			local best, bestDist = nil, math.huge
			for _, c in ipairs(CollectionService:GetTagged("_ChestTagged")) do
				if c:IsA("BasePart") and chestValid(c) then
					local d = (c.Position - hrp.Position).Magnitude
					if d < bestDist then best, bestDist = c, d end
				end
			end
			return best
		end

		local function spawnList()
			local origin = workspace:FindFirstChild("_WorldOrigin")
			local spawns = origin and origin:FindFirstChild("PlayerSpawns")
			local pirates = spawns and spawns:FindFirstChild("Pirates")
			return pirates and pirates:GetChildren() or {}
		end

		local function nextSpawn()
			for _, m in ipairs(spawnList()) do
				if m:IsA("Model") and m:FindFirstChild("Part") and not ignoredSpawns[m] then
					return m
				end
			end
			return nil
		end

		local function targetValid(t)
			if not t then return false end
			if t.kind == "chest" then return chestValid(t.obj) end
			return t.obj.Parent ~= nil and t.obj:FindFirstChild("Part") ~= nil and not ignoredSpawns[t.obj]
		end

		local function targetPos(t)
			if t.kind == "chest" then return t.obj.Position end
			return t.obj.Part.Position
		end

		local function reset()
			target, nearSince, exitPhase = nil, nil, nil
		end

		RunService.Heartbeat:Connect(function(dt)
			if not chestOn then
				if busy then setBusy(false) end
				return
			end
			local char = player.Character
			local hrp = char and char:FindFirstChild("HumanoidRootPart")
			local hum = char and char:FindFirstChildOfClass("Humanoid")
			if not hrp or not hum or hum.Health <= 0 then
				if busy then setBusy(false) end
				reset()
				return
			end
			if os.clock() < (shared.WindowUI_respawnUntil or 0) then return end
			if shared.WindowUI_fruitBusy or shared.WindowUI_berryBusy then return end
			local now = os.clock()

			if target and not targetValid(target) then
				target, nearSince = nil, nil
			end
			if (not target or target.kind == "spawn") and now >= nextScan then
				nextScan = now + 0.3
				local c = nearestChest(hrp)
				if c then
					target, nearSince = { kind = "chest", obj = c }, nil
				elseif not target then
					local sp = nextSpawn()
					if sp then
						target, nearSince = { kind = "spawn", obj = sp }, nil
					else
						ignoredSpawns = setmetatable({}, { __mode = "k" })
					end
				end
			end
			if not target then
				if busy then setBusy(false) end
				return
			end
			setBusy(true)
			if now >= nextCollide then
				nextCollide = now + 0.5
				setCollide(char, false)
			end

			local dest = targetPos(target)
			local goal = dest
			local step = (shared.WindowUI_flySpeed or CHEST_SPEED) * dt

			-- Entering or leaving Underwater City / Cursed Ship: go to the entrance/exit and wait for teleportation.
			local zg = shared.WindowUI_zoneGoal and shared.WindowUI_zoneGoal(hrp.Position, dest)
			if zg then goal = zg end
			local exiting = zg ~= nil

			local rot = hrp.CFrame.Rotation
			local delta = goal - hrp.Position
			if delta.Magnitude <= step then
				hrp.CFrame = CFrame.new(goal) * rot
			else
				hrp.CFrame = CFrame.new(hrp.Position + delta.Unit * step) * rot
			end
			hrp.AssemblyLinearVelocity = Vector3.zero
			hrp.AssemblyAngularVelocity = Vector3.zero

			if exiting then return end

			local d = (hrp.Position - dest).Magnitude
			if target.kind == "chest" then
				if d <= NEAR then
					hum.Jump = true
					nearSince = nearSince or now
					if now - nearSince >= STUCK_AFTER then
						ignoredChests[target.obj] = true
						target, nearSince = nil, nil
					end
				else
					nearSince = nil
				end
			else
				if d <= SPAWN_NEAR or nearestChest(hrp) then
					ignoredSpawns[target.obj] = true
					target, nearSince = nil, nil
				end
			end
		end)

		addToggle(chestPage, "Collect Chests", false, function(state)
			chestOn = state
			reset()
			if not state and busy then setBusy(false) end
		end)
	end)()
end

if isFarmGame then
	(function()
		local CollectionService = game:GetService("CollectionService")

		local BERRY_SPEED = 190
		local NEAR = 6
		local STUCK_AFTER = 6
		local IGNORE_FOR = 60
		local CITY_EXIT_POS = Vector3.new(61170.0469, -2, 1952.83398)
		local CITY_EXIT_WAIT = 2
		local function inCityPos(pos)
			return pos ~= nil and pos.X > 58000 and pos.X < 64000 and pos.Z > 0 and pos.Z < 3500
		end

		local function berryName(bush)
			for _, v in pairs(bush:GetAttributes()) do
				if v then return v end
			end
			return nil
		end
		local function berryOf(bush)
			for _, c in ipairs(bush:GetChildren()) do
				if c:IsA("PVInstance") then return c end
			end
			return nil
		end
		local function pivotPos(inst)
			if inst and inst:IsA("PVInstance") then
				local ok, cf = pcall(function() return inst:GetPivot() end)
				if ok and cf then return cf.Position end
			end
			return nil
		end
		local function bushPos(bush)
			return pivotPos(berryOf(bush)) or pivotPos(bush.Parent) or pivotPos(bush)
		end

		local ignored = setmetatable({}, { __mode = "k" })
		local function bushValid(bush, now)
			if not bush.Parent then return false end
			if berryName(bush) == nil then return false end
			local untilT = ignored[bush]
			return not (untilT and untilT > now)
		end
		local function nearestBush(hrp, now)
			local best, bestDist = nil, math.huge
			for _, bush in ipairs(CollectionService:GetTagged("BerryBush")) do
				if bushValid(bush, now) then
					local pos = bushPos(bush)
					if pos then
						local d = (pos - hrp.Position).Magnitude
						if d < bestDist then best, bestDist = bush, d end
					end
				end
			end
			return best
		end
		local function hasBerry()
			local now = os.clock()
			for _, bush in ipairs(CollectionService:GetTagged("BerryBush")) do
				if bushValid(bush, now) then return true, berryName(bush) end
			end
			return false, nil
		end

		local berryOn = false
		local busy = false
		local target = nil
		local nearSince = nil
		local nextScan, nextCollide, nextPrompt = 0, 0, 0
		local exitPhase, exitUntil = nil, 0

		local function setCollide(char, on)
			for _, part in ipairs(char:GetDescendants()) do
				if part:IsA("BasePart") then
					if not on then
						part.CanCollide = false
					else
						local n = part.Name
						if n == "HumanoidRootPart" or n == "UpperTorso" or n == "LowerTorso" or n == "Head" then
							part.CanCollide = true
						end
					end
				end
			end
		end

		local function setBusy(v)
			if busy == v then return end
			busy = v
			shared.WindowUI_berryBusy = v or nil
			local fw = shared.WindowUI_flyWater
			if fw then
				pcall(function()
					if v then fw.acquire("berry") else fw.release("berry") end
				end)
			end
			if not v then
				if shared.WindowUI_mover then shared.WindowUI_mover.arrived = false end
				local char = player.Character
				if char then setCollide(char, true) end
			end
		end

		local function reset()
			target, nearSince, exitPhase = nil, nil, nil
		end

		RunService.Heartbeat:Connect(function(dt)
			if not berryOn then
				if busy then setBusy(false) end
				return
			end
			local char = player.Character
			local hrp = char and char:FindFirstChild("HumanoidRootPart")
			local hum = char and char:FindFirstChildOfClass("Humanoid")
			if not hrp or not hum or hum.Health <= 0 then
				if busy then setBusy(false) end
				reset()
				return
			end
			if os.clock() < (shared.WindowUI_respawnUntil or 0) then return end
			if shared.WindowUI_fruitBusy then return end
			local now = os.clock()

			if target and not bushValid(target, now) then
				target, nearSince = nil, nil
			end
			if not target and now >= nextScan then
				nextScan = now + 0.3
				local b = nearestBush(hrp, now)
				if b then target, nearSince = b, nil end
			end
			if not target then
				if busy then setBusy(false) end
				return
			end
			local dest = bushPos(target)
			if not dest then
				ignored[target] = now + IGNORE_FOR
				target = nil
				return
			end
			setBusy(true)
			if now >= nextCollide then
				nextCollide = now + 0.5
				setCollide(char, false)
			end

			local goal = dest
			local step = (shared.WindowUI_flySpeed or BERRY_SPEED) * dt

			-- Entering or leaving Underwater City / Cursed Ship: go to the entrance/exit and wait for teleportation.
			local zg = shared.WindowUI_zoneGoal and shared.WindowUI_zoneGoal(hrp.Position, dest)
			if zg then goal = zg end
			local exiting = zg ~= nil

			local rot = hrp.CFrame.Rotation
			local delta = goal - hrp.Position
			if delta.Magnitude <= step then
				hrp.CFrame = CFrame.new(goal) * rot
			else
				hrp.CFrame = CFrame.new(hrp.Position + delta.Unit * step) * rot
			end
			hrp.AssemblyLinearVelocity = Vector3.zero
			hrp.AssemblyAngularVelocity = Vector3.zero

			if exiting then return end

			if (hrp.Position - dest).Magnitude <= NEAR then
				nearSince = nearSince or now
				local berry = berryOf(target)
				local prompt = berry and (berry:FindFirstChildWhichIsA("ProximityPrompt", true))
				if prompt and now >= nextPrompt then
					nextPrompt = now + 0.25
					pcall(fireproximityprompt, prompt)
				end
				if now - nearSince >= STUCK_AFTER then
					ignored[target] = now + IGNORE_FOR
					target, nearSince = nil, nil
				end
			else
				nearSince = nil
			end
		end)

		shared.WindowUI_berryApi = {
			setOn = function(v)
				berryOn = v == true
				reset()
				if not berryOn and busy then setBusy(false) end
			end,
			isOn = function() return berryOn end,
			has = hasBerry,
		}

		local espBerryOn, espChestOn = false, false
		local espBills = {}
		local function adorneePart(inst)
			if not inst then return nil end
			if inst:IsA("BasePart") then return inst end
			return inst:FindFirstChildWhichIsA("BasePart", true)
		end
		local function showLabel(part, billName, text)
			local bill = part:FindFirstChild(billName)
			if not bill then
				bill = Instance.new("BillboardGui")
				bill.Name = billName
				bill.Size = UDim2.new(0, 200, 0, 20)
				bill.StudsOffset = Vector3.new(0, 3, 0)
				bill.Adornee = part
				bill.AlwaysOnTop = true
				bill.MaxDistance = math.huge
				bill.LightInfluence = 0
				bill.ResetOnSpawn = false
				bill.Parent = part
				local lbl = Instance.new("TextLabel")
				lbl.Name = "Label"
				lbl.Font = Enum.Font.FredokaOne
				lbl.TextSize = 12
				lbl.RichText = true
				lbl.Size = UDim2.new(1, 0, 1, 0)
				lbl.BackgroundTransparency = 1
				lbl.TextStrokeTransparency = 0
				lbl.TextColor3 = Color3.fromRGB(255, 255, 255)
				lbl.Parent = bill
			end
			local lbl = bill:FindFirstChild("Label")
			if lbl then lbl.Text = text end
			espBills[bill] = true
			return bill
		end
		local function espUpdate()
			local char = player.Character
			local me = char and char:FindFirstChild("HumanoidRootPart")
			local seen = {}
			if espBerryOn then
				for _, bush in ipairs(CollectionService:GetTagged("BerryBush")) do
					local name = bush.Parent and berryName(bush)
					if name ~= nil then
						local part = adorneePart(berryOf(bush)) or adorneePart(bush) or adorneePart(bush.Parent)
						if part then
							local dist = me and math.floor((part.Position - me.Position).Magnitude) or 0
							seen[showLabel(part, "Berry ESP", string.format("<font color='rgb(255,140,60)'>Berry %s</font> <font color='rgb(255,220,40)'>[%dm]</font>", tostring(name), dist))] = true
						end
					end
				end
			end
			if espChestOn then
				for _, c in ipairs(CollectionService:GetTagged("_ChestTagged")) do
					if c:IsA("BasePart") and c.Parent and not c:GetAttribute("IsDisabled") then
						local dist = me and math.floor((c.Position - me.Position).Magnitude) or 0
						seen[showLabel(c, "Chest ESP", string.format("<font color='rgb(255,215,0)'>Chests</font> <font color='rgb(255,220,40)'>[%dm]</font>", dist))] = true
					end
				end
			end
			for bill in pairs(espBills) do
				if not seen[bill] then
					pcall(function() bill:Destroy() end)
					espBills[bill] = nil
				end
			end
		end
		task.spawn(function()
			while task.wait(0.5) do
				if espBerryOn or espChestOn or next(espBills) ~= nil then pcall(espUpdate) end
			end
		end)
		addToggle(espPage, "Berry ESP", false, function(state)
			espBerryOn = state
			if not state then pcall(espUpdate) end
		end)
		addToggle(espPage, "Chest ESP", false, function(state)
			espChestOn = state
			if not state then pcall(espUpdate) end
		end)
	end)()
end

if isFarmGame then
	(function()
		local hopPage = shared.WindowUI_hopPage
		local api = shared.WindowUI_fruitApi
		if not hopPage or not api then
			warn("[WindowUI] Server Hop page: the Blox Fruit page is not ready (fruit api missing)")
			return
		end
		local HttpService = game:GetService("HttpService")
		local ReplicatedStorage = game:GetService("ReplicatedStorage")
		local TeleportService = game:GetService("TeleportService")
		local PlaceId = game.PlaceId

		local EMPTY_FOR = 10
		local HUNT_LIMIT = 60
		local BUY_MAX = 60
		local HOP_FETCH_TIMEOUT = 20
		local HOP_LIST_WAIT = 25
		local HOP_TELEPORT_WAIT = 3
		local HOP_RETRY_WAIT = 1
		local TELEPORT_COOLDOWN = 1

		local visitedServers = { [game.JobId] = true }
		local cache = { List = nil, Fetching = false }
		local lastTeleportTime = 0
		local hopOn = false
		local runId = 0
		local pickWanted = false

		local function getBrowser()
			return ReplicatedStorage:FindFirstChild("__ServerBrowser")
		end

		local function samePlace(info)
			if type(info) ~= "table" then return true end
			for k, v in pairs(info) do
				if type(k) == "string" and (string.lower(k):gsub("[_%s]", "")) == "placeid" then
					local n = tonumber(v)
					if n and n ~= PlaceId then return false end
				end
			end
			return true
		end

		local function fetchServerList(timeout)
			local browser = getBrowser()
			if not browser then return nil end
			local servers, pending = {}, 0
			for page = 1, 100 do
				pending = pending + 1
				task.delay(page * 0.02, function()
					local ok, result = pcall(function() return browser:InvokeServer(page) end)
					if not ok then
						local tries = 0
						repeat
							task.wait(0.5)
							tries = tries + 1
							ok, result = pcall(function() return browser:InvokeServer(page) end)
						until ok or tries >= 2
					end
					if ok and type(result) == "table" then
						for job, info in pairs(result) do
							if type(info) == "table" then
								servers[tostring(job)] = { Region = tostring(info.Region or "Unknown"), Count = tonumber(info.Count) or 0, Info = info }
							end
						end
					end
					pending = pending - 1
				end)
			end
			local deadline = tick() + (timeout or HOP_FETCH_TIMEOUT)
			while pending > 0 and tick() < deadline do task.wait(0.1) end
			return servers
		end

		local function fetchHttpList()
			local servers = {}
			local cursor = ""
			for _ = 1, 5 do
				local url = "https://games.roblox.com/v1/games/" .. PlaceId .. "/servers/Public?sortOrder=Asc&limit=100"
				if cursor ~= "" then url = url .. "&cursor=" .. cursor end
				local ok, body = pcall(function() return game:HttpGet(url) end)
				if not ok or type(body) ~= "string" then break end
				local ok2, data = pcall(function() return HttpService:JSONDecode(body) end)
				if not ok2 or type(data) ~= "table" or type(data.data) ~= "table" then break end
				for _, sv in ipairs(data.data) do
					if tonumber(sv.playing) and tonumber(sv.maxPlayers) and sv.playing < sv.maxPlayers then
						servers[tostring(sv.id)] = { Region = "Unknown", Count = tonumber(sv.playing) or 0, Info = sv }
					end
				end
				if type(data.nextPageCursor) ~= "string" or data.nextPageCursor == "" then break end
				cursor = data.nextPageCursor
				task.wait(0.3)
			end
			return servers
		end

		local function getServerList(forceRefresh)
			if forceRefresh then cache.List = nil end
			if cache.List then return cache.List end
			if cache.Fetching then
				local deadline = tick() + HOP_LIST_WAIT
				while cache.Fetching and tick() < deadline do task.wait(0.1) end
				return cache.List
			end
			cache.Fetching = true
			local ok, servers = pcall(fetchServerList, HOP_FETCH_TIMEOUT)
			if not (ok and type(servers) == "table" and next(servers)) then
				ok, servers = pcall(fetchHttpList)
			end
			cache.Fetching = false
			if ok and type(servers) == "table" and next(servers) then
				cache.List = servers
			end
			return cache.List
		end

		local function pickServer(servers)
			if type(servers) ~= "table" then return nil end
			local matches = {}
			for job, entry in pairs(servers) do
				if job ~= tostring(game.JobId) and not visitedServers[job] then
					if samePlace(entry.Info) then
						table.insert(matches, job)
					else
						visitedServers[job] = true
					end
				end
			end
			if #matches == 0 then return nil end
			return matches[math.random(1, #matches)]
		end

		local function doTeleport(jobId)
			if not jobId or jobId == "" then return false end
			visitedServers[jobId] = true
			local browser = getBrowser()
			if browser then
				local success = pcall(function() browser:InvokeServer("teleport", jobId) end)
				if success then return true end
			end
			local ok = pcall(function()
				local teleportOptions = Instance.new("TeleportOptions")
				teleportOptions.ServerInstanceId = jobId
				TeleportService:TeleportAsync(PlaceId, { player }, teleportOptions)
			end)
			if not ok then
				ok = pcall(function() TeleportService:TeleportToPlaceInstance(PlaceId, jobId, player) end)
			end
			return ok
		end

		local function findAndHop(alive, maxTries)
			local startJob = game.JobId
			local tries = 0
			while alive() and game.JobId == startJob do
				tries += 1
				if maxTries and tries > maxTries then return end
				local ok, err = pcall(function()
					local servers = getServerList()
					local target = pickServer(servers)
					if not target then
						servers = getServerList(true)
						target = pickServer(servers)
					end
					if not target then
						visitedServers = { [startJob] = true }
						target = pickServer(servers)
					end
					if target then
						local now = tick()
						if now - lastTeleportTime < TELEPORT_COOLDOWN then task.wait(TELEPORT_COOLDOWN - (now - lastTeleportTime)) end
						lastTeleportTime = tick()
						showToast("Server Hop: joining " .. string.sub(target, 1, 8) .. "...")
						doTeleport(target)
						local deadline = os.clock() + HOP_TELEPORT_WAIT
						while alive() and game.JobId == startJob and os.clock() < deadline do task.wait(0.1) end
					else
						showToast("Server Hop: no server found; try again later")
					end
				end)
				if not ok then warn("[WindowUI] Server Hop error: " .. tostring(err)) end
				task.wait(HOP_RETRY_WAIT)
			end
		end

		shared.WindowUI_hopNow = findAndHop

		local function hopLoop(myRun)
			local function alive() return hopOn and runId == myRun end
			showToast("Auto server hop enabled; waiting to enter the game")
			repeat task.wait(0.5) until game:IsLoaded() or not alive()
			repeat task.wait(0.5) until not alive() or (player.Character and player.Character:FindFirstChild("HumanoidRootPart"))
			if not alive() then return end

			local emptySince, huntSince, lastFruit, buySince, askedForFunction = nil, nil, nil, nil, false
			local bEmptySince, bHuntSince, bLast = nil, nil, nil
			while alive() do
				task.wait(0.5)
				local now = os.clock()
				local ripApi = shared.WindowUI_ripApi
				local ripSel = ripApi ~= nil and ripApi.isOn() == true
				local buyApi = shared.WindowUI_buyApi
				local buySel = buyApi ~= nil and buyApi.isOn() == true
				local fruitSel = pickWanted
				local berryApi = shared.WindowUI_berryApi
				local berrySel = berryApi ~= nil and berryApi.isOn() == true

				if ripSel then
					emptySince, huntSince, lastFruit, buySince, askedForFunction = nil, nil, nil, nil, false
					bEmptySince, bHuntSince, bLast = nil, nil, nil
				elseif not fruitSel and not buySel and not berrySel then
					emptySince, huntSince, lastFruit, buySince = nil, nil, nil, nil
					bEmptySince, bHuntSince, bLast = nil, nil, nil
					if not askedForFunction then
						askedForFunction = true
						showToast("Auto server hop: select a feature on the Server Hop page first (collect berries / fruits / hunt developer / auto-buy)")
					end
				else
					askedForFunction = false
					local fruitDone, buyDone, berryDone = true, true, true

					if fruitSel then
						local has, fruit, fname = api.hasWanted()
						if has then
							emptySince = nil
							fruitDone = false
							if fruit ~= lastFruit then
								lastFruit, huntSince = fruit, now
								showToast("Server Hop: fruit found: " .. tostring(fname) .. "，; collect it")
							end
							if huntSince and now - huntSince >= HUNT_LIMIT then fruitDone = true end
						else
							lastFruit, huntSince = nil, nil
							if not emptySince then
								emptySince = now
								showToast("Required fruit not found; " .. EMPTY_FOR .. "  seconds until server hop")
							end
							fruitDone = now - emptySince >= EMPTY_FOR
						end
					else
						emptySince, huntSince, lastFruit = nil, nil, nil
					end

					if buySel then
						if not buySince then
							buySince = now
							showToast("Auto server hop: check the dealer and buy, then hop whether purchased or not")
						end
						buyDone = buyApi.status() == "done" or now - buySince >= BUY_MAX
					else
						buySince = nil
					end

					if berrySel then
						local has, bname = berryApi.has()
						if has then
							bEmptySince = nil
							berryDone = false
							if bLast == nil then
								bLast, bHuntSince = true, now
								showToast("Server Hop: berry found: " .. tostring(bname) .. "，; collect it")
							end
							if bHuntSince and now - bHuntSince >= HUNT_LIMIT then berryDone = true end
						else
							bLast, bHuntSince = nil, nil
							if not bEmptySince then
								bEmptySince = now
								showToast("No berries found; " .. EMPTY_FOR .. "  seconds until server hop")
							end
							berryDone = now - bEmptySince >= EMPTY_FOR
						end
					else
						bEmptySince, bHuntSince, bLast = nil, nil, nil
					end

					if fruitDone and buyDone and berryDone then
						emptySince, lastFruit, huntSince, buySince = nil, nil, nil, nil
						bEmptySince, bHuntSince, bLast = nil, nil, nil
						findAndHop(alive)
					end
				end
			end
		end

		local autoHopBtn = addToggle(hopPage, "Auto Server Hop", false, function(state)
			hopOn = state
			runId += 1
			if state then
				task.spawn(hopLoop, runId)
			else
				showToast("Auto server hop disabled")
			end
		end)

		local pickBtn = addToggle(hopPage, "Collect Fruits", false, function(state)
			pickWanted = state
			api.setPick("hopBtn", state)
		end)

		local berryBtn = addToggle(hopPage, "Collect Berries", false, function(state)
			local b = shared.WindowUI_berryApi
			if b then b.setOn(state) end
		end)

		local rarityBtn, rarityList = api.makeRarityUI(hopPage, "Server Hop Rarity")

		berryBtn.LayoutOrder = 28
		pickBtn.LayoutOrder = 30
		if rarityBtn then rarityBtn.LayoutOrder = 40 end
		if rarityList then rarityList.LayoutOrder = 41 end
		autoHopBtn.LayoutOrder = 50

	end)()
end

do
	local H = {}
	H.NAME = "Kitty Hub"
	H.AVATAR = "https://cdn.discordapp.com/attachments/1510317744934096921/1577384471068541039/IMG_0365.png?ex=6b105d44&is=6b0f0bc4&hm=d14b2e1218bb0af229df895672415605bd46564afb3f0ee13f06a29d8f05b49f&"
	H.COLOR = 11065599
	function H.getMention() return nil, { parse = {} } end
	function H.embed(authorText, title, description, fields, footerText)
		local e = {
			author = { name = "Kitty Hub • " .. authorText },
			title = title,
			description = description,
			color = H.COLOR,
			footer = { text = "Kitty Hub • " .. footerText },
			timestamp = os.date("!%Y-%m-%dT%H:%M:%S.000Z"),
		}
		if H.AVATAR ~= "" then
			e.author.icon_url = H.AVATAR
			e.footer.icon_url = H.AVATAR
		end
		if fields then e.fields = fields end
		return e
	end
	function H.body(embed)
		local mentionText, allowed = H.getMention()
		local b = { username = H.NAME, embeds = { embed }, allowed_mentions = allowed }
		if mentionText then b.content = mentionText end
		if H.AVATAR ~= "" then b.avatar_url = H.AVATAR end
		return b
	end
	shared.WindowUI_hook = H
end

local WEBHOOK_ALLOWED = {
	["zhimly"] = true,
	["shvsvsbsbsbdbd"] = true,
	["pro_66021"] = true,
	["rjrhu5b"] = true,
	["rjrhu1b"] = true,
	["cath_ub"] = true,
	["cathu_b"] = true,
	["illliiiilillillliiii"] = true,
}
local WEBHOOK_URL = "https://discord.com/api/webhooks/1576206376252735560/9cmIbYZGUYN5PhvSr1T4D-IISInl2fytp03FrXdg7qeKvUm6CZtYti6GSd0S_1hdfFOD"

local function nameAllowed()
	local n = string.lower(player.Name):gsub("%s+", "")
	return WEBHOOK_ALLOWED[n] == true
end

if nameAllowed() then
	local HttpService = game:GetService("HttpService")
	local webhookPage = makePage("Webhook (Account)")
	addTab("Webhook (Account)", webhookPage)
	-- Test: select which task to farm.
	task.spawn(function()
		for _ = 1, 100 do
			if shared.WindowUI_buildTestPicker then
				pcall(shared.WindowUI_buildTestPicker, webhookPage)
				return
			end
			task.wait(0.1)
		end
	end)

	local lastSend = 0
	local cflameBtn
	cflameBtn = addButton(webhookPage, "cflame", function()
		if os.clock() - lastSend < 2 then
			showToast("Don't click so quickly; wait 2 seconds")
			return
		end

		local char = player.Character
		local root = char and char:FindFirstChild("HumanoidRootPart")
		if not root then
			showToast("Character not found")
			return
		end

		local httpRequest = request or http_request
			or (syn and syn.request) or (http and http.request)
		if not httpRequest then
			showToast("Your executor does not support request; cannot send")
			return
		end

		lastSend = os.clock()
		local pos = root.Position
		local text = string.format("`%.2f, %.2f, %.2f`", pos.X, pos.Y, pos.Z)

		task.spawn(function()
			local ok, res = pcall(httpRequest, {
				Url = WEBHOOK_URL,
				Method = "POST",
				Headers = { ["Content-Type"] = "application/json" },
				Body = HttpService:JSONEncode({ username = player.Name, content = text }),
			})
			local code = ok and type(res) == "table" and (res.StatusCode or res.Status)
			if ok and (code == nil or (code >= 200 and code < 300)) then
				showToast("CFrame sent to webhook")
			else
				showToast("Send failed" .. (code and (" (" .. tostring(code) .. ")") or ""))
				warn("[WindowUI] webhook failed: " .. tostring(ok and code or res))
			end
		end)
	end)

	addButton(webhookPage, "CFrame and Orientation", function()
		if os.clock() - lastSend < 2 then
			showToast("Don't click so quickly; wait 2 seconds")
			return
		end

		local char = player.Character
		local root = char and char:FindFirstChild("HumanoidRootPart")
		if not root then
			showToast("Character not found")
			return
		end

		local httpRequest = request or http_request
			or (syn and syn.request) or (http and http.request)
		if not httpRequest then
			showToast("Your executor does not support request; cannot send")
			return
		end

		lastSend = os.clock()
		local cf = root.CFrame
		local pos = cf.Position
		local rx, ry, rz = cf:ToOrientation()
		local look = cf.LookVector
		local text = string.format(
			"Position: `%.2f, %.2f, %.2f`\nOrientation (degrees): `%.2f, %.2f, %.2f`\nOrientation (vector): `%.3f, %.3f, %.3f`",
			pos.X, pos.Y, pos.Z,
			math.deg(rx), math.deg(ry), math.deg(rz),
			look.X, look.Y, look.Z
		)

		task.spawn(function()
			local ok, res = pcall(httpRequest, {
				Url = WEBHOOK_URL,
				Method = "POST",
				Headers = { ["Content-Type"] = "application/json" },
				Body = HttpService:JSONEncode({ username = player.Name, content = text }),
			})
			local code = ok and type(res) == "table" and (res.StatusCode or res.Status)
			if ok and (code == nil or (code >= 200 and code < 300)) then
				showToast("CFrame and orientation sent to webhook")
			else
				showToast("Send failed" .. (code and (" (" .. tostring(code) .. ")") or ""))
				warn("[WindowUI] webhook failed: " .. tostring(ok and code or res))
			end
		end)
	end)

	local lastQuestScan = 0
	addButton(webhookPage, "Inspect Quest UI", function()
		if os.clock() - lastQuestScan < 2 then
			showToast("Don't click so quickly; wait 2 seconds")
			return
		end
		local httpRequest = request or http_request
			or (syn and syn.request) or (http and http.request)
		if not httpRequest then
			showToast("Your executor does not support request; cannot send")
			return
		end
		lastQuestScan = os.clock()

		local lines = {}
		local main = playerGui:FindFirstChild("Main")
		if main then
			local names = {}
			for _, c in ipairs(main:GetChildren()) do
				if c:IsA("GuiObject") then
					names[#names + 1] = c.Name .. (c.Visible and "(On)" or "(Off)")
				end
			end
			lines[#lines + 1] = "Interfaces in Main: " .. table.concat(names, ", ")
		end
		for _, d in ipairs(playerGui:GetDescendants()) do
			local lname = string.lower(d.Name)
			if d:IsA("GuiObject") and string.find(lname, "%f[%a]quest") and not string.find(lname, "question") then
				lines[#lines + 1] = d:GetFullName() .. "  Visible=" .. tostring(d.Visible)
			elseif d:IsA("TextLabel") and string.match(d.Text, "%(%d+%s*/%s*%d+%)") then
				lines[#lines + 1] = d:GetFullName() .. "  Text=" .. d.Text
			end
			if #lines >= 30 then break end
		end

		local text = table.concat(lines, "\n")
		if #text > 1900 then text = string.sub(text, 1, 1900) end
		if text == "" then text = "(No quest interface found)" end

		task.spawn(function()
			local ok, res = pcall(httpRequest, {
				Url = WEBHOOK_URL,
				Method = "POST",
				Headers = { ["Content-Type"] = "application/json" },
				Body = HttpService:JSONEncode({ username = player.Name, content = "```\n" .. text .. "\n```" }),
			})
			local code = ok and type(res) == "table" and (res.StatusCode or res.Status)
			if ok and (code == nil or (code >= 200 and code < 300)) then
				showToast("Quest UI list sent to webhook")
			else
				showToast("Send failed" .. (code and (" (" .. tostring(code) .. ")") or ""))
				warn("[WindowUI] webhook failed: " .. tostring(ok and code or res))
			end
		end)
	end)

	local msgBox = Instance.new("TextBox")
	msgBox.Name = "WebhookMessage"
	msgBox.Size = UDim2.new(1, 0, 0, 36)
	msgBox.BackgroundColor3 = Color3.fromRGB(70, 70, 86)
	msgBox.Font = Enum.Font.GothamMedium
	msgBox.TextSize = 15
	msgBox.TextColor3 = Color3.fromRGB(255, 255, 255)
	msgBox.PlaceholderText = "Enter a message to send"
	msgBox.PlaceholderColor3 = Color3.fromRGB(170, 170, 185)
	msgBox.Text = ""
	msgBox.ClearTextOnFocus = false
	msgBox.TextXAlignment = Enum.TextXAlignment.Left
	msgBox.TextTruncate = Enum.TextTruncate.AtEnd
	msgBox.LayoutOrder = #webhookPage:GetChildren()
	msgBox.Parent = webhookPage
	round(msgBox, 18)
	local msgPad = Instance.new("UIPadding")
	msgPad.PaddingLeft = UDim.new(0, 14)
	msgPad.PaddingRight = UDim.new(0, 14)
	msgPad.Parent = msgBox

	local lastMsgSend = 0
	addButton(webhookPage, "Send Message", function()
		local text = string.gsub(msgBox.Text, "^%s+", "")
		text = string.gsub(text, "%s+$", "")
		if text == "" then
			showToast("Enter the message above first")
			return
		end
		if os.clock() - lastMsgSend < 2 then
			showToast("Don't click so quickly; wait 2 seconds")
			return
		end
		local httpRequest = request or http_request
			or (syn and syn.request) or (http and http.request)
		if not httpRequest then
			showToast("Your executor does not support request; cannot send")
			return
		end
		lastMsgSend = os.clock()
		if #text > 2000 then text = string.sub(text, 1, 2000) end

		task.spawn(function()
			local ok, res = pcall(httpRequest, {
				Url = WEBHOOK_URL,
				Method = "POST",
				Headers = { ["Content-Type"] = "application/json" },
				Body = HttpService:JSONEncode({
					username = player.Name,
					content = text,
					allowed_mentions = { parse = {} },
				}),
			})
			local code = ok and type(res) == "table" and (res.StatusCode or res.Status)
			if ok and (code == nil or (code >= 200 and code < 300)) then
				msgBox.Text = ""
				showToast("Message sent to webhook")
			else
				showToast("Send failed" .. (code and (" (" .. tostring(code) .. ")") or ""))
				warn("[WindowUI] webhook failed: " .. tostring(ok and code or res))
			end
		end)
	end)
end

if isFarmGame then
	(function()
		local HttpService = game:GetService("HttpService")
		local S = shared.WindowUI_save
		local wp = shared.WindowUI_webhookPage

		local urlBox = Instance.new("TextBox")
		urlBox.Name = "WebhookUrlBox"
		urlBox.Size = UDim2.new(1, 0, 0, 36)
		urlBox.BackgroundColor3 = Color3.fromRGB(70, 70, 86)
		urlBox.Font = Enum.Font.GothamMedium
		urlBox.TextSize = 15
		urlBox.TextColor3 = Color3.fromRGB(255, 255, 255)
		urlBox.PlaceholderText = "Paste the webhook URL here"
		urlBox.PlaceholderColor3 = Color3.fromRGB(170, 170, 185)
		urlBox.Text = ""
		urlBox.ClearTextOnFocus = false
		urlBox.TextXAlignment = Enum.TextXAlignment.Left
		urlBox.TextTruncate = Enum.TextTruncate.AtEnd
		urlBox.LayoutOrder = #wp:GetChildren()
		urlBox.Parent = wp
		round(urlBox, 18)
		local urlPad = Instance.new("UIPadding")
		urlPad.PaddingLeft = UDim.new(0, 14)
		urlPad.PaddingRight = UDim.new(0, 14)
		urlPad.Parent = urlBox

		local urlKey = S.makeKey(wp, "Webhook URL")
		urlBox.FocusLost:Connect(function()
			urlBox.Text = string.gsub(urlBox.Text, "%s+", "")
			S.set(urlKey, urlBox.Text)
		end)
		S.rows[#S.rows + 1] = { key = urlKey, apply = function(v)
			if type(v) == "string" then urlBox.Text = v end
		end }

		local intervalMin = 5
		addValueRow(wp, "Send Interval (minutes)", 1, 1440, 1,
			function() return intervalMin end,
			function(v) intervalMin = v end)

		local function getLevel()
			local data = player:FindFirstChild("Data")
			local lv = data and data:FindFirstChild("Level")
			return lv and tonumber(lv.Value) or nil
		end

		local function getFruitText()
			local counts, names = {}, {}
			local containers = {}
			local backpack = player:FindFirstChild("Backpack")
			if backpack then containers[#containers + 1] = backpack end
			if player.Character then containers[#containers + 1] = player.Character end
			for _, container in ipairs(containers) do
				for _, tool in ipairs(container:GetChildren()) do
					if tool:IsA("Tool") and string.find(tool.Name, "Fruit", 1, true) then
						local key = tool:GetAttribute("OriginalName") or tool.Name
						if not counts[key] then
							counts[key] = 0
							names[#names + 1] = key
						end
						counts[key] += 1
					end
				end
			end
			if #names == 0 then return "None" end
			table.sort(names)
			local parts = {}
			for _, n in ipairs(names) do
				parts[#parts + 1] = counts[n] > 1 and (n .. " x" .. counts[n]) or n
			end
			return table.concat(parts, ", ")
		end

		local H = shared.WindowUI_hook

		local mentionBox
		local mentionOn = false

		local function buildMention()
			local allowed = { parse = {} }
			if not mentionOn or not mentionBox then return nil, allowed end
			local raw = string.gsub(mentionBox.Text, "^%s+", "")
			raw = string.gsub(raw, "%s+$", "")
			raw = string.gsub(raw, "^@", "")
			if raw == "" then return nil, allowed end
			local lower = string.lower(raw)
			if lower == "everyone" or lower == "here" then
				allowed.parse = { "everyone" }
				return "@" .. lower, allowed
			end
			local id = string.match(raw, "^<@!?(%d+)>$") or string.match(raw, "^(%d+)$")
			if id then
				allowed.users = { id }
				return "<@" .. id .. ">", allowed
			end
			return nil, allowed
		end

		H.getMention = buildMention

		local function readInventory()
			local list = shared.WindowUI_itemList and shared.WindowUI_itemList()
			if list then return list end
			local remotes = game:GetService("ReplicatedStorage"):FindFirstChild("Remotes")
			local commF = remotes and remotes:FindFirstChild("CommF_")
			if not commF then return nil end
			local ok, inv = pcall(function() return commF:InvokeServer("getInventory") end)
			if ok and type(inv) == "table" and next(inv) ~= nil then return inv end
			return nil
		end

		local function joinLimited(parts, keepOrder)
			if #parts == 0 then return "None" end
			if not keepOrder then table.sort(parts) end
			local text = table.concat(parts, ", ")
			if #text <= 1000 then return text end
			local out, len = {}, 0
			for _, part in ipairs(parts) do
				if len + #part + 2 > 900 then break end
				out[#out + 1] = part
				len += #part + 2
			end
			return table.concat(out, ", ") .. " ... and a total of " .. #parts .. " items"
		end

		local function inventoryText(inv, types)
			local counts, names = {}, {}
			for _, it in pairs(inv) do
				if type(it) == "table" and it.Name and types[it.Type] then
					if not counts[it.Name] then
						counts[it.Name] = 0
						names[#names + 1] = it.Name
					end
					counts[it.Name] += (tonumber(it.Count) or 1)
				end
			end
			local parts = {}
			for _, n in ipairs(names) do
				parts[#parts + 1] = counts[n] > 1 and (n .. " x" .. counts[n]) or n
			end
			return joinLimited(parts)
		end

		local function backpackWeaponText()
			local parts, seen = {}, {}
			for _, container in ipairs({ player:FindFirstChild("Backpack"), player.Character }) do
				if container then
					for _, tool in ipairs(container:GetChildren()) do
						if tool:IsA("Tool") and (tool.ToolTip == "Sword" or tool.ToolTip == "Gun") and not seen[tool.Name] then
							seen[tool.Name] = true
							parts[#parts + 1] = tool.Name
						end
					end
				end
			end
			return joinLimited(parts)
		end

		local function getMeleeText()
			local function scan(container)
				if not container then return nil end
				for _, tool in ipairs(container:GetChildren()) do
					if tool:IsA("Tool") and tool.ToolTip == "Melee" then
						return tool:GetAttribute("OriginalName") or tool.Name
					end
				end
				return nil
			end
			return scan(player.Character) or scan(player:FindFirstChild("Backpack")) or "None"
		end

		local function loadList(kind)
			local remotes = game:GetService("ReplicatedStorage"):FindFirstChild("Remotes")
			local commF = remotes and remotes:FindFirstChild("CommF_")
			if not commF then return nil end
			local ok, ret = pcall(function() return commF:InvokeServer(kind) end)
			if not ok or type(ret) ~= "table" then return nil end
			local counts, names = {}, {}
			for k, v in pairs(ret) do
				local name, count
				if type(v) == "string" then
					name = v
				elseif type(v) == "table" then
					name = v.Name or v.name or (type(k) == "string" and k or nil)
					count = tonumber(v.Count)
				elseif type(k) == "string" then
					name = k
					count = tonumber(v)
				end
				if name then
					if not counts[name] then
						counts[name] = 0
						names[#names + 1] = name
					end
					counts[name] += (count or 1)
				end
			end
			if #names == 0 then return nil end
			local parts = {}
			for _, n in ipairs(names) do
				parts[#parts + 1] = counts[n] > 1 and (n .. " x" .. counts[n]) or n
			end
			return joinLimited(parts)
		end

		local shownRarity = { Mythical = true, Legendary = true, Rare = true, Uncommon = true, Common = true }

		local FRUIT_BASE = {
			Mythical  = { "Dragon", "Kitsune", "Tiger", "Spirit", "Magnet", "Control", "Venom", "Shadow", "Dough", "T-Rex", "Mammoth", "Gravity", "Gas", "Yeti", "Leopard" },
			Legendary = { "Blizzard", "Pain", "Lightning", "Portal", "Phoenix", "Sound", "Spider", "Creation", "Love", "Buddha", "Quake", "Rumble" },
			Rare      = { "Magma", "Ghost", "Rubber", "Light", "String", "Barrier", "Revival" },
			Uncommon  = { "Diamond", "Dark", "Sand", "Ice", "Eagle", "Flame" },
			Common    = { "Spike", "Smoke", "Bomb", "Spring", "Blade", "Spin", "Rocket" },
		}
		local function fruitKey(raw)
			if type(raw) ~= "string" then return nil end
			local k = string.lower(raw)
			k = string.gsub(k, "fruit", "")
			k = string.gsub(k, "[%s_%-%(%)]", "")
			return k
		end
		local fruitByKey = {}
		for rarity, list in pairs(FRUIT_BASE) do
			for _, base in ipairs(list) do
				local info = { name = base .. " Fruit", rarity = rarity }
				fruitByKey[fruitKey(base)] = info
				fruitByKey[fruitKey(base .. "-" .. base)] = info
			end
		end
		fruitByKey["dragonwest"] = fruitByKey["dragon"]
		fruitByKey["dragoneast"] = fruitByKey["dragon"]
		local function fruitInfo(name)
			local k = fruitKey(name)
			if k and fruitByKey[k] then return fruitByKey[k] end
			local prefix = type(name) == "string" and string.match(name, "^([^%-]+)")
			local pk = prefix and fruitKey(prefix)
			return pk and fruitByKey[pk] or nil
		end

		local rarityByName = {}
		local function backpackCounts(kind, types)
			local readOk = false
			local inv = readInventory()
			if inv then
				readOk = true
				local counts, seenTypes = {}, {}
				for _, it in pairs(inv) do
					if type(it) == "table" and it.Name then
						seenTypes[tostring(it.Type)] = true
						if types[it.Type] then
							if it.Rarity ~= nil then rarityByName[it.Name] = it.Rarity end
							counts[it.Name] = (counts[it.Name] or 0) + (tonumber(it.Count) or 1)
						end
					end
				end
				if next(counts) ~= nil then return counts end
				local list = {}
				for t in pairs(seenTypes) do list[#list + 1] = t end
				table.sort(list)
				warn("[WindowUI] getInventory does not contain type " .. kind .. " ; available types in the list: " .. table.concat(list, ", "))
			end
			local remotes = game:GetService("ReplicatedStorage"):FindFirstChild("Remotes")
			local commF = remotes and remotes:FindFirstChild("CommF_")
			if commF then
				local ok, ret = pcall(function() return commF:InvokeServer(kind) end)
				if ok and type(ret) == "table" then
					readOk = true
					local counts = {}
					for k, v in pairs(ret) do
						local name, count
						if type(v) == "string" then
							name = v
						elseif type(v) == "table" then
							name = v.Name or v.name or (type(k) == "string" and k or nil)
							count = tonumber(v.Count)
						elseif type(k) == "string" then
							name = k
							count = tonumber(v)
						end
						if name then counts[name] = (counts[name] or 0) + (count or 1) end
					end
					return counts
				end
			end
			return readOk and {} or nil
		end

		local function countsToText(counts)
			local parts = {}
			for n, c in pairs(counts) do
				parts[#parts + 1] = c > 1 and (n .. " x" .. c) or n
			end
			return joinLimited(parts)
		end

		local RARITY_ORDER = { "Mythical", "Legendary", "Rare", "Uncommon", "Common" }
		local function fruitListText()
			local function shortFruitName(n) return (string.gsub(tostring(n), "%s*[Ff]ruit%s*$", "")) end
			local counts = backpackCounts("LoadFruit", { ["Blox Fruit"] = true, Fruit = true })
			if not counts then return "Read failed" end
			local byRarity, unknown = {}, {}
			for _, r in ipairs(RARITY_ORDER) do byRarity[r] = {} end
			for name, n in pairs(counts) do
				local info = fruitInfo(name)
				if not info then
					unknown[shortFruitName(name)] = (unknown[shortFruitName(name)] or 0) + n
				elseif shownRarity[info.rarity] then
					local label = shortFruitName(info.name)
					byRarity[info.rarity][label] = (byRarity[info.rarity][label] or 0) + n
				end
			end
			local parts = {}
			local function addGroup(map)
				local list = {}
				for label, n in pairs(map) do list[#list + 1] = { label, n } end
				table.sort(list, function(x, y) return x[1] < y[1] end)
				for _, e in ipairs(list) do
					parts[#parts + 1] = e[2] > 1 and (e[1] .. " x" .. e[2]) or e[1]
				end
			end
			for _, r in ipairs(RARITY_ORDER) do addGroup(byRarity[r]) end
			addGroup(unknown)
			return joinLimited(parts, true)
		end

		local weaponListText
		do
		local WEAPON_RARITY = {
			Mythical  = { "Cursed Dual Katana", "Dark Blade", "Soul Guitar", "Dragonstorm" },
			Legendary = { "Tushita", "Yama", "Buddy Sword", "Canvander", "Hallow Scythe", "Spikey Trident", "True Triple Katana", "Dragon Trident" },
			Rare      = {},
			Uncommon  = {},
			Common    = {},
		}
		local weaponRarityByName = {}
		for rarity, list in pairs(WEAPON_RARITY) do
			for _, n in ipairs(list) do weaponRarityByName[n] = rarity end
		end
		local RARITY_BY_NUMBER = { [0] = "Common", [1] = "Uncommon", [2] = "Rare", [3] = "Legendary", [4] = "Mythical" }
		local function weaponRarity(name)
			local v = rarityByName[name]
			if type(v) == "number" then return RARITY_BY_NUMBER[v] end
			if type(v) == "string" then
				local low = string.lower(v)
				for _, r in ipairs(RARITY_ORDER) do
					if string.lower(r) == low then return r end
				end
			end
			return weaponRarityByName[name]
		end
		local warnedWeapons = {}
		weaponListText = function()
			local counts = backpackCounts("LoadSword", { Sword = true, Gun = true })
			if not counts then return "Read failed" end
			local byRarity, unknown = {}, {}
			for _, r in ipairs(RARITY_ORDER) do byRarity[r] = {} end
			for name, n in pairs(counts) do
				local r = weaponRarity(name)
				local group = r and byRarity[r] or unknown
				group[name] = (group[name] or 0) + n
				if not r and not warnedWeapons[name] then
					warnedWeapons[name] = true
					warn("[WindowUI] Weapon " .. tostring(name) .. " rarity unknown; listed last (add it to WEAPON_RARITY if needed)")
				end
			end
			local parts = {}
			local function addGroup(map)
				local list = {}
				for label, n in pairs(map) do list[#list + 1] = { label, n } end
				table.sort(list, function(x, y) return x[1] < y[1] end)
				for _, e in ipairs(list) do
					parts[#parts + 1] = e[2] > 1 and (e[1] .. " x" .. e[2]) or e[1]
				end
			end
			for _, r in ipairs(RARITY_ORDER) do addGroup(byRarity[r]) end
			addGroup(unknown)
			return joinLimited(parts, true)
		end
		end

		local function buildEmbed()
			local lv = getLevel()
			local fruitText = fruitListText()
			local weaponText = weaponListText()
			return H.embed("Player Profile", "Account Preview",
				"Name: ||" .. player.Name .. "||\nLevel: " .. (lv and tostring(lv) or "?") .. "\nMelee: " .. getMeleeText(),
				{ { name = "Inventory Weapons", value = "```" .. weaponText .. "```", inline = false },
				  { name = "Inventory Fruits", value = "```" .. fruitText .. "```", inline = false } },
				"Player Data")
		end

		local function sendNow(toastOk)
			local url = string.gsub(urlBox.Text, "%s+", "")
			local httpRequest = request or http_request or (syn and syn.request) or (http and http.request)
			if not httpRequest then
				showToast("Your executor does not support request; cannot send")
				return false
			end
			local payload = H.body(buildEmbed())
			local ok, res = pcall(httpRequest, {
				Url = url,
				Method = "POST",
				Headers = { ["Content-Type"] = "application/json" },
				Body = HttpService:JSONEncode(payload),
			})
			local code = ok and type(res) == "table" and (res.StatusCode or res.Status)
			if ok and (code == nil or (code >= 200 and code < 300)) then
				if toastOk then showToast("Webhook sent") end
				return true
			end
			showToast("Webhook send failed" .. (code and (" (" .. tostring(code) .. ")") or ""))
			warn("[WindowUI] webhook failed: " .. tostring(ok and code or res))
			return false
		end

		local gen = 0
		addToggle(wp, "Auto-send Webhook", false, function(state)
			gen += 1
			if not state then
				showToast("Auto-send Webhook disabled")
				return
			end
			local myGen = gen
			local function validUrl()
				return string.match(urlBox.Text, "^https?://%S+$") ~= nil
			end
			if not validUrl() then
				showToast("Enter the webhook URL above first")
			end
			task.spawn(function()
				local first, elapsed = true, 0
				while gen == myGen do
					if validUrl() and (first or elapsed >= intervalMin * 60) then
						sendNow(first)
						first, elapsed = false, 0
					end
					task.wait(1)
					elapsed += 1
				end
			end)
		end)

		do
			local RARITY_LABELS = { { "Mythical", "Mythical" }, { "Legendary", "Legendary" }, { "Rare", "Rare" }, { "Uncommon", "Uncommon" }, { "Common", "Common" } }
			local PICK_KEY = S.makeKey(wp, "Show Inventory Fruit Rarity")

			local dropBtn = Instance.new("TextButton")
			dropBtn.Size = UDim2.new(1, 0, 0, 36)
			dropBtn.BackgroundColor3 = INACTIVE_COLOR
			dropBtn.Font = Enum.Font.GothamMedium
			dropBtn.TextSize = 15
			dropBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
			dropBtn.TextTruncate = Enum.TextTruncate.AtEnd
			dropBtn.Parent = wp
			dropBtn.LayoutOrder = #wp:GetChildren()
			round(dropBtn, 18)
			glass(dropBtn, 0.45, 0.45, 0.78)
			liquidClick(dropBtn, 18)

			local optionsFrame = Instance.new("Frame")
			optionsFrame.Size = UDim2.new(1, 0, 0, 0)
			optionsFrame.AutomaticSize = Enum.AutomaticSize.Y
			optionsFrame.BackgroundTransparency = 1
			optionsFrame.Visible = false
			optionsFrame.Parent = wp
			optionsFrame.LayoutOrder = #wp:GetChildren()
			local optLayout = Instance.new("UIListLayout")
			optLayout.Padding = UDim.new(0, 6)
			optLayout.SortOrder = Enum.SortOrder.LayoutOrder
			optLayout.Parent = optionsFrame

			local optionButtons = {}
			local function refresh()
				local names = {}
				for _, r in ipairs(RARITY_LABELS) do
					local picked = shownRarity[r[2]] == true
					if picked then table.insert(names, r[1]) end
					local ob = optionButtons[r[2]]
					if ob then
						ob.Text = (picked and "✓  " or "      ") .. r[1]
						ob.BackgroundColor3 = picked and Color3.fromRGB(50, 160, 90) or INACTIVE_COLOR
					end
				end
				local label = #names == #RARITY_LABELS and "All" or (#names > 0 and table.concat(names, "、") or "Not Selected")
				dropBtn.Text = "Show Inventory Fruit Rarity:  " .. label .. (optionsFrame.Visible and "  ▲" or "  ▼")
			end
			local function savePick()
				local list = {}
				for _, r in ipairs(RARITY_LABELS) do
					if shownRarity[r[2]] then list[#list + 1] = r[2] end
				end
				S.set(PICK_KEY, list)
			end

			for idx, r in ipairs(RARITY_LABELS) do
				local ob = Instance.new("TextButton")
				ob.Size = UDim2.new(1, 0, 0, 32)
				ob.BackgroundColor3 = INACTIVE_COLOR
				ob.Font = Enum.Font.GothamMedium
				ob.TextSize = 14
				ob.TextColor3 = Color3.fromRGB(255, 255, 255)
				ob.LayoutOrder = idx
				ob.Parent = optionsFrame
				round(ob, 14)
				optionButtons[r[2]] = ob
				onClick(ob, function()
					shownRarity[r[2]] = (not shownRarity[r[2]]) or nil
					refresh()
					savePick()
				end)
			end
			onClick(dropBtn, function()
				optionsFrame.Visible = not optionsFrame.Visible
				refresh()
			end)
			refresh()

			S.rows[#S.rows + 1] = { key = PICK_KEY, apply = function(v)
				if type(v) ~= "table" then return end
				for _, r in ipairs(RARITY_LABELS) do shownRarity[r[2]] = nil end
				for _, name in ipairs(v) do shownRarity[name] = true end
				refresh()
			end }
		end

		local fruitPushOn = false
		local PUSH_RARITY = { Legendary = true, Mythical = true }
		local function postFruit(fruitName, rarity)
			local url = string.gsub(urlBox.Text, "%s+", "")
			if string.match(url, "^https?://%S+$") == nil then return end
			local httpRequest = request or http_request or (syn and syn.request) or (http and http.request)
			if not httpRequest then return end
			fruitName = string.gsub(tostring(fruitName), "%s*[Ff]ruit%s*$", "")
			local embed = H.embed("Fruit Storage", "Fruit Storage: " .. tostring(fruitName),
				"Name: ||" .. player.Name .. "||",
				{ { name = "Rarity", value = "```" .. tostring(rarity) .. "```", inline = true },
				  { name = "Fruit", value = "```" .. tostring(fruitName) .. "```", inline = true } },
				"Fruit Storage")
			local ok, res = pcall(httpRequest, {
				Url = url,
				Method = "POST",
				Headers = { ["Content-Type"] = "application/json" },
				Body = HttpService:JSONEncode(H.body(embed)),
			})
			local code = ok and type(res) == "table" and (res.StatusCode or res.Status)
			if not (ok and (code == nil or (code >= 200 and code < 300))) then
				warn("[WindowUI] fruit webhook failed: " .. tostring(ok and code or res))
			end
		end
		shared.WindowUI_fruitStored = function(fruitName, rarity)
			if fruitPushOn and PUSH_RARITY[rarity] then postFruit(fruitName, rarity) end
		end
		addToggle(wp, "Fruit Storage (Legendary/Mythical)", false, function(state)
			fruitPushOn = state
			if state then
				if string.match(urlBox.Text, "^https?://%S+$") == nil then
					showToast("Enter the webhook URL above first")
				else
					showToast("Enabled: send a webhook when storing Legendary/Mythical fruits")
				end
			else
				showToast("Fruit storage notifications disabled")
			end
		end)

		mentionBox = Instance.new("TextBox")
		mentionBox.Name = "WebhookMentionBox"
		mentionBox.Size = UDim2.new(1, 0, 0, 36)
		mentionBox.BackgroundColor3 = Color3.fromRGB(70, 70, 86)
		mentionBox.Font = Enum.Font.GothamMedium
		mentionBox.TextSize = 15
		mentionBox.TextColor3 = Color3.fromRGB(255, 255, 255)
		mentionBox.PlaceholderText = "Enter your Discord ID / everyone"
		mentionBox.PlaceholderColor3 = Color3.fromRGB(170, 170, 185)
		mentionBox.Text = ""
		mentionBox.ClearTextOnFocus = false
		mentionBox.TextXAlignment = Enum.TextXAlignment.Left
		mentionBox.TextTruncate = Enum.TextTruncate.AtEnd
		mentionBox.LayoutOrder = #wp:GetChildren()
		mentionBox.Parent = wp
		round(mentionBox, 18)
		local mentionPad = Instance.new("UIPadding")
		mentionPad.PaddingLeft = UDim.new(0, 14)
		mentionPad.PaddingRight = UDim.new(0, 14)
		mentionPad.Parent = mentionBox

		local mentionKey = S.makeKey(wp, "Mention Target")
		mentionBox.FocusLost:Connect(function()
			mentionBox.Text = string.gsub(mentionBox.Text, "^%s+", "")
			S.set(mentionKey, mentionBox.Text)
		end)
		S.rows[#S.rows + 1] = { key = mentionKey, apply = function(v)
			if type(v) == "string" then mentionBox.Text = v end
		end }

		addToggle(wp, "Enable Mentions", false, function(state)
			mentionOn = state
			if state then
				local raw = string.gsub(mentionBox.Text, "%s+", "")
				if raw == "" then
					showToast("Enter a Discord ID or 'everyone' above first")
				elseif not (string.match(raw, "^@?everyone$") or string.match(raw, "^@?here$") or string.match(raw, "^<?@?!?%d+>?$")) then
					showToast("Only Discord numeric IDs or 'everyone' are supported; usernames are not")
				else
					showToast("Mentions enabled")
				end
			else
				showToast("Mentions disabled")
			end
		end)
	end)()
end

showPage("Announcements")

addButton(settingsPage, "Clear Saved Settings", function()
	shared.WindowUI_save.clear()
	showToast("Saved settings cleared")
end)

shared.WindowUI_save.restore()

local OPEN_IMAGE_ID = 0
local OPEN_IMAGE_B64 = "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAUDBAQEAwUEBAQFBQUGBwwIBwcHBw8LCwkMEQ8SEhEPERETFhwXExQaFRERGCEYGh0dHx8fExciJCIeJBweHx7/2wBDAQUFBQcGBw4ICA4eFBEUHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh7/wAARCACgAKADASIAAhEBAxEB/8QAHAAAAgIDAQEAAAAAAAAAAAAABQYEBwIDCAEA/8QAPRAAAgEDAwIFAgQFAgQGAwAAAQIDBAURAAYhEjEHE0FRYSJxFDKBkSNCobHBCBUkUtHhFjNDcoLxNFNi/8QAGQEAAwEBAQAAAAAAAAAAAAAAAQIDBAAF/8QAIBEAAgIDAQADAQEAAAAAAAAAAAECEQMhMRITIkEEUf/aAAwDAQACEQMRAD8Am/6QLRan8NK6urLXQVLS3JwGmpo3ICoo/mBxpoD7fTeG8KtrFQtDbaGmplT/AG+MqJCryMR9OP5l0q/6aa1aPwYhCnEktwqGP7gaCVN8eKl37WyyFFa5SI3PoIUUf01Gb+zD+CFZKajuKh1pKUOSWyYV55+2jM1sp0iHXQUX0H/9K/8ATSTtOumhnFIGAPUekn5Gmq5XjyqNWSdZlyEYDuTqM96MbWwOtltlJTSeXTw1EsYLFpEHSo+2NfWK20Vwp1qJaGmWMPkSeUvGo8MlNPV/gpq+Omg6v4s8rlUdzzgtjhRqXUwwwp5aX6zfhkGcxVfVj/2qoyToqzkmzbuJLJBa3giipUbBJIiUMx9PTTPctpV9o2vtjFRRxydTF40gjyjvluokjL4UgfBHzpGiqtlqvkul4udW5H8VGWGNSDnAUgsR99E7puC53fc34+tkMKqo8mNjlBGDjCe2PXXO0jRhx72EfFGxC4WWAUFHC7RD6mWBfMdvViQO2vvA/wAVqLZXlWDc+2bVX2ZOr+KLfG1TGxOc5YfWM+n7afLAY7la2h4EsajqX39j9johLZdsb/t1Pt++Uy0lxgcJTVtOArgZ5Rj6jHvpcGZJeJGrJB9RP8R7bsLxS8IZrrteS10k9taWskmSiWOSPpRmaNlABGRgDPGudlqaKu8JqGkWjplqaS4lJJPKXrZWUlcnGdMfiZtndnhdPdbRbrhUnb1wYUslSFCrUkp1GMjvwOONV3ZZisFZREnpmQOo/wD7Tkf0yNehCOtGZs6AsW9bfuzYk+2Kfa9tpdy0sEcltlp6ONjUtFjK4K56ioPHIPOhe/K2PduxFs952DPZb1SN5lPVUdt6Y5WxyrKFBGf1509eGu+/DW47VsNpuzQ2+9UkMapV/hfLMUy8BhIB++eNWDdKDfNUHn2/u+3hXH0x1dEsg+6up5H6aJxxZtmzClhqL3cKEeVREhYpIwOqQdwQfbWNDJFdLwlxudPRfWriCnMQCJjHTnHoeeffVreKNsv+2NxQVW86q13eG6vmrgpR0BlXAYlRjpOOx9ca1+MXhpZNmNadx2A1T2WvUCX6gxQkdQAJ9CP6jROQC2clqpJrvt+ehoZaR5POjaeNR1QsMSAORwV4I+2sqGrtu1rZXW9JrfK8LpcLLWNTJKJsnDRNweCOMHQrcNt3jtw0i1kcE0NZD51PEzpLKsRGQWCnK8aCRVcdNMDXWGnZuGCt1IMfb20vlhseFa9+IG52uO1NtUlvmlpFpqtoYk8nOMFiWXC/pzxprvfgNT2vwzr769bFVXejCzPGsapCI/5wCRktzx27aW9s+Je4YoBRWHb1PhPpVIVYhfnA4/fTFbrB4jeIFfHHuG5i3W/PUyyP0xoPiNe5+TruHdIXgVdVi8MIIVbPl1U4OPQkg4/bS5uuZ/8AYt9QoQC1cJVOPRolP+NL3gdezBHc7O7fSxWojGfUfS3+NGb7Oktw3JR9QH4ikp6hV98Aof8AGs01U2Nf1Es4jsUlSrKZZlRF9wMdTEfsBn51qpKh4Ld5jvl2OVB9PnQ66SDMVHExMcK9K/Omjw/stLcpKia4MBFFHnB4A9zqcn5VkIw9yoV6m5TVZiibLkDCxoOT99fLba6ulCuTTR4B6fy49vvp6obTbYL7M9qSSoLHCSrH9CD7n10SW0+WA9WufryWJz0jUHn/AMNkf50hVorJDbKdK5xUKodQWzyPn41dvhNs+37soqy0VaidZYTUUtYMeZTyDgD5BB0r0tHH0YqZqNbZIv8AEdz+Xnv/AI09+AN1stt3XVWWiqJKeecdVMJeUlTJz0H05HbRUpTHpRQM3ElR4cvT01Wkb3KYMkKDLBoVI+o/Izgam2+z3FNySyTpNGHlDROy4JHodXzfLZt2vr6C43qjpJqu3EmCWUAgZx3B9jgjTFWWilro43lhikxgq+OdF401oCm10oXxC2vDuSjtTbhpp5xQRtLEImJ6wWxI3T6uB0nHquccjVN7h8JrjWbqeWyz0aUbeXKrK4AMbEBXT0ZS2Fz6E4ONdlXmnpUh8hUVenlT7HVWXO3mmElLboI2Us88CdQBiJYebGPZSyo4HudbcMnSTM81bsp7wK2Xbay5XO67igEtHbpTAIZOELjli3wB6ac7P4gbDu98j2zZ7fdrRT1UvkQ1dNOfKDE4BMRJ+nP20v8Ah7tfdk14rqWKpa3W6eTqqElUv5pY9IdVHoTkdXbJwdLldsi8WTeLXGJ2pYomWWKSnCj6GJC49BnpOq2IWXfvBG+V9JXK9qtk9c3MFwhuMg6sHjqjbI5++iFfZ6yt8F7nsq8iI7hslLlqcN1M6r9Ubr7grx+mqzrqjxGraqX8LuS409GT/Di/GOcD5I02eDNDW7e3DU7ivEtfe7i1O0EECqzdXV/zOx/7DQ9INAzw6p/Ee/bcgrKWDb81ro0MCVVypo5HRF4KHgsQPnSz4r7WuFNeLdG9yslXLVr1pTW4MBCCAc4PIU9wNWNt/wAKt7Jcf9zpbu9imnneeRKeYlY+pshQo4OPXOn6t8LIbldFvdyr3q7u0KwyTeSEVgFxkKPUj10HNBorDZtsorLt9aOTdNsoIc9UkgowJmJ9y54Pp20K3feNqQW6rpaa4XK81k0RSKSSVvLQn+bAwP6at6o8MLlDSSRW2qUfThVliDqPnnnVep/p83ExkY3OBGJJXrjPJ+cdtBST6GjmGqgrtm77koy/TNRVXlkngPGT/YqdGN419RS7sonjkPlyRNGGH80bc406eOW3lvpN2pYwLnTL0TIv/rIO36j0/bVMpW1VZJQ0U8xxDKERyPqQEjj9NI37VgarROlYpWLMvbqwc6eLdhbFHSRsrNWN11Eo7AAghF+Pc+uli70Js24J6Ori8+ItmM44dT2I0cnnlNNTqlMsKRjCIg4x/k6zZn9RsMakPluV4qZekKwA46eOfnWd3lFVRoq44X7EaiWSqeS3xu5PmBsHntqRTxNNNxCXIOT+vrrzV2z0fwk2e0pV0qU9VQLWU02MxlirA57gj110z4X7B23t22U8lJRv+JaNTmdw7oADhQcDA5P76rDwhpqKS4IhRgVOVV16s6vSKto5YBHBURl1bpOTjpzrXhkQyrYI3JYWu7Ga316U8sKt1LLH1Kx+OeNMu26kyWqliI+pYlUnPcgc61SRxqo6FKoR9TnsB8awNUCyQ0v0gDAIHJ/6a0W3wm5fWmRN/t+Gsk1Q+B5eHLBOrAB9vX7ao+K/2ye4irqE6W62MtdApTqp5SEFTHjkFGChlIPGuj4aLz6R1qVEodcFW5B+Nc3eLVDSeHu76INbZKuy1UstVAEk6ZFR8edB7FeoBsHtrRj0jNNhGs3AbOsUtfT+Uaxv4y065MakESeSB2afpUhew5Y62xK26FlgLQ5eRJ62SH8ilF6YaSH3jiUnqYd3J1WW6t7Wq87ZeGgWf/dyqglwF+pmZpWBzwMCOMDv0r86e/8AT7ZprVt6SqriktbWsMFZw4ijH5VGCQO5JGnk6QINNjlYtlUCOvmOzcds6baawUsChKYgH0GdCHWNGYmuKzI4bIGD9ueNEKGpqnp2Kyw+eG7dWRzrM8qTpl1ELRU9TCAp6se+paNKoz0nI9RqDSSV5jHVVqj+qdIdf01PWoUIcN1sv8pGCdE4kQVv8rgA++pSyE8kA5+dDo6ymkHKr7HIwdb0qKUDAIH/AMtFMBxX4gyyRs80LFXXt8j2OkDZm3YL9f5LrUrAsMbZaFXIbrHIPbtp98TkankmXBPdQB76ryyUtXSVUtXT3BqSWCFmPUoKuPZgfTQjwD6GvFVmirKF5Lc7Usanza3H5STwvGp1FQips8ElPCSq8l2OS3zpBrp907sncCRq2ClIbphHTGD9vU6L2HcVfaJae11QKq7kSI4wV9tJkxtx0NCSi7HawxmMSU7jLBsHH20/7Iskt0r0pAki5H0uF/voVZLZDM9NW5UCQKzfBPpq+Nvz2y30cZgijV1A5GMn315/wSm6Zr+VRWiXsraFNY51mlHVM2cfB030/wDt4IbyIQ2e5UcHSvXX5aUxzlv4D55z2Okree7qm016VlJIs9K6fxYg3IPo4/r99bMWFRVIyzyW7Y/7p3HR0oeKSqjj6RnpJwcfb20P2Ru6z3iua2wVn/HgFo1J4kA9B86563vvq13moV5S/V5YKNGfQ+hHcf8AbS3ZrotDfaG4W81MUlNOsqOJCexyP3/sdaEkkZZZdndNDWfwnDHOBwfbVY/6nLD/AL54XVVfAnVV2lxWQsB9QUcSD9V5/TSFbvG69tcGeano/IYt1R9OMZPodW3tbcFo3zta5UMEn1S07xTQsR1r1KRn5HPfTKSD6UlRwzURLMvnUuQ+Msnv8jRfw+3bctt3yKpp6hxHG4aSEn6JADyCNCWhalneEkgwu0ZP2JH+NbJmWoibqiV+lchsc/vp3sjHTOjfD7xGtO8721vqLZLRSTS/wgrh1Zucc8Edu2rPi2ysU5q6Bmpqhz9R6j0t9wdcj+GlT+AraatXPmCqjzjvjI7HXZirNIAwGQeRls6zZMS9GvFNtUyVTU0iIBM8XmD1U99bjSRtyzAH41FSKo7FYlHuQdbVp6gjiSIf/E6ZDmT2vqbqSUBvcEa8e0lsZkGR7azWlrCMLIh+x1Au1NU06fiqiXoiX6XKk+vAPHbRRxyxv6DzNxSRqmUB6jpbvlgjqKVjFCDKVPQOwJx2PxqwNzUyS3mqnjXgt08+uNDxSSDBK/00t1s6indi269WC4ztXSTUlLjLKq9SyN29PbQTfua/drVFLDMUYKDK6lVYj1HsNX5JTRupWWJSPkaUt+UFGLWqLAfqfGRoLJuxZqkLNi3hJSR1dNJP056XiGeMg9v1GnW0+I8tRbXopJWiqF/8mQnAPwfY6QKehtkBLPDGrMCAzc84476xjgpY5RLEwcHh0k5APrnGjZnc2iyYvE+5tSNBVrF+XDhs8n3B9NCLxuJa+iTzJZQEfshycZ9D7aTJpacACIU3mc8kZI+2dfUbVI7ygr2wD6e2mQjm30m1FTT01M6xU0eQCnXI+Wzn9tSLfK0cKxjpye7dznQ1IY6mrSMxuVH1OWGOR8aZdvWtqioVQDgnA4766WkIFLfQyPCryL9AHV20++GG3t70G46C90dFWUsBnUO7ABPLP5g2e641aHhTsu1xWhKmtooqioIBy4z0e2NWjEkENIIukAEcAdtSvZaGG9s4g8QNpV1p3JeaaSJjGtZIUmPZ1LEgj3yDpcmpDSWxnkODLlEHqfnXbG6tj2nc7/8AGREOP514/wDvVO7h8Io5r+Kacyx06OCkqeq+wzq0JpjPE0IPhPtqa83KjoRE3lBvOqH6fyqOefv211IjVgVRG0YAGACuONBtjbWtu1qB4qPzHachpJJMZOOwx8aaGeGMfWf2GdK3bK44+UQhLdgfpjhb9Tr0VV4B5olbHs+tZvFGLgKRXjOVyr9XBPt99bobqgqBFMhjLcrznI9Trkihmtdcs5NBICPZtYVlyq/IZJ7dOysMEc86nwXKnaRE/iAvnHUuBqaZ4unAXRSA0UfU2OH65po3lcksR3PydD66yp5fmISgxnB09V9taeDrZ3iAmD4Ucuq9gfYaC7loVrqWOpjkMXTysTjpyfTOsqk29lGlRXdzhEErReYGkGMjHbPbSR4gVK09JFDKQshJbp9fbVhrbpBJJU1isJjISPqz+p1U296Cat3dWS3EkU0LBIUJ/OuBz9tUIZXoSqyd6uQQ0UEkzj/k50WtlnvKBZRLT05/m6mLBh7H0OiQraSkiEUEcUfUOBwB99Y/jxP9Kku3oRznRsysfPBvw429urcz094hM8cNP+IkCsVVz1ABeOca6Gt/hPsWljEcO2LWi9OP/JBOPuedc0eDe8Y9tb/pDWSFKWpBp5s+nUcg/uB++uoK3eNCYClPOjSHgDOqJ0WxxTQj7x8A7HPM1x29K1vqADmnf64nz6ccrquZ9g75t1Uaa32CqllBHSygFDg985xq4f8AxjUtXCFmOQR1dJ5OnOw7gjkRTUSqi+2OTrvSYzwpg3w4j3PDbI6a82KSkkwM9MquP6HRq51rUtcsM4Zc9sqcY0ehuVPI4MA/U8aj3aeKqCxdPW2e+O2hKCY6tA+tu0VJFCVIHmuBnOt8dVbayLEpR2xzk9tAbxaaKtfyKumEqEAgcjpPuPY60UO2oaZi0NTKGOB1OAxA+50qVDBOeipx/EpCJQTjpyeNYLBWtgLTov31MpIvJQKCTj1OpGcnJOmOFXclLdJIIqZbeJHdiVKN04I9yNQbhSX6gjpjJMsgGVL92ORgKeO/zp36l9WGvSyEYOCDp1IZNoUlorlNU+TX10WEYEYjICsOe/66NwUlTKoIrw3/ALcEf30QkSKUqXVWKnqXI7HWqSjKxuafAkcYLflPf411nMh3KKZKdWp8GXqXhlzn3GlTdFJUTP58gYwoSBnAK/Yf9dPsiBo8H09dKW6HZpHT0H9dTkkciu7ovVlkJOODnVE+IcstXfpkXqLByFAPf01edzLwVLL3DHjVIb6rqehvdWYSjTNKRxz0D2GkRHLwX4bSkQ82uOSOejPb7/OtVyvVPTQCOjhVGHJ6T661NTVlzfzJ5Xij7hQPqP8AgakC1W2GIh6fz5CMqCxYn9vTR1ZnANNcZKutUspOT3HproDwnrmr4Y0lYyyLkkuewx66qWK3UNWXp6ZDGVHLx9gfb509+FVTTWKrl/HVAqKeSJkIVcN9xk40ZyTK4ppXZZNoUy1rKqkTMfqLD83PI++ne3U5iq4ofqVXTqU5/ppfte7Nr1EsQCSO4I+spjt740+vV2qSjWrDqvUAUbPZdC0XUk+Bu2U+BHmTjGjS0ir0n2+NKdFcQwQh1SNcEFjjPtqJuzxT21YJBA87VtTgFoqYhun7t2H20VJAk6GC9UBlbqjkZSPY40NSSti4B6gPVuc6F2HxCsu4KeeVDJSvEMmKQglh8Y76IU1SawCSNeiM+p76awJ3wkR1lWVA8tCftras1YeTTqR99Saekk8lWL8fOt88bQ9J4IOuHIsb1B706D7trcvm4+pEH669BzydZjnROPlGdbljXH/fWsLkjGc63L20TjTJxHnPB0lbokAmIzp1qGHT0j0GkfdsfQ5JOSedJI5CRdQJWOO47HXN9VTCKvrLhcAzFZ3VEPc4YgnXQt0m8qVixAABPOqe34YpLuzQojs+GAQcE+p/fSInlWhKqZLtWygRqlLF+bLHAVfcjUu1r+Kiamoi4hD4qKpuWcj0Ht/YaibhnZ6iGy0sgaolYeZJ8+p+wGdErfBFTQGOlbCBSuM4z8nRfDMwzTUtPTxFIQIEVSeCf3++o6hfPjqPOBUDACjGPnUZaqWNXTqMnPSoHOdSSVkYMqhcYBX241NWKG4K8CRVQkdOM9P+dfXLc9fB0061VQueyo5/sNLEdQYq106sZyQT6Z15HVGCpSUKSQxXPzoo7aGq33u7XaN/xFdOYR9KxmRsYHcn9dRm6vOdOQ+D059dR4qxAnRGQhIIIA4bUepr1SVJAQ7KcYB06Otjnsir/A3elknnCRO3Q3yD3z9tdKUcUlJSo3HlgDJ/zrkhqkYR1c9x04P5fXXV1mmqdz+E9NU0fFXUUXSCxx9YHTnI+RpqsthlWgjU35Ulhoqc9byDq6vQDUa7bnWliaepUpEqgKuMsSO5+2q021bqzaVvN53Rd2mkiT/8WGQnIHoue7H9BqTtzdduv1yN0gPXTs+Fgk/9Ef8AKf76Z/VGy1Vfo/W2+T3KMS09O0cJGVeRSC32GmWiYOnTID5mASPTWu0LA9GpRQVPI1KrHipVjY/SznpUe50BKPnUK+AdZDUaEMqAMxY+51vUnHbOijiHVSKoI6hkckZ1X26rrCK2OIlneR+gBeekj3/pojuMyU8RmNU5jcMZFUnqx6dIH99JdROgQXIzMVb62VQPbGSTz6c6Eh3GgLuxA0LZ/mONVTuwtQTSVcpBCphCOOdWnuGcVFEJKSPzznPDYA+51S3iFUVMlTDQlQHmyCRzjJ1NEcvBWsOZaqrvVUF6cMidXp740TssyVMeVJIAz++tF/SOg25+GjAwRjPz660UCPS2KnkiLNmIMWHzoyV7MpMmr46eoYqWznuPTUmKoIieZXBDAlcHvpZkMckxJJ+odz2GiDVUMVrEMf1OGJDew0KAQqu5zvXK5PGRn5I0Yp62BqVgT/FDDHHfSxVSpI6uAAwI4Gt6SqrKxwRpqOGSKtIHOSpORzyo16OkhemQq59+w1E5NIvQGyeM9uNahO4QI6FWHv7a5IAWgmqAyZV8dh7HXUvgRu+G2eENVJXVEY/AVbIgY8kEBgB+udco26rd3EHOB+UDudGbtU1lPZoESocIJyXjDEDqxwSPfjTIaDplh7ivqS11TWkyH8VUNIEdshFz2HsNLNlu62m4XBYnPkTcgZ7HuCNK1NPVzRl5HPljvn11uiZkqVkHIY4OdVUVLTKKT9WdL+CfiKlwRLPXSDzUTKPnPUPb76uWV1nhRioODlSRrj7wgW6He1ugtlNJIGnAlIjzhP5uew412C3SqBV9NJKPl0aE7NWD7a2qPpHprwH41mO2ikErC6SAWorRXc1LRnJVgCSoAygzzjGky6XM1CJHQ/zsT1FBgKPQjuNOkFA9XWzzvFHDBGOkCJelg2eQW9RoFNt38LcjMjjyOhsA/mBIx39fXSyH9L8FiSoi/CMA6rk8np+kH2Gqs8Ubf5MsNzhJby34B1cs1tRS80bHIQKA4BHHZvg6RfEOkQ2WonkEZjiRpG45x/8AepJ7JTVopO+NNUU3ms3WhUEADjUmxSyf7c9ukGehSVb4PoNaKe4UsyeRLmMHjB5U/Y+mnvZWyam528XOM+VGT0p1r9TD1OmlpbM3lvhX89O3m9AGDnGMdtYSwshMT8AnTluqy1NnqDLJTkODgEDhhpUn86VpFwOphnnRixXFroKqqcx4ZTwfXWAJHTnnUt0606GXHpjOt1jommqw0yMYoz9RGicH7VDJU0qP5YQYGernI1LudvadFkVAvTjv/bXtE1Q1R+HhgIhHII7DVgbVsVP0rV18UlQVGVjJwM+51Nugxg5PQhWfbl1qJg9BQzSkd3C/SvznRO5W1qaBaWrAkm6uogdidWel9p6SkeOWONIDnCBcD9MaTb5V09wkEsMRHScfpp4sv8KQo1FFKEHoAeFB4Gj2zttVG4bjT2qmBEkrcyYyEHqx+Bo1Ydp3C+TRxQeXCp/M8pwB8/Or88Nto23bFC6U38aokx5s7Lgt8D2Gq+hfj2MW07RRWO0UtBTRIPIiWMyBQGcgcsT7nR1fhjqHEQW6VQn2IPfU6JQOMNpXsvVGaqf+bWwAgc516vSBnXzShV4zn0GikBn/2Q=="

local function decodeBase64(data)
	local chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
	local lookup = {}
	for i = 1, #chars do
		lookup[chars:byte(i)] = i - 1
	end
	local out, buffer, bits = {}, 0, 0
	for i = 1, #data do
		local v = lookup[data:byte(i)]
		if v then
			buffer = bit32.bor(bit32.lshift(buffer, 6), v)
			bits += 6
			if bits >= 8 then
				bits -= 8
				out[#out + 1] = string.char(bit32.band(bit32.rshift(buffer, bits), 255))
				buffer = bit32.band(buffer, bit32.lshift(1, bits) - 1)
			end
		end
	end
	return table.concat(out)
end

local function loadEmbeddedImage()
	local ok, asset = pcall(function()
		local iconPath = shared.WindowUI_path("WindowUI_open_icon2.jpg")
		writefile(iconPath, decodeBase64(OPEN_IMAGE_B64))
		return getcustomasset(iconPath)
	end)
	if ok and type(asset) == "string" and asset ~= "" then
		return asset
	end
	return nil
end

local openImageSource = loadEmbeddedImage()
	or (OPEN_IMAGE_ID ~= 0 and ("rbxassetid://" .. OPEN_IMAGE_ID))
	or ""

local openBtn = Instance.new("ImageButton")
openBtn.Name = "OpenButton"
openBtn.Size = UDim2.new(0, 64, 0, 64)
openBtn.Position = UDim2.new(0, 20, 0.5, -32)
openBtn.BackgroundColor3 = Color3.fromRGB(60, 120, 220)
openBtn.BackgroundTransparency = 0.3
openBtn.Image = openImageSource
openBtn.ScaleType = Enum.ScaleType.Crop
openBtn.AutoButtonColor = false
openBtn.Visible = false
openBtn.Parent = gui
round(openBtn, 32)

local openEdge = Instance.new("UIStroke")
openEdge.Name = "GlassEdge"
openEdge.Color = Color3.fromRGB(255, 255, 255)
openEdge.Thickness = 2
openEdge.Transparency = 0.35
openEdge.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
openEdge.Parent = openBtn

liquidClick(openBtn, 32)

task.spawn(function()
	if openImageSource == "" then
		warn("[WindowUI] No picture: this executor has no writefile/getcustomasset, and OPEN_IMAGE_ID is 0.")
		return
	end
	local startTime = os.clock()
	while not openBtn.IsLoaded and os.clock() - startTime < 10 do
		task.wait(0.2)
	end
	if not openBtn.IsLoaded then
		warn("[WindowUI] The picture did not load. If you use OPEN_IMAGE_ID, check the ID and that the image is approved.")
	end
end)

local minimized = false
local maximized = false
local fullSize = FULL_SIZE
local normalPosition = main.Position
local tweenInfo = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local sizeTween = TweenInfo.new(0.2, Enum.EasingStyle.Quart, Enum.EasingDirection.Out)
local normalSize = FULL_SIZE
local customSize = false

local MIN_W, MIN_H = 300, 200

local resizeHandle = Instance.new("TextButton")
resizeHandle.Name = "ResizeHandle"
resizeHandle.AnchorPoint = Vector2.new(1, 1)
resizeHandle.Size = UDim2.fromOffset(28, 28)
resizeHandle.Position = UDim2.new(1, -2, 1, -2)
resizeHandle.BackgroundTransparency = 1
resizeHandle.Text = ""
resizeHandle.AutoButtonColor = false
resizeHandle.ZIndex = 102
resizeHandle.Parent = main
shared.WindowUI_resizeHandle = resizeHandle

for _, grip in ipairs({ { 9, 8 }, { 15, 14 }, { 21, 20 } }) do
	local line = Instance.new("Frame")
	line.AnchorPoint = Vector2.new(0.5, 0.5)
	line.Position = UDim2.new(1, -grip[1], 1, -grip[1])
	line.Size = UDim2.fromOffset(grip[2], 2)
	line.Rotation = -45
	line.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	line.BackgroundTransparency = 0.35
	line.BorderSizePixel = 0
	line.Active = false
	line.ZIndex = 103
	line.Parent = resizeHandle
	round(line, 1)
end

local function updateHandle()
	resizeHandle.Visible = not minimized and not maximized
end

local resizing = false
local rStart, rStartSize, rStartPos, rMaxW, rMaxH

resizeHandle.InputBegan:Connect(function(input)
	if input.UserInputType ~= Enum.UserInputType.MouseButton1
		and input.UserInputType ~= Enum.UserInputType.Touch then
		return
	end
	if minimized or maximized then return end

	resizing = true
	rStart = input.Position
	rStartSize = main.AbsoluteSize
	rStartPos = main.Position
	rMaxW = math.max(MIN_W, gui.AbsoluteSize.X - main.AbsolutePosition.X - 10)
	rMaxH = math.max(MIN_H, gui.AbsoluteSize.Y - main.AbsolutePosition.Y - 10)

	input.Changed:Connect(function()
		if input.UserInputState == Enum.UserInputState.End then
			resizing = false
		end
	end)
end)

UserInputService.InputChanged:Connect(function(input)
	if not resizing then return end
	if input.UserInputType ~= Enum.UserInputType.MouseMovement
		and input.UserInputType ~= Enum.UserInputType.Touch then
		return
	end

	local delta = input.Position - rStart
	local w = math.clamp(rStartSize.X + delta.X, MIN_W, rMaxW)
	local h = math.clamp(rStartSize.Y + delta.Y, MIN_H, rMaxH)

	customSize = true
	sizeLimit.MaxSize = Vector2.new(math.huge, math.huge)
	fullSize = UDim2.fromOffset(w, h)
	main.Size = fullSize
	main.Position = UDim2.new(
		rStartPos.X.Scale, rStartPos.X.Offset + (w - rStartSize.X) / 2,
		rStartPos.Y.Scale, rStartPos.Y.Offset
	)
end)

local function currentMinSize()
	return UDim2.new(fullSize.X.Scale, fullSize.X.Offset, 0, TITLE_HEIGHT + 12)
end

local function setMinimized(state)
	minimized = state
	updateHandle()
	if minimized then
		content.Visible = false
		minimizeBtn.Text = "+"
		TweenService:Create(main, tweenInfo, { Size = currentMinSize() }):Play()
	else
		minimizeBtn.Text = "-"
		TweenService:Create(main, tweenInfo, { Size = fullSize }):Play()
		task.delay(0.12, function()
			if not minimized then content.Visible = true end
		end)
	end
end

minimizeBtn.MouseButton1Click:Connect(function()
	setMinimized(not minimized)
end)

maximizeBtn.MouseButton1Click:Connect(function()
	maximized = not maximized
	updateHandle()
	if maximized then
		normalPosition = main.Position
		normalSize = fullSize
		fullSize = MAX_SIZE
		sizeLimit.MaxSize = Vector2.new(math.huge, math.huge)
		maximizeBtn.Text = "Restore"
		TweenService:Create(main, sizeTween, { Size = minimized and currentMinSize() or fullSize, Position = MAX_POSITION }):Play()
	else
		fullSize = normalSize
		maximizeBtn.Text = "Expand"
		local t = TweenService:Create(main, sizeTween, { Size = minimized and currentMinSize() or fullSize, Position = normalPosition })
		t:Play()
		t.Completed:Connect(function()
			if not maximized and not customSize then
				sizeLimit.MaxSize = Vector2.new(800, 600)
			end
		end)
	end
end)

closeBtn.MouseButton1Click:Connect(function()
	local t = TweenService:Create(mainScale, TweenInfo.new(0.1, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Scale = 0.85 })
	t:Play()
	t.Completed:Wait()
	main.Visible = false
	windowShown = false
	mainScale.Scale = 1
	openBtn.Visible = true
end)

openBtn.MouseButton1Click:Connect(function()
	openBtn.Visible = false
	mainScale.Scale = 0.85
	main.Visible = true
	windowShown = true
	TweenService:Create(mainScale, TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Scale = 1 }):Play()
end)

local function makeDraggable(handle, target)
	local dragging = false
	local dragStart, startPos

	handle.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			dragStart = input.Position
			startPos = target.Position
			input.Changed:Connect(function()
				if input.UserInputState == Enum.UserInputState.End then
					dragging = false
				end
			end)
		end
	end)

	UserInputService.InputChanged:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement
			or input.UserInputType == Enum.UserInputType.Touch) then
			local delta = input.Position - dragStart
			target.Position = UDim2.new(
				startPos.X.Scale, startPos.X.Offset + delta.X,
				startPos.Y.Scale, startPos.Y.Offset + delta.Y
			)
		end
	end)
end

makeDraggable(titleBar, main)
makeDraggable(openBtn, openBtn)


-- Liquid Glass visibility handoff.
-- Only hide the legacy shell after confirming that the Liquid Glass window and
-- its tab pages were created and parented successfully. Otherwise keep the
-- original UI visible as a safe fallback instead of leaving the user with no UI.
local liquidGlassReady = false
pcall(function()
    liquidGlassReady =
        sharedWindow ~= nil
        and sharedWindow.ScreenGui ~= nil
        and sharedWindow.ScreenGui.Parent ~= nil
        and type(sharedWindow.Tabs) == "table"
        and #sharedWindow.Tabs > 0

    if liquidGlassReady then
        for _, entry in pairs(tabs) do
            if not entry.windTab or not entry.windTab.UIElements
                or not entry.windTab.UIElements.Container
                or entry.page.Parent ~= entry.windTab.UIElements.Container then
                liquidGlassReady = false
                break
            end
        end
    end
end)

if liquidGlassReady then
    pcall(function()
        main.Visible = false
        content.Visible = false
    end)
else
    warn("[VertsHub] Liquid Glass UI did not initialize completely; showing the original UI as fallback.")
    pcall(function()
        main.Visible = true
        content.Visible = true
        main.Position = UDim2.new(0.5, -FULL_SIZE.X.Offset / 2, 0.5, -FULL_SIZE.Y.Offset / 2)
        main.Size = FULL_SIZE
    end)
end
