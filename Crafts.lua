-- Recipes of the player's professions: which ones are missing, where each can be learned,
-- and what the tracked ones still need.
local _, ns = ...

local MAX_DROPPERS = 5
local MIN_ZONE_CHANCE = 0.5 -- rarer drops do not make a zone a place to look for a recipe

local EASE = { auto = 1, trainer = 2, vendor = 3, quest = 4, object = 5, drop = 6, world = 7, unknown = 8 }

function ns.KnowsRecipe(recipe)
	return C_SpellBook.IsSpellKnown(recipe.id)
end

local byCraft -- [skill] = recipes
function ns.CraftRecipes(skill)
	if not byCraft then
		byCraft = {}
		for id in pairs(ns.RECIPES) do
			local recipe = ns.Lore("recipe", id)
			byCraft[recipe.skill] = byCraft[recipe.skill] or {}
			table.insert(byCraft[recipe.skill], recipe)
		end
	end
	return byCraft[skill] or {}
end

-- The player's professions that have recipes.
function ns.MyCrafts()
	local crafts = {}
	for _, trade in ipairs(ns.MyTrades()) do
		if #ns.CraftRecipes(trade.skill) > 0 then
			table.insert(crafts, trade)
		end
	end
	return crafts
end

function ns.MissingRecipes(skill)
	local missing = {}
	for _, recipe in ipairs(ns.CraftRecipes(skill)) do
		if not ns.KnowsRecipe(recipe) then
			table.insert(missing, recipe)
		end
	end
	return missing
end

local function AddWay(ways, kind, text, entry, places, chance, sample)
	table.insert(ways, { kind = kind, ease = EASE[kind], text = text, entry = entry, places = places or (entry and entry.places) or {}, chance = chance or 0, sample = sample })
end

local function Often(chance, sample)
	return chance and ": " .. ns.ChanceText(chance, sample) or ""
end

-- [item] = { quests that reward it }, built once: recipe items handed out by quests.
local rewardedBy
local function QuestsRewarding(itemID)
	if not rewardedBy then
		rewardedBy = {}
		for questID, quest in pairs(ns.QUEST_MAP) do
			for _, reward in ipairs(quest.reward or {}) do
				rewardedBy[reward] = rewardedBy[reward] or {}
				table.insert(rewardedBy[reward], questID)
			end
		end
	end
	return rewardedBy[itemID] or {}
end

local function AddItemWays(ways, itemID)
	local item = ns.Lore("item", itemID)
	local drops = 0
	for _, questID in ipairs(QuestsRewarding(itemID)) do
		if ns.IsEligible(questID) then
			AddWay(ways, "quest", "Quest reward: " .. ns.QuestTitle(questID), nil, ns.QuestPlaces(questID))
		end
	end
	if item and item.world then
		AddWay(ways, "world", ("World drop, creatures level %d-%d"):format(item.world[1], item.world[2]))
	end
	for kind, id, chance, sample in (ns.RECIPE_SOURCES[itemID] or ""):gmatch("([cvo])(%d+):?([%d%.]*)%*?(%d*)") do
		id, chance, sample = tonumber(id), tonumber(chance), tonumber(sample)
		local entry = ns.Lore(kind == "o" and "object" or "creature", id)
		if entry and kind == "v" and ns.IsForMySide(entry) then
			local standing = item and item.standing -- the vendor sells it only at this standing
			local needs = standing and (" (needs %s with %s)"):format(_G["FACTION_STANDING_LABEL" .. (standing[2] + 1)] or "more reputation", ns.FactionName(standing[1]) or "a faction") or ""
			AddWay(ways, "vendor", ("Sold by %s%s, @"):format(entry.name, needs), entry)
			local faction = standing and C_Reputation.GetFactionDataByID(standing[1])
			if standing and not (faction and faction.reaction and faction.reaction >= standing[2] + 1) then
				ways[#ways].ease = EASE.world + 0.5 -- out of reach until the standing is earned: after drops, before the unknown
			end
		elseif entry and kind == "o" then
			AddWay(ways, "object", ("In %s, @%s"):format(entry.name, Often(chance, sample)), entry, nil, chance, sample)
		elseif entry and kind == "c" and not (item and item.world) and drops < MAX_DROPPERS then
			drops = drops + 1
			AddWay(ways, "drop", ("Dropped by %s, @%s"):format(entry.name, Often(chance, sample)), entry, nil, chance, sample)
		end
	end
end

-- A way in words. It names the place on the given map when the source is there too.
function ns.WayText(way, mapID)
	return (way.text:gsub("@", function()
		if way.entry.dungeon then
			return way.entry.dungeon
		end
		for _, place in ipairs(way.places) do
			if place.map == mapID then
				return ns.MapName(mapID)
			end
		end
		return way.places[1] and ns.MapName(way.places[1].map) or "place unknown"
	end))
end

local known = {} -- [recipe] = its ways
function ns.ForgetRecipeWays()
	known = {}
end
-- Every way to learn a recipe, the easiest first:
-- { kind, text (see WayText), entry (creature or object), places, chance }.
function ns.RecipeWays(recipe)
	if known[recipe] then
		return known[recipe]
	end
	local ways = {}
	if recipe.isAutomatic then
		AddWay(ways, "auto", "Comes with your skill")
	end
	local listed = {}
	for _, trainer in ipairs(recipe.trainers) do
		local creature = ns.Lore("creature", trainer[1])
		if creature and ns.IsForMySide(creature) then
			listed[trainer[1]] = true
			AddWay(ways, "trainer", ("Trainer %s, @"):format(creature.name), creature)
		end
	end
	-- What trainers' windows showed (Trainers.lua): the live game outranks the data, skill too.
	for _, seen in ipairs(ns.SeenTrainers(recipe)) do
		if not listed[seen.npcID] then
			AddWay(ways, "trainer", ("Trainer %s, @"):format(seen.entry.name), seen.entry)
		end
		if seen.rank > 0 then
			recipe.learn, recipe.isLearnUnsure = seen.rank, false
		end
	end
	for _, questID in ipairs(recipe.quests) do
		if ns.IsEligible(questID) then
			AddWay(ways, "quest", "Quest: " .. ns.QuestTitle(questID), nil, ns.QuestPlaces(questID))
		end
	end
	for _, itemID in ipairs(recipe.items) do
		AddItemWays(ways, itemID)
	end
	if #ways == 0 then
		AddWay(ways, "unknown", "Nobody has recorded where to learn this")
	end
	table.sort(ways, function(a, b)
		if a.ease ~= b.ease then
			return a.ease < b.ease
		elseif a.chance ~= b.chance then
			return a.chance > b.chance
		end
		return a.text < b.text
	end)
	known[recipe] = ways
	return ways
end

-- The easiest way to learn a recipe on a map, or anywhere without one.
function ns.BestWay(recipe, mapID)
	for _, way in ipairs(ns.RecipeWays(recipe)) do
		if not mapID then
			return way
		end
		for _, place in ipairs(way.places) do
			if place.map == mapID and (way.kind ~= "drop" or way.chance >= MIN_ZONE_CHANCE) then
				return way
			end
		end
	end
end

-- Missing recipes that can be found on a map: { { recipe, way }, ... }, by skill.
-- Trainers only count for what the player could learn there today.
function ns.RecipesOnMap(mapID)
	local found = {}
	for _, craft in ipairs(mapID and ns.MyCrafts() or {}) do
		for _, recipe in ipairs(ns.MissingRecipes(craft.skill)) do
			local way = ns.BestWay(recipe, mapID)
			if way and way.kind ~= "trainer" or way and recipe.learn <= craft.level then
				table.insert(found, { recipe = recipe, way = way })
			end
		end
	end
	table.sort(found, function(a, b)
		if a.recipe.learn ~= b.recipe.learn then
			return a.recipe.learn < b.recipe.learn
		end
		return a.recipe.id < b.recipe.id
	end)
	return found
end

-- Where the missing recipes of a profession are, for what the player has the skill for:
-- { { name, map, count }, ... }, the zones with the most first.
function ns.RecipeZones(skill)
	local zones, byMap = {}, {}
	local level = ns.SkillLevel(skill)
	for _, recipe in ipairs(ns.MissingRecipes(skill)) do
		local seen = {}
		for _, way in ipairs(recipe.learn <= level and ns.RecipeWays(recipe) or {}) do
			for _, place in ipairs((way.kind ~= "drop" or way.chance >= MIN_ZONE_CHANCE) and way.places or {}) do
				if not seen[place.map] then
					seen[place.map] = true
					if not byMap[place.map] then
						byMap[place.map] = { name = ns.MapName(place.map), map = place.map, count = 0 }
						table.insert(zones, byMap[place.map])
					end
					byMap[place.map].count = byMap[place.map].count + 1
				end
			end
		end
	end
	table.sort(zones, function(a, b)
		if a.count ~= b.count then
			return a.count > b.count
		end
		return a.name < b.name
	end)
	return zones
end

function ns.TrackedRecipes()
	local recipes = {}
	for _, entry in ipairs(ns.PinnedLore()) do
		if entry.kind == "recipe" then
			table.insert(recipes, entry)
		end
	end
	return recipes
end

-- A recipe this character knows that makes the item, if any.
local function KnownMaker(itemID)
	for _, spellID in ipairs(ns.RecipesFor("makes", itemID)) do
		local recipe = ns.Lore("recipe", spellID)
		if recipe and ns.KnowsRecipe(recipe) and #recipe.reagents > 0 then
			return recipe
		end
	end
end

-- A craft someone asked for, made once with your own materials: what you have in your bags, what
-- you are short, and what the materials cost (auction or vendor, the lower) with your share on top (the
-- price to ask when they bring nothing). { lines = { { id, need, have, cost } }, short = n,
-- cost = copper or nil when a price is not known, unpriced = { itemIDs } }.
-- serviceKey: the craft, for its markup (Services page, 20% until changed).
function ns.CraftMats(recipe, serviceKey)
	local mats = { lines = {}, short = 0, unpriced = {} }
	local total = 0
	for _, reagent in ipairs(recipe and recipe.reagents or {}) do
		local itemID, need = reagent[1], reagent[2]
		local have = C_Item.GetItemCount(itemID) -- the bags: what can go into a trade
		local price = ns.MaterialPrice(itemID)
		table.insert(mats.lines, { id = itemID, need = need, have = have, cost = price and price * need })
		if have < need then
			mats.short = mats.short + 1
		end
		if price then
			total = total + price * need
		else
			table.insert(mats.unpriced, itemID)
		end
	end
	if #mats.lines > 0 and #mats.unpriced == 0 then
		mats.markup = ns.ServiceMarkup(serviceKey)
		mats.cost = total * (1 + mats.markup / 100)
	end
	return mats
end

-- How a recipe looks at a skill: "Grey for you: no more skill-ups".
local COLOR_WORDS = {
	"Orange for you: a skill-up every time",
	"Yellow for you: usually a skill-up",
	"Green for you: sometimes a skill-up",
	"Grey for you: no more skill-ups",
}
function ns.ColorText(recipe, skill)
	local colors = recipe.colors or {}
	if not colors[4] or colors[4] == 0 then
		return nil
	end
	for index = 2, 4 do
		if skill < colors[index] then
			return COLOR_WORDS[index - 1]
		end
	end
	return COLOR_WORDS[4]
end

-- What some recipes need, made once each: { { id, need, have, missing, maker, isPart }, ... }.
-- What is in the bags and bank counts first. A missing material this character can make is
-- broken down into its own materials (isPart), so the list ends in what has to be gathered.
-- The missing ones come first.
function ns.Needs(recipes)
	local list, byID = {}, {}
	local function Need(itemID, count, isPart, depth)
		local line = byID[itemID]
		if not line then
			line = { id = itemID, need = 0, have = C_Item.GetItemCount(itemID, true), missing = 0, isPart = isPart }
			byID[itemID] = line
			table.insert(list, line)
		end
		line.isPart = line.isPart and isPart
		local before = line.missing
		line.need = line.need + count
		line.missing = math.max(0, line.need - line.have)
		local short = line.missing - before
		local maker = short > 0 and depth < 3 and KnownMaker(itemID)
		if maker then
			line.maker = maker
			local times = math.ceil(short / math.max(1, maker.count))
			for _, reagent in ipairs(maker.reagents) do
				Need(reagent[1], reagent[2] * times, true, depth + 1)
			end
		end
	end
	for _, recipe in ipairs(recipes) do
		local times = ns.PlanTimes(recipe)
		for _, reagent in ipairs(recipe.reagents) do
			Need(reagent[1], reagent[2] * times, false, 0)
		end
	end
	table.sort(list, function(a, b)
		local aOpen, bOpen = a.missing > 0 and not a.maker, b.missing > 0 and not b.maker
		if aOpen ~= bOpen then
			return aOpen
		end
		return a.id < b.id
	end)
	return list
end

-- Materials of all tracked recipes, see Needs.
function ns.ShoppingList()
	return ns.Needs(ns.TrackedRecipes())
end
