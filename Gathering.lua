-- Gathering: what Herbalism, Mining, Fishing and Skinning can take, and the skill each needs.
-- Herbs, veins and fishing waters are the database's nodes (Data\Lookup.lua), with the skill the game
-- asks for. A creature's skin needs a skill from its level, as Classic and Forever have it
-- (wowpedia.fandom.com/wiki/Skinning): 1 up to level 10, then 10 a level less 100 up to level 20,
-- then 5 a level. How likely a node is to raise the skill is not known for every node, so only
-- what it needs is said, as the game itself does. A skin is what the game calls leather (Trade
-- Goods, Leather: hides and scales too); the rest of a skinning loot is no skin to level on.
local _, ns = ...

local NODES = { [182] = "herbs", [186] = "mines", [356] = "fish" }
local SKINNING = 393
local TRADE_GOODS, LEATHER = 7, 6 -- the game's item class and subclass of leather
local MAX_POINTS = 60 -- spawns of a zone measured to find how far it is
local BULK = 0.1 -- a skin's skills: the middle of its creatures, without the tenth at either end

function ns.IsGathering(skill)
	return NODES[skill] ~= nil or skill == SKINNING
end

function ns.SkinSkill(level)
	if level <= 10 then
		return 1
	elseif level <= 20 then
		return level * 10 - 100
	end
	return level * 5
end

-- Every node of a profession, read once: { entry, need, places = { place, ... } }.
local found = {}

local function Nodes(skill)
	local list = {}
	for id, text in pairs(ns.OBJECTS) do
		if text:find(";" .. NODES[skill] .. ":", 1, true) then
			local entry = ns.Lore("object", id)
			if entry and not entry.dungeon then
				if entry.water then -- open water, the whole map: any skill fishes there, and from this one no fish gets away
					table.insert(list, { entry = entry, sure = entry.skill, places = { { map = entry.water, x = 0.5, y = 0.5 } } })
				elseif NODES[skill] == "fish" then -- a pool has no skill of its own
					table.insert(list, { entry = entry, isPool = true, places = entry.places, spawns = entry.spawns })
				else -- no skill recorded for it: said so, never guessed
					table.insert(list, { entry = entry, need = entry.skill, isUnknown = not entry.skill, places = entry.places, spawns = entry.spawns })
				end
			end
		end
	end
	return list
end

local function IsSkin(itemID)
	local classID, subclassID = select(6, C_Item.GetItemInfoInstant(itemID))
	return classID == TRADE_GOODS and subclassID == LEATHER
end

-- How many of a creature there are, to weigh its skill by.
local function Spawns(creature)
	return math.max(1, creature.count or 0, #creature.places)
end

-- The skills most of the creatures need: lowest and highest of the middle, by how many there are of each.
local function Bulk(creatures)
	local skills, total = {}, 0
	for _, creature in ipairs(creatures) do
		table.insert(skills, { skill = ns.SkinSkill(creature.low), weight = Spawns(creature) })
		total = total + Spawns(creature)
	end
	table.sort(skills, function(a, b)
		return a.skill < b.skill
	end)
	local low, high, seen = nil, nil, 0
	for _, one in ipairs(skills) do
		seen = seen + one.weight
		low = low or (seen > total * BULK and one.skill or nil)
		high = high or (seen >= total * (1 - BULK) and one.skill or nil)
	end
	return low, high
end

-- What can be skinned: each skin with the creatures it comes from, and the skills most of them need.
local function Skins()
	local byItem, list = {}, {}
	local mine = UnitFactionGroup("player") == "Horde" and "H" or "A"
	for creatureID, drops in pairs(ns.SKINS) do
		local creature = ns.Lore("creature", creatureID)
		-- Friendly to your side alone (a Horde caravan's kodo): yours to leave be. Neutral to both is wildlife.
		if creature and not creature.dungeon and creature.low > 0 and creature.side ~= mine then
			for itemID in drops:gmatch(",(%d+)") do
				itemID = tonumber(itemID)
				local skin = byItem[itemID]
				if skin == nil then
					local entry = IsSkin(itemID) and ns.LoreItem(itemID)
					skin = entry and { entry = entry, places = {}, creatures = {} } or false
					byItem[itemID] = skin
					table.insert(list, skin or nil)
				end
				if skin then
					table.insert(skin.creatures, creature)
					for _, place in ipairs(creature.places) do
						table.insert(skin.places, place)
					end
				end
			end
		end
	end
	for _, skin in ipairs(list) do
		skin.need, skin.top = Bulk(skin.creatures)
	end
	return list
end

local function All(skill)
	if not found[skill] then
		found[skill] = skill == SKINNING and Skins() or Nodes(skill)
	end
	return found[skill]
end

local function IsOn(map, maps)
	for _, wanted in ipairs(maps) do
		if map == wanted or ns.MapInArea(map, wanted) then
			return true
		end
	end
	return false
end

-- How many of its places lie on one of the maps (a zone, or the zones of a continent): from how many
-- spawn on each map when the data says, else from its places.
local function CountOn(places, maps, spawns)
	local count = 0
	if spawns then
		for map, many in pairs(spawns) do
			count = count + (IsOn(map, maps) and many or 0)
		end
		return count
	end
	for _, place in ipairs(places) do
		count = count + (IsOn(place.map, maps) and 1 or 0)
	end
	return count
end

-- A profession's nodes on the maps given (nil: anywhere), best for the skill first: the highest it
-- can gather, down to the easiest, then those it cannot gather yet, nearest to its skill first.
-- Each is { entry, need, here (places on the maps) }.
function ns.GatherList(skill, maps, search)
	local level, list = ns.SkillLevel(skill), {}
	for _, node in ipairs(ns.IsGathering(skill) and All(skill) or {}) do
		local here, need, top, creatures = 0, node.need, node.top, node.creatures
		if creatures and maps then -- a skin: from the creatures on the maps, and the skills most of them need
			creatures = {}
			for _, creature in ipairs(node.creatures) do
				local count = CountOn(creature.places, maps)
				if count > 0 then
					table.insert(creatures, creature)
					here = here + count
				end
			end
			need, top = Bulk(creatures)
		else
			here = maps and CountOn(node.places, maps, node.spawns) or #node.places
		end
		if here > 0 and (not search or search == "" or ns.Matches(search, node.entry.name)) then
			table.insert(list, { entry = node.entry, need = need, top = top, sure = node.sure, here = here, creatures = creatures,
				isPool = node.isPool, isUnknown = node.isUnknown })
		end
	end
	local function Key(node)
		if not node.need then -- open water by its skill; then the pools, and nodes of no known skill
			return node.sure and 500 + math.abs(level - node.sure) or node.isPool and 5000 or 9000
		end
		if node.need > level then -- not yet: the nearest first
			return 1000 + node.need
		elseif node.top and node.top < level then -- a skin only from creatures below your skill: after the others
			return 400 + level - node.top
		end
		return level - node.need -- the highest you can take first
	end
	local Distance, far = ns.DistanceFromPlayer(), {} -- open water of the same skill: the closest first
	local function Far(node)
		if node.sure and far[node] == nil then
			far[node] = Distance(node.entry.water, 0.5, 0.5)
		end
		return far[node] or 0
	end
	table.sort(list, function(a, b)
		local ka, kb = Key(a), Key(b)
		if ka ~= kb then
			return ka < kb
		elseif Far(a) ~= Far(b) then
			return Far(a) < Far(b)
		end
		return a.entry.name < b.entry.name
	end)
	return list
end

-- A row for a node: what it needs, against the skill you have.
function ns.GatherRow(skill, node, maps)
	local level = ns.SkillLevel(skill)
	local low = node.need and math.max(1, node.need) -- no skill asked for: the game's first point
	local right = node.top and node.top > low and ("%d-%d"):format(low, node.top) or (low or node.sure) and tostring(low or node.sure)
	local row = ns.LoreEntry(node.entry, right or nil)
	local where = maps and (node.here == 1 and "1 place here" or ("%d places here"):format(node.here))
	if node.creatures then -- a skin: the creatures it comes from
		local first = node.creatures[1].name
		where = #node.creatures > 1 and ("%s and %d more"):format(first, #node.creatures - 1) or first
	elseif node.sure then
		where = ("No fish gets away with skill %d"):format(node.sure)
	elseif not maps then -- where it is, without the skill: said below
		where = row.sub:gsub("^Needs skill %d+, ", "")
	end
	if node.isUnknown then
		row.sub = where and where ~= "" and ("Skill not recorded. %s"):format(where) or "Skill not recorded"
	elseif node.need and node.need > level then
		row.sub = where and where ~= "" and ("Needs %d. %s"):format(low, where) or ("Needs %d"):format(low)
		row.dim = true
	else
		row.sub = where
	end
	return row
end

-- Where to go next: the zones with the most you can take for your skill, the best first, then the
-- closest. Each is { map, best (the highest skill needed there that you have), names }.
-- Fishing has none: any water can be fished, and its list already goes by your skill.
function ns.GatherZones(skill, count)
	if not ns.IsGathering(skill) or NODES[skill] == "fish" then
		return {}
	end
	local level, byMap, list = ns.SkillLevel(skill), {}, {}
	local function Add(map, need, name, place)
		if need and need <= level then
			local zone = byMap[map]
			if not zone then
				zone = { map = map, best = need, names = {}, seen = {}, points = {} }
				byMap[map] = zone
				table.insert(list, zone)
			end
			if #zone.points < MAX_POINTS then -- enough of its spawns to find the nearest
				table.insert(zone.points, place)
			end
			zone.best = math.max(zone.best, need)
			if not zone.seen[name] then
				zone.seen[name] = need
				table.insert(zone.names, name)
			end
			zone.seen[name] = math.max(zone.seen[name], need)
		end
	end
	for _, node in ipairs(All(skill)) do
		if node.creatures then -- a skin, by each creature it comes from
			for _, creature in ipairs(node.creatures) do
				for _, place in ipairs(creature.places) do
					Add(place.map, ns.SkinSkill(creature.low), node.entry.name, place)
				end
			end
		else
			for _, place in ipairs(node.places) do
				Add(place.map, node.need and math.max(1, node.need), node.entry.name, place)
			end
		end
	end
	local here = C_Map.GetBestMapForUnit("player")
	list = ns.NearestFirst(list, function(zone, Distance) -- your own zone, then the nearest spawn of each
		if here and (zone.map == here or ns.MapInArea(here, zone.map)) then
			return -1
		end
		local nearest = math.huge
		for _, point in ipairs(zone.points) do
			nearest = math.min(nearest, Distance(zone.map, point.x, point.y))
		end
		return nearest
	end)
	for index, zone in ipairs(list) do
		zone.order = index
		table.sort(zone.names, function(a, b)
			if zone.seen[a] ~= zone.seen[b] then
				return zone.seen[a] > zone.seen[b]
			end
			return a < b
		end)
	end
	table.sort(list, function(a, b)
		if a.best ~= b.best then
			return a.best > b.best
		end
		return a.order < b.order
	end)
	for index = #list, (count or #list) + 1, -1 do
		list[index] = nil
	end
	return list
end

-- A row for a zone to go to.
function ns.GatherZoneRow(zone)
	local names = zone.names
	return {
		name = ns.MapName(zone.map),
		icon = "poi-town", -- as the addon's other zones that open on the map
		sub = "Up to skill " .. zone.best .. ": " .. (#names > 2 and ("%s, %s and %d more"):format(names[1], names[2], #names - 2) or table.concat(names, ", ")),
		right = tostring(zone.best),
		onClick = function()
			ns.FocusZone(zone.map)
		end,
	}
end
