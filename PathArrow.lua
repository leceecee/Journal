-- The path arrow, a setting (off at first): an arrow on the screen that walks you along the way on the
-- walking map (Nav.lua) to where the tracker's gold arrow points, round buildings and up stairs, turning as
-- you turn, with the yards and time left. The game's own gold arrow and the minimap stay as they are.
-- Drag it to move it. Where the game gives no position (inside instances), it hides.
local _, ns = ...

local SIZE = 60 -- the arrow's frame on the screen: Media\PathArrow.tga, 64 headings of 128 by 128, 8 a row
local FRAMES, COLUMNS = 64, 8
local CORNER = 5 -- yards from a corner of the path that count as having passed it
local OFF_PATH = 15 -- yards off the path that ask for a new one
local AGAIN = 2 -- seconds at least between asking for paths
local STALE = 15 -- seconds a path is kept while you walk it
local ARRIVED = 5 -- yards from the end: there

local frame
local target -- { c, x, y, label }; or { isHere = true, label }: a step taken where you stand, nowhere to walk
local path, step, pathKey, askedAt, pathAt = nil, 1, nil, 0, 0

local function IsOn()
	return ns.Setting("pathArrow") == true
end

local function Saved()
	JournalDB.pathArrow = JournalDB.pathArrow or {}
	return JournalDB.pathArrow
end

local function Here()
	local x, y, z, inst = UnitPosition("player")
	x, y, z, inst = ns.Readable(x), ns.Readable(y), ns.Readable(z), ns.Readable(inst) -- (nil while secret)
	if x and y and inst then
		if z == 0 then -- WoW Forever gives no height: your floor, followed as you go
			z = ns.Nav.Floor(inst, x, y)
		end
		return x, y, z, inst
	end
end

local function Distance(ax, ay, bx, by)
	return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
end

-- Yards from a spot to the segment a-b.
local function FromSegment(px, py, ax, ay, bx, by)
	local dx, dy = bx - ax, by - ay
	local l2 = dx * dx + dy * dy
	local u = l2 > 0 and math.max(0, math.min(1, ((px - ax) * dx + (py - ay) * dy) / l2)) or 0
	return Distance(px, py, ax + u * dx, ay + u * dy)
end

local function Ask(x, y, z, inst)
	askedAt = GetTime()
	local key = target
	ns.Nav.Want(inst, x, y, z, target.x, target.y, nil, function(points)
		if target ~= key then
			return -- the arrow went on meanwhile
		end
		path, step, pathAt = points or { { x = target.x, y = target.y } }, 1, GetTime() -- no way found: straight there
	end, true)
end

local function Clock(seconds)
	seconds = math.floor(seconds + 0.5)
	return seconds >= 60 and ("%d:%02d"):format(math.floor(seconds / 60), seconds % 60) or ("%ds"):format(seconds)
end

local function Update()
	if target and target.isHere then -- a teleport, or a crossing from where you stand: what to do, no way to walk
		frame.arrow:Hide()
		frame.text:SetText(target.label or "")
		frame.sub:SetText("")
		return
	end
	local x, y, z, inst = Here()
	local facing = ns.Readable(GetPlayerFacing())
	if not (target and x and facing) or inst ~= target.c then
		frame.arrow:Hide()
		frame.text:SetText("")
		frame.sub:SetText("")
		return
	end
	frame.arrow:Show()
	local key = ("%d:%.0f:%.0f"):format(target.c, target.x, target.y)
	if key ~= pathKey then
		pathKey, path = key, nil
		Ask(x, y, z, inst)
	end
	if path then
		while path[step + 1] and Distance(x, y, path[step].x, path[step].y) < CORNER do
			step = step + 1
		end
		local from = path[step - 1]
		local gap = from and FromSegment(x, y, from.x, from.y, path[step].x, path[step].y) or 0
		local now = GetTime()
		if (gap > OFF_PATH or now - pathAt > STALE) and now - askedAt > AGAIN and IsPlayerMoving() then
			Ask(x, y, z, inst) -- off the way, or long walked: a new one from here
		end
	end
	local corner = path and path[step] or target
	local left = Distance(x, y, corner.x, corner.y)
	for index = step + 1, path and #path or 0 do
		left = left + Distance(path[index - 1].x, path[index - 1].y, path[index].x, path[index].y)
	end
	-- world X runs north, Y west; the game's facing turns from north towards west, as a texture's rotation does
	-- the sheet's frame k points k / 64 of a turn to the left of ahead, drawn in perspective
	local turn = (math.atan2(corner.y - y, corner.x - x) - facing) / (2 * math.pi)
	local k = math.floor(turn * FRAMES + 0.5) % FRAMES
	local row, column = math.floor(k / COLUMNS), k % COLUMNS
	local rows = FRAMES / COLUMNS
	frame.arrow:SetTexCoord(column / COLUMNS, (column + 1) / COLUMNS, row / rows, (row + 1) / rows)
	local isThere = Distance(x, y, target.x, target.y) <= ARRIVED
	frame.arrow:SetAlpha(isThere and 0.4 or 1)
	frame.text:SetText(isThere and "Here" or ("%d yd, %s"):format(left, Clock(left / ns.Travel.Speed())))
	frame.sub:SetText(target.label or "")
end

local function Make()
	frame = CreateFrame("Frame", "JournalPathArrow", UIParent)
	frame:SetSize(SIZE * 2, SIZE * 0.8 + 30)
	frame:SetFrameStrata("MEDIUM")
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local point, _, relative, x, y = self:GetPoint()
		local saved = Saved()
		saved.point, saved.relative, saved.x, saved.y = point, relative, x, y
	end)
	frame:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:SetText("Journal's path arrow", 1, 1, 1)
		GameTooltip:AddLine("It walks you along the way to where the gold arrow points. Drag it to move it; turn it off in Journal's settings.", nil, nil, nil, true)
		GameTooltip:Show()
	end)
	frame:SetScript("OnLeave", function()
		GameTooltip:Hide()
	end)
	local saved = Saved()
	frame:SetPoint(saved.point or "TOP", UIParent, saved.relative or "TOP", saved.x or 0, saved.y or -120)
	frame.arrow = frame:CreateTexture(nil, "ARTWORK")
	frame.arrow:SetTexture("Interface\\AddOns\\Journal\\Media\\PathArrow")
	frame.arrow:SetSize(SIZE, SIZE)
	frame.arrow:SetPoint("TOP", 0, SIZE * 0.1) -- the art leaves room round the arrow for its shadow
	frame.text = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	frame.text:SetPoint("TOP", frame.arrow, "BOTTOM", 0, SIZE * 0.14)
	frame.sub = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	frame.sub:SetPoint("TOP", frame.text, "BOTTOM", 0, -1)
	local elapsed = 0
	frame:SetScript("OnUpdate", function(_, delta)
		elapsed = elapsed + delta
		if elapsed >= 0.05 then
			elapsed = 0
			Update()
		end
	end)
end

local function Apply()
	if IsOn() and target then
		if not frame then
			Make()
		end
		frame:Show()
	elseif frame then
		frame:Hide()
	end
end

-- Where the arrow walks you: a place (map and 0-1, or world yards), and what is said under it. nil: nowhere.
-- isHere: the step is taken where you stand (a teleport, a boat from the dock you are on): only what it
-- says is shown, not the way to where it takes you, which may be on another continent.
function ns.PathArrowTo(place, label, isHere)
	local spot = place and ns.Travel.Spot(place)
	if isHere and label then
		target = target and target.isHere and target.label == label and target or { isHere = true, label = label }
	elseif spot then
		local same = target and target.c == spot.c and math.abs(target.x - spot.x) < 1 and math.abs(target.y - spot.y) < 1
		target = same and target or { c = spot.c, x = spot.x, y = spot.y }
		target.label = label
	else
		target = nil
	end
	Apply()
end

ns.ApplyPathArrow = Apply
