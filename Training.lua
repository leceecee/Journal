-- What the class trainer has for you now and soon, your class quests, and what else there is
-- to do in a city while you are there. Spells, costs and ranks come from What's Training's
-- WoW Forever data (Data/ClassSpells.lua); which spells you know comes from the game.
local _, ns = ...

local SOON = 2 -- levels ahead that count as "coming up"
local LATER_LEVELS = 3 -- trainer levels listed ahead on the training page
local CLASS_QUEST_AHEAD = 5
local HONORED = 6 -- Forever's trainers give 10% off from Honored on
local DISCOUNT = 0.9

-- The cities whose class trainers a faction stands for.
local CITY_OF = { [76] = 1454, [68] = 1458, [81] = 1456, [72] = 1453, [47] = 1455, [54] = 1455, [69] = 1457 }
local CAPITALS = { [1453] = true, [1454] = true, [1455] = true, [1456] = true, [1457] = true, [1458] = true }

local function Add(entries, entry)
	table.insert(entries, entry)
end

local function MyClass()
	local _, class, classID = UnitClass("player")
	return class, classID
end

local groupOf -- [spellID] = { ranks }, for the player's class
local function Groups(class)
	if not groupOf then
		groupOf = {}
		for _, group in ipairs((ns.CLASS_SPELLS[class] or {}).groups or {}) do
			for _, id in ipairs(group) do
				groupOf[id] = group
			end
		end
	end
	return groupOf
end

-- Known, or replaced by a higher rank the game shows instead.
local function IsKnown(spellID, class)
	if IsPlayerSpell(spellID) or (C_SpellBook and C_SpellBook.IsSpellKnown and C_SpellBook.IsSpellKnown(spellID)) then
		return true
	end
	local group = Groups(class)[spellID]
	if not group then
		return false
	end
	local found = false
	for _, id in ipairs(group) do
		if id == spellID then
			found = true
		elseif found and (IsPlayerSpell(id) or (C_SpellBook and C_SpellBook.IsSpellKnown and C_SpellBook.IsSpellKnown(id))) then
			return true
		end
	end
	return false
end

local function SpellText(spellID)
	local info = C_Spell and C_Spell.GetSpellInfo and C_Spell.GetSpellInfo(spellID)
	local rank = C_Spell and C_Spell.GetSpellSubtext and C_Spell.GetSpellSubtext(spellID)
	return info and info.name, info and info.iconID, rank ~= "" and rank or nil
end

-- Cities where the class trainers give you 10% off.
local function Discounts(class)
	local cities = {}
	local side = UnitFactionGroup("player")
	for _, factionID in ipairs(((ns.TRAINER_FACTIONS or {})[class] or {})[side] or {}) do
		local faction = C_Reputation.GetFactionDataByID(factionID)
		if faction and faction.reaction and faction.reaction >= HONORED then
			table.insert(cities, faction.name)
		end
	end
	return cities
end

-- { ready = { spell }, waiting = { spell }, soon = { spell }, later = { [level] = { spell } }, cost,
--   nextLevel, discounts, pet = { spell } }. spell = { id, level, cost, name, icon, rank, note }
-- pet: the highest rank of each pet trainer skill at your level. The game does not say which a
-- hunter has bought, so they are listed apart and never counted as spells to learn.
function ns.Training()
	local class = MyClass()
	local race, side, level = select(3, UnitRace("player")), UnitFactionGroup("player"), UnitLevel("player")
	local result = { ready = {}, waiting = {}, soon = {}, later = {}, cost = 0, discounts = Discounts(class), pet = {} }
	local petBest = {}
	local names, learnable = {}, {} -- learnable: can be learned on this visit, so the next rank can too
	for _, entry in ipairs(ns.CLASS_SPELLS[class] or {}) do
		local spellLevel, id, cost = entry[1], entry[2], entry[3]
		local fits = (not entry.race or entry.race == race) and (not entry.side or entry.side == side)
			and (not entry.talent or IsKnown(entry.talent, class))
		local name, icon, rank = SpellText(id)
		if entry.pet then
			if fits and name and spellLevel <= level and (not petBest[name] or petBest[name].level < spellLevel) then
				petBest[name] = { id = id, level = spellLevel, cost = cost, name = name, icon = icon, rank = rank }
			end
			fits = false
		end
		-- A spell the game does not have is not taught here, whatever the list says.
		if fits and name and not IsKnown(id, class) then
		names[id] = name .. (rank and (" (" .. rank .. ")") or "")
			local spell = { id = id, level = spellLevel, cost = cost, name = name, icon = icon, rank = rank }
			for _, needed in ipairs(entry.need or {}) do
				if not IsKnown(needed, class) and not learnable[needed] then
					spell.note = "After " .. (names[needed] or SpellText(needed) or "an earlier rank")
				elseif learnable[needed] then
					spell.after = names[needed]
				end
			end
			if entry.skill then
				spell.note = (spell.note and spell.note .. ", " or "") .. ("needs %s %d"):format(ns.SKILL_NAMES and ns.SKILL_NAMES[entry.skill[1]] or "skill", entry.skill[2])
			end
			if spellLevel <= level then
				table.insert(spell.note and result.waiting or result.ready, spell)
				if not spell.note then
					result.cost = result.cost + cost
					learnable[id] = true
				end
			elseif spellLevel <= level + SOON then
				table.insert(result.soon, spell)
			end
			if spellLevel > level then
				result.later[spellLevel] = result.later[spellLevel] or {}
				table.insert(result.later[spellLevel], spell)
				result.nextLevel = math.min(result.nextLevel or spellLevel, spellLevel)
			end
		end
	end
	for _, spell in pairs(petBest) do
		table.insert(result.pet, spell)
	end
	table.sort(result.pet, function(a, b) return a.name < b.name end)
	return result
end

-- Spells a quest teaches instead of a trainer, for your class and race, that you do not know yet and
-- can reach within the coming levels: { { id, name, icon, rank, level, questID, state, reason } }.
function ns.QuestSpells()
	local class = MyClass()
	local race, level = select(3, UnitRace("player")), UnitLevel("player")
	local found, seen = {}, {}
	for _, way in ipairs((ns.QUEST_SPELLS or {})[class] or {}) do
		local id, wayLevel, questID = way[1], way[2], way.quests[#way.quests]
		local fits = false
		for _, wanted in ipairs(way.races) do
			fits = fits or wanted == race
		end
		local name, icon, rank = SpellText(id)
		if fits and name and not seen[id] and not IsKnown(id, class) and wayLevel <= level + CLASS_QUEST_AHEAD then
			local state, reason = ns.QuestState(questID)
			if state ~= "done" and state ~= "closed" then
				seen[id] = true
				table.insert(found, { id = id, name = name, icon = icon, rank = rank, level = wayLevel, questID = questID, state = state, reason = reason })
			end
		end
	end
	table.sort(found, function(a, b) return a.level < b.level or a.level == b.level and a.name < b.name end)
	return found
end

-- The demons a warlock can summon, by the name the grimoires use.
local SUMMONS = { Imp = 688, Voidwalker = 697, Succubus = 712, Incubus = 713, Felhunter = 691 }

-- The best grimoire of each demon skill at your level, for the demons you can summon. As with a
-- hunter's pet, the game does not say which a demon already knows. { { itemID, name, level, cost, demon } }
function ns.Grimoires()
	local found, best = {}, {}
	if MyClass() ~= "WARLOCK" then
		return found
	end
	local level = UnitLevel("player")
	for _, tome in ipairs(ns.WARLOCK_TOMES or {}) do
		local tomeLevel, itemID, cost, demon = tome[1], tome[2], tome[3], tome[4]
		if tomeLevel <= level and SUMMONS[demon] and IsPlayerSpell(SUMMONS[demon]) then
			local name = ns.LoreItemName(itemID) -- every tome is in the data
			local key = demon .. ":" .. name:gsub("%s*%(Rank %d+%)", "")
			if not best[key] or best[key].level < tomeLevel then
				best[key] = { itemID = itemID, name = name, level = tomeLevel, cost = cost, demon = demon }
			end
		end
	end
	for _, tome in pairs(best) do
		table.insert(found, tome)
	end
	table.sort(found, function(a, b) return a.demon < b.demon or a.demon == b.demon and a.name < b.name end)
	return found
end

-- What a price comes to with the discount, as text: "4g 20s, or 3g 78s from trainers of Undercity".
local function CostText(cost, discounts)
	if cost <= 0 then
		return "Free"
	elseif #discounts == 0 then
		return ns.Money(cost)
	end
	return ("%s, or %s from trainers of %s"):format(ns.Money(cost), ns.MoneyThen(math.floor(cost * DISCOUNT)), table.concat(discounts, " or "))
end
ns.TrainingCostText = CostText

-- A quest open to a few classes is a class quest; one open to most of them is not.
local MAX_CLASSES = 3
local function ClassCount(mask)
	local count = 0
	while mask > 0 do
		count, mask = count + mask % 2, math.floor(mask / 2)
	end
	return count
end

-- Class quests you can take now, have in your log, or reach within a few levels.
function ns.ClassQuests()
	local _, classID = MyClass()
	local bit = classID and 2 ^ (classID - 1) or 0
	local level, found = UnitLevel("player"), { ready = {}, active = {}, soon = {} }
	for questID, info in pairs(ns.QUEST_INFO) do
		local mask = info[5]
		if mask and mask % (2 * bit) >= bit and ClassCount(mask) <= MAX_CLASSES and ns.IsEligible(questID) and not info[7] then
			local state = ns.QuestState(questID)
			if state == "ready" then
				table.insert(found.ready, questID)
			elseif state == "active" then
				table.insert(found.active, questID)
			elseif state == "later" and (info[2] or 0) > level and (info[2] or 0) <= level + CLASS_QUEST_AHEAD then
				table.insert(found.soon, questID)
			end
		end
	end
	for _, list in pairs(found) do
		table.sort(list, function(a, b)
			return (ns.QUEST_INFO[a][2] or 0) < (ns.QUEST_INFO[b][2] or 0) or (ns.QUEST_INFO[a][2] or 0) == (ns.QUEST_INFO[b][2] or 0) and a < b
		end)
	end
	return found
end

-- The city to plan errands for: the one you are in, else the nearest where your class trains.
local function ErrandCity()
	local here = C_Map.GetBestMapForUnit("player")
	if here and CAPITALS[here] then
		return here
	end
	local class = MyClass()
	local continent, spot = nil, nil
	if here and C_Map.GetWorldPosFromMapPos and CreateVector2D then
		local position = C_Map.GetPlayerMapPosition(here, "player")
		if position then
			continent, spot = C_Map.GetWorldPosFromMapPos(here, position)
		end
	end
	local best, bestGap
	for _, factionID in ipairs(((ns.TRAINER_FACTIONS or {})[class] or {})[UnitFactionGroup("player")] or {}) do
		local city = CITY_OF[factionID]
		if city then
			local gap = 1e12
			if spot then
				local where, middle = C_Map.GetWorldPosFromMapPos(city, CreateVector2D(0.5, 0.5))
				gap = where == continent and middle and (middle.x - spot.x) ^ 2 + (middle.y - spot.y) ^ 2 or 1e11
			end
			if not bestGap or gap < bestGap then
				best, bestGap = city, gap
			end
		end
	end
	return best
end

local function TrainsHere(city)
	local class = MyClass()
	for _, factionID in ipairs(((ns.TRAINER_FACTIONS or {})[class] or {})[UnitFactionGroup("player")] or {}) do
		if CITY_OF[factionID] == city then
			return true
		end
	end
	return false
end

-- { city, spells (count, when the class trains there), recipes = { { recipe, way } },
--   pickups = { questIDs }, handins = { questIDs }, classQuests = { questIDs } }
function ns.Errands(training, classQuests)
	local city = ErrandCity()
	if not city then
		return nil
	end
	local errands = { city = city, spells = TrainsHere(city) and #training.ready or 0, recipes = {}, pickups = {}, handins = {}, classQuests = {} }
	for _, found in ipairs(ns.RecipesOnMap(city)) do
		if found.way.kind == "trainer" or found.way.kind == "vendor" then
			table.insert(errands.recipes, found)
		end
	end
	local zone = ns.ZoneByName(ns.MapName(city))
	for _, questID in ipairs(zone and zone.quests or {}) do
		local info = ns.QUEST_INFO[questID]
		if ns.QuestState(questID) == "ready" and not ns.IsEasy(info[2] or 0) then -- counted like the zone's page
			table.insert(errands.pickups, questID)
		end
	end
	for _, questID in ipairs(ns.AllLogQuests()) do
		local place = C_QuestLog.IsComplete(questID) and ns.FinishPlaces(questID)[1]
		if place and place.map == city then
			table.insert(errands.handins, questID)
		end
	end
	for _, questID in ipairs(classQuests.ready) do
		local place = ns.QuestPlaces(questID)[1]
		if place and place.map == city then
			table.insert(errands.classQuests, questID)
		end
	end
	errands.count = errands.spells + #errands.recipes + #errands.pickups + #errands.handins + #errands.classQuests
	return errands
end

-- "3 spells to learn, 2 recipes, 1 quest to hand in"
function ns.ErrandText(errands)
	local parts = {}
	for _, part in ipairs({
		{ errands.spells, "%d spell to learn", "%d spells to learn" },
		{ #errands.recipes, "%d recipe", "%d recipes" },
		{ #errands.handins, "%d quest to hand in", "%d quests to hand in" },
		{ #errands.classQuests, "%d class quest", "%d class quests" },
		{ #errands.pickups, "%d quest to pick up", "%d quests to pick up" },
	}) do
		if part[1] > 0 then
			table.insert(parts, (part[1] == 1 and part[2] or part[3]):format(part[1]))
		end
	end
	return table.concat(parts, ", ")
end

-- The page

local flows

local function SpellEntry(spell, discounts)
	return {
		texture = spell.icon,
		name = spell.name .. (spell.rank and (" (" .. spell.rank .. ")") or ""),
		sub = spell.note or (spell.cost > 0 and ns.Money(spell.cost) or "Free"), -- the discount is told once, above
		right = "level " .. spell.level,
		onEnter = function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetSpellByID(spell.id)
			GameTooltip:Show()
		end,
	}
end

local function AddQuestList(entries, heading, quests)
	if #quests == 0 then
		return
	end
	Add(entries, { heading = heading:format(#quests) })
	for _, questID in ipairs(quests) do
		Add(entries, ns.QuestEntry(questID))
	end
end

-- The menus: the spells in learning order or by name, and which parts each page shows.
local SPELL_SORTS = { { key = "level", title = "Level, in learning order" }, { key = "name", title = "Name" } }
local SPELL_ORDERS = {
	level = function(a, b)
		return a.level < b.level
	end,
	name = function(a, b)
		return a.name < b.name or a.name == b.name and a.level < b.level
	end,
}
local SPELL_SHOWS = {
	{ key = "ready", title = "Ready to learn" },
	{ key = "waiting", title = "Needs something first" },
	{ key = "later", title = "Coming levels" },
}

local function SpellChoices()
	return ns.ListChoices("training", "level")
end


function ns.ShowTraining()
	local class = MyClass()
	local className = UnitClass("player")
	local training, classQuests = ns.Training(), ns.ClassQuests()
	local level = UnitLevel("player")
	local isWide = ns.ui.IsWide()

	local spellChoices = SpellChoices()
	local hidden = spellChoices.hidden
	ns.SortBy(training.ready, spellChoices, SPELL_ORDERS)
	ns.SortBy(training.waiting, spellChoices, SPELL_ORDERS)
	local inOrder = spellChoices.sort == "level" and not spellChoices.isReversed
	local entries = { { title = "Training" } }
	local discountText = #training.discounts > 0 and (" Trainers of a faction you are Honored with give you 10%% off: %s."):format(table.concat(training.discounts, " and ")) or ""
	Add(entries, { text = ("What your %s trainer teaches, and when.%s"):format(className:lower(), discountText), faded = true })
	if not hidden.ready then
		Add(entries, { heading = ("Ready to learn (%d)"):format(#training.ready) })
		if #training.ready > 0 and inOrder then
			Add(entries, { text = "Learn them in this order: a later rank comes after the one before it.", faded = true })
		end
		for _, spell in ipairs(training.ready) do
			Add(entries, SpellEntry(spell, training.discounts))
		end
		if #training.ready == 0 then
			Add(entries, { text = training.nextLevel and ("You know everything your trainer has for level %d. More at level %d."):format(level, training.nextLevel) or "You know everything your trainer teaches.", faded = true })
		elseif #training.ready > 1 then
			Add(entries, { text = "Together: " .. CostText(training.cost, training.discounts), faded = true })
		end
	end
	if #training.waiting > 0 and not hidden.waiting then
		Add(entries, { heading = ("Needs something first (%d)"):format(#training.waiting) })
		for _, spell in ipairs(training.waiting) do
			Add(entries, SpellEntry(spell, training.discounts))
		end
	end
	if #training.pet > 0 and not hidden.ready then
		-- What the pet already knows, from its spellbook (Pets.lua).
		local petName, pet = ns.PetRecord()
		local rows, learned = {}, 0
		for _, spell in ipairs(training.pet) do
			local row = SpellEntry(spell, training.discounts)
			local rank = tonumber(spell.rank and spell.rank:match("(%d+)")) or 1
			local has = pet and pet.spells[spell.name]
			row.right = nil
			if has and has >= rank then
				learned = learned + 1
				row.right, row.dim = "Learned", true
			elseif has then
				row.sub = ("%s has rank %d. %s"):format(petName, has, row.sub)
			elseif pet then
				row.unknown = true
			end
			table.insert(rows, row)
		end
		table.sort(rows, function(a, b) return (a.dim and 1 or 0) < (b.dim and 1 or 0) end)
		Add(entries, { heading = ("From the pet trainer (%d of %d learned)"):format(learned, #training.pet) })
		Add(entries, { text = pet and ("The best rank of each skill for your level, as %s's spellbook shows it."):format(petName)
			or "The best rank of each skill for your level.", faded = true })
		for _, row in ipairs(rows) do
			Add(entries, row)
		end
	end
	if class == "HUNTER" and not hidden.ready then
		-- Abilities no trainer teaches: Beast Training passes on what tamed beasts knew (Beasts.lua).
		local petName, family, rows = ns.BeastLessons()
		if petName then
			Add(entries, { heading = ("What %s could learn from beasts"):format(petName) })
			Add(entries, { text = ("Tame a beast that knows a rank and fight beside it until you learn it. Then Beast Training teaches it to your %s once it is old enough."):format(family.name:lower()), faded = true })
			for _, row in ipairs(rows) do
				Add(entries, row)
			end
		end
	end
	local questSpells = ns.QuestSpells()
	if #questSpells > 0 and not hidden.ready then
		Add(entries, { heading = ("From class quests (%d)"):format(#questSpells) })
		for _, spell in ipairs(questSpells) do
			local quest = ns.QuestEntry(spell.questID, spell.state, spell.reason)
			Add(entries, {
				texture = spell.icon,
				name = spell.name .. (spell.rank and (" (" .. spell.rank .. ")") or ""),
				sub = ("%s: %s"):format(quest.name, ns.StateText(spell.state, spell.reason)),
				unknown = true,
				onClick = quest.onClick,
				onEnter = function(self)
					GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
					GameTooltip:SetSpellByID(spell.id)
					GameTooltip:Show()
				end,
			})
		end
	end
	local grimoires = ns.Grimoires()
	if #grimoires > 0 and not hidden.ready then
		-- What each demon already knows, from its spellbook the last time it was out (Pets.lua).
		local rows, learned = {}, 0
		for _, tome in ipairs(grimoires) do
			local skill, rank = tome.name:match("^Grimoire of (.-) %(Rank (%d+)%)$")
			skill, rank = skill or tome.name:match("^Grimoire of (.+)$"), tonumber(rank) or 1
			local demonName, demon = ns.PetRecord(tome.demon)
			local has = demon and skill and demon.spells[skill]
			local row = {
				texture = C_Item.GetItemIconByID(tome.itemID), itemID = tome.itemID,
				name = tome.name,
				sub = ("%s, %s"):format(tome.demon, ns.Money(tome.cost)),
				onEnter = function(self)
					ns.ItemTooltipOwner(self)
					GameTooltip:SetItemByID(tome.itemID)
					GameTooltip:Show()
				end,
			}
			if has and has >= rank then
				learned, row.right, row.dim = learned + 1, "Learned", true
			elseif has then
				row.sub = ("%s has rank %d. %s"):format(demonName, has, row.sub)
			elseif demon then
				row.unknown = true
			end
			table.insert(rows, row)
		end
		table.sort(rows, function(a, b) return (a.dim and 1 or 0) < (b.dim and 1 or 0) end)
		Add(entries, { heading = ("From the demon trainer (%d of %d learned)"):format(learned, #grimoires) })
		Add(entries, { text = "The best grimoire of each skill for your level, checked against each demon's spellbook.", faded = true })
		for _, row in ipairs(rows) do
			Add(entries, row)
		end
	end
	if isWide then
		flows[1]:Fill(entries, "training")
		entries = {}
	end
	local levels = {}
	for spellLevel in pairs(training.later) do
		table.insert(levels, spellLevel)
	end
	table.sort(levels)
	for index = 1, hidden.later and 0 or math.min(LATER_LEVELS, #levels) do
		local spells = training.later[levels[index]]
		local cost = 0
		for _, spell in ipairs(spells) do
			cost = cost + spell.cost
		end
		Add(entries, { heading = ("At level %d, %s in all"):format(levels[index], ns.MoneyThen(cost)) })
		for _, spell in ipairs(ns.SortBy(spells, spellChoices, SPELL_ORDERS)) do
			local row = SpellEntry(spell, training.discounts)
			row.right, row.dim, row.unknown = nil, true, true
			Add(entries, row)
		end
	end
	if #levels == 0 and isWide and not hidden.later then
		Add(entries, { text = "Nothing more to learn from your trainer.", faded = true })
	end
	flows[isWide and 3 or 1]:Fill(entries, "training")

	entries = {}
	do
		Add(entries, { title = "Class quests" })
		AddQuestList(entries, "In your log (%d)", classQuests.active)
		AddQuestList(entries, "Ready to pick up (%d)", classQuests.ready)
		AddQuestList(entries, "Coming up (%d)", classQuests.soon)
	end
	if #classQuests.active + #classQuests.ready + #classQuests.soon == 0 then
		Add(entries, { text = ("No %s quests for you right now or in the next %d levels."):format(className:lower(), CLASS_QUEST_AHEAD), faded = true })
	end
	-- The right page is the class's own quests only: errands in a city (recipes, other quests)
	-- are the city's page on the World tab.
	flows[2]:Fill(entries, "classquests")
end

function ns.CreateTraining(body)
	local panel = CreateFrame("Frame", nil, body)
	panel:SetAllPoints()
	flows = { ns.CreateFlow(panel), ns.CreateFlow(panel), ns.CreateFlow(panel) }
	panel.flows = flows
	flows[1]:SetMenu(function(root)
		ns.MenuSorts(root, SpellChoices(), SPELL_SORTS, ns.ShowTraining)
		root:CreateDivider()
		ns.MenuShows(root, SpellChoices(), SPELL_SHOWS, ns.ShowTraining)
	end)
	function panel.Layout()
		local isWide = ns.ui.IsWide()
		local count = isWide and 2 or 1
		flows[1]:Place("left", 1, count, ns.ui.VIEWS_HEIGHT)
		flows[2]:Place("right", 1, 1)
		flows[3]:Place("left", 2, 2)
		flows[3].scroll:SetShown(isWide)
	end
	return panel
end

-- For the home page: the trainer, at a glance.
function ns.TrainerTile()
	local training = ns.Training()
	local tile = { texture = "Interface\\Icons\\INV_Misc_Book_11", onClick = function()
		ns.OpenTab("training")
	end }
	if #training.ready > 0 then
		tile.value, tile.label = ("%d to learn"):format(#training.ready), ns.Money(training.cost)
		tile.tip = {}
		for index, spell in ipairs(training.ready) do
			if index > 8 then
				table.insert(tile.tip, ("and %d more"):format(#training.ready - 8))
				break
			end
			table.insert(tile.tip, spell.name .. (spell.rank and (" (" .. spell.rank .. ")") or "") .. ", " .. ns.Money(spell.cost))
		end
		if #training.discounts > 0 then
			table.insert(tile.tip, ("Trainers of a faction you are Honored with give you 10%% off: %s."):format(table.concat(training.discounts, " and ")))
		end
	else
		tile.value = "Up to date"
		tile.label = training.nextLevel and ("next spells at level %d"):format(training.nextLevel) or "nothing more to learn"
		tile.dim = true
		tile.tip = { "Your trainer has nothing new for you yet." }
	end
	return tile, training
end
