-- Works out progress per zone, quest chains, what to do next, and the plan.
-- A guide item is a zone, dungeon or chain: { kind, key, name, quests, notes, low, high }.
local _, ns = ...

local MIN_CHAIN = 3 -- shorter chains are not worth planning
local MAX_SHARED = 0.6 -- a branch that is mostly part of a longer chain is left out
local LEVELS_BELOW, LEVELS_ABOVE = 6, 3 -- quests this far from the player's level are worth doing

local zones, zonesByName, mapsByName
local chains, chainsByEnd, chainOfQuest
local nextQuests -- [questID] = { quests that need it first }
local questsByMap -- [uiMapID] = { quests that start, happen or finish there }

local NO_NOTES = setmetatable({}, { __index = function() return "" end })

local function Info(questID)
	local title, level, _, _, _, isRepeatable = unpack(ns.QUEST_INFO[questID], 1, 6)
	return title, level, isRepeatable
end

local function ByLevel(a, b)
	local _, levelA = Info(a)
	local _, levelB = Info(b)
	if levelA ~= levelB then
		return levelA < levelB
	end
	return a < b
end

local function LevelsOverlap(item, below, above)
	local level = UnitLevel("player")
	return item.low - above <= level and item.high + below >= level
end

-- Zones have quests of many levels, so those need one near the player's level.
function ns.IsForMyLevel(item)
	if item.kind == "zones" then
		local count = ns.Progress(item)
		return count.near + count.active > 0
	end
	return LevelsOverlap(item, LEVELS_BELOW, LEVELS_ABOVE)
end

-- Zones

function ns.MapByName(name)
	if not mapsByName then
		mapsByName = {}
		for _, giver in ipairs(ns.QUEST_STARTERS) do
			for offset = 2, #giver, 3 do
				local info = C_Map.GetMapInfo(giver[offset])
				if info then
					mapsByName[info.name] = info.mapID
				end
			end
		end
	end
	return mapsByName[name]
end

-- A map by its name in any case: "darkshore" finds Darkshore.
function ns.MapNamed(text)
	ns.MapByName("")
	for name, mapID in pairs(mapsByName) do
		if name:lower() == text then
			return mapID
		end
	end
end

-- Levels of the middle 80% of quests, so one odd quest does not stretch the range. Repeatable
-- quests count only where there is nothing else (the Commendation Signets of Reputation).
local function SetLevels(zone)
	local levels = {}
	for _, withRepeatable in ipairs({ false, true }) do
		for _, questID in ipairs(#levels == 0 and zone.quests or {}) do
			local _, level, isRepeatable = Info(questID)
			if level > 0 and (withRepeatable or not isRepeatable) then
				table.insert(levels, level)
			end
		end
	end
	table.sort(levels)
	zone.low = levels[math.max(1, math.ceil(#levels * 0.1))] or 0
	zone.high = levels[math.max(1, math.ceil(#levels * 0.9))] or 0
end

local function BuildZones()
	zones, zonesByName = {}, {}
	local names = {}
	for questID in pairs(ns.QUEST_MAP) do
		local area = ns.IsEligible(questID) and ns.QUEST_INFO[questID][3] or 0
		if area ~= 0 then
			names[area] = names[area] or ns.ZoneName(area)
			local zone = zonesByName[names[area]]
			if not zone then
				zone = { kind = "zones", key = names[area], name = names[area], quests = {}, notes = NO_NOTES }
				zone.isPlace = area > 0 and ns.MapByName(zone.name) ~= nil
				zone.isKind = area < 0 -- a kind of quest (class, profession, festival), not a place
				zonesByName[zone.name] = zone
				table.insert(zones, zone)
			end
			table.insert(zone.quests, questID)
		end
	end
	for _, zone in ipairs(zones) do
		SetLevels(zone)
	end
	table.sort(zones, function(a, b)
		if a.low ~= b.low then
			return a.low < b.low
		end
		return a.name < b.name
	end)
end

function ns.Zones()
	if not zones then
		BuildZones()
	end
	return zones
end

-- Real zones, or the rest: class, profession, battleground and event quests.
local function ZonesWhere(isPlace)
	local found = {}
	for _, zone in ipairs(ns.Zones()) do
		if zone.isPlace == isPlace and not ns.IsDungeonName(zone.name) then
			table.insert(found, zone)
		end
	end
	return found
end

function ns.Places()
	return ZonesWhere(true)
end

function ns.OtherZones()
	return ZonesWhere(false)
end

function ns.ZoneByName(name)
	ns.Zones()
	return zonesByName[name]
end

-- Counts by state. Repeatable and closed quests do not count towards the total.
function ns.Progress(item)
	local count = { total = 0, done = 0, ready = 0, active = 0, later = 0, near = 0 }
	local level = UnitLevel("player")
	for _, questID in ipairs(item.quests) do
		local _, questLevel, isRepeatable = Info(questID)
		local state = ns.QuestState(questID)
		if state ~= "closed" and not isRepeatable then
			count.total = count.total + 1
			count[state] = count[state] + 1
			if state == "ready" and questLevel >= level - LEVELS_BELOW and questLevel <= level + LEVELS_ABOVE then
				count.near = count.near + 1
			end
		end
	end
	return count
end

-- Chains

-- One quest that has to come first from a list where any will do.
local function PickAny(list)
	local pick
	for _, questID in ipairs(list) do
		if ns.IsEligible(questID) then
			if C_QuestLog.IsQuestFlaggedCompleted(questID) or C_QuestLog.IsOnQuest(questID) then
				return questID
			end
			pick = pick or questID
		end
	end
	return pick
end

-- Every quest needed for the last one, in an order that can be followed.
local function StepsTo(lastID)
	local steps, seen = {}, {}
	local function Visit(questID)
		if seen[questID] or not ns.IsEligible(questID) then
			return
		end
		seen[questID] = true
		local quest = ns.QUEST_MAP[questID]
		local earlier = {}
		for _, otherID in ipairs(quest.all or {}) do
			if ns.IsEligible(otherID) then
				table.insert(earlier, otherID)
			end
		end
		table.insert(earlier, PickAny(quest.any or {})) -- nil adds nothing
		table.sort(earlier, ByLevel)
		for _, otherID in ipairs(earlier) do
			Visit(otherID)
		end
		table.insert(steps, questID)
	end
	Visit(lastID)
	return steps
end

local function CreateChain(lastID, steps)
	local title = Info(lastID)
	local chain = { kind = "chains", key = lastID, name = title, quests = steps, notes = NO_NOTES, zones = {} }
	local seen = {}
	for _, questID in ipairs(steps) do
		local _, level = Info(questID)
		if level > 0 then
			chain.low = math.min(chain.low or level, level)
			chain.high = math.max(chain.high or level, level)
		end
		local area = ns.QUEST_INFO[questID][3]
		local zone = area and area > 0 and ns.ZoneName(area) -- places only: "Special" or "Seasonal" is a sort, not a road
		if zone and not seen[zone] then
			seen[zone] = true
			table.insert(chain.zones, zone)
		end
	end
	chain.low, chain.high = chain.low or 0, chain.high or 0
	return chain
end

local function BuildChains()
	local found = {}
	nextQuests = {}
	for questID, quest in pairs(ns.QUEST_MAP) do
		if ns.IsEligible(questID) then
			for _, list in ipairs({ quest.all or {}, quest.any or {} }) do
				for _, earlierID in ipairs(list) do
					nextQuests[earlierID] = nextQuests[earlierID] or {}
					table.insert(nextQuests[earlierID], questID)
				end
			end
		end
	end
	for questID in pairs(ns.QUEST_MAP) do
		if ns.IsEligible(questID) and not nextQuests[questID] then
			local steps = StepsTo(questID)
			if #steps > 1 then
				table.insert(found, CreateChain(questID, steps))
			end
		end
	end
	table.sort(found, function(a, b)
		if #a.quests ~= #b.quests then
			return #a.quests > #b.quests
		end
		return a.key < b.key
	end)

	chains, chainsByEnd, chainOfQuest = {}, {}, {}
	local titled = {} -- the same steps under other quest IDs (the game keeps copies): one chain
	for _, chain in ipairs(found) do -- longest first
		-- What a player sees of a chain: its name, its first step and who gives it, its length.
		local first = chain.quests[1]
		local start = ns.QuestPlaces(first)[1]
		local signature = table.concat({ chain.name, Info(first) or "", start and start.giver or "", #chain.quests }, "\0")
		local twin = titled[signature]
		if twin and ns.ChainProgress(chain).done > ns.ChainProgress(twin).done then
			twin.quests, chain.quests, twin.key, chain.key = chain.quests, twin.quests, chain.key, twin.key -- list the copy you are walking
		end
		chain.twinOf = twin
		titled[signature] = twin or chain
	end
	for _, chain in ipairs(found) do -- longest first
		if chain.twinOf then -- its steps belong to the chain that is listed
			for _, questID in ipairs(chain.quests) do
				chainOfQuest[questID] = chainOfQuest[questID] or chain.twinOf
			end
			chainsByEnd[chain.key] = chain.twinOf
		end
	end
	for _, chain in ipairs(found) do -- longest first
		local shared = 0
		for _, questID in ipairs(chain.quests) do
			if chainOfQuest[questID] and chainOfQuest[questID] ~= chain then
				shared = shared + 1
			else
				chainOfQuest[questID] = chain
			end
		end
		chainsByEnd[chain.key] = chainsByEnd[chain.key] or chain
		local _, _, isRepeatable = Info(chain.key)
		if #chain.quests >= MIN_CHAIN and not isRepeatable and not chain.twinOf and shared / #chain.quests < MAX_SHARED then
			table.insert(chains, chain)
		end
	end
	table.sort(chains, function(a, b)
		if a.low ~= b.low then
			return a.low < b.low
		elseif a.name ~= b.name then
			return a.name < b.name
		end
		return a.key < b.key
	end)
	-- Chains that share a name are told apart by their last quest.
	local named, ends = {}, {}
	for _, chain in ipairs(chains) do
		named[chain.name] = (named[chain.name] or 0) + 1
	end
	for _, chain in ipairs(chains) do
		if named[chain.name] > 1 then
			local last = Info(chain.key) -- every quest in the data has its title (export_test.py)
			local id = chain.name .. "\0" .. last
			ends[id] = (ends[id] or 0) + 1
			chain.ending = last
		end
	end
	-- Still alike: told apart by where they start, then by their length. Never by a quest ID.
	for _, chain in ipairs(chains) do
		if chain.ending and ends[chain.name .. "\0" .. chain.ending] > 1 then
			local start = ns.QuestPlaces(chain.quests[1])[1]
			local from = start and start.giver ~= "" and start.giver or chain.zones[1]
			chain.ending = from and ("%s, from %s"):format(chain.ending, from) or ("%s, %d steps"):format(chain.ending, #chain.quests)
		end
	end
end

function ns.Chains()
	if not chains then
		BuildChains()
	end
	return chains
end

-- The longest chain a quest belongs to, or nil.
function ns.ChainOf(questID)
	ns.Chains()
	return chainOfQuest[questID]
end

local function NextQuests(questID)
	ns.Chains()
	return nextQuests[questID] or {}
end

-- The nearest later quest in the chain that gives something to wear: questID, itemID.
function ns.ChainReward(questID)
	local queue, seen = { questID }, { [questID] = true }
	local index = 1
	while queue[index] do
		for _, nextID in ipairs(NextQuests(queue[index])) do
			if not seen[nextID] then
				seen[nextID] = true
				table.insert(queue, nextID)
				for _, itemID in ipairs(ns.QUEST_MAP[nextID].reward or {}) do
					if ns.IsWearable(itemID) then
						return nextID, itemID
					end
				end
			end
		end
		index = index + 1
	end
end

-- Other maps a quest sends you to: { { verb, map name }, ... }.
function ns.LeadsTo(questID)
	local leads, seen = {}, {}
	local start = ns.QuestPlaces(questID)[1]
	local function Add(verb, place)
		local info = place and C_Map.GetMapInfo(place.map)
		local isZone = info and info.mapType > Enum.UIMapType.Continent -- "Kalimdor" helps nobody
		if isZone and place.map ~= (start and start.map) and not seen[place.map] then
			seen[place.map] = true
			table.insert(leads, { verb, ns.MapName(place.map) })
		end
	end
	for _, goal in ipairs(ns.QuestGoals(questID)) do
		local place = goal.places[1]
		if place and place.inside and not seen[place.inside] then
			seen[place.inside] = true
			table.insert(leads, { "Objective in", place.inside })
		elseif not (place and place.inside) then
			Add("Objective in", place)
		end
	end
	Add("Hand in at", ns.FinishPlaces(questID)[1])
	for _, nextID in ipairs(NextQuests(questID)) do
		Add("Continues in", ns.QuestPlaces(nextID)[1])
	end
	return leads
end

-- Every quest that starts, happens or finishes on a map.
-- Read straight from the data: only the maps are wanted, so no places are made, sorted or named.
-- The same maps as ns.QuestPlaces, ns.FinishPlaces and ns.QuestGoals give.
function ns.QuestsOnMap(mapID)
	if not questsByMap then
		questsByMap = {}
		for questID, quest in pairs(ns.QUEST_MAP) do
			if ns.IsEligible(questID) then
				local seen = {}
				local function AddMaps(list, index)
					local giver = list[index]
					for offset = 2, #giver, 3 do
						local map = giver[offset]
						if not seen[map] then
							seen[map] = true
							questsByMap[map] = questsByMap[map] or {}
							table.insert(questsByMap[map], questID)
						end
					end
				end
				for _, index in ipairs(quest.at or {}) do
					AddMaps(ns.QUEST_STARTERS, index)
				end
				for _, index in ipairs(quest.to or quest.at or {}) do
					AddMaps(ns.QUEST_STARTERS, index)
				end
				for _, goal in ipairs(quest.goals or {}) do
					for position = 2, #goal do
						AddMaps(ns.QUEST_TARGETS, goal[position])
					end
				end
			end
		end
	end
	return questsByMap[mapID] or {}
end

-- states: [questID] = { state, reason }. A step that a later step replaced counts as done.
function ns.ChainProgress(chain)
	local progress = { done = 0, total = #chain.quests, states = {} }
	local isPassed = false
	for index = #chain.quests, 1, -1 do
		local questID = chain.quests[index]
		local state, reason = ns.QuestState(questID)
		if state == "closed" then
			if isPassed then
				state = "done"
			else
				progress.isClosed = true
			end
		elseif state == "done" or state == "active" then
			isPassed = true
		end
		progress.states[questID] = { state, reason }
		if state == "done" then
			progress.done = progress.done + 1
		end
	end
	for _, wanted in ipairs({ "active", "ready", "later" }) do
		for _, questID in ipairs(chain.quests) do
			if not progress.next and progress.states[questID][1] == wanted then
				progress.next = questID
			end
		end
	end
	return progress
end

-- Where the quests in the log take you, the busiest place first:
-- { name, finished, active, item (its zone or dungeon, or nil) }.
function ns.Travels()
	local places, byName = {}, {}
	local function Count(name, field)
		local place = byName[name]
		if not place then
			place = { name = name, finished = 0, active = 0, item = ns.GuideItem("dungeons", name) or ns.ZoneByName(name) }
			byName[name] = place
			table.insert(places, place)
		end
		place[field] = place[field] + 1
	end
	for _, questID in ipairs(ns.AllLogQuests()) do
		local stops = {}
		if C_QuestLog.IsComplete(questID) then
			stops[1] = ns.FinishPlaces(questID)[1]
		else
			for _, goal in ipairs(ns.QuestGoals(questID)) do
				table.insert(stops, goal.places[1])
			end
		end
		local seen = {}
		for _, stop in ipairs(stops) do
			local name = ns.MapName(stop.map)
			if not seen[name] then
				seen[name] = true
				Count(name, C_QuestLog.IsComplete(questID) and "finished" or "active")
			end
		end
		if #stops == 0 then
			Count(ns.LogQuest(questID).zone, C_QuestLog.IsComplete(questID) and "finished" or "active")
		end
	end
	table.sort(places, function(a, b)
		if a.finished + a.active ~= b.finished + b.active then
			return a.finished + a.active > b.finished + b.active
		end
		return a.name < b.name
	end)
	return places
end

-- Suggestions

local function Best(candidates, limit)
	table.sort(candidates, function(a, b)
		if a.score ~= b.score then
			return a.score > b.score
		elseif a.item.low ~= b.item.low then
			return a.item.low < b.item.low
		end
		return a.item.name < b.item.name
	end)
	local best = {}
	for index = 1, math.min(limit, #candidates) do
		best[index] = candidates[index].item
	end
	return best
end

-- Zones with the most to do around the player's level. Quests in the log count double.
function ns.SuggestZones(limit)
	local candidates = {}
	for _, zone in ipairs(ns.Zones()) do
		local count = zone.isPlace and ns.Progress(zone)
		if count and count.near + count.active > 0 then
			table.insert(candidates, { item = zone, score = count.near + count.active * 2 })
		end
	end
	return Best(candidates, limit)
end

-- Dungeons for the player's level. Those with quests in the log come first.
function ns.SuggestDungeons(limit)
	local candidates = {}
	local level = UnitLevel("player")
	for _, dungeon in ipairs(ns.Dungeons()) do
		local count = ns.Progress(dungeon)
		if level >= dungeon.low and level <= dungeon.high + 2 and count.active + count.ready > 0 then
			table.insert(candidates, { item = dungeon, score = count.active * 100 + count.ready })
		end
	end
	return Best(candidates, limit)
end

-- Chains already started, with a next step that can be done now.
function ns.SuggestChains(limit)
	local candidates = {}
	local level = UnitLevel("player")
	for _, chain in ipairs(ns.Chains()) do
		local progress = ns.ChainProgress(chain)
		local state = progress.next and progress.states[progress.next][1]
		if progress.done + (state == "active" and 1 or 0) > 0 and not progress.isClosed and (state == "active" or state == "ready") then
			local _, nextLevel = Info(progress.next)
			table.insert(candidates, { item = chain, score = (state == "active" and 1000 or 0) - math.abs(nextLevel - level) })
		end
	end
	return Best(candidates, limit)
end

function ns.Dungeons()
	return ns.InterestOptions(ns.INTEREST.dungeons)
end

function ns.IsDungeonName(name)
	for _, dungeon in ipairs(ns.Dungeons()) do
		if dungeon.name == name then
			return true
		end
	end
	return false
end

-- The plan: guide items the player wants to keep an eye on, saved per character.

local function Plan()
	JournalCharDB = JournalCharDB or {}
	JournalCharDB.plan = JournalCharDB.plan or {}
	return JournalCharDB.plan
end

local function PlanIndex(item)
	for index, saved in ipairs(Plan()) do
		if saved.kind == item.kind and saved.key == item.key then
			return index
		end
	end
end

function ns.IsPlanned(item)
	return PlanIndex(item) ~= nil
end

function ns.Unpin(item)
	local index = PlanIndex(item)
	if index then
		table.remove(Plan(), index)
	end
end

-- How many times a tracked recipe is to be made; 1 when not tracked.
function ns.PlanTimes(item)
	local index = PlanIndex(item)
	return index and Plan()[index].times or 1
end

function ns.ChangePlanTimes(item, step)
	local index = PlanIndex(item)
	if index then
		local saved = Plan()[index]
		saved.times = math.max(1, (saved.times or 1) + step)
	end
end

function ns.TogglePlan(item)
	local index = PlanIndex(item)
	if index then
		table.remove(Plan(), index)
	else
		table.insert(Plan(), { kind = item.kind, key = item.key })
	end
end

function ns.GuideItem(kind, key)
	if ns.KINDS_OF_LORE[kind] or kind == "quest" then
		return nil
	elseif kind == "zones" then
		return ns.ZoneByName(key)
	elseif kind == "chains" then
		ns.Chains()
		return chainsByEnd[key]
	end
	for _, dungeon in ipairs(ns.Dungeons()) do
		if dungeon.key == key then
			return dungeon
		end
	end
end

-- Pinned items, creatures, recipes and factions.
function ns.PinnedLore()
	local entries = {}
	for _, saved in ipairs(Plan()) do
		table.insert(entries, ns.KINDS_OF_LORE[saved.kind] and ns.Lore(saved.kind, saved.key) or nil)
	end
	return entries
end

function ns.PinnedQuests()
	local quests = {}
	for _, saved in ipairs(Plan()) do
		if saved.kind == "quest" then
			table.insert(quests, saved.key)
		end
	end
	return quests
end

function ns.PlannedItems()
	local items = {}
	for _, saved in ipairs(Plan()) do
		table.insert(items, (ns.GuideItem(saved.kind, saved.key))) -- nil adds nothing
	end
	return items
end
