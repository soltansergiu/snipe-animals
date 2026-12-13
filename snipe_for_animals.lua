-- Snipe For Animals :: outdoor suite
-- Version 1.1.0
-- In-game menu: RightShift
-- Needs only game:HttpGet + Drawing (optional: ESP needs Drawing)

local VERSION = "1.1.0"

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")
local VirtualUser = game:GetService("VirtualUser")

local LocalPlayer = Players.LocalPlayer

----------------------------------------------------------------------
-- Terminal
----------------------------------------------------------------------
local LOG_MAX = 160
local logLines = {}
local LOG_COLORS = {
	info = "rgb(150,165,185)",
	ok = "rgb(140,220,175)",
	warn = "rgb(255,186,110)",
	hit = "rgb(150,205,255)",
	danger = "rgb(255,140,120)",
}

local function log(kind, message)
	logLines[#logLines + 1] = {
		time = os.date("%H:%M:%S"),
		kind = kind or "info",
		text = tostring(message),
	}
	while #logLines > LOG_MAX do
		table.remove(logLines, 1)
	end
	print(string.format("[Snipe %s] %s", os.date("%H:%M:%S"), message))
end

log("ok", "boot v" .. VERSION)

----------------------------------------------------------------------
-- Config
----------------------------------------------------------------------
local DEFAULTS = {
	esp = 1,
	boxes = 1,
	names = 1,
	tiers = 1,
	distance = 1,
	hitbox = 0,
	hitbox_scale = 4,
	autoshoot = 0,
	autoscope = 0,
	shot_delay = 1.1,
	priority = "nearest",
	esp_range = 700,
	antiafk = 1,
	stats = 1,
	fovcircle = 1,
	fov = 320,
}

local cfg = {}
for key, value in pairs(DEFAULTS) do
	cfg[key] = value
end

local function truthy(value)
	return value == 1 or value == true or value == "1" or value == "true"
end

----------------------------------------------------------------------
-- Capability probe
----------------------------------------------------------------------
local hasDrawing = false
if type(Drawing) == "table" and type(Drawing.new) == "function" then
	local ok = pcall(function()
		local probe = Drawing.new("Square")
		probe:Remove()
		hasDrawing = true
	end)
end

local canMoveMouse = type(mousemoverel) == "function"
local canClick = type(mouse1click) == "function"
local canKey = type(keypress) == "function" and type(keyrelease) == "function"

log("info", string.format("executor  drawing %s  mouse-move %s  click %s  keys %s",
	hasDrawing and "yes" or "no",
	canMoveMouse and "yes" or "no",
	canClick and "yes" or "no",
	canKey and "yes" or "no"))

----------------------------------------------------------------------
-- Animal discovery
----------------------------------------------------------------------
local animals = {}
local animalClock = 0
local scanBudget = 0
local scanMisses = 0

local TRAIT_NAMES = {
	Rarity = true,
	Tier = true,
	Mutation = true,
	Cash = true,
	Income = true,
	Value = true,
	Size = true,
	Scale = true,
}

local FOLDER_HINTS = {
	animal = true,
	animals = true,
	herd = true,
	wild = true,
	wildlife = true,
	spawn = true,
	spawns = true,
	hunt = true,
}

local function readTrait(model, wanted)
	local children = model:GetChildren()
	for index = 1, #children do
		local child = children[index]
		if child.Name == wanted and (child:IsA("StringValue") or child:IsA("NumberValue") or child:IsA("IntValue")) then
			return tostring(child.Value)
		end
	end
	local ok, attributes = pcall(function()
		return model:GetAttributes()
	end)
	if ok and type(attributes) == "table" then
		for name, value in pairs(attributes) do
			if name == wanted then
				return tostring(value)
			end
		end
	end
	return nil
end

local function folderSuggestsAnimal(instance)
	local node = instance.Parent
	local depth = 0
	while node ~= nil and node ~= Workspace and depth < 4 do
		local lowered = string.lower(node.Name)
		for hint in pairs(FOLDER_HINTS) do
			if string.find(lowered, hint, 1, true) then
				return true
			end
		end
		node = node.Parent
		depth = depth + 1
	end
	return false
end

local function pickPart(model)
	local primary = model.PrimaryPart
	if primary ~= nil and primary:IsA("BasePart") then
		return primary
	end
	local head = model:FindFirstChild("Head")
	if head ~= nil and head:IsA("BasePart") then
		return head
	end
	local children = model:GetChildren()
	for index = 1, #children do
		local child = children[index]
		if child:IsA("BasePart") then
			return child
		end
	end
	return nil
end

local function scanAnimals()
	local now = os.clock()
	if now - animalClock < 1.5 then
		return
	end
	animalClock = now

	local found = {}
	local seenModels = {}
	local queue = { Workspace }
	local index = 1
	local scanned = 0
	scanBudget = 0

	while index <= #queue and scanned < 4000 do
		local node = queue[index]
		index = index + 1
		local ok, children = pcall(function()
			return node:GetChildren()
		end)
		if ok then
			for childIndex = 1, #children do
				local child = children[childIndex]
				scanned = scanned + 1
				if scanned > 4000 then
					break
				end
				queue[#queue + 1] = child
				if child:IsA("Model") and not seenModels[child] then
					seenModels[child] = true
					local rarity = readTrait(child, "Rarity") or readTrait(child, "Tier")
					local income = readTrait(child, "Cash") or readTrait(child, "Income")
					local part = nil
					if rarity ~= nil or income ~= nil then
						part = pickPart(child)
					elseif folderSuggestsAnimal(child) then
						part = pickPart(child)
					end
					if part ~= nil then
						found[#found + 1] = {
							model = child,
							part = part,
							rarity = rarity or "?",
							income = income or "?",
							name = child.Name,
						}
						if #found >= 120 then
							break
						end
					end
				end
			end
		end
	end

	scanBudget = scanned
	animals = found
	if #animals == 0 then
		scanMisses = scanMisses + 1
	else
		scanMisses = 0
	end
end

----------------------------------------------------------------------
-- Drawing layer
----------------------------------------------------------------------
local visuals = {}
local fovCircle = nil
local statusLine = nil
local tracerLine = nil

local function removeObject(object)
	if object == nil then
		return
	end
	pcall(function()
		object:Remove()
	end)
end

local function initOverlay()
	if not hasDrawing then
		return
	end
	pcall(function()
		fovCircle = Drawing.new("Circle")
		fovCircle.Thickness = 1
		fovCircle.NumSides = 48
		fovCircle.Radius = 320
		fovCircle.Filled = false
		fovCircle.Color = Color3.fromRGB(255, 214, 140)
		fovCircle.Transparency = 0.35
		fovCircle.Visible = true

		tracerLine = Drawing.new("Line")
		tracerLine.Thickness = 1.2
		tracerLine.Color = Color3.fromRGB(255, 200, 120)
		tracerLine.Transparency = 0.35
		tracerLine.Visible = false

		statusLine = Drawing.new("Text")
		statusLine.Size = 12
		statusLine.Font = 2
		statusLine.Outline = true
		statusLine.OutlineColor = Color3.fromRGB(0, 0, 0)
		statusLine.Color = Color3.fromRGB(160, 190, 170)
		statusLine.Visible = true
	end)
end

initOverlay()

local function createVisuals()
	if not hasDrawing then
		return nil
	end
	local v = {}
	local ok = pcall(function()
		v.box = Drawing.new("Square")
		v.box.Thickness = 1.4
		v.box.Filled = false
		v.box.Color = Color3.fromRGB(255, 200, 120)
		v.box.Visible = false

		v.nameText = Drawing.new("Text")
		v.nameText.Size = 14
		v.nameText.Font = 2
		v.nameText.Center = true
		v.nameText.Outline = true
		v.nameText.OutlineColor = Color3.fromRGB(0, 0, 0)
		v.nameText.Visible = false

		v.tierText = Drawing.new("Text")
		v.tierText.Size = 12
		v.tierText.Font = 2
		v.tierText.Center = true
		v.tierText.Outline = true
		v.tierText.OutlineColor = Color3.fromRGB(0, 0, 0)
		v.tierText.Color = Color3.fromRGB(255, 236, 170)
		v.tierText.Visible = false

		v.distText = Drawing.new("Text")
		v.distText.Size = 11
		v.distText.Font = 2
		v.distText.Center = true
		v.distText.Outline = true
		v.distText.OutlineColor = Color3.fromRGB(0, 0, 0)
		v.distText.Color = Color3.fromRGB(210, 220, 235)
		v.distText.Visible = false
	end)
	if not ok then
		return nil
	end
	return v
end

local function clearVisual(key)
	local v = visuals[key]
	if v == nil then
		return
	end
	for _, object in pairs(v) do
		removeObject(object)
	end
	visuals[key] = nil
end

----------------------------------------------------------------------
-- Hitbox expander
----------------------------------------------------------------------
local hitboxes = {}

local function clearHitbox(model)
	local entry = hitboxes[model]
	if entry ~= nil then
		pcall(function()
			entry.part:Destroy()
		end)
		hitboxes[model] = nil
	end
end

local function applyHitbox(animal)
	if not truthy(cfg.hitbox) or animal == nil then
		return
	end
	local model = animal.model
	local part = animal.part
	if model == nil or part == nil then
		return
	end
	local scale = math.clamp(tonumber(cfg.hitbox_scale) or 4, 1, 12)
	local existing = hitboxes[model]
	if existing ~= nil and existing.part.Parent ~= nil and existing.scale == scale then
		return
	end
	if existing ~= nil then
		pcall(function()
			existing.part:Destroy()
		end)
		hitboxes[model] = nil
	end
	pcall(function()
		local box = Instance.new("Part")
		box.Name = "hb"
		box.Size = part.Size * scale
		box.CFrame = part.CFrame
		box.Transparency = 1
		box.CanCollide = false
		box.CanQuery = true
		box.CanTouch = false
		box.Massless = true
		box.Anchored = false
		box.Parent = model
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = box
		weld.Part1 = part
		weld.Parent = box
		hitboxes[model] = { part = box, scale = scale }
	end)
end

----------------------------------------------------------------------
-- Targeting
----------------------------------------------------------------------
local target = nil

local function cameraSafe()
	return Workspace.CurrentCamera
end

local function pickTarget(camera)
	local origin = camera.CFrame.Position
	local maxRange = tonumber(cfg.esp_range) or 700
	local best = nil
	local bestScore = math.huge
	local priority = cfg.priority or "nearest"

	for _, animal in ipairs(animals) do
		local part = animal.part
		if part ~= nil and part.Parent ~= nil then
			local distance = (part.Position - origin).Magnitude
			if distance <= maxRange then
				local score = distance
				if priority == "rarest" then
					local rarity = tonumber(animal.rarity)
					score = rarity ~= nil and (1000 - rarity) or 900 + distance / 100
				end
				if score < bestScore then
					bestScore = score
					best = animal
				end
			end
		end
	end
	return best
end

----------------------------------------------------------------------
-- Menu
----------------------------------------------------------------------
local MENU_KEYS = {
	[Enum.KeyCode.RightShift] = true,
	[Enum.KeyCode.RightControl] = true,
	[Enum.KeyCode.Insert] = true,
	[Enum.KeyCode.F2] = true,
}
local MENU_KEY = Enum.KeyCode.RightShift
local PANEL_W = 366
local PANEL_H = 470

local THEME = {
	panel = Color3.fromRGB(8, 10, 13),
	titleBar = Color3.fromRGB(5, 6, 9),
	row = Color3.fromRGB(16, 19, 25),
	rowSelected = Color3.fromRGB(26, 31, 40),
	border = Color3.fromRGB(34, 40, 50),
	text = Color3.fromRGB(238, 242, 248),
	muted = Color3.fromRGB(128, 138, 152),
	accent = Color3.fromRGB(255, 214, 140),
	pillOff = Color3.fromRGB(38, 42, 52),
	thumbOff = Color3.fromRGB(136, 144, 160),
	thumbOn = Color3.fromRGB(8, 9, 12),
	chip = Color3.fromRGB(11, 13, 18),
}

local menu = {
	gui = nil,
	frame = nil,
	rows = {},
	contents = {},
	tabs = {},
	open = false,
	built = false,
	tab = "main",
	selectedRow = nil,
	refreshClock = 0,
}

local terminated = false
local terminate = nil
local renderConn = nil
local inputConn = nil

local function newLabel(parent, text, size, color, bold, align)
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

local function rowVisible(row)
	return row ~= nil and row.tab == menu.tab
end

local function visibleRows()
	local list = {}
	for _, row in ipairs(menu.rows) do
		if rowVisible(row) then
			list[#list + 1] = row
		end
	end
	return list
end

local refreshMenu

local function formatValue(row)
	if row.kind == "toggle" then
		return truthy(cfg[row.key]) and "ON" or "OFF"
	elseif row.kind == "stepper" then
		local value = tonumber(cfg[row.key]) or 0
		local decimals = row.decimals or 0
		return string.format("%." .. decimals .. "f%s", value, row.suffix or "")
	end
	return ""
end

local function stepRow(row, dir)
	if row.kind ~= "stepper" then
		return
	end
	local value = tonumber(cfg[row.key]) or 0
	value = value + dir * (row.step or 1)
	value = math.clamp(value, row.min or 0, row.max or value)
	cfg[row.key] = value
	log("info", string.format("%s -> %s", row.label, formatValue(row)))
end

local function pressRow(row)
	if row.kind == "toggle" then
		cfg[row.key] = truthy(cfg[row.key]) and 0 or 1
		log("info", string.format("%s -> %s", row.label, formatValue(row)))
	elseif row.kind == "action" then
		row.activate()
	elseif row.kind == "stepper" then
		stepRow(row, 1)
	elseif row.kind == "button" then
		row.activate()
	end
	refreshMenu()
end

local function addRow(tabKey, spec)
	local parent = menu.contents[tabKey]
	local button = Instance.new("TextButton")
	button.Size = UDim2.new(1, 0, 0, 30)
	button.BackgroundColor3 = THEME.row
	button.BorderSizePixel = 0
	button.Text = ""
	button.AutoButtonColor = false
	button.LayoutOrder = #menu.rows + 1
	button.Parent = parent
	pcall(function()
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0, 7)
		c.Parent = button
	end)

	local label = newLabel(button, spec.label, 12, THEME.text)
	label.Position = UDim2.fromOffset(14, 0)
	label.Size = UDim2.new(1, -150, 1, 0)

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
		text = spec.text,
		activate = spec.activate,
		button = button,
	}

	if spec.kind == "toggle" then
		row.valueLabel = newLabel(button, "OFF", 10.5, THEME.muted, true)
		row.valueLabel.AnchorPoint = Vector2.new(1, 0.5)
		row.valueLabel.Position = UDim2.new(1, -12, 0.5, 0)
		row.valueLabel.Size = UDim2.fromOffset(44, 20)
		row.valueLabel.TextXAlignment = Enum.TextXAlignment.Right
	elseif spec.kind == "stepper" then
		row.valueLabel = newLabel(button, "", 10.5, THEME.accent, true)
		row.valueLabel.AnchorPoint = Vector2.new(1, 0.5)
		row.valueLabel.Position = UDim2.new(1, -12, 0.5, 0)
		row.valueLabel.Size = UDim2.fromOffset(70, 20)
		row.valueLabel.TextXAlignment = Enum.TextXAlignment.Right
	else
		row.valueLabel = newLabel(button, "", 10.5, THEME.accent, true)
		row.valueLabel.AnchorPoint = Vector2.new(1, 0.5)
		row.valueLabel.Position = UDim2.new(1, -12, 0.5, 0)
		row.valueLabel.Size = UDim2.fromOffset(96, 20)
		row.valueLabel.TextXAlignment = Enum.TextXAlignment.Right
	end

	button.MouseButton1Click:Connect(function()
		menu.selectedRow = row
		pressRow(row)
	end)

	menu.rows[#menu.rows + 1] = row
	return row
end

local function selectTab(key)
	menu.tab = key
	for name, content in pairs(menu.contents) do
		content.Visible = name == key
	end
	if menu.logFrame then
		menu.logFrame.Visible = key == "log"
	end
	menu.selectedRow = visibleRows()[1]
	refreshMenu()
end

refreshMenu = function()
	if not menu.built then
		return
	end
	for _, row in ipairs(menu.rows) do
		local selected = row == menu.selectedRow
		row.button.BackgroundColor3 = selected and THEME.rowSelected or THEME.row
		if row.valueLabel then
			if row.kind == "toggle" then
				local on = truthy(cfg[row.key])
				row.valueLabel.Text = on and "ON" or "OFF"
				row.valueLabel.TextColor3 = on and THEME.accent or THEME.muted
			elseif row.kind == "stepper" then
				row.valueLabel.Text = formatValue(row)
			elseif row.text then
				row.valueLabel.Text = row.text()
			end
		end
	end
	for key, tab in pairs(menu.tabs) do
		if key == menu.tab then
			tab.TextColor3 = THEME.text
			tab.BackgroundColor3 = THEME.rowSelected
		else
			tab.TextColor3 = THEME.muted
			tab.BackgroundColor3 = THEME.titleBar
		end
	end
	if menu.status then
		menu.status.Text = string.format(
			"animals %d   target %s   scan %d   clicks %d   caught %d",
			#animals,
			target ~= nil and target.name or "none",
			scanBudget,
			clickCount,
			catchCount
		)
	end
	if menu.logLabel then
		local parts = {}
		local first = math.max(1, #logLines - 24)
		for index = first, #logLines do
			local line = logLines[index]
			parts[#parts + 1] = string.format(
				'<font color="%s">%s  %s</font>',
				LOG_COLORS[line.kind] or LOG_COLORS.info,
				line.time,
				line.text
			)
		end
		menu.logLabel.Text = table.concat(parts, "\n")
	end
end

local function setMenuOpen(open)
	if not menu.built then
		return
	end
	menu.open = open
	menu.gui.Enabled = open
	if open then
		pcall(function()
			UserInputService.MouseBehavior = Enum.MouseBehavior.Default
			UserInputService.MouseIconEnabled = true
		end)
		-- drop the held scope key so the game stops capturing the cursor
		if canKey then
			pcall(function()
				keyrelease(0x57)
				keyrelease(0x53)
			end)
		end
		refreshMenu()
		log("info", "menu open")
	else
		log("info", "menu closed")
	end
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
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Global

	local frame = Instance.new("Frame")
	frame.Size = UDim2.fromOffset(PANEL_W, PANEL_H)
	frame.Position = UDim2.fromOffset(28, 90)
	frame.BackgroundColor3 = THEME.panel
	frame.BorderSizePixel = 0
	frame.ClipsDescendants = true
	frame.ZIndex = 1
	frame.Parent = gui
	pcall(function()
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0, 11)
		c.Parent = frame
		local s = Instance.new("UIStroke")
		s.Color = THEME.border
		s.Thickness = 1
		s.Parent = frame
	end)

	local title = Instance.new("TextButton")
	title.Size = UDim2.new(1, 0, 0, 40)
	title.BackgroundColor3 = THEME.titleBar
	title.BorderSizePixel = 0
	title.Text = ""
	title.AutoButtonColor = false
	title.ZIndex = 4
	title.Parent = frame

	newLabel(title, "outdoor suite  v" .. VERSION, 11.5, THEME.muted, true).Position = UDim2.fromOffset(14, 0)
	local titleLabel = title:FindFirstChildOfClass("TextLabel")
	if titleLabel then
		titleLabel.Size = UDim2.fromOffset(240, 40)
	end

	local close = Instance.new("TextButton")
	close.Size = UDim2.fromOffset(24, 24)
	close.AnchorPoint = Vector2.new(1, 0.5)
	close.Position = UDim2.new(1, -10, 0.5, 0)
	close.BackgroundColor3 = THEME.row
	close.Text = "X"
	close.Font = Enum.Font.GothamBold
	close.TextSize = 11
	close.TextColor3 = THEME.muted
	close.BorderSizePixel = 0
	close.AutoButtonColor = false
	close.ZIndex = 5
	close.Parent = title
	close.MouseButton1Click:Connect(function()
		setMenuOpen(false)
	end)

	local tabBar = Instance.new("Frame")
	tabBar.Position = UDim2.fromOffset(10, 48)
	tabBar.Size = UDim2.new(1, -20, 0, 28)
	tabBar.BackgroundTransparency = 1
	tabBar.ZIndex = 4
	tabBar.Parent = frame
	local tabLayout = Instance.new("UIListLayout")
	tabLayout.FillDirection = Enum.FillDirection.Horizontal
	tabLayout.Padding = UDim.new(0, 5)
	tabLayout.Parent = tabBar

	local tabDefs = {
		{ key = "main", label = "Farm" },
		{ key = "visuals", label = "Visuals" },
		{ key = "log", label = "Log" },
	}

	for _, def in ipairs(tabDefs) do
		local tab = Instance.new("TextButton")
		tab.Size = UDim2.new(1 / 3, -4, 1, 0)
		tab.BackgroundColor3 = THEME.titleBar
		tab.BorderSizePixel = 0
		tab.Text = def.label
		tab.Font = Enum.Font.GothamBold
		tab.TextSize = 11
		tab.TextColor3 = THEME.muted
		tab.AutoButtonColor = false
		tab.ZIndex = 5
		tab.Parent = tabBar
		pcall(function()
			local c = Instance.new("UICorner")
			c.CornerRadius = UDim.new(0, 6)
			c.Parent = tab
		end)
		tab.MouseButton1Click:Connect(function()
			selectTab(def.key)
		end)
		menu.tabs[def.key] = tab

		local content = Instance.new("ScrollingFrame")
		content.Position = UDim2.fromOffset(10, 84)
		content.Size = UDim2.new(1, -20, 1, -126)
		content.BackgroundTransparency = 1
		content.BorderSizePixel = 0
		content.ScrollBarThickness = 3
		content.ScrollBarImageColor3 = THEME.border
		content.AutomaticCanvasSize = Enum.AutomaticSize.Y
		content.CanvasSize = UDim2.new(0, 0, 0, 0)
		content.Visible = def.key == "main"
		content.ZIndex = 3
		content.Parent = frame
		local layout = Instance.new("UIListLayout")
		layout.Padding = UDim.new(0, 4)
		layout.Parent = content
		menu.contents[def.key] = content
	end

	local status = newLabel(frame, "", 10, THEME.muted, false, Enum.TextXAlignment.Center)
	status.AnchorPoint = Vector2.new(0, 1)
	status.Position = UDim2.new(0, 12, 1, -14)
	status.Size = UDim2.new(1, -24, 0, 14)
	status.ZIndex = 5
	menu.status = status

	-- log panel
	local logFrame = Instance.new("Frame")
	logFrame.Position = UDim2.fromOffset(10, 84)
	logFrame.Size = UDim2.new(1, -20, 1, -126)
	logFrame.BackgroundTransparency = 1
	logFrame.Visible = false
	logFrame.ZIndex = 3
	logFrame.Parent = frame
	menu.logFrame = logFrame

	local logLabel = Instance.new("TextLabel")
	logLabel.Size = UDim2.new(1, 0, 1, 0)
	logLabel.BackgroundTransparency = 1
	logLabel.Font = Enum.Font.Code
	logLabel.TextSize = 10.5
	logLabel.TextWrapped = true
	logLabel.TextXAlignment = Enum.TextXAlignment.Left
	logLabel.TextYAlignment = Enum.TextYAlignment.Bottom
	logLabel.RichText = true
	logLabel.Text = ""
	logLabel.ZIndex = 4
	logLabel.Parent = logFrame
	menu.logLabel = logLabel

	menu.gui = gui
	menu.frame = frame

	---------------------------- rows
	addRow("main", { kind = "toggle", label = "Auto shoot", key = "autoshoot" })
	addRow("main", { kind = "toggle", label = "Auto scope", key = "autoscope" })
	addRow("main", { kind = "stepper", label = "Shot delay", key = "shot_delay", min = 0.2, max = 4, step = 0.1, decimals = 1, suffix = "s" })
	addRow("main", { kind = "toggle", label = "Hitbox expand", key = "hitbox" })
	addRow("main", { kind = "stepper", label = "Hitbox scale", key = "hitbox_scale", min = 1, max = 12, step = 1, suffix = "x" })
	addRow("main", {
		kind = "action",
		label = "Priority",
		text = function()
			return string.upper(cfg.priority)
		end,
		activate = function()
			cfg.priority = cfg.priority == "nearest" and "rarest" or "nearest"
			log("info", "priority -> " .. string.upper(cfg.priority))
		end,
	})
	addRow("main", { kind = "toggle", label = "Anti AFK", key = "antiafk" })

	addRow("visuals", { kind = "toggle", label = "ESP master", key = "esp" })
	addRow("visuals", { kind = "toggle", label = "Boxes", key = "boxes" })
	addRow("visuals", { kind = "toggle", label = "Names", key = "names" })
	addRow("visuals", { kind = "toggle", label = "Tier / rarity", key = "tiers" })
	addRow("visuals", { kind = "toggle", label = "Distance", key = "distance" })
	addRow("visuals", { kind = "toggle", label = "FOV ring", key = "fovcircle" })
	addRow("visuals", { kind = "stepper", label = "FOV radius", key = "fov", min = 60, max = 800, step = 20, suffix = " px" })
	addRow("visuals", { kind = "stepper", label = "ESP range", key = "esp_range", min = 50, max = 2000, step = 50, suffix = " m" })
	addRow("visuals", { kind = "toggle", label = "Stats panel", key = "stats" })

	addRow("main", {
		kind = "button",
		label = "TERMINATE",
		activate = function()
			if terminate then
				terminate()
			end
		end,
	})
	addRow("main", {
		kind = "button",
		label = "Reset settings",
		activate = function()
			for key, value in pairs(DEFAULTS) do
				cfg[key] = value
			end
			refreshMenu()
		end,
	})

	menu.built = true
	gui.Parent = playerGui

	-- floating button: works any time the cursor is free (never while scoped)
	local pillGui = Instance.new("ScreenGui")
	pillGui.Name = "OutdoorPill"
	pillGui.ResetOnSpawn = false
	pillGui.IgnoreGuiInset = true
	pillGui.DisplayOrder = 9998
	pillGui.Parent = playerGui

	local pill = Instance.new("TextButton")
	pill.Size = UDim2.fromOffset(78, 26)
	pill.Position = UDim2.new(1, -92, 0, 14)
	pill.BackgroundColor3 = THEME.titleBar
	pill.BorderSizePixel = 0
	pill.Text = "MENU"
	pill.Font = Enum.Font.GothamBold
	pill.TextSize = 11
	pill.TextColor3 = THEME.accent
	pill.AutoButtonColor = false
	pill.ZIndex = 90
	pill.Parent = pillGui
	pcall(function()
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0, 7)
		c.Parent = pill
		local s = Instance.new("UIStroke")
		s.Color = THEME.border
		s.Thickness = 1
		s.Parent = pill
	end)
	pill.MouseButton1Click:Connect(function()
		setMenuOpen(not menu.open)
	end)
	menu.pill = pill

	selectTab("main")
	setMenuOpen(false)

	---------------------------- drag
	local dragging = false
	local dragStart = nil
	local frameStart = nil

	title.InputBegan:Connect(function(input)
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

----------------------------------------------------------------------
-- ESP update
----------------------------------------------------------------------
local function updateVisuals(camera)
	if not hasDrawing then
		return
	end
	local maxRange = tonumber(cfg.esp_range) or 700
	local espOn = truthy(cfg.esp)
	local seen = {}

	for _, animal in ipairs(animals) do
		local part = animal.part
		if espOn and part ~= nil and part.Parent ~= nil then
			local key = animal.model
			seen[key] = true
			local v = visuals[key]
			if v == nil then
				v = createVisuals()
				if v ~= nil then
					visuals[key] = v
				end
			end
			if v ~= nil then
				local distance = (part.Position - camera.CFrame.Position).Magnitude
				local point, onScreen = camera:WorldToViewportPoint(part.Position)
				if distance <= maxRange and point.Z > 0 and onScreen then
					local height = math.clamp(1400 / math.max(distance, 1), 12, 240)
					local width = height * 0.6
					local x = point.X - width / 2
					local y = point.Y - height / 2

					v.box.Position = Vector2.new(x, y)
					v.box.Size = Vector2.new(width, height)
					v.box.Visible = truthy(cfg.boxes)
					v.box.Color = target == animal and Color3.fromRGB(140, 255, 170) or Color3.fromRGB(255, 200, 120)

					v.nameText.Text = animal.name
					v.nameText.Position = Vector2.new(point.X, y - 18)
					v.nameText.Visible = truthy(cfg.names)
					v.nameText.Color = target == animal and Color3.fromRGB(150, 255, 180) or Color3.fromRGB(240, 246, 255)

					v.tierText.Text = tostring(animal.rarity)
					v.tierText.Position = Vector2.new(point.X, y - 4)
					v.tierText.Visible = truthy(cfg.tiers)

					v.distText.Text = string.format("%d m", math.floor(distance))
					v.distText.Position = Vector2.new(point.X, y + height + 2)
					v.distText.Visible = truthy(cfg.distance)
				else
					v.box.Visible = false
					v.nameText.Visible = false
					v.tierText.Visible = false
					v.distText.Visible = false
				end
			end
		end
	end

	for key in pairs(visuals) do
		if not seen[key] then
			clearVisual(key)
		end
	end
end

----------------------------------------------------------------------
-- Auto shoot
----------------------------------------------------------------------
local clickCount = 0
local catchCount = 0
local lastShot = 0
local lastCaught = 0
local seenCatch = {}

local function countCatches()
	local now = os.clock()
	if now - lastCaught < 1 then
		return
	end
	lastCaught = now
	for _, animal in ipairs(animals) do
		if animal.part ~= nil and animal.part.Parent == nil and not seenCatch[animal.model] then
			seenCatch[animal.model] = true
			catchCount = catchCount + 1
			log("hit", "caught " .. animal.name)
		end
	end
end

local function runAutoShoot(camera, center)
	if not truthy(cfg.autoshoot) then
		return
	end
	if menu.open then
		return
	end
	if target == nil or target.part == nil or target.part.Parent == nil then
		return
	end

	local part = target.part
	local origin = camera.CFrame.Position
	local distance = (part.Position - origin).Magnitude
	if distance > (tonumber(cfg.esp_range) or 700) then
		return
	end

	if truthy(cfg.autoscope) and canKey then
		pcall(function()
			keypress(0x57)
		end)
	end

	camera.CFrame = CFrame.lookAt(origin, part.Position)

	local now = os.clock()
	local delay = tonumber(cfg.shot_delay) or 1.1
	if now - lastShot < delay then
		return
	end
	lastShot = now

	if canClick then
		pcall(function()
			mouse1click()
		end)
	else
		pcall(function()
			VirtualUser:CaptureController()
			VirtualUser:ClickButton1(Vector2.new(center.X, center.Y))
		end)
	end
	clickCount = clickCount + 1
	log("hit", string.format("shot %s  %.0f m", target.name, distance))
end

----------------------------------------------------------------------
-- Anti AFK
----------------------------------------------------------------------
local lastAfk = 0
local function runAntiAfk()
	if not truthy(cfg.antiafk) then
		return
	end
	local now = os.clock()
	if now - lastAfk < 45 then
		return
	end
	lastAfk = now
	pcall(function()
		VirtualUser:CaptureController()
		VirtualUser:ClickButton2(Vector2.new(0, 0))
	end)
	if canMoveMouse then
		pcall(function()
			mousemoverel(1, 0)
			mousemoverel(-1, 0)
		end)
	end
end

----------------------------------------------------------------------
-- Frame loop
----------------------------------------------------------------------
local aiClock = 0

renderConn = RunService.RenderStepped:Connect(function(dt)
	local camera = cameraSafe()
	if camera == nil then
		return
	end

	local viewport = camera.ViewportSize
	local center = Vector2.new(viewport.X / 2, viewport.Y / 2)

	scanAnimals()
	target = pickTarget(camera)
	countCatches()

	if target ~= nil then
		applyHitbox(target)
	end

	updateVisuals(camera)
	pcall(runAutoShoot, camera, center)
	runAntiAfk()

	-- while the menu is open, keep fighting the game for the cursor
	if menu.open then
		pcall(function()
			if UserInputService.MouseBehavior ~= Enum.MouseBehavior.Default then
				UserInputService.MouseBehavior = Enum.MouseBehavior.Default
			end
			if not UserInputService.MouseIconEnabled then
				UserInputService.MouseIconEnabled = true
			end
		end)
	end

	if fovCircle then
		fovCircle.Radius = tonumber(cfg.fov) or 320
		fovCircle.Position = center
		fovCircle.Visible = truthy(cfg.fovcircle)
	end

	if statusLine then
		statusLine.Text = string.format(
			"animals %d   target %s   clicks %d   caught %d",
			#animals,
			target ~= nil and target.name or "none",
			clickCount,
			catchCount
		)
		statusLine.Position = Vector2.new(16, 14)
		statusLine.Visible = truthy(cfg.stats)
	end

	aiClock = aiClock + dt
	if aiClock >= 0.25 then
		aiClock = 0
		if menu.open then
			refreshMenu()
		end
	end
end)

----------------------------------------------------------------------
-- Input
-- The game binds keys through ContextActionService while scoped, which is
-- why a normal InputBegan handler never sees RightShift. Two paths fire:
-- a high-priority CAS binding, and a raw InputBegan that ignores `processed`.
----------------------------------------------------------------------
local function toggleMenu()
	buildMenu()
	if not menu.built then
		return
	end
	setMenuOpen(not menu.open)
end

inputConn = UserInputService.InputBegan:Connect(function(input, processed)
	if MENU_KEYS[input.KeyCode] then
		toggleMenu()
		return
	end
	if processed then
		return
	end
	if not menu.open then
		return
	end
	if input.KeyCode == Enum.KeyCode.Down then
		local list = visibleRows()
		local index = 1
		for i, row in ipairs(list) do
			if row == menu.selectedRow then
				index = i
				break
			end
		end
		menu.selectedRow = list[(index % #list) + 1]
		refreshMenu()
	elseif input.KeyCode == Enum.KeyCode.Up then
		local list = visibleRows()
		local index = 1
		for i, row in ipairs(list) do
			if row == menu.selectedRow then
				index = i
				break
			end
		end
		menu.selectedRow = list[((index - 2) % #list) + 1]
		refreshMenu()
	elseif input.KeyCode == Enum.KeyCode.Return then
		if menu.selectedRow ~= nil then
			pressRow(menu.selectedRow)
		end
	elseif input.KeyCode == Enum.KeyCode.Right then
		if menu.selectedRow ~= nil then
			stepRow(menu.selectedRow, 1)
			refreshMenu()
		end
	elseif input.KeyCode == Enum.KeyCode.Left then
		if menu.selectedRow ~= nil then
			stepRow(menu.selectedRow, -1)
			refreshMenu()
		end
	end
end)

-- ContextActionService wins the key even when the game has its own binding.
-- That is the scope-mode problem: the game sinks the key before we see it.
pcall(function()
	local CAS = game:GetService("ContextActionService")
	CAS:BindActionAtPriority("OutdoorMenuKey", function(_, state)
		if state == Enum.UserInputState.Begin then
			toggleMenu()
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.ContextActionPriority.High.Value + 100,
		Enum.KeyCode.RightShift,
		Enum.KeyCode.RightControl,
		Enum.KeyCode.Insert,
		Enum.KeyCode.F2
	)
	log("ok", "menu keys bound: RightShift / RightCtrl / Insert / F2")
end)

-- last priority: run after the game's own camera/cursor step so our unlock wins
pcall(function()
	RunService:BindToRenderStep("OutdoorCursor", Enum.RenderPriority.Last.Value + 1, function()
		if not menu.open then
			return
		end
		pcall(function()
			if UserInputService.MouseBehavior ~= Enum.MouseBehavior.Default then
				UserInputService.MouseBehavior = Enum.MouseBehavior.Default
			end
			if not UserInputService.MouseIconEnabled then
				UserInputService.MouseIconEnabled = true
			end
		end)
	end)
end)

----------------------------------------------------------------------
-- Teardown
----------------------------------------------------------------------
terminate = function()
	if terminated then
		return
	end
	terminated = true
	if renderConn then
		pcall(function()
			renderConn:Disconnect()
		end)
	end
	if inputConn then
		pcall(function()
			inputConn:Disconnect()
		end)
	end
	pcall(function()
		RunService:UnbindFromRenderStep("OutdoorCursor")
	end)
	pcall(function()
		game:GetService("ContextActionService"):UnbindAction("OutdoorMenuKey")
	end)
	for key in pairs(visuals) do
		clearVisual(key)
	end
	for model in pairs(hitboxes) do
		clearHitbox(model)
	end
	for _, object in ipairs({ fovCircle, tracerLine, statusLine }) do
		removeObject(object)
	end
	fovCircle = nil
	tracerLine = nil
	statusLine = nil
	if menu.gui then
		pcall(function()
			menu.gui:Destroy()
		end)
	end
	log("danger", "terminated")
end

log("ok", "loaded - RightShift opens the menu")
log("info", "if animal count stays 0, send the Log tab text")
