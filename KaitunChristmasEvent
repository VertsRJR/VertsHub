local SRC = [====[
local genv = (getgenv and getgenv()) or _G
if genv.NishXmas and genv.NishXmas.Stop then pcall(genv.NishXmas.Stop) end
if not game:IsLoaded() then game.Loaded:Wait() end
local Players = game:GetService("Players")
while not Players.LocalPlayer do task.wait() end
local CURRENT_SEA = ({ [2753915549] = 1, [85211729168715] = 1, [4442272183] = 2, [79091703265657] = 2, [7449423635] = 3, [100117331123089] = 3 })[game.PlaceId]
if not CURRENT_SEA then return end
local C0 = type(genv.XmasConfig) == "table" and genv.XmasConfig or nil
pcall(function() if not C0 then C0 = game:GetService("HttpService"):JSONDecode(readfile("Nish/Xmas.json")) end end)
if type(C0) ~= "table" then C0 = {} end
local Cfg = { On = C0.On ~= false, Team = C0.Team == "Pirates" and "Pirates" or "Marines", Weapon = C0.Weapon == "Sword" and "Sword" or "Melee", Speed = math.clamp(tonumber(C0.Speed) or 350, 50, 350), Deliver = C0.Deliver ~= false, Boxes = C0.Boxes ~= false, Krampus = C0.Krampus ~= false, CallKr = C0.CallKr ~= false, Swap = C0.Swap ~= false, SwapTurn = C0.SwapTurn == true, Dodge = C0.Dodge ~= false, WindAt = type(C0.WindAt) == "table" and C0.WindAt or nil,
	Hook = type(C0.Hook) == "string" and C0.Hook or "", HookOn = C0.HookOn ~= false, Hourly = C0.Hourly ~= false, GiftDo = C0.GiftDo == "Store" and "Store" or "Open", HourDone = type(C0.HourDone) == "string" and C0.HourDone or "", RollEnds = type(C0.RollEnds) == "table" and C0.RollEnds or {}, HookPic = type(C0.HookPic) == "string" and C0.HookPic or "", Boost = C0.Boost == true, KingLate = C0.KingLate == true, HomeAt = type(C0.HomeAt) == "table" and C0.HomeAt or {}, Roll = C0.Roll == true, RollKind = C0.RollKind == "Normal" and "Normal" or "Xmas" }
local TweenLib = (function()
	local M = {}

	local Players           = game:GetService("Players")
	local RS                = game:GetService("ReplicatedStorage")
	local RunService        = game:GetService("RunService")
	local CollectionService = game:GetService("CollectionService")

	local LP = Players.LocalPlayer
	local alive = true

	M.NormalMax = 200
	M.FastMin, M.FastMax = 200, 350
	M.MaxSpeed = M.FastMax
	M.NormalSpeed = 200
	M.FastSpeed = 350
	M.Fast = false
	M.Speed = M.NormalSpeed

	M.FastSafe = 200
	local FAST = { Accel = 36, RollbackSec = 5, RollbackDist = 8, Floor = 120, StepMax = 18 }
	local fastRollbackUntil = 0

	local RegisterAttack, RegisterHit, CombatUtil
	local attackOK = false
	M.AttackStatus = "加载中"

	task.spawn(function()
		for n = 1, 60 do
		local okUtil, util = pcall(function() return require(RS:WaitForChild("Modules", 15):WaitForChild("CombatUtil", 15)) end)
		if okUtil then CombatUtil = util end
		local mods = RS:FindFirstChild("Modules")
		local net = mods and mods:WaitForChild("Net", 15)
		RegisterAttack = net and net:WaitForChild("RE/RegisterAttack", 15)
		local okHit, hit = pcall(function() return require(net):RemoteEvent("RegisterHit", true) end)
		if not (okHit and hit) then
			okHit, hit = pcall(function() return require(RS.Mouse):RemoteEvent("RegisterHit", true) end)
		end
		RegisterHit = okHit and hit or nil
		attackOK = CombatUtil ~= nil and RegisterAttack ~= nil and RegisterHit ~= nil
		M.AttackStatus = attackOK and "已加载"
			or ("没加载到:" .. (CombatUtil and "" or "CombatUtil ") .. (RegisterAttack and "" or "RE/RegisterAttack ") .. (RegisterHit and "" or "RegisterHit"))
		if attackOK or n == 1 then print("[Attack] 无动画攻击 " .. M.AttackStatus) end
		if attackOK then break end
		task.wait(3)
		end
	end)

	local HITTABLE = {
		RightUpperArm=true, RightLowerArm=true, RightHand=true,
		RightUpperLeg=true, RightLowerLeg=true, RightFoot=true,
		LeftUpperArm=true,  LeftLowerArm=true,  LeftHand=true,
		LeftUpperLeg=true,  LeftLowerLeg=true,  LeftFoot=true,
		UpperTorso=true,    LowerTorso=true,    Head=true,
	}

	local function getChar()
		return LP.Character
	end

	local function getHRP()
		local c = getChar()
		return c and c:FindFirstChild("HumanoidRootPart")
	end

	local function bladeHits(radius, includePlayers)
		local hrp = getHRP()
		if not hrp then return {} end
		local out = {}
		local function scan(container)
			if not container then return end
			for _, v in ipairs(container:GetChildren()) do
				local ehrp = v ~= LP.Character and v:FindFirstChild("HumanoidRootPart")
				if ehrp and v:IsDescendantOf(workspace) then
					local r = Players:GetPlayerFromCharacter(v) and radius / 1.5 or radius
					local points = { ehrp.Position }
					if ehrp.Size.Y > 5 then
						table.insert(points, (ehrp.CFrame * CFrame.new(0, -ehrp.Size.Y * 1.5 + 3, 0)).Position)
					end
					for _, pt in ipairs(points) do
						if (pt - hrp.Position).Magnitude < 10 + r + ehrp.Size.X / 2 then
							for _, p in ipairs(v:GetChildren()) do
								if p:IsA("BasePart") and (p.Position - hrp.Position).Magnitude <= r + ehrp.Size.X / 2 then
									table.insert(out, p)
								end
							end
							break
						end
					end
				end
			end
		end
		scan(workspace:FindFirstChild("Enemies"))
		if includePlayers then scan(workspace:FindFirstChild("Characters")) end
		return out
	end

	function M.AttackAOE(radius, includePlayers)
		if not getHRP() or not CombatUtil then return nil end
		radius = radius or 80
		local list, seen = {}, {}
		local myPlayer = Players:GetPlayerFromCharacter(LP.Character)
		local mySummon = LP.Character and LP.Character:FindFirstChild("Summoner")
		for _, p in ipairs(bladeHits(radius, includePlayers)) do
			local rig = CombatUtil:GetRigOfHitPart(p)
			if rig and not seen[rig] and HITTABLE[p.Name] and CombatUtil:IsVulnerable(rig) then
				local summoner = rig:FindFirstChild("Summoner")
				local mine = (rig == LP.Character)
					or (mySummon and rig == mySummon.Value.Character)
					or (myPlayer and summoner and summoner.Value == myPlayer)
				if not mine then
					table.insert(list, { rig, p })
					seen[rig] = true
				end
			end
		end
		return #list > 0 and list or nil
	end

	M.Struck = setmetatable({}, { __mode = "k" })
	M.AttackRadius = 80
	M.NoAnim = false

	local animIdx = 0
	function M.AttackAnim(radius)
		if not attackOK then return false end
		local char = getChar()
		if not char then return false end
		local stun = char:FindFirstChild("Stun")
		if stun and stun.Value ~= 0 then return false end
		local tool = char:FindFirstChildOfClass("Tool")
		if not tool then return false end
		local hits = M.AttackAOE(radius or M.AttackRadius, false)
		if not hits then return false end
		local hum = char:FindFirstChildOfClass("Humanoid")
		if not hum then return false end
		local ok, fired = pcall(function()
			local rig = hum.RootPart and hum.RootPart.Parent
			local cache = CombatUtil:GetMovesetAnimCache(hum)
			if not cache then return false end
			local wname = CombatUtil:GetWeaponName(tool)
			local data = CombatUtil:GetWeaponData(wname)
			if not data or not CombatUtil:CanAttack(rig, data.WeaponType) then return false end
			animIdx = animIdx + 1
			if animIdx > #data.Moveset.Basic then animIdx = 1 end
			local anim = cache[CombatUtil:GetPureWeaponName(wname) .. "-basic" .. animIdx]
			if not anim then return false end
			local mult = anim:GetAttribute("SpeedMult") or 1
			RegisterAttack:FireServer(anim.Length / mult)
			for _, h in ipairs(hits) do M.Struck[h[1]] = tick() end
			RegisterHit:FireServer(table.remove(hits, 1)[2], hits)
			anim:Play(0.1, 1, mult)
			return true
		end)
		return ok and fired == true
	end

	function M.DoAttack(radius)
		if M.NoAnim then return M.Attack(radius) end
		return M.AttackAnim(radius)
	end

	function M.HitParts(parts, len, combo)
		if not attackOK then return false end
		if combo then RegisterAttack:FireServer(len, combo) else RegisterAttack:FireServer(len) end
		for _, p in ipairs(parts) do RegisterHit:FireServer(p) end
		return true
	end

	function M.AttackSome(want, radius)
		if not attackOK then return false end
		local char = getChar()
		local stun = char and char:FindFirstChild("Stun")
		if not char or stun and stun.Value ~= 0 then return false end
		local hits = {}
		for _, h in ipairs(M.AttackAOE(radius or M.AttackRadius, false) or {}) do
			if want(h[1]) then hits[#hits + 1] = h end
		end
		if #hits == 0 then return false end
		for _, h in ipairs(hits) do M.Struck[h[1]] = tick() end
		RegisterAttack:FireServer(0)
		RegisterHit:FireServer(table.remove(hits, 1)[2], hits)
		return true
	end

	function M.Attack(radius)
		if not attackOK then return false end
		local char = getChar()
		if not char then return false end
		local stun = char:FindFirstChild("Stun")
		if stun and stun.Value ~= 0 then return false end

		local hits = M.AttackAOE(radius or M.AttackRadius, false)
		if not hits then return false end

		for _, h in ipairs(hits) do M.Struck[h[1]] = tick() end
		RegisterAttack:FireServer(0)
		RegisterHit:FireServer(table.remove(hits, 1)[2], hits)
		return true
	end

	local current  = nil
	local activeCo = nil
	local lastTP, lastCF = 0, nil
	local charSpeed = { cap = 1000, nextRaise = 0 }

	local tagUntil, tagging = 0, false
	local function markTeleporting()
		tagUntil = tick() + 1.5
		if not tagging then
			tagging = true
			pcall(function() CollectionService:AddTag(LP, "Teleporting") end)
		end
	end

	task.spawn(function()
		while alive do
			task.wait(0.1)
			if tagging and tick() >= tagUntil then
				pcall(function() CollectionService:RemoveTag(LP, "Teleporting") end)
				tagging = false
			end
		end
		if tagging then
			pcall(function() CollectionService:RemoveTag(LP, "Teleporting") end)
			tagging = false
		end
	end)

	local wall = { Off = {}, Parts = {}, At = 0, Need = 0 }
	local noTp = 0
	M.Soft = false
	function M.Pass() wall.Need = tick() + 0.3 end
	function M.Bounced() if M.Soft then noTp = tick() + 2 end end
	function M.Trust() noTp = 0 end
	function M.Near() return M.Soft and tick() < noTp and 0 or M.TpDist end
	local function solid()
		for part in pairs(wall.Off) do pcall(function() if part.Parent then part.CanCollide = true end end) end
		wall.Off = {}
	end
	wall.Conn = RunService.Stepped:Connect(function()
		local c = getChar()
		local hrp = c and c:FindFirstChild("HumanoidRootPart")
		if not hrp or not (current or tick() < wall.Need or hrp:FindFirstChild("FloatForce")) then
			if next(wall.Off) then solid() end
			return
		end
		wall.At = wall.At + 1
		if c ~= wall.Char or wall.At > 20 then
			if c ~= wall.Char then wall.Off = {} end
			wall.Char, wall.At, wall.Parts = c, 0, {}
			for _, part in ipairs(c:GetDescendants()) do
				if part:IsA("BasePart") then wall.Parts[#wall.Parts + 1] = part end
			end
		end
		for _, part in ipairs(wall.Parts) do
			if part.CanCollide then
				wall.Off[part] = true
				part.CanCollide = false
			end
		end
	end)

	local function ensureFloat(hrp)
		if hrp:FindFirstChild("FloatForce") then return end
		local bv = Instance.new("BodyVelocity")
		bv.Name = "FloatForce"
		bv.Velocity = Vector3.zero
		bv.MaxForce = Vector3.new(100000, 100000, 100000)
		bv.P = 10000
		bv.Parent = hrp
	end

	function M.CancelTweenOnly()
		if activeCo and coroutine.status(activeCo) == "suspended" then
			pcall(coroutine.close, activeCo)
		end
		if current then pcall(function() current.Cancel() end) end
		activeCo = nil
		current = nil
		getgenv().Tween = nil
	end

	M.TpDist = 100
	M.SnapDist = 15
	M.KeepFacing = false
	function M.Cancel()
		M.Unhold()
		M.CancelTweenOnly()
		getgenv().noclip = false

		local char = getChar()
		if char then
			local hrp = char:FindFirstChild("HumanoidRootPart")
			if hrp then
				local ff = hrp:FindFirstChild("FloatForce")
				if ff then ff:Destroy() end
			end
			local h = char:FindFirstChildOfClass("Humanoid")
			if h then h.PlatformStand = false end
		end
	end

	function M.SetNormalSpeed(n)
		M.NormalSpeed = math.clamp(tonumber(n) or M.NormalMax, 1, M.NormalMax)
		if not M.Fast then M.Speed = M.NormalSpeed end
	end
	function M.SetFastSpeed(n)
		M.FastSpeed = math.clamp(tonumber(n) or M.FastMax, M.FastMin, M.FastMax)
		if M.Fast then M.Speed = M.FastSpeed end
	end
	function M.Pulled()
		fastRollbackUntil = tick() + FAST.RollbackSec
		charSpeed.cap = math.min(charSpeed.cap, M.FastSafe)
		charSpeed.nextRaise = fastRollbackUntil
	end
	function M.SetSpeed(n)
		if M.Fast then M.SetFastSpeed(n) else M.SetNormalSpeed(n) end
	end
	function M.SetFast(on)
		M.Fast = on and true or false
		M.Speed = M.Fast and M.FastSpeed or M.NormalSpeed
	end
	function M.LiveSpeed()
		if M.Fast and tick() < fastRollbackUntil then return math.min(M.Speed, M.FastSafe) end
		return M.Speed
	end

	M.TurnTime = 1
	local function rotOf(cf) return cf - cf.Position end
	local function ease(a) return a * a * (3 - 2 * a) end
	local function along(x, total)
		local a, b = math.min(120 / math.max(total, 1), 0.25), math.min(60 / math.max(total, 1), 0.25)
		local v = 1 / (1 - (a + b) / 2)
		if x < a then return v * x * x / (2 * a) end
		if x > 1 - b then return 1 - v * (1 - x) * (1 - x) / (2 * b) end
		return v * (x - a / 2)
	end
	local function angOf(fromRot, toRot)
		local dl = math.clamp(fromRot.LookVector:Dot(toRot.LookVector), -1, 1)
		local du = math.clamp(fromRot.UpVector:Dot(toRot.UpVector), -1, 1)
		return math.max(math.acos(dl), math.acos(du))
	end
	local function turnSeconds(fromRot, toRot)
		local ang = angOf(fromRot, toRot)
		if ang < 0.01 then return 0, ang end
		return ang / math.pi * M.TurnTime, ang
	end

	function M.TurnStep(fromRot, toRot, dt, speed)
		local ang = angOf(fromRot, toRot)
		if ang < 0.01 then return toRot end
		local rate = speed and math.rad(speed) or math.pi / math.max(M.TurnTime, 0.05)
		local a = rate * (tonumber(dt) or 1 / 60) / ang
		if a >= 1 then return toRot end
		return fromRot:Lerp(toRot, a)
	end
	M.RotOf = rotOf

	local function startTween(hrp, goal, maxSpeed, arriveDist, blink)
		arriveDist = tonumber(arriveDist) or 2.5

		if current and tick() - lastTP < 1 and goal == lastCF then
			return current
		end
		M.CancelTweenOnly()
		lastTP, lastCF = tick(), goal

		local char = hrp.Parent
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if not hum or hum.Health <= 0 then return nil end

		local stopped = false
		local ctrl = {}
		local co

		local function cleanup()
			if activeCo == co then activeCo = nil end
			if current == ctrl then current = nil end
			if getgenv().Tween == ctrl then getgenv().Tween = nil end
		end

		ctrl.Pause   = function() stopped = true end
		ctrl.Cancel  = function() stopped = true; cleanup() end
		ctrl.Destroy = function() ctrl.Cancel() end

		co = coroutine.create(function()
			local from = hrp.Position
			local target = goal.Position
			local remaining = (target - from).Magnitude
			local bestDist = math.huge
			local lastProgress = tick()
			local moving = true
			local prevPos, prevDist
			local lastDir

			local startRot, goalRot = rotOf(hrp.CFrame), rotOf(goal)
			if M.KeepFacing then goalRot = startRot end
			local turnTime = turnSeconds(startRot, goalRot)
			local turnStart = tick()
			local total = blink and 0 or math.max(remaining - M.TpDist, 1)
			local turned = 0

			while not stopped do
				local c = getChar()
				local h = c and c:FindFirstChildOfClass("Humanoid")
				if c ~= char or hrp.Parent ~= c or not h or h.Health <= 0 or h.Sit
				   or hrp.Anchored or (remaining <= arriveDist and turned >= 1) then
					break
				end

				local dt = RunService.Heartbeat:Wait()
				local now = hrp.Position
				local remainNow = (target - now).Magnitude
				local fast = M.Fast

				if fast and prevPos and lastDir and (now - prevPos):Dot(lastDir) < -FAST.RollbackDist then
					if tick() >= fastRollbackUntil then
						print(("[Tween] Fast Tween 被往回拉 %.0f 格,5 秒内最高 %d"):format(-(now - prevPos):Dot(lastDir), M.FastSafe))
					end
					fastRollbackUntil = tick() + FAST.RollbackSec
					charSpeed.cap = math.min(charSpeed.cap, M.FastSafe)
					charSpeed.nextRaise = fastRollbackUntil
				end

				if remainNow < bestDist - 5 then
					bestDist, lastProgress = remainNow, tick()
				else
					moving = (tick() - lastProgress <= 2.5)
					if moving and prevPos and prevDist and remainNow > prevDist + 40 then
						if fast then
							charSpeed.cap = math.max(charSpeed.cap * 0.7, FAST.Floor)
							charSpeed.nextRaise = tick() + 3
						else
							charSpeed.cap = math.max(charSpeed.cap * 0.8, 60)
							charSpeed.nextRaise = tick() + 1
						end
						print(("[Tween] 被服务器拉回 %.0f 格,速度先降到 %.0f"):format(remainNow - prevDist, charSpeed.cap))
						from = now
					else
						from = (moving and prevPos and (now - prevPos).Magnitude > 40) and now or from
					end
				end

				local top = fast and M.LiveSpeed() or M.Speed
				charSpeed.cap = math.min(charSpeed.cap, top)
				if fast then charSpeed.cap = math.max(charSpeed.cap, math.min(FAST.Floor, top)) end

				local dir = target - from
				local dist = dir.Magnitude
				local maxStep = math.min(charSpeed.cap * dt, fast and FAST.StepMax or 120)

				if dist > maxStep and tick() >= charSpeed.nextRaise then
					if fast then
						charSpeed.cap = math.min(charSpeed.cap + FAST.Accel * math.min(dt, 0.07), top)
					else
						charSpeed.cap = math.min(charSpeed.cap * 1.2, top)
						charSpeed.nextRaise = tick() + 1
					end
				end
				lastDir = dist > 0.05 and dir / dist or nil

				local nextPos
				if blink or dist <= maxStep or dist <= 0.05 then
					nextPos = target
				else
					nextPos = from + dir / dist * maxStep
				end
				remaining = (target - nextPos).Magnitude

				if blink then
					turned = turnTime > 0 and ease(math.min((tick() - turnStart) / turnTime, 1)) or 1
				else
					local byDist = total > 0 and math.clamp(1 - (remaining - M.TpDist) / total, 0, 1) or 1
					turned = math.max(turned, along(byDist, total))
				end

				markTeleporting()
				getgenv().noclip = true

				hrp.CFrame = CFrame.new(nextPos) * startRot:Lerp(goalRot, turned)
				hrp.AssemblyLinearVelocity = Vector3.zero
				hrp.AssemblyAngularVelocity = Vector3.zero

				prevPos, prevDist = nextPos, remainNow
				from = nextPos
			end

			if not stopped and hrp.Parent == getChar()
			   and (goal.Position - hrp.Position).Magnitude <= arriveDist then
				hrp.CFrame = goal
				hrp.AssemblyLinearVelocity = Vector3.zero
				hrp.AssemblyAngularVelocity = Vector3.zero
			end
			cleanup()
		end)

		activeCo = co
		current = ctrl
		getgenv().Tween = ctrl

		if not coroutine.resume(co) then
			ctrl.Cancel()
			return nil
		end
		return ctrl
	end

	local holdConn = nil
	local holdTurnEnd = 0
	function M.Unhold()
		if holdConn then
			holdConn:Disconnect()
			holdConn = nil
		end
	end

	function M.Turning()
		return holdConn ~= nil and tick() < holdTurnEnd
	end

	function M.Hold(cf, useRot)
		M.CancelTweenOnly()
		M.Unhold()
		local char = getChar()
		local hrp = char and char:FindFirstChild("HumanoidRootPart")
		if not hrp then return end
		if typeof(cf) ~= "CFrame" then cf = hrp.CFrame end
		ensureFloat(hrp)

		local pos = cf.Position
		local startRot, goalRot = rotOf(hrp.CFrame), rotOf(cf)
		if M.KeepFacing and not useRot then goalRot = startRot end
		local turnTime = turnSeconds(startRot, goalRot)
		if (hrp.Position - pos).Magnitude < M.SnapDist then turnTime = 0 end
		local t0 = tick()
		holdTurnEnd = t0 + turnTime
		local at, back, set = pos, false, nil
		if M.Soft and tick() < noTp then
			local d = (hrp.Position - pos).Magnitude
			if d > M.SnapDist and d <= 150 then at, back = hrp.Position, true end
		end
		local function place(dt)
			local now = hrp.Position
			if M.Soft and set and (now - set).Magnitude > 12 and (now - pos).Magnitude <= 150 then
				at, back = now, true
				M.Bounced()
			end
			if back then
				local v = pos - at
				local step = math.max(M.LiveSpeed(), 50) * (dt or 1 / 60)
				if v.Magnitude <= step then at, back = pos, false else at = at + v / v.Magnitude * step end
			end
			set = at
			local a = turnTime > 0 and ease(math.min((tick() - t0) / turnTime, 1)) or 1
			hrp.CFrame = CFrame.new(at) * startRot:Lerp(goalRot, a)
			hrp.AssemblyLinearVelocity = Vector3.zero
			hrp.AssemblyAngularVelocity = Vector3.zero
		end
		place()
		local conn
		conn = RunService.Heartbeat:Connect(function(dt)
			if hrp.Parent == nil or hrp.Parent ~= getChar() then
		
