-- Journal's own quest tracker, in place of the game's objective tracker when its setting is on.
-- It shows the quests you track (the game's own list, so tracking from the game's quest log or map
-- works as before), the quests you marked to pick up, and folded under them the nearest quests you
-- can take in your zone. A quest's mark points the game's gold arrow at it (Journal's own guide,
-- flight points first); its title opens it in the book; shift-click takes it out of the tracker.
-- It never tracks or untracks a quest by itself. Off, the game's tracker is
-- left as it was.
local _, ns = ...

local WIDTH = 248 -- the game's tracker's own width, if it has none yet
local NEARBY = 5 -- pick-ups listed when "Pick-ups nearby" is open
local ITEM_SIZE = 26 -- a quest item's button
local ICON_SIZE = 15
local INDENT = 18 -- objectives sit under the title, past its mark
local HEADER_HEIGHT = 24
local GAP = 2 -- between lines
local BLOCK_GAP = 6 -- between quests
local COMPASS = "islands-queue-prop-compass" -- the mark of a creature, node or place you track
local MOVE_CHECK = 2 -- seconds between looks at which pick-ups are nearest, while you move

local tracker -- made the first time it is turned on
local rows, itemButtons = {}, {}
local isQueued, isPending -- a draw asked for; one left for the end of a fight
local hideAfterFight, showAfterFight
local lastNearby = "" -- the nearest pick-ups when last drawn
local isRetried -- the tracker had no place on the screen yet: drawn once more a moment later

local function Saved()
	JournalCharDB = JournalCharDB or {}
	JournalCharDB.tracker = JournalCharDB.tracker or {}
	return JournalCharDB.tracker
end

local function IsOn()
	return ns.Setting("questTracker") and ObjectiveTrackerFrame ~= nil
end

local function Color(color, fallback)
	return color or fallback
end
local WHITE = { r = 1, g = 1, b = 1 }
local function Yellow()
	return Color(NORMAL_FONT_COLOR, { r = 1, g = 0.82, b = 0 })
end
local function Grey()
	return Color(GRAY_FONT_COLOR, { r = 0.5, g = 0.5, b = 0.5 })
end
local function Paint(text, color)
	text:SetTextColor(color.r, color.g, color.b)
end

-- The game's tracker: hidden while Journal's shows. A frame with quest item buttons cannot be hidden
-- in a fight, so then it is only made invisible, and hidden when the fight is over.

local isHooked

local function HideGame()
	local game = ObjectiveTrackerFrame
	if not isHooked then
		isHooked = true
		game:HookScript("OnShow", function()
			if IsOn() then
				HideGame()
			end
		end)
	end
	showAfterFight = false
	if InCombatLockdown() then
		game:SetAlpha(0)
		hideAfterFight = true
	else
		game:Hide()
		hideAfterFight = false
	end
end

local function ShowGame()
	local game = ObjectiveTrackerFrame
	game:SetAlpha(1)
	hideAfterFight = false
	if InCombatLockdown() then
		showAfterFight = true
	else
		game:Show()
		showAfterFight = false
	end
end

-- What is listed

local function ZoneHere()
	local mapID = C_Map.GetBestMapForUnit("player")
	if not mapID then
		return nil
	end
	local zone = { kind = "zones", name = ns.MapName(mapID), quests = {} } -- as "You are here" finds it
	for _, item in ipairs(ns.Zones()) do
		zone = item.name == zone.name and item or zone
	end
	return zone, mapID
end

local function TitleText(questID)
	local title, level = ns.QuestTitle(questID)
	if not title then
		return nil
	end
	return (level or 0) > 0 and ("[%d] %s"):format(level, title) or title
end

-- "Grish Longrunner", or "Grish Longrunner, Thousand Needles" when not in your zone.
local function WhoText(place, mapID)
	if not place then
		return nil
	end
	local where = place.map ~= mapID and ns.MapName(place.map)
	return where and where ~= "" and (place.giver .. ", " .. where) or place.giver
end

-- Pick-ups shift-clicked away: left out of "Pick-ups nearby" until you track or mark the quest.
local function Ignored()
	local saved = Saved()
	saved.ignored = saved.ignored or {}
	return saved.ignored
end

local function PickUpSpot(questID)
	for _, spot in ipairs(ns.QuestSpots(questID)) do
		if spot.title == "Pick up" then
			return spot
		end
	end
end

-- Quests you track, as the game keeps them, in its order.
local function Tracked()
	local list = {}
	for index = 1, C_QuestLog.GetNumQuestWatches() do
		local questID = C_QuestLog.GetQuestIDForQuestWatchIndex(index)
		if questID then
			table.insert(list, questID)
		end
	end
	return list
end

-- Quests marked to pick up, nearest first. A mark goes by itself once the quest is in the log.
local function Marked()
	local list = {}
	for _, entry in ipairs(ns.Marks()) do
		local mark = entry.mark
		if mark.kind == "quest" and mark.stop == "Pick up" and not C_QuestLog.IsOnQuest(mark.key) then
			table.insert(list, { questID = mark.key, place = entry.places[1], spot = entry.spot })
		end
	end
	return ns.NearestFirst(list, function(item, Distance)
		return Distance(item.place.map, item.place.x, item.place.y)
	end)
end

-- Creatures, nodes and places you track, nearest first, each with its nearest place.
local function Things()
	local list = {}
	for _, entry in ipairs(ns.Marks()) do
		if entry.mark.kind ~= "quest" then
			local places = ns.NearestFirst(entry.places, function(place, Distance)
				return Distance(place.map, place.x, place.y)
			end)
			table.insert(list, { id = entry.id, entry = entry, place = places[1] })
		end
	end
	return ns.NearestFirst(list, function(item, Distance)
		return Distance(item.place.map, item.place.x, item.place.y)
	end)
end

local function FindThing(id)
	for _, item in ipairs(Things()) do
		if item.id == id then
			return item
		end
	end
end

-- The nearest quests you can take now in your zone: those its page lists under "Ready to pick up",
-- without the ones you marked, and a quest that can be done again only when you never did it.
local function Nearby(zone, marked)
	local isMarked, list = {}, {}
	for _, item in ipairs(marked) do
		isMarked[item.questID] = true
	end
	for _, questID in ipairs(zone and ns.ReadyQuestIDs(zone) or {}) do
		local info, place = ns.QUEST_INFO[questID], ns.QuestPlaces(questID)[1]
		local isAgain = info and info[6] and (C_QuestLog.IsQuestFlaggedCompleted(questID) or ns.EverHandedIn(questID))
		if place and not isMarked[questID] and not isAgain and not Ignored()[questID] then
			table.insert(list, { questID = questID, place = place })
		end
	end
	list = ns.NearestFirst(list, function(item, Distance)
		return Distance(item.place.map, item.place.x, item.place.y)
	end)
	-- Quests of one name from one giver (Forever's sealed crates) take one line: the nearest.
	local shown, seen = {}, {}
	for _, item in ipairs(list) do
		local key = (ns.QuestTitle(item.questID) or "") .. "/" .. item.place.giver
		if #shown < NEARBY and not seen[key] then
			seen[key] = true
			table.insert(shown, item)
		end
	end
	return shown
end

-- The way there: the game's own gold arrow, on the quest whose mark you clicked. When flying saves
-- ground, it points first to the nearest flight master whose flight point you have. When the quest is
-- done it moves on to the nearest of the rest. Journal moves the arrow only after a click of yours,
-- and lets go when you point it somewhere else yourself.

local ARRIVED = 30 -- yards from a flight master that count as being there

local applied -- what Journal last gave the game: "q:<questID>", or "w" for a waypoint
local waypoint -- the waypoint Journal set: { map, x, y }
local arrived = {} -- flight masters reached on this way: the arrow goes on past them

local function SameGuide(guide, questID, isPickUp)
	return guide ~= nil and guide.thing == nil and guide.questID == questID and (guide.isPickUp or false) == (isPickUp or false)
end

local function World(place)
	if C_Map.GetWorldPosFromMapPos and CreateVector2D then
		return C_Map.GetWorldPosFromMapPos(place.map, CreateVector2D(place.x, place.y))
	end
end

-- Yards between two places, or nil when they are not on one continent.
local function Gap(a, b)
	local continentA, spotA = World(a)
	local continentB, spotB = World(b)
	if continentA and continentA == continentB and spotA and spotB then
		return math.sqrt((spotA.x - spotB.x) ^ 2 + (spotA.y - spotB.y) ^ 2)
	end
end

local function PlayerPlace()
	local map = C_Map.GetBestMapForUnit("player")
	local position = map and C_Map.GetPlayerMapPosition(map, "player")
	return position and { map = map, x = position.x, y = position.y } or nil
end

-- Flight masters whose flight point this character has: { giver, map, x, y }.
local function KnownFlights()
	local side = UnitFactionGroup("player") == "Horde" and "H" or "A"
	local list = {}
	for mapID, services in pairs(ns.SERVICES) do
		for _, service in ipairs(services) do
			local kind, name, x, y, sides = unpack(service, 1, 5)
			if kind == "flight" and sides:find(side, 1, true) and ns.FlightStatus(name) == "known" then
				table.insert(list, { giver = name, map = mapID, x = x / 100, y = y / 100 })
			end
		end
	end
	return list
end

local function Closest(places, to)
	local best, bestGap
	for _, place in ipairs(places) do
		local gap = Gap(place, to)
		if gap and (not bestGap or gap < bestGap) then
			best, bestGap = place, gap
		end
	end
	return best, bestGap
end

-- Where a quest takes you next: to its giver to pick it up, to its hand-in once it is done, else to
-- the nearest place of what it asks for. nil when Journal does not know: the game's arrow knows.
local function NextPlace(questID, isPickUp)
	if isPickUp then
		return ns.QuestPlaces(questID)[1]
	elseif C_QuestLog.IsComplete(questID) then
		return ns.FinishPlaces(questID)[1]
	end
	local places = {}
	for _, goal in ipairs(ns.QuestGoals(questID)) do
		table.insert(places, goal.places[1])
	end
	return ns.NearestFirst(places, function(place, Distance)
		return Distance(place.map, place.x, place.y)
	end)[1]
end

-- The flight master to go to first, when the walk to it and from the one nearest the quest is
-- shorter than the walk all the way.
local function FlightFirst(destination)
	local here = destination and PlayerPlace()
	local direct = here and Gap(here, destination)
	if not direct then
		return nil
	end
	local flights = KnownFlights()
	local from, toFrom = Closest(flights, here)
	local to, toQuest = Closest(flights, destination)
	if from and to and from.giver ~= to.giver and not arrived[from.giver] and toFrom + toQuest < direct then
		if toFrom <= ARRIVED then
			arrived[from.giver] = true -- there: the arrow goes on to the quest while you choose the flight
			return nil
		end
		return from
	end
end

local function IsOurWaypoint()
	local point = waypoint and C_Map.HasUserWaypoint() and C_Map.GetUserWaypoint()
	return point ~= nil and point.uiMapID == waypoint.map and math.abs(point.position.x - waypoint.x) < 0.001 and math.abs(point.position.y - waypoint.y) < 0.001
end

-- Takes back what Journal gave the game: never a waypoint or quest you chose yourself.
local function Release()
	if applied == "w" and IsOurWaypoint() then
		C_Map.ClearUserWaypoint()
	elseif applied and applied ~= "w" and C_SuperTrack.GetSuperTrackedQuestID() == tonumber(applied:sub(3)) then
		C_SuperTrack.SetSuperTrackedQuestID(0)
	end
	applied, waypoint = nil, nil
end

-- thing: a creature, node or place you track, pointed to by its nearest place.
local function Point(questID, isPickUp, thing)
	local destination = thing and thing.place or NextPlace(questID, isPickUp)
	local isPlace = isPickUp or thing ~= nil
	local place = FlightFirst(destination) or (isPlace and destination) or nil
	if place and C_Map.CanSetUserWaypointOnMap(place.map) then
		if applied == "w" and waypoint and waypoint.map == place.map and waypoint.x == place.x and waypoint.y == place.y then
			return
		end
		local old = applied
		applied, waypoint = "w", { map = place.map, x = place.x, y = place.y }
		if old and old ~= "w" and C_SuperTrack.GetSuperTrackedQuestID() == tonumber(old:sub(3)) then
			C_SuperTrack.SetSuperTrackedQuestID(0)
		end
		C_Map.SetUserWaypoint({ uiMapID = place.map, position = CreateVector2D(place.x, place.y) })
		C_SuperTrack.SetSuperTrackedUserWaypoint(true)
	elseif not isPlace and applied ~= "q:" .. questID then
		if applied == "w" and IsOurWaypoint() then
			C_Map.ClearUserWaypoint()
		end
		applied, waypoint = "q:" .. questID, nil
		C_SuperTrack.SetSuperTrackedQuestID(questID)
	end
end

-- What the arrow can be on: the quests you track and the quests to pick up.
local function Candidates()
	local list = {}
	for _, questID in ipairs(Tracked()) do
		table.insert(list, { questID = questID })
	end
	for _, item in ipairs(Marked()) do
		table.insert(list, { questID = item.questID, isPickUp = true })
	end
	return list
end

local function Nearest(candidates)
	local here, best, bestGap = PlayerPlace(), nil, nil
	for _, candidate in ipairs(candidates) do
		local place = NextPlace(candidate.questID, candidate.isPickUp)
		local gap = here and place and Gap(here, place) or math.huge
		if not bestGap or gap < bestGap then
			best, bestGap = candidate, gap
		end
	end
	return best
end

-- Keeps the arrow on its way: on to the nearest of the rest once its quest is done or gone.
local function UpdateGuide()
	local saved = Saved()
	local guide = saved.guide
	if not guide then
		return
	end
	local thing = guide.thing and FindThing(guide.thing)
	if thing then
		Point(nil, nil, thing)
		return
	end
	local candidates, isThere = Candidates(), false
	for _, candidate in ipairs(candidates) do
		isThere = isThere or SameGuide(guide, candidate.questID, candidate.isPickUp)
	end
	if not isThere then
		guide = Nearest(candidates)
		saved.guide = guide and { questID = guide.questID, isPickUp = guide.isPickUp } or nil
		wipe(arrived)
		if not guide then
			Release()
			return
		end
	end
	Point(guide.questID, guide.isPickUp)
end

local function ToggleThing(id)
	local saved = Saved()
	Release()
	wipe(arrived)
	if saved.guide and saved.guide.thing == id then
		saved.guide = nil
		PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
	else
		saved.guide = { thing = id }
		PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
		UpdateGuide()
	end
	ns.DrawTracker()
end

local function ToggleGuide(questID, isPickUp)
	local saved = Saved()
	Release()
	wipe(arrived)
	if SameGuide(saved.guide, questID, isPickUp) then
		saved.guide = nil
		PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
	else
		saved.guide = { questID = questID, isPickUp = isPickUp or nil }
		PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
		UpdateGuide()
	end
	ns.DrawTracker()
end

-- The arrow moved in the game, by its map or quest log: Journal follows a quest you chose there, and
-- lets go for a waypoint of yours or none.
local function OnSuperTrack()
	local saved = Saved()
	if not saved.guide then
		return
	end
	local questID = C_SuperTrack.GetSuperTrackedQuestID() or 0
	local isWaypoint = C_SuperTrack.IsSuperTrackingUserWaypoint and C_SuperTrack.IsSuperTrackingUserWaypoint()
	if (questID ~= 0 and applied == "q:" .. questID) or (applied == "w" and isWaypoint and IsOurWaypoint()) then
		return -- Journal's own
	end
	if questID ~= 0 and C_QuestLog.IsOnQuest(questID) and not isWaypoint then
		saved.guide, applied, waypoint = { questID = questID }, "q:" .. questID, nil
	elseif questID == 0 and not isWaypoint and saved.guide.questID and not C_QuestLog.IsOnQuest(saved.guide.questID) then
		applied, waypoint = nil, nil
		UpdateGuide() -- handed in: the game let go of it, the arrow goes on
	else
		saved.guide, applied, waypoint = nil, nil, nil
	end
	ns.DrawTracker()
end

-- Quests against the clock: the time left, as the game gives it, counted down every second.

local deadlines = {} -- [questID] = GetTime() when the time runs out

local function ReadTimer(questID)
	local total, elapsed
	if C_QuestLog.GetTimeAllowed then
		total, elapsed = C_QuestLog.GetTimeAllowed(questID)
	end
	if total and elapsed and total > 0 then
		deadlines[questID] = GetTime() + total - elapsed
	else
		deadlines[questID] = nil
	end
	return deadlines[questID] ~= nil
end

local function TimerText(questID)
	local left = math.max(0, math.floor((deadlines[questID] or 0) - GetTime()))
	local hours, minutes, seconds = math.floor(left / 3600), math.floor(left / 60) % 60, left % 60
	local clock = hours > 0 and ("%d:%02d:%02d"):format(hours, minutes, seconds) or ("%d:%02d"):format(minutes, seconds)
	return TIME_REMAINING .. " " .. clock
end

-- Timed quests in the log that you do not track: the game never hides a timer, so neither does Journal.
local function UntrackedTimers(tracked)
	local isTracked, list = {}, {}
	for _, questID in ipairs(tracked) do
		isTracked[questID] = true
	end
	for index = 1, C_QuestLog.GetNumQuestLogEntries() do
		local info = C_QuestLog.GetInfo(index)
		if info and not info.isHeader and info.questID and not isTracked[info.questID] and ReadTimer(info.questID) then
			table.insert(list, info.questID)
		end
	end
	return list
end

-- Lines

local function OpenQuest(questID)
	return function(_, button)
		if button == "LeftButton" and IsShiftKeyDown() and C_QuestLog.IsOnQuest(questID) then
			C_QuestLog.RemoveQuestWatch(questID) -- as on the game's tracker
		elseif button == "LeftButton" then
			ns.OpenQuest(questID)
		end
	end
end

local function GuideTip(isGuided)
	return isGuided and "Stop showing the way" or "Track: the gold arrow shows you the way there"
end

-- The lines of one tracked quest: its mark as the book has it, its title, then what is left to do,
-- or who to hand it in to.
local function AddQuest(specs, questID, mapID)
	local title = TitleText(questID)
	if not title then
		return
	end
	local index = C_QuestLog.GetLogIndexForQuestID(questID)
	local link, icon = nil, nil
	if index then
		link, icon = GetQuestLogSpecialItemInfo(index)
	end
	local isComplete = C_QuestLog.IsComplete(questID)
	-- Coloured as the game's tracker colours it. The game knows this only of quests in the log.
	local difficulty = C_PlayerInfo and C_PlayerInfo.GetContentDifficultyQuestForPlayer and C_PlayerInfo.GetContentDifficultyQuestForPlayer(questID)
	local color = difficulty and GetDifficultyColor and GetDifficultyColor(difficulty)
	table.insert(specs, { kind = "title", key = "q" .. questID, text = title, atlas = ns.QuestAtlas(questID, true), isGray = not isComplete, color = color, onClick = OpenQuest(questID), isGuided = SameGuide(Saved().guide, questID), tip = GuideTip(SameGuide(Saved().guide, questID)), onIcon = function()
		ToggleGuide(questID)
	end, item = link and { link = link, icon = icon, index = index } })
	if ReadTimer(questID) then -- a delivery against the clock is ready to hand in from the start
		table.insert(specs, { kind = "line", text = TimerText(questID), timer = questID })
	end
	if C_QuestLog.IsFailed and C_QuestLog.IsFailed(questID) then
		table.insert(specs, { kind = "line", text = FAILED, color = RED_FONT_COLOR })
	elseif isComplete then
		local who = WhoText(ns.FinishPlaces(questID)[1], mapID)
		table.insert(specs, { kind = "line", text = who and (QUEST_WATCH_QUEST_READY .. ": " .. who) or QUEST_WATCH_QUEST_READY })
	else
		local objectives = C_QuestLog.GetQuestObjectives(questID) or {}
		for _, objective in ipairs(objectives) do
			if objective.text and objective.text ~= "" then
				table.insert(specs, { kind = "line", text = "- " .. objective.text, color = objective.finished and Grey() or nil })
			end
		end
		if not objectives[1] and index then
			local _, goal = GetQuestLogQuestText(index)
			if goal and goal ~= "" then
				table.insert(specs, { kind = "line", text = "- " .. goal })
			end
		end
	end
	table.insert(specs, { kind = "gap" })
end

local function Ignore(questID)
	Ignored()[questID] = true
	PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
	ns.DrawTracker()
end

local function AddPickUp(specs, item, mapID, isMarked)
	local title = TitleText(item.questID)
	if not title then
		return
	end
	local spot = item.spot or PickUpSpot(item.questID)
	local isGuided = isMarked and SameGuide(Saved().guide, item.questID, true)
	table.insert(specs, {
		kind = "pickup", key = "p" .. item.questID, text = title, atlas = ns.QuestAtlas(item.questID), isGuided = isGuided,
		-- shift-click: out of the tracker (to pick up: its mark goes; nearby: left out until tracked)
		onClick = function(_, button)
			if button == "LeftButton" and IsShiftKeyDown() then
				if isMarked then
					ns.ToggleMark(spot)
				else
					Ignore(item.questID)
				end
			elseif button == "LeftButton" then
				ns.OpenQuest(item.questID)
			end
		end,
		tip = GuideTip(isGuided),
		onIcon = spot and function()
			if not isMarked then
				ns.ToggleMark(spot) -- on your way to it: up to "To pick up"
			end
			ToggleGuide(item.questID, true)
		end,
	})
	-- Laid out as a tracked quest is: its giver where a quest's objectives go, then the same gap.
	local who = WhoText(item.place, mapID)
	if who then
		table.insert(specs, { kind = "line", text = who, color = Grey() })
	end
	table.insert(specs, { kind = "gap" })
end

-- A creature, node or place you track: its compass, its name, and what it is and where.
local function AddThing(specs, item, mapID)
	local entry, mark = item.entry, item.entry.mark
	local isGuided = (Saved().guide or {}).thing == item.id
	table.insert(specs, {
		kind = "pickup", key = "m" .. item.id, text = entry.name, atlas = COMPASS, isGray = not isGuided, isGuided = isGuided,
		tip = isGuided and "Stop showing the way" or "Track: the gold arrow shows you the way there",
		onIcon = function()
			ToggleThing(item.id)
		end,
		onClick = function(_, button)
			if button == "LeftButton" and IsShiftKeyDown() then
				ns.ToggleMark(entry.spot) -- stop tracking it
			elseif button == "LeftButton" then
				if mark.item then
					ns.OpenLore("item", mark.item)
				elseif mark.kind == "place" then
					ns.OpenMarks()
				else
					ns.OpenLore(mark.kind, mark.key)
				end
			end
		end,
	})
	local where = item.place.map ~= mapID and ns.MapName(item.place.map)
	local about = entry.title .. (where and where ~= "" and (", " .. where) or "")
	if mark.item then
		local name = ns.ItemName and ns.ItemName(mark.item)
		local count = C_Item.GetItemCount(mark.item, true)
		about = (name and (name .. ", ") or "") .. ("%d in your bags"):format(count) .. (where and where ~= "" and (", " .. where) or "")
	end
	table.insert(specs, { kind = "line", text = about, color = Grey() })
	table.insert(specs, { kind = "gap" })
end

local function Folds()
	local saved = Saved()
	saved.folded = saved.folded or {}
	return saved.folded
end

local function AddHeader(specs, key, text, isFoldedFirst)
	local folded = Folds()
	if folded[key] == nil then
		folded[key] = isFoldedFirst or false
	end
	table.insert(specs, { kind = "header", key = "h" .. key, text = text, isFolded = folded[key], onClick = function()
		folded[key] = not folded[key]
		ns.DrawTracker()
	end })
	return not folded[key]
end

local function Specs()
	local specs = {}
	local zone, mapID = ZoneHere()
	local tracked, marked = Tracked(), Marked()
	local ignored = Ignored()
	for _, questID in ipairs(tracked) do
		ignored[questID] = nil
	end
	for _, item in ipairs(marked) do
		ignored[item.questID] = nil
	end
	local timed = UntrackedTimers(tracked)
	if timed[1] and AddHeader(specs, "timers", QUEST_TIMERS) then
		for _, questID in ipairs(timed) do
			local title = TitleText(questID)
			if title then
				table.insert(specs, { kind = "title", key = "t" .. questID, text = title, atlas = ns.QuestAtlas(questID, true), isGray = true, onClick = OpenQuest(questID) })
				table.insert(specs, { kind = "line", text = TimerText(questID), timer = questID })
				table.insert(specs, { kind = "gap" })
			end
		end
	end
	if tracked[1] and AddHeader(specs, "quests", TRACKER_HEADER_QUESTS) then
		for _, questID in ipairs(tracked) do
			AddQuest(specs, questID, mapID)
		end
	end
	if marked[1] and AddHeader(specs, "marked", "To pick up") then
		for _, item in ipairs(marked) do
			AddPickUp(specs, item, mapID, true)
		end
	end
	local things = Things()
	if things[1] and AddHeader(specs, "things", "Tracked") then
		for _, item in ipairs(things) do
			AddThing(specs, item, mapID)
		end
	end
	local nearby = Nearby(zone, marked)
	local order = {}
	for _, item in ipairs(nearby) do
		table.insert(order, item.questID)
	end
	lastNearby = table.concat(order, ",")
	if nearby[1] and AddHeader(specs, "nearby", "Pick-ups nearby", true) then
		for _, item in ipairs(nearby) do
			AddPickUp(specs, item, mapID, false)
		end
	end
	return specs
end

-- Frames

local function LineFont()
	return ObjectiveTrackerLineFont or GameFontHighlightSmall
end

local function HeaderFont()
	return ObjectiveTrackerHeaderFont or GameFontNormal
end

local function Row(index)
	local row = rows[index]
	if row then
		return row
	end
	row = CreateFrame("Button", nil, tracker)
	row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	row.background = row:CreateTexture(nil, "BACKGROUND")
	row.background:SetAllPoints()
	row.text = row:CreateFontString(nil, "ARTWORK")
	row.text:SetFontObject(LineFont())
	row.text:SetJustifyH("LEFT")
	row.text:SetWordWrap(true)
	row.sub = row:CreateFontString(nil, "ARTWORK")
	row.sub:SetJustifyH("LEFT")
	row.sub:SetFontObject(LineFont())
	row.icon = CreateFrame("Button", nil, row)
	row.icon:SetSize(ICON_SIZE, ICON_SIZE)
	row.icon.texture = row.icon:CreateTexture(nil, "ARTWORK")
	row.icon.texture:SetAllPoints()
	-- The quest the arrow is on: the game's own gold disc for it, in its glow, behind the mark.
	row.icon.glow = row.icon:CreateTexture(nil, "BACKGROUND", nil, -2)
	row.icon.glow:SetAtlas("UI-QuestPoi-OuterGlow")
	row.icon.glow:SetSize(ICON_SIZE * 2.6, ICON_SIZE * 2.6)
	row.icon.glow:SetPoint("CENTER")
	row.icon.disc = row.icon:CreateTexture(nil, "BACKGROUND", nil, -1)
	row.icon.disc:SetAtlas("UI-QuestPoi-QuestNumber-SuperTracked")
	row.icon.disc:SetSize(ICON_SIZE + 8, ICON_SIZE + 8)
	row.icon.disc:SetPoint("CENTER")
	row.icon:SetScript("OnClick", function(self)
		if self.onClick then
			self.onClick()
		end
	end)
	row.icon:SetScript("OnEnter", function(self)
		if self.tip then
			GameTooltip:SetOwner(self, "ANCHOR_LEFT")
			GameTooltip:SetText(self.tip, 1, 1, 1, 1, true)
			GameTooltip:Show()
		end
	end)
	row.icon:SetScript("OnLeave", function()
		GameTooltip:Hide()
	end)
	row.fold = row:CreateTexture(nil, "ARTWORK")
	row.fold:SetSize(16, 16)
	row.fold:SetPoint("RIGHT", -2, 0)
	row:SetScript("OnClick", function(self, button)
		if self.spec and self.spec.onClick then
			self.spec.onClick(self, button)
		end
	end)
	row:SetScript("OnEnter", function(self)
		if self.spec and (self.spec.kind == "title" or self.spec.kind == "pickup") then
			Paint(self.text, WHITE)
		end
	end)
	row:SetScript("OnLeave", function(self)
		if self.spec and (self.spec.kind == "title" or self.spec.kind == "pickup") then
			Paint(self.text, self.spec.color or Yellow())
		end
	end)
	rows[index] = row
	return row
end

-- A row laid out for its spec: gives its height.
local function Fill(row, spec, width)
	row.spec = spec
	row.text:ClearAllPoints()
	row.sub:ClearAllPoints()
	row.background:Hide()
	row.fold:Hide()
	row.icon:Hide()
	row.sub:SetText("")
	row.sub:Hide()
	if spec.kind == "gap" then
		row.text:SetText("")
		row:EnableMouse(false)
		return BLOCK_GAP
	end
	row:EnableMouse(spec.kind ~= "line")
	if spec.kind == "header" then
		row.background:SetAtlas("UI-QuestTracker-Primary-Objective-Header")
		row.background:Show()
		row.fold:SetAtlas(spec.isFolded and "Objective-Tracker-Expand" or "Objective-Tracker-Collapse")
		row.fold:Show()
		row.text:SetFontObject(HeaderFont())
		row.text:SetPoint("LEFT", 8, 0)
		row.text:SetWidth(width - 30)
		row.text:SetText(spec.text)
		Paint(row.text, Yellow())
		return HEADER_HEIGHT
	end
	local right = spec.item and (ITEM_SIZE + 4) or 0
	if spec.kind == "line" then
		row.text:SetFontObject(LineFont())
		row.text:SetPoint("TOPLEFT", INDENT, 0)
		row.text:SetWidth(width - INDENT - (spec.itemRoom or 0))
		row.text:SetText(spec.text)
		Paint(row.text, spec.color or WHITE)
		return row.text:GetStringHeight() + GAP
	end
	-- a quest's title, or a quest to pick up
	row.icon.texture:SetAtlas(spec.atlas)
	row.icon.texture:SetDesaturated(spec.isGray == true) -- as in the book: grey until ready to hand in
	row.icon.onClick, row.icon.tip = spec.onIcon, spec.tip
	row.icon:EnableMouse(spec.onIcon ~= nil)
	row.icon.glow:SetShown(spec.isGuided == true)
	row.icon.disc:SetShown(spec.isGuided == true)
	row.icon:SetPoint("TOPLEFT", 0, 0)
	row.icon:Show()
	row.text:SetFontObject(HeaderFont())
	row.text:SetPoint("TOPLEFT", INDENT, 0)
	row.text:SetWidth(width - INDENT - right)
	row.text:SetText(spec.text)
	Paint(row.text, spec.color or Yellow())
	local height = row.text:GetStringHeight()
	if spec.sub then
		row.sub:SetPoint("TOPLEFT", row.text, "BOTTOMLEFT", 0, -1)
		row.sub:SetWidth(width - INDENT)
		row.sub:SetText(spec.sub)
		Paint(row.sub, Grey())
		row.sub:Show()
		height = height + 1 + row.sub:GetStringHeight()
	end
	return math.max(height, ICON_SIZE) + GAP
end

-- A quest item's button: the game keeps these out of reach in a fight, so they are only made, moved
-- or hidden outside one. Set on the screen, not on the tracker, so the tracker can change in a fight.
local function ItemButton(index)
	local button = itemButtons[index]
	if button then
		return button
	end
	button = CreateFrame("Button", nil, UIParent, "SecureActionButtonTemplate")
	button:SetSize(ITEM_SIZE, ITEM_SIZE)
	button:RegisterForClicks("AnyUp", "AnyDown")
	button:SetAttribute("type", "item")
	button.icon = button:CreateTexture(nil, "ARTWORK")
	button.icon:SetAllPoints()
	button.cooldown = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
	button.cooldown:SetAllPoints()
	button:SetScript("OnEnter", function(self)
		if self.link then
			GameTooltip:SetOwner(self, "ANCHOR_LEFT")
			GameTooltip:SetHyperlink(self.link)
			GameTooltip:Show()
		end
	end)
	button:SetScript("OnLeave", function()
		GameTooltip:Hide()
	end)
	itemButtons[index] = button
	return button
end

local function UpdateCooldowns()
	for _, button in ipairs(itemButtons) do
		if button:IsShown() and button.index then
			local start, duration, enable = GetQuestLogSpecialItemCooldown(button.index)
			if start and duration and duration > 0 and enable ~= 0 then
				button.cooldown:SetCooldown(start, duration)
			else
				button.cooldown:Clear()
			end
		end
	end
end

local function PlaceItems(items)
	local top, right = tracker:GetTop(), tracker:GetRight()
	local used = 0
	if tracker:IsShown() and not (top and right) and items[1] and not isRetried then
		isRetried = true
		C_Timer.After(0, ns.DrawTracker)
	end
	if top and right and tracker:IsShown() then
		for _, item in ipairs(items) do
			used = used + 1
			local button = ItemButton(used)
			local itemID = item.link:match("item:(%d+)")
			button.link, button.index = item.link, item.index
			button:SetAttribute("item", itemID and ("item:" .. itemID) or item.link)
			button.icon:SetTexture(item.icon)
			button:ClearAllPoints()
			button:SetPoint("TOPRIGHT", UIParent, "BOTTOMLEFT", right, top - item.y)
			button:Show()
		end
	end
	for index = used + 1, #itemButtons do
		itemButtons[index]:Hide()
		itemButtons[index].link, itemButtons[index].index = nil, nil
	end
	UpdateCooldowns()
end

local function Make()
	tracker = CreateFrame("Frame", "JournalTracker", UIParent)
	tracker:SetFrameStrata(ObjectiveTrackerFrame:GetFrameStrata())
	tracker:SetPoint("TOPRIGHT", ObjectiveTrackerFrame, "TOPRIGHT")
	local width = ObjectiveTrackerFrame:GetWidth()
	tracker:SetWidth(width and width > 0 and width or WIDTH)
	tracker:SetHeight(1)
	local elapsed, tick = 0, 0
	tracker:SetScript("OnUpdate", function(_, delta)
		tick = tick + delta
		if tick >= 1 then
			tick = 0
			for _, row in ipairs(rows) do
				if row:IsShown() and row.spec and row.spec.timer then
					row.text:SetText(TimerText(row.spec.timer))
				end
			end
		end
		elapsed = elapsed + delta
		if elapsed < MOVE_CHECK then
			return
		end
		elapsed = 0
		if IsPlayerMoving() and Saved().guide then
			UpdateGuide()
		end
		if IsPlayerMoving() and not Folds().nearby then
			local zone = ZoneHere()
			local order = {}
			for _, item in ipairs(Nearby(zone, Marked())) do
				table.insert(order, item.questID)
			end
			if table.concat(order, ",") ~= lastNearby then
				ns.DrawTracker()
			end
		end
	end)
end

function ns.DrawTracker()
	if not tracker or not IsOn() then
		return
	end
	UpdateGuide()
	local specs = Specs()
	local width, y, items = tracker:GetWidth(), 0, {}
	local itemRoom = 0
	for index, spec in ipairs(specs) do
		if spec.kind == "title" then
			itemRoom = spec.item and (ITEM_SIZE + 4) or 0
		elseif spec.kind ~= "line" then
			itemRoom = 0
		end
		spec.itemRoom = itemRoom
		local row = Row(index)
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", 0, -y)
		row:SetWidth(width)
		local height = Fill(row, spec, width)
		row:SetHeight(height)
		row:Show()
		if spec.item then
			spec.item.y = y
			table.insert(items, spec.item)
		end
		y = y + height
	end
	for index = #specs + 1, #rows do
		rows[index]:Hide()
		rows[index].spec = nil
	end
	tracker:SetHeight(math.max(1, y))
	tracker:SetShown(#specs > 0)
	if InCombatLockdown() then
		isPending = true -- the item buttons move when the fight is over
	else
		isPending = false
		PlaceItems(items)
	end
end

local function Ask()
	if isQueued or not IsOn() then
		return
	end
	isQueued = true
	C_Timer.After(0.2, function() -- after the quest states are read again (WorldMap.lua forgets them)
		isQueued = false
		ns.DrawTracker()
	end)
end

-- Turns Journal's tracker on or off, from the setting.
function ns.ApplyTracker(isOn)
	if not ObjectiveTrackerFrame then
		return
	end
	if isOn then
		if not tracker then
			Make()
		end
		HideGame()
		ns.DrawTracker()
	elseif tracker then
		Release()
		Saved().guide = nil
		tracker:Hide()
		if InCombatLockdown() then
			isPending = true
		else
			PlaceItems({})
		end
		ShowGame()
	end
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event)
	if event == "PLAYER_LOGIN" then
		if IsOn() then
			ns.ApplyTracker(true)
		end
	elseif event == "PLAYER_REGEN_ENABLED" then
		if hideAfterFight then
			HideGame()
		elseif showAfterFight then
			ShowGame()
		end
		if isPending then
			if IsOn() then
				ns.DrawTracker()
			elseif tracker then
				isPending = false
				PlaceItems({})
			end
		end
	elseif event == "BAG_UPDATE_COOLDOWN" then
		UpdateCooldowns()
	elseif event == "SUPER_TRACKING_CHANGED" then
		if IsOn() then
			OnSuperTrack()
		end
	else
		Ask()
	end
end)
for _, event in ipairs({ "PLAYER_LOGIN", "PLAYER_REGEN_ENABLED", "BAG_UPDATE_COOLDOWN", "QUEST_WATCH_LIST_CHANGED", "QUEST_LOG_UPDATE",
	"QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED", "PLAYER_LEVEL_UP", "ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD", "SUPER_TRACKING_CHANGED", "PLAYER_CONTROL_GAINED", "BAG_UPDATE_DELAYED" }) do
	events:RegisterEvent(event)
end
for _, name in ipairs({ "ToggleMark", "ClearMarks" }) do
	hooksecurefunc(ns, name, Ask)
end
