-- The Lookup tab: the whole game as a list to search and filter, and a spread of two pages
-- for everything in it. Left: what it is, its worth and its use. Right: where to get it,
-- with a map. A wide book shows the list and the spread side by side.
local _, ns = ...

local CONTROL_ROW = 24
local MAX_RESULTS, MAX_GROUP, MAX_RECENT = 200, 8, 12
local MAP_PART = 0.36 -- of the page height, for the map below the text

local KINDS = {
	{ key = "all", title = "All" },
	{ key = "item", title = "Items", heading = "Items" },
	{ key = "creature", title = "Creatures", heading = "Creatures and people" },
	{ key = "recipe", title = "Recipes", heading = "Recipes" },
	{ key = "object", title = "Nodes", heading = "Herbs, veins and chests" },
	{ key = "faction", title = "Factions", heading = "Factions" },
}
local SORTS = {
	{ key = "best", title = "Best match" },
	{ key = "name", title = "By name" },
	{ key = "level", title = "By level" },
	{ key = "worth", title = "Most valuable" },
	{ key = "reverse", title = "Reverse order" },
}

local panel
local kind, sort, isReversed, search = "all", "best", false, ""
local craft -- the open profession when browsing recipes
local class, subclass, onlyUsable = "any", "any", false -- which items to list, by the game's item classes
-- The filter button: rarities left out ([quality] = true), and the levels an item may need.
local hiddenQualities, levels = {}, nil -- levels: { low, high }, or nil for any; as shown now
local chosenLevels, isLevelChosen = nil, false -- what the player picked; until then, the ten levels they are in
local QUALITIES = { 0, 1, 2, 3, 4, 5 } -- Poor to Legendary
local LEVELS = { { 1, 10 }, { 11, 20 }, { 21, 30 }, { 31, 40 }, { 41, 50 }, { 51, 60 } }

local function IsFiltered()
	return levels ~= nil or next(hiddenQualities) ~= nil
end

-- What the filter hides, as text: a changed filter redraws the list.
local function FilterKey()
	local hidden = {}
	for quality in pairs(hiddenQualities) do
		table.insert(hidden, quality)
	end
	table.sort(hidden)
	return (levels and levels[1] or "any") .. ":" .. table.concat(hidden, ",")
end
local zone -- the zone the lists show now: { mapID, name }; nil for all zones
local chosenZone, isZoneChosen = nil, false -- what the player picked in the zone menu; until then, where they are

-- Browsing starts where you are: your zone, the ten levels you are in. A search looks everywhere.
-- Either follows you until you choose in its menu.
local function Here()
	local mapID = C_Map.GetBestMapForUnit("player")
	return mapID and { mapID = mapID, name = ns.MapName(mapID) } or nil
end

local function YourLevels()
	local level = UnitLevel("player")
	for _, range in ipairs(LEVELS) do
		if level >= range[1] and level <= range[2] then
			return range
		end
	end
	return LEVELS[#LEVELS]
end

local function ApplyDefaults()
	local isBrowsing = search == ""
	if isZoneChosen then -- All zones is a choice too: nil
		zone = chosenZone
	else
		zone = isBrowsing and Here() or nil
	end
	if isLevelChosen then -- and so is Any level
		levels = chosenLevels
	else
		levels = isBrowsing and YourLevels() or nil
	end
end

-- A long list, built and sorted once, kept until what it shows changes (prices may change with the
-- auction house, or with the book opened anew).
local kept = { key = nil, entries = nil }
local function ForgetList()
	kept.key, kept.entries = nil, nil
end
ns.ForgetLookupList = ForgetList -- the book opened anew: prices may have moved
local isReading = false -- shows the open entry instead of the list; only matters for a normal book
local origin -- the view that led to the open entry
local open -- the entry on the right page
local trail = {} -- entries opened before it
local Show, Layout

local function Recent()
	JournalCharDB = JournalCharDB or {}
	JournalCharDB.recent = JournalCharDB.recent or {}
	return JournalCharDB.recent
end

local function Remember(entry)
	local recent = Recent()
	for index = #recent, 1, -1 do
		if recent[index].kind == entry.kind and recent[index].key == entry.key then
			table.remove(recent, index)
		end
	end
	table.insert(recent, 1, { kind = entry.kind, key = entry.key })
	recent[MAX_RECENT + 1] = nil
end

local function RecentEntries()
	local entries = {}
	for _, saved in ipairs(Recent()) do
		local entry = ns.Lore(saved.kind, saved.key)
		table.insert(entries, entry and ns.LoreEntry(entry) or nil)
	end
	return entries
end

-- Items by class: 2 is weapons, 7 is trade goods, and so on

local function ClassOf(itemID)
	local _, _, _, _, _, classID, subclassID = C_Item.GetItemInfoInstant(itemID)
	return classID, subclassID
end

local function IsListed(item)
	if onlyUsable and item.needs > UnitLevel("player") then
		return false
	elseif item.quality and hiddenQualities[item.quality] then
		return false
	elseif levels and (math.max(item.needs or 0, 1) < levels[1] or math.max(item.needs or 0, 1) > levels[2]) then -- no need counts as level 1
		return false
	elseif class == "any" then
		return true
	end
	local classID, subclassID = ClassOf(item.id)
	return classID == class and (subclass == "any" or subclassID == subclass)
end

local classes -- { { key, title, count, subs = { { key, title, count } } } }, by name
local function Classes()
	if classes then
		return classes
	end
	classes = {}
	local byID = {}
	for itemID in pairs(ns.ITEMS) do
		local classID, subclassID = ClassOf(itemID)
		local title = classID and C_Item.GetItemClassInfo(classID)
		if title then
			local found = byID[classID]
			if not found then
				found = { key = classID, title = title, count = 0, subs = {}, bySub = {} }
				byID[classID] = found
				table.insert(classes, found)
			end
			found.count = found.count + 1
			local subTitle = C_Item.GetItemSubClassInfo(classID, subclassID)
			if subTitle and subTitle ~= "" then
				if not found.bySub[subclassID] then
					found.bySub[subclassID] = { key = subclassID, title = subTitle, count = 0 }
					table.insert(found.subs, found.bySub[subclassID])
				end
				found.bySub[subclassID].count = found.bySub[subclassID].count + 1
			end
		end
	end
	local function ByTitle(a, b)
		return a.title < b.title
	end
	table.sort(classes, ByTitle)
	for _, found in ipairs(classes) do
		table.sort(found.subs, ByTitle)
	end
	return classes
end

-- Sorting

local function Worth(entry)
	if entry.kind == "item" then
		return ns.Value(entry.id)
	elseif entry.kind == "recipe" then
		local cost, worth = ns.RecipeMoney(entry)
		return cost and worth and worth - cost or 0
	elseif entry.kind == "faction" then
		return 0
	end
	return ns.KillValue(entry)
end

local function Level(entry)
	return entry.high or entry.learn or entry.skill or (entry.needs and math.max(entry.needs, entry.level)) or 0
end

-- Names that start with the search come first, then words that do, then the shortest.
local function Match(entry)
	local name = entry.name:lower()
	local rank = name:find(search, 1, true) == 1 and 1 or (name:find(" " .. search, 1, true) and 2) or 3
	return rank * 1000 + #name
end

local KEYS = {
	best = Match,
	name = function(entry)
		return entry.name
	end,
	level = Level,
	worth = function(entry)
		return -Worth(entry) -- the most valuable on top
	end,
}

local function Sorted(entries)
	local key = sort
	if key == "best" and search == "" then -- nothing to match: recipes by level, the rest by worth
		key = entries[1] and entries[1].kind == "recipe" and "level" or "worth"
	end
	local list = {}
	for index, entry in ipairs(entries) do
		list[index] = { entry = entry, key = KEYS[key](entry) }
	end
	table.sort(list, function(a, b)
		if a.key ~= b.key then
			if isReversed then
				a, b = b, a
			end
			return a.key < b.key
		elseif a.entry.name ~= b.entry.name then
			return a.entry.name < b.entry.name
		end
		return a.entry.id < b.entry.id
	end)
	for index, sorted in ipairs(list) do
		list[index] = sorted.entry
	end
	return list
end

-- The zone menu: what is found in one zone. Creatures and nodes there; items they drop, sell or give
-- by skinning or pockets; recipes taught there or whose recipe item comes from there.

local inZone = {} -- [mapID] = { creature = set, object = set, item = set }

local function ZoneSets(mapID)
	local sets = inZone[mapID]
	if sets then
		return sets
	end
	sets = { creature = {}, object = {}, item = {} }
	for _, wanted in ipairs({ "creature", "object" }) do
		for _, id in ipairs(ns.LoreOnMap(wanted, mapID)) do
			local entry = ns.Lore(wanted, id)
			if entry then
				sets[wanted][entry.id] = true
				local lists = { ns.Drops(entry) }
				if wanted == "creature" then
					table.insert(lists, ns.Sells(entry.id))
					table.insert(lists, ns.SkinsOf(entry.id))
					table.insert(lists, ns.PocketsOf(entry.id))
				end
				for _, list in ipairs(lists) do
					for _, found in ipairs(list) do
						sets.item[found[1]] = true
					end
				end
			end
		end
	end
	inZone[mapID] = sets
	return sets
end

local function IsInZone(entry)
	if not zone then
		return true
	end
	local sets = ZoneSets(zone.mapID)
	if entry.kind == "recipe" then
		for _, trainer in ipairs(entry.trainers or {}) do
			if sets.creature[trainer[1]] then
				return true
			end
		end
		for _, itemID in ipairs(entry.items or {}) do
			if sets.item[itemID] then
				return true
			end
		end
		return false
	elseif entry.kind == "faction" then
		return true
	end
	return sets[entry.kind] ~= nil and sets[entry.kind][entry.id] == true
end

local function InZone(entries)
	if not zone then
		return entries
	end
	local found = {}
	for _, entry in ipairs(entries) do
		if IsInZone(entry) then
			table.insert(found, entry)
		end
	end
	return found
end

local function ZoneMenu(root)
	local function Radio(menu, text, chosen)
		menu:CreateRadio(text, function()
			return (zone and zone.mapID) == (chosen and chosen.mapID)
		end, function()
			chosenZone, isZoneChosen = chosen, true
			Show()
		end)
	end
	root:CreateTitle("Show what is found in")
	Radio(root, "All zones", nil)
	local here = C_Map.GetBestMapForUnit("player")
	if here then
		Radio(root, "Your zone: " .. ns.MapName(here), { mapID = here, name = ns.MapName(here) })
	end
	root:CreateDivider()
	for _, continent in ipairs(ns.Continents()) do
		if continent.zones[1] then
			local menu = root:CreateButton(continent.name)
			for _, child in ipairs(continent.zones) do
				Radio(menu, child.name, { mapID = child.mapID, name = child.name })
			end
		end
	end
end

-- Results

local function Row(entry)
	local value = Worth(entry)
	local row = ns.LoreEntry(entry, math.abs(value) >= 1 and ns.Money(math.abs(value)) or nil)
	if entry.kind == "recipe" and row.right then
		row.sub = row.sub .. (value > 0 and ", makes a profit of" or ", makes a loss of")
	end
	row.selected = entry == open
	return row
end

local function AddRows(rows, entries, limit)
	entries = Sorted(entries)
	for index = 1, math.min(limit, #entries) do
		table.insert(rows, Row(entries[index]))
	end
	return #entries - limit
end

local function Load(wanted, ids)
	local entries = {}
	for _, id in ipairs(ids) do
		table.insert(entries, ns.Lore(wanted, id))
	end
	return entries
end

local function PickKind(newKind)
	kind, craft = newKind, nil
	Show()
end

local function FactionIDs()
	local ids, seen = {}, {}
	for _, list in ipairs({ ns.FACTIONS, ns.FACTION_NAMES }) do
		for id in pairs(list) do
			if not seen[id] then
				seen[id] = true
				table.insert(ids, id)
			end
		end
	end
	return ids
end

-- Factions are few, and some are only known by the game, so they are matched by their shown name.
local function Find(wanted, text)
	if wanted == "item" and kind == "item" then
		local items = {}
		for _, item in ipairs(Load("item", ns.SearchLore("item", text))) do
			if IsListed(item) then
				table.insert(items, item)
			end
		end
		return items
	elseif wanted == "creature" then
		return ns.FindLore(wanted, text)
	elseif wanted ~= "faction" then
		return Load(wanted, ns.SearchLore(wanted, text))
	end
	local found = {}
	for _, faction in ipairs(Load("faction", FactionIDs())) do
		if ns.Matches(text, faction.name) then
			table.insert(found, faction)
		end
	end
	return found
end

-- Every thing of a kind whose name has all the words, for the book's search box.
-- Creatures: trainers can be found by what they train ("first aid", "mage trainer"), and only your
-- side's are listed, those where you are first.
local function FindCreatures(text)
	local letter = UnitFactionGroup("player") == "Horde" and "H" or "A"
	local function IsYours(entry)
		return not entry.isTrainer or ns.IsForMySide(entry)
	end
	local found, listed = {}, {}
	for _, entry in ipairs(Load("creature", ns.SearchLore("creature", text))) do
		listed[entry.id] = true
		if IsYours(entry) then
			table.insert(found, entry)
		end
	end
	local craftText = text:gsub("%s+trainers?$", "")
	local here = C_Map.GetBestMapForUnit("player")
	local trainers = {}
	for skill, name in pairs(ns.CRAFTS) do
		if #craftText >= 3 and ns.Matches(craftText, name) then
			for _, npcID in ipairs(ns.CraftTrainers(skill)) do
				local entry = not listed[npcID] and ns.Lore("creature", npcID)
				if entry and ns.IsForMySide(entry) then
					listed[npcID] = true
					table.insert(trainers, entry)
				end
			end
		end
	end
	local function IsHere(entry)
		return entry.places[1] and entry.places[1].map == here
	end
	table.sort(trainers, function(a, b)
		if IsHere(a) ~= IsHere(b) then
			return IsHere(a)
		end
		return a.name < b.name
	end)
	for _, entry in ipairs(trainers) do
		table.insert(found, entry)
	end
	return found
end

function ns.FindLore(wanted, text)
	if wanted == "creature" then
		return FindCreatures(text)
	elseif wanted == "faction" then
		local found = {}
		for _, faction in ipairs(Load("faction", FactionIDs())) do
			if ns.Matches(text, faction.name) then
				table.insert(found, faction)
			end
		end
		return found
	end
	return Load(wanted, ns.SearchLore(wanted, text))
end

local function AddSearch(rows)
	local text, groups = search, {}
	for index, option in ipairs(KINDS) do
		if option.key ~= "all" and (kind == "all" or kind == option.key) then
			local group = { option = option, found = InZone(Find(option.key, search)), best = math.huge, index = index }
			for _, entry in ipairs(group.found) do
				group.best = math.min(group.best, Match(entry))
			end
			table.insert(groups, group)
		end
	end
	table.sort(groups, function(a, b) -- the kind with the best match first
		if a.best ~= b.best then
			return a.best < b.best
		end
		return a.index < b.index
	end)
	for _, group in ipairs(groups) do
		local option, found = group.option, group.found
		if #found > 0 then
			local limit = kind == "all" and MAX_GROUP or MAX_RESULTS
			table.insert(rows, { heading = ("%s (%d)"):format(option.heading, #found) })
			local left = AddRows(rows, found, limit)
			if left > 0 and kind == "all" then
				table.insert(rows, {
					name = ("Show all %d"):format(#found),
					onClick = function()
						kind = option.key
						ns.OpenTab("lookup", text)
					end,
				})
			elseif left > 0 then
				table.insert(rows, { text = ("And %d more."):format(left), faded = true })
			end
		end
	end
	if #rows == 0 then
		local better = ns.SuggestSearch(text)
		if better then
			table.insert(rows, {
				name = ("Did you mean \"%s\"?"):format(better),
				icon = "communities-icon-searchmagnifyingglass",
				onClick = function()
					ns.OpenTab("lookup", better)
				end,
			})
		end
		local none = zone and ("Nothing by that name in %s."):format(zone.name) or "Nothing by that name."
		for _, option in ipairs(KINDS) do
			if option.key == kind and kind ~= "all" then
				none = ("No %s by that name%s."):format(option.heading:lower(), zone and " in " .. zone.name or "")
			end
		end
		table.insert(rows, { text = none, faded = true })
	end
end

-- Without a search

local function AddAround(rows, wanted, limit, filter)
	local mapID = zone and zone.mapID or C_Map.GetBestMapForUnit("player")
	local found = {}
	for _, entry in ipairs(mapID and Load(wanted, ns.LoreOnMap(wanted, mapID)) or {}) do
		if filter(entry) then
			table.insert(found, entry)
		end
	end
	local titles = { creature = limit == MAX_RESULTS and "Creatures in %s" or "Rares in %s", object = "To gather and open in %s" }
	if #found > 0 then
		table.insert(rows, { heading = titles[wanted]:format(ns.MapName(mapID)) })
		AddRows(rows, found, limit)
	elseif limit == MAX_RESULTS then
		table.insert(rows, { text = ("Nothing is known in %s."):format(mapID and ns.MapName(mapID) or "this place"), faded = true })
	end
end

local function HasDrops(entry)
	return #ns.Drops(entry) > 0
end

local function AddCrafts(rows)
	local count = {}
	for id in pairs(ns.RECIPES) do
		local skill = ns.Lore("recipe", id).skill
		count[skill] = (count[skill] or 0) + 1
	end
	local crafts = {}
	for skill, name in pairs(ns.CRAFTS) do
		table.insert(crafts, { skill = skill, name = name, level = ns.SkillLevel(skill) })
	end
	table.sort(crafts, function(a, b)
		if (a.level > 0) ~= (b.level > 0) then
			return a.level > 0 -- your own first
		end
		return a.name < b.name
	end)
	table.insert(rows, { heading = "Professions" })
	for _, entry in ipairs(crafts) do
		table.insert(rows, {
			name = entry.name,
			sub = ("%d %s%s"):format(count[entry.skill] or 0, count[entry.skill] == 1 and "recipe" or "recipes", entry.level > 0 and ", your skill is " .. entry.level or ""),
			texture = "Interface\\Icons\\INV_Misc_Note_05",
			onClick = function()
				craft = entry.skill
				Show()
			end,
		})
	end
end

local function AddCraft(rows)
	table.insert(rows, {
		name = "All professions",
		onClick = function()
			craft = nil
			Show()
		end,
	})
	local found = {}
	for id in pairs(ns.RECIPES) do
		local recipe = ns.Lore("recipe", id)
		if recipe.skill == craft and IsInZone(recipe) then
			table.insert(found, recipe)
		end
	end
	table.insert(rows, { heading = ("%s (%d)"):format(ns.CRAFTS[craft], #found) })
	AddRows(rows, found, 500)
end

local BROWSE = {}

function BROWSE.all(rows)
	AddAround(rows, "creature", MAX_GROUP, function(creature)
		return creature.isRare and not creature.dungeon
	end)
	AddAround(rows, "object", MAX_GROUP, function(object)
		return object.craft ~= nil or ns.KillValue(object) >= 1
	end)
	local recent = RecentEntries() -- what you read before: chosen here, read on the right
	if #recent > 0 then
		table.insert(rows, { heading = "Looked up lately" })
		for _, row in ipairs(recent) do
			table.insert(rows, row)
		end
	end
	if #rows == 0 then -- no rares, nothing to gather here, nothing read yet
		local mapID = zone and zone.mapID or C_Map.GetBestMapForUnit("player")
		table.insert(rows, { text = ("Nothing of note is known in %s."):format(mapID and ns.MapName(mapID) or "this place"), faded = true })
	end
end

-- The classes of items, then the items of the chosen one.
function BROWSE.item(rows)
	if class == "any" then
		table.insert(rows, { heading = "Every item in the game" })
		for _, found in ipairs(Classes()) do
			table.insert(rows, {
				name = found.title,
				right = tostring(found.count),
				onClick = function()
					class, subclass = found.key, "any"
					Show()
				end,
			})
		end
		return
	end
	local key = table.concat({ class, subclass, tostring(onlyUsable), UnitLevel("player"), zone and zone.mapID or "", FilterKey(), sort, tostring(isReversed) }, "/")
	if kept.key ~= key then
		local items = {}
		for itemID in pairs(ns.ITEMS) do
			if ClassOf(itemID) == class then
				local item = ns.Lore("item", itemID)
				if IsListed(item) and IsInZone(item) then
					table.insert(items, item)
				end
			end
		end
		kept.key, kept.entries = key, Sorted(items)
	end
	local items = kept.entries
	for index = 1, math.min(MAX_RESULTS, #items) do
		table.insert(rows, Row(items[index]))
	end
	local left = #items - MAX_RESULTS
	table.insert(rows, 1, { heading = ("%d items"):format(#items) })
	if left > 0 then
		table.insert(rows, { text = ("And %d more."):format(left), faded = true })
	end
end

function BROWSE.creature(rows)
	AddAround(rows, "creature", MAX_RESULTS, HasDrops)
end

function BROWSE.object(rows)
	AddAround(rows, "object", MAX_RESULTS, HasDrops)
end

function BROWSE.recipe(rows)
	if craft then
		AddCraft(rows)
	else
		AddCrafts(rows)
	end
end

function BROWSE.faction(rows)
	table.insert(rows, { heading = "Factions" })
	AddRows(rows, Load("faction", FactionIDs()), MAX_RESULTS)
end

-- "All", and one option per class or kind of item.
local function MenuOptions(title, list)
	local options = { { key = "any", title = title } }
	for _, found in ipairs(list) do
		table.insert(options, { key = found.key, title = found.title })
	end
	return options
end

-- The filter button's menu: rarities to list, and the level an item needs.
local function FilterMenu(root)
	root:CreateTitle(RARITY or "Rarity")
	for _, quality in ipairs(QUALITIES) do
		local color = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
		local name = _G["ITEM_QUALITY" .. quality .. "_DESC"] or tostring(quality)
		root:CreateCheckbox(color and color.hex and (color.hex .. name .. "|r") or name, function()
			return not hiddenQualities[quality]
		end, function()
			hiddenQualities[quality] = not hiddenQualities[quality] or nil
			Show()
		end)
	end
	root:CreateDivider()
	root:CreateTitle("Needs level")
	root:CreateRadio("Any level", function()
		return levels == nil
	end, function()
		chosenLevels, isLevelChosen = nil, true
		Show()
	end)
	for _, range in ipairs(LEVELS) do
		root:CreateRadio(("%d to %d"):format(range[1], range[2]), function()
			return levels == range
		end, function()
			chosenLevels, isLevelChosen = range, true
			Show()
		end)
	end
	root:CreateDivider()
	root:CreateButton(RESET or "Reset", function() -- back to the start: every rarity, the levels you are in
		hiddenQualities, chosenLevels, isLevelChosen = {}, nil, false
		Show()
	end)
end

local function ShowItemMenus()
	local isShown = kind == "item"
	panel.classes:SetShown(isShown)
	panel.usable:SetShown(isShown)
	panel.usable.label:SetShown(isShown)
	local subs = {}
	if isShown then
		local list = Classes()
		for _, found in ipairs(list) do
			subs = found.key == class and found.subs or subs
		end
		panel.classes:Fill(MenuOptions("All items", list), class, function(chosen)
			class, subclass = chosen.key, "any"
			Show()
		end)
		panel.subclasses:Fill(MenuOptions("Any kind", subs), subclass, function(chosen)
			subclass = chosen.key
			Show()
		end)
	end
	panel.subclasses:SetShown(isShown and #subs > 1)
	panel.filter:SetShown(isShown and (class ~= "any" or search ~= "")) -- once there is a list of items
	local atlas = IsFiltered() and "Map-Filter-Button-down" or "Map-Filter-Button" -- pressed while it hides something
	panel.filter:SetNormalAtlas(atlas)
	panel.filter:SetHighlightAtlas(atlas, "ADD")
end

local function ShowResults()
	ApplyDefaults()
	ShowItemMenus()
	local rows = {}
	if search ~= "" then
		AddSearch(rows)
	else
		BROWSE[kind](rows)
	end
	panel.kinds:Fill(KINDS, kind, function(chosen)
		PickKind(chosen.key)
	end)
	local isList = search ~= "" or kind == "faction" or kind == "creature" or kind == "object" or (kind == "recipe" and craft ~= nil) or (kind == "item" and class ~= "any")
	panel.sorts:SetShown(isList)
	-- Best match only with a search to match: browsing, the menu names the order it falls back to.
	local options, shownSort = SORTS, sort
	if search == "" then
		options = {}
		for _, option in ipairs(SORTS) do
			table.insert(options, option.key ~= "best" and option or nil)
		end
		if sort == "best" then
			shownSort = kind == "recipe" and "level" or "worth"
		end
	end
	panel.sorts:Fill(options, shownSort, function(chosen)
		if chosen.key == "reverse" then
			isReversed = not isReversed
		else
			sort, isReversed = chosen.key, false
		end
		Show()
	end, isReversed)
	panel.zoneMenu:SetShown(kind ~= "faction")
	panel.zoneMenu:OverrideText(zone and zone.name or "All zones")
	panel.results:Fill(rows, table.concat({ kind, sort, tostring(isReversed), search, tostring(craft), tostring(class), tostring(subclass), tostring(onlyUsable), tostring(zone and zone.mapID), FilterKey() }, "/"))
	-- The search is the book's own box in the top right, its hint saying what the chosen kind searches;
	-- this row holds the menus in use.
	local menus = {}
	for _, menu in ipairs({ panel.zoneMenu, panel.classes, panel.subclasses, panel.sorts }) do
		table.insert(menus, menu:IsShown() and menu or nil)
	end
	local width = panel.controls:GetWidth()
	if panel.filter:IsShown() then -- the funnel at the end of the row
		panel.filter:ClearAllPoints()
		panel.filter:SetPoint("RIGHT", panel.controls, "RIGHT", 0, 0)
		width = width - panel.filter:GetWidth() - 4
	end
	panel.find:Hide()
	local x, menuWidth = 0, math.floor((width - 6 * (#menus - 1)) / math.max(1, #menus))
	for _, menu in ipairs(menus) do
		menu:SetWidth(menuWidth)
		menu:ClearAllPoints()
		menu:SetPoint("LEFT", panel.controls, x, 0)
		x = x + menuWidth + 6
	end
end

-- The open page

-- Whether the spread covers the list.
local function IsSpread()
	return isReading and open ~= nil and not ns.ui.IsWide()
end

local function PlacePage(hasMap)
	local ui = ns.ui
	if ui.IsWide() then
		panel.main:Place("left", 2, 2, CONTROL_ROW + 6)
		panel.more:Place("right", 1, 2)
		local width = ui.PlaceColumn(panel.map, "right", 2, 2)
		local height = ns.PreviewHeight(width)
		panel.map:Resize(width, height)
		panel.recent:Place("right", 2, 2, hasMap and height + 8 or 0)
		return
	end
	panel.recent:Place("right", 1, 1)
	panel.main:Place("left", 1, 1, CONTROL_ROW + 6)
	-- The map heads the right page, so the rows scroll under it and it never scrolls away.
	local width, height = ui.PlaceColumn(panel.map, "right", 1, 1)
	local mapHeight = hasMap and math.floor(math.min(ns.PreviewHeight(width), height * MAP_PART)) or 0
	panel.map:Resize(width, mapHeight)
	panel.more:Place("right", 1, 1, hasMap and mapHeight + 8 or 0)
end

-- The right page before anything is opened: what this tab is for. The choices are on the left.
local function RecentPage()
	return {
		{ title = "Look it up" },
		{ text = "Any item, creature, recipe, gathering node or faction in the game: what it is worth, what it is for, where it comes from.", faded = true },
		{ text = "Type a name in the box at the top, or pick a kind above the left page. What you open is read here.", faded = true },
	}
end

local function ShowPage()
	local isWide, isSpread = ns.ui.IsWide(), IsSpread()
	local isShown = open ~= nil and (isWide or isSpread)
	local main, more, spots = {}, {}, {}
	if isShown then
		main, more, spots = ns.LorePage(open)
	elseif isWide then
		main = { { title = "Look it up" }, { text = "What things are worth, what they are for, and where they come from.", faded = true } }
	end
	PlacePage(#spots > 0)
	local key = open and open.kind .. open.id or ""
	panel.map:ShowSpots(key, "", spots)
	panel.map:LinkRows(main, ShowPage, spots)
	panel.map:LinkRows(more, ShowPage, spots)
	panel.main.scroll:SetShown(isWide or isSpread)
	panel.more.scroll:SetShown(isWide or isSpread)
	panel.main:Fill(main, key)
	panel.more:Fill(more, key)
	panel.more.menuButton:SetShown(isShown and open.kind == "item") -- the farming lists are on item pages
	panel.recent.scroll:SetShown(not isSpread)
	if not isSpread then
		panel.recent:Fill(RecentPage(), "recent")
	end
	local earlier = trail[#trail]
	panel.back:SetShown(isShown and (earlier ~= nil or origin ~= nil or isSpread))
	panel.back:SetText("< " .. (earlier and (earlier.kind == "recipe" and "Recipe: " or "") .. earlier.name or origin and ns.ViewTitle(origin) or "Results"))
	panel.pin:SetShown(isShown)
	panel.pin:SetPinned(isShown and ns.IsPlanned(open))
end

function Show()
	local isSpread = IsSpread()
	for _, part in ipairs({ panel.kinds, panel.results.scroll }) do
		part:SetShown(not isSpread)
	end
	if isSpread then
		for _, part in ipairs({ panel.zoneMenu, panel.sorts, panel.classes, panel.subclasses, panel.filter, panel.usable, panel.usable.label, panel.find }) do
			part:Hide()
		end
	else
		ShowResults()
	end
	ShowPage()
end

-- Called by the book

function ns.ShowLookup(newSearch)
	if newSearch ~= search and newSearch ~= "" then
		isReading = false -- typing goes back to the list
		ns.LeaveLookup()
	end
	search = newSearch
	Show()
end

function ns.RefreshLookup()
	if panel and panel:IsShown() then
		Show()
	end
end

-- Another view is open now, so there is nothing to go back to.
function ns.LeaveLookup()
	origin = nil
	wipe(trail)
end

-- Opens the page of something, from anywhere.
function ns.OpenLore(newKind, id)
	local entry = ns.Lore(newKind, id)
	if not entry then
		return
	end
	if not (panel and panel:IsShown()) then -- Lookup is the view even in a closed book: nothing to go back to
		origin = ns.CurrentView()
	elseif open and open ~= entry and (isReading or ns.ui.IsWide()) then
		table.insert(trail, open)
	end
	open, isReading = entry, true
	Remember(entry)
	if panel and panel:IsVisible() then
		PlaySound(SOUNDKIT.IG_ABILITY_PAGE_TURN)
		Show()
	else
		ns.OpenTab("lookup")
	end
end

-- The page of an item. Quest items the database does not know are searched by name.
function ns.LookUpItem(itemID, name)
	if ns.Lore("item", itemID) then
		ns.OpenLore("item", itemID)
	else
		ns.OpenTab("lookup", name:lower())
	end
end

-- Rows for a search typed on another page. Returns nil when nothing matches.
function ns.LoreResults(text)
	local oldKind, oldSearch, oldSort, oldReversed, oldZone, oldLevels = kind, search, sort, isReversed, zone, levels
	kind, search, sort, isReversed = "all", text, "best", false
	ApplyDefaults() -- a search: everywhere, unless a zone was chosen
	local rows = {}
	AddSearch(rows)
	kind, search, sort, isReversed, zone, levels = oldKind, oldSearch, oldSort, oldReversed, oldZone, oldLevels
	return rows[1].heading and rows or nil
end

-- Opens the tab with a search and its best match. Returns false when nothing matches,
-- when only the exact name will do, or (isWordStart) when the text only sits inside a word.
function ns.LookUp(text, isExact, isWordStart)
	local rows = ns.LoreResults(text)
	local name = rows and rows[2].lore.name:lower()
	if not rows or (isExact and name ~= text) or (isWordStart and name:find(text, 1, true) ~= 1 and not name:find(" " .. text, 1, true)) then
		return false
	end
	kind, isReading = "all", false
	ns.OpenTab("lookup", text)
	local best = rows[2].lore
	ns.OpenLore(best.kind, best.id)
	return true
end

local function GoBack()
	if not trail[1] and origin then
		ns.ReturnTo(origin)
		return
	end
	PlaySound(SOUNDKIT.IG_ABILITY_PAGE_TURN)
	if trail[1] then
		open = table.remove(trail)
	else
		isReading = false
	end
	Show()
end

function Layout()
	ns.ui.StyleSearch(panel.find) -- the text size may have changed
	local ui = ns.ui
	local count = ui.IsWide() and 2 or 1
	local width = ui.PlaceColumn(panel.kinds, "left", 1, count)
	panel.kinds:SetHeight(20)
	ui.PlaceColumn(panel.controls, "left", 1, count, ui.VIEWS_HEIGHT)
	panel.controls:SetHeight(24)
	for _, menu in ipairs({ panel.sorts, panel.classes, panel.subclasses, panel.zoneMenu }) do
		menu:SetSize(math.floor((width - 12) / 3), 24)
	end
	panel.results:Place("left", 1, count, ui.VIEWS_HEIGHT + 34)
	-- Above the page that is open: the way back and the pin
	ui.PlaceColumn(panel.buttons, "left", count, count)
	panel.buttons:SetHeight(24)
	panel.back:SetWidth(math.floor(width * 0.6))
end

function ns.CreateLookup(body)
	local ui = ns.ui
	panel = CreateFrame("Frame", nil, body)
	panel:SetAllPoints()
	panel.Layout = Layout
	panel.kinds, panel.sorts, panel.results = ui.CreateChoices(panel), ui.CreateMenu(panel), ns.CreateFlow(panel)
	panel.controls = CreateFrame("Frame", nil, panel)
	-- The same search as the box in the top right: typing in either shows in both.
	panel.find = CreateFrame("EditBox", nil, panel, "SearchBoxTemplate")
	panel.find:SetHeight(22)
	panel.find:SetAutoFocus(false)
	panel.find.Instructions:SetWordWrap(false)
	panel.find.Instructions:SetMaxLines(1)
	panel.find:HookScript("OnTextChanged", function(self, isTyped)
		if isTyped or self:GetText() == "" then -- typed, or emptied by its clear button
			ui.SetSearch(self:GetText())
		end
	end)
	panel.classes, panel.subclasses = ui.CreateMenu(panel), ui.CreateMenu(panel)
	-- The zone menu, as on Quests > My log: every zone of every continent.
	panel.zoneMenu = CreateFrame("DropdownButton", nil, panel, "WowStyle1DropdownTemplate")
	if panel.zoneMenu.Text then
		panel.zoneMenu.Text:SetFontObject(ns.Font("GameFontHighlightSmall"))
	end
	panel.zoneMenu:SetupMenu(function(_, root)
		ZoneMenu(root)
	end)
	-- The filter button, the game's funnel as on its world map.
	panel.filter = CreateFrame("DropdownButton", nil, panel)
	panel.filter:SetSize(24, 24)
	panel.filter:SetNormalAtlas("Map-Filter-Button")
	panel.filter:SetPushedAtlas("Map-Filter-Button-down")
	panel.filter:SetupMenu(function(_, root)
		FilterMenu(root)
	end)
	ui.AddTooltip(panel.filter, "Filter: rarity, and the level an item needs")
	local auctions = CreateFrame("Frame", nil, panel)
	auctions:RegisterEvent("AUCTION_HOUSE_CLOSED") -- a scan may have brought new prices
	auctions:SetScript("OnEvent", ForgetList)
	panel.usable = ui.AddCheck(panel, "I have the level for it", function(isChecked)
		onlyUsable = isChecked
		Show()
	end)
	panel.main, panel.more, panel.recent = ns.CreateFlow(panel), ns.CreateFlow(panel), ns.CreateFlow(panel)
	panel.more:SetMenu(function(root)
		ns.FarmMenu(root, Show)
	end, "Farm near your level, or at any")
	panel.map = ns.CreatePreview(panel, ShowPage)
	panel.buttons = CreateFrame("Frame", nil, panel)
	panel.back = ui.CreateButton(panel, "Back", GoBack)
	panel.back:SetHeight(22)
	panel.back:SetPoint("LEFT", panel.buttons)
	panel.pin = ui.CreatePinButton(panel, function()
		ns.TogglePlan(open)
		Show()
	end)
	panel.pin:SetPoint("RIGHT", panel.buttons)
	return panel
end
