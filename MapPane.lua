-- The World tab: choose an interest on the left page, see its quests on the map
-- on the right page. The same map can also be opened in a window of its own.
local _, ns = ...

local MAX_ROWS = 300 -- longer lists need a search
local MAP_BUTTONS = 34 -- space below the map
local PIN_SIZE, LARGE_PIN_SIZE = 18, 24
local WINDOW_WIDTH, WINDOW_HEIGHT = 1050, 790
local MIN_WIDTH, MIN_HEIGHT, MAX_WIDTH, MAX_HEIGHT = 480, 400, 2400, 1700

local panel, window
local rowsShown = {} -- options and quests in the list
local found = {} -- quest entries shown on the map
local interest, option, search, focusID = ns.INTERESTS[1], nil, "", nil
local marks = {} -- what the player marked, always on the map
local marker -- a place to show that is not a quest, see ShowPlace
local mapID, playerMapID
local area -- the zone or continent the lists are about: chosen above the list, or on the map
local listKey = 0 -- changes when the list should start at the top
local Refresh, Choose, ClickQuest, AreaMenu
local pinQuests -- the quests of the icon last clicked, when it has more than one

local MapName = ns.MapName

local function OpenMap(newMapID)
	mapID, area = newMapID, newMapID
	if marker and marker.dungeon or option and option.kind == "dungeons" then
		option = nil -- another place: the list goes back to what is there
	end
	marker = nil
	if interest.key == "zone" then
		focusID = nil
	end
	Refresh()
end

-- A dungeon's entrance as a spot on the map. dungeon: an option or a guide item, with entrance.
local function EntranceSpot(dungeon)
	local place = dungeon.entrance
	return { id = "entrance/" .. dungeon.name, state = "spot", icon = dungeon.isRaid and "Raid" or "Dungeon", title = "Entrance", name = dungeon.name,
		note = (dungeon.isRaid and "Raid: " or "Dungeon: ") .. dungeon.name, places = { { giver = dungeon.name, map = place.map, x = place.x, y = place.y } }, dungeon = dungeon.name }
end

local function DungeonOption(name)
	for _, dungeon in ipairs(ns.InterestOptions(ns.INTEREST.dungeons)) do
		if dungeon.name == name then
			return dungeon
		end
	end
end

-- The list

local function QuestSubText(entry)
	local place = entry.places[1]
	local note = entry.note ~= "" and (entry.note .. ", ") or ""
	for _, here in ipairs(entry.places) do -- the giver on the map shown, when there are several
		if here.map == mapID then
			return note .. here.giver
		end
	end
	return note .. (place and MapName(place.map) or ns.StartNote(entry.id))
end

local function MarkRow(entry)
	return {
		icon = entry.icon, name = entry.name, sub = entry.title, selected = entry.id == focusID,
		right = #entry.places > 1 and ("%d places"):format(#entry.places) or ("%.1f, %.1f"):format(entry.places[1].x * 100, entry.places[1].y * 100),
		onClick = function()
			ClickQuest(entry)
		end,
	}
end

-- An item's row: pointed at, the game's tooltip for it.
local function ItemTip(itemID)
	return function(row)
		ns.ItemTooltipOwner(row)
		GameTooltip:SetItemByID(itemID)
		GameTooltip:Show()
	end
end

local function RowEntry(entry)
	if entry.heading or entry.onClick then
		return entry
	elseif entry.isMark then
		return MarkRow(entry)
	end
	if entry.quests then
		return {
			name = entry.name, icon = entry.icon, texture = entry.texture, glow = entry.glow, gray = entry.gray, dim = entry.dim,
			sub = (entry.sub and entry.sub .. ", " or "") .. (function(left) return left == 1 and "1 quest left" or ("%d quests left"):format(left) end)(ns.CountOpen(entry)),
			onClick = function()
				Choose(interest, entry)
			end,
			onEnter = entry.itemID and ItemTip(entry.itemID), -- a reward
		}
	end
	local row = ns.QuestEntry(entry.id, entry.state, "")
	row.sub, row.selected = QuestSubText(entry), entry.id == focusID
	row.onClick = function()
		ClickQuest(entry)
	end
	return row
end

local function ShowRows(emptyText)
	local entries = {}
	for index = 1, math.min(#rowsShown, MAX_ROWS) do
		entries[index] = RowEntry(rowsShown[index])
	end
	if #rowsShown > MAX_ROWS then
		table.insert(entries, { text = ("And %d more."):format(#rowsShown - MAX_ROWS), faded = true })
	elseif #rowsShown == 0 then
		table.insert(entries, { text = emptyText })
	end
	panel.list:Fill(entries, listKey)
end

-- Quest links on this tab move the map instead of opening the quest.
local function StayOnMap(entries)
	for _, entry in ipairs(entries) do
		if entry.questID then
			entry.onClick = function()
				ns.FocusQuest(entry.questID)
			end
		end
	end
	return entries
end

-- About a marked place, or one that a page wants to show.
local function ShowPlaceDetails(entry)
	local place = entry.places[1]
	local entries = {
		{ title = entry.name },
		{ text = ("%s\n%s%s"):format(entry.title, ns.WhereText(place), #entry.places > 1 and (" and %d more places"):format(#entry.places - 1) or ""), faded = true },
	}
	local isMarked, mark = ns.IsMarked(entry.spot), entry.spot.mark
	table.insert(entries, {
		icon = isMarked and "Waypoint-MapPin-Untracked" or "Waypoint-MapPin-ChatIcon", -- marks wear a pin; the star is for pursuing
		name = isMarked and "Remove this mark" or "Keep this on the map",
		onClick = function()
			ns.ToggleMark(entry.spot)
			Refresh()
		end,
	})
	table.insert(entries, {
		icon = "Waypoint-MapPin-Tracked",
		name = "Set a waypoint here",
		onClick = function()
			ns.SetWaypoint(place)
		end,
	})
	local item = entry.spot.item or mark and mark.item
	if item or mark and mark.kind ~= "place" then
		table.insert(entries, {
			icon = "questlog-questtypeicon-quest",
			name = not item and mark.kind == "quest" and "Read this quest" or "Open its page",
			onClick = function()
				if item then
					ns.OpenLore("item", item)
				elseif mark.kind == "quest" then
					ns.OpenQuest(mark.key)
				else
					ns.OpenLore(mark.kind, mark.key)
				end
			end,
		})
	end
	panel.details:Fill(entries, entry.id)
end

-- Below the map: the chosen quest with its chain, or a guide to the open zone.
-- A dungeon chosen on this tab: its page beside the map, with the entrance marked.
local function ShowDungeonDetails(name)
	local item
	for _, dungeon in ipairs(ns.Dungeons()) do
		if dungeon.name == name then
			item = dungeon
		end
	end
	if not item then
		return false
	end
	local entries = StayOnMap(ns.ItemHeader(item, true))
	for _, entry in ipairs(entries) do
		if entry.isPlace and entry.name == "Entrance" then -- the map is right here
			entry.onClick = function()
				mapID = item.entrance.map
				Refresh()
				panel.view:Ping("marker")
			end
		end
	end
	table.insert(entries, 3, {
		icon = "questlog-questtypeicon-quest",
		name = "Open its page",
		sub = "Its quests, on the Quests tab",
		onClick = function()
			ns.OpenItem(item)
		end,
	})
	panel.details:Fill(entries, "dungeon/" .. name)
	return true
end

local function ShowDetails()
	if marker and marker.dungeon and not focusID and ShowDungeonDetails(marker.dungeon) then
		return
	end
	if marker then
		ShowPlaceDetails(marker)
		return
	end
	for _, entry in ipairs(marks) do
		if entry.id == focusID then
			ShowPlaceDetails(entry)
			return
		end
	end
	for _, entry in ipairs(found) do
		if entry.id == focusID then
			local place = entry.places[1]
			local lines = { ("Level %d"):format(entry.level), ns.StateText(entry.state, entry.reason) }
			if entry.note ~= "" then
				table.insert(lines, entry.note)
			end
			table.insert(lines, place and ("From %s, %s at %.1f, %.1f"):format(place.giver, MapName(place.map), place.x * 100, place.y * 100)
				or ns.StartNote(entry.id))
			local entries = { { title = entry.title }, { text = table.concat(lines, "\n") } }
			table.insert(entries, {
				icon = "questlog-questtypeicon-quest",
				name = "Read this quest",
				onClick = function()
					ns.OpenQuest(entry.id)
				end,
			})
			if place then
				table.insert(entries, {
					icon = "Waypoint-MapPin-Tracked",
					name = "Pin " .. place.giver .. " on the map",
					onClick = function()
						ns.SetWaypoint(place)
					end,
				})
			end
			if pinQuests then -- the others on the same icon, to pick from
				table.insert(entries, { heading = ("Quests here (%d)"):format(#pinQuests) })
				local quests = pinQuests
				for _, other in ipairs(quests) do
					local row = other.isMark and MarkRow(other) or ns.QuestEntry(other.id, other.state, "")
					if not other.isMark then
						row.sub = QuestSubText(other)
					end
					row.selected = other.id == focusID
					row.onClick = function()
						ClickQuest(other, quests)
					end
					table.insert(entries, row)
				end
			end
			local chain = ns.ChainOf(entry.id)
			if chain then
				table.insert(entries, { heading = "Quest chain" })
				for _, step in ipairs(StayOnMap(ns.StepEntries(chain, entry.id))) do
					table.insert(entries, step)
				end
			end
			panel.details:Fill(entries, focusID)
			return
		end
	end
	panel.details:Fill(StayOnMap(ns.ZoneEntries(MapName(mapID))), MapName(mapID))
end

local function UpdateMapButtons(buttons)
	local info = C_Map.GetMapInfo(mapID)
	buttons.zoomOut:SetEnabled(info ~= nil and info.parentMapID > 0)
	buttons.myZone:SetEnabled(mapID ~= C_Map.GetBestMapForUnit("player"))
end

local function DrawMaps()
	local shown = { marker }
	for _, dungeon in ipairs(ns.InterestOptions(ns.INTEREST.dungeons)) do -- every entrance on this map, as the game's own map shows them
		local place = dungeon.entrance
		if place and ns.MapInArea(place.map, mapID) and not (marker and marker.dungeon == dungeon.name) then
			table.insert(shown, EntranceSpot(dungeon))
		end
	end
	for _, list in ipairs({ found, marks }) do
		for _, entry in ipairs(list) do
			table.insert(shown, entry)
		end
	end
	local focus = marker and marker.id or focusID
	panel.view:ShowMap(mapID, shown, focus)
	UpdateMapButtons(panel)
	if window and window:IsShown() then
		window.view:ShowMap(mapID, shown, focus)
		UpdateMapButtons(window)
	end
end

-- The list's own menu: which quests it shows, and in what order.
local QUEST_SORTS = {
	{ key = "status", title = "Ready first, then level" },
	{ key = "level", title = "Level" },
	{ key = "name", title = "Name" },
	{ key = "amount", title = "Most reputation", only = "factions" },
}
local QUEST_SHOWS = {
	{ key = "ready", title = "Ready to pick up" },
	{ key = "active", title = "In your log" },
	{ key = "later", title = "Not yet" },
	{ key = "done", title = "Done" },
}
local QUEST_ORDERS = {
	level = function(a, b)
		return a.level < b.level
	end,
	name = function(a, b)
		return a.title < b.title
	end,
	amount = function(a, b)
		return (a.amount or 0) > (b.amount or 0)
	end,
}

local function Choices()
	return ns.ListChoices("map", "status")
end

-- What Items lists, from its own menu: where the items come from, and how good they are.
-- The qualities are the game's own names and colours.
local ITEM_SOURCES = {
	{ key = "rewards", title = "Quest rewards" },
	{ key = "drops", title = "Drops here" },
	{ key = "world", title = "World drops" },
}
local ITEM_QUALITIES = {}
for quality = 0, 5 do
	table.insert(ITEM_QUALITIES, { key = quality, title = ITEM_QUALITY_COLORS[quality].hex .. _G["ITEM_QUALITY" .. quality .. "_DESC"] .. "|r" })
end
local function ItemChoices()
	return ns.ListChoices("map items")
end
local function IsItemShown(itemID)
	local item = ns.LoreItem(itemID)
	return not ItemChoices().hidden[item and item.quality or 1]
end

-- Quests of an option as the menu wants them, and how many the menu keeps out of sight.
local hiddenCount = 0
local function FindChosen(source)
	local choices, shown = Choices(), {}
	hiddenCount = 0
	for _, entry in ipairs(ns.FindQuests(source, search, false)) do
		if not choices.hidden[entry.state] then
			entry.amount = source.amounts and source.amounts[entry.id]
			table.insert(shown, entry)
		else
			hiddenCount = hiddenCount + 1
		end
	end
	local sort = choices.sort
	if sort == "amount" and not source.amounts then -- reputation is only for factions
		sort = "status"
	end
	if sort == "status" then -- the order they come in
		if choices.isReversed then
			for index = 1, math.floor(#shown / 2) do
				shown[index], shown[#shown + 1 - index] = shown[#shown + 1 - index], shown[index]
			end
		end
		return shown
	end
	return ns.SortBy(shown, { sort = sort, isReversed = choices.isReversed }, QUEST_ORDERS)
end

-- The lists follow the map in view: a zone, all of a continent, or with the world map everything.
local function IsEverywhere()
	local info = area and C_Map.GetMapInfo(area)
	return not info or info.mapType <= Enum.UIMapType.World
end

-- The options of the interest, cut down to the area unless the menu says everywhere.
local function AreaOptions()
	local options = ns.InterestOptions(interest)
	if IsEverywhere() or not area then
		return options
	end
	local here = {}
	for _, candidate in ipairs(options) do
		table.insert(here, ns.AreaOption(candidate, area))
	end
	return here
end

-- The quest rewards of one kind given in the area shown: each with the quests here that give it.
local function RewardItems(candidate)
	local here = {}
	for _, questID in ipairs(candidate.quests) do
		here[questID] = true -- the quests in the area shown
	end
	local items = {}
	for _, item in ipairs(candidate.items or {}) do
		local quests = {}
		for _, questID in ipairs(item.quests) do
			if here[questID] then
				table.insert(quests, questID)
			end
		end
		if #quests > 0 then
			table.insert(items, setmetatable({ quests = quests }, { __index = item }))
		end
	end
	return items
end

-- An item's kind, as the rewards are grouped: the slot it is worn in, else its type.
local function ItemKind(itemID)
	local _, itemType, _, equipSlot, icon = C_Item.GetItemInfoInstant(itemID)
	return ns.IsWearable(itemID) and _G[equipSlot] or itemType or "Other", icon
end

local function ItemRow(itemID, source, sub, chance)
	local name, icon = ItemKind(itemID)
	return name, { itemID = itemID, name = ns.LoreItemName(itemID) or "", texture = icon, chance = chance, source = source, sub = sub,
		onClick = function()
			ns.OpenLore("item", itemID)
		end, onEnter = ItemTip(itemID) }
end

-- Everything else the map shown gives, by kind: what its creatures drop ("drops"), each with the
-- creature most likely to drop it, and the world drops ("world"): random items any creature of the
-- levels of its hostile creatures can drop. A continent or the world gathers its zones; creatures of
-- a dungeon are not the map's. Built once a map, and only the counts: rows are made when a kind opens.
local creatureMaps -- [creatureID] = { uiMapID, ... }, the maps it is on
local inArea = {} -- [area] = { [uiMapID] = true or false }
local function IsCreatureIn(creatureID, area, isEverywhere)
	if isEverywhere then
		return true
	end
	if not creatureMaps then
		creatureMaps = {}
		for id, text in pairs(ns.CREATURES) do
			local maps = {}
			for map in text:gmatch("[;/](%d+),%d") do
				table.insert(maps, tonumber(map))
			end
			creatureMaps[id] = maps
		end
	end
	local cache = inArea[area] or {}
	inArea[area] = cache
	for _, map in ipairs(creatureMaps[creatureID] or {}) do
		if cache[map] == nil then
			cache[map] = map == area or ns.MapInArea(map, area) or false
		end
		if cache[map] then
			return true
		end
	end
	return false
end

local zoneDrops = {}
local function ZoneDrops(map, isEverywhere)
	local cacheKey = isEverywhere and "everywhere" or map
	if zoneDrops[cacheKey] then
		return zoneDrops[cacheKey]
	end
	local best, low, high = {}, nil, nil
	for creatureID, text in pairs(ns.CREATURES) do
		local name, first, last, side, dungeon = text:match("^([^;]*);([^;]*);([^;]*);[^;]*;([^;]*);([^;]*)")
		if name and dungeon == "" and IsCreatureIn(creatureID, map, isEverywhere) then
			first, last = tonumber(first), tonumber(last)
			if side == "" and first and first > 0 then
				low, high = math.min(low or first, first), math.max(high or first, last or first)
			end
			for drop in (ns.CREATURE_DROPS[creatureID] or ""):gmatch("[^,]+") do
				local itemID, chance, sample = drop:match("^(%d+):?([%d.]*)%*?(%d*)")
				itemID, chance, sample = tonumber(itemID), tonumber(chance), tonumber(sample)
				local known = itemID and best[itemID]
				if itemID and (not known or (chance or -1) > (known.chance or -1)) then
					best[itemID] = { itemID = itemID, source = "drops", chance = chance, sample = sample, from = name }
				end
			end
		end
	end
	for itemID, text in pairs(ns.ITEMS) do
		if not best[itemID] and low and text:find("%d%-%d") then -- only world drops have a range of levels
			local world = (ns.LoreItem(itemID) or {}).world
			if world and world[1] <= high and world[2] >= low then
				best[itemID] = { itemID = itemID, source = "world", world = world }
			end
		end
	end
	local kinds = {} -- [kind] = { the items, unmade }
	for itemID, found in pairs(best) do
		local item = ns.LoreItem(itemID)
		if item then
			found.quality = item.quality or 1
			local kind = ItemKind(itemID)
			kinds[kind] = kinds[kind] or {}
			table.insert(kinds[kind], found)
		end
	end
	zoneDrops[cacheKey] = kinds
	return kinds
end

-- A found item as a row: where it comes from and how likely.
local function DropRow(found)
	local sub = found.source == "world" and ("World drop, creatures of level %d to %d"):format(found.world[1], found.world[2])
		or ("%s, %s"):format(found.from, ns.ChanceText(found.chance, found.sample))
	local _, row = ItemRow(found.itemID, found.source, sub, found.chance)
	return row
end

-- Each kind of item as a heading that folds, folded until opened: the quest rewards of the area
-- first (an item opens its quests), then what the map drops, the likeliest first.
local function AddItemKinds(candidates)
	local hidden = ItemChoices().hidden
	local kinds, names = {}, {}
	local function Kind(name)
		if not kinds[name] then
			kinds[name] = { rewards = {}, drops = {} }
			table.insert(names, name)
		end
		return kinds[name]
	end
	for _, candidate in ipairs(hidden.rewards and {} or candidates) do
		for _, item in ipairs(RewardItems(candidate)) do
			if IsItemShown(item.itemID) then
				table.insert(Kind(candidate.name).rewards, item)
			end
		end
	end
	if area then
		for name, items in pairs(ZoneDrops(area, IsEverywhere())) do
			for _, found in ipairs(items) do
				if not hidden[found.source] and not hidden[found.quality] then
					table.insert(Kind(name).drops, found)
				end
			end
		end
	end
	table.sort(names)
	for _, name in ipairs(names) do
		local kind = kinds[name]
		local fold = "world items " .. name
		table.insert(rowsShown, { heading = ("%s (%d)"):format(name, #kind.rewards + #kind.drops), fold = fold, isFoldedByDefault = true })
		if not ns.IsFolded(fold, true) then
			for _, item in ipairs(kind.rewards) do
				table.insert(rowsShown, item)
			end
			local rows = {}
			for _, found in ipairs(kind.drops) do
				table.insert(rows, DropRow(found))
			end
			table.sort(rows, function(a, b)
				if (a.chance or -1) ~= (b.chance or -1) then
					return (a.chance or -1) > (b.chance or -1)
				end
				return a.name < b.name or a.name == b.name and a.itemID < b.itemID
			end)
			for _, row in ipairs(rows) do
				table.insert(rowsShown, row)
			end
		end
	end
end

-- Items you starred (your pursuits) that a quest gives, first; greyed when none of their quests is
-- one you can pick up or are on now. They are listed wherever their quests are.
local function AddStarredItems()
	local byID = {}
	for _, kind in ipairs(ns.InterestOptions(interest)) do
		for _, item in ipairs(kind.items or {}) do
			byID[item.itemID] = item
		end
	end
	local starred = {}
	for _, saved in ipairs(JournalCharDB and JournalCharDB.plan or {}) do
		local item = saved.kind == "item" and byID[tonumber(saved.key)]
		if item then
			local isOpen = false
			for _, questID in ipairs(item.quests) do
				local state = ns.QuestState(questID)
				isOpen = isOpen or state == "ready" or state == "active"
			end
			table.insert(starred, setmetatable({ gray = not isOpen, dim = not isOpen, sub = not isOpen and "None to pick up now" or nil }, { __index = item }))
		end
	end
	if #starred == 0 then
		return
	end
	table.sort(starred, function(a, b)
		return a.name < b.name
	end)
	local fold = "world items starred"
	table.insert(rowsShown, { heading = ("Your pursuits (%d)"):format(#starred), fold = fold })
	if not ns.IsFolded(fold) then
		for _, item in ipairs(starred) do
			table.insert(rowsShown, item)
		end
	end
end

-- Options first. Searching also lists matching quests of every option.
local function SearchOptions()
	local listed = {}
	if search == "" and interest.key == "items" then
		AddStarredItems()
	end
	local candidates = AreaOptions()
	if search == "" and interest.key == "items" then
		AddItemKinds(candidates)
	end
	for _, candidate in ipairs(candidates) do
		if search == "" and interest.key == "items" then
			-- listed above, by kind
		elseif search == "" or ns.Matches(search, candidate.name) then
			table.insert(rowsShown, candidate)
		end
		for _, entry in ipairs(search ~= "" and FindChosen(candidate) or {}) do
			if not listed[entry.id] then
				listed[entry.id] = true
				table.insert(found, entry)
			end
		end
	end
end

-- The marks by zone, with a way to start over.
local function ListMarks()
	local groups, byMap = {}, {}
	local count = 0
	for _, entry in ipairs(marks) do
		local isHere = IsEverywhere() or ns.MapInArea(entry.places[1].map, area)
		if isHere and (search == "" or ns.Matches(search, entry.name, entry.title, MapName(entry.places[1].map))) then
			count = count + 1
			local map = entry.places[1].map
			if not byMap[map] then
				byMap[map] = {}
				table.insert(groups, { map = map, list = byMap[map] })
			end
			table.insert(byMap[map], entry)
		end
	end
	table.sort(groups, function(a, b)
		return MapName(a.map) < MapName(b.map)
	end)
	for _, group in ipairs(groups) do
		table.insert(rowsShown, { heading = MapName(group.map) })
		for _, entry in ipairs(group.list) do
			table.insert(rowsShown, entry)
		end
	end
	if #marks > 0 and search == "" then
		table.insert(rowsShown, {
			name = "Remove all marks",
			onClick = function()
				ns.ClearMarks()
				Refresh()
			end,
		})
	end
	if IsEverywhere() then
		panel.heading:SetFormattedText("Your marks (%d)", count)
	else
		panel.heading:SetFormattedText("Your marks in %s (%d)", MapName(area), count)
	end
end

function Refresh()
	rowsShown, found, marks = {}, {}, ns.Marks()
	area = area or mapID
	local source = interest.key == "zone" and ns.ZoneOption(area) or option
	if interest.key == "marks" then
		ListMarks()
	elseif source then
		found = FindChosen(source)
		if interest.key == "zone" then
			panel.heading:SetFormattedText("Quests with a stop in %s (%d)", MapName(area), #found) -- given, done or handed in there, from any zone
		else
			panel.heading:SetFormattedText("%s (%d)", source.name, #found)
		end
	else
		SearchOptions()
		panel.heading:SetText(IsEverywhere() and interest.title or ("%s in %s"):format(interest.title, MapName(area)))
	end
	for _, entry in ipairs(found) do
		table.insert(rowsShown, entry)
	end
	local emptyText = source and #found == 0 and hiddenCount > 0 and (hiddenCount == 1 and "1 quest here is hidden by the menu above the list." or ("%d quests here are hidden by the menu above the list."):format(hiddenCount))
		or interest.key == "zone" and search == "" and ("No quests start in %s."):format(MapName(area))
		or interest.key == "marks" and search == "" and (#marks > 0 and ("No marks in %s: zoom out to see the others."):format(MapName(area)) or "Nothing marked yet.")
		or not source and search == "" and not IsEverywhere() and ("None in %s."):format(MapName(area))
		or "No quests found."
	panel.back:SetShown(option ~= nil)
	panel.heading:SetPoint("TOPRIGHT", panel.interests, "BOTTOMRIGHT", option ~= nil and -70 or 0, -12) -- the room of Back and the star, when they show
	panel.pin:SetShown(option ~= nil and option.itemID ~= nil) -- an item opened from Items can be starred here
	if option and option.itemID then
		panel.pin:SetPinned(ns.IsPlanned({ kind = "item", key = option.itemID }))
	end
	panel.list.menuButton:SetShown(interest.key ~= "marks" and source ~= nil or interest.key == "items" and search == "") -- marks are listed by zone; options have no menu but Items
	panel.areaMenu:SetShown(true)
	panel.areaMenu:OverrideText(MapName(area))
	panel.interests:Fill(ns.INTERESTS, interest.key, function(chosen)
		Choose(chosen)
	end)
	ShowRows(emptyText)
	ShowDetails()
	DrawMaps()
end

local function ScrollToTop()
	listKey = listKey + 1
end

function Choose(newInterest, newOption)
	interest, option, focusID, search, marker = newInterest, newOption, nil, "", nil
	JournalCharDB = JournalCharDB or {}
	JournalCharDB.mapInterest = newInterest.key -- the list you were on, next time too
	ns.ui.ClearSearch()
	ScrollToTop()
	if newOption and newOption.kind == "dungeons" and newOption.entrance then -- go to its door
		marker = EntranceSpot(newOption)
		mapID = newOption.entrance.map
		area = mapID -- the lists follow the map there
		Refresh()
		panel.view:Ping("marker")
		return
	end
	Refresh()
end

-- quests: all the quests of the icon it was picked from, listed with it.
function ClickQuest(entry, quests)
	focusID, marker, pinQuests = entry.id, nil, quests and #quests > 1 and quests or nil
	local isHere = false
	for _, place in ipairs(entry.places) do
		isHere = isHere or place.map == mapID
	end
	if entry.places[1] and not isHere then
		mapID = entry.places[1].map
	end
	Refresh()
	panel.list:ShowSelected() -- picked on the map: its row comes into view
	panel.view:Ping(focusID)
end

-- A click on an icon chooses its quest, and another click the next one there.
local function ClickPin(pin)
	for _, entry in ipairs(pin.entries) do
		if entry.dungeon then
			local dungeon = DungeonOption(entry.dungeon)
			if dungeon then
				Choose(ns.INTEREST.dungeons, dungeon)
				return
			end
		end
	end
	local quests, nextIndex = {}, 1
	for _, entry in ipairs(pin.entries) do
		if entry.state ~= "spot" or entry.isMark then
			table.insert(quests, entry)
			if entry.id == focusID then
				nextIndex = #quests + 1
			end
		end
	end
	if #quests > 0 then
		ClickQuest(quests[nextIndex] or quests[1], quests)
	end
end

-- Building the pages

local function CreateListPage()
	local ui = ns.ui
	panel.interests = ui.CreateChoices(panel)
	panel.heading = ui.AddText(panel, ns.Font("GameFontNormalLarge"))
	panel.heading:SetPoint("TOPLEFT", panel.interests, "BOTTOMLEFT", 2, -12)
	panel.heading:SetPoint("TOPRIGHT", panel.interests, "BOTTOMRIGHT", -70, -12)
	panel.heading:SetWordWrap(false)
	panel.back = ui.CreateButton(panel, "Back", function()
		Choose(interest)
	end)
	panel.back:SetSize(62, 22)
	panel.back:SetPoint("TOPRIGHT", panel.interests, "BOTTOMRIGHT", 0, -8)
	panel.pin = ui.CreatePinButton(panel, function() -- the same star as the item's Lookup page
		ns.TogglePlan({ kind = "item", key = option.itemID })
		Refresh()
	end)
	panel.pin:SetPoint("RIGHT", panel.back, "LEFT", -4, 0)
	panel.list = ns.CreateFlow(panel)
	panel.list.rows.onFold = function() -- a folded kind of reward leaves its items out of the list
		Refresh()
	end
	panel.list:SetMenu(function(root)
		local function Changed()
			ScrollToTop()
			Refresh()
		end
		if interest.key == "items" and not option then -- the items themselves, not an item's quests
			local hidden = ItemChoices().hidden
			for index, options in ipairs({ ITEM_SOURCES, ITEM_QUALITIES }) do
				root:CreateTitle(index == 1 and "Show" or "Quality")
				for _, choice in ipairs(options) do
					root:CreateCheckbox(choice.title, function()
						return not hidden[choice.key]
					end, function()
						hidden[choice.key] = not hidden[choice.key] or nil
						Changed()
					end)
				end
				root:CreateDivider()
			end
			root:CreateButton("Show all", function()
				wipe(hidden)
				Changed()
			end)
			return
		end
		local sorts = {}
		for _, sortOption in ipairs(QUEST_SORTS) do
			if not sortOption.only or sortOption.only == interest.key then
				table.insert(sorts, sortOption)
			end
		end
		ns.MenuSorts(root, Choices(), sorts, Changed)
		root:CreateDivider()
		ns.MenuShows(root, Choices(), QUEST_SHOWS, Changed)
	end)

end

-- The world map above where the player is.
local function WorldMap()
	local world = C_Map.GetBestMapForUnit("player") or mapID
	for _ = 1, 10 do
		local info = world and C_Map.GetMapInfo(world)
		if not info or info.mapType <= Enum.UIMapType.World or (info.parentMapID or 0) == 0 then
			break
		end
		world = info.parentMapID
	end
	if not world then
		world = C_Map.GetFallbackWorldMapID and C_Map.GetFallbackWorldMapID() or nil
	end
	return world
end

-- The continents of the world the player is in, each with its zones, by name.
local function Continents()
	local world = WorldMap()
	local function Children(parentID, kind)
		local list, seen = {}, {}
		if not parentID then
			return list
		end
		for _, child in ipairs(C_Map.GetMapChildrenInfo and C_Map.GetMapChildrenInfo(parentID, kind) or {}) do
			if not seen[child.name] then
				seen[child.name] = true
				table.insert(list, child)
			end
		end
		table.sort(list, function(a, b)
			return a.name < b.name
		end)
		return list
	end
	local continents = Children(world, Enum.UIMapType.Continent)
	for _, continent in ipairs(continents) do
		continent.zones = Children(continent.mapID, Enum.UIMapType.Zone)
	end
	return continents
end
ns.Continents = Continents

local function PickArea(newArea)
	ScrollToTop()
	OpenMap(newArea)
end

-- The menu of the button above the list's own: which area the lists are about.
function AreaMenu(root)
	local function Radio(menu, text, mapToPick)
		menu:CreateRadio(text, function()
			return area == mapToPick
		end, function()
			PickArea(mapToPick)
		end)
	end
	root:CreateTitle("Show quests, factions and more of")
	local here = C_Map.GetBestMapForUnit("player")
	if here then
		Radio(root, "Your zone: " .. MapName(here), here)
	end
	local world = WorldMap()
	if world then -- everywhere: the world map
		Radio(root, "The whole world", world)
	end
	root:CreateDivider()
	for _, continent in ipairs(Continents()) do
		local menu = root:CreateButton(continent.name)
		Radio(menu, "All of " .. continent.name, continent.mapID)
		for _, zone in ipairs(continent.zones) do
			Radio(menu, zone.name, zone.mapID)
		end
	end
end

local function AddMapButtons(parent)
	parent.zoomOut = ns.ui.CreateButton(parent, "Zoom out", function()
		local info = C_Map.GetMapInfo(mapID)
		if info and (info.parentMapID or 0) > 0 and C_Map.GetMapInfo(info.parentMapID) then -- not past the top
			OpenMap(info.parentMapID)
		end
	end)
	parent.myZone = ns.ui.CreateButton(parent, "Your zone", function()
		OpenMap(C_Map.GetBestMapForUnit("player") or mapID)
	end)
	parent.myZone:SetPoint("LEFT", parent.zoomOut, "RIGHT", 4, 0)
end

-- The map window: drag the title to move it, the corner to resize it.

-- Size and place, so the window opens where it was left, not on top of the page.
local function SaveWindowSize()
	JournalCharDB = JournalCharDB or {}
	local x, y = window:GetCenter()
	local saved = { math.floor(window:GetWidth()), math.floor(window:GetHeight()) }
	if x and y then
		saved[3], saved[4] = math.floor(x), math.floor(y)
	end
	JournalCharDB.mapWindow = saved
end

local function CreateWindow()
	local size = JournalCharDB and JournalCharDB.mapWindow or { WINDOW_WIDTH, WINDOW_HEIGHT }
	window = ns.ui.MakeWindow("JournalMapFrame", "Map", size[1], size[2])
	window:SetResizable(true)
	window:SetResizeBounds(MIN_WIDTH, MIN_HEIGHT, MAX_WIDTH, MAX_HEIGHT)
	if size[3] and size[4] then
		window:ClearAllPoints()
		window:SetPoint("CENTER", UIParent, "BOTTOMLEFT", size[3], size[4])
	end
	window:SetScript("OnDragStop", function()
		window:StopMovingOrSizing()
		SaveWindowSize()
	end)
	-- Escape closes the map first and leaves the book open: one Escape, one window.
	local function SetBookEscapes(isOn)
		for index = #UISpecialFrames, 1, -1 do
			if UISpecialFrames[index] == "JournalFrame" then
				table.remove(UISpecialFrames, index)
			end
		end
		if isOn then
			ns.UpdateEscape() -- as the settings want it
		end
	end
	window:HookScript("OnShow", function()
		SetBookEscapes(false)
	end)
	window:HookScript("OnHide", function()
		SetBookEscapes(true)
	end)
	window.view = ns.CreateMapView(window, LARGE_PIN_SIZE, OpenMap, function(name)
		local shown = MapName(window.view.mapID or mapID)
		window:SetTitle(shown)
		if window.help then
			window.help:SetText(name ~= shown and name or "Scroll to zoom, drag to move")
		end
	end)
	window.view.isFramed = true -- the window is its frame
	window.view.border:Hide()
	window.view:SetPoint("TOPLEFT", 12, -62)
	window.view:SetPoint("BOTTOMRIGHT", -10, 42)
	-- A pin in the window opens its quest in the book; the place you came for stays marked.
	window.view.onPin = function(pin)
		for _, entry in ipairs(pin.entries) do
			if entry.state ~= "spot" then
				ns.OpenQuest(entry.id)
				return
			end
		end
		if pin.entries[1] and pin.entries[1].isMark then
			ClickPin(pin)
		end
	end
	AddMapButtons(window)
	window.zoomOut:SetPoint("BOTTOMLEFT", 12, 11)
	local help = window:CreateFontString(nil, "ARTWORK", ns.Font("GameFontHighlightSmall"))
	help:SetPoint("LEFT", window.myZone, "RIGHT", 12, 0)
	help:SetPoint("RIGHT", window, "BOTTOMRIGHT", -30, 21) -- cut inside the window, clear of the grip
	help:SetWordWrap(false)
	help:SetJustifyH("LEFT")
	help:SetText("Scroll to zoom, drag to move")
	window.help = help

	ns.ui.AddGrip(window, SaveWindowSize)
end

local function ToggleWindow()
	if not window then
		CreateWindow()
	end
	window:SetShown(not window:IsShown())
	Refresh()
end

local function CreateMapPage()
	local ui = ns.ui
	panel.mapName = ui.AddText(panel, ns.Font("GameFontNormalLarge"))
	panel.view = ns.CreateMapView(panel, PIN_SIZE, OpenMap, function(name)
		-- The zone under the mouse, or the map when a quest took it away from the area in the menu.
		panel.mapName:SetText((name ~= MapName(mapID) or mapID ~= area or IsEverywhere()) and name or "")
	end)
	panel.view.onPin = ClickPin
	panel.mapName:SetPoint("BOTTOMLEFT", panel.view, "TOPLEFT", 2, 6)
	-- Which area the lists are about: a zone, a continent or everywhere. Moving the map chooses it too.
	panel.areaMenu = CreateFrame("DropdownButton", nil, panel, "WowStyle1DropdownTemplate")
	if panel.areaMenu.Text then
		panel.areaMenu.Text:SetFontObject(ns.Font("GameFontHighlightSmall"))
	end
	panel.areaMenu:SetWidth(190)
	panel.areaMenu:SetPoint("BOTTOMRIGHT", panel.view, "TOPRIGHT", 0, 3)
	panel.areaMenu:SetupMenu(function(_, root)
		AreaMenu(root)
	end)
	panel.mapName:SetPoint("RIGHT", panel.areaMenu, "LEFT", -6, 0)
	panel.mapName:SetWordWrap(false)
	AddMapButtons(panel)
	panel.zoomOut:SetPoint("TOPLEFT", panel.view, "BOTTOMLEFT", 0, -5)
	panel.enlarge = ui.CreateButton(panel, "Enlarge", ToggleWindow)
	panel.enlarge:SetPoint("LEFT", panel.myZone, "RIGHT", 4, 0)
	panel.details = ns.CreateFlow(panel)
end

local DETAILS_TOP = 26 -- the list's heading: 20 for the buttons, its 12 gap, less the flow's own top margin
-- A wide book has the details beside the list, and the whole right page for the map.
local function Layout()
	local ui = ns.ui
	local isWide = ui.IsWide()
	ui.PlaceColumn(panel.interests, "left", 1, isWide and 2 or 1)
	panel.interests:SetHeight(20)
	panel.list:Place("left", 1, isWide and 2 or 1, 64)
	local width, height = ui.PlaceColumn(panel.view, "right", 1, 1, 26)
	local mapHeight = math.min(height - MAP_BUTTONS, math.floor(width * 2 / 3)) -- the shape of the game's maps
	panel.view:SetSize(width, mapHeight)
	for _, button in ipairs({ panel.zoomOut, panel.myZone, panel.enlarge }) do
		button:SetSize(math.min(180, math.floor((width - 8) / 3)), 22)
	end
	if isWide then
		-- Below the row of buttons, its title level with the list's heading beside it.
		panel.details:Place("left", 2, 2, DETAILS_TOP)
	else
		panel.details:Place("right", 1, 1, 26 + mapHeight + MAP_BUTTONS + 8)
	end
end

function ns.CreateMapPages(body)
	panel = CreateFrame("Frame", nil, body)
	panel:SetAllPoints()
	panel.Layout = Layout
	CreateListPage()
	CreateMapPage()
	return panel
end

local isRestored -- the list kept from last time is read once

function ns.ShowMapPages(newSearch)
	if not isRestored then
		isRestored = true
		local kept = JournalCharDB and JournalCharDB.mapInterest
		if kept and ns.INTEREST[kept] and interest == ns.INTERESTS[1] and not option then
			interest = ns.INTEREST[kept]
		end
	end
	-- Follow the player to a new zone, otherwise stay on the chosen map.
	local current = C_Map.GetBestMapForUnit("player")
	if not mapID or (current and current ~= playerMapID) then
		mapID = current or mapID or C_Map.GetFallbackWorldMapID()
		area = mapID
		playerMapID = current
	end
	if newSearch ~= search then
		search = newSearch
		ScrollToTop()
	end
	Refresh()
end

-- The map window stays up to date while the book is closed or on another tab.
function ns.IsMapWindowShown()
	return window ~= nil and window:IsShown()
end

function ns.MapSearch()
	return search
end

-- Opening the World tab from other pages

-- inWindow: show it in the separate map window and leave the book where it is.
local function Focus(newInterest, newOption, newMapID, questID, inWindow)
	interest, option, search, focusID, marker = newInterest, newOption, "", questID, nil
	mapID = newMapID or mapID
	area = newMapID or area
	playerMapID = C_Map.GetBestMapForUnit("player") -- stay on this map
	ScrollToTop()
	if inWindow then
		if not window then
			CreateWindow()
		end
		window:Show()
	else
		ns.OpenTab("map")
	end
end

function ns.FocusZone(newMapID, inWindow)
	Focus(ns.INTEREST.zone, nil, newMapID, nil, inWindow)
end

-- Opens the map at a place that is not a quest, or a stop of one: { title, name, icon, places }.
-- inWindow: in the separate map window, the book stays on its page.
-- questID: show only that quest, not every quest of the zone.
function ns.ShowPlace(spot, wantedMapID, inWindow, questID)
	local newMapID = wantedMapID or spot.places[1].map
	if questID and ns.QUEST_INFO[questID] then
		Focus(ns.INTEREST.other, { name = ns.QuestTitle(questID), quests = { questID }, notes = { [questID] = "" } }, newMapID, questID, inWindow)
	else
		Focus(ns.INTEREST.zone, nil, newMapID, nil, inWindow)
	end
	marker = { id = "marker", state = "spot", icon = spot.icon, title = spot.title, name = spot.name, note = spot.title .. ": " .. spot.name, places = spot.places, spot = spot }
	Refresh()
	;(inWindow and window or panel).view:Ping("marker")
end

function ns.FocusQuest(questID)
	local place = ns.QuestPlaces(questID)[1]
	local chain = ns.ChainOf(questID)
	if chain then
		Focus(ns.INTEREST.other, chain, place and place.map, questID)
	elseif place then
		Focus(ns.INTEREST.zone, nil, place.map, questID)
	else
		Focus(ns.INTEREST.other, { name = ns.QUEST_INFO[questID][1], quests = { questID }, notes = { [questID] = "" } }, nil, questID)
	end
end

-- mapID: the zone of the mark clicked on the game's map; else the first mark's.
function ns.OpenMarks(mapID)
	local first = ns.Marks()[1]
	Focus(ns.INTEREST.marks, nil, mapID or (first and first.places[1].map))
end

-- item: a zone, dungeon or chain from the guide.
-- inWindow: in the separate map window, the page stays open.
function ns.FocusItem(item, inWindow)
	if item.kind == "zones" and ns.MapByName(item.name) then
		ns.FocusZone(ns.MapByName(item.name), inWindow)
	elseif item.kind == "dungeons" then
		Focus(ns.INTEREST.dungeons, DungeonOption(item.name) or item, item.entrance and item.entrance.map, nil, inWindow)
		if item.entrance then
			marker = EntranceSpot(item)
			Refresh()
			;(inWindow and window or panel).view:Ping("marker")
			return
		end
	elseif item.kind == "chains" then
		local nextID = ns.ChainProgress(item).next
		local place = nextID and ns.QuestPlaces(nextID)[1]
		Focus(ns.INTEREST.other, item, place and place.map, nextID, inWindow)
	else
		Focus(ns.INTEREST.other, item, nil, nil, inWindow)
	end
	if inWindow then
		Refresh()
	end
end
