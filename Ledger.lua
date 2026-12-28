-- The quest list of a zone, dungeon or chain: filtered, sorted and grouped.
local _, ns = ...

ns.QUEST_FILTERS = {
	{ key = "all", title = "All quests" },
	{ key = "rep", title = "Gives reputation" },
	{ key = "trade", title = "For my professions" },
	{ key = "loot", title = "Gear rewards" },
	{ key = "chain", title = "Part of a chain" },
	{ key = "travel", title = "Leads elsewhere" },
}
-- The views of a quest list: with the party's, while someone in it runs Journal and the setting is on.
local PARTY_FILTER = { key = "party", title = "What my party can do" }
local function HasPartyView()
	return ns.Setting("partyCanDo") and ns.PartyHasJournal()
end
function ns.QuestFilters()
	if not HasPartyView() then
		return ns.QUEST_FILTERS
	end
	local filters = { unpack(ns.QUEST_FILTERS) }
	table.insert(filters, PARTY_FILTER)
	return filters
end

-- The view shown for the one chosen: the party's only while it is there (after a reload, once their
-- Journals have spoken), all quests until then. The choice itself is kept.
function ns.ShownQuestFilter(filter)
	if filter == "party" and not HasPartyView() then
		return "all"
	end
	return filter
end

ns.QUEST_SORTS_BY = {
	{ key = "status", title = "By status" },
	{ key = "level", title = "By level" },
	{ key = "name", title = "By name" },
	{ key = "place", title = "By place" },
	{ key = "reverse", title = "Reverse order" },
}
ns.ITEM_SORTS_BY = {
	{ key = "level", title = "By level" },
	{ key = "name", title = "By name" },
	{ key = "ready", title = "Most to pick up" },
	{ key = "done", title = "Most complete" },
	{ key = "reverse", title = "Reverse order" },
}

-- Only the quests you are on are open at first: the others start folded until you open them.
local STATUS = {
	{ key = "finished", title = "Ready to hand in" },
	{ key = "active", title = "Still to do" },
	{ key = "ready", title = "Ready to pick up", isFoldedByDefault = true },
	{ key = "easy", title = "To pick up, far below your level", isFoldedByDefault = true },
	{ key = "elsewhere", title = "To pick up in other zones", isFoldedByDefault = true },
	{ key = "later", title = "Not yet", isFoldedByDefault = true },
	{ key = "done", title = "Done", isFoldedByDefault = true },
}

-- A quest of a zone that is picked up somewhere else: battlegrounds, writs and the like.
-- Whether a map is the zone or a town inside it.
local function ZoneHolds(mapID, name)
	for _ = 1, 4 do
		if not mapID then
			return false
		elseif ns.MapName(mapID) == name then
			return true
		end
		local info = C_Map.GetMapInfo(mapID)
		mapID = info and info.mapType > Enum.UIMapType.Continent and info.parentMapID or nil
	end
	return false
end

local inZone = {} -- [name][mapID] = whether: maps never move
local function IsInZone(mapID, name)
	local kept = inZone[name]
	if not kept then
		kept = {}
		inZone[name] = kept
	end
	local known = mapID and kept[mapID]
	if known == nil and mapID then
		known = ZoneHolds(mapID, name)
		kept[mapID] = known
	end
	return known or false
end

-- Where a quest is picked up, preferring the zone of the page: a giver can stand in many places.
-- The nearest of those in the zone, else the nearest of all.
local function StartIn(item, questID)
	if item.kind ~= "zones" then
		return ns.QuestPlace(questID)
	end
	local places = ns.QuestPlaces(questID)
	for _, place in ipairs(places) do
		if IsInZone(place.map, item.name) then
			return place
		end
	end
	return places[1]
end

-- A quest of a zone that nobody there gives: battleground marks, writs and the like. (StartIn's place is in
-- the zone exactly when any is: whichever is nearest, it is the same answer, so none is sorted for it.)
local function IsElsewhere(item, questID)
	if item.kind ~= "zones" then
		return false
	end
	for _, place in ipairs(ns.QuestPlacesKept(questID)) do
		if IsInZone(place.map, item.name) then
			return false
		end
	end
	return true
end

-- A quest nobody gives, that starts from an item (writs, tokens): in a zone it only comes up
-- because something it needs is found there. It is to pick up only in its own zone of the quest
-- log, or once you carry its item; elsewhere it is found by searching.
local function IsStray(item, questID)
	local quest, info = ns.QUEST_MAP[questID], ns.QUEST_INFO[questID]
	if not quest or quest.at or not quest.from or (info and ns.ZoneName(info[3]) == item.name) then
		return false
	end
	for _, itemID in ipairs(quest.from) do
		if C_Item.GetItemCount(itemID, true) > 0 then
			return false
		end
	end
	return true
end

-- How a quest that is ready to pick up is grouped in a zone: easy, elsewhere or ready;
-- "stray" is not listed at all.
local function ReadyKind(item, questID, level)
	if item.kind ~= "zones" then
		return "ready"
	elseif IsStray(item, questID) then
		return "stray"
	elseif IsElsewhere(item, questID) then
		return "elsewhere"
	end
	return ns.IsEasy(level or 0) and "easy" or "ready"
end

-- Every quest of an item that this character can have, in or out of the log.
local function QuestIDs(item)
	local ids, seen = {}, {}
	local function Add(list)
		for _, questID in ipairs(list) do
			if not seen[questID] then
				seen[questID] = true
				table.insert(ids, questID)
			end
		end
	end
	Add(item.quests)
	if item.kind ~= "chains" then
		Add(ns.LogQuestsInZone(item.name))
	end
	local mapID = item.kind == "zones" and ns.MapByName(item.name)
	if mapID then
		Add(ns.QuestsOnMap(mapID))
	end
	return ids
end

-- Quests to pick up and in the log, counted like the page of the item lists them.
-- In a zone, quests far below your level are not counted as to pick up: the page lists them apart.
ns.ItemQuestIDs = QuestIDs

function ns.OpenCount(item)
	local count = { ready = 0, active = 0, easy = 0, elsewhere = 0, stray = 0 }
	for _, questID in ipairs(QuestIDs(item)) do
		local state = ns.QuestState(questID)
		local info = ns.QUEST_INFO[questID]
		if state == "ready" then
			state = ReadyKind(item, questID, info and info[2])
		end
		if count[state] then
			count[state] = count[state] + 1
		end
	end
	return count.ready, count.active, count.easy
end

-- The quests a zone's page lists under "Ready to pick up", by the same rules OpenCount counts them.
function ns.ReadyQuestIDs(item)
	local ready = {}
	for _, questID in ipairs(QuestIDs(item)) do
		local info = ns.QUEST_INFO[questID]
		if ns.QuestState(questID) == "ready" and ReadyKind(item, questID, info and info[2]) == "ready" then
			table.insert(ready, questID)
		end
	end
	return ready
end

local function StatusKey(questID, state)
	if state == "active" and C_QuestLog.IsComplete(questID) then
		return "finished"
	end
	return state
end

local function Describe(item, questID)
	local state, reason = ns.QuestState(questID)
	local title, level = ns.QuestTitle(questID)
	local place, quest = StartIn(item, questID), item.isWholeLog and ns.LogQuest(questID)
	return {
		id = questID, title = title, level = level, state = state, reason = reason,
		status = StatusKey(questID, state), note = item.notes[questID] or "",
		place = quest and quest.zone or (place and ns.MapName(place.map)) or "Elsewhere", giver = place and place.giver or "",
	}
end

local function MatchesSearch(quest, search)
	local goal, story = ns.QuestText(quest.id)
	if ns.Matches(search, quest.title, tostring(quest.id), quest.place, quest.giver, goal, story) then
		return true
	end
	for _, tag in pairs(quest.tags) do
		if ns.Matches(search, tag) then
			return true
		end
	end
	for _, objective in ipairs((ns.LogQuest(quest.id) or {}).objectives or {}) do
		if ns.Matches(search, objective.text) then
			return true
		end
	end
	for _, bagItem in ipairs(ns.BagItems(quest.id)) do
		if ns.Matches(search, bagItem.name) then
			return true
		end
	end
	return false
end

local function Compare(key, isReversed)
	return function(a, b)
		if a[key] ~= b[key] then
			if isReversed then
				a, b = b, a
			end
			return a[key] < b[key]
		elseif a.level ~= b.level then
			return a.level < b.level
		end
		return a.id < b.id
	end
end

-- Sorts quests into { title, quests } groups.
local function Group(quests, options, isPlace)
	local sort, groups = options.sort, {}
	if sort == "status" then
		table.sort(quests, Compare("level", options.isReversed))
		for _, status in ipairs(STATUS) do
			local group = { title = status.title, isFoldedByDefault = status.isFoldedByDefault }
			for _, quest in ipairs(quests) do
				local kind = isPlace and quest.status == "ready" and quest.readyKind or quest.status
				if kind == status.key then
					table.insert(group, quest)
				end
			end
			table.insert(groups, group)
		end
	elseif sort == "place" then
		table.sort(quests, Compare("place", options.isReversed))
		for _, quest in ipairs(quests) do
			local group = groups[#groups]
			if not group or group.title ~= quest.place then
				group = { title = quest.place }
				table.insert(groups, group)
			end
			table.insert(group, quest)
		end
	else
		table.sort(quests, Compare(sort == "name" and "title" or "level", options.isReversed))
		quests.title = "Quests"
		groups[1] = quests
	end
	return groups
end

-- What is still missing for a quest in the log: "2/8 Wolf Meat, 0/1 Wolf Heart".
function ns.MissingText(questID)
	local missing = {}
	for _, objective in ipairs((ns.LogQuest(questID) or {}).objectives or {}) do
		if not objective.done then
			table.insert(missing, objective.text)
		end
	end
	return missing[1] and table.concat(missing, ", ")
end

local function QuestRow(item, quest, options)
	local text = ns.StateText(quest.state, quest.reason)
	if quest.status == "finished" then
		text = "Ready to hand in"
	elseif quest.state == "active" then
		text = ns.MissingText(quest.id) or text
	end
	-- A holiday's quest says so, whatever heading the game files it under, and in your log when the
	-- holiday is back: "Seasonal - Ready to hand in - from 4 January". One to pick up says it in its state.
	local isSeasonal = type((ns.QUEST_MAP[quest.id] or {}).event) == "string"
	if isSeasonal and (quest.status == "finished" or quest.state == "active") then
		local back = ns.EventBack(quest.id)
		text = back and (text .. " - " .. back) or text
	end
	if isSeasonal and item.name ~= "Seasonal" then
		text = "Seasonal - " .. text
	elseif item.isWholeLog and options.sort ~= "place" then
		text = quest.place .. " - " .. text
	end
	if quest.state == "ready" or quest.state == "later" then
		text = quest.place == item.name and (text .. ", " .. quest.giver) or (text .. ", " .. quest.place)
	end
	local kind = quest.state ~= "done" and ns.QuestTag(quest.id)
	if kind and not (item.kind == "dungeons" and kind ~= "Elite" and kind:sub(1, 5) ~= "Group") then -- a dungeon's page says it already
		text = kind .. ", " .. text
	end
	local tag = quest.tags[ns.ShownQuestFilter(options.filter)] or (quest.note ~= "" and quest.note)
	local entry = ns.QuestEntry(quest.id, quest.state, "")
	entry.sub = tag and (tag .. " - " .. text) or text
	entry.selected = quest.id == options.selectedID
	for _, lead in ipairs(ns.LeadsTo(quest.id)) do
		if not entry.right and lead[2] ~= item.name then
			entry.right = "to " .. lead[2]
		end
	end
	return entry
end

-- What is left to do here, in one sentence.
local function RunText(count)
	if count.finished + count.active + count.ready + count.easy + count.elsewhere == 0 then
		return count.later > 0 and "Nothing to do here right now." or "Everything here is done."
	elseif count.active + count.ready + count.easy + count.elsewhere == 0 then
		return count.finished == 1 and "Nothing left but to hand in 1 quest." or ("Nothing left but to hand in %d quests."):format(count.finished)
	end
	local parts = {}
	for _, part in ipairs({ { count.finished, "%d to hand in" }, { count.active, "%d still to do" }, { count.ready, "%d to pick up" }, { count.easy, "%d far below your level" }, { count.elsewhere, "%d to pick up elsewhere" }, { count.later, "%d later" } }) do
		if part[1] > 0 then
			table.insert(parts, part[2]:format(part[1]))
		end
	end
	return table.concat(parts, ", ") .. "."
end

-- options: filter, sort, isReversed, search, selectedID.
-- Returns page entries and the IDs of the listed quests, in the same order.
function ns.Ledger(item, options)
	local filter = ns.ShownQuestFilter(options.filter)
	local quests, count = {}, { finished = 0, active = 0, ready = 0, easy = 0, elsewhere = 0, stray = 0, later = 0, done = 0, closed = 0 }
	for _, questID in ipairs(QuestIDs(item)) do
		local quest = Describe(item, questID)
		local kind = quest.status == "ready" and ReadyKind(item, questID, quest.level) or quest.status
		quest.readyKind = quest.status == "ready" and (kind == "stray" and "elsewhere" or kind) or nil -- found by a search: with the other zones
		count[kind] = count[kind] + 1
		-- A zone's list leaves out what you have done, but not in the party's view: done by you, not by them.
		local isListed = quest.status ~= "closed" and (kind ~= "stray" or options.search ~= "") and (quest.status ~= "done" or item.kind ~= "zones" or options.search ~= "" or filter == "party")
		if isListed then
			quest.tags = ns.QuestTags(questID)
		end
		if isListed and (options.search == "" or MatchesSearch(quest, options.search)) then
			if filter == "party" then -- who can pick it up, as their own Journal says
				local names = ns.PartyCanDo(questID)
				quest.tags.party = names and (table.concat(names, ", ") .. " can pick it up") or nil
			end
			if filter == "all" or quest.tags[filter] then
				table.insert(quests, quest)
			end
		end
	end

	local entries, ids = { { text = RunText(count) } }, {}
	if item.kind == "chains" and options.sort == "status" and filter == "all" and options.search == "" then
		table.insert(entries, { heading = "Steps" })
		for _, entry in ipairs(ns.StepEntries(item, options.selectedID)) do
			table.insert(entries, entry)
			table.insert(ids, entry.questID)
		end
		return entries, ids
	end
	for _, group in ipairs(Group(quests, options, item.kind == "zones")) do
		if #group > 0 then
			local isPrep = item.kind == "dungeons" and group[1].status == "ready" and options.sort == "status"
			local chosen
			for _, quest in ipairs(group) do
				chosen = quest.id == options.selectedID and quest.id or chosen
			end
			table.insert(entries, { heading = ("%s (%d)"):format(isPrep and "Pick up before you go" or group.title, #group),
				isFoldedByDefault = group.isFoldedByDefault, chosen = chosen })
		end
		local byZone = item.isWholeLog and options.sort == "status" and group[1] and group[1].status == "active"
		if byZone then -- Still to do in your whole log: zone by zone, nearest level first within each
			local first = {}
			for index, quest in ipairs(group) do
				first[quest.place] = first[quest.place] or index
			end
			table.sort(group, function(a, b)
				if a.place ~= b.place then
					return first[a.place] < first[b.place] -- the zones in the order the list met them
				elseif (a.level or 0) ~= (b.level or 0) then
					return (a.level or 0) < (b.level or 0)
				end
				return a.id < b.id
			end)
		end
		-- A dungeon's quests: those done inside first, then the errands outside that lead in, each
		-- under its own line when there are both. Quests of one chain go together under the chain,
		-- in its order; a chain counts as inside when one of its steps is.
		local rows = nil
		if item.kind == "dungeons" and item.entrance and options.sort == "status" and #group > 1 then
			rows = {}
			local parts, chainsOf = { inside = {}, outside = {} }, {}
			local members = {}
			for _, quest in ipairs(group) do
				local chain = ns.ChainOf(quest.id)
				if chain then
					members[chain] = (members[chain] or 0) + 1
				end
			end
			for _, quest in ipairs(group) do
				local chain = ns.ChainOf(quest.id)
				local isInside = ns.QuestInside(quest.id, item.entrance)
				if chain and members[chain] > 1 then
					local block = chainsOf[chain]
					if not block then
						block = { chain = chain, quests = {} }
						chainsOf[chain] = block
						table.insert(parts.outside, block)
					end
					table.insert(block.quests, quest)
					block.isInside = block.isInside or isInside
				else
					table.insert(isInside and parts.inside or parts.outside, { quest = quest })
				end
			end
			for index = #parts.outside, 1, -1 do -- chains with a step inside move up
				local block = parts.outside[index]
				if block.isInside then
					table.remove(parts.outside, index)
					table.insert(parts.inside, 1, block)
				end
			end
			local function Sorted(list) -- chains first, as they met the list; loose quests after
				local chained, loose = {}, {}
				for _, block in ipairs(list) do
					table.insert(block.chain and chained or loose, block)
				end
				table.sort(chained, function(a, b)
					return a.quests[1].order < b.quests[1].order
				end)
				for _, block in ipairs(loose) do
					table.insert(chained, block)
				end
				return chained
			end
			for index, quest in ipairs(group) do
				quest.order = index
			end
			local hasBoth = #parts.inside > 0 and #parts.outside > 0
			for _, part in ipairs({ { "Inside", parts.inside }, { "Outside, leading in", parts.outside } }) do
				if hasBoth and #part[2] > 0 then
					table.insert(rows, { subheading = part[1] })
				end
				for _, block in ipairs(Sorted(part[2])) do
					if block.chain then
						local steps = {}
						for step, questID in ipairs(block.chain.quests) do
							steps[questID] = step
						end
						table.sort(block.quests, function(a, b)
							return (steps[a.id] or 0) < (steps[b.id] or 0)
						end)
						table.insert(rows, { chain = block.chain })
						for _, quest in ipairs(block.quests) do
							table.insert(rows, { quest = quest, indent = 1 })
						end
					else
						table.insert(rows, { quest = block.quest })
					end
				end
			end
		end
		if rows then
			for _, row in ipairs(rows) do
				if row.subheading then
					table.insert(entries, { subheading = row.subheading })
				elseif row.chain then
					table.insert(entries, ns.ItemEntry(row.chain))
				else
					local entry = QuestRow(item, row.quest, options)
					entry.indent = row.indent
					table.insert(entries, entry)
					table.insert(ids, row.quest.id)
				end
			end
		end
		local place
		for _, quest in ipairs(rows and {} or group) do
			if byZone and quest.place ~= place then
				place = quest.place
				table.insert(entries, { subheading = place })
			end
			table.insert(entries, QuestRow(item, quest, options))
			table.insert(ids, quest.id)
		end
	end
	if #ids == 0 then
		local isFiltered = filter ~= "all" or options.search ~= ""
		local text = isFiltered and "No quests here match. Choose All quests to see the rest." or "No quests here right now."
		if filter == "party" and options.search == "" then
			text = "None here your party can pick up, as far as their Journals have said."
		end
		table.insert(entries, { text = text, faded = true })
	end
	return entries, ids
end

local function LevelBand(level)
	local first = math.floor(level / 10) * 10
	return first < 10 and "Level 1-9" or ("Level %d-%d"):format(first, first + 9)
end

-- Zones, dungeons or chains in the chosen order, with a heading for each level range.
function ns.ItemList(items, options, openItem)
	local list = {}
	for _, item in ipairs(items) do
		local count = item.kind == "chains" and ns.ChainProgress(item) or ns.Progress(item)
		local entry = { item = item, id = item.name, level = item.low, name = item.name, ready = item.kind ~= "chains" and ns.OpenCount(item) or 0, done = count.done / math.max(1, count.total) }
		if item.kind == "chains" then
			local state = count.next and count.states[count.next][1]
			entry.ready = (state == "ready" or state == "active") and not count.isClosed and 1 or 0
			entry.id = tostring(item.key)
		end
		entry[1] = entry[options.sort]
		table.insert(list, entry)
	end
	-- Most ready and most done are the interesting end, so those start at the top.
	local isDescending = options.sort == "ready" or options.sort == "done"
	table.sort(list, Compare(1, isDescending ~= options.isReversed))
	local entries, band = {}, nil
	for index, sorted in ipairs(list) do -- All zones first, above the level ranges
		if sorted.item.isWholeLog and index > 1 then
			table.insert(list, 1, table.remove(list, index))
			break
		end
	end
	for _, sorted in ipairs(list) do
		local newBand = not sorted.item.isWholeLog and options.sort == "level" and LevelBand(sorted.level)
		if newBand and newBand ~= band then
			band = newBand
			table.insert(entries, { heading = band })
		end
		local entry = ns.ItemEntry(sorted.item)
		entry.selected = sorted.item == openItem
		table.insert(entries, entry)
	end
	return entries
end
