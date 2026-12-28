-- Journal's own quest tracker, in place of the game's objective tracker when its setting is on.
-- It shows the quests you track (the game's own list, so tracking from the game's quest log or map
-- works as before), the quests you track to pick up, the creatures, nodes and places you track, and
-- folded under them the nearest quests you can take in your zone. A mark points the game's gold arrow
-- at its quest or place; shift-click a mark to put it in your route, taken stop by stop. A title opens
-- it in the book; shift-click a title takes it out of the tracker. It never tracks or untracks a quest
-- by itself. Off, the game's tracker is left as it was.
local _, ns = ...

local WIDTH = 248 -- the game's tracker's own width, if it has none yet
local NEARBY = 5 -- pick-ups listed when "Pick-ups nearby" is open
local ITEM_SIZE = 26 -- a quest item's button
local ICON_SIZE = 16
local INDENT = 18 -- objectives sit under the title, past its mark
local HEADER_HEIGHT = 24
local GAP = 2 -- between lines
local BLOCK_GAP = 6 -- between quests
local COMPASS = "islands-queue-prop-compass" -- the mark of a creature, node or place you track
local MOVE_CHECK = 2 -- seconds between looks at which pick-ups are nearest, while you move
local REPLAN = 30 -- seconds: the route is planned anew this often when you stop, not only improved

local tracker -- made the first time it is turned on
local rows, itemButtons = {}, {}
local dragging -- the route key of the line being dragged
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
	local mapID = ns.Readable(C_Map.GetBestMapForUnit("player"))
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
-- The quests you track; and, after them, quests you picked up as stops of the route, tracked by the game
-- or not (it tracks new quests only when its own setting says so, and while it has room): they stay in
-- the route till handed in, or till you take them out (shift-click the title).
local function Picked()
	local saved = Saved()
	saved.routePicked = saved.routePicked or {}
	return saved.routePicked
end
local function Tracked()
	local list, isIn = {}, {}
	for index = 1, C_QuestLog.GetNumQuestWatches() do
		local questID = C_QuestLog.GetQuestIDForQuestWatchIndex(index)
		if questID then
			table.insert(list, questID)
			isIn[questID] = true
		end
	end
	local picked = Picked()
	for _, key in ipairs(Saved().route or {}) do
		local questID = key:sub(1, 1) == "q" and tonumber(key:sub(2))
		if questID and picked[questID] and not isIn[questID] and C_QuestLog.IsOnQuest(questID) then
			table.insert(list, questID)
			isIn[questID] = true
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
-- Around your level: as the game colours a quest for you, green, yellow or orange; not grey (far
-- below you) nor red (far above). A quest of no level counts.
local function IsAroundLevel(questID)
	local _, level = ns.QuestTitle(questID)
	local color = level and level > 0 and GetQuestDifficultyColor and GetQuestDifficultyColor(level)
	local colors = QuestDifficultyColors or {}
	return not color or (color ~= colors.trivial and color ~= colors.impossible)
end

local function Nearby(zone, marked)
	local isMarked, list = {}, {}
	for _, item in ipairs(marked) do
		isMarked[item.questID] = true
	end
	for _, questID in ipairs(zone and ns.ReadyQuestIDs(zone) or {}) do
		local info, place = ns.QUEST_INFO[questID], ns.QuestPlace(questID)
		local isAgain = info and info[6] and (C_QuestLog.IsQuestFlaggedCompleted(questID) or ns.EverHandedIn(questID))
		if place and not isMarked[questID] and not isAgain and not Ignored()[questID] and (not ns.Setting("nearbyAroundLevel") or IsAroundLevel(questID)) then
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

-- The way there: the game's own gold arrow. Click a mark and it shows the way to that one; shift-click
-- marks to put them in your route, and the arrow takes you from stop to stop, by the quickest way
-- Journal knows (Travel.lua: flights, boats, portals, your Hearthstone). With the route ordered by
-- itself, Journal puts the stops in the quickest order and orders them again as things change; ordered
-- by you, it goes in your order. Journal moves the arrow only after a click of yours, and lets go when
-- you point it somewhere else yourself.

local applied -- what Journal last gave the game: "q:<questID>", or "w" for a waypoint
local waypoint -- the waypoint Journal set: { map, x, y }
local nextStep -- the first thing to do on the way, for the line at the top: Travel.NextStep's

local function SameGuide(guide, questID, isPickUp)
	return guide ~= nil and guide.thing == nil and guide.questID == questID and (guide.isPickUp or false) == (isPickUp or false)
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
	applied, waypoint, nextStep = nil, nil, nil
	if ns.PathArrowTo then
		ns.PathArrowTo(nil)
	end
end

-- The gold arrow on a place, by a waypoint of Journal's.
local function Aim(place)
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
	end
end

-- Points the arrow on the way to a place: to it, or first to the flight master, dock or portal on the
-- way; the place the route chose, not the game's nearest. A quest with no place Journal knows is left to
-- the game's own arrow.
local function Point(destination, questID)
	local step = destination and ns.Travel.NextStep(destination)
	nextStep = step
	local place = step and step.place or destination
	local isWalk = not step or step.kind == "walk"
	if ns.PathArrowTo then -- the path arrow, when it is on, walks you there
		local name = questID and ns.QUEST_INFO[questID] and ns.QUEST_INFO[questID][1]
		local isHere = step and step.isHere and step.kind ~= "fly" -- (at the flight master, the arrow stays on them)
		ns.PathArrowTo(place, step and not isWalk and (ns.Travel.StepText(step)) or name, isHere)
	end
	if questID and not place and C_QuestLog.IsOnQuest(questID) then
		if applied ~= "q:" .. questID then
			if applied == "w" and IsOurWaypoint() then
				C_Map.ClearUserWaypoint()
			end
			applied, waypoint = "q:" .. questID, nil
			C_SuperTrack.SetSuperTrackedQuestID(questID)
		end
		return
	end
	Aim(place)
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

-- The route: what you put in it, by key: "q<questID>" a quest you track, "p<questID>" one to pick up,
-- "m<mark>" a creature, node or place you track. Kept in your order, which is the route's order when
-- you order it yourself.

local plan = { stops = {}, numbers = {}, signature = nil, at = 0 } -- the route as last ordered

local function Route()
	local saved = Saved()
	saved.route = saved.route or {}
	return saved.route
end

local function IsManual()
	return ns.Setting("routeManual") == true
end

local function IndexIn(list, key)
	for index, value in ipairs(list) do
		if value == key then
			return index
		end
	end
end

local function InRoute(key)
	return IndexIn(Route(), key) ~= nil
end

-- Where a stop can be done. A giver or hand-in: each place it stands (a giver in several towns). A creature,
-- herb or object: its areas, spawns within AREA yards of each other taken together, the biggest MAX_AREAS of
-- them, each at the spawn nearest its middle. The route chooses among them, with all else in it in mind:
-- not simply the nearest to you.
local AREA = 100 -- yards
local MAX_AREAS = 5
local SAME = 5 -- yards: places this close are one
local areaCache = {}

local function Options(places, isSpread)
	local spots = {}
	for _, place in ipairs(places or {}) do
		local spot = ns.Travel.Spot(place)
		if spot then
			spots[#spots + 1] = { spot = spot, place = place }
		end
	end
	local radius = isSpread and AREA or SAME
	local near = {} -- [i] = { j within radius, on the same map }
	for a = 1, #spots do
		near[a] = {}
		for b = 1, #spots do
			local sa, sb = spots[a].spot, spots[b].spot
			if sa.c == sb.c and (sa.x - sb.x) ^ 2 + (sa.y - sb.y) ^ 2 <= radius * radius then
				table.insert(near[a], b)
			end
		end
	end
	local taken, areas = {}, {}
	while true do
		local seed, most = nil, 0
		for a = 1, #spots do
			if not taken[a] then
				local count = 0
				for _, b in ipairs(near[a]) do
					count = count + (taken[b] and 0 or 1)
				end
				if count > most then
					seed, most = a, count
				end
			end
		end
		if not seed then
			break
		end
		local members, mx, my = {}, 0, 0
		for _, b in ipairs(near[seed]) do
			if not taken[b] then
				taken[b] = true
				members[#members + 1] = b
				mx, my = mx + spots[b].spot.x, my + spots[b].spot.y
			end
		end
		mx, my = mx / #members, my / #members
		local middle, gap = nil, math.huge
		for _, b in ipairs(members) do
			local d = (spots[b].spot.x - mx) ^ 2 + (spots[b].spot.y - my) ^ 2
			if d < gap then
				middle, gap = b, d
			end
		end
		areas[#areas + 1] = { spot = spots[middle].spot, place = spots[middle].place, size = #members }
	end
	if isSpread then
		table.sort(areas, function(a, b) -- the biggest first
			return a.size > b.size
		end)
		for index = #areas, MAX_AREAS + 1, -1 do
			areas[index] = nil
		end
	end
	return areas
end

-- places: a function giving them, asked only when the areas are not kept yet (reading them is slow).
local function CachedOptions(key, places, isSpread)
	local known = areaCache[key]
	if not known then
		known = Options(places(), isSpread)
		areaCache[key] = known[1] and known or nil -- none placed (a map not read yet): looked at again next time
	end
	return known
end

-- What is left to do of a quest: its goals (data, without places: GoalPlaces) the game's objectives do
-- not show as done. A goal is matched to an objective by name ("Bottle of Whispering Elixir: 0/8"); one
-- the game names otherwise stays.
local function GoalPlaces(questID, index)
	return function()
		local goal = ns.QuestGoals(questID)[index]
		return goal and goal.places or {}
	end
end
local function OpenGoals(questID)
	local goals = ns.QuestGoalNames(questID)
	for index, goal in ipairs(goals) do
		goal.index = index
	end
	if not C_QuestLog.IsOnQuest(questID) then
		return goals
	end
	local objectives = C_QuestLog.GetQuestObjectives(questID) or {}
	local open = {}
	for _, goal in ipairs(goals) do
		local isDone = false
		for _, objective in ipairs(objectives) do
			if goal.name and objective.text and objective.text:lower():find(goal.name:lower(), 1, true) then
				isDone = objective.finished and true or false
				break
			end
		end
		if not isDone then
			open[#open + 1] = goal
		end
	end
	return open
end

-- Escorts and events: done straight after they are picked up. One you took a moment ago goes first.
local ESCORT_TIME = 15 * 60 -- seconds after you take an escort that it still goes first
local acceptedAt = {} -- [questID] = GetTime() when taken this session
local function IsEscort(questID)
	local quest = ns.QUEST_MAP[questID]
	return quest ~= nil and quest.escort == true
end

-- The route's stops: { key, route (the route key it is for), options = { { spot, place } }, questID, after
-- (keys of stops that must come first) }. A quest is planned whole: to pick up, its giver, then each of its
-- goals, then its hand-in; one you are on, what is left of that. Stops are keyed by the quest ("Q<id>:pick",
-- ":do<goal>", ":in"), so a quest keeps its place when you pick it up. Rules of order:
-- - a quest's goals come after its pick-up, in any order, and its hand-in after them all;
-- - a quest of a chain is picked up after the hand-in of the one before it, when that is in the route;
-- - an item you track for a quest in the route comes before that quest's hand-in.
-- A quest to pick up that is not open yet, nor will be on the way, waits: no stop, the reason kept.
-- Keys whose quest or mark has gone are dropped.
local function RouteStops(route)
	route = route or Route()
	local stops, waiting = {}, {}
	for index, key in ipairs(route) do
		local questID = key:sub(1, 1) == "p" and tonumber(key:sub(2))
		if questID and C_QuestLog.IsOnQuest(questID) then
			route[index] = "q" .. questID -- picked up: on as a quest, tracked by the game or not
			Picked()[questID] = true
		end
	end
	local isTracked, isMarked = {}, {}
	for _, questID in ipairs(Tracked()) do
		isTracked[questID] = true
	end
	for _, item in ipairs(Marked()) do
		isMarked[item.questID] = true
	end
	local isLogRead = C_QuestLog.GetNumQuestLogEntries() > 0 -- at login the log can still be empty
	local willDo = {} -- quests the route hands in
	for _, key in ipairs(route) do
		local kind, questID = key:sub(1, 1), tonumber(key:sub(2))
		if questID and (kind == "q" and isTracked[questID] or kind == "p" and isMarked[questID]) then
			willDo[questID] = true
		end
	end
	local needs = {} -- [itemID] = { hand-in keys of the quests in the route that ask for it }
	for questID in pairs(willDo) do
		if not (C_QuestLog.IsOnQuest(questID) and C_QuestLog.IsComplete(questID)) then
			for _, goal in ipairs(OpenGoals(questID)) do
				if goal.itemID then
					needs[goal.itemID] = needs[goal.itemID] or {}
					table.insert(needs[goal.itemID], "Q" .. questID .. ":in")
				end
			end
		end
	end
	local escortFirst -- the goal of an escort under way: before all else
	local firsts = {} -- [stop key] = { stop keys that must come before it }
	local function First(key, before)
		firsts[key] = firsts[key] or {}
		table.insert(firsts[key], before)
	end
	local index = 1
	while route[index] do
		local key = route[index]
		local kind, id = key:sub(1, 1), key:sub(2)
		local questID = tonumber(id)
		local keep = false
		local function Add(stopKey, options, after)
			if options and options[1] then
				table.insert(stops, { key = stopKey, route = key, options = options, questID = questID, after = after or {} })
			end
			keep = true
			return options and options[1] ~= nil
		end
		local Q = questID and "Q" .. questID
		-- A quest's goals, then its hand-in. pick: the key of its pick-up, when it has one; joined: the
		-- goal done with the pick-up itself (an escort's).
		local function Whole(pick, joined)
			local goalKeys = {}
			if not (C_QuestLog.IsOnQuest(questID) and C_QuestLog.IsComplete(questID)) then
				for _, goal in ipairs(OpenGoals(questID)) do
					local goalKey = Q .. ":do" .. goal.index
					if goal.index ~= joined and Add(goalKey, CachedOptions("goal" .. questID .. ":" .. goal.index, GoalPlaces(questID, goal.index), true), pick and { pick } or nil) then
						goalKeys[#goalKeys + 1] = goalKey
						if not pick and IsEscort(questID) and acceptedAt[questID] and GetTime() - acceptedAt[questID] < ESCORT_TIME then
							escortFirst = escortFirst or goalKey -- taken a moment ago: under way
						end
					end
				end
			end
			if not goalKeys[1] and pick then
				goalKeys[1] = pick
			end
			Add(Q .. ":in", CachedOptions("in" .. questID, function()
				return ns.FinishPlaces(questID)
			end), goalKeys)
		end
		if kind == "q" and questID and isTracked[questID] then
			Whole(nil)
			keep = true -- the game's arrow knows a quest Journal cannot place
		elseif kind == "q" and questID and not isLogRead then
			keep = true -- kept until the log is read
		elseif kind == "p" and questID and isMarked[questID] then
			local state, reason = ns.QuestState(questID)
			local opens, after = false, nil
			if state == "ready" then
				opens, after = true, {}
			elseif state == "later" then
				opens, after = ns.QuestOpensAfter(questID, willDo)
			end
			if opens then
				for _, otherID in ipairs(after) do
					First(Q .. ":pick", "Q" .. otherID .. ":in")
				end
				local givers = CachedOptions("pick" .. questID, function()
					return ns.QuestPlaces(questID)
				end)
				local goal = IsEscort(questID) and OpenGoals(questID)[1]
				local areas = goal and CachedOptions("goal" .. questID .. ":" .. goal.index, GoalPlaces(questID, goal.index), true)
				if areas and areas[1] then -- an escort: its giver, then at once where it leads
					local joined = {}
					for _, giver in ipairs(givers) do
						for _, area in ipairs(areas) do
							joined[#joined + 1] = { spot = giver.spot, place = giver.place, exit = area }
						end
					end
					givers = joined
				end
				if Add(Q .. ":pick", givers) then
					Whole(Q .. ":pick", areas and areas[1] and goal.index or nil)
				end
			elseif state == "later" then
				waiting[key] = reason or "Not open yet"
				keep = true
			end -- done, or closed by another quest: it goes
		elseif kind == "m" then
			local thing = FindThing(id)
			local isThere = false
			for _, place in ipairs(thing and thing.entry.places or {}) do
				isThere = isThere or ns.Travel.IsHere(place)
			end
			if thing and isThere then
				PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF) -- there: off the route, still tracked
			elseif thing and Add(key, CachedOptions("m" .. thing.entry.mark.kind .. ":" .. tostring(thing.entry.mark.key), function()
				return thing.entry.places
			end, #thing.entry.places > 1)) then
				local itemID = thing.entry.mark.item or (thing.entry.mark.kind == "item" and tonumber(thing.entry.mark.key))
				for _, handIn in ipairs(itemID and needs[itemID] or {}) do
					First(handIn, key)
				end
			end
		end
		if keep then
			index = index + 1
		else
			if kind == "q" and questID then
				Picked()[questID] = nil
			end
			table.remove(route, index)
		end
	end
	for _, stop in ipairs(stops) do
		for _, first in ipairs(firsts[stop.key] or {}) do
			table.insert(stop.after, first)
		end
		if escortFirst and stop.key ~= escortFirst then
			table.insert(stop.after, escortFirst)
		end
	end
	return stops, waiting
end

-- What the tracker shows of a plan, and where the arrow goes: the marks' numbers, the stops counted, what
-- is not open yet, and the first stop. A plan done again as you walk is drawn only when one of them changed.
local function PlanShown(p)
	local parts, waits = {}, {}
	for key, number in pairs(p.numbers or {}) do
		parts[#parts + 1] = key .. "=" .. number
	end
	table.sort(parts)
	for key, reason in pairs(p.waiting or {}) do
		waits[#waits + 1] = key .. "=" .. tostring(reason)
	end
	table.sort(waits)
	local first = p.stops and p.stops[1]
	return table.concat(parts, ",") .. "|" .. table.concat(waits, ",") .. "|" .. #(p.stops or {}) .. "|" .. (first and (first.key .. "@" .. tostring(first.spotKey)) or "")
end

-- Orders the route again, at most every MOVE_CHECK seconds unless what is in it changed.
local function PlanRoute(force)
	local stops, waiting = RouteStops()
	local parts = {}
	for _, stop in ipairs(stops) do
		parts[#parts + 1] = stop.key
	end
	local signature = table.concat(Route(), ",") .. "|" .. table.concat(parts, ",") .. "|" .. tostring(IsManual())
	if not force and signature == plan.signature and GetTime() - plan.at < MOVE_CHECK then
		return plan
	end
	local first = plan.stops[1]
	local current = first and { key = first.key, spot = first.spotKey }
	-- The route changed (or long since planned anew): planned anew; else, as you walk, the last order improved.
	local isSame = signature == plan.signature and (GetTime() - (plan.fullAt or 0) < REPLAN or IsPlayerMoving()) -- (not anew mid-stride)
	local fullAt = isSame and plan.fullAt or GetTime()
	-- Planned a little each frame (a long route takes longer than one may): the last order shown till then.
	local isAsking = true
	local isBackground = not force and isSame and IsPlayerMoving() -- only where you stand changed: no one waits
	local isAtOnce = ns.Travel.Order(stops, IsManual(), current, isSame and plan.stops or nil, function(ordered, seconds)
		local numbers, count = {}, 0
		for _, stop in ipairs(ordered) do
			if not numbers[stop.route] then
				count = count + 1
				numbers[stop.route] = count
			end
		end
		local shown = PlanShown(plan)
		plan = { stops = ordered, numbers = numbers, seconds = seconds, waiting = waiting, signature = signature, at = GetTime(), fullAt = fullAt }
		if not isAsking and PlanShown(plan) ~= shown then
			ns.DrawTracker()
		end
	end, isBackground)
	isAsking = false
	if not isAtOnce then
		plan.at = GetTime() -- not asked again till MOVE_CHECK on; the plan under way is drawn when done
	end
	return plan
end

-- A change to the route: the arrow goes back to it, off the one mark it may have been on.
local function RouteOn()
	local saved = Saved()
	saved.routeHeld = nil
	if saved.guide then
		saved.guide = nil
		Release()
	end
	plan.signature = nil
end

-- What the tracker shows of the route: drawn again when it changes.
local routeShown
local function RouteShown()
	local parts = {}
	for _, stop in ipairs(plan.stops) do
		parts[#parts + 1] = stop.route
	end
	return table.concat(parts, ",") .. "|" .. (ns.Travel.StepText(nextStep) or "")
end

local function ToggleRoute(key)
	local route = Route()
	local index = IndexIn(route, key)
	if index then
		table.remove(route, index)
		PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
	else
		table.insert(route, key)
		PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
	end
	RouteOn()
	ns.DrawTracker()
end

-- A whole group into the route, or out of it when all of it is in already.
local function ToggleGroup(keys)
	local route, isAllIn = Route(), true
	for _, key in ipairs(keys) do
		isAllIn = isAllIn and IndexIn(route, key) ~= nil
	end
	for _, key in ipairs(keys) do
		local index = IndexIn(route, key)
		if isAllIn and index then
			table.remove(route, index)
		elseif not isAllIn and not index then
			table.insert(route, key)
		end
	end
	PlaySound(isAllIn and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
	RouteOn()
	ns.DrawTracker()
end

-- Your own order: a line dropped on another takes its place, and the lines between move up or down one.
local function MoveInRoute(key, onto)
	local route = Route()
	local from, to = IndexIn(route, key), IndexIn(route, onto)
	if not (from and to) or from == to then
		return
	end
	table.remove(route, from)
	table.insert(route, to, key)
	plan.signature = nil
	ns.DrawTracker()
end

-- The first stop of some quests planned by themselves, as a route would plan them: for the one quest you
-- clicked (which of its goals first, and where), or for all you track and mean to pick up once it is done.
-- Planned a little each frame like the route: returns the stop (the last one while planning anew) and
-- whether a plan is still under way.
local guidePlan = { signature = nil, at = 0 }
local function FirstOf(keys)
	local signature = table.concat(keys, ",")
	if guidePlan.signature == signature and (guidePlan.isPlanning or GetTime() - guidePlan.at < MOVE_CHECK) then
		return guidePlan.stop, guidePlan.isPlanning
	end
	local stops = RouteStops(keys)
	local isSame = guidePlan.signature == signature
	local current = isSame and guidePlan.stop and { key = guidePlan.stop.key, spot = guidePlan.stop.spotKey } or nil
	local mine = { signature = signature, at = GetTime(), stop = isSame and guidePlan.stop or nil, isPlanning = true }
	guidePlan = mine
	local isAsking = true
	local started = ns.Travel.Order(stops, false, current, nil, function(ordered)
		mine.stop, mine.isPlanning, mine.at = ordered[1], false, GetTime()
		if not isAsking then
			ns.DrawTracker()
		end
	end)
	isAsking = false
	if started == nil then -- the route's plan under way: asked again after it
		mine.isPlanning, mine.at = false, 0
		return mine.stop, true
	end
	return mine.stop, mine.isPlanning
end

local function GuideKey(questID, isPickUp)
	return (isPickUp and "p" or "q") .. questID
end

-- Points the arrow at a quest you clicked: the first of what is left of it, where the plan chose.
local function PointGuide(questID, isPickUp)
	local stop, isPlanning = FirstOf({ GuideKey(questID, isPickUp) })
	if stop then
		Point(stop.place, questID)
	elseif isPlanning then
		return -- the arrow stays till it is planned
	else
		Point(NextPlace(questID, isPickUp), not isPickUp and questID or nil)
	end
end

-- Keeps the arrow on its way: on the mark you clicked, else on the route's next stop. When what it
-- was on is done it goes on: to the route, or to the first of the rest, planned together.
local function UpdateGuide()
	if UnitOnTaxi("player") then -- in the air: the arrow on where you land; that decides the rest
		if nextStep and nextStep.landing and not nextStep.isAirborne then
			local step = { kind = "fly", name = nextStep.name, place = nextStep.landing, isAirborne = true }
			Aim(step.place)
			nextStep = step
			if ns.PathArrowTo then
				ns.PathArrowTo(step.place, ns.Travel.StepText(step))
			end
		end
		return
	end
	local saved = Saved()
	local guide = saved.guide
	if guide then
		local thing = guide.thing and FindThing(guide.thing)
		if thing then
			Point(thing.place)
			return
		end
		local candidates, isThere = Candidates(), false
		for _, candidate in ipairs(candidates) do
			isThere = isThere or SameGuide(guide, candidate.questID, candidate.isPickUp)
		end
		if isThere then
			PointGuide(guide.questID, guide.isPickUp)
			return
		end
		if Route()[1] then
			saved.guide = nil -- on with the route
		else
			local keys = {}
			for _, candidate in ipairs(guide.thing and {} or candidates) do
				keys[#keys + 1] = GuideKey(candidate.questID, candidate.isPickUp)
			end
			local stop, isPlanning
			if keys[1] then
				stop, isPlanning = FirstOf(keys)
			end
			if isPlanning then
				return -- the rest being planned: the one done stays the guide till then
			end
			saved.guide = nil
			guide = stop and stop.questID and { questID = stop.questID, isPickUp = stop.key:find(":pick$") and true or nil } or nil
			if not guide and not saved.guide and candidates[1] and not candidates[1].isPickUp then
				guide = { questID = candidates[1].questID } -- no place known for any: the game's arrow, which knows its areas
			end
			saved.guide = guide
			if not guide then
				Release()
				return
			end
			PointGuide(guide.questID, guide.isPickUp)
			return
		end
	end
	if saved.routeHeld or not Route()[1] then
		if applied then
			Release()
		end
		return
	end
	local stop = PlanRoute().stops[1]
	if stop then
		Point(stop.place, stop.questID)
	elseif applied then
		Release()
	end
end

local function ToggleThing(id)
	local saved = Saved()
	Release()
	if saved.guide and saved.guide.thing == id then
		saved.guide = nil
		PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
	else
		saved.guide = { thing = id }
		PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
	end
	saved.routeHeld = nil
	UpdateGuide()
	ns.DrawTracker()
end

local function ToggleGuide(questID, isPickUp)
	local saved = Saved()
	Release()
	if SameGuide(saved.guide, questID, isPickUp) then
		saved.guide = nil
		PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
	else
		saved.guide = { questID = questID, isPickUp = isPickUp or nil }
		PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
	end
	saved.routeHeld = nil
	UpdateGuide()
	ns.DrawTracker()
end

-- The arrow moved in the game, by its map or quest log: Journal follows a quest you chose there, and
-- lets go for a waypoint of yours or none; the route waits until you click a mark again.
local function OnSuperTrack()
	local saved = Saved()
	if not saved.guide and not (Route()[1] and applied) then
		return
	end
	local questID = C_SuperTrack.GetSuperTrackedQuestID() or 0
	local isWaypoint = C_SuperTrack.IsSuperTrackingUserWaypoint and C_SuperTrack.IsSuperTrackingUserWaypoint()
	if (questID ~= 0 and applied == "q:" .. questID) or (applied == "w" and isWaypoint and IsOurWaypoint()) then
		return -- Journal's own
	end
	if questID ~= 0 and C_QuestLog.IsOnQuest(questID) and not isWaypoint then
		saved.guide, applied, waypoint = { questID = questID }, "q:" .. questID, nil
	elseif questID == 0 and not isWaypoint and saved.guide and saved.guide.questID and not C_QuestLog.IsOnQuest(saved.guide.questID) then
		applied, waypoint = nil, nil
		UpdateGuide() -- handed in: the game let go of it, the arrow goes on
	elseif questID == 0 and not isWaypoint and not saved.guide and applied and applied ~= "w" then
		applied, waypoint = nil, nil
		plan.signature = nil
		UpdateGuide() -- the route's quest handed in: on to the next stop
	else
		saved.guide, applied, waypoint, nextStep = nil, nil, nil, nil
		saved.routeHeld = Route()[1] ~= nil or nil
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
			if Picked()[questID] then -- picked up on the route: out of it too, as out of the tracker
				Picked()[questID] = nil
				local index = IndexIn(Route(), "q" .. questID)
				if index then
					table.remove(Route(), index)
				end
				RouteOn()
				ns.DrawTracker()
			end
		elseif button == "LeftButton" then
			ns.OpenQuest(questID)
		end
	end
end

local function GuideTip(isGuided, routeKey)
	local tip = isGuided and "Click: stop showing the way" or "Click: the gold arrow shows you the way there"
	if routeKey then
		tip = tip .. (InRoute(routeKey) and "\nShift-click: take it out of your route" or "\nShift-click: add it to your route")
	end
	local reason = routeKey and plan.waiting and plan.waiting[routeKey]
	if reason then
		tip = tip .. "\nIn your route, but not open yet: " .. reason
	end
	return tip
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
	local routeKey = "q" .. questID
	table.insert(specs, { kind = "title", key = "q" .. questID, text = title, atlas = ns.QuestAtlas(questID, true), isGray = not isComplete, color = color, onClick = OpenQuest(questID), isGuided = SameGuide(Saved().guide, questID), tip = GuideTip(SameGuide(Saved().guide, questID), routeKey), onIcon = function()
		ToggleGuide(questID)
	end, item = link and { link = link, icon = icon, index = index }, routeKey = routeKey, number = plan.numbers[routeKey] })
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
	local routeKey = spot and ("p" .. item.questID) or nil
	table.insert(specs, {
		kind = "pickup", key = "p" .. item.questID, text = title, atlas = ns.QuestAtlas(item.questID), isGuided = isGuided,
		routeKey = routeKey, number = isMarked and routeKey and plan.numbers[routeKey] or nil,
		beforeRoute = not isMarked and spot and function()
			ns.ToggleMark(spot) -- a nearby quest is tracked first, and goes up to "To pick up"
		end or nil,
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
		tip = GuideTip(isGuided, routeKey),
		onIcon = spot and function()
			if not isMarked then
				ns.ToggleMark(spot) -- on your way to it: up to "To pick up"
				if ns.Setting("routeNearby") and not InRoute("p" .. item.questID) then
					table.insert(Route(), "p" .. item.questID) -- and into your route, when that is set
					plan.signature = nil
				end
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
	local routeKey = "m" .. item.id
	table.insert(specs, {
		kind = "pickup", key = "m" .. item.id, text = entry.name, atlas = COMPASS, isGray = not isGuided and not InRoute(routeKey), isGuided = isGuided,
		routeKey = routeKey, number = plan.numbers[routeKey],
		tip = GuideTip(isGuided, routeKey),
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

-- routeKeys: the group's lines that can go in the route; shift-click its header puts them all in.
local function AddHeader(specs, key, text, isFoldedFirst, routeKeys)
	local folded = Folds()
	if folded[key] == nil then
		folded[key] = isFoldedFirst or false
	end
	table.insert(specs, { kind = "header", key = "h" .. key, text = text, isFolded = folded[key], routeKeys = routeKeys, onClick = function()
		if routeKeys and routeKeys[1] and IsShiftKeyDown() then
			ToggleGroup(routeKeys)
			return
		end
		folded[key] = not folded[key]
		ns.DrawTracker()
	end })
	return not folded[key]
end

-- The route at a glance, above everything: how many stops, how long, and the next thing to do.
local function AddRouteLine(specs)
	if not Route()[1] then
		return
	end
	local count = 0
	for _ in pairs(plan.numbers) do
		count = count + 1
	end
	local text
	if Saved().routeHeld then
		text = "Route waiting: click a mark to go on"
	elseif Saved().guide then
		text = "Route waiting while the arrow is on one mark"
	else
		local waits = 0
		for _ in pairs(plan.waiting or {}) do
			waits = waits + 1
		end
		local parts = {}
		if count > 0 then
			local stops = #plan.stops
			parts[1] = (count == 1 and "1 mark" or ("%d marks"):format(count)) .. ", " .. (stops == 1 and "1 stop" or ("%d stops"):format(stops))
		end
		if waits > 0 then
			table.insert(parts, ("%d not open yet"):format(waits))
		end
		text = "Route: " .. table.concat(parts, ", ")
		local step = ns.Travel.StepText(nextStep)
		if step then
			text = text .. ". Next: " .. step
		end
	end
	table.insert(specs, { kind = "line", text = text, color = Grey(), isRoute = true })
	table.insert(specs, { kind = "gap" })
end

local function Keys(prefix, list, field)
	local keys = {}
	for _, item in ipairs(list) do
		table.insert(keys, prefix .. (field and item[field] or item))
	end
	return keys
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
	AddRouteLine(specs)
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
	if tracked[1] and AddHeader(specs, "quests", TRACKER_HEADER_QUESTS, false, Keys("q", tracked)) then
		for _, questID in ipairs(tracked) do
			AddQuest(specs, questID, mapID)
		end
	end
	if marked[1] and AddHeader(specs, "marked", "To pick up", false, Keys("p", marked, "questID")) then
		for _, item in ipairs(marked) do
			AddPickUp(specs, item, mapID, true)
		end
	end
	local things = Things()
	if things[1] and AddHeader(specs, "things", "Tracked", false, Keys("m", things, "id")) then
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
	-- Under the mouse, a faint ring: the mark is a button.
	row.icon.ring = row.icon:CreateTexture(nil, "HIGHLIGHT")
	row.icon.ring:SetAtlas("common-roundhighlight")
	row.icon.ring:SetSize(ICON_SIZE + 10, ICON_SIZE + 10)
	row.icon.ring:SetPoint("CENTER")
	row.icon.ring:SetBlendMode("ADD")
	-- Its place in your route.
	row.icon.number = row.icon:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
	row.icon.number:SetPoint("BOTTOMRIGHT", 4, -3)
	row.icon:SetScript("OnClick", function(self)
		local spec = self:GetParent().spec
		if IsShiftKeyDown() and spec and spec.routeKey then
			if spec.beforeRoute then
				spec.beforeRoute()
			end
			ToggleRoute(spec.routeKey)
		elseif self.onClick then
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
	-- With the route in your own order, drag a line onto another to move it there.
	row:RegisterForDrag("LeftButton")
	row:SetScript("OnDragStart", function(self)
		if IsManual() and self.spec and self.spec.number then
			dragging = self.spec.routeKey
			SetCursor("UI_MOVE_CURSOR")
		end
	end)
	row:SetScript("OnDragStop", function()
		local key = dragging
		dragging = nil
		ResetCursor()
		if not key then
			return
		end
		for _, other in ipairs(rows) do
			if other:IsShown() and other:IsMouseOver() and other.spec and other.spec.number then
				MoveInRoute(key, other.spec.routeKey)
				return
			end
		end
	end)
	row:SetScript("OnEnter", function(self)
		if self.spec and (self.spec.kind == "title" or self.spec.kind == "pickup") then
			Paint(self.text, WHITE)
		elseif self.spec and self.spec.kind == "header" and self.spec.routeKeys and self.spec.routeKeys[1] then
			GameTooltip:SetOwner(self, "ANCHOR_LEFT")
			GameTooltip:SetText("Click: fold or unfold\nShift-click: put all of these in your route, or take them out", 1, 1, 1, 1, true)
			GameTooltip:Show()
		end
	end)
	row:SetScript("OnLeave", function(self)
		if self.spec and (self.spec.kind == "title" or self.spec.kind == "pickup") then
			Paint(self.text, self.spec.color or Yellow())
		end
		GameTooltip:Hide()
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
	row.icon.number:SetText(spec.number and tostring(spec.number) or "")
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

-- As you move: the pick-ups nearby drawn again when which are nearest changed.
local function CheckNearby()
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
end

local function Make()
	tracker = CreateFrame("Frame", "JournalTracker", UIParent)
	tracker:SetFrameStrata(ObjectiveTrackerFrame:GetFrameStrata())
	tracker:SetPoint("TOPRIGHT", ObjectiveTrackerFrame, "TOPRIGHT")
	local width = ObjectiveTrackerFrame:GetWidth()
	tracker:SetWidth(width and width > 0 and width or WIDTH)
	tracker:SetHeight(1)
	local elapsed, tick, nearbyIn = 0, 0, nil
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
		if nearbyIn then
			nearbyIn = nearbyIn - delta
			if nearbyIn <= 0 then
				nearbyIn = nil
				CheckNearby()
			end
		end
		elapsed = elapsed + delta
		if elapsed < MOVE_CHECK then
			return
		end
		elapsed = 0
		if IsPlayerMoving() and Saved().guide then
			UpdateGuide()
		elseif IsPlayerMoving() and Route()[1] and not Saved().routeHeld then
			UpdateGuide() -- the route ordered again from where you are now
			local shown = RouteShown()
			if shown ~= routeShown then
				ns.DrawTracker()
			end
		end
		nearbyIn = MOVE_CHECK / 2 -- the pick-ups nearby looked at a second later, not in the same frame
	end)
end

-- Ways found on the walking map: the route is ordered again on them.
ns.Travel.OnChange(function(isNew)
	if tracker and IsOn() and Route()[1] then
		plan.at = 0 -- looked at again on the new times: the order improved, or planned anew once all are known
		if isNew then
			plan.signature = nil
		end
		ns.DrawTracker()
	end
end)

-- /journal route: the route's stops in chat, in order, each with where the route chose to do it.
function ns.PrintRoute()
	if not Route()[1] then
		ns.Print("Your route is empty. Shift-click a mark in the tracker to put it in.")
		return
	end
	PlanRoute(true)
	ns.PrintRouteWhenPlanned()
end

-- A long route is planned over a few frames: printed once it is.
function ns.PrintRouteWhenPlanned()
	if ns.Travel.IsPlanning() then
		C_Timer.After(0.1, ns.PrintRouteWhenPlanned)
		return
	end
	ns.Print("Route:")
	for index, stop in ipairs(plan.stops) do
		local title = stop.questID and ns.QUEST_INFO[stop.questID] and ns.QUEST_INFO[stop.questID][1]
		local who = stop.place and stop.place.giver
		local what, name
		if stop.key:find(":pick$") then
			what = ("Pick up %s"):format(title or "a quest")
		elseif stop.key:find(":in$") then
			what = ("Hand in %s"):format(title or "a quest")
		elseif stop.key:find(":do%d+$") then
			local goal = ns.QuestGoalNames(stop.questID)[tonumber(stop.key:match(":do(%d+)$"))]
			-- an item by its name; else what is at the place chosen (one of those an objective names)
			name = goal and (goal.itemID and goal.name or who or goal.name) or "an objective"
			what = ("%s: %s"):format(title or "A quest", name)
		else
			local thing = FindThing(stop.key:sub(2))
			what = thing and (thing.entry.title or thing.entry.name) or "A mark"
		end
		local mark = plan.numbers[stop.route]
		local after = ""
		if stop.exit then -- an escort: where it leads, at once
			local goal = ns.QuestGoalNames(stop.questID)[1]
			after = (", then at once: %s, %s"):format(goal and (goal.itemID and goal.name or stop.exit.place.giver or goal.name) or "its objective", ns.WhereText(stop.exit.place))
		end
		ns.Print(("%d. %s%s%s, %s%s"):format(index, mark and ("Mark %d: "):format(mark) or "", what, who and who ~= what and who ~= name and (" (" .. who .. ")") or "", stop.place and ns.WhereText(stop.place) or "?", after))
	end
	for key, reason in pairs(plan.waiting or {}) do
		local questID = tonumber(key:sub(2))
		local title = questID and ns.QUEST_INFO[questID] and ns.QUEST_INFO[questID][1]
		ns.Print(("Not open yet: %s (%s)"):format(title or key, reason))
	end
end

-- A route setting changed: ordered again.
function ns.RedrawRoute()
	plan.signature = nil
	ns.DrawTracker()
end

function ns.DrawTracker()
	if not tracker or not IsOn() then
		return
	end
	UpdateGuide()
	if Route()[1] then
		PlanRoute() -- the numbers, also while the arrow is on one mark
	else
		plan = { stops = {}, numbers = {}, at = 0 }
	end
	routeShown = RouteShown()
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

-- A quest that leaves the log without being handed in was abandoned: you don't want to do it. It goes
-- out of the route, its marks go, and it is left out of "Pick-ups nearby" until you track or mark it
-- again. Its pages in the book stay. Asked a moment later, as the hand-in and the removal come in
-- either order, and a quest done again leaves no completed flag.
local handedIn = {}
local function OnRemoved(questID)
	C_Timer.After(1, function()
		if handedIn[questID] or C_QuestLog.IsQuestFlaggedCompleted(questID) or C_QuestLog.IsOnQuest(questID) then
			handedIn[questID] = nil
			return
		end
		Ignored()[questID] = true
		Picked()[questID] = nil
		ns.ForgetQuestMarks(questID)
		local route = Route()
		for index = #route, 1, -1 do
			if route[index] == "q" .. questID or route[index] == "p" .. questID then
				table.remove(route, index)
			end
		end
		Ask()
	end)
end

-- On the flight map, where the route flies you glows: lit as the map lights a flight point under the
-- mouse, with a soft pulse of the same light round it. Only shown: you choose the flight yourself.
local TAXI_HIGHLIGHT = 137034 -- the flight map's own light on a flight point (Interface\\TaxiFrame\\UI-Taxi-Icon-Highlight)
local flightGlow, litButton
local function HideFlight()
	if flightGlow then
		flightGlow:Hide()
	end
	if litButton then
		litButton:UnlockHighlight()
		litButton = nil
	end
end
local function ShowFlight()
	HideFlight()
	local name = IsOn() and nextStep and nextStep.kind == "fly" and nextStep.name
	if not name or not NumTaxiNodes then
		return
	end
	for index = 1, NumTaxiNodes() do
		local button = _G["TaxiButton" .. index]
		if button and button:IsShown() and TaxiNodeName(index) == name and TaxiNodeGetType(index) == "REACHABLE" then
			if not flightGlow then
				flightGlow = CreateFrame("Frame", nil, TaxiFrame)
				local light = flightGlow:CreateTexture(nil, "ARTWORK")
				light:SetAllPoints()
				light:SetTexture(TAXI_HIGHLIGHT)
				light:SetBlendMode("ADD")
				local pulse = flightGlow:CreateAnimationGroup()
				pulse:SetLooping("BOUNCE")
				local fade = pulse:CreateAnimation("Alpha")
				fade:SetFromAlpha(1)
				fade:SetToAlpha(0.3)
				fade:SetDuration(0.8)
				fade:SetSmoothing("IN_OUT")
				pulse:Play()
			end
			local size = button:GetWidth() * 2.2
			flightGlow:SetSize(size, size)
			flightGlow:SetFrameLevel(math.max(button:GetFrameLevel() - 1, 0))
			flightGlow:ClearAllPoints()
			flightGlow:SetPoint("CENTER", button)
			flightGlow:Show()
			button:LockHighlight()
			litButton = button
			return
		end
	end
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event, a, b)
	if event == "TAXIMAP_OPENED" then
		ShowFlight()
		return
	elseif event == "TAXIMAP_CLOSED" then
		HideFlight()
		return
	end
	if event == "QUEST_TURNED_IN" and tonumber(a) then
		handedIn[tonumber(a)] = true
	elseif event == "QUEST_REMOVED" and tonumber(a) then
		OnRemoved(tonumber(a))
	end
	if event == "QUEST_ACCEPTED" then
		local questID = tonumber(b) or tonumber(a) -- (log index and quest, or the quest alone, as clients have it)
		if questID and IsEscort(questID) then
			acceptedAt[questID] = GetTime()
		end
	end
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
for _, event in ipairs({ "TAXIMAP_OPENED", "TAXIMAP_CLOSED", "PLAYER_LOGIN", "PLAYER_REGEN_ENABLED", "BAG_UPDATE_COOLDOWN", "QUEST_WATCH_LIST_CHANGED", "QUEST_LOG_UPDATE",
	"QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED", "PLAYER_LEVEL_UP", "ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD", "SUPER_TRACKING_CHANGED", "PLAYER_CONTROL_GAINED", "BAG_UPDATE_DELAYED" }) do
	events:RegisterEvent(event)
end
for _, name in ipairs({ "ToggleMark", "ClearMarks" }) do
	hooksecurefunc(ns, name, Ask)
end
