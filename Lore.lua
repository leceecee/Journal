-- Reads Data\Lookup.lua: items, creatures, chests and gathering nodes, recipes and factions.
-- A record is only taken apart when it is asked for. Lists of drops are searched as text.
local _, ns = ...

ns.QUALITY_NAMES = { [0] = "Poor", "Common", "Uncommon", "Rare", "Epic", "Legendary", "Artifact", "Heirloom" } -- the game's ITEM_QUALITY*_DESC
ns.KINDS_OF_LORE = { item = true, creature = true, object = true, recipe = true, faction = true }

-- Records taken apart, kept only while something still uses them: a search through thousands of
-- names would otherwise keep every one it touched for the whole session.
local cache = {}
for _, kind in ipairs({ "item", "creature", "object", "recipe", "faction" }) do
	cache[kind] = setmetatable({}, { __mode = "v" })
end

-- "a;;b" gives "a", "", "b"
local function Split(text, separator)
	local fields = {}
	for field in (text .. separator):gmatch("([^" .. separator .. "]*)" .. separator) do
		table.insert(fields, field)
	end
	return fields
end

-- "12:3.5*40x2,14:2,13" gives { { 12, 3.5, 40, 2 }, { 14, 2 }, { 13 } }. For loot that is the item, its
-- chance, how many corpses players counted in Forever (without it, a Classic estimate), and how many
-- come at a time.
local function Pairs(text)
	local list = {}
	for key, value, sample, amount in (text or ""):gmatch("(%d+):?([%d%.]*)%*?(%d*)x?([%d%.]*)") do
		table.insert(list, { tonumber(key), tonumber(value), tonumber(sample), tonumber(amount) })
	end
	return list
end

local function Numbers(text)
	local list = {}
	for number in (text or ""):gmatch("%d+") do
		table.insert(list, tonumber(number))
	end
	return list
end

-- "1422,54.3,35.5,.../1423,..." in the form the maps use.
-- "map,x,y,..." per map, or "map:spawns,x,y,...": the points are a sample, spawns how many there are.
-- Returns the places, and the spawns of each map when the data has them.
local function Places(text, name)
	local places, spawns = {}, nil
	for _, part in ipairs(text and text ~= "" and Split(text, "/") or {}) do
		local numbers = Split(part, ",")
		local map, count = numbers[1]:match("^(%d+):?(%d*)$")
		map = tonumber(map)
		if count ~= "" then
			spawns = spawns or {}
			spawns[map] = tonumber(count)
		end
		for index = 2, #numbers - 1, 2 do
			table.insert(places, { giver = name, map = map, x = tonumber(numbers[index]) / 100, y = tonumber(numbers[index + 1]) / 100 })
		end
	end
	return places, spawns
end

local function Number(text)
	return tonumber(text or "") or 0
end

local READ = {}

function READ.item(id, f)
	local low, high = (f[6] or ""):match("(%d+)-(%d+)")
	local faction, standing = (f[8] or ""):match("(%d+):(%d+)")
	local price, count = (f[7] or ""):match("(%d+):(%d+)") -- what vendors ask for how many
	return {
		quality = tonumber(f[2]), sell = Number(f[3]), level = Number(f[4]), needs = Number(f[5]),
		world = low and { tonumber(low), tonumber(high) }, price = price and tonumber(price) / tonumber(count), dust = tonumber(f[9]),
		standing = faction and { tonumber(faction), tonumber(standing) },
	}
end

function READ.creature(id, f)
	local rep = {}
	for faction, amount, highest in (f[9] or ""):gmatch("(%d+):(%-?%d+):(%d+)") do
		table.insert(rep, { faction = tonumber(faction), amount = tonumber(amount), highest = tonumber(highest) })
	end
	local spells = {}
	for spell, when, seconds in (f[11] or ""):gmatch("(%d+)(%a+)(%d*)") do
		table.insert(spells, { id = tonumber(spell), when = when, seconds = tonumber(seconds) })
	end
	local rank = f[4] or ""
	return {
		low = Number(f[2]), high = math.max(Number(f[2]), Number(f[3])), isElite = rank:find("e") ~= nil, isBoss = rank:find("b") ~= nil, isRare = rank:find("r") ~= nil,
		side = f[5] or "", dungeon = f[6] ~= "" and f[6] or nil, count = Number(f[7]), places = Places(f[8], f[1]), rep = rep,
		money = Number((f[10] or ""):match("^%d+")), spells = spells, event = f[12] ~= "" and f[12] or nil, returns = tonumber(f[13]),
		title = f[14] ~= "" and f[14] or nil, isTrainer = f[15] == "t", -- the game's line under the name: "Mage Trainer"
	}
end

function READ.object(id, f)
	local craft, skill = (f[2] or ""):match("(%a+):(%w*)") -- no number: the skill is not recorded
	local places, spawns = Places(f[5], f[1])
	return { craft = craft, skill = tonumber(skill), dungeon = f[3] ~= "" and f[3] or nil, count = Number(f[4]), places = places, spawns = spawns,
		water = tonumber(f[5]) } -- the map of open water, which is everywhere on it
end

-- learn below zero: the database's skill to learn contradicts the game's own yellow level, so it is
-- not known; its size is that yellow, the most it can be (kept for sorting, never shown).
function READ.recipe(id, f)
	local learn = Number(f[3])
	return {
		skill = Number(f[2]), learn = math.abs(learn), isLearnUnsure = learn < 0, colors = Numbers(f[4]), item = tonumber(f[5]), count = tonumber(f[6]) or 1,
		reagents = Pairs(f[7]), trainers = Pairs(f[8]), items = Numbers(f[9]), quests = Numbers(f[10]), isAutomatic = f[11] == "1",
	}
end

function READ.faction(id, f)
	local rewards = {}
	for standing, items in (f[4] or ""):gmatch("(%d+):([%d/]*)") do
		table.insert(rewards, { standing = tonumber(standing), items = Numbers(items) })
	end
	return { side = f[2] or "", group = f[3] or "", rewards = rewards }
end

local TABLES = { item = "ITEMS", creature = "CREATURES", object = "OBJECTS", recipe = "RECIPES", faction = "FACTIONS" }

local objectByName
-- The order of objects changes with every new database, so they are remembered by name.
local function ObjectID(name)
	if not objectByName then
		objectByName = {}
		for id, text in ipairs(ns.OBJECTS) do
			objectByName[text:match("^[^;]*")] = id
		end
	end
	return objectByName[name] or 0
end

-- kind: item, creature, object, recipe or faction. Returns nil for an unknown ID.
function ns.Lore(kind, id)
	if kind == "object" and type(id) == "string" then
		id = ObjectID(id)
	end
	local known = cache[kind][id]
	if known == nil then
		local text = ns[TABLES[kind]][id]
		known = false
		if text then
			local fields = Split(text, ";")
			known = READ[kind](id, fields)
			known.kind, known.id, known.key, known.name = kind, id, kind == "object" and fields[1] or id, fields[1]
		elseif kind == "faction" and ns.FactionName(id) then -- gives reputation, but has no rewards
			known = { kind = kind, id = id, key = id, name = ns.FactionName(id), side = "", group = "", rewards = {} }
		end
		cache[kind][id] = known
	end
	return known or nil
end

-- A faction's side: from the data, or else from its quests. When every quest that
-- raises it belongs to one side (Wildhammer Clan: Alliance), the faction does too.
local factionSides
function ns.FactionSide(factionID)
	if ns.FACTION_SIDES and ns.FACTION_SIDES[factionID] then -- the game client's own word
		return ns.FACTION_SIDES[factionID]
	end
	local faction = ns.Lore("faction", factionID)
	if faction and faction.side ~= "" then
		return ({ H = "Horde", A = "Alliance" })[faction.side] or faction.side
	end
	if not factionSides then
		factionSides = {}
		for questID, quest in pairs(ns.QUEST_MAP) do
			local rep, info = quest.rep, ns.QUEST_INFO[questID]
			local side = info and info[4]
			for index = 1, rep and #rep or 0, 2 do
				if rep[index + 1] > 0 then
					local seen = factionSides[rep[index]]
					factionSides[rep[index]] = (seen == nil or seen == side) and (side or false) or false
				end
			end
		end
	end
	return factionSides[factionID] or nil
end

-- Whether this character can raise the faction.
function ns.IsFactionForMe(factionID)
	local side = ns.FactionSide(factionID)
	return not side or side == UnitFactionGroup("player")
end

function ns.LoreItem(itemID)
	return ns.Lore("item", itemID)
end

function ns.LoreItemName(itemID)
	local item = ns.LoreItem(itemID)
	return item and item.name or ns.ItemName(itemID) -- nil while the game loads it
end

-- { { itemID, percent or nil }, ... }, most likely first.
function ns.Drops(entry)
	local drops = entry.kind == "creature" and ns.CREATURE_DROPS[entry.id] or entry.kind == "object" and ns.OBJECT_DROPS[entry.id]
	return Pairs(drops or "")
end

-- The same for skinning, for pickpocketing, and for what is inside an item.
function ns.SkinsOf(creatureID)
	return Pairs(ns.SKINS[creatureID])
end

function ns.PocketsOf(creatureID)
	return Pairs(ns.POCKETS[creatureID])
end

function ns.BoxOf(itemID)
	return Pairs(ns.BOXES[itemID])
end

-- { { itemID, stock or nil }, ... }: stock is how many a vendor has when they run out.
function ns.Sells(creatureID)
	return Pairs(ns.CREATURE_SELLS[creatureID])
end

-- One lucky corpse is no proof of a good chance: a chance to compare with others.
local FEW = 20
function ns.SureChance(chance, sample)
	return chance and (sample and sample < FEW and chance * sample / (sample + 30) or chance) or 0
end
function ns.IsCounted(sample)
	return sample ~= nil and sample >= FEW
end

-- What disenchanting gives: { name, low, high, gives = { { itemID, chance, "1-2" }, ... } }.
local function Dust(number)
	local f = Split(ns.DUST[number], ";")
	local gives = {}
	for id, chance, count in f[4]:gmatch("(%d+):([%d%.]+):([%d%-]+)") do
		table.insert(gives, { tonumber(id), tonumber(chance), (count:gsub("^(%d+)%-%1$", "%1")) })
	end
	return { number = number, name = f[1], low = tonumber(f[2]), high = tonumber(f[3]), gives = gives }
end

function ns.DustOf(item)
	return item.dust and ns.DUST[item.dust] and Dust(item.dust) or nil
end

-- The kinds of items that give this one when disenchanted: { { group, chance, count }, ... }
local function DustSources(itemID)
	local found = {}
	for number, text in pairs(ns.DUST) do
		if text:find("," .. itemID .. ":", 1, true) then
			local group = Dust(number)
			for _, give in ipairs(group.gives) do
				if give[1] == itemID then
					table.insert(found, { group, give[2], give[3] })
				end
			end
		end
	end
	table.sort(found, function(a, b)
		if a[2] ~= b[2] then
			return a[2] > b[2]
		end
		return a[1].name .. a[1].low < b[1].name .. b[1].low
	end)
	return found
end

-- The creatures whose loot disenchants into an item: { { creature ID, how many a kill gives on
-- average } }, the most first. From each drop's chance, the chance of disenchanting giving the
-- item, and how many it gives. Built once for each item asked about.
local dustFarms = {}
local dustGroupItems -- [disenchanting number] = { item IDs }
function ns.DustFarm(itemID)
	if dustFarms[itemID] then
		return dustFarms[itemID]
	end
	if not dustGroupItems then
		dustGroupItems = {}
		for id, text in pairs(ns.ITEMS) do
			local number = tonumber(text:match("^[^;]*;[^;]*;[^;]*;[^;]*;[^;]*;[^;]*;[^;]*;[^;]*;(%d+)") or "")
			if number then
				dustGroupItems[number] = dustGroupItems[number] or {}
				table.insert(dustGroupItems[number], id)
			end
		end
	end
	local yields = {} -- [item ID] = how many of the wanted item disenchanting one gives
	for _, source in ipairs(DustSources(itemID)) do
		local low, high = source[3]:match("^(%d+)%-?(%d*)$")
		local count = (tonumber(low) + (tonumber(high) or tonumber(low))) / 2
		for _, id in ipairs(dustGroupItems[source[1].number] or {}) do
			yields[id] = source[2] / 100 * count
		end
	end
	local found = {}
	for creatureID, list in pairs(next(yields) and ns.CREATURE_DROPS or {}) do
		local perKill = 0
		for id, chance in list:gmatch(",(%d+):([%d%.]+)") do
			local yield = yields[tonumber(id)]
			if yield then
				perKill = perKill + tonumber(chance) / 100 * yield
			end
		end
		if perKill > 0 then
			table.insert(found, { creatureID, perKill })
		end
	end
	table.sort(found, function(a, b)
		return a[2] > b[2] or a[2] == b[2] and a[1] < b[1]
	end)
	dustFarms[itemID] = found
	return found
end

local function ByChance(a, b)
	local first, second = a[2] and ns.SureChance(a[2], a[3]) or -1, b[2] and ns.SureChance(b[2], b[3]) or -1
	if first ~= second then
		return first > second
	end
	return a[1] < b[1]
end

-- IDs whose list holds the item: { { id, percent or nil, corpses or nil }, ... }, most likely first.
local function FindIn(lists, itemID)
	local found, plain = {}, "," .. itemID
	local pattern = plain .. ":?([%d%.]*)%*?(%d*)x?([%d%.]*),"
	for id, list in pairs(lists) do
		if list:find(plain, 1, true) then
			local chance, sample, amount = list:match(pattern)
			if chance then
				table.insert(found, { id, tonumber(chance), tonumber(sample), tonumber(amount) })
			end
		end
	end
	table.sort(found, ByChance)
	return found
end

local lastSources -- pages ask for the same item a few times
function ns.Sources(itemID)
	if not lastSources or lastSources.id ~= itemID then
		lastSources = {
			id = itemID,
			creatures = FindIn(ns.CREATURE_DROPS, itemID),
			objects = FindIn(ns.OBJECT_DROPS, itemID),
			vendors = FindIn(ns.CREATURE_SELLS, itemID),
			skins = FindIn(ns.SKINS, itemID),
			pockets = FindIn(ns.POCKETS, itemID),
			boxes = FindIn(ns.BOXES, itemID),
			dust = DustSources(itemID),
		}
	end
	return lastSources
end

-- Recipes by the item they make, use or are taught by.
local recipesBy
local function RecipesBy()
	if not recipesBy then
		recipesBy = { makes = {}, uses = {}, teaches = {} }
		local function Add(list, itemID, spellID)
			list[itemID] = list[itemID] or {}
			table.insert(list[itemID], spellID)
		end
		for spellID in pairs(ns.RECIPES) do
			local recipe = ns.Lore("recipe", spellID)
			if recipe.item then
				Add(recipesBy.makes, recipe.item, spellID)
			end
			for _, reagent in ipairs(recipe.reagents) do
				Add(recipesBy.uses, reagent[1], spellID)
			end
			for _, itemID in ipairs(recipe.items) do
				Add(recipesBy.teaches, itemID, spellID)
			end
		end
		for _, lists in pairs(recipesBy) do
			for _, list in pairs(lists) do
				table.sort(list)
			end
		end
	end
	return recipesBy
end

-- how: "makes", "uses" or "teaches"
function ns.RecipesFor(how, itemID)
	return RecipesBy()[how][itemID] or {}
end

-- Cost of the materials, and what the result is worth. Either is nil when a price is missing.
-- Returns the cost of the materials and what the result sells for, each nil when no price is known.
-- Whether you can buy an item from a vendor as often as you like: one who always has it (no limited
-- stock), serves your side and asks no standing you lack. Kept until your standings change.
local buyable = {}
local standings = CreateFrame("Frame")
standings:RegisterEvent("UPDATE_FACTION")
standings:SetScript("OnEvent", function()
	buyable = {}
end)
function ns.CanBuyFromVendor(itemID)
	local key = (UnitFactionGroup("player") or "") .. itemID
	if buyable[key] == nil then
		buyable[key] = false
		for _, source in ipairs(ns.Sources(itemID).vendors) do
			local vendor = not source[2] and ns.Lore("creature", source[1])
			if vendor and ns.IsForMySide(vendor) and not ns.StandingNeed(vendor) then
				buyable[key] = true
				break
			end
		end
	end
	return buyable[key]
end

-- What one of a material costs: the auction's price, or a vendor's when you can buy it from one and
-- it is lower. Profit and service quotes both use it, so they agree.
function ns.MaterialPrice(itemID)
	local auction = ns.PriceInfo(itemID).price
	local item = ns.LoreItem(itemID)
	local vendor = item and item.price and ns.CanBuyFromVendor(itemID) and item.price -- what a vendor asks for one
	return auction and vendor and math.min(auction, vendor) or auction or vendor
end

function ns.RecipeMoney(recipe)
	local cost = 0
	for _, reagent in ipairs(recipe.reagents) do
		local price = ns.MaterialPrice(reagent[1])
		if not price then
			cost = nil
			break
		end
		cost = cost + price * reagent[2]
	end
	local worth = recipe.item and ns.PriceInfo(recipe.item).price and ns.Value(recipe.item) * recipe.count or nil
	return cost, worth and worth > 0 and worth or nil
end

local ENCHANTING = 333

-- What disenchanting one of an item gives on average, from its dust table and prices.
-- Only for an enchanter; nil when nothing is known.
function ns.DisenchantValue(itemID)
	local item = ns.SkillLevel(ENCHANTING) > 0 and ns.LoreItem(itemID)
	local dust = item and ns.DustOf(item)
	if not dust then
		return nil
	end
	local value = 0
	for _, give in ipairs(dust.gives) do
		local low, high = tostring(give[3]):match("^(%d+)%-?(%d*)$")
		local count = low and (tonumber(low) + tonumber(high ~= "" and high or low)) / 2 or 1
		value = value + give[2] / 100 * count * (ns.Value(give[1]) or 0)
	end
	return value > 0 and math.floor(value) or nil
end

local worth = {} -- [creature] = copper
-- What an average kill is worth: the coins, and the drops with a known chance.
function ns.KillValue(entry)
	local value = worth[entry]
	if not value then
		value = entry.money or 0
		for _, drop in ipairs(ns.Drops(entry)) do
			value = value + ns.SureChance(drop[2], drop[3]) / 100 * (drop[4] or 1) * ns.Value(drop[1])
		end
		worth[entry] = value
	end
	return value
end

-- Call when prices may have changed.
function ns.ForgetWorth()
	wipe(worth)
	ns.ForgetPrices()
end

-- IDs of creatures or objects on a map. Dungeon creatures are placed at the entrance.
function ns.LoreOnMap(kind, mapID)
	local ids = {}
	local onMap = "[;/]" .. mapID .. ",%d"
	for id, text in pairs(ns[TABLES[kind]]) do
		if text:find(onMap) then
			table.insert(ids, id)
		end
	end
	return ids
end

-- Quests by the name of a person or creature: the quests they start or finish, and those that need them.
-- How many creatures carry each name: a shared name (guards, the same mob in several zones) needs
-- the place as well to tell which quests are whose.
local nameCounts
local function SharesName(name)
	if not nameCounts then
		nameCounts = {}
		for _, row in pairs(ns.CREATURES) do
			local own = row:match("^([^;]*)")
			nameCounts[own] = (nameCounts[own] or 0) + 1
		end
	end
	return (nameCounts[name] or 0) > 1
end

-- Whether a quest giver or target ({ name, map, x, y, ... } in percent) is this creature: by name,
-- and when the name is shared, by one of its places lying on one of the creature's spawns.
local NEAR = 3 -- percent of the map
local function IsThisCreature(entry, creature)
	if entry[1] ~= creature.name then
		return false
	end
	if not SharesName(creature.name) or #creature.places == 0 then
		return true
	end
	for offset = 2, #entry, 3 do
		for _, place in ipairs(creature.places) do
			if place.map == entry[offset] and math.abs(place.x * 100 - entry[offset + 1]) <= NEAR and math.abs(place.y * 100 - entry[offset + 2]) <= NEAR then
				return true
			end
		end
	end
	return false
end

-- creature: its lore (name and places); a bare name is still taken, matched by name alone.
function ns.QuestsWith(creature)
	if type(creature) == "string" then
		creature = { name = creature, places = {} }
	end
	local given, needed, neededDrops = {}, {}, {}
	local starts, aims = {}, {}
	for index, giver in pairs(ns.QUEST_STARTERS) do
		starts[index] = IsThisCreature(giver, creature) or nil
	end
	for index, target in pairs(ns.QUEST_TARGETS) do
		aims[index] = IsThisCreature(target, creature) or nil
	end
	local function Has(list, wanted, first)
		for index = first, #(list or {}) do
			if wanted[list[index]] then
				return true
			end
		end
		return false
	end
	for questID, quest in pairs(ns.QUEST_MAP) do
		if ns.IsEligible(questID) then
			if next(starts) and (Has(quest.at, starts, 1) or Has(quest.to, starts, 1)) then
				table.insert(given, questID)
			end
			-- A goal with an item needs what the creature drops; without one, the creature itself.
			for _, goal in ipairs(next(aims) and quest.goals or {}) do
				if Has(goal, aims, 2) then
					table.insert(goal[1] > 0 and neededDrops or needed, questID)
					break
				end
			end
		end
	end
	return given, needed, neededDrops
end

-- Quests that reward an item, and quests that need it.
function ns.QuestsForItem(itemID)
	local rewarded, needed = {}, {}
	for questID, quest in pairs(ns.QUEST_MAP) do
		if ns.IsEligible(questID) then
			for _, reward in ipairs(quest.reward or {}) do
				if reward == itemID then
					table.insert(rewarded, questID)
				end
			end
			for _, goal in ipairs(quest.goals or {}) do
				if goal[1] == itemID then
					table.insert(needed, questID)
					break
				end
			end
		end
	end
	return rewarded, needed
end

-- Search

local names -- [kind] = { { id, lower case name }, ... }
local function Names(kind)
	names = names or {}
	if not names[kind] then
		local list = {}
		for id, text in pairs(ns[TABLES[kind]]) do
			local searched = text:match("^[^;]*")
			if kind == "creature" then -- its title and what it does are searched too: "mage trainer"
				local fields = { strsplit(";", text) }
				searched = searched .. " " .. (fields[14] or "") .. (fields[15] == "t" and " trainer" or "")
			end
			table.insert(list, { id, searched:lower() })
		end
		table.sort(list, function(a, b) -- by ID: of two with one name, the same one always comes first
			return a[1] < b[1]
		end)
		names[kind] = list
	end
	return names[kind]
end

-- Typo help. Every word in the names of things, so a misspelt word can be put right.
local dictionary
local function Dictionary()
	if not dictionary then
		local seen = {}
		dictionary = {}
		for kind in pairs(TABLES) do
			for _, candidate in ipairs(Names(kind)) do
				for word in candidate[2]:gmatch("[^%s%p]+") do
					if #word > 2 and not seen[word] then
						seen[word] = true
						table.insert(dictionary, word)
					end
				end
			end
		end
	end
	return dictionary
end

-- Letters to change, add, remove or swap to turn a into b, or limit + 1 when it is more.
local function Distance(a, b, limit)
	if math.abs(#a - #b) > limit then
		return limit + 1
	end
	local before, row = nil, {}
	for j = 0, #b do
		row[j] = j
	end
	for i = 1, #a do
		local current, best = { [0] = i }, i
		for j = 1, #b do
			local cost = a:byte(i) == b:byte(j) and 0 or 1
			local value = math.min(row[j] + 1, current[j - 1] + 1, row[j - 1] + cost)
			if before and i > 1 and j > 1 and a:byte(i) == b:byte(j - 1) and a:byte(i - 1) == b:byte(j) then
				value = math.min(value, before[j - 2] + 1)
			end
			current[j] = value
			best = math.min(best, value)
		end
		if best > limit then
			return limit + 1
		end
		before, row = row, current
	end
	return row[#b]
end

-- The search with its misspelt words put right, or nil when nothing needs or can be changed.
function ns.SuggestSearch(text)
	local words, changed = {}, false
	for word in text:lower():gmatch("%S+") do
		local isKnown = false
		for _, known in ipairs(Dictionary()) do
			if known:find(word, 1, true) then
				isKnown = true
				break
			end
		end
		if not isKnown then
			local limit, best, bestDistance = #word >= 6 and 2 or 1, nil, math.huge
			for _, known in ipairs(Dictionary()) do
				local distance = Distance(word, known, limit)
				if distance < bestDistance or (distance == bestDistance and best and known < best) then
					best, bestDistance = known, distance
				end
			end
			if not best or bestDistance > limit then
				return nil
			end
			word, changed = best, true
		end
		table.insert(words, word)
	end
	return changed and table.concat(words, " ") or nil
end

-- The IDs of every item with this name, lowest first (328 names are shared: Insignia of the Horde).
local named
function ns.ItemsNamed(name)
	if not named then
		named = {}
		for _, candidate in ipairs(Names("item")) do
			named[candidate[2]] = named[candidate[2]] or {}
			table.insert(named[candidate[2]], candidate[1])
		end
	end
	return named[tostring(name):lower()] or {}
end

function ns.ItemByName(name)
	name = tostring(name):lower()
	for _, candidate in ipairs(Names("item")) do
		if candidate[2] == name then
			return ns.LoreItem(candidate[1])
		end
	end
end

-- Every entry of a kind with the words in its name, in no order. All words have to match.
function ns.SearchLore(kind, search)
	local found, words = {}, {}
	for word in search:gmatch("%S+") do
		table.insert(words, word)
	end
	for _, candidate in ipairs(Names(kind)) do
		local isMatch = #words > 0
		for _, word in ipairs(words) do
			isMatch = isMatch and candidate[2]:find(word, 1, true) ~= nil
		end
		if isMatch then
			table.insert(found, candidate[1])
		end
	end
	return found
end
