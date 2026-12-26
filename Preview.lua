-- A small location map: where a quest goes, or where something is found. The rows beside
-- it choose the place, and so do the icons on it.
local _, ns = ...

local BAR_HEIGHT = 24
local PIN_SIZE = 20
-- Folded, a small map is only the arrow that opens it again. One choice for every small map,
-- kept for the character: folded on one page, folded on all.
local FOLD_KEY = "map preview"
local FOLDED_HEIGHT = 22
-- The game's own arrows, in the dark metal of the map's frame.
local ARROWS = { down = "hud-MainMenuBar-arrowdown", up = "hud-MainMenuBar-arrowup" }
local previews = setmetatable({}, { __mode = "k" })

local function IsFolded()
	return ns.IsFolded(FOLD_KEY)
end

-- The place worth seeing first: hand in, objective or pickup.
local function FirstSpot(questID, spots)
	local state = ns.QuestState(questID)
	if state == "active" then
		return C_QuestLog.IsComplete(questID) and spots[#spots] or spots[2] or spots[1]
	end
	return spots[1]
end

-- Prefer the map the player is on when a spot is on several maps.
local function MapOf(spot)
	local current = C_Map.GetBestMapForUnit("player")
	for _, place in ipairs(spot.places) do
		if place.map == current then
			return current
		end
	end
	return spot.places[1].map
end

local function PlaceOn(spot, mapID)
	for _, place in ipairs(spot.places) do
		if place.map == mapID then
			return place
		end
	end
	return spot.places[1]
end

local function SetWaypoint(place)
	if not C_Map.CanSetUserWaypointOnMap(place.map) then
		ns.Print("The game does not allow a pin on this map.")
		return
	end
	C_Map.SetUserWaypoint({ uiMapID = place.map, position = CreateVector2D(place.x, place.y) })
	-- Tracked: the gold arrow on the minimap and the tracked pin on the world map. Any marker in the
	-- world itself is the game's own In-game Navigation setting, which Journal leaves alone.
	C_SuperTrack.SetSuperTrackedUserWaypoint(true)
	ns.Print(("Map pin set on %s, %s at %.1f, %.1f."):format(place.giver, ns.MapName(place.map), place.x * 100, place.y * 100))
end
ns.SetWaypoint = SetWaypoint

-- Once the map is moved off the place's own map (into another zone, or out to the continent),
-- one button goes back there and one opens the map now shown on the World tab.
local function ShowAway(preview)
	local isAway = preview.home ~= nil and preview.mapID ~= preview.home
	preview.back:SetShown(isAway)
	preview.open:SetShown(isAway)
	if isAway then
		for _, pair in ipairs({ { preview.back, "Back to " .. ns.MapName(preview.home) }, { preview.open, ns.MapName(preview.mapID) .. " on the World tab" } }) do
			pair[1]:SetText(pair[2])
			pair[1]:SetWidth(pair[1]:GetFontString():GetStringWidth() + 20)
		end
	end
end

-- A quest shows all its stops, everything else only the chosen place.
local function Draw(preview, mapID)
	preview.mapID = mapID
	local entries = {}
	for _, spot in ipairs(preview.showsAll and preview.spots or { preview.spot }) do
		table.insert(entries, { id = spot.key, state = "spot", icon = spot.icon, note = spot.title .. ": " .. spot.name, places = spot.places })
	end
	preview.view:ShowMap(mapID, entries, preview.showsAll and preview.spot.key or nil)
	-- Track: a creature, node or place, to the World tab's Tracked list and Journal's tracker. A quest
	-- is tracked from its page's own Track button, so its stops have none here.
	preview.mark:SetShown(not (preview.spot.mark and preview.spot.mark.kind == "quest"))
	preview.mark:SetText(ns.IsMarked(preview.spot) and "Untrack" or "Track")
	for _, button in ipairs({ preview.mark, preview.full, preview.waypoint }) do -- their words, at any text size
		button:SetWidth(math.ceil(button:GetFontString():GetStringWidth()) + 12)
	end
	preview.caption:SetText(preview.spot.title == preview.spot.name and preview.spot.name or preview.spot.title .. ": " .. preview.spot.name)
	if preview.caption:IsTruncated() then -- no room beside the buttons: the place alone
		preview.caption:SetText(preview.spot.name)
	end
	ShowAway(preview)
end

local function ShowSpot(preview, spot)
	preview.spot, preview.home = spot, MapOf(spot)
	Draw(preview, preview.home)
end

-- Moves to a spot and pings it.
local function Select(preview, key)
	if preview.spots and preview.spots[key] then
		ShowSpot(preview, preview.spots[key])
		preview.view:Ping(preview.showsAll and key or nil)
	end
end

-- The chosen spot and map stay while key and state stay the same.
-- Returns false when there is nothing to show.
local function ShowSpots(preview, key, state, spots, first)
	preview:SetShown(#spots > 0)
	if #spots == 0 then
		preview.key, preview.spots, preview.spot = nil, nil, nil
		return false
	end
	preview.spots = spots
	if preview.key ~= key or preview.state ~= state then
		preview.key, preview.state = key, state
		ShowSpot(preview, first or spots[1])
	else
		preview.spot = spots[preview.spot.key] or spots[1]
		Draw(preview, preview.mapID)
	end
	return true
end

-- Returns false when the quest has no known place.
local function ShowQuest(preview, questID)
	local spots = ns.QuestSpots(questID)
	local state = ns.QuestState(questID) .. tostring(C_QuestLog.IsComplete(questID))
	preview.showsAll, preview.questID = true, questID
	return ShowSpots(preview, questID, state, spots, FirstSpot(questID, spots))
end

-- Ties rows with a spot to the map: a row without a page of its own moves the map when
-- clicked, the others get a small map pin for it. refresh() draws the rows again.
-- Without room for the map, the place opens on the World tab.
local function LinkRows(preview, entries, refresh, spots)
	for _, entry in ipairs(entries) do
		local key = entry.spot
		local spot = key and spots[key]
		if spot then
			local isCurrent = preview:IsShown() and preview.spot ~= nil and preview.spot.key == key
			local function GoThere()
				if preview:IsShown() then
					Select(preview, key)
					refresh()
				else
					ns.ShowPlace(spot)
				end
			end
			if entry.onClick and not entry.isPlace then
				entry.onMap, entry.isOnMap = GoThere, isCurrent
			else
				entry.isPlace, entry.onClick, entry.selected = true, GoThere, isCurrent
			end
		end
	end
	return entries
end

local function ShowFold(preview)
	local isFolded = IsFolded()
	preview.view:SetShown(not isFolded)
	for _, part in ipairs({ preview.caption, preview.mark, preview.full, preview.waypoint }) do
		part:SetShown(not isFolded) -- folded, only the arrow is left
	end
	local arrow = ARROWS[isFolded and "up" or "down"]
	preview.fold:SetNormalAtlas(arrow .. "-up")
	preview.fold:SetPushedAtlas(arrow .. "-down")
	preview.fold:SetHighlightAtlas(arrow .. "-highlight")
	preview.fold:ClearAllPoints()
	if isFolded then
		preview.fold:SetPoint("TOP", preview, "TOP", 0, -1)
	else
		preview.fold:SetPoint("CENTER", preview.view, "TOP", 0, 3) -- where the frame's ornament was
	end
end

-- height: the map's height unfolded (ns.PreviewHeight, or less where the page is short).
local function Resize(preview, width, height)
	if IsFolded() then
		height = math.max(height, ns.PreviewHeight(width, true))
	end
	preview.view:SetSize(width, height - BAR_HEIGHT)
	preview:SetSize(width, IsFolded() and FOLDED_HEIGHT or height)
	ShowFold(preview)
	if preview.key and not IsFolded() then
		ShowSpot(preview, preview.spot)
	end
end

local function ToggleFold()
	ns.SetFolded(FOLD_KEY, not IsFolded())
	for preview in pairs(previews) do
		local width = preview:GetWidth()
		Resize(preview, width, ns.PreviewHeight(width))
	end
	ns.RefreshBook() -- the pages make room for the maps, or take it back
end

-- onPick() is called after the player chose a place on the map itself.
function ns.CreatePreview(parent, onPick)
	local ui = ns.ui
	local preview = CreateFrame("Frame", nil, parent)
	-- Places that are not one quest's stops show only the chosen one.
	local function ShowPlaces(self, ...)
		self.showsAll, self.questID = false, nil
		return ShowSpots(self, ...)
	end
	preview.ShowQuest, preview.ShowSpots, preview.Resize, preview.Select, preview.LinkRows = ShowQuest, ShowPlaces, Resize, Select, LinkRows
	preview.waypoint = ui.CreateButton(preview, "Waypoint", function()
		SetWaypoint(PlaceOn(preview.spot, preview.mapID))
	end)
	ns.ui.AddTooltip(preview.waypoint, "Set the game's waypoint here: an arrow at the edge of your minimap")
	preview.waypoint:SetSize(70, 20)
	preview.waypoint:SetPoint("TOPRIGHT")
	ui.SetSmallFont(preview.waypoint)
	preview.full = ui.CreateButton(preview, "Open map", function()
		-- The game's own map; the page stays open. A quest shows all its stops there.
		local spots = {}
		for _, spot in ipairs(preview.showsAll and preview.spots or { preview.spot }) do
			table.insert(spots, spot)
		end
		ns.ShowOnGameMap(preview.mapID, { spots = spots, chosen = preview.spot })
	end)
	preview.full:SetSize(64, 20)
	ns.ui.AddTooltip(preview.full, "Show this on the game's map; the page stays open")
	preview.full:SetPoint("RIGHT", preview.waypoint, "LEFT", -2, 0)
	ui.SetSmallFont(preview.full)
	preview.mark = ui.CreateButton(preview, "Track", function()
		ns.ToggleMark(preview.spot)
		Draw(preview, preview.mapID)
	end)
	preview.mark:SetSize(64, 20)
	preview.mark:SetPoint("RIGHT", preview.full, "LEFT", -2, 0)
	ui.SetSmallFont(preview.mark)
	preview.mark:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText("Keep this place on your map until you remove it (Your marks)")
		GameTooltip:Show()
	end)
	preview.mark:SetScript("OnLeave", GameTooltip_Hide)
	preview.caption = ui.AddText(preview, ns.Font("GameFontNormal"))
	preview.caption:SetPoint("TOPLEFT", 2, -4)
	preview.caption:SetPoint("RIGHT", preview.mark, "LEFT", -6, 0)
	preview.caption:SetWordWrap(false)
	preview.view = ns.CreateMapView(preview, PIN_SIZE, function(mapID)
		Draw(preview, mapID)
	end, function(name)
		preview.label:SetText(name)
	end)
	function preview.view.onPin(pin)
		if preview.showsAll then
			preview.spot = preview.spots[pin.entries[1].id]
			Draw(preview, preview.mapID)
			preview.view:Ping(preview.spot.key)
			onPick()
		end
	end
	preview.view:SetPoint("TOPLEFT", 0, -BAR_HEIGHT)
	local top = CreateFrame("Frame", nil, preview.view)
	top:SetAllPoints()
	top:SetFrameLevel(preview.view:GetFrameLevel() + 30)
	preview.label = top:CreateFontString(nil, "OVERLAY", ns.Font("GameFontNormalOutline"))
	preview.label:SetPoint("TOPLEFT", 8, -8)
	preview.back = ui.CreateButton(top, "", function()
		Draw(preview, preview.home)
	end)
	preview.open = ui.CreateButton(top, "", function()
		ns.FocusZone(preview.mapID)
	end)
	for _, button in ipairs({ preview.back, preview.open }) do
		ui.SetSmallFont(button)
		button:SetHeight(20)
		button:Hide()
	end
	preview.back:SetPoint("BOTTOMLEFT", 6, 6)
	preview.open:SetPoint("BOTTOMRIGHT", -6, 6)
	preview.view.MoveOrnamentDown()
	preview.fold = CreateFrame("Button", nil, preview)
	preview.fold:SetSize(21, 19)
	preview.fold:SetFrameLevel(preview.view:GetFrameLevel() + 40) -- over the frame
	preview.fold:SetScript("OnClick", ToggleFold)
	preview.fold:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(IsFolded() and "Show the maps" or "Fold the maps away (on every page)", 1, 1, 1, 1, true)
		GameTooltip:Show()
	end)
	preview.fold:SetScript("OnLeave", GameTooltip_Hide)
	previews[preview] = true
	ShowFold(preview)
	return preview
end

-- The height that fits the shape of the game's maps; folded, the arrow's. unfolded: the map's
-- own height whatever the fold.
function ns.PreviewHeight(width, unfolded)
	if IsFolded() and not unfolded then
		return FOLDED_HEIGHT
	end
	return math.floor(width * 2 / 3) + BAR_HEIGHT
end
