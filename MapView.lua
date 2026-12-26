-- A map that can be zoomed with the mouse wheel and dragged. It is drawn here,
-- so the game's own map window is never used. The book and the map window each have one.
local _, ns = ...

local ARROW_INTERVAL = 0.05 -- seconds between player arrow updates
local MAX_TOOLTIP_QUESTS = 10
local MAX_ZOOM, ZOOM_STEP = 8, 1.25
local PULSES, PULSE_TIME = 3, 0.5 -- how a chosen place is pinged
local CLICK_SLOP = 4 -- moving less than this is still a click
local STATE_COLORS = { ready = { 0.25, 1, 0.25 }, active = { 1, 0.82, 0 }, later = { 1, 0.5, 0.25 } }

local SHOWN_STATES = { ready = true, later = true, spot = true }

-- Map art

local function GetTexture(view, list, index, layer)
	local texture = list[index]
	if not texture then
		texture = view.canvas:CreateTexture(nil, layer)
		list[index] = texture
	end
	texture:ClearAllPoints()
	texture:Show()
	return texture
end

local function HideFrom(list, first)
	for index = first, #list do
		list[index]:Hide()
	end
end

local function DrawTiles(view, layer)
	local columns = math.ceil(layer.layerWidth / layer.tileWidth)
	local files = C_Map.GetMapArtLayerTextures(view.mapID, 1) or {}
	for index, file in ipairs(files) do
		local texture = GetTexture(view, view.tiles, index, "BACKGROUND")
		texture:SetTexture(file, nil, nil, "TRILINEAR")
		texture:SetSize(layer.tileWidth, layer.tileHeight)
		texture:SetPoint("TOPLEFT", (index - 1) % columns * layer.tileWidth, -math.floor((index - 1) / columns) * layer.tileHeight)
	end
	HideFrom(view.tiles, #files + 1)
end

-- Pixels used in the last tile of a row, and the size of its image file.
local function LastTile(total, tileSize)
	local used = total % tileSize
	if used == 0 then
		used = tileSize
	end
	local file = 16
	while file < used do
		file = file * 2
	end
	return used, file
end

-- Unexplored land is drawn faded, so the whole zone shows and explored parts still stand out.
local UNEXPLORED_ALPHA = 0.6

-- The parts of a zone that are not explored yet: { textureWidth, textureHeight, offsetX, offsetY, fileDataIDs }.
local function UnexploredAreas(mapID, explored)
	local artID = C_Map.GetMapArtID and C_Map.GetMapArtID(mapID)
	local fog = artID and ns.MAP_FOG and ns.MAP_FOG[artID]
	local seen, areas = {}, {}
	for _, area in ipairs(explored) do
		seen[("%d,%d,%d,%d"):format(area.textureWidth, area.textureHeight, area.offsetX, area.offsetY)] = true
	end
	for key, files in (fog or ""):gmatch("([%d,]+):([%d,]+)") do
		if not seen[key] then
			local width, height, x, y = key:match("(%d+),(%d+),(%d+),(%d+)")
			local ids = {}
			for id in files:gmatch("%d+") do
				table.insert(ids, tonumber(id))
			end
			table.insert(areas, { textureWidth = tonumber(width), textureHeight = tonumber(height), offsetX = tonumber(x), offsetY = tonumber(y), fileDataIDs = ids, isUnexplored = true })
		end
	end
	return areas
end

-- Every part of a zone: explored ones as the game shows them, the others faded.
local function DrawExplored(view, layer)
	local explored = C_MapExplorationInfo.GetExploredMapTextures(view.mapID) or {}
	local areas = {}
	for _, area in ipairs(explored) do
		table.insert(areas, area)
	end
	for _, area in ipairs(UnexploredAreas(view.mapID, explored)) do
		table.insert(areas, area)
	end
	local count = 0
	for _, area in ipairs(areas) do
		local columns = math.ceil(area.textureWidth / layer.tileWidth)
		local lines = math.ceil(area.textureHeight / layer.tileHeight)
		for index = 1, area.isShownByMouseOver and 0 or columns * lines do
			local column, line = (index - 1) % columns, math.floor((index - 1) / columns)
			local width, fileWidth, height, fileHeight = layer.tileWidth, layer.tileWidth, layer.tileHeight, layer.tileHeight
			if column == columns - 1 then
				width, fileWidth = LastTile(area.textureWidth, layer.tileWidth)
			end
			if line == lines - 1 then
				height, fileHeight = LastTile(area.textureHeight, layer.tileHeight)
			end
			count = count + 1
			local texture = GetTexture(view, view.overlays, count, "ARTWORK")
			texture:SetDrawLayer("ARTWORK", area.isDrawOnTopLayer and 1 or 0)
			texture:SetTexture(area.fileDataIDs[index], nil, nil, "TRILINEAR")
			texture:SetAlpha(area.isUnexplored and UNEXPLORED_ALPHA or 1)
			texture:SetSize(width, height)
			texture:SetTexCoord(0, width / fileWidth, 0, height / fileHeight)
			texture:SetPoint("TOPLEFT", area.offsetX + column * layer.tileWidth, -(area.offsetY + line * layer.tileHeight))
		end
	end
	HideFrom(view.overlays, count + 1)
end

-- Position of a map point inside the view, in view units from its top left.
local function ToView(view, x, y)
	return view.left + x * view.drawWidth, view.top + y * view.drawHeight
end

local function Place(view, region, x, y)
	local viewX, viewY = ToView(view, x, y)
	region:ClearAllPoints()
	region:SetPoint("CENTER", view, "TOPLEFT", viewX, -viewY)
	return viewX >= 0 and viewX <= view:GetWidth() and viewY >= 0 and viewY <= view:GetHeight()
end

-- Centre the map when it is smaller than the view, otherwise keep the view filled.
local function Offset(viewSize, drawSize, center)
	if drawSize <= viewSize then
		return (viewSize - drawSize) / 2, 0.5
	end
	local offset = math.max(viewSize - drawSize, math.min(0, viewSize / 2 - center * drawSize))
	return offset, (viewSize / 2 - offset) / drawSize
end

-- Applies size, zoom and position to the art and everything on it.
local function Arrange(view)
	local width, height, layer = view:GetWidth(), view:GetHeight(), view.layer
	if not layer or width <= 0 or height <= 0 then
		return
	end
	local scale = math.min(width / layer.layerWidth, height / layer.layerHeight) * view.zoom
	view.drawWidth, view.drawHeight = layer.layerWidth * scale, layer.layerHeight * scale
	view.left, view.centerX = Offset(width, view.drawWidth, view.centerX)
	view.top, view.centerY = Offset(height, view.drawHeight, view.centerY)
	view.canvas:SetScale(scale)
	view.canvas:ClearAllPoints()
	view.canvas:SetPoint("TOPLEFT", view, "TOPLEFT", view.left / scale, -view.top / scale) -- offsets are scaled too
	for index, pin in ipairs(view.pins) do
		local isInside = index <= view.pinCount and Place(view, pin, pin.x, pin.y)
		pin:SetShown(isInside)
	end
	view.highlight:Hide()
	view.hoverID = nil
end

-- Quest icons

local function ShowPinTooltip(pin)
	local x = pin:GetCenter() -- open towards the side of the screen with room
	GameTooltip:SetOwner(pin, x and x > UIParent:GetWidth() / 2 and "ANCHOR_LEFT" or "ANCHOR_RIGHT")
	GameTooltip:SetText(pin.giver)
	local quests = {}
	for _, entry in ipairs(pin.entries) do
		if entry.state == "spot" then -- a stop of a quest, or a mark
			GameTooltip:AddLine(entry.note, 1, 1, 1, true)
		else
			table.insert(quests, entry)
		end
	end
	if pin.hasPlace then
		GameTooltip:AddLine(("%.1f, %.1f"):format(pin.x * 100, pin.y * 100), 0.8, 0.8, 0.8)
	end
	for index = 1, math.min(#quests, MAX_TOOLTIP_QUESTS) do
		local entry = quests[index]
		local r, g, b = unpack(STATE_COLORS[entry.state])
		-- One line a quest; a second one only for a note. A line with nothing on its left
		-- side does not take its own height in the tooltip, and the next one runs over it.
		GameTooltip:AddDoubleLine((ns.QuestName(entry.id, entry.level, entry.title)), ns.StateText(entry.state, entry.reason), 1, 0.82, 0, r, g, b)
		if entry.note and entry.note ~= "" then
			GameTooltip:AddLine("   " .. entry.note, 0.8, 0.8, 0.8)
		end
		local party = ns.PartyLine(entry.id) -- the others in your party on it
		if party then
			GameTooltip:AddLine("   " .. party, 0.8, 0.8, 0.8)
		end
	end
	if #quests > MAX_TOOLTIP_QUESTS then
		GameTooltip:AddLine(#quests - MAX_TOOLTIP_QUESTS == 1 and "1 more quest here" or ("%d more quests here"):format(#quests - MAX_TOOLTIP_QUESTS))
	end
	GameTooltip:Show()
end

local function GetPin(view, index)
	local pin = view.pins[index]
	if not pin then
		pin = CreateFrame("Frame", nil, view)
		pin:SetSize(view.pinSize, view.pinSize)
		pin:SetFrameLevel(view:GetFrameLevel() + 10)
		-- The icon takes the click itself (a click is not sure to pass through a frame that has
		-- the mouse) and hands it on to the map, a drag included. The wheel still reaches the map.
		pin:SetScript("OnMouseDown", function(_, button)
			view:GetScript("OnMouseDown")(view, button)
		end)
		pin:SetScript("OnMouseUp", function(_, button)
			view.hoverPin = pin
			view:GetScript("OnMouseUp")(view, button)
		end)
		pin.glow = pin:CreateTexture(nil, "BACKGROUND")
		pin.glow:SetAtlas("Waypoint-MapPin-Highlight")
		pin.glow:SetPoint("TOPLEFT", -10, 10)
		pin.glow:SetPoint("BOTTOMRIGHT", 10, -10)
		pin.icon = pin:CreateTexture(nil, "ARTWORK")
		pin.icon:SetAllPoints()
		pin.star = pin:CreateTexture(nil, "OVERLAY") -- on places the player marked
		pin.star:SetAtlas("Waypoint-MapPin-ChatIcon") -- a pin, not the star: the star means pursued
		pin.star:SetSize(view.pinSize * 0.65, view.pinSize * 0.65)
		pin.star:SetPoint("CENTER", pin, "TOPRIGHT", -1, -1)
		pin.party = pin:CreateTexture(nil, "OVERLAY") -- someone else in your party is on a quest here
		pin.party:SetAtlas("questlog-questtypeicon-group")
		pin.party:SetSize(view.pinSize * 0.55, view.pinSize * 0.55)
		pin.party:SetPoint("CENTER", pin, "TOPLEFT", 1, -1)
		pin.count = pin:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmallOutline") -- quests of icons put together
		pin.count:SetPoint("BOTTOMRIGHT", 5, -3)
		pin:SetScript("OnEnter", function(self)
			view.hoverPin = self
			ShowPinTooltip(self)
		end)
		pin:SetScript("OnLeave", function(self)
			if view.hoverPin == self then
				view.hoverPin = nil
			end
			GameTooltip:Hide()
		end)
		-- Three rings that shrink onto the icon, see Ping.
		pin.ring = pin:CreateTexture(nil, "OVERLAY")
		pin.ring:SetAtlas("Ping_Map_Whole_OnMyWay")
		pin.ring:SetPoint("CENTER")
		pin.ring:SetSize(view.pinSize * 1.6, view.pinSize * 1.6)
		pin.ring:SetAlpha(0)
		pin.pulse = pin.ring:CreateAnimationGroup()
		for index = 1, PULSES do
			local shrink = pin.pulse:CreateAnimation("Scale")
			shrink:SetOrder(index)
			shrink:SetDuration(PULSE_TIME)
			shrink:SetScaleFrom(3, 3)
			shrink:SetScaleTo(0.8, 0.8)
			local fade = pin.pulse:CreateAnimation("Alpha")
			fade:SetOrder(index)
			fade:SetDuration(PULSE_TIME)
			fade:SetFromAlpha(1)
			fade:SetToAlpha(0.1)
		end
		view.pins[index] = pin
	end
	return pin
end

-- Returns a function that moves a place onto the open map, or gives nil when
-- it does not belong there. Continents show the quests of all their zones.
local function Projector(mapID)
	local info = C_Map.GetMapInfo(mapID)
	local showsAll = info and info.mapType <= Enum.UIMapType.Continent
	local rects = {}
	return function(place)
		if place.map == mapID then
			return place.x, place.y
		end
		if rects[place.map] == nil then
			local placeInfo = C_Map.GetMapInfo(place.map)
			local left, right, top, bottom
			if showsAll or (placeInfo and placeInfo.parentMapID == mapID) then
				left, right, top, bottom = C_Map.GetMapRectOnMap(place.map, mapID)
			end
			rects[place.map] = left and right > left and { left, right, top, bottom } or false
		end
		local rect = rects[place.map]
		if rect then
			return rect[1] + (rect[2] - rect[1]) * place.x, rect[3] + (rect[4] - rect[3]) * place.y
		end
	end
end

-- How close two icons may come before they share one, in parts of the map: most of an icon's
-- width as the map is drawn now. Nil before the map has a size.
local function ClusterSize(view)
	local layer, width, height = view.layer, view:GetWidth(), view:GetHeight()
	if not layer or width <= 0 or height <= 0 then
		return nil
	end
	local scale = math.min(width / layer.layerWidth, height / layer.layerHeight) * view.zoom
	return view.pinSize * 0.8 / (layer.layerWidth * scale), view.pinSize * 0.8 / (layer.layerHeight * scale)
end

-- One icon for each giver, and one for givers whose icons would cover each other, with the
-- number of quests on it. Zooming in parts them again.
local function FillPins(view, entries, focusID)
	view.entries = entries
	local Project = Projector(view.mapID)
	local info = C_Map.GetMapInfo(view.mapID)
	local isWide = info and info.mapType <= Enum.UIMapType.Continent -- one icon a zone, in its middle
	local groups, byPlace = {}, {}
	for _, entry in ipairs(entries) do
		for _, place in ipairs(SHOWN_STATES[entry.state] and entry.places or {}) do
			local x, y = Project(place)
			local key, giver = ("%s/%.3f/%.3f"):format(place.giver, x or 0, y or 0), place.giver
			if x and isWide and place.map ~= view.mapID and not entry.isMark and entry.id ~= focusID then
				x, y = Project({ map = place.map, x = 0.5, y = 0.5 })
				key, giver = "zone" .. place.map, ns.MapName(place.map)
			end
			if x and x >= 0 and x <= 1 and y >= 0 and y <= 1 then
				local group = byPlace[key]
				if not group then
					group = { giver = giver, givers = 1, x = x, y = y, entries = {}, has = {}, isReady = false, isFocus = false, isMark = false,
						isZone = key:sub(1, 4) == "zone", zoneMap = key:sub(1, 4) == "zone" and place.map or nil }
					byPlace[key] = group
					table.insert(groups, group)
				end
				if not group.has[entry] then
					group.has[entry] = true
					table.insert(group.entries, entry)
				end
				group.isReady = group.isReady or entry.state ~= "later"
				-- A quest you can take or hand in sets the icon over one for later.
				if not group.atlas or (entry.state ~= "later" and not group.hasReadyIcon) then
					group.atlas = entry.icon or (type(entry.id) == "number" and ns.QuestAtlas(entry.id)) or "QuestNormal"
					group.hasReadyIcon = entry.state ~= "later"
				end
				group.isFocus = group.isFocus or entry.id == focusID
				group.isMark = group.isMark or entry.isMark or false
			end
		end
	end
	local limitX, limitY = ClusterSize(view)
	local clusters = {}
	for _, group in ipairs(groups) do
		local into
		for _, cluster in ipairs(limitX and not group.isFocus and clusters or {}) do
			if not cluster.isFocus and math.abs(cluster.x - group.x) < limitX and math.abs(cluster.y - group.y) < limitY then
				into = cluster
				break
			end
		end
		if into then
			into.givers = into.givers + 1
			for _, entry in ipairs(group.entries) do
				if not into.has[entry] then
					into.has[entry] = true
					table.insert(into.entries, entry)
				end
			end
			into.isReady = into.isReady or group.isReady
			into.isMark = into.isMark or group.isMark
			if group.isReady and into.atlas ~= group.atlas then -- what can be done now shows first
				into.atlas = group.atlas
			end
		else
			table.insert(clusters, group)
		end
	end
	view.pinCount = #clusters
	for index, cluster in ipairs(clusters) do
		local pin = GetPin(view, index)
		local quests = 0
		for _, entry in ipairs(cluster.entries) do
			quests = quests + (entry.state ~= "spot" and 1 or 0)
		end
		pin.giver = cluster.givers > 1 and ("%s and %d more nearby"):format(cluster.giver, cluster.givers - 1) or cluster.giver
		pin.entries, pin.x, pin.y, pin.givers, pin.zoneMap = cluster.entries, cluster.x, cluster.y, cluster.givers, cluster.zoneMap
		local info = view.mapID and C_Map.GetMapInfo(view.mapID)
		-- A place you can walk to: one giver on a zone's own map, not a zone or a cluster on a continent.
		pin.hasPlace = not cluster.isZone and cluster.givers == 1 and info ~= nil and info.mapType >= Enum.UIMapType.Zone
		pin.isReady, pin.isFocus, pin.isMark = cluster.isReady, cluster.isFocus, cluster.isMark
		pin.icon:SetAtlas(cluster.atlas)
		pin.icon:SetDesaturated(not pin.isReady)
		local isStanding = not pin.isReady and quests > 0 -- every quest here waits only for a standing: green
		for _, entry in ipairs(cluster.entries) do
			isStanding = isStanding and (entry.state == "spot" or (type(entry.id) == "number" and ns.NeedsStanding(entry.id)))
		end
		ns.TintForStanding(pin.icon, isStanding, nil, not pin.isReady)
		-- The quest you opened glows; one for the faction you watch, faintly and green.
		local isFavored = false
		for _, entry in ipairs(cluster.entries) do
			isFavored = isFavored or (entry.state == "ready" and entry.id and ns.WatchedRaise(entry.id) ~= nil)
		end
		pin.glow:SetShown(pin.isFocus or isFavored)
		pin.glow:SetVertexColor(pin.isFocus and 1 or 0.5, 1, pin.isFocus and 1 or 0.4)
		pin.glow:SetAlpha(pin.isFocus and 1 or 0.55)
		pin.star:SetShown(pin.isMark)
		local hasParty = false
		for _, entry in ipairs(cluster.entries) do
			hasParty = hasParty or (entry.state ~= "spot" and type(entry.id) == "number" and ns.PartyOn(entry.id) ~= nil) -- a spot's id is its number on the page
		end
		pin.party:SetShown(hasParty)
		pin.count:SetText((cluster.givers > 1 or cluster.isZone) and quests > 1 and quests or "")
		if pin.isFocus and focusID ~= view.focusID then
			view.centerX, view.centerY = pin.x, pin.y
		end
	end
	view.focusID = focusID
end

-- Draws the eye to the icons of an entry, or to all icons without one.
local function Ping(view, id)
	for index = 1, view.pinCount do
		local pin = view.pins[index]
		pin.pulse:Stop()
		for _, entry in ipairs(pin.entries) do
			if pin:IsShown() and (id == nil or entry.id == id) then
				pin.pulse:Play()
				break
			end
		end
	end
end

-- Mouse

local function CursorInView(view)
	local scale = view:GetEffectiveScale()
	local x, y = GetCursorPosition()
	return x / scale - view:GetLeft(), view:GetTop() - y / scale
end

local function CursorOnMap(view)
	local x, y = CursorInView(view)
	return (x - view.left) / view.drawWidth, (y - view.top) / view.drawHeight
end

local function IsOnMap(x, y)
	return x >= 0 and x <= 1 and y >= 0 and y <= 1
end

-- The point under the cursor stays where it is.
local function Zoom(view, direction)
	if not view.layer then
		return
	end
	local cursorX, cursorY = CursorInView(view)
	local x, y = CursorOnMap(view)
	local zoom = math.max(1, math.min(MAX_ZOOM, view.zoom * ZOOM_STEP ^ direction))
	local growth = zoom / view.zoom
	view.zoom = zoom
	view.centerX = x + (view:GetWidth() / 2 - cursorX) / (view.drawWidth * growth)
	view.centerY = y + (view:GetHeight() / 2 - cursorY) / (view.drawHeight * growth)
	if view.entries then -- icons that shared one part when there is room
		FillPins(view, view.entries, view.focusID)
	end
	Arrange(view)
end

-- Zooms in on an icon that stands for several givers, until they part.
local function ZoomOnPin(view, pin)
	local limit = ClusterSize(view)
	local x, y = pin.x, pin.y
	while view.zoom < MAX_ZOOM do
		view.zoom = math.min(MAX_ZOOM, view.zoom * ZOOM_STEP ^ 2)
		view.centerX, view.centerY = x, y
		FillPins(view, view.entries, view.focusID)
		local parted = true
		for index = 1, view.pinCount do
			local other = view.pins[index]
			parted = parted and not (other.x == x and other.y == y and other.givers > 1)
		end
		if parted or not limit then
			break
		end
	end
	Arrange(view)
end

local function StartDrag(view, button)
	if button == "LeftButton" and view.layer then
		local x, y = CursorInView(view)
		view.drag = { x = x, y = y, centerX = view.centerX, centerY = view.centerY }
	end
end

local function UpdateDrag(view)
	local drag = view.drag
	local x, y = CursorInView(view)
	local moveX, moveY = x - drag.x, y - drag.y
	if view.zoom > 1 and (drag.isMoving or math.abs(moveX) + math.abs(moveY) > CLICK_SLOP) then
		drag.isMoving = true
		view.centerX = drag.centerX - moveX / view.drawWidth
		view.centerY = drag.centerY - moveY / view.drawHeight
		Arrange(view)
	end
end

local function Click(view, button)
	local wasDragged = view.drag and view.drag.isMoving
	view.drag = nil
	if wasDragged or not view:IsMouseOver() then
		return
	end
	local pin = view.hoverPin
	if button == "LeftButton" and pin then
		if pin.zoneMap and pin.zoneMap ~= view.mapID then -- a zone's quests on a continent: open the zone
			PlaySound(SOUNDKIT.IG_ABILITY_PAGE_TURN)
			view.onOpenMap(pin.zoneMap)
			return
		end
		if pin.givers > 1 and view.zoom < MAX_ZOOM and view.entries then -- givers close together: part them
			PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
			ZoomOnPin(view, pin)
			return
		end
		if view.onPin then
			PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
			view.onPin(pin)
			return
		end
	end
	local info
	if button == "RightButton" then
		info = C_Map.GetMapInfo(view.mapID)
		info = info and C_Map.GetMapInfo(info.parentMapID)
	elseif view.layer then
		local x, y = CursorOnMap(view)
		info = IsOnMap(x, y) and C_Map.GetMapInfoAtPosition(view.mapID, x, y)
	end
	if info and info.mapID ~= view.mapID then
		PlaySound(SOUNDKIT.IG_ABILITY_PAGE_TURN)
		view.onOpenMap(info.mapID)
	end
end

-- Lights up the zone under the cursor, like the game's own map.
local function UpdateHighlight(view)
	local info, x, y
	if view:IsMouseOver() and not view.drag then
		x, y = CursorOnMap(view)
		info = IsOnMap(x, y) and C_Map.GetMapInfoAtPosition(view.mapID, x, y)
	end
	local hoverID = info and info.mapID ~= view.mapID and info.mapID or nil
	if hoverID == view.hoverID then
		return
	end
	view.hoverID = hoverID
	view.highlight:Hide()
	view.onHover(hoverID and info.name or ns.MapName(view.mapID))
	if hoverID then
		local file, atlas, right, bottom, width, height, left, top = C_Map.GetMapHighlightInfoAtPosition(view.mapID, x, y)
		if atlas and atlas ~= "" then
			view.highlight:SetAtlas(atlas)
		elseif file and file > 0 then
			view.highlight:SetTexture(file)
			view.highlight:SetTexCoord(0, right, 0, bottom)
		else
			return
		end
		local viewX, viewY = ToView(view, left, top)
		view.highlight:SetSize(width * view.drawWidth, height * view.drawHeight)
		view.highlight:ClearAllPoints()
		view.highlight:SetPoint("TOPLEFT", viewX, -viewY)
		view.highlight:Show()
	end
end

local function UpdateArrow(view)
	local position = C_Map.GetPlayerMapPosition(view.mapID, "player")
	local isInside = false
	if position then
		local x, y = position:GetXY()
		isInside = Place(view, view.arrow, x, y)
		view.arrow.icon:SetRotation(GetPlayerFacing() or 0)
	end
	view.arrow:SetShown(isInside)
end

local function Update(view, elapsed)
	if not view.layer then
		return
	end
	if view.drag then
		UpdateDrag(view)
	end
	view.elapsed = (view.elapsed or 0) + elapsed
	if view.elapsed >= ARROW_INTERVAL then
		view.elapsed = 0
		UpdateHighlight(view)
		UpdateArrow(view)
	end
end

-- Shows quests, or the places of one quest, on a map. Zoom and position are kept while the map stays the same.
local function ShowMap(view, mapID, entries, focusID)
	if mapID ~= view.mapID then
		view.mapID = mapID
		view.zoom, view.centerX, view.centerY, view.focusID = 1, 0.5, 0.5, nil
	end
	view.layer = (C_Map.GetMapArtLayers(mapID) or {})[1]
	view.canvas:SetShown(view.layer ~= nil)
	if view.layer then
		view.canvas:SetSize(view.layer.layerWidth, view.layer.layerHeight)
		DrawTiles(view, view.layer)
		DrawExplored(view, view.layer)
	end
	FillPins(view, view.layer and entries or {}, focusID)
	if not view.layer then
		HideFrom(view.pins, 1)
		view.arrow:Hide()
		view.highlight:Hide()
	end
	Arrange(view)
	view.onHover(ns.MapName(mapID))
end

-- onOpenMap(mapID) is called to open another map, onHover(name) to show a map's name.
-- view.onPin(pin) may be set for clicks on an icon.
function ns.CreateMapView(parent, pinSize, onOpenMap, onHover)
	local view = CreateFrame("Frame", nil, parent)
	view.pinSize, view.onOpenMap, view.onHover, view.ShowMap, view.Ping = pinSize, onOpenMap, onHover, ShowMap, Ping
	view.tiles, view.overlays, view.pins, view.pinCount = {}, {}, {}, 0
	view.zoom, view.centerX, view.centerY = 1, 0.5, 0.5
	view:SetClipsChildren(true)
	view:EnableMouse(true)
	view:EnableMouseWheel(true)
	view:SetScript("OnMouseWheel", Zoom)
	view:SetScript("OnMouseDown", StartDrag)
	view:SetScript("OnMouseUp", Click)
	view:SetScript("OnUpdate", Update)
	view:SetScript("OnSizeChanged", Arrange)
	view:SetScript("OnHide", function()
		view.drag = nil
	end)
	local back = view:CreateTexture(nil, "BACKGROUND")
	back:SetAllPoints()
	back:SetColorTexture(0.1, 0.08, 0.05)
	view.canvas = CreateFrame("Frame", nil, view)

	local top = CreateFrame("Frame", nil, view) -- above the map art, below the icons
	top:SetFrameLevel(view:GetFrameLevel() + 5)
	top:SetAllPoints()
	view.highlight = top:CreateTexture(nil, "ARTWORK")
	view.highlight:SetBlendMode("ADD")
	view.highlight:Hide()
	view.arrow = CreateFrame("Frame", nil, view)
	view.arrow:SetFrameLevel(view:GetFrameLevel() + 20)
	view.arrow:SetSize(22, 22)
	view.arrow.icon = view.arrow:CreateTexture(nil, "OVERLAY")
	view.arrow.icon:SetAtlas("MinimapArrow")
	view.arrow.icon:SetAllPoints()
	-- The frame of the quest log around the map, as around a quest, so the map does not end raw
	-- on the paper. Beside the view, as the view cuts off what reaches over its edge.
	view.border = CreateFrame("Frame", nil, parent, "QuestLogBorderFrameTemplate")
	view.border:ClearAllPoints()
	view.border:SetPoint("TOPLEFT", view, -3, 4)
	view.border:SetPoint("BOTTOMRIGHT", view, 3, -5)
	view.border:SetFrameLevel(view:GetFrameLevel() + 25)
	view:HookScript("OnShow", function()
		view.border:SetShown(not view.isFramed)
	end)
	view:HookScript("OnHide", function()
		view.border:Hide()
	end)
	-- The frame's ornament, moved from the middle of the top edge to the bottom edge, turned over:
	-- the top is then free for something else (the small maps' fold arrow).
	function view.MoveOrnamentDown()
		for _, region in ipairs({ view.border:GetRegions() }) do
			local atlas = region.GetAtlas and region:GetAtlas()
			if atlas and atlas:lower() == "questlog-frame-filigree" then
				local _, _, _, x, y = region:GetPoint(1)
				local ulx, uly, llx, lly, urx, ury, lrx, lry = region:GetTexCoord()
				region:ClearAllPoints()
				region:SetPoint("BOTTOM", view.border, "BOTTOM", x or 0, -(y or 0))
				region:SetTexCoord(llx, lly, ulx, uly, lrx, lry, urx, ury)
			end
		end
	end
	return view
end
