-- Cooking: where the ingredients of your recipes come from. The recipes are the ones you know that
-- still raise your skill, by the game's own skill-up levels (SkillLineAbility, Data\Lookup.lua);
-- the ingredients are their materials, and where each is found: creatures that drop it, vendors
-- who sell it, and the waters and pools it is fished from.
local _, ns = ...

local COOKING = 185 -- the skill line
ns.COOKING = COOKING
local MAX_PLACES = 30 -- places of each source measured to find the closest
local GREY = 4

function ns.IsCooking(skill)
	return skill == COOKING
end

-- 1 orange, 2 yellow, 3 green, 4 grey; nil when the game gives the recipe no skill-ups.
local function Color(recipe, level)
	local colors = recipe.colors or {}
	if not colors[GREY] or colors[GREY] == 0 then
		return nil
	end
	for index = 2, GREY do
		if level < colors[index] then
			return index - 1
		end
	end
	return GREY
end

-- The recipes you know that still teach: { recipe, color }, the best first.
local function Teaching(level)
	local list = {}
	for _, recipe in ipairs(ns.CraftRecipes(COOKING)) do
		local color = ns.KnowsRecipe(recipe) and Color(recipe, level)
		if color and color < GREY then
			table.insert(list, { recipe = recipe, color = color })
		end
	end
	table.sort(list, function(a, b)
		if a.color ~= b.color then
			return a.color < b.color
		end
		return a.recipe.name < b.recipe.name
	end)
	return list
end

local function IsOn(map, maps)
	for _, wanted in ipairs(maps) do
		if map == wanted or ns.MapInArea(map, wanted) then
			return true
		end
	end
	return false
end

local function PlacesOn(places, maps)
	if not maps then
		return places
	end
	local found = {}
	for _, place in ipairs(places or {}) do
		if IsOn(place.map, maps) then
			table.insert(found, place)
		end
	end
	return found
end

-- Where an ingredient is found, on the maps given (nil: anywhere): { kind, entry, chance, sample, places }.
-- Creatures friendly to your side alone are left out: they are not yours to kill.
local function Sources(itemID, maps)
	local mine = UnitFactionGroup("player") == "Horde" and "H" or "A"
	local sources, all = {}, ns.Sources(itemID)
	for _, found in ipairs(all.creatures) do
		local creature = ns.Lore("creature", found[1])
		if creature and not creature.dungeon and creature.side ~= mine then
			local places = PlacesOn(creature.places, maps)
			if #places > 0 then
				table.insert(sources, { kind = "drop", entry = creature, chance = found[2], sample = found[3], places = places })
			end
		end
	end
	for _, found in ipairs(all.vendors) do
		local vendor = ns.Lore("creature", found[1])
		if vendor and ns.IsForMySide(vendor) then
			local places = PlacesOn(vendor.places, maps)
			if #places > 0 then
				table.insert(sources, { kind = "vendor", entry = vendor, places = places })
			end
		end
	end
	for _, found in ipairs(all.objects) do
		local object = ns.Lore("object", found[1])
		if object and object.craft == "fish" and not object.dungeon then
			local places = object.water and { { map = object.water, x = 0.5, y = 0.5 } } or object.places
			places = PlacesOn(places, maps)
			if #places > 0 then
				table.insert(sources, { kind = "fish", entry = object, chance = found[2], sample = found[3], places = places })
			end
		end
	end
	return sources
end

-- The best source to name: a vendor (sure), then the likeliest drop of an ordinary creature (a
-- rare or an elite is no place to farm), then fishing.
local ORDER = { vendor = 1, drop = 2, fish = 3 }
local function IsOrdinary(source)
	local creature = source.entry
	return source.kind ~= "drop" or not (creature.isRare or creature.isElite or creature.isBoss)
end

-- How much a source gives where you look: a drop's chance on each of the creatures there (one
-- creature of its kind, summoned for a quest, is no place to farm, rare or not).
local function Yield(source)
	if source.kind ~= "drop" then
		return source.chance or 0
	end
	local creature = source.entry -- its spawns, the share of them on the maps looked at
	local spawns = math.max(creature.count or 0, #creature.places) * #source.places / math.max(1, #creature.places)
	return (source.chance or 0) * spawns
end

local IsFarmable

local function Better(a, b)
	if IsFarmable(a) ~= IsFarmable(b) then
		return IsFarmable(a)
	elseif a.kind ~= b.kind then
		return ORDER[a.kind] < ORDER[b.kind]
	elseif IsOrdinary(a) ~= IsOrdinary(b) then
		return IsOrdinary(a)
	end
	return Yield(a) > Yield(b)
end

local function Best(sources)
	table.sort(sources, Better)
	return sources[1]
end

-- The ingredients of the recipes that still teach you, found on the maps (nil: anywhere), the best
-- recipe first: { entry (item), recipes, color, sources, best }.
function ns.CookIngredients(maps, search)
	local level, list, byItem = ns.SkillLevel(COOKING), {}, {}
	local teaching = Teaching(level)
	for _, teach in ipairs(teaching) do
		for _, reagent in ipairs(teach.recipe.reagents) do
			local itemID = reagent[1]
			local found = byItem[itemID]
			if found == nil then
				local entry = ns.LoreItem(itemID)
				local sources = entry and Sources(itemID, maps) or {}
				local best = #sources > 0 and Best(sources) -- farmable first
				if best and maps and not IsFarmable(best) then -- on a map: only what can be farmed there
					best = nil
				end
				found = best and { entry = entry, recipes = {}, color = teach.color, sources = sources, best = best } or false
				byItem[itemID] = found
				if found and (not search or search == "" or ns.Matches(search, entry.name)) then
					table.insert(list, found)
				end
			end
			if found then
				table.insert(found.recipes, teach.recipe)
			end
		end
	end
	return list, #teaching
end

-- One of many: a vendor, a water, or an ordinary creature of which there is more than one.
function IsFarmable(source)
	return source.kind ~= "drop" or IsOrdinary(source) and (source.entry.count or 0) > 1
end

-- The source to go to, and its map: in your own zone the best one there (the closest of equals,
-- such as vendors), else the closest anywhere; a creature of one of a kind only when nothing else
-- gives it.
local function Closest(ingredient)
	local here = C_Map.GetBestMapForUnit("player")
	local Distance = ns.DistanceFromPlayer()
	for _, onlyFarmable in ipairs({ true, false }) do
		local inZone, spots = {}, {}
		for _, source in ipairs(ingredient.sources) do
			if IsFarmable(source) or not onlyFarmable then
				for index = 1, math.min(#source.places, MAX_PLACES) do -- every source measured
					local place = source.places[index]
					local isHere = here and IsOn(place.map, { here })
					table.insert(isHere and inZone or spots, { source = source, place = place, far = Distance(place.map, place.x, place.y) })
				end
			end
		end
		if #inZone > 0 then
			table.sort(inZone, function(a, b)
				if Better(a.source, b.source) then
					return true
				elseif Better(b.source, a.source) then
					return false
				end
				return a.far < b.far
			end)
			return inZone[1].source, inZone[1].place.map
		end
		table.sort(spots, function(a, b)
			return a.far < b.far
		end)
		if spots[1] then
			return spots[1].source, spots[1].place.map
		end
	end
end

local COLOR_NAMES = { "orange", "yellow", "green" }

-- A row for an ingredient: where it comes from, and what it is for.
function ns.CookRow(ingredient, maps)
	local recipes = ingredient.recipes
	local best, map = Closest(ingredient)
	best = best or ingredient.best
	map = not maps and map or nil -- on a map, its name is the page's
	local row = ns.LoreEntry(ingredient.entry, COLOR_NAMES[ingredient.color])
	local from
	if best.kind == "vendor" then
		from = "Sold by " .. best.entry.name
	elseif best.kind == "drop" then
		from = ("%s, %s"):format(best.entry.name, ns.ChanceText(best.chance, best.sample))
	else
		from = "Fished: " .. best.entry.name
	end
	if map then
		from = ("%s in %s"):format(from, ns.MapName(map))
	end
	local title = recipes[1].name:gsub("^Recipe: ", "")
	row.sub = ("%s. For %s%s"):format(from, title, #recipes > 1 and (" and %d more"):format(#recipes - 1) or "")
	return row
end
