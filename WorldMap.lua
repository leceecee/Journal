-- The game's world map shows what your journal is after: where each quest you pinned is picked up,
-- the quests of a pinned chain, dungeon or zone, a pinned dungeon's entrance, and the places you
-- marked. Only Journal's own icons are added; the map's own settings and filters are left alone.
local _, ns = ...

local PIN_SIZE = 28
local SHOWN_STATES = { ready = true, later = true } -- quests in the log are on the map already
local MAX_TOOLTIP_LINES = 8

-- The quests on your list: { [questID] = true }. A quest you pinned, and every quest of a pinned
-- chain, dungeon (with the quests that lead to it) or zone.
function ns.WantedQuests()
	local wanted = {}
	for _, questID in ipairs(ns.PinnedQuests()) do
		wanted[questID] = true
	end
	for _, item in ipairs(ns.PlannedItems()) do
		for _, questID in ipairs(item.quests or {}) do
			wanted[questID] = true
		end
	end
	return wanted
end

-- What a page asked the game's map to show, until the map closes: { item, spots, chosen }.
local shown = nil

-- Everything to show: { title, name, icon, places, quests = { { id, state, reason } } }, one a giver
-- or a place; the same giver for several quests is one icon. With the setting off, only what a page
-- asked to show.
local function Wanted()
	local spots, byKey = {}, {}
	local function Spot(key, place, make)
		local spot = byKey[key]
		if not spot then
			spot = make()
			spot.place = place
			byKey[key] = spot
			table.insert(spots, spot)
		end
		return spot
	end
	-- What put each quest on the list: pinned itself, or a pinned chain, dungeon or zone.
	local because, items = {}, {}
	local isPursuits = ns.Setting("worldMapPursuits")
	if isPursuits then
		for _, questID in ipairs(ns.PinnedQuests()) do
			because[questID] = { kind = "quest", key = questID }
		end
		items = ns.PlannedItems()
	end
	if shown and shown.item then
		items = { shown.item, unpack(items) }
	end
	for _, item in ipairs(items) do
		for _, questID in ipairs(item.quests or {}) do
			because[questID] = because[questID] or item
		end
	end
	for questID in pairs(because) do
		local state, reason = ns.QuestState(questID)
		if SHOWN_STATES[state] then
			for _, place in ipairs(ns.QuestPlaces(questID)) do
				local key = ("%s/%d/%.3f/%.3f"):format(place.giver, place.map, place.x, place.y)
				local spot = Spot(key, place, function()
					return { name = place.giver, quests = {} }
				end)
				table.insert(spot.quests, { id = questID, state = state, reason = reason, because = because[questID] })
			end
		end
	end
	for _, item in ipairs(items) do
		if item.kind == "dungeons" and item.entrance then
			Spot("entrance/" .. item.key, item.entrance, function()
				return { name = item.name, title = "Entrance", icon = "Dungeon", item = item }
			end)
		end
	end
	-- A page's own places (a quest's stops, an entrance): the chosen one is pinged.
	for _, wanted in ipairs(shown and shown.spots or {}) do
		-- a stop you have passed goes, as a marked one does: the pick-up once the quest is in the log
		local isPassed = wanted.mark and ns.IsStopPassed and ns.IsStopPassed(wanted.mark)
		for _, place in ipairs(not isPassed and wanted.places or {}) do
			local spot = Spot("shown/" .. place.map .. "/" .. place.x .. "/" .. place.y, place, function()
				return { name = wanted.name, title = wanted.title ~= wanted.name and wanted.title or nil, icon = wanted.icon, shown = wanted }
			end)
			spot.isChosen = spot.isChosen or wanted == shown.chosen
		end
	end
	for _, mark in ipairs(isPursuits and ns.Marks() or {}) do
		for _, place in ipairs(mark.places) do
			Spot(mark.id .. "/" .. place.map .. "/" .. place.x .. "/" .. place.y, place, function()
				return { name = mark.name, title = mark.title, icon = mark.icon or "Waypoint-MapPin-Tracked", mark = mark }
			end)
		end
	end
	for _, spot in ipairs(spots) do
		local quests = spot.quests
		if quests then
			table.sort(quests, function(a, b)
				if (a.state == "ready") ~= (b.state == "ready") then
					return a.state == "ready"
				end
				return a.id < b.id
			end)
			spot.isReady = quests[1].state == "ready"
			spot.icon = ns.QuestAtlas(quests[1].id) -- the first, one you can take now if any
		end
	end
	return spots
end

ns.WorldMapSpots = Wanted -- for the tests

-- Where a place is on the map shown, as parts of its width and height, or nil when it is not on it.
-- A zone's own places, and on a continent or a parent map those of the maps inside it.
local function Projector(mapID)
	local rects = {}
	return function(place)
		if place.map == mapID then
			return place.x, place.y
		end
		if rects[place.map] == nil then
			local left, right, top, bottom = C_Map.GetMapRectOnMap(place.map, mapID)
			rects[place.map] = left and right > left and bottom > top and { left, right, top, bottom } or false
		end
		local rect = rects[place.map]
		if rect then
			return rect[1] + (rect[2] - rect[1]) * place.x, rect[3] + (rect[4] - rect[3]) * place.y
		end
	end
end

-- The icons

local provider, pins, used = nil, {}, 0

-- What shift-right-click takes off the map: the pins and marks behind the icon. A quest that is
-- there for a pinned chain, dungeon or zone goes with it: the tooltip says so first.
local function Removes(spot)
	local list, seen = {}, {}
	local function Add(thing, name)
		local key = thing.mark and "mark" or thing.shown and "shown" or (thing.kind .. "/" .. tostring(thing.key))
		if not seen[key] then
			seen[key] = true
			table.insert(list, { thing = thing, name = name })
		end
	end
	if spot.shown then
		Add({ shown = spot.shown }, "this place")
	elseif spot.mark then
		Add({ mark = spot.mark }, "what you track here")
	elseif spot.item then
		Add(spot.item, spot.item.name)
	end
	for _, quest in ipairs(spot.quests or {}) do
		local because = quest.because
		if because then
			local name = because.kind == "quest" and ns.QuestTitle(quest.id) or because.name
			if name then
				Add(because, name)
			end
		end
	end
	return list
end

local function Remove(spot)
	for _, entry in ipairs(Removes(spot)) do
		local thing = entry.thing
		if thing.shown then
			for index = #(shown and shown.spots or {}), 1, -1 do
				if shown.spots[index] == thing.shown then
					table.remove(shown.spots, index)
				end
			end
		elseif thing.mark then
			ns.ToggleMark({ mark = thing.mark.mark })
		else
			ns.Unpin(thing)
		end
	end
	ns.RefreshWorldMap()
	if ns.RefreshBook then
		ns.RefreshBook() -- the book shows the change too, when open
	end
end

-- The book opens over the map: the game's map is closed, as it is for its own quest pages.
local function OpenInJournal(spot)
	local quest = spot.quests and spot.quests[1]
	if WorldMapFrame and WorldMapFrame:IsShown() then
		HideUIPanel(WorldMapFrame)
	end
	if quest then
		ns.OpenQuest(quest.id)
	elseif spot.item then
		ns.OpenItem(spot.item)
	elseif spot.mark then
		ns.OpenMarks(spot.place and spot.place.map) -- on the zone of the mark clicked
	end
end

ns.WorldMapRemove, ns.WorldMapRemoves = Remove, Removes -- for the tests

local function ShowTooltip(pin)
	local spot = pin.spot
	GameTooltip:SetOwner(pin, "ANCHOR_RIGHT")
	GameTooltip:SetText(spot.name)
	if spot.title then
		GameTooltip:AddLine(spot.title, 1, 1, 1)
	end
	for index, quest in ipairs(spot.quests or {}) do
		if index > MAX_TOOLTIP_LINES then
			GameTooltip:AddLine(("And %d more."):format(#spot.quests - MAX_TOOLTIP_LINES), 0.7, 0.7, 0.7)
			break
		end
		local title, level = ns.QuestTitle(quest.id)
		local isReady = quest.state == "ready"
		if title then -- one the game has not named yet is left out until it answers
			GameTooltip:AddDoubleLine(ns.QuestName(quest.id, level, title), ns.StateText(quest.state, quest.reason),
				1, 0.82, 0, isReady and 0.4 or 0.7, isReady and 1 or 0.7, isReady and 0.4 or 0.7)
		end
	end
	GameTooltip:AddLine(" ")
	if not spot.shown then -- a page's own place: the page it came from is open already
		GameTooltip:AddLine("Click to open it in your journal", 0.6, 0.8, 1)
	end
	local removes = Removes(spot)
	if #removes > 0 then
		local names = {}
		for _, entry in ipairs(removes) do
			table.insert(names, entry.name)
		end
		GameTooltip:AddLine("Shift-right-click to remove: " .. table.concat(names, ", "), 0.6, 0.8, 1, true)
	end
	GameTooltip:Show()
end

local function GetPin(canvas, index)
	local pin = pins[index]
	if not pin then
		pin = CreateFrame("Button", nil, canvas)
		pin:SetSize(PIN_SIZE, PIN_SIZE)
		pin.icon = pin:CreateTexture(nil, "ARTWORK")
		pin.icon:SetAllPoints()
		pin.count = pin:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
		pin.count:SetPoint("TOPRIGHT", 4, 2)
		-- Three rings that shrink onto the place a page asked for, as on Journal's own maps.
		pin.ring = pin:CreateTexture(nil, "OVERLAY")
		pin.ring:SetAtlas("Ping_Map_Whole_OnMyWay")
		pin.ring:SetPoint("CENTER")
		pin.ring:SetSize(PIN_SIZE * 1.6, PIN_SIZE * 1.6)
		pin.ring:SetAlpha(0)
		pin.pulse = pin.ring:CreateAnimationGroup()
		for order = 1, 3 do
			local shrink = pin.pulse:CreateAnimation("Scale")
			shrink:SetOrder(order)
			shrink:SetDuration(0.5)
			shrink:SetScaleFrom(3, 3)
			shrink:SetScaleTo(0.8, 0.8)
			local fade = pin.pulse:CreateAnimation("Alpha")
			fade:SetOrder(order)
			fade:SetDuration(0.5)
			fade:SetFromAlpha(1)
			fade:SetToAlpha(0.1)
		end
		pin:SetScript("OnEnter", ShowTooltip)
		pin:SetScript("OnLeave", GameTooltip_Hide)
		pin:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		pin:SetScript("OnClick", function(self, button)
			if button == "RightButton" and IsShiftKeyDown() then
				Remove(self.spot)
			elseif self.spot.shown then
				return -- a page's own place: its page is open
			elseif button == "LeftButton" then
				OpenInJournal(self.spot)
			end
		end)
		pins[index] = pin
	end
	pin:SetParent(canvas)
	return pin
end

-- Keeps the icons one size on the screen whatever the zoom, as the game's own are.
local function PlacePins()
	local map = WorldMapFrame
	local canvas = map and map:GetCanvas()
	if not canvas then
		return
	end
	local scale = 1 / (map:GetCanvasScale() or 1)
	local width, height = canvas:GetWidth(), canvas:GetHeight()
	for index = 1, used do
		local pin = pins[index]
		pin:SetScale(scale)
		pin:ClearAllPoints()
		pin:SetPoint("CENTER", canvas, "TOPLEFT", width * pin.x / scale, -height * pin.y / scale)
	end
end

local function HidePins(first)
	for index = first, #pins do
		pins[index]:Hide()
	end
end

local function Draw()
	used = 0
	local map = WorldMapFrame
	local mapID = map and map:GetMapID()
	if not (mapID and (shown or ns.Setting("worldMapPursuits"))) then
		HidePins(1)
		return
	end
	local canvas = map:GetCanvas()
	local Project = Projector(mapID)
	for _, spot in ipairs(Wanted()) do
		local x, y = Project(spot.place)
		if x and x >= 0 and x <= 1 and y >= 0 and y <= 1 then
			used = used + 1
			local pin = GetPin(canvas, used)
			pin.spot, pin.x, pin.y = spot, x, y
			pin.icon:SetAtlas(spot.icon)
			pin.icon:SetDesaturated(spot.quests ~= nil and not spot.isReady) -- not yet: grey, as on Journal's map
			local isStanding = spot.quests ~= nil and not spot.isReady -- every quest here waits only for a standing: green
			for _, quest in ipairs(spot.quests or {}) do
				isStanding = isStanding and ns.NeedsStanding(quest.id)
			end
			ns.TintForStanding(pin.icon, isStanding, spot.quests ~= nil and not spot.isReady and 0.75 or 1, spot.quests ~= nil and not spot.isReady)
			pin.count:SetText(spot.quests and #spot.quests > 1 and #spot.quests or "")
			if spot.isChosen and shown and not shown.isPinged then
				pin.pulse:Play()
			end
			pin:SetFrameLevel(canvas:GetFrameLevel() + 2000) -- above the map's own icons
			pin:Show()
		end
	end
	HidePins(used + 1)
	PlacePins()
	if shown then
		shown.isPinged = true -- once, when the map opens
	end
end

-- Draws again soon, once, after any number of changes.
local isPending = false
function ns.RefreshWorldMap()
	if isPending or not (provider and WorldMapFrame:IsShown()) then
		return
	end
	isPending = true
	C_Timer.After(0, function()
		isPending = false
		pcall(Draw) -- the map is the game's: a fault here must not break it
	end)
end

local function AddProvider()
	if provider or not (WorldMapFrame and WorldMapFrame.AddDataProvider and MapCanvasDataProviderMixin) then
		return
	end
	provider = CreateFromMixins(MapCanvasDataProviderMixin)
	function provider:RefreshAllData()
		pcall(Draw)
	end
	function provider:RemoveAllData()
		HidePins(1)
	end
	function provider:OnCanvasScaleChanged()
		pcall(PlacePins)
	end
	WorldMapFrame:AddDataProvider(provider)
	WorldMapFrame:HookScript("OnHide", function()
		shown = nil -- a page's places go with the map
	end)
	-- What the journal is after changes as you pin, mark and do quests.
	for _, name in ipairs({ "TogglePlan", "Unpin", "ToggleMark", "ClearMarks", "ForgetQuestMarks", "ForgetStates" }) do
		if ns[name] then
			hooksecurefunc(ns, name, ns.RefreshWorldMap)
		end
	end
end

-- Opens the game's own map at mapID, with what a page asked for on it. what: { item } (a zone, chain
-- or dungeon: its quests to pick up and its entrance) or { spots, chosen } (places, the chosen pinged).
-- The map's quest list is closed, the way the map opens on its own; the game's settings stay as they are.
function ns.ShowOnGameMap(mapID, what)
	AddProvider()
	if not (provider and mapID) then
		return
	end
	shown = what
	if WorldMapFrame:IsShown() then
		WorldMapFrame:SetMapID(mapID)
	else
		OpenWorldMap(mapID)
	end
	if QuestMapFrame and QuestMapFrame:IsShown() and QuestMapFrame_Hide then
		QuestMapFrame_Hide()
	end
	pcall(Draw)
end

local watcher = CreateFrame("Frame")
watcher:SetScript("OnEvent", function(_, event, addon)
	if event == "PLAYER_LOGIN" or (event == "ADDON_LOADED" and addon == "Blizzard_WorldMap") then
		AddProvider()
	else -- a quest taken, handed in or dropped, or a level: what is on the list to pick up changes
		ns.ForgetStates() -- the map is drawn again with it
	end
end)
for _, event in ipairs({ "PLAYER_LOGIN", "ADDON_LOADED", "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED", "PLAYER_LEVEL_UP" }) do
	watcher:RegisterEvent(event)
end
