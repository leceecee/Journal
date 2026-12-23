-- The Lookup pages: everything known about one item, creature, chest, recipe or faction.
-- A page is { main, more, spots }: the facts, what else is worth knowing, and places for the map.
local _, ns = ...

local MAX_ROWS = 8 -- longer lists end in a row that shows the rest
local MAX_NEAR = 5
local MORE_STEP = 25 -- rows added by each "Show more"
local MIN_LIST_CHANCE = 0.05 -- rarer drops are left out of a creature's list unless they are worth something
local MAX_ABOVE = 2 -- levels above yours that are still fine to farm
local GOOD_SHARE = 0.4 -- of the best chance, to count as a source for farming
local ELITE_SHARE = 0.4 -- an elite takes longer to kill
local MIN_FARM = 1 -- percent; nobody farms for less
local CROWD, MIN_CROWD = 40, 5 -- creatures that keep you busy without waiting, and that make a spot at all
local DUST_ICON = "Interface\\Icons\\Spell_Holy_RemoveCurse"
local CRAFT_ICON = "Interface\\Icons\\INV_Misc_Note_05"
local ICONS = { creature = "VignetteKill", object = "VignetteLoot", faction = "questlog-questtypeicon-story" }

ns.LORE_ICONS = ICONS

-- A picture for each faction, from the game's own icons: the people of a city, the banner of a
-- side, or what the faction is known for. All of them checked in the client.
local FACTION_ICONS = {
	[21] = "INV_Misc_Coin_02", [369] = "INV_Misc_Coin_02", [470] = "INV_Misc_Coin_02", [577] = "INV_Misc_Coin_02", [169] = "INV_Misc_Coin_02",
	[47] = "INV_Misc_Head_Dwarf_01", [471] = "INV_Misc_Head_Dwarf_02", [54] = "INV_Misc_Head_Gnome_01", [72] = "INV_Misc_Head_Human_01",
	[69] = "INV_Misc_Head_Elf_02", [76] = "INV_Misc_Head_Orc_01", [81] = "INV_Misc_Head_Tauren_01", [68] = "INV_Misc_Head_Undead_01",
	[530] = "INV_Misc_Head_Troll_01", [2798] = "INV_Misc_Head_Troll_01", [2799] = "INV_Misc_Head_Human_02",
	[67] = "INV_BannerPVP_01", [892] = "INV_BannerPVP_01", [510] = "INV_BannerPVP_01", [889] = "INV_BannerPVP_01",
	[469] = "INV_BannerPVP_02", [891] = "INV_BannerPVP_02", [509] = "INV_BannerPVP_02", [890] = "INV_BannerPVP_02",
	[729] = "INV_Jewelry_FrostwolfTrinket_05", [730] = "INV_Jewelry_StormPikeTrinket_05",
	[59] = "INV_Ingot_Thorium", [70] = "Ability_Rogue_Disguise", [87] = "INV_Misc_Bandana_03", [92] = "INV_Misc_Horn_01", [93] = "INV_Misc_Horn_01",
	[270] = "INV_Misc_Idol_03", [349] = "Ability_Stealth", [529] = "Spell_Holy_HolyBolt", [576] = "INV_Misc_Pelt_Bear_01",
	[589] = "Ability_Mount_WhiteTiger", [609] = "Spell_Nature_Regeneration", [809] = "INV_Misc_Book_06", [909] = "INV_Misc_Ticket_Darkmoon_01",
	[910] = "INV_Misc_Head_Dragon_Bronze", [630] = "Ability_Mount_Raptor", [2586] = "INV_Crate_01", [2587] = "INV_Crate_02",
	[2740] = "Spell_Holy_MagicalSentry", [2747] = "INV_Misc_Pelt_Bear_02", [2758] = "Ability_Druid_CatForm", [2765] = "Spell_Nature_Tranquility",
	[2778] = "Spell_Nature_Cyclone", [2779] = "Spell_Holy_Restoration", [2782] = "INV_Stone_15", [2787] = "Spell_Nature_StoneSkinTotem",
	[2819] = "Ability_EyeOfTheOwl", [2826] = "Ability_Mount_RidingHorse", [2827] = "INV_Misc_Bomb_02",
}
function ns.FactionIcon(factionID)
	local icon = FACTION_ICONS[factionID]
	return icon and "Interface\\Icons\\" .. icon or nil
end

-- The dungeon finder's picture of a dungeon; Forever's own dungeons have none.
local DUNGEON_PICTURES = {
	["Ragefire Chasm"] = "RagefireChasm", ["Wailing Caverns"] = "WailingCaverns", ["The Deadmines"] = "Deadmines",
	["Shadowfang Keep"] = "ShadowfangKeep", ["Blackfathom Deeps"] = "BlackfathomDeeps", ["The Stockade"] = "StormwindStockades",
	["Gnomeregan"] = "Gnomeregan", ["Razorfen Kraul"] = "RazorfenKraul", ["Razorfen Downs"] = "RazorfenDowns", ["Uldaman"] = "Uldaman",
	["Zul'Farrak"] = "ZulFarak", ["Maraudon"] = "Maraudon", ["The Temple of Atal'Hakkar"] = "SunkenTemple", ["Blackrock Depths"] = "BlackrockDepths",
	["Scholomance"] = "Scholomance", ["Stratholme"] = "Stratholme", ["Naxxramas"] = "Naxxramas", ["Onyxia's Lair"] = "OnyxiaEncounter",
	["Ruins of Ahn'Qiraj"] = "AQRuins", ["Temple of Ahn'Qiraj"] = "AQTemple", ["Zul'Gurub"] = "ZulGurub", ["Molten Core"] = "MoltenCore",
	["Blackwing Lair"] = "BlackwingLair",
}
-- { texture, glow } (its picture, shown round over the game's dungeon swirl) or { atlas } (the
-- swirl alone, for Forever's own dungeons) for a dungeon by name.
function ns.DungeonIcon(name, isRaid)
	local picture = DUNGEON_PICTURES[name] or DUNGEON_PICTURES[name:match("^(.-):") or ""]
	if name:find("^Blackrock Spire") then
		picture = "BlackrockSpire"
	elseif name:find("^Dire Maul") then
		picture = "DireMaul"
	elseif name:find("^Scarlet Monastery") then
		picture = "ScarletMonastery"
	end
	if picture then
		return { texture = "Interface\\LFGFrame\\LFGIcon-" .. picture, glow = isRaid and "Raid" or "Dungeon" }
	end
	return { atlas = isRaid and "Raid" or "Dungeon" }
end

local expanded = {} -- [list key] = true when the player opened the rest of a list

local function Add(entries, entry)
	table.insert(entries, entry)
end

-- Friendly vendors for the player's side. No side in the data is a faction's own (Timbermaw: they
-- have a reputation), one the data has no reaction for, or a hostile mob: one that drops money and
-- has no reputation is a mob (Moonrage Tailor), never a dealer.
local function IsForMySide(creature)
	local side = UnitFactionGroup("player") == "Horde" and "H" or "A"
	if creature.side == "" then
		return not ((creature.money or 0) > 0 and #(creature.rep or {}) == 0)
	end
	return creature.side:find(side, 1, true) ~= nil
end
ns.IsForMySide = IsForMySide

-- Links

local function ItemTooltip(itemID, lines)
	return function(link)
		ns.ItemTooltipOwner(link)
		GameTooltip:SetItemByID(itemID)
		for _, line in ipairs(lines or ns.PriceLines(itemID)) do
			GameTooltip:AddLine(line, 1, 0.82, 0)
		end
		GameTooltip:Show()
	end
end

local function LevelText(entry)
	if entry.low == 0 then
		return "Level unknown"
	end
	return entry.low == entry.high and "Level " .. entry.low or ("Level %d-%d"):format(entry.low, entry.high)
end

local function RankText(entry)
	return entry.isBoss and "boss" or (entry.isRare and entry.isElite and "rare elite") or (entry.isRare and "rare") or (entry.isElite and "elite") or nil
end

-- "Western Plaguelands" or "Scholomance"
local function PlaceText(entry)
	if entry.dungeon then
		return entry.dungeon
	end
	if entry.water then
		return ns.MapName(entry.water)
	end
	local current = C_Map.GetBestMapForUnit("player")
	local maps, seen = {}, {} -- one spot of each map, to find the closest
	for _, place in ipairs(entry.places) do
		if place.map == current then
			return ns.MapName(current)
		elseif not seen[place.map] then
			seen[place.map] = true
			table.insert(maps, place)
		end
	end
	local nearest = ns.NearestFirst(maps, function(place, Distance)
		return Distance(place.map, place.x, place.y)
	end)[1]
	return nearest and ns.MapName(nearest.map) or "Place unknown"
end

-- The continent a map lies on, or the map itself.
local function ContinentOf(mapID)
	local info = mapID and C_Map.GetMapInfo(mapID)
	for _ = 1, 5 do
		if not info or info.mapType <= 2 or not info.parentMapID or info.parentMapID == 0 then
			break
		end
		info = C_Map.GetMapInfo(info.parentMapID)
	end
	return info and info.mapID
end
ns.ContinentOf = ContinentOf

-- Sources nearest the player first, by the closest place each stands; the rest in their order.
local function NearFirst(sources)
	return ns.NearestFirst(sources or {}, function(source, Distance)
		local entry = ns.Lore("creature", source[1])
		local best = math.huge
		for _, place in ipairs(entry and entry.places or {}) do
			best = math.min(best, Distance(place.map, place.x, place.y))
		end
		return best
	end)
end

-- The places of an entry per map: { { map, places }, ... }
local MAX_MEASURED = 20 -- places of a map measured to find how far it is

-- One group of places for each map: your own map first, then the closest (its nearest place).
local function PlacesByMap(entry)
	local groups, byMap = {}, {}
	for _, place in ipairs(entry.places) do
		local group = byMap[place.map]
		if not group then
			group = { map = place.map, places = {} }
			byMap[place.map] = group
			table.insert(groups, group)
		end
		table.insert(group.places, place)
	end
	if #groups < 2 then
		return groups
	end
	local here = C_Map.GetBestMapForUnit("player")
	return ns.NearestFirst(groups, function(group, Distance)
		if here and (group.map == here or ns.MapInArea(here, group.map)) then
			return -1
		end
		local nearest = math.huge
		for index = 1, math.min(#group.places, MAX_MEASURED) do
			local place = group.places[index]
			nearest = math.min(nearest, Distance(place.map, place.x, place.y))
		end
		return nearest
	end)
end

-- "33%" was counted in Forever, "1 of 7" was too, but on few corpses, "~33%" is a Classic estimate.
local function ChanceText(chance, sample)
	if not chance then
		return "Chance unknown"
	elseif sample and (not ns.IsCounted(sample) or chance * sample < 250) then -- seen once or twice
		return ("%d of %d"):format(math.max(1, math.floor(chance * sample / 100 + 0.5)), sample)
	end
	local mark = sample and "" or "~"
	if chance >= 10 then
		return ("%s%d%%"):format(mark, chance + 0.5)
	end
	return ("%s%g%%"):format(mark, chance)
end
ns.ChanceText = ChanceText

-- Explains the marks above, for lists that use them: { { id, chance, sample }, ... }
local function ChanceNote(sources)
	local isEstimate, isUnknown = false, false
	for _, source in ipairs(sources) do
		isEstimate, isUnknown = isEstimate or (source[2] ~= nil and not source[3]), isUnknown or not source[2]
	end
	if isEstimate then
		return "Chances are counted by players in Forever. ~ is an estimate from Classic, until enough are counted."
	end
	return isUnknown and "Chances are counted by players in Forever." or nil
end

ns.ChanceText = ChanceText

-- ", 2 at a time" when a drop usually comes as more than one.
local function AmountText(amount)
	return amount and amount >= 1.5 and (", %d at a time"):format(amount + 0.5) or ""
end

-- level: 1 hated to 8 exalted, as the game counts. The database starts at 0.
local function StandingName(level)
	return level and _G["FACTION_STANDING_LABEL" .. level] or UNKNOWN
end

ns.StandingName = StandingName

-- The faction you watch, as the game's reputation bar shows it: { id, name, reaction, value, max } or nil.
function ns.WatchedFaction()
	local data = C_Reputation.GetWatchedFactionData and C_Reputation.GetWatchedFactionData()
	if not data or not data.factionID or data.factionID == 0 then
		return nil
	end
	local from, to = data.currentReactionThreshold or 0, data.nextReactionThreshold or 0
	return { id = data.factionID, name = data.name, reaction = data.reaction, value = data.currentStanding - from, max = to - from }
end

-- Watch a faction, or stop watching it when it is watched already. The game's own bar follows.
function ns.ToggleWatchedFaction(factionID)
	local watched = ns.WatchedFaction()
	C_Reputation.SetWatchedFactionByID(watched and watched.id == factionID and 0 or factionID)
end

-- Every item in the data has its quality (export_test.py checks each one has a name).
local function QualityName(item)
	return ns.QUALITY_NAMES[item.quality or C_Item.GetItemQualityByID(item.id)]
end

-- A neutral NPC who belongs to a faction (killing one costs reputation with it) only trades
-- and teaches at Neutral or better. Says so when the player is not there yet, or nil.
local function StandingNeed(creature)
	if creature.side ~= "" then
		return nil
	end
	for _, rep in ipairs(creature.rep) do
		if rep.amount < 0 then
			local known = C_Reputation.GetFactionDataByID(rep.faction)
			local name = ns.FactionName(rep.faction)
			if not name or known and known.reaction >= 4 then
				return nil
			end
			return ("needs Neutral with %s (%s)"):format(name, known and StandingName(known.reaction) .. " now" or "not met yet")
		end
	end
end

ns.StandingNeed = StandingNeed

-- "Recipe: Elixir of Tongues", never "Recipe: Recipe: ..." for one named after its recipe item.
function ns.RecipeTitle(name)
	return name:find("^Recipe: ") and name or "Recipe: " .. name
end

local SUB = {}

local function ItemSub(entry)
	local recipeID = ns.RecipesFor("teaches", entry.id)[1]
	if recipeID then
		return "Teaches " .. ns.CRAFTS[ns.Lore("recipe", recipeID).skill]
	end
	local quality = QualityName(entry)
	if entry.needs > 1 then
		return ("%s, needs level %d"):format(quality, entry.needs)
	end
	return entry.level > 1 and ("%s, item level %d"):format(quality, entry.level) or quality .. " item"
end

-- An item that shares its name with others (Insignia of the Horde) says what tells it apart:
-- its item level and the level it needs, and its ID when even those are the same.
local function TwinSub(entry)
	local text = ItemSub(entry)
	if entry.level > 1 and not text:find("item level", 1, true) then
		text = ("%s, item level %d"):format(text, entry.level)
	end
	if entry.needs > 1 and not text:find("needs level", 1, true) then
		text = ("%s, needs level %d"):format(text, entry.needs)
	end
	return text
end

function SUB.item(entry)
	local twins = ns.ItemsNamed(entry.name)
	if #twins < 2 then
		return ItemSub(entry)
	end
	local text = TwinSub(entry)
	for _, id in ipairs(twins) do
		local other = id ~= entry.id and ns.LoreItem(id)
		if other and TwinSub(other) == text then
			return ("%s, item ID %d"):format(text, entry.id)
		end
	end
	return text
end

function SUB.creature(entry)
	local rank = RankText(entry)
	local craft = entry.id and ns.TrainerCraft(entry.id)
	local title = entry.title or craft and craft .. " Trainer"
	return ("%s%s%s, %s"):format(title and title .. ", " or "", LevelText(entry), rank and " " .. rank or "", PlaceText(entry))
end

function SUB.object(entry)
	if entry.water then
		return ("No fish gets away with skill %d"):format(entry.skill)
	end
	local others = 0 -- how many other maps: counted, not sorted by distance (this runs for every row)
	if not entry.dungeon then
		local seen = {}
		for _, place in ipairs(entry.places) do
			if not seen[place.map] then
				seen[place.map] = true
				others = others + 1
			end
		end
		others = math.max(0, others - 1)
	end
	return (entry.skill and entry.skill > 0 and "Needs skill " .. entry.skill .. ", " or "") .. PlaceText(entry) .. (others > 0 and (" and %d more"):format(others) or "")
end

-- "Tailoring 250", or the game's yellow level when the skill to learn it is not known.
function ns.RecipeSkillText(recipe)
	local craft = ns.CRAFTS[recipe.skill] or "Profession"
	if recipe.isLearnUnsure then
		return ("%s, yellow at %d"):format(craft, recipe.colors[2] or 0)
	end
	return ("%s %d"):format(craft, math.max(1, recipe.learn))
end

function SUB.recipe(entry)
	return ns.RecipeSkillText(entry)
end

function SUB.faction(entry)
	local faction = C_Reputation.GetFactionDataByID(entry.id)
	return faction and StandingName(faction.reaction) or "Not met yet"
end

-- A link to a page of the Lookup tab.
function ns.LoreEntry(entry, right)
	-- A recipe is often named after what it makes: its row says which it is, as its page does.
	local link = { name = entry.kind == "recipe" and ns.RecipeTitle(entry.name) or entry.name, sub = SUB[entry.kind](entry), right = right, lore = entry, icon = ICONS[entry.kind] }
	if entry.kind == "faction" and not right then
		local watched = ns.WatchedFaction()
		link.right = watched and watched.id == entry.id and "Watched" or nil
	end
	if entry.kind == "faction" and ns.FactionIcon(entry.id) then
		link.icon, link.texture = nil, ns.FactionIcon(entry.id)
	end
	if entry.kind == "item" then
		link.texture, link.onEnter, link.itemID = C_Item.GetItemIconByID(entry.id), ItemTooltip(entry.id), entry.id
	elseif entry.kind == "recipe" then
		link.texture = entry.item and C_Item.GetItemIconByID(entry.item) or CRAFT_ICON
		link.onEnter = entry.item and ItemTooltip(entry.item) or nil
		link.unknown = not ns.KnowsRecipe(entry)
	end
	function link.onClick()
		ns.OpenLore(entry.kind, entry.id)
	end
	return link
end

local function ItemLink(itemID, right)
	local item = ns.LoreItem(itemID)
	if item then
		return ns.LoreEntry(item, right)
	end
	-- Its name is nil while the game loads it: the row shows the item's icon, and its name when the book is drawn again.
	return { name = ns.LoreItemName(itemID), right = right, texture = C_Item.GetItemIconByID(itemID), onEnter = ItemTooltip(itemID), itemID = itemID }
end

ns.ItemLink = ItemLink

-- A heading with a list. make(value) returns a row or nil. Long lists can be opened by a click.
local function AddList(entries, heading, key, values, make, limit)
	local rows = {}
	for _, value in ipairs(values) do
		table.insert(rows, (make(value))) -- nil adds nothing
	end
	if #rows == 0 then
		return
	end
	limit = limit or MAX_ROWS
	if heading then -- nil: the caller wrote the heading
		Add(entries, { heading = #rows > limit and ("%s (%d)"):format(heading, #rows) or heading })
	end
	-- Each click shows up to 25 more, so a long list never turns into a wall of rows.
	local shown = #rows <= limit + 1 and #rows or math.min(#rows, limit + (expanded[key] or 0))
	for index = 1, shown do
		Add(entries, rows[index])
	end
	if #rows > limit + 1 then
		Add(entries, {
			name = shown < #rows and ("Show %d more"):format(math.min(MORE_STEP, #rows - shown)) .. (#rows - shown > MORE_STEP and (" of %d"):format(#rows - shown) or "") or "Show fewer",
			onClick = function()
				expanded[key] = shown < #rows and (expanded[key] or 0) + MORE_STEP or nil
				ns.RefreshLookup()
				ns.RefreshCrafts()
			end,
		})
	end
end

-- Shared parts

local function AddPrices(entries, itemID)
	local lines, item = ns.PriceLines(itemID), ns.LoreItem(itemID)
	if item and item.price then
		table.insert(lines, ("Vendors sell it for %s"):format(ns.Money(item.price)))
	end
	Add(entries, { heading = "Worth" })
	Add(entries, { text = lines[1] and table.concat(lines, "\n") or "No price known. It may be bound, or nobody has listed it.", faded = not lines[1] })
	local history = ns.PriceHistory(itemID)
	if history then
		Add(entries, { chart = history })
	end
end

local function RepLine(rep)
	local name = ns.FactionName(rep.faction) or "a faction"
	local limit = rep.amount > 0 and rep.highest < 7 and (", up to the end of %s"):format(StandingName(rep.highest + 1)) or ""
	return ("%+d %s%s"):format(rep.amount, name, limit)
end

local function RepLink(rep)
	local faction = ns.Lore("faction", rep.faction)
	if faction then
		local link = ns.LoreEntry(faction)
		link.name = RepLine(rep)
		return link
	end
	return { name = RepLine(rep) }
end

-- Drops by what they add to an average kill, then by chance.
local function SortedDrops(drops)
	local list = {}
	for _, drop in ipairs(drops) do
		local value = ns.Value(drop[1])
		local amount = drop[4] or 1
		table.insert(list, { id = drop[1], chance = drop[2], sample = drop[3], amount = amount, value = value, adds = value * amount * ns.SureChance(drop[2], drop[3]) / 100 })
	end
	table.sort(list, function(a, b)
		if a.adds ~= b.adds then
			return a.adds > b.adds
		elseif (a.chance or -1) ~= (b.chance or -1) then
			return (a.chance or -1) > (b.chance or -1)
		end
		return a.id < b.id
	end)
	return list
end

-- keepsAll: a boss's own loot, every piece however rare.
local function AddLoot(entries, heading, key, drops, exceptID, limit, keepsAll)
	AddList(entries, heading, key, SortedDrops(drops), function(drop)
		if drop.id == exceptID or (not keepsAll and drop.chance and drop.chance < MIN_LIST_CHANCE and drop.value < 10000) then
			return nil
		end
		local price = drop.value > 0 and ns.Money(drop.value) or nil
		local bindsOnPickup = keepsAll and select(14, C_Item.GetItemInfo(drop.id)) == 1
		if keepsAll then -- a boss's loot: what it fetches at auction, never what a vendor gives for an epic
			local info = ns.PriceInfo(drop.id)
			price = not bindsOnPickup and info.price and ns.Money(info.price) or nil
		end
		local link = ItemLink(drop.id, price)
		link.sub = ChanceText(drop.chance, drop.sample) .. AmountText(drop.amount) .. (link.sub and ", " .. link.sub or "") .. (bindsOnPickup and ", binds when picked up" or "")
		return link
	end, limit)
end

local function AddDrops(entries, entry, heading, exceptID, limit)
	AddLoot(entries, heading, entry.kind .. entry.id .. "drops", ns.Drops(entry), exceptID, limit)
end

-- How good a source is for this character: the chance, less when few of them are around,
-- when they are too strong, guards or townspeople, or behind a dungeon's door.
local function HuntScore(source)
	local creature = ns.Lore("creature", source[1])
	local score = math.max(0.001, ns.SureChance(source[2], source[3])) * math.min(1, (creature.count + 1) / 10)
	if creature.side ~= "" or creature.event then
		score = score * 0.02
	end
	if creature.high > UnitLevel("player") + 3 then
		score = score * 0.2
	end
	if creature.isElite or creature.isBoss then
		score = score * 0.4
	end
	return creature.dungeon and score * 0.5 or score
end

local function BestToHunt(sources)
	local list = {}
	for index, source in ipairs(sources) do
		list[index] = { source = source, score = HuntScore(source) }
	end
	table.sort(list, function(a, b)
		if a.score ~= b.score then
			return a.score > b.score
		end
		return a.source[1] < b.source[1]
	end)
	for index, scored in ipairs(list) do
		list[index] = scored.source
	end
	return list
end

-- Where to farm an item at the player's level, from the drop chances and the number of
-- creatures that carry it: { { name, map, chance (for a kill), count, kinds, low, high,
-- places, isDungeon }, ... }, the best zone first. Creatures that are too strong,
-- friendly, or much less likely to have it than the best ones are left out.
-- The farming lists keep to creatures near your level, or show every level (the list menu).
local function FarmCap()
	local choices = ns.ListChoices("farm", "near")
	return choices.sort == "any" and math.huge or UnitLevel("player") + MAX_ABOVE
end

function ns.FarmMenu(root, onChange)
	ns.MenuSorts(root, ns.ListChoices("farm", "near"), {
		{ key = "near", title = "Near your level" },
		{ key = "any", title = "Any level" },
	}, onChange)
end

local function FarmHeading(text)
	return ns.ListChoices("farm", "near").sort == "any" and text or ("%s at level %d"):format(text, UnitLevel("player"))
end

local function FarmZones(sources)
	local usable, best = {}, 0
	local cap = FarmCap()
	for _, source in ipairs(sources) do
		local creature, chance = ns.Lore("creature", source[1]), ns.SureChance(source[2], source[3])
		local inBattleground = creature.dungeon and ns.BATTLEGROUNDS and ns.BATTLEGROUNDS[creature.dungeon]
		if chance > 0 and creature.side == "" and not creature.event and not inBattleground and creature.places[1] and creature.high <= cap then
			table.insert(usable, { creature = creature, chance = chance, amount = source[4] or 1, isCounted = ns.IsCounted(source[3]) })
			-- One rare with a high chance does not set the bar for a farm.
			best = creature.count >= MIN_CROWD and math.max(best, chance) or best
		end
	end
	local zones, byName = {}, {}
	for _, found in ipairs(best >= MIN_FARM and usable or {}) do
		local creature, total = found.creature, 0
		for _, group in ipairs(found.chance >= best * GOOD_SHARE and PlacesByMap(creature) or {}) do
			local name = creature.dungeon or ns.MapName(group.map)
			local zone = byName[name]
			if not zone then
				zone = { name = name, map = group.map, isDungeon = creature.dungeon ~= nil, chance = 0, count = 0, kinds = 0, counted = 0, amount = 0, low = math.huge, high = 0, places = {}, effort = 0, best = 0 }
				byName[name] = zone
				table.insert(zones, zone)
			end
			-- The list of places can be shorter than the number of creatures.
			local count = math.max(1, creature.count * #group.places / #creature.places)
			zone.count, zone.kinds, zone.chance = zone.count + count, zone.kinds + 1, zone.chance + count * found.chance
			zone.effort = zone.effort + count * ((creature.isElite or creature.isBoss) and ELITE_SHARE or 1)
			zone.counted = zone.counted + (found.isCounted and count or 0)
			zone.amount = zone.amount + count * found.chance * found.amount
			if count * found.chance * found.amount > zone.best then -- the creature that gives the most here
				zone.best, zone.creature = count * found.chance * found.amount, creature
			end
			zone.low, zone.high = math.min(zone.low, creature.low), math.max(zone.high, creature.high)
			for _, place in ipairs(group.places) do
				table.insert(zone.places, place)
			end
		end
	end
	for _, zone in ipairs(zones) do
		-- What a kill gives (chance times how many at once), slower for elites, less when few are around.
		zone.score = zone.amount / zone.count * (zone.effort / zone.count) * math.min(1, zone.count / CROWD)
		zone.isCounted = zone.counted * 2 >= zone.count -- for most of the creatures there
		zone.perKill = zone.amount / zone.count / 100 -- how many you get for each kill
		zone.chance, zone.count = zone.chance / zone.count, math.floor(zone.count + 0.5)
	end
	table.sort(zones, function(a, b)
		if a.score ~= b.score then
			return a.score > b.score
		end
		return a.name < b.name
	end)
	return zones
end

local function ByLevel(a, b)
	local _, first = ns.QuestTitle(a)
	local _, second = ns.QuestTitle(b)
	if first ~= second then
		return first < second
	end
	return a < b
end

-- Quests with their reward reputation, for lists.
local function QuestRow(questID)
	local state, reason = ns.QuestState(questID)
	if state == "closed" then
		return nil
	end
	local tags = ns.QuestTags(questID)
	local note = ns.StateText(state, reason)
	return ns.QuestEntry(questID, state, tags.rep and tags.rep .. " - " .. note or note)
end

local function AddQuestList(entries, heading, key, questIDs, limit)
	table.sort(questIDs, ByLevel)
	AddList(entries, heading, key, questIDs, QuestRow, limit)
end

-- What else there is to do on a map: quests in the log, quests to pick up, dungeons.
local function AddArea(entries, mapID)
	if not mapID then
		return
	end
	local name = ns.MapName(mapID)
	local active, ready, waiting = {}, {}, 0
	for _, questID in ipairs(ns.QuestsOnMap(mapID)) do
		local state = ns.QuestState(questID)
		if state == "active" then
			table.insert(active, questID)
		elseif state == "ready" then
			table.insert(ready, questID)
		elseif state == "later" then
			waiting = waiting + 1
		end
	end
	AddQuestList(entries, "In your log for " .. name, "active" .. mapID, active, MAX_NEAR)
	AddQuestList(entries, "Quests to pick up for " .. name, "ready" .. mapID, ready, MAX_NEAR)
	if #active + #ready == 0 then
		Add(entries, { heading = "Quests in " .. name })
		Add(entries, { text = waiting > 0 and (waiting == 1 and "Nothing right now. 1 opens up later." or ("Nothing right now. %d open up later."):format(waiting)) or "You have done everything here.", faded = true })
	end
	local zone = ns.ZoneByName(name)
	if zone then
		Add(entries, ns.ItemEntry(zone))
	end
end

local function Spot(key, entry)
	return { key = key, title = entry.name, name = entry.name, icon = ICONS[entry.kind], places = entry.places, mark = { kind = entry.kind, key = entry.key } }
end

-- Gives a row its place on the map below the page.
local function WithSpot(spots, link, entry)
	if entry and entry.places[1] then
		Add(spots, Spot(#spots + 1, entry))
		link.spot = #spots
	end
	return link
end

-- Keeps the order, but those who would not deal with the player yet go last.
local function ReachableFirst(list)
	local open, closed = {}, {}
	for _, value in ipairs(list) do
		local creature = ns.Lore("creature", value[1])
		table.insert(creature and StandingNeed(creature) and closed or open, value)
	end
	for _, value in ipairs(closed) do
		table.insert(open, value)
	end
	return open
end

-- A vendor or trainer, with the standing they want when the player is not there yet.
local function DealerLink(spots, creature, right)
	local link = WithSpot(spots, ns.LoreEntry(creature, right), creature)
	local need = StandingNeed(creature)
	if need then
		link.sub = ("%s, %s"):format(PlaceText(creature), need)
	end
	return link
end

-- isYield: the chances are how many a kill gives (times 100), not the chance of a drop.
local function AddFarmZones(entries, spots, item, sources, heading, isYield)
	local quests, zones = {}, FarmZones(sources)
	for _, travel in ipairs(ns.Travels()) do
		quests[travel.name] = travel.finished + travel.active
	end
	AddList(entries, FarmHeading(heading or "Best places to farm it"), "item" .. item.id .. "farm", zones, function(zone)
		local spot = { key = #spots + 1, title = "Farm in " .. zone.name, name = item.name, icon = ICONS.creature, places = zone.places, item = item.id }
		Add(spots, spot)
		local levels = zone.low == zone.high and "level " .. zone.low or ("level %d-%d"):format(zone.low, zone.high)
		local row = {
			name = zone.name, icon = ICONS.creature, spot = spot.key,
			right = isYield and ("about %.2g a kill"):format(zone.chance / 100) or ChanceText(tonumber(("%.2g"):format(zone.chance)), zone.isCounted and math.huge or nil),
			sub = ("%d %s, %s%s"):format(zone.count, zone.count == 1 and "creature" or "creatures", levels, zone.isDungeon and ", dungeon" or ""),
		}
		if zone.perKill * 100 > zone.chance * 1.3 then -- they often come more than one at a time
			row.sub = ("%s, about %.1f a kill"):format(row.sub, zone.perKill)
		end
		if zone.effort < zone.count then
			row.sub = row.sub .. ", some elite"
		end
		if quests[zone.name] then
			row.sub = row.sub .. (quests[zone.name] == 1 and ", 1 of your quests" or (", %d of your quests"):format(quests[zone.name]))
		end
		if zone.creature then -- the one to go for: click to open it
			row.sub = ("%s: %s"):format(zone.creature.name, row.sub)
			local creature = zone.creature
			row.onClick = function()
				ns.OpenLore("creature", creature.id)
			end
		end
		return row
	end, MAX_NEAR)
	-- Say why the list is missing, instead of leaving it out without a word.
	if #zones == 0 and #sources > 0 then
		local low = math.huge
		for _, source in ipairs(sources) do
			local creature = ns.Lore("creature", source[1])
			if creature and creature.low > 0 and creature.side == "" then
				low = math.min(low, creature.low)
			end
		end
		if low < math.huge and low > UnitLevel("player") + MAX_ABOVE then
			Add(entries, { text = ("Nothing drops it at level %d or a little above: the first creatures that do are level %d."):format(UnitLevel("player"), low), faded = true })
		end
	end
end

-- Where to get an item that comes from disenchanting: the dungeons whose bosses drop the most that
-- disenchants into it, per run, and creatures in the open that do. Near your level unless the
-- list menu says any level. A click opens the creature to go for.
local MIN_RUN = 0.2 -- of the item a run, below which a dungeon is not worth it
local function DustDungeons(item)
	local byName, list = {}, {}
	local level, cap = UnitLevel("player"), FarmCap()
	for _, found in ipairs(ns.DustFarm(item.id)) do
		local creature = ns.Lore("creature", found[1])
		if creature and creature.dungeon and not (ns.BATTLEGROUNDS and ns.BATTLEGROUNDS[creature.dungeon]) and creature.side == "" and creature.high <= cap and (cap == math.huge or creature.high >= level - 10) then
			local run = byName[creature.dungeon]
			if not run then
				run = { name = creature.dungeon, perRun = 0, low = math.huge, high = 0, best = creature, bestYield = 0 }
				byName[creature.dungeon] = run
				table.insert(list, run)
			end
			run.perRun = run.perRun + found[2]
			run.low, run.high = math.min(run.low, creature.low), math.max(run.high, creature.high)
			if found[2] > run.bestYield then
				run.best, run.bestYield = creature, found[2]
			end
		end
	end
	local worth = {}
	for _, run in ipairs(list) do
		if run.perRun >= MIN_RUN then
			table.insert(worth, run)
		end
	end
	table.sort(worth, function(a, b)
		return a.perRun > b.perRun or a.perRun == b.perRun and a.name < b.name
	end)
	return worth
end
ns.DustDungeons = DustDungeons

local function AddDustFarms(entries, spots, item, dust)
	if #dust == 0 then
		return
	end
	AddList(entries, FarmHeading("Dungeons to farm it in"), "item" .. item.id .. "dustruns", DustDungeons(item), function(run)
		local picture = ns.DungeonIcon(run.name)
		local levels = run.low == run.high and "level " .. run.low or ("level %d-%d"):format(run.low, run.high)
		return {
			name = run.name, icon = picture.atlas, texture = picture.texture, glow = picture.glow,
			right = ("about %.1f a run"):format(run.perRun),
			sub = ("%s, most from %s"):format(levels, run.best.name),
			onClick = function()
				ns.OpenLore("creature", run.best.id)
			end,
		}
	end, MAX_NEAR)
	local open = {}
	for _, found in ipairs(ns.DustFarm(item.id)) do
		local creature = ns.Lore("creature", found[1])
		if creature and not creature.dungeon then
			table.insert(open, { found[1], found[2] * 100, nil, 1 })
		end
	end
	if #open > 0 then
		AddFarmZones(entries, spots, item, open, "Creatures whose loot disenchants into it", true)
	end
end

-- Where the missing part of a material comes from, in words: "Borya in Orgrimmar sells it for 20s",
-- "about 70 kills in Felwood, or 1g 34s at the auction house". line: see ns.Needs.
function ns.GatherText(line)
	if line.missing <= 0 then
		return line.need > 0 and "You have enough" or nil
	end
	if line.maker then
		return ("%d missing: you make %s from the materials below"):format(line.missing, line.missing == 1 and "it" or "them")
	end
	local item, sources = ns.LoreItem(line.id), ns.Sources(line.id)
	for _, source in ipairs(NearFirst(sources.vendors)) do
		local vendor = ns.Lore("creature", source[1])
		if vendor and IsForMySide(vendor) and not StandingNeed(vendor) then
			local cost = item and item.price and (" for %s"):format(ns.Money(item.price * line.missing)) or ""
			return ("%d missing. %s in %s sells them%s"):format(line.missing, vendor.name, PlaceText(vendor), cost)
		end
	end
	local ways = {}
	local zone = FarmZones(sources.creatures)[1]
	if zone and zone.perKill > 0 then
		table.insert(ways, ("about %d kills in %s"):format(math.ceil(line.missing / zone.perKill), zone.name))
	end
	local price = ns.PriceInfo(line.id).price
	if price then
		table.insert(ways, ("%s at the auction house"):format(ns.MoneyThen(price * line.missing)))
	end
	return ("%d missing%s"):format(line.missing, ways[1] and ": " .. table.concat(ways, ", or ") or "")
end

local function KillText(entry)
	local value = ns.KillValue(entry)
	if value < 1 then
		return nil
	end
	return ("An average kill is worth about %s."):format(ns.Money(value))
end

-- Why a creature is worth farming: its value, reputation and other drops.
local function AddFarm(entries, creature, exceptID)
	Add(entries, { heading = "While you hunt " .. creature.name })
	local lines = {}
	table.insert(lines, (KillText(creature)))
	if creature.count > 1 and not creature.dungeon then
		table.insert(lines, ("%d of them are around at a time."):format(creature.count))
	end
	if #lines > 0 then
		Add(entries, { text = table.concat(lines, "\n") })
	end
	for _, rep in ipairs(creature.rep) do
		Add(entries, RepLink(rep))
	end
	AddDrops(entries, creature, "It also drops", exceptID, MAX_NEAR)
end

-- Pages

local PAGE = {}

-- The materials of a recipe with their prices, and what is left after paying for them.
local function AddMaterials(entries, recipe)
	local needs, byID = ns.Needs({ recipe }), {}
	for _, line in ipairs(needs) do
		byID[line.id] = line
	end
	local times = ns.PlanTimes(recipe)
	if ns.IsPlanned(recipe) then -- tracked: how many to make, which the counts below follow
		Add(entries, { heading = "Materials" })
		Add(entries, {
			name = times == 1 and "Making 1" or ("Making %d"):format(times),
			sub = "Click for one more, shift-click for one less",
			icon = "communities-icon-addchannelplus",
			onClick = function()
				ns.ChangePlanTimes(recipe, IsShiftKeyDown() and -1 or 1)
				ns.RefreshLookup()
				ns.RefreshCrafts()
			end,
		})
	end
	AddList(entries, not ns.IsPlanned(recipe) and "Materials" or nil, "recipe" .. recipe.id .. "reagents", recipe.reagents, function(reagent)
		local line, need = byID[reagent[1]], reagent[2] * times
		local link = ItemLink(reagent[1], ("%d / %d"):format(math.min(line.have, need), need))
		link.name = link.name and ("%dx %s"):format(need, link.name) -- nil while the game loads the name
		link.sub = ns.GatherText(line)
		link.dim = line.missing == 0
		return link
	end, 12)
	-- What the parts you make yourself need.
	AddList(entries, "To make the rest", "recipe" .. recipe.id .. "parts", needs, function(line)
		if line.isPart then
			local link = ItemLink(line.id, ("%d / %d"):format(math.min(line.have, line.need), line.need))
			link.sub = ns.GatherText(line)
			link.dim = line.missing == 0
			return link
		end
	end, 12)
	local cost, worth = ns.RecipeMoney(recipe)
	local lines = {}
	if cost then
		local ids, fromVendor = {}, {}
		for _, reagent in ipairs(recipe.reagents) do
			local item, info = ns.LoreItem(reagent[1]), ns.PriceInfo(reagent[1])
			table.insert(ids, reagent[1])
			fromVendor[reagent[1]] = item and item.price and ns.CanBuyFromVendor(reagent[1]) and (not info.price or item.price <= info.price) or nil
		end
		local source = ns.PriceSourceText(ids, fromVendor)
		table.insert(lines, "Materials cost about " .. ns.Money(cost) .. (source and (" (" .. source .. ")") or ""))
	end
	if worth then
		local source = ns.PriceSourceText({ recipe.item })
		table.insert(lines, "The result sells for about " .. ns.MoneyThen(worth) .. " after the auction cut" .. (source and (" (" .. source .. ")") or ""))
	end
	if cost and worth then
		table.insert(lines, (worth >= cost and "Profit: %s" or "Loss: %s"):format(ns.Money(math.abs(worth - cost))))
	end
	local dust = recipe.item and ns.DisenchantValue(recipe.item)
	if dust then
		dust = dust * recipe.count
		table.insert(lines, ("Disenchanted, it gives about %s"):format(ns.Money(dust)))
		if cost then
			table.insert(lines, (dust >= cost and "Profit when disenchanted: %s" or "Loss when disenchanted: %s"):format(ns.Money(math.abs(dust - cost))))
		end
	end
	if not recipe.item and cost then
		table.insert(lines, "An enchant makes no item, so only the materials have a price.")
	end
	if lines[1] then
		Add(entries, { heading = "Money" })
		Add(entries, { text = table.concat(lines, "\n") })
	end
end

function PAGE.item(item)
	local main, more, spots = {}, {}, {}
	local sources = ns.Sources(item.id)
	local recipeID = ns.RecipesFor("teaches", item.id)[1]
	Add(main, { title = item.name })
	local about = { QualityName(item) .. (item.level > 0 and ", item level " .. item.level or "") .. (item.needs > 1 and ", needs level " .. item.needs or "") }
	if item.standing then
		table.insert(about, ("Needs %s with %s"):format(StandingName(item.standing[2] + 1), ns.FactionName(item.standing[1]) or "a faction"))
	end
	Add(main, { text = table.concat(about, "\n"), faded = true })
	if recipeID then
		Add(main, { heading = "Teaches" })
		Add(main, ns.LoreEntry(ns.Lore("recipe", recipeID)))
	end
	AddPrices(main, item.id)
	local makes = ns.RecipesFor("makes", item.id)
	AddList(main, "Made with", "item" .. item.id .. "makes", makes, function(spellID)
		return ns.LoreEntry(ns.Lore("recipe", spellID))
	end)
	if makes[1] then
		AddMaterials(main, ns.Lore("recipe", makes[1]))
	end
	local rewarded, needed = ns.QuestsForItem(item.id)
	AddQuestList(main, "Needed for", "item" .. item.id .. "needed", needed)
	AddList(main, "Used in", "item" .. item.id .. "uses", ns.RecipesFor("uses", item.id), function(spellID)
		return ns.LoreEntry(ns.Lore("recipe", spellID))
	end)

	local box, dust = ns.BoxOf(item.id), ns.DustOf(item)
	AddLoot(main, "Holds", "item" .. item.id .. "box", box)
	AddList(main, "Disenchants into", "item" .. item.id .. "dust", dust and dust.gives or {}, function(give)
		local link = ItemLink(give[1], ("%d%%"):format(give[2]))
		link.name = link.name and (give[3] .. "x " .. link.name)
		return link
	end)
	Add(main, {
		name = "Copy a Wowhead link", icon = ICONS.faction,
		onClick = function()
			StaticPopup_Show("JOURNAL_LINK", item.name, nil, "https://www.wowhead.com/forever/item=" .. item.id)
		end,
	})

	local best
	local note = ChanceNote(sources.creatures)
	AddFarmZones(more, spots, item, sources.creatures)
	AddList(more, #sources.creatures > 1 and "Dropped by, best hunt first" or "Dropped by", "item" .. item.id .. "creatures", BestToHunt(sources.creatures), function(source)
		local creature = ns.Lore("creature", source[1])
		best = best or creature
		local link = WithSpot(spots, ns.LoreEntry(creature, ChanceText(source[2], source[3])), creature)
		if ns.IsCounted(source[3]) then
			link.sub = ("%s, %d looted"):format(link.sub, source[3])
		end
		link.sub = link.sub .. AmountText(source[4])
		return link
	end)
	if note then
		Add(more, { text = note, faded = true })
	end
	if item.world then
		Add(more, { text = ("A world drop: creatures around level %d-%d can have it. The best sources are listed."):format(item.world[1], item.world[2]), faded = true })
	end
	AddList(more, "Found in", "item" .. item.id .. "objects", sources.objects, function(source)
		local object = ns.Lore("object", source[1])
		return WithSpot(spots, ns.LoreEntry(object, ChanceText(source[2], source[3])), object)
	end)
	AddList(more, "Inside", "item" .. item.id .. "boxes", sources.boxes, function(source)
		return ItemLink(source[1], ChanceText(source[2], source[3]))
	end)
	AddList(more, "Skinned from, best hunt first", "item" .. item.id .. "skins", BestToHunt(sources.skins), function(source)
		local creature = ns.Lore("creature", source[1])
		return WithSpot(spots, ns.LoreEntry(creature, ChanceText(source[2], source[3])), creature)
	end)
	AddList(more, "From disenchanting", "item" .. item.id .. "fromdust", sources.dust, function(source)
		local group = source[1]
		return { name = ("%s%s"):format(group.name:sub(1, 1):upper(), group.name:sub(2)), sub = ("Item level %d-%d, gives %s"):format(group.low, group.high, source[3]), right = ("%d%%"):format(source[2]), texture = DUST_ICON }
	end)
	AddDustFarms(more, spots, item, sources.dust)
	AddList(more, "Sold by, nearest first", "item" .. item.id .. "vendors", NearFirst(sources.vendors), function(source)
		local vendor = ns.Lore("creature", source[1])
		if IsForMySide(vendor) then
			local link = DealerLink(spots, vendor, item.price and ns.Money(item.price) or nil)
			if source[2] then
				link.sub = ("Only %d at a time, %s"):format(source[2], link.sub)
			end
			return link
		end
	end, MAX_NEAR)
	AddList(more, "Pickpocketed from", "item" .. item.id .. "pockets", BestToHunt(sources.pockets), function(source)
		local creature = ns.Lore("creature", source[1])
		return WithSpot(spots, ns.LoreEntry(creature, ChanceText(source[2], source[3])), creature)
	end, MAX_NEAR)
	AddQuestList(more, "Reward from", "item" .. item.id .. "rewarded", rewarded)
	if #sources.creatures + #sources.objects + #sources.vendors + #sources.boxes + #sources.skins + #sources.pockets + #sources.dust + #rewarded + #makes == 0 then
		Add(more, { heading = "Where to get it" })
		Add(more, { text = "Nobody has recorded where this comes from yet.", faded = true })
	end
	-- The footer follows the best farm above, so the page gives one answer.
	local farm = FarmZones(sources.creatures)[1]
	best = farm and farm.creature or best
	if best and best.count >= MIN_CROWD then
		AddFarm(more, best, item.id)
		AddArea(more, farm and farm.map or best.places[1] and best.places[1].map)
	end
	return main, more, spots
end

local WHEN = { a = "when it attacks", h = "when it is nearly dead", i = "to stop your spells", f = "to help its friends", o = "before a fight", d = "when it dies" }
-- What a creature does in a fight.
-- A holiday's costume on a creature ("Christmas Darkmaster Gandling") is an aura, not a move.
local HOLIDAY = { "^Christmas ", "^Winter Veil ", "^Halloween ", "^Hallow's End ", "^Brewfest ", "^Midsummer ", "^Noblegarden ", "^Lunar Festival ", "^Love is in the Air " }
local function IsHoliday(name)
	for _, pattern in ipairs(HOLIDAY) do
		if name:find(pattern) then
			return true
		end
	end
	return false
end

local function AddSpells(entries, creature)
	local seen = {} -- one row a name: the same spell kept as several ranks or timings
	AddList(entries, "In a fight", "creature" .. creature.id .. "spells", creature.spells, function(spell)
		local name = C_Spell.GetSpellName(spell.id)
		if not name or seen[name] or IsHoliday(name) then
			return nil
		end
		seen[name] = true
		local when = {}
		for letter in spell.when:gmatch("%a") do
			table.insert(when, WHEN[letter])
		end
		local text = when[1] and table.concat(when, ", ") or "during the fight"
		return {
			name = name, texture = C_Spell.GetSpellTexture(spell.id),
			sub = text:sub(1, 1):upper() .. text:sub(2) .. (spell.seconds and (", every %d seconds"):format(spell.seconds) or ""),
			onEnter = function(link)
				GameTooltip:SetOwner(link, "ANCHOR_RIGHT")
				GameTooltip:SetSpellByID(spell.id)
				GameTooltip:Show()
			end,
		}
	end)
end

function PAGE.creature(creature)
	local main, more, spots = { { title = creature.name } }, {}, {}
	local about = { SUB.creature(creature) }
	if creature.count > 0 then
		table.insert(about, creature.count == 1 and "One place" or ("%d places"):format(creature.count))
	end
	if creature.returns then
		table.insert(about, ("Back about %s after it dies"):format(SecondsToTime(creature.returns * 60)))
	end
	if creature.event then
		table.insert(about, "Only during " .. creature.event)
	end
	if creature.money > 0 then
		table.insert(about, ("Carries about %s in coins"):format(ns.MoneyThen(creature.money)))
	end
	table.insert(about, (KillText(creature)))
	Add(main, { text = table.concat(about, "\n"), faded = true })
	for _, entry in ipairs(ns.TamingEntries(creature.id) or {}) do
		Add(main, entry)
	end
	local reps = {}
	for _, rep in ipairs(creature.rep) do
		if ns.IsFactionForMe(rep.faction) then -- the other side's factions give you nothing
			table.insert(reps, rep)
		end
	end
	if #reps > 0 then
		Add(main, { heading = "Reputation for a kill" })
		for _, rep in ipairs(reps) do
			Add(main, RepLink(rep))
		end
	end
	AddSpells(main, creature)
	AddDrops(main, creature, "Drops, most valuable first", nil, 14)
	local note = ChanceNote(ns.Drops(creature))
	if note then
		Add(main, { text = note, faded = true })
	end
	AddLoot(main, "Skinning", "creature" .. creature.id .. "skins", ns.SkinsOf(creature.id))
	AddList(main, "Sells", "creature" .. creature.id .. "sells", ns.Sells(creature.id), function(ware)
		local item = ns.LoreItem(ware[1])
		local link = ItemLink(ware[1], item and item.price and ns.Money(item.price) or nil)
		if ware[2] then
			link.sub = ("Only %d at a time"):format(ware[2]) .. (link.sub and ", " .. link.sub or "")
		end
		return link
	end, 14)
	AddLoot(main, "In its pockets", "creature" .. creature.id .. "pockets", ns.PocketsOf(creature.id), nil, MAX_NEAR)
	local given, needed, neededDrops = ns.QuestsWith(creature)
	AddQuestList(more, "Quests that need it killed", "creature" .. creature.id .. "needed", needed)
	AddQuestList(more, "Quests that need what it drops", "creature" .. creature.id .. "drops", neededDrops)
	AddQuestList(more, "Starts or finishes", "creature" .. creature.id .. "given", given)
	AddArea(more, creature.places[1] and creature.places[1].map)
	if creature.places[1] then
		Add(spots, Spot(1, creature))
	end
	return main, more, spots
end

function PAGE.object(object)
	local main, more, spots = { { title = object.name } }, {}, {}
	local value = ns.KillValue(object)
	local about = { SUB.object(object) }
	if object.count > 0 then
		table.insert(about, object.count == 1 and "One place" or ("%d places"):format(object.count))
	end
	if value >= 1 then
		table.insert(about, (object.water and "A catch is worth about " or "One is worth about ") .. ns.Money(value))
	end
	Add(main, { text = table.concat(about, "\n"), faded = true })
	local groups = PlacesByMap(object)
	if #groups > 1 then
		Add(main, { heading = "Where to find it" })
	end
	for index, group in ipairs(groups) do
		local name = ns.MapName(group.map)
		spots[index] = { key = index, title = name, name = object.name, icon = ICONS.object, places = group.places, mark = { kind = "object", key = object.key, map = group.map } }
		if #groups > 1 then
			Add(main, { name = name, icon = ICONS.object, spot = index })
		end
	end
	AddDrops(main, object, object.water and "What bites, most valuable first" or "Holds, most valuable first", nil, 14)
	AddArea(more, object.water or groups[1] and groups[1].map) -- the map the page opens on
	return main, more, spots
end

function PAGE.recipe(recipe)
	-- A recipe is often named after what it makes: the title says which page this is.
	local main, more, spots = { { title = ns.RecipeTitle(recipe.name) } }, {}, {}
	local craft, mine = ns.CRAFTS[recipe.skill] or "Profession", ns.SkillLevel(recipe.skill)
	local about = { recipe.isLearnUnsure and ("%s: the skill to learn it shows in a trainer's window"):format(craft)
		or ("%s, needs %d"):format(craft, math.max(1, recipe.learn)) }
	table.insert(about, mine > 0 and ("Your %s is %d"):format(craft, mine) or ("You have not learned %s"):format(craft))
	if mine > 0 then
		table.insert(about, ns.KnowsRecipe(recipe) and "You know this recipe" or "You do not know this recipe yet")
	end
	if recipe.colors[4] and recipe.colors[4] > 0 then
		table.insert(about, ("Yellow at %d, green at %d, grey at %d"):format(recipe.colors[2], recipe.colors[3], recipe.colors[4]))
		if mine > 0 then
			table.insert(about, ns.ColorText(recipe, mine))
		end
	end
	Add(main, { text = table.concat(about, "\n"), faded = true })

	if recipe.item then
		Add(main, { heading = "Makes" })
		Add(main, ItemLink(recipe.item, recipe.count > 1 and "x" .. recipe.count or nil))
	end
	AddMaterials(main, recipe)

	if recipe.isAutomatic then
		Add(more, { heading = "Where to learn it" })
		Add(more, { text = "You learn this by yourself as your skill rises." })
	end
	AddList(more, "Taught by", "recipe" .. recipe.id .. "items", recipe.items, function(itemID)
		local price = ns.PriceInfo(itemID).price
		local link = ItemLink(itemID, price and ns.Money(price) or nil)
		link.sub = price and "Auction price" or link.sub
		return link
	end)
	AddList(more, "Trainers, nearest first", "recipe" .. recipe.id .. "trainers", ReachableFirst(NearFirst(recipe.trainers)), function(trainer)
		local creature = ns.Lore("creature", trainer[1])
		if creature and IsForMySide(creature) then
			local cost = ns.SeenTrainerCost(trainer[1], recipe.id) or trainer[2] -- the window's price outranks the data
			return DealerLink(spots, creature, cost and ns.Money(cost) or nil)
		end
	end)
	AddQuestList(more, "Taught by the quest", "recipe" .. recipe.id .. "quests", recipe.quests)
	for _, group in ipairs({ { "vendor", "Sold by" }, { "drop", "Dropped by" }, { "object", "Found in" }, { "world", "Drops in many places" } }) do
		local ways = {}
		for _, way in ipairs(ns.RecipeWays(recipe)) do
			if way.kind == group[1] then
				Add(ways, way)
			end
		end
		AddList(more, group[2], "recipe" .. recipe.id .. group[1], ways, function(way)
			if not way.entry then
				return { name = ns.WayText(way), icon = ICONS.creature }
			end
			if way.kind == "vendor" and way.entry.kind == "creature" then
				return DealerLink(spots, way.entry, nil)
			end
			return WithSpot(spots, ns.LoreEntry(way.entry, way.kind ~= "vendor" and ChanceText(way.chance > 0 and way.chance or nil, way.sample) or nil), way.entry)
		end)
	end
	if #more == 0 then
		Add(more, { text = "Nobody has recorded where to learn this yet.", faded = true })
	end
	return main, more, spots
end

-- Every creature that raises a reputation, the most for a kill first.
local function Hunts(factionID)
	local found, wanted = {}, factionID .. ":%d+:%d+"
	for id, text in pairs(ns.CREATURES) do
		if text:find("[;,]" .. wanted) then
			local creature = ns.Lore("creature", id)
			for _, rep in ipairs(creature.rep) do
				if rep.faction == factionID and rep.amount > 0 then
					table.insert(found, { creature = creature, amount = rep.amount, id = id })
				end
			end
		end
	end
	table.sort(found, function(a, b)
		if a.amount ~= b.amount then
			return a.amount > b.amount
		end
		return a.id < b.id
	end)
	return found
end

function PAGE.faction(faction)
	local main, more, spots = { { title = faction.name } }, {}, {}
	local known = C_Reputation.GetFactionDataByID(faction.id)
	local forMe = ns.IsFactionForMe(faction.id)
	if not forMe then -- the game starts the other side at Hated, for good
		Add(main, { text = ("Only the %s can earn standing with them. Your people start at Hated, and that never changes."):format(ns.FactionSide(faction.id)), faded = true })
	elseif known and known.reaction then
		local from, to = known.currentReactionThreshold or 0, known.nextReactionThreshold or 0
		Add(main, { bar = known.currentStanding - from, max = to - from, label = to > from and ("%s: %d / %d"):format(StandingName(known.reaction), known.currentStanding - from, to - from) or StandingName(known.reaction) })
		local watched = ns.WatchedFaction()
		local isWatched = watched and watched.id == faction.id
		Add(main, {
			name = isWatched and "Watched" or "Watch this faction",
			sub = isWatched and "Its bar sits under your level on Today. Click to stop." or "Puts its bar under your level on Today.",
			texture = "Interface\\Icons\\INV_Misc_Spyglass_03",
			gray = not isWatched,
			onClick = function()
				ns.ToggleWatchedFaction(faction.id)
			end,
		})
	else
		Add(main, { text = "You have not met them yet.", faded = true })
	end
	local quests = {}
	for _, option in ipairs(forMe and ns.InterestOptions(ns.INTEREST.factions) or {}) do -- no reputation to win otherwise
		if option.name == ns.FactionName(faction.id) then
			for _, quest in ipairs(ns.FindQuests(option, "", false)) do
				if quest.state ~= "done" then
					table.insert(quests, quest)
				end
			end
		end
	end
	for _, group in ipairs({ { "active", "In your log" }, { "ready", "Quests to pick up" }, { "later", "Later quests" } }) do
		local list = {}
		for _, quest in ipairs(quests) do
			if quest.state == group[1] then
				table.insert(list, quest)
			end
		end
		AddList(main, group[2], "faction" .. faction.id .. group[1], list, function(quest)
			return ns.QuestEntry(quest.id, quest.state, quest.note .. (quest.reason and " - " .. quest.reason or ""))
		end, 10)
	end
	AddList(main, "Reputation for kills", "faction" .. faction.id .. "hunts", forMe and Hunts(faction.id) or {}, function(hunt)
		return WithSpot(spots, ns.LoreEntry(hunt.creature, "+" .. hunt.amount), hunt.creature)
	end, 10)
	for _, reward in ipairs(faction.rewards) do
		AddList(more, reward.standing > 0 and "Rewards at " .. StandingName(reward.standing + 1) or "Rewards", "faction" .. faction.id .. "rewards" .. reward.standing, reward.items, function(itemID)
			return ItemLink(itemID)
		end, 10)
	end
	if #more == 0 then
		Add(more, { text = "No rewards are known for this faction.", faded = true })
	end
	return main, more, spots
end

-- Rows a page entry takes, roughly: a chart is tall.
local function Weight(row)
	return (row.chart or row.points) and 5 or 1
end

-- When nothing goes on the right page, the later sections of the left one move there,
-- so a long page is not squeezed into one half of the book.
local function Balance(main, more)
	if #more > 0 then
		return main, more
	end
	local total, before, best, bestGap, seen = 0, 0, nil, math.huge, 0
	for _, row in ipairs(main) do
		total = total + Weight(row)
	end
	for index, row in ipairs(main) do
		if row.heading then
			seen = seen + 1
			local gap = math.abs(total - 2 * before)
			if seen > 1 and gap < bestGap then
				best, bestGap = index, gap
			end
		end
		before = before + Weight(row)
	end
	if not best or total < 16 then
		return main, more
	end
	for index = best, #main do
		table.insert(more, main[index])
		main[index] = nil
	end
	return main, more
end

function ns.LorePage(entry)
	local main, more, spots = PAGE[entry.kind](entry)
	main, more = Balance(main, more)
	return main, more, spots
end

-- Bosses of a dungeon with their loot, for the dungeon's own page.
-- An instance's bosses in the game's order, those the data knows: { { id, loot = { itemID } } }.
function ns.InstanceBosses(dungeon)
	local list = {}
	for id, loot in (ns.BOSSES[dungeon.name] or ""):gmatch("(%d+):([%d/]*)") do
		if ns.Lore("creature", tonumber(id)) then
			local items = {}
			for itemID in loot:gmatch("%d+") do
				table.insert(items, tonumber(itemID))
			end
			table.insert(list, { id = tonumber(id), loot = items, count = #items })
		end
	end
	return list
end

-- A boss's page: its art and story, what it does in a fight, its own loot, the rest it drops.
-- index: its place among the instance's bosses.
-- The chest an encounter leaves in a dungeon, for a boss with no loot of its own: one whose name
-- ("Four Horsemen Chest") the boss's name or the first sentence of its story names: "Thane
-- Korth'azz is one of the Four Horsemen". Later sentences name too much ("the Firelord").
function ns.BossChest(dungeonName, bossName, story)
	local told = (story or ""):gsub('^"[^\n]*"%s*', "") -- past an opening quote
	local text = (bossName or "") .. " " .. (told:match("^[^.!?]*") or "")
	for id, record in ipairs(ns.OBJECTS) do
		local name, _, place = strsplit(";", record)
		local key = place == dungeonName and (name:match("^(.-) Chest$") or name:match("^Cache of the (.+)$"))
		if key and #key >= 4 and text:find(key, 1, true) and #ns.Drops(ns.Lore("object", id)) > 0 then
			return ns.Lore("object", id)
		end
	end
end

function ns.BossPage(dungeon, index)
	local bosses = ns.InstanceBosses(dungeon)
	local boss = bosses[index]
	local creature = boss and ns.Lore("creature", boss.id)
	if not creature then
		return {}
	end
	local main = {
		{ icon = "common-icon-backarrow", name = "Back to " .. dungeon.name, sub = "Its entrance, lore and bosses", onClick = function()
			ns.CloseBoss()
		end },
	}
	if ns.BOSS_ART and ns.BOSS_ART[boss.id] then
		Add(main, { picture = "Interface\\AddOns\\Journal\\Media\\Bosses\\" .. boss.id })
	end
	Add(main, { title = creature.name })
	local about = { ("%s, %s, boss %d of %d"):format(creature.low > 0 and LevelText(creature) or "Boss", dungeon.name, index, #bosses) }
	if creature.money > 0 then
		table.insert(about, ("Carries about %s in coins"):format(ns.MoneyThen(creature.money)))
	end
	Add(main, { text = table.concat(about, "\n"), faded = true })
	local story = ns.BOSS_LORE and ns.BOSS_LORE[boss.id]
	if story then
		ns.AddLoreText(main, "boss " .. boss.id, story)
	end
	AddSpells(main, creature)
	-- Its own loot first, with the chance players counted; then the rest of what it drops.
	local own, drops, mine, rest = {}, ns.Drops(creature), {}, {}
	for _, itemID in ipairs(boss.loot) do
		own[itemID] = true
	end
	for _, drop in ipairs(drops) do -- { itemID, chance, sample, amount }
		local itemID = drop[1]
		table.insert(own[itemID] and mine or rest, drop)
		if own[itemID] then
			own[itemID] = "listed"
		end
	end
	for _, itemID in ipairs(boss.loot) do
		if own[itemID] == true then -- its own, with no chance counted
			table.insert(mine, { itemID })
			own[itemID] = "listed"
		end
	end
	local function ChestOf(other)
		local record = other and ns.Lore("creature", other.id)
		return record and #other.loot == 0 and ns.BossChest(dungeon.name, record.name, ns.BOSS_LORE and ns.BOSS_LORE[other.id])
	end
	local chest = #mine == 0 and ChestOf(boss)
	if #mine == 0 and not chest then -- between two who share a chest, it is one of them
		local before, after = ChestOf(bosses[index - 1]), ChestOf(bosses[index + 1])
		chest = before and after and before.id == after.id and before or nil
	end
	if chest then -- an encounter's loot in a chest: the Four Horsemen's, the Firelord's cache
		AddLoot(main, "Loot, from the " .. chest.name, "boss" .. boss.id .. "chest", ns.Drops(chest), nil, 30, true) -- the heading says where it comes from
	else
		AddLoot(main, "Loot", "boss" .. boss.id .. "loot", mine, nil, 30, true)
	end
	AddLoot(main, "Also drops", "boss" .. boss.id .. "drops", rest, nil, 6)
	local reps = {}
	for _, rep in ipairs(creature.rep) do
		if ns.IsFactionForMe(rep.faction) then
			table.insert(reps, rep)
		end
	end
	if #reps > 0 then
		Add(main, { heading = "Reputation for a kill" })
		for _, rep in ipairs(reps) do
			Add(main, RepLink(rep))
		end
	end
	local _, needed, neededDrops = ns.QuestsWith(creature)
	AddQuestList(main, "Quests that need it killed", "creature" .. creature.id .. "needed", needed)
	AddQuestList(main, "Quests that need what it drops", "creature" .. creature.id .. "drops", neededDrops)
	Add(main, { icon = "communities-icon-searchmagnifyingglass", name = "Everything about it", sub = "Its full page in Lookup", onClick = function()
		ns.OpenLore("creature", creature.id)
	end })
	return main
end

function ns.BossEntries(dungeon)
	local entries = {}
	local list = ns.InstanceBosses(dungeon)
	AddList(entries, "Bosses", "bosses" .. dungeon.name, list, function(boss)
		local creature = ns.Lore("creature", boss.id)
		if creature then
			local link = ns.LoreEntry(creature)
			local index = 0
			for at, listed in ipairs(list) do
				index = listed == boss and at or index
			end
			link.onClick = function() -- its page, in the book
				ns.OpenBoss(dungeon, index)
			end
			local parts = {}
			table.insert(parts, creature.low > 0 and LevelText(creature) or nil)
			table.insert(parts, boss.count > 0 and boss.count .. " special drops" or nil)
			link.sub = #parts > 0 and table.concat(parts, ", ") or nil
			return link
		end
	end, 14)
	return entries
end

-- Getting in: the keys an instance needs and the quests that attune you to it, each with
-- where you stand. A key from a quest names it; any other key says where it drops.
function ns.GettingInEntries(dungeon)
	local entries, attune = {}, {}
	-- Quests of one name are one attunement at different standings: the one done, or else the first open.
	local byTitle = {}
	for _, questID in ipairs(dungeon.attune or {}) do
		if ns.IsEligible(questID) then
			local title = ns.QuestTitle(questID)
			local index, state = byTitle[title], ns.QuestState(questID)
			if not index then
				table.insert(attune, questID)
				byTitle[title] = #attune
			elseif state == "done" or (state ~= "closed" and ns.QuestState(attune[index]) == "closed") then
				attune[index] = questID
			end
		end
	end
	if #(dungeon.keys or {}) + #attune == 0 then
		return entries
	end
	Add(entries, { heading = "Getting in" })
	for _, itemID in ipairs(dungeon.keys) do
		local item = ns.LoreItem(itemID)
		local link = item and ns.PursuitEntry(item) or ItemLink(itemID)
		local quests = ns.QuestsForItem(itemID)
		local isHeld = C_Item.GetItemCount(itemID, true) > 0
		if isHeld then
			link.sub = "You have it"
		elseif #quests > 0 then
			link.sub = "Reward from " .. table.concat((function()
				local titles = {}
				for _, questID in ipairs(quests) do
					table.insert(titles, (ns.QuestTitle(questID)))
				end
				return titles
			end)(), " or ")
		end
		Add(entries, link)
		for _, questID in ipairs(isHeld and {} or quests) do
			Add(entries, ns.QuestEntry(questID))
		end
	end
	if #attune > 1 then
		Add(entries, { text = "Any one of these quests attunes you.", faded = true })
	end
	for _, questID in ipairs(attune) do
		Add(entries, ns.QuestEntry(questID))
	end
	return entries
end

-- The pinned items, creatures, recipes and factions as journal rows.
local function PursuitText(entry)
	if entry.kind == "item" then
		local count = C_Item.GetItemCount(entry.id, true)
		local source = BestToHunt(ns.Sources(entry.id).creatures)[1]
		local creature = source and ns.Lore("creature", source[1])
		local have = count > 0 and ("You have %d. "):format(count) or ""
		-- Where to get it at your level first: the best farm, or the best dungeon for disenchanting.
		local farm = FarmZones(ns.Sources(entry.id).creatures)[1]
		if farm and farm.creature then
			return ("%s%s in %s: %s a kill"):format(have, farm.creature.name, farm.name, ChanceText(tonumber(("%.2g"):format(farm.chance))))
		end
		local run = #ns.Sources(entry.id).dust > 0 and DustDungeons(ns.LoreItem(entry.id))[1]
		if run then
			return ("%sDisenchant loot from %s: about %.1f a run"):format(have, run.name, run.perRun)
		end
		if creature then
			return ("%s%s, %s: %s"):format(have, creature.name, PlaceText(creature), ChanceText(source[2], source[3]))
		end
		return have .. SUB.item(entry)
	elseif entry.kind == "recipe" then
		local missing = {}
		for _, reagent in ipairs(entry.reagents) do
			local left = reagent[2] - C_Item.GetItemCount(reagent[1], true)
			if left > 0 then
				local name = ns.LoreItemName(reagent[1])
				if not name then
					return nil -- the line comes when the game has loaded the name
				end
				table.insert(missing, ("%d %s"):format(left, name))
			end
		end
		return #missing > 0 and "Still needs " .. table.concat(missing, ", ") or "You have all the materials"
	elseif entry.kind == "faction" then
		local faction = C_Reputation.GetFactionDataByID(entry.id)
		local to = faction and faction.nextReactionThreshold or 0
		if faction and faction.reaction and faction.reaction < 8 and to > faction.currentStanding then
			return ("%s, %d to %s"):format(StandingName(faction.reaction), to - faction.currentStanding, StandingName(faction.reaction + 1))
		end
	end
	return SUB[entry.kind](entry)
end

function ns.PursuitEntry(entry)
	local value = entry.kind == "item" and ns.Value(entry.id) or 0
	local link = ns.LoreEntry(entry, value > 0 and ns.Money(value) or nil)
	link.sub = PursuitText(entry)
	return link
end

StaticPopupDialogs.JOURNAL_LINK = {
	text = "%s\nPress Ctrl+C to copy the link.", button1 = CLOSE, hasEditBox = true, editBoxWidth = 320, timeout = 0, whileDead = true, hideOnEscape = true,
	OnShow = function(self, link)
		local box = self.GetEditBox and self:GetEditBox() or self.editBox
		box:SetText(link)
		box:SetFocus()
		box:HighlightText()
	end,
	EditBoxOnEscapePressed = function(box)
		box:GetParent():Hide()
	end,
	EditBoxOnEnterPressed = function(box)
		box:GetParent():Hide()
	end,
}
