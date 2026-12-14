-- outdoor suite :: Snipe For Animals
-- Version 2.0.0
-- Menu: RightShift / RightControl / Insert / F2, or click the OUTDOOR tab.
-- Built for executors without Drawing and without metamethod hooks.
-- Core path: game remotes. No camera lock, no mouse hooks, no Drawing.

local VERSION = "2.0.0"

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")
local VirtualUser = game:GetService("VirtualUser")
local ContextActionService = game:GetService("ContextActionService")
local CollectionService = game:GetService("CollectionService")

local LocalPlayer = Players.LocalPlayer

local menuOpen = false

----------------------------------------------------------------------
-- terminal
----------------------------------------------------------------------
local LOG_MAX = 160
local logLines = {}

local function log(kind, message)
	logLines[#logLines + 1] = {
		kind = kind or "info",
		text = tostring(message),
		clock = os.clock(),
	}
	while #logLines > LOG_MAX do
		table.remove(logLines, 1)
	end
	print(string.format("[outdoor] %s", tostring(message)))
end

log("ok", "boot v" .. VERSION)

----------------------------------------------------------------------
-- config
----------------------------------------------------------------------
local DEFAULTS = {
	snipe = 1,
	priority = "value",
	min_cash = 0,
	extra_delay = 0.25,
	stand_line = 1,

	esp = 1,
	esp_names = 1,
	esp_tier = 1,
	esp_distance = 1,
	esp_range = 1500,
	esp_max = 40,

	equip = 0,
	upgrade = 0,
	antiafk = 1,
	stats = 1,
}

local cfg = {}
for key, value in pairs(DEFAULTS) do
	cfg[key] = value
end

local function truthy(value)
	return value == 1 or value == true or value == "1" or value == "true"
end

----------------------------------------------------------------------
-- capability report
----------------------------------------------------------------------
local caps = {
	drawing = (type(Drawing) == "table" and type(Drawing.new) == "function"),
	move = (type(mousemoverel) == "function"),
	click = (type(mouse1click) == "function"),
	request = (type(request) == "function"),
	hooks = (type(hookmetamethod) == "function"),
}

local function executorName()
	if type(identifyexecutor) == "function" then
		local ok, name = pcall(identifyexecutor)
		if ok and type(name) == "string" then
			return name
		end
	end
	return "unknown"
end

log("info", "executor: " .. executorName())
log("info", string.format(
	"caps  draw:%s  hooks:%s  move:%s  click:%s",
	caps.drawing and "y" or "n",
	caps.hooks and "y" or "n",
	caps.move and "y" or "n",
	caps.click and "y" or "n"
))

----------------------------------------------------------------------
-- game modules
----------------------------------------------------------------------
local Shared = ReplicatedStorage:FindFirstChild("Shared")
local Remotes = ReplicatedStorage:FindFirstChild("Remotes")

local Herd = nil
local Eggs = nil
local Farm = nil
local Creatures = nil
local ScopeReach = nil
local AnimalIndex = nil
local WorldEvent = nil

local moduleLog = {}

local function loadModule(name)
	if Shared == nil then
		return nil
	end
	local script = Shared:FindFirstChild(name)
	if script == nil then
		moduleLog[#moduleLog + 1] = name .. ":missing"
		return nil
	end
	local ok, result = pcall(require, script)
	if ok and result ~= nil then
		moduleLog[#moduleLog + 1] = name .. ":ok"
		return result
	end
	moduleLog[#moduleLog + 1] = name .. ":fail"
	return nil
end

do
	local identity = nil
	if type(getthreadidentity) == "function" and type(setthreadidentity) == "function" then
		local ok, current = pcall(getthreadidentity)
		if ok then
			identity = current
			pcall(setthreadidentity, 2)
		end
	end

	Herd = loadModule("Herd")
	Eggs = loadModule("Eggs")
	Farm = loadModule("Farm")
	Creatures = loadModule("Creatures")
	ScopeReach = loadModule("ScopeReach")
	AnimalIndex = loadModule("AnimalIndex")
	WorldEvent = loadModule("WorldEvent")

	if identity ~= nil then
		pcall(setthreadidentity, identity)
	end
end

if Shared == nil then
	log("danger", "ReplicatedStorage.Shared missing - not the expected game")
else
	log("info", "modules " .. table.concat(moduleLog, " "))
end

if Remotes == nil then
	log("danger", "ReplicatedStorage.Remotes missing - not the expected game")
else
	log("ok", "remotes found")
end

----------------------------------------------------------------------
-- animal index
----------------------------------------------------------------------
local animalInfo = {}
local tierRank = {}
local knownNames = {}

local function buildAnimalInfo()
	if Creatures == nil or type(Creatures.index) ~= "function" then
		return
	end
	local ok, list = pcall(Creatures.index)
	if not ok or type(list) ~= "table" then
		log("warn", "Creatures.index failed: " .. tostring(list))
		return
	end
	local count = 0
	for _, entry in pairs(list) do
		if type(entry) == "table" and type(entry.name) == "string" then
			local hunted = true
			if AnimalIndex ~= nil and type(AnimalIndex.hunted) == "function" then
				local okHunt, result = pcall(AnimalIndex.hunted, entry)
				if okHunt then
					hunted = result == true
				end
			end
			if hunted then
				local tier = "?"
				local cash = 0
				if Eggs ~= nil and type(Eggs.tierOf) == "function" then
					local okTier, value = pcall(Eggs.tierOf, entry.name)
					if okTier and value ~= nil then
						tier = tostring(value)
					end
				end
				if Eggs ~= nil and type(Eggs.petCash) == "function" then
					local okCash, value = pcall(Eggs.petCash, entry.name)
					if okCash and tonumber(value) ~= nil then
						cash = tonumber(value)
					end
				end
				animalInfo[entry.name] = {
					label = entry.shown or entry.name,
					stage = entry.stage,
					tier = tier,
					cash = cash,
				}
				knownNames[#knownNames + 1] = entry.shown or entry.name
				count = count + 1
			end
		end
	end
	if Eggs ~= nil and type(Eggs.TierRank) == "table" then
		for tier, rank in pairs(Eggs.TierRank) do
			tierRank[tier] = tonumber(rank) or 0
		end
	end
	log("ok", string.format("animal index %d entries", count))
end

buildAnimalInfo()

----------------------------------------------------------------------
-- stage discovery
----------------------------------------------------------------------
local stagesFolder = Workspace:FindFirstChild("Stages")
local stageCache = {}

local function edgeLimit()
	if ScopeReach == nil or type(ScopeReach.zoomOf) ~= "function" or type(ScopeReach.edge) ~= "function" then
		return nil
	end
	local okZoom, zoom = pcall(ScopeReach.zoomOf, LocalPlayer)
	if not okZoom then
		return nil
	end
	local okEdge, edge = pcall(ScopeReach.edge, zoom)
	if okEdge and tonumber(edge) ~= nil then
		return tonumber(edge)
	end
	return nil
end

local function discoverStages()
	local list = {}
	if stagesFolder == nil then
		return list
	end
	local edge = edgeLimit()
	local children = stagesFolder:GetChildren()
	for _, stage in ipairs(children) do
		local number = tonumber(string.match(stage.Name, "^Stage(%d+)$"))
		if number ~= nil then
			local open = true
			if ScopeReach ~= nil and type(ScopeReach.isOpen) == "function" then
				local ok, value = pcall(ScopeReach.isOpen, stage)
				if ok then
					open = value == true
				end
			end
			local laneZ = stage:GetAttribute("LaneZ")
			laneZ = tonumber(laneZ)
			if open and (edge == nil or laneZ == nil or laneZ - 36 < edge) then
				list[#list + 1] = {
					number = number,
					stage = stage,
					laneZ = laneZ,
					stageName = stage:GetAttribute("StageName"),
				}
			end
		end
	end
	table.sort(list, function(a, b)
		return a.number < b.number
	end)
	stageCache = list
	return list
end

do
	local list = discoverStages()
	if #list == 0 then
		log("warn", "Workspace.Stages not found or no open stages")
	else
		local first = list[1]
		log("ok", string.format(
			"stages %d, first Stage%d laneZ %s",
			#list,
			first.number,
			tostring(first.laneZ or "?")
		))
	end
end

----------------------------------------------------------------------
-- herd cache
----------------------------------------------------------------------
local herdEntries = {}
local herdClock = 0
local herdRefreshCount = 0
local herdSampleLogged = false
local skipped = {}

local function poseOf(entry)
	if Herd == nil or type(Herd.pose) ~= "function" then
		return nil
	end
	local ok, pose = pcall(Herd.pose, entry, os.clock() + 0.2)
	if ok and pose ~= nil and pose.Position ~= nil then
		return pose
	end
	return nil
end

local function canShootPose(pose)
	if pose == nil then
		return true
	end
	if ScopeReach == nil or type(ScopeReach.canShoot) ~= "function" then
		return true
	end
	local ok, result = pcall(ScopeReach.canShoot, LocalPlayer, pose.Position.Z)
	if ok then
		return result == true
	end
	return true
end

local function refreshHerds(force)
	local now = os.clock()
	if not force and now - herdClock < 3 then
		return
	end
	herdClock = now
	herdRefreshCount = herdRefreshCount + 1

	if Remotes == nil then
		return
	end
	local herdList = Remotes:FindFirstChild("HerdList")
	if herdList == nil then
		log("danger", "Remotes.HerdList missing")
		return
	end

	local stages = stageCache
	if #stages == 0 then
		stages = discoverStages()
	end
	if #stages == 0 then
		return
	end

	local fresh = {}
	local seen = {}
	local failures = 0

	for _, stage in ipairs(stages) do
		local ok, list = pcall(function()
			return herdList:InvokeServer(stage.number)
		end)
		if ok and type(list) == "table" then
			for _, entry in pairs(list) do
				if type(entry) == "table" and entry.Id ~= nil and not seen[entry.Id] then
					seen[entry.Id] = true
					entry.__stage = stage.number
					entry.__laneZ = stage.laneZ
					fresh[#fresh + 1] = entry
				end
			end
		else
			failures = failures + 1
			if failures == 1 then
				log("warn", "HerdList failed: " .. tostring(list))
			end
		end
	end

	herdEntries = fresh

	if not herdSampleLogged and #herdEntries > 0 then
		herdSampleLogged = true
		local sample = herdEntries[1]
		local keys = {}
		for key in pairs(sample) do
			if string.sub(tostring(key), 1, 2) ~= "__" then
				keys[#keys + 1] = tostring(key)
			end
		end
		table.sort(keys)
		log("ok", string.format(
			"herd %d entries, sample id=%s name=%s keys=%s",
			#herdEntries,
			tostring(sample.Id),
			tostring(sample.Name),
			table.concat(keys, ",")
		))
	end
end

----------------------------------------------------------------------
-- targeting
----------------------------------------------------------------------
local currentTarget = nil
local targetPose = nil
local lastLoggedTarget = nil

local function cameraNow()
	local cam = Workspace.CurrentCamera
	if cam == nil or cam.Parent == nil then
		return nil
	end
	return cam
end

local function entryValue(entry)
	local info = animalInfo[entry.Name]
	return info and tonumber(info.cash) or 0
end

local function entryTier(entry)
	local info = animalInfo[entry.Name]
	return info and info.tier or "?"
end

local function entryLabel(entry)
	local info = animalInfo[entry.Name]
	return info and info.label or tostring(entry.Name or "animal")
end

local function pickTarget(cam)
	local now = os.clock()
	local best = nil
	local bestScore = -math.huge
	local bestDistance = math.huge
	local leftX = Herd and tonumber(Herd.LeftX) or nil

	for _, entry in ipairs(herdEntries) do
		local id = entry.Id
		if skipped[id] == nil or skipped[id] < now then
			local pose = poseOf(entry)
			local usable = true
			if pose ~= nil then
				if leftX ~= nil and math.abs(pose.Position.X) >= leftX then
					usable = false
				end
				if usable and not canShootPose(pose) then
					usable = false
				end
			end
			if usable then
				local distance = math.huge
				if pose ~= nil and cam ~= nil then
					distance = (pose.Position - cam.CFrame.Position).Magnitude
				end
				local score = 0
				if cfg.priority == "rare" then
					score = tierRank[entryTier(entry)] or 0
				elseif cfg.priority == "near" then
					score = -distance
				else
					score = entryValue(entry)
				end
				if score > bestScore or (score == bestScore and distance < bestDistance) then
					best = entry
					bestScore = score
					bestDistance = distance
				end
			end
		end
	end

	if best ~= nil and (tonumber(cfg.min_cash) or 0) > entryValue(best) then
		return nil
	end
	return best
end

----------------------------------------------------------------------
-- line standing
----------------------------------------------------------------------
local lastLineTry = 0
local fallbackLine = nil
local fallbackLineClock = 0
local fallbackLineLogged = false

local function findFallbackLine()
	local now = os.clock()
	if fallbackLine ~= nil and fallbackLine.Parent ~= nil then
		return fallbackLine
	end
	if now - fallbackLineClock < 8 then
		return fallbackLine
	end
	fallbackLineClock = now

	local tags = { "ScopeLine", "ShootingLine", "ShotLine", "Scope", "Line" }
	for _, tag in ipairs(tags) do
		local ok, parts = pcall(function()
			return CollectionService:GetTagged(tag)
		end)
		if ok and type(parts) == "table" then
			for _, part in ipairs(parts) do
				if part:IsA("BasePart") then
					fallbackLine = part
					return part
				end
			end
		end
	end

	local stages = Workspace:FindFirstChild("Stages")
	if stages ~= nil then
		for _, node in ipairs(stages:GetDescendants()) do
			if node:IsA("BasePart") then
				local lowered = string.lower(node.Name)
				if string.find(lowered, "line", 1, true) or node:GetAttribute("LaneZ") ~= nil then
					fallbackLine = node
					return node
				end
			end
		end
	end
	return nil
end

local function moveToLine(position, facing)
	local character = LocalPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root == nil or position == nil then
		return false
	end
	local offset = root.Position - position
	if math.abs(offset.Z) > 2 or math.abs(offset.X) > 35 or math.abs(offset.Y) > 8 then
		local okSet = pcall(function()
			root.AssemblyLinearVelocity = Vector3.new(0, 0, 0)
			if CFrame.lookAlong then
				root.CFrame = CFrame.lookAlong(position, facing)
			else
				root.CFrame = CFrame.lookAt(position, position + facing)
			end
		end)
		if not okSet then
			return false
		end
	end
	return true
end

local function standAtLine()
	if not truthy(cfg.stand_line) then
		return false
	end
	local now = os.clock()
	if now - lastLineTry < 2 then
		return true
	end
	lastLineTry = now

	if ScopeReach ~= nil and type(ScopeReach.lines) == "function" and type(ScopeReach.lineOf) == "function" then
		local ok, lines = pcall(ScopeReach.lines)
		if ok and type(lines) == "table" and lines[1] ~= nil then
			local line = lines[1]
			local okLine, _, facing = pcall(ScopeReach.lineOf, line)
			if okLine and facing ~= nil and line.Position ~= nil then
				return moveToLine(line.Position - facing * 12 + Vector3.new(0, 3.5, 0), facing)
			end
		end
	end

	local part = findFallbackLine()
	if part == nil then
		return false
	end
	if not fallbackLineLogged then
		fallbackLineLogged = true
		log("info", "line fallback: " .. tostring(part.Name))
	end
	local facing = part.CFrame.LookVector
	if facing.Magnitude < 0.01 then
		facing = Vector3.new(0, 0, -1)
	end
	return moveToLine(part.Position - facing * 12 + Vector3.new(0, 3.5, 0), facing)
end

----------------------------------------------------------------------
-- shooting
----------------------------------------------------------------------
local pendingShot = nil
local shots = 0
local catches = 0
local lastShot = 0
local snipeBusy = false
local nextShot = 0
local lastStatus = "idle"

local function cooldownFor(kill)
	if Herd ~= nil and type(Herd.killLockFor) == "function" and kill ~= nil then
		local ok, seconds = pcall(Herd.killLockFor, false, kill.dice, kill.lucky, kill.scale, kill.mutation, kill.mystery)
		if ok and tonumber(seconds) ~= nil then
			return tonumber(seconds) + 0.35
		end
	end
	if Herd ~= nil and tonumber(Herd.KillLock) ~= nil then
		return tonumber(Herd.KillLock) + 0.35
	end
	return 1.6
end

local function shoot(entry)
	local shot = { id = entry.Id }
	pendingShot = shot
	local herdShoot = Remotes and Remotes:FindFirstChild("HerdShoot")
	if herdShoot == nil then
		pendingShot = nil
		return "NoRemote", nil
	end

	local ok, err = pcall(function()
		herdShoot:FireServer(entry.Id, false)
	end)
	if not ok then
		pendingShot = nil
		log("danger", "HerdShoot error: " .. tostring(err))
		return "Error", nil
	end

	local deadline = os.clock() + 1.5
	while shot.result == nil and os.clock() < deadline do
		task.wait(0.05)
	end
	pendingShot = nil
	return shot.result, shot.kill
end

local function requestSnipe()
	if snipeBusy or not truthy(cfg.snipe) then
		return
	end
	local now = os.clock()
	if now < nextShot then
		return
	end
	if menuOpen then
		return
	end
	local cam = cameraNow()
	if cam == nil then
		return
	end

	local target = currentTarget
	if target == nil then
		lastStatus = "no matching animal"
		nextShot = now + 1
		return
	end

	standAtLine()
	lastShot = now
	snipeBusy = true
	log("info", "shoot " .. entryLabel(target))

	task.spawn(function()
		local ok, err = pcall(function()
			local result, kill = shoot(target)
			local id = target.Id
			if result == "Caught" then
				shots = shots + 1
				catches = catches + 1
				skipped[id] = os.clock() + 30
				nextShot = os.clock() + cooldownFor(kill) + (tonumber(cfg.extra_delay) or 0)
				lastStatus = "caught " .. entryLabel(target)
				log("hit", string.format("caught %s (total %d)", entryLabel(target), catches))
			elseif result == "Gone" then
				skipped[id] = os.clock() + 20
				nextShot = os.clock() + 0.5
				lastStatus = "animal gone"
			elseif result == "Wait" or result == "Loading" or result == "Line" then
				nextShot = os.clock() + 0.9
				lastStatus = tostring(result)
				log("warn", "server says " .. tostring(result))
			elseif result == nil then
				skipped[id] = os.clock() + 3
				nextShot = os.clock() + 0.8
				lastStatus = "no answer"
				log("warn", "no answer from server")
			else
				skipped[id] = os.clock() + 4
				nextShot = os.clock() + 0.6
				lastStatus = "refused " .. tostring(result)
				log("warn", "refused: " .. tostring(result))
			end
		end)
		if not ok then
			log("danger", "snipe error: " .. tostring(err))
			nextShot = os.clock() + 1
		end
		snipeBusy = false
	end)
end

----------------------------------------------------------------------
-- events
----------------------------------------------------------------------
local connections = {}

local function connect(signal, callback)
	if signal ~= nil and type(signal.Connect) == "function" then
		connections[#connections + 1] = signal:Connect(callback)
	end
end

if Remotes ~= nil then
	local refused = Remotes:FindFirstChild("HerdRefused")
	if refused ~= nil then
		connect(refused.OnClientEvent, function(id, reason)
			if pendingShot ~= nil and pendingShot.id == id then
				pendingShot.result = tostring(reason)
			end
		end)
	end

	local kill = Remotes:FindFirstChild("HerdKill")
	if kill ~= nil then
		connect(kill.OnClientEvent, function(id, userId, name, scale, mutation, mystery, _, dice, lucky, _, odds)
			if pendingShot ~= nil and pendingShot.id == id then
				pendingShot.kill = {
					scale = tonumber(scale) or 1,
					mutation = type(mutation) == "string" and mutation or nil,
					mystery = mystery == true,
					dice = type(dice) == "table" and #dice or 0,
					lucky = lucky == true,
				}
				pendingShot.result = (userId == LocalPlayer.UserId) and "Caught" or "Gone"
			end
			if userId == LocalPlayer.UserId then
				local info = animalInfo[name]
				local label = info and info.label or tostring(name)
				log("hit", string.format("server caught %s size %s", label, tostring(scale)))
			end
		end)
	end
end

connect(LocalPlayer.Idled, function()
	if truthy(cfg.antiafk) then
		pcall(function()
			VirtualUser:CaptureController()
			VirtualUser:ClickButton2(Vector2.new(0, 0))
		end)
	end
end)

----------------------------------------------------------------------
-- visual markers (GUI only)
----------------------------------------------------------------------
local markerGui = nil
local markerFolder = nil
local markers = {}
local markerClock = 0

local ESP_COLOR = Color3.fromRGB(255, 186, 110)
local ESP_TARGET = Color3.fromRGB(130, 255, 170)
local ESP_TEXT = Color3.fromRGB(250, 246, 238)
local ESP_MUTED = Color3.fromRGB(190, 178, 160)

local function markerGuiNow()
	if markerGui ~= nil and markerGui.Parent ~= nil then
		return markerGui
	end
	local playerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if playerGui == nil then
		return nil
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "OutdoorMarkers"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 9997
	gui.Parent = playerGui
	local folder = Instance.new("Folder")
	folder.Name = "markers"
	folder.Parent = gui
	markerGui = gui
	markerFolder = folder
	return gui
end

local function buildMarker(id)
	local gui = markerGuiNow()
	if gui == nil then
		return nil
	end
	local frame = Instance.new("Frame")
	frame.Name = "m" .. tostring(id)
	frame.Size = UDim2.fromOffset(170, 32)
	frame.BackgroundColor3 = Color3.fromRGB(10, 12, 15)
	frame.BackgroundTransparency = 0.28
	frame.BorderSizePixel = 0
	frame.Visible = false
	frame.Parent = markerFolder

	local bar = Instance.new("Frame")
	bar.Size = UDim2.fromOffset(3, 32)
	bar.BackgroundColor3 = ESP_COLOR
	bar.BorderSizePixel = 0
	bar.Parent = frame

	local title = Instance.new("TextLabel")
	title.Name = "title"
	title.Position = UDim2.fromOffset(9, 2)
	title.Size = UDim2.new(1, -12, 0, 15)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBold
	title.TextSize = 11
	title.TextColor3 = ESP_TEXT
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Text = ""
	title.Parent = frame

	local info = Instance.new("TextLabel")
	info.Name = "info"
	info.Position = UDim2.fromOffset(9, 16)
	info.Size = UDim2.new(1, -12, 0, 13)
	info.BackgroundTransparency = 1
	info.Font = Enum.Font.Gotham
	info.TextSize = 10
	info.TextColor3 = ESP_MUTED
	info.TextXAlignment = Enum.TextXAlignment.Left
	info.Text = ""
	info.Parent = frame

	markers[id] = { frame = frame, bar = bar, title = title, info = info }
	return markers[id]
end

local function clearMarker(id)
	local marker = markers[id]
	if marker ~= nil then
		pcall(function()
			marker.frame:Destroy()
		end)
		markers[id] = nil
	end
end

local function updateMarkers(cam)
	if not truthy(cfg.esp) or cam == nil then
		for _, marker in pairs(markers) do
			marker.frame.Visible = false
		end
		return
	end
	if Herd == nil or type(Herd.pose) ~= "function" then
		return
	end

	local now = os.clock()
	if now - markerClock < 0.04 then
		return
	end
	markerClock = now

	local range = tonumber(cfg.esp_range) or 1500
	local maxMarkers = tonumber(cfg.esp_max) or 40
	local shown = {}
	local count = 0

	for _, entry in ipairs(herdEntries) do
		if count >= maxMarkers then
			break
		end
		local pose = poseOf(entry)
		if pose ~= nil then
			local distance = (pose.Position - cam.CFrame.Position).Magnitude
			if distance <= range then
				local screen, onScreen = cam:WorldToViewportPoint(pose.Position)
				if onScreen and screen.Z > 0 then
					local id = entry.Id
					local marker = markers[id]
					if marker == nil then
						marker = buildMarker(id)
					end
					if marker ~= nil then
						shown[id] = true
						count = count + 1
						marker.frame.Visible = true
						marker.frame.Position = UDim2.fromOffset(screen.X - 85, screen.Y - 40)
						local isTarget = currentTarget ~= nil and currentTarget.Id == id
						marker.bar.BackgroundColor3 = isTarget and ESP_TARGET or ESP_COLOR
						if truthy(cfg.esp_names) then
							marker.title.Text = entryLabel(entry)
							marker.title.Visible = true
						else
							marker.title.Visible = false
						end
						local pieces = {}
						if truthy(cfg.esp_tier) then
							pieces[#pieces + 1] = entryTier(entry)
						end
						if truthy(cfg.esp_distance) then
							pieces[#pieces + 1] = string.format("%d m", math.floor(distance))
						end
						marker.info.Text = table.concat(pieces, "   ")
						marker.info.Visible = #pieces > 0
					end
				end
			end
		end
	end

	for id, marker in pairs(markers) do
		if not shown[id] then
			marker.frame.Visible = false
		end
	end
end

local function clearMarkers()
	for id in pairs(markers) do
		clearMarker(id)
	end
	markers = {}
	if markerGui ~= nil then
		pcall(function()
			markerGui:Destroy()
		end)
		markerGui = nil
		markerFolder = nil
	end
end

----------------------------------------------------------------------
-- menu
----------------------------------------------------------------------
local MENU_KEYS = {
	[Enum.KeyCode.RightShift] = true,
	[Enum.KeyCode.RightControl] = true,
	[Enum.KeyCode.Insert] = true,
	[Enum.KeyCode.F2] = true,
}

local PANEL_W = 390
local PANEL_H = 500

local THEME = {
	panel = Color3.fromRGB(9, 10, 13),
	bar = Color3.fromRGB(5, 6, 9),
	row = Color3.fromRGB(17, 20, 26),
	rowOn = Color3.fromRGB(27, 33, 42),
	border = Color3.fromRGB(38, 44, 54),
	text = Color3.fromRGB(238, 242, 248),
	muted = Color3.fromRGB(132, 142, 156),
	accent = Color3.fromRGB(255, 200, 128),
	good = Color3.fromRGB(138, 226, 172),
	bad = Color3.fromRGB(255, 140, 118),
}

local menu = {
	gui = nil,
	frame = nil,
	rows = {},
	contents = {},
	tabs = {},
	tab = "snipe",
	selected = nil,
	status = nil,
	logLabel = nil,
	logFrame = nil,
	built = false,
}

local refreshMenu
local toggleMenu

local function makeLabel(parent, text, size, color, bold, align)
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Font = bold and Enum.Font.GothamBold or Enum.Font.Gotham
	label.TextSize = size or 12
	label.TextColor3 = color or THEME.text
	label.Text = text or ""
	label.TextXAlignment = align or Enum.TextXAlignment.Left
	label.Parent = parent
	return label
end

local function formatValue(row)
	if row.kind == "toggle" then
		return truthy(cfg[row.key]) and "ON" or "OFF"
	elseif row.kind == "stepper" then
		local value = tonumber(cfg[row.key]) or 0
		return string.format("%." .. tostring(row.decimals or 0) .. "f%s", value, row.suffix or "")
	elseif row.kind == "cycle" then
		return string.upper(tostring(cfg[row.key]))
	end
	return ""
end

local function rowsForTab(key)
	local list = {}
	for _, row in ipairs(menu.rows) do
		if row.tab == key then
			list[#list + 1] = row
		end
	end
	return list
end

local function pressRow(row)
	if row.kind == "toggle" then
		cfg[row.key] = truthy(cfg[row.key]) and 0 or 1
		log("info", string.format("%s -> %s", row.label, formatValue(row)))
	elseif row.kind == "stepper" then
		local value = tonumber(cfg[row.key]) or 0
		value = value + (row.step or 1)
		if value > (row.max or value) + 0.0001 then
			value = row.min or 0
		end
		cfg[row.key] = value
		log("info", string.format("%s -> %s", row.label, formatValue(row)))
	elseif row.kind == "cycle" then
		row.cycle()
		log("info", string.format("%s -> %s", row.label, formatValue(row)))
	elseif row.kind == "action" then
		row.activate()
	end
	if refreshMenu then
		refreshMenu()
	end
end

local function selectTab(key)
	menu.tab = key
	for name, content in pairs(menu.contents) do
		content.Visible = (name == key)
	end
	if menu.logFrame ~= nil then
		menu.logFrame.Visible = (key == "log")
	end
	local list = rowsForTab(key)
	menu.selected = list[1]
	refreshMenu()
end

refreshMenu = function()
	if not menu.built then
		return
	end
	for _, row in ipairs(menu.rows) do
		local selected = (row == menu.selected)
		row.button.BackgroundColor3 = selected and THEME.rowOn or THEME.row
		if row.value ~= nil then
			if row.kind == "toggle" then
				local on = truthy(cfg[row.key])
				row.value.Text = on and "ON" or "OFF"
				row.value.TextColor3 = on and THEME.accent or THEME.muted
			elseif row.kind == "action" then
				row.value.Text = ""
			else
				row.value.Text = formatValue(row)
				row.value.TextColor3 = THEME.accent
			end
		end
	end
	for key, tab in pairs(menu.tabs) do
		if key == menu.tab then
			tab.TextColor3 = THEME.text
			tab.BackgroundColor3 = THEME.rowOn
		else
			tab.TextColor3 = THEME.muted
			tab.BackgroundColor3 = THEME.bar
		end
	end
	if menu.status ~= nil then
		menu.status.Text = string.format(
			"herd %d   target %s   shots %d   catches %d   %s",
			#herdEntries,
			currentTarget ~= nil and entryLabel(currentTarget) or "none",
			shots,
			catches,
			lastStatus
		)
		menu.status.TextColor3 = (#herdEntries > 0) and THEME.good or THEME.bad
	end
	if menu.logLabel ~= nil then
		local pieces = {}
		local first = math.max(1, #logLines - 24)
		for index = first, #logLines do
			local line = logLines[index]
			local color = THEME.muted
			if line.kind == "ok" then
				color = THEME.good
			elseif line.kind == "warn" then
				color = THEME.accent
			elseif line.kind == "hit" then
				color = Color3.fromRGB(140, 200, 255)
			elseif line.kind == "danger" then
				color = THEME.bad
			end
			pieces[#pieces + 1] = string.format(
				'<font color="rgb(%d,%d,%d)">%s</font>',
				math.floor(color.R * 255),
				math.floor(color.G * 255),
				math.floor(color.B * 255),
				line.text
			)
		end
		menu.logLabel.Text = table.concat(pieces, "\n")
	end
end

local function addRow(tabKey, spec)
	local content = menu.contents[tabKey]
	if content == nil then
		return
	end
	local button = Instance.new("TextButton")
	button.Size = UDim2.new(1, 0, 0, 30)
	button.BackgroundColor3 = THEME.row
	button.BorderSizePixel = 0
	button.Text = ""
	button.AutoButtonColor = false
	button.Parent = content
	pcall(function()
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 7)
		corner.Parent = button
	end)

	local label = makeLabel(button, spec.label, 12, THEME.text)
	label.Position = UDim2.fromOffset(13, 0)
	label.Size = UDim2.new(1, -170, 1, 0)

	local row = {
		kind = spec.kind,
		tab = tabKey,
		key = spec.key,
		label = spec.label,
		min = spec.min,
		max = spec.max,
		step = spec.step,
		decimals = spec.decimals,
		suffix = spec.suffix,
		cycle = spec.cycle,
		activate = spec.activate,
		button = button,
	}

	row.value = makeLabel(button, "", 10.5, THEME.accent, true, Enum.TextXAlignment.Right)
	row.value.AnchorPoint = Vector2.new(1, 0.5)
	row.value.Position = UDim2.new(1, -12, 0.5, 0)
	row.value.Size = UDim2.fromOffset(120, 20)

	button.MouseButton1Click:Connect(function()
		menu.selected = row
		pressRow(row)
	end)

	menu.rows[#menu.rows + 1] = row
	return row
end

local function buildMenu()
	if menu.built then
		return
	end
	local playerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if playerGui == nil then
		return
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = "OutdoorMenu"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 9999
	gui.Enabled = false

	local frame = Instance.new("Frame")
	frame.Size = UDim2.fromOffset(PANEL_W, PANEL_H)
	frame.Position = UDim2.fromOffset(28, 72)
	frame.BackgroundColor3 = THEME.panel
	frame.BorderSizePixel = 0
	frame.ClipsDescendants = true
	frame.Parent = gui
	pcall(function()
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 11)
		corner.Parent = frame
		local stroke = Instance.new("UIStroke")
		stroke.Color = THEME.border
		stroke.Thickness = 1
		stroke.Parent = frame
	end)

	local bar = Instance.new("TextButton")
	bar.Size = UDim2.new(1, 0, 0, 38)
	bar.BackgroundColor3 = THEME.bar
	bar.BorderSizePixel = 0
	bar.Text = ""
	bar.AutoButtonColor = false
	bar.Parent = frame

	local title = makeLabel(bar, "outdoor suite  v" .. VERSION, 11.5, THEME.muted, true)
	title.Position = UDim2.fromOffset(13, 0)
	title.Size = UDim2.fromOffset(250, 38)

	local close = Instance.new("TextButton")
	close.Size = UDim2.fromOffset(24, 24)
	close.AnchorPoint = Vector2.new(1, 0.5)
	close.Position = UDim2.new(1, -10, 0.5, 0)
	close.BackgroundColor3 = THEME.row
	close.BorderSizePixel = 0
	close.Text = "X"
	close.Font = Enum.Font.GothamBold
	close.TextSize = 11
	close.TextColor3 = THEME.muted
	close.AutoButtonColor = false
	close.Parent = bar
	close.MouseButton1Click:Connect(function()
		menuOpen = false
		gui.Enabled = false
	end)
	pcall(function()
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 6)
		corner.Parent = close
	end)

	local tabBar = Instance.new("Frame")
	tabBar.Position = UDim2.fromOffset(10, 46)
	tabBar.Size = UDim2.new(1, -20, 0, 28)
	tabBar.BackgroundTransparency = 1
	tabBar.Parent = frame
	local tabLayout = Instance.new("UIListLayout")
	tabLayout.FillDirection = Enum.FillDirection.Horizontal
	tabLayout.Padding = UDim.new(0, 5)
	tabLayout.Parent = tabBar

	local tabDefs = {
		{ key = "snipe", label = "Snipe" },
		{ key = "visual", label = "Visuals" },
		{ key = "farm", label = "Farm" },
		{ key = "log", label = "Log" },
	}

	for _, def in ipairs(tabDefs) do
		local tab = Instance.new("TextButton")
		tab.Size = UDim2.new(0.25, -4, 1, 0)
		tab.BackgroundColor3 = THEME.bar
		tab.BorderSizePixel = 0
		tab.Text = def.label
		tab.Font = Enum.Font.GothamBold
		tab.TextSize = 11
		tab.TextColor3 = THEME.muted
		tab.AutoButtonColor = false
		tab.Parent = tabBar
		pcall(function()
			local corner = Instance.new("UICorner")
			corner.CornerRadius = UDim.new(0, 6)
			corner.Parent = tab
		end)
		tab.MouseButton1Click:Connect(function()
			selectTab(def.key)
		end)
		menu.tabs[def.key] = tab

		local content = Instance.new("ScrollingFrame")
		content.Position = UDim2.fromOffset(10, 82)
		content.Size = UDim2.new(1, -20, 1, -124)
		content.BackgroundTransparency = 1
		content.BorderSizePixel = 0
		content.ScrollBarThickness = 3
		content.ScrollBarImageColor3 = THEME.border
		content.CanvasSize = UDim2.new(0, 0, 0, 0)
		content.AutomaticCanvasSize = Enum.AutomaticSize.Y
		content.Visible = false
		content.Parent = frame
		local layout = Instance.new("UIListLayout")
		layout.Padding = UDim.new(0, 4)
		layout.Parent = content
		menu.contents[def.key] = content
	end

	local logFrame = Instance.new("Frame")
	logFrame.Position = UDim2.fromOffset(10, 82)
	logFrame.Size = UDim2.new(1, -20, 1, -124)
	logFrame.BackgroundTransparency = 1
	logFrame.Visible = false
	logFrame.Parent = frame
	menu.logFrame = logFrame

	local logLabel = Instance.new("TextLabel")
	logLabel.Size = UDim2.new(1, 0, 1, 0)
	logLabel.BackgroundTransparency = 1
	logLabel.Font = Enum.Font.Code
	logLabel.TextSize = 10
	logLabel.TextWrapped = true
	logLabel.TextXAlignment = Enum.TextXAlignment.Left
	logLabel.TextYAlignment = Enum.TextYAlignment.Bottom
	logLabel.RichText = true
	logLabel.Text = ""
	logLabel.Parent = logFrame
	menu.logLabel = logLabel

	local status = makeLabel(frame, "", 10, THEME.muted, false, Enum.TextXAlignment.Center)
	status.AnchorPoint = Vector2.new(0, 1)
	status.Position = UDim2.new(0, 12, 1, -10)
	status.Size = UDim2.new(1, -24, 0, 14)
	menu.status = status

	menu.gui = gui
	menu.frame = frame
	menu.built = true
	gui.Parent = playerGui

	addRow("snipe", { kind = "toggle", label = "Auto snipe", key = "snipe" })
	addRow("snipe", { kind = "toggle", label = "Stand on line", key = "stand_line" })
	addRow("snipe", {
		kind = "cycle",
		label = "Priority",
		key = "priority",
		cycle = function()
			if cfg.priority == "value" then
				cfg.priority = "rare"
			elseif cfg.priority == "rare" then
				cfg.priority = "near"
			else
				cfg.priority = "value"
			end
		end,
	})
	addRow("snipe", { kind = "stepper", label = "Min cash / sec", key = "min_cash", min = 0, max = 100000, step = 50, suffix = "" })
	addRow("snipe", { kind = "stepper", label = "Extra delay", key = "extra_delay", min = 0, max = 5, step = 0.25, decimals = 2, suffix = "s" })
	addRow("snipe", {
		kind = "action",
		label = "Rescan herd",
		activate = function()
			refreshHerds(true)
			log("info", string.format("rescan -> %d entries", #herdEntries))
		end,
	})

	addRow("visual", { kind = "toggle", label = "Herd markers", key = "esp" })
	addRow("visual", { kind = "toggle", label = "Names", key = "esp_names" })
	addRow("visual", { kind = "toggle", label = "Tier", key = "esp_tier" })
	addRow("visual", { kind = "toggle", label = "Distance", key = "esp_distance" })
	addRow("visual", { kind = "stepper", label = "Marker range", key = "esp_range", min = 100, max = 3000, step = 100, suffix = "m" })
	addRow("visual", { kind = "stepper", label = "Max markers", key = "esp_max", min = 5, max = 100, step = 5 })
	addRow("visual", { kind = "toggle", label = "HUD stats", key = "stats" })

	addRow("farm", { kind = "toggle", label = "Equip best pets", key = "equip" })
	addRow("farm", { kind = "toggle", label = "Upgrade farm", key = "upgrade" })
	addRow("farm", { kind = "toggle", label = "Anti AFK", key = "antiafk" })
	addRow("farm", {
		kind = "action",
		label = "Run probe",
		activate = function()
			log("info", "probe  remotes:" .. tostring(Remotes ~= nil) .. " shared:" .. tostring(Shared ~= nil))
			log("info", "probe  herd:" .. tostring(Herd ~= nil) .. " scope:" .. tostring(ScopeReach ~= nil) .. " eggs:" .. tostring(Eggs ~= nil))
			log("info", "probe  herd entries:" .. tostring(#herdEntries) .. " stages:" .. tostring(#stageCache))
			if herdEntries[1] ~= nil then
				log("info", "probe  sample:" .. tostring(herdEntries[1].Id) .. " / " .. tostring(herdEntries[1].Name))
			end
		end,
	})
	addRow("farm", {
		kind = "action",
		label = "Reset settings",
		activate = function()
			for key, value in pairs(DEFAULTS) do
				cfg[key] = value
			end
			log("info", "settings reset")
		end,
	})

	selectTab("snipe")

	local dragging = false
	local dragStart = nil
	local frameStart = nil

	bar.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			dragging = true
			dragStart = input.Position
			frameStart = Vector2.new(frame.Position.X.Offset, frame.Position.Y.Offset)
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		if not dragging then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseMovement then
			local delta = input.Position - dragStart
			frame.Position = UDim2.fromOffset(frameStart.X + delta.X, frameStart.Y + delta.Y)
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			dragging = false
		end
	end)
end

local function setMenuOpen(open)
	if not menu.built then
		return
	end
	menuOpen = open
	menu.gui.Enabled = open
	if open then
		pcall(function()
			UserInputService.MouseBehavior = Enum.MouseBehavior.Default
			UserInputService.MouseIconEnabled = true
		end)
		refreshMenu()
		log("info", "menu open")
	else
		log("info", "menu closed")
	end
end

toggleMenu = function()
	buildMenu()
	if not menu.built then
		return
	end
	setMenuOpen(not menuOpen)
end

----------------------------------------------------------------------
-- HUD
----------------------------------------------------------------------
local hudGui = nil
local hudLabel = nil

local function buildHud()
	if hudGui ~= nil then
		return
	end
	local playerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if playerGui == nil then
		return
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "OutdoorHud"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 9996
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromOffset(430, 34)
	label.Position = UDim2.fromOffset(16, 12)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.Code
	label.TextSize = 11.5
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextYAlignment = Enum.TextYAlignment.Top
	label.TextColor3 = Color3.fromRGB(180, 230, 195)
	label.Text = ""
	label.Parent = gui
	gui.Parent = playerGui
	hudGui = gui
	hudLabel = label
end

----------------------------------------------------------------------
-- main loop
----------------------------------------------------------------------
local renderConn = nil
local terminated = false
local loopClock = 0
local shootClock = 0
local equipClock = 0
local upgradeClock = 0
local probeClock = 0

local function runEquip()
	if not truthy(cfg.equip) or Remotes == nil then
		return
	end
	local now = os.clock()
	if now - equipClock < 30 then
		return
	end
	equipClock = now
	local eggAction = Remotes:FindFirstChild("EggAction")
	if eggAction ~= nil then
		pcall(function()
			eggAction:FireServer("EquipBest")
		end)
	end
end

local function runUpgrade()
	if not truthy(cfg.upgrade) or Farm == nil or Remotes == nil then
		return
	end
	local now = os.clock()
	if now - upgradeClock < 3 then
		return
	end
	upgradeClock = now
	local remote = Remotes:FindFirstChild("FarmUpgrade")
	if remote == nil then
		return
	end
	local ok, plot = pcall(Farm.plotOf, LocalPlayer.UserId)
	if not ok or plot == nil then
		return
	end
	local level = tonumber(plot:GetAttribute("Level")) or 1
	local maxLevel = tonumber(plot:GetAttribute("MaxLevel")) or level
	local price = Farm.Prices and Farm.Prices[level + 1]
	local money = tonumber(LocalPlayer:GetAttribute("Money")) or 0
	if level < maxLevel and price ~= nil and money >= tonumber(price) then
		pcall(function()
			remote:FireServer()
		end)
		log("info", "farm upgrade fired")
		task.wait(1)
	end
end

local function step(dt)
	if terminated then
		return
	end
	loopClock = loopClock + dt
	if loopClock >= 0.15 then
		loopClock = 0
		refreshHerds(false)
		local cam = cameraNow()
		currentTarget = pickTarget(cam)
		if currentTarget ~= nil then
			targetPose = poseOf(currentTarget)
			if currentTarget ~= lastLoggedTarget then
				lastLoggedTarget = currentTarget
				log("info", string.format(
					"target %s  tier %s  cash %s  herd %d",
					entryLabel(currentTarget),
					entryTier(currentTarget),
					tostring(entryValue(currentTarget)),
					#herdEntries
				))
			end
		else
			targetPose = nil
			if #herdEntries > 0 then
				lastStatus = "herd found, no usable target"
			else
				lastStatus = "waiting for herd"
			end
		end
		requestSnipe()
	end

	local cam = cameraNow()
	updateMarkers(cam)
	runEquip()
	runUpgrade()

	if hudLabel ~= nil then
		hudLabel.Text = string.format(
			"outdoor  herd %d  target %s  shots %d  catches %d\n%s",
			#herdEntries,
			currentTarget ~= nil and entryLabel(currentTarget) or "none",
			shots,
			catches,
			lastStatus
		)
		hudGui.Enabled = truthy(cfg.stats) and not menuOpen
	end

	if menuOpen then
		probeClock = probeClock + dt
		if probeClock >= 0.35 then
			probeClock = 0
			refreshMenu()
		end
	end
end

buildMenu()
buildHud()

local stepErrors = 0
renderConn = RunService.RenderStepped:Connect(function(dt)
	local ok, err = pcall(step, dt)
	if not ok then
		stepErrors = stepErrors + 1
		if stepErrors <= 3 then
			log("danger", "step error: " .. tostring(err))
		end
	end
end)

----------------------------------------------------------------------
-- input
----------------------------------------------------------------------
local inputConn = UserInputService.InputBegan:Connect(function(input, processed)
	if MENU_KEYS[input.KeyCode] then
		toggleMenu()
		return
	end
	if processed then
		return
	end
	if not menuOpen then
		return
	end
	local list = rowsForTab(menu.tab)
	if #list == 0 then
		return
	end
	local index = 1
	for position, row in ipairs(list) do
		if row == menu.selected then
			index = position
			break
		end
	end
	if input.KeyCode == Enum.KeyCode.Down then
		menu.selected = list[(index % #list) + 1]
		refreshMenu()
	elseif input.KeyCode == Enum.KeyCode.Up then
		menu.selected = list[((index - 2) % #list) + 1]
		refreshMenu()
	elseif input.KeyCode == Enum.KeyCode.Return then
		if menu.selected ~= nil then
			pressRow(menu.selected)
		end
	end
end)

pcall(function()
	ContextActionService:BindActionAtPriority("OutdoorMenuKey", function(_, state)
		if state == Enum.UserInputState.Begin then
			toggleMenu()
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.ContextActionPriority.High.Value + 100,
		Enum.KeyCode.RightShift,
		Enum.KeyCode.RightControl,
		Enum.KeyCode.Insert,
		Enum.KeyCode.F2)
	log("ok", "menu keys bound")
end)

-- Always clickable tab, in case the executor does not deliver key input.
local function buildTabButton()
	local playerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if playerGui == nil then
		return
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "OutdoorTab"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 9998
	local button = Instance.new("TextButton")
	button.Size = UDim2.fromOffset(74, 22)
	button.Position = UDim2.fromOffset(16, 48)
	button.BackgroundColor3 = Color3.fromRGB(10, 12, 15)
	button.BackgroundTransparency = 0.2
	button.BorderSizePixel = 0
	button.Font = Enum.Font.GothamBold
	button.TextSize = 10
	button.TextColor3 = Color3.fromRGB(255, 200, 128)
	button.Text = "OUTDOOR"
	button.AutoButtonColor = false
	button.Parent = gui
	pcall(function()
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 5)
		corner.Parent = button
	end)
	button.MouseButton1Click:Connect(function()
		toggleMenu()
	end)
	gui.Parent = playerGui
end

buildTabButton()

----------------------------------------------------------------------
-- teardown
----------------------------------------------------------------------
local function terminate()
	if terminated then
		return
	end
	terminated = true

	if renderConn ~= nil then
		pcall(function()
			renderConn:Disconnect()
		end)
	end
	if inputConn ~= nil then
		pcall(function()
			inputConn:Disconnect()
		end)
	end
	for _, connection in ipairs(connections) do
		pcall(function()
			connection:Disconnect()
		end)
	end
	connections = {}
	pcall(function()
		ContextActionService:UnbindAction("OutdoorMenuKey")
	end)
	clearMarkers()
	if hudGui ~= nil then
		pcall(function()
			hudGui:Destroy()
		end)
		hudGui = nil
	end
	if menu.gui ~= nil then
		pcall(function()
			menu.gui:Destroy()
		end)
		menu.gui = nil
		menu.built = false
	end
	log("danger", "terminated")
end

-- expose a stop function without depending on getgenv
if type(getgenv) == "function" then
	pcall(function()
		getgenv().OutdoorStop = terminate
	end)
end

log("ok", "loaded v" .. VERSION .. " - press RightShift")
log("info", "if herd stays 0, open Log and press Run probe")
