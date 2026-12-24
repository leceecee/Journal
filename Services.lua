-- Services: what this character sells (portals, water and food, enchants, crafted goods), the people
-- who ask for them in chat, and what that earns. A request is only answered when it names something
-- this character can really provide right now, with a party invite. Crafts are answered only with the
-- invite; the portal shop (Shop/) whispers and advertises only as its settings allow, all off at first.
-- What people ask for that you cannot do yet is counted, so you know which recipes would sell; the
-- words of whispers are never kept. Nobody is invited until you turn a service on.
local _, ns = ...

local ENCHANTING = 333
local GATHERING = { [182] = true, [186] = true, [393] = true, [356] = true } -- herbs, ore, skins, fish: nothing to make
local INVITE_AGAIN = 60 -- seconds before the same person may be invited again
local QUIET_AFTER_DECLINE = 1800
local CUSTOMER_TIME = 3600 -- a trade within this long after asking is a sale
local ASK_AGAIN = 6 * 3600 -- the same person asking again within this long is not counted again
local MAX_RECENT, MAX_SALES = 40, 400
local KEEP_HEARD = 30 * 86400 -- requests heard are forgotten after a month

-- Words

local function Set(text)
	local set = {}
	for word in text:gmatch("%S+") do
		set[word] = true
	end
	return set
end

local BUY = Set("wtb wb lf lfe need needs looking buying want wanted")
local ASK = Set("any anyone anybody someone somebody can could pls plz please pay paying tip tipping get")
local SELL = Set("wts selling sell sells offering lfw service services customers")
local GROUP = Set("lfg tank tanks heal heals healer healers dps group grp raid guild recruiting")
local NEGATE = Set("not dont except without")
local FROM = Set("from in at")
local PORTAL = Set("port ports portal portals porting teleport tele tp")
local WATER = Set("water waters watter wather watr wtr drink drinks")
local FOOD = Set("food foods bread breads muffin muffins cinnamon sourdough pumpernickel rye")
local NOT_SUPPLY = Set("breathing breath walking walk elemental elementals ele elixir potion pot totem shield flask essence globe")
local ENCHANT = Set("enchant enchants ench enchanter enchanters enchanting chant chanter chanters")
local TIERS = Set("minor lesser greater superior major mighty")
-- Joined so that each is one word, as players write them both ways.
local JOINED = {
	{ "thunder bluff", "thunderbluff" }, { "under city", "undercity" }, { "storm wind", "stormwind" },
	{ "iron forge", "ironforge" }, { "two hand", "2h" }, { "2 hand", "2h" }, { "two handed", "2h" }, { "2 handed", "2h" },
	{ "spell power", "spellpower" }, { "healing power", "healingpower" }, { "icy chill", "icychill" },
	{ "off hand", "offhand" }, -- not "hand", which is gloves
}
-- The short ways of writing a word of an enchant's name.
local SHORT = {
	agility = "agi agil agility", strength = "str strength", stamina = "stam sta stamina", intellect = "int intel intellect",
	spirit = "spi spr spirit", defense = "def defense", health = "hp health", mana = "mp mana", stats = "stats stat",
	resistance = "res resist resistance", spellpower = "spellpower sp", healingpower = "healingpower healing heal",
}
local SHORT_WORDS = {}
for word, forms in pairs(SHORT) do
	SHORT_WORDS[word] = Set(forms)
end
-- Other words players write for one in an enchant's name, counted only when the line names the slot:
-- "fire on weapon" is Fiery Weapon, but "fire" alone is as likely Fire Resistance or Fire Power.
local WITH_SLOT = { fiery = Set("fire"), icychill = Set("icy") }
-- Other spellings of a word only one enchant has, counted always: "lifesteal" is Lifestealing.
local ALSO = { lifestealing = Set("lifesteal"), demonslaying = Set("demonslayer") }
local SLOTS = {
	chest = Set("chest robe"), bracer = Set("bracer bracers wrist wrists bracelet"), boots = Set("boots boot feet"),
	gloves = Set("gloves glove hands hand"), cloak = Set("cloak back cape"), shield = Set("shield"),
	weapon = Set("weapon wep weap wpn 1h mh"), ["2h weapon"] = Set("2h 2hander staff"),
	necklace = Set("necklace neck amulet"), ["off-hand"] = Set("offhand"),
}

-- A chat line as plain words: no colours or links, lower case, joined names. Returns the words, the
-- text between single spaces, and the ids of linked items and enchants.
local function Clean(text)
	local links = {}
	for kind, id in text:gmatch("|H(%a+):(%d+)") do
		table.insert(links, { kind = kind, id = tonumber(id) })
	end
	text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h%[(.-)%]|h", "%1")
	text = " " .. text:lower():gsub("'", ""):gsub("[^%w%+]+", " ") .. " "
	text = text:gsub("%+", " ")
	for _, pair in ipairs(JOINED) do
		text = text:gsub(" " .. pair[1] .. " ", " " .. pair[2] .. " ")
	end
	local words = {}
	for word in text:gmatch("%S+") do
		table.insert(words, word)
	end
	return words, " " .. table.concat(words, " ") .. " ", links
end

local function HasAny(words, set)
	for _, word in ipairs(words) do
		if set[word] then
			return true
		end
	end
	return false
end

-- How a line asks: "buy" for someone after something, "sell" for an advert, nil for anything else.
local function Intent(words, text, isWhisper)
	if HasAny(words, SELL) or text:find(" i can ") then
		return "sell"
	elseif HasAny(words, GROUP) or text:find(" lf%dm ") then
		return nil -- a group looking for players
	elseif isWhisper or HasAny(words, BUY) or HasAny(words, ASK) then
		return "buy"
	end
end

-- Portals

-- key, spell, the names players use, and short names that only count after "to" or a portal word.
local PORTALS = {
	{ key = "stormwind", name = "Stormwind", spell = 10059, words = Set("stormwind stormwin sw") },
	{ key = "ironforge", name = "Ironforge", spell = 11416, words = Set("ironforge ironforg"), weak = Set("if forge") },
	{ key = "darnassus", name = "Darnassus", spell = 11419, words = Set("darnassus darnasus darna"), weak = Set("darn") },
	{ key = "orgrimmar", name = "Orgrimmar", spell = 11417, words = Set("orgrimmar orgrimar ogrimmar orgri ogri ogrim org ogg"), weak = Set("og") },
	{ key = "undercity", name = "Undercity", spell = 11418, words = Set("undercity uc") },
	{ key = "thunderbluff", name = "Thunder Bluff", spell = 11420, words = Set("thunderbluff tb"), weak = Set("thunder bluff") },
}
ns.SERVICE_PORTALS = PORTALS

local function Knows(spellID)
	return (C_SpellBook.IsSpellKnown and C_SpellBook.IsSpellKnown(spellID)) or (IsPlayerSpell and IsPlayerSpell(spellID)) or false
end

-- Towns people ask to be fetched from: someone there is not in your city. From PortalShop's list;
-- the short ones only count after "from", "in" or "at".
local TOWNS = Set("razorhill crossroads crossroad xroads xroad taurajo bloodhoof sunrock splintertree zoramgar freewind "
	.. "shadowprey mojache brackenwall valormok bloodvenom gadgetzan gadgetzen everlook cenarionhold dolanaar auberdine astranaar "
	.. "nijels nijel feathermoon sepulcher sepulchre tarrenmill hammerfall kargath gromgol bootybay revantusk goldshire lakeshire "
	.. "darkshire kharanos thelsamar menethil southshore")
local WEAK_TOWNS = Set("ratchet splinter gadget brill tm tarren bb booty")
local LEAD_IN = Set("to 2")

local function CityOf(word, isAfterTo, count)
	for _, portal in ipairs(PORTALS) do
		if portal.words[word] or (portal.weak and portal.weak[word] and (isAfterTo or count == 1)) then
			return portal
		end
	end
end

-- The cities asked for, and where the asker is leaving from: a city ("from org", "org to uc"), a
-- town ("from xroads"), or nil when they do not say.
local function PortalsIn(words)
	local found, cities, isAfterTo = {}, {}, false
	for index, word in ipairs(words) do
		cities[index] = CityOf(word, isAfterTo, #words)
		isAfterTo = LEAD_IN[word] or PORTAL[word] or false
	end
	local origin
	for index, word in ipairs(words) do
		local before = words[index - 1] or ""
		local city = cities[index]
		if city and (FROM[before] or (LEAD_IN[words[index + 1] or ""] and cities[index + 2] and cities[index + 2] ~= city)) then
			origin = origin or city -- "from org", "org to uc"
		elseif not city and (TOWNS[word] or (WEAK_TOWNS[word] and FROM[before])) then
			origin = origin or "town"
		end
	end
	for index, word in ipairs(words) do
		local city = cities[index]
		if city and city ~= origin and not NEGATE[words[index - 1] or ""] then -- "not uc"
			found[city] = true
		end
	end
	local list = {}
	for _, portal in ipairs(PORTALS) do
		table.insert(list, found[portal] and portal or nil)
	end
	return list, origin
end

-- The city you stand in: no portal to it is sold there, and people there are the ones you can serve.
local function Here()
	local zone = (GetRealZoneText and GetRealZoneText() or ""):lower()
	for _, portal in ipairs(PORTALS) do
		if zone ~= "" and zone:find(portal.name:lower(), 1, true) then
			return portal
		end
	end
end
ns.ServiceHere = Here

-- Rune of Portals: each portal takes one, unless your portals are free (some find that out by
-- casting one; Journal notices, like PortalShop did).
local RUNE = 17032
local function Runes()
	local count = C_Item and C_Item.GetItemCount or GetItemCount
	return count and count(RUNE) or 0
end

local function RunesFree() -- the shop learns it as PortalShop did, by a portal that took no rune
	local shop = ns.Shop and ns.Shop.db
	return shop and shop.profile.runesFree == true or false
end

local function CanPort()
	return RunesFree() or Runes() > 0
end

-- Runes in your bags, whether portals cost one, and the count below which Journal warns you.
function ns.PortalRunes()
	local shop = ns.Shop and ns.Shop.db
	return Runes(), RunesFree(), shop and shop.profile.runeWarn or 2
end

-- Water and food

local CONJURED = {
	water = { { spell = 5504, item = 5350, level = 1 }, { spell = 5505, item = 2288, level = 5 }, { spell = 5506, item = 2136, level = 15 },
		{ spell = 6127, item = 3772, level = 25 }, { spell = 10138, item = 8077, level = 35 }, { spell = 10139, item = 8078, level = 45 },
		{ spell = 10140, item = 8079, level = 55 } },
	food = { { spell = 587, item = 5349, level = 1 }, { spell = 597, item = 1113, level = 5 }, { spell = 990, item = 1114, level = 15 },
		{ spell = 6129, item = 1487, level = 25 }, { spell = 10144, item = 8075, level = 35 }, { spell = 10145, item = 8076, level = 45 },
		{ spell = 28612, item = 22895, level = 55 } },
}
ns.SERVICE_CONJURED = CONJURED
local RANK_NAMES = { crystal = 55, sparkling = 45, mineral = 35, spring = 25, purified = 15, cinnamon = 55, sweet = 45, sourdough = 35, pumpernickel = 25, rye = 15 }
local TOP = Set("top best highest max")
local LEVEL_WORDS = Set("lvl lv level l lvls levels")
local RANK_LEVELS = { [5] = true, [15] = true, [25] = true, [35] = true, [45] = true, [55] = true }

-- The level of the best water or food this character can make, or 0.
function ns.ConjuredLevel(kind)
	local best = 0
	for _, rank in ipairs(CONJURED[kind]) do
		if Knows(rank.spell) then
			best = rank.level
		end
	end
	return best
end

-- The level of the rank a buyer means: "55 water", "water for 50" (the best they can drink: 45),
-- "crystal water", "best water". Nil when they do not say.
local function AskedLevel(words)
	for index, word in ipairs(words) do
		local attached = tonumber(word:match("^lv?l?(%d+)$") or word:match("^(%d+)lv?l?$") or "")
		local number = attached or tonumber(word)
		-- A level: "lvl 50", "55lvl", or a rank's own level before the word ("55 water"). "20 water" is how many.
		local isLevel = attached or (number and (LEVEL_WORDS[words[index - 1] or ""] or RANK_LEVELS[number]))
		if RANK_NAMES[word] then
			return RANK_NAMES[word]
		elseif TOP[word] then
			return 55
		elseif isLevel and number >= 5 and number <= 60 then
			return math.floor((number - 5) / 10) * 10 + 5 -- the best rank a player of that level can use
		end
	end
end

-- Recipes: enchants by slot and effect, other crafts by what they make

local enchants, products, productsByItem, enchantByID

local function EnchantWords(effect)
	local needs, tiers = {}, {}
	for word in (" " .. effect:lower():gsub("'", ""):gsub("[^%w]+", " ") .. " "):gsub(" spell power ", " spellpower "):gsub(" healing power ", " healingpower "):gsub(" icy chill ", " icychill "):gmatch("%S+") do
		if TIERS[word] then
			tiers[word] = true
		else
			table.insert(needs, word)
		end
	end
	return needs, tiers
end

local function BuildRecipes()
	enchants, products, productsByItem, enchantByID = {}, {}, {}, {}
	local effectCount = {}
	for id in pairs(ns.RECIPES) do
		local recipe = ns.Lore("recipe", id)
		if recipe and recipe.skill == ENCHANTING then
			local slot, effect = recipe.name:gsub("%s+", " "):match("^Enchant (.-) %- (.+)$")
			slot = slot and slot:lower()
			if slot and SLOTS[slot] then
				local needs, tiers = EnchantWords(effect)
				-- "Fiery Weapon" on a weapon: the slot's own word is the slot, not the effect, so "fiery" alone names it.
				local own = {}
				for _, word in ipairs(needs) do
					if not (SLOTS[slot][word] or word == slot) then
						table.insert(own, word)
					end
				end
				needs = #own > 0 and own or needs
				local enchant = { recipe = recipe, slot = slot, needs = needs, tiers = tiers, effect = table.concat(needs, " ") }
				table.insert(enchants, enchant)
				enchantByID[id] = enchant
				effectCount[enchant.effect] = (effectCount[enchant.effect] or 0) + 1
			end
		elseif recipe and recipe.item and not GATHERING[recipe.skill] then
			local names = { [recipe.name] = true }
			names[ns.ItemName(recipe.item) or recipe.name] = true -- usually the same
			for name in pairs(names) do
				local words = Clean(name)
				if #words >= 2 or #(words[1] or "") >= 6 then -- a one-short-word name would match too much
					products[words[1]] = products[words[1]] or {}
					table.insert(products[words[1]], { words = words, recipe = recipe })
				end
			end
			productsByItem[recipe.item] = productsByItem[recipe.item] or recipe
		end
	end
	for _, enchant in ipairs(enchants) do
		-- "crusader", "fiery": only one enchant has them, so the slot need not be named
		enchant.isUnique = effectCount[enchant.effect] == 1 and not next(enchant.tiers) and #enchant.needs == 1
			and not SHORT_WORDS[enchant.needs[1]]
	end
end

local function HasWord(set, word)
	local forms = SHORT_WORDS[word]
	if forms then
		for form in pairs(forms) do
			if set[form] then
				return true
			end
		end
		return false
	end
	for other in pairs(ALSO[word] or {}) do
		if set[other] then
			return true
		end
	end
	return set[word] or false
end

-- HasWord, or one of the other words for it, when the line names the slot.
local function HasWordForSlot(set, word, isSlotNamed)
	if HasWord(set, word) then
		return true
	end
	for other in pairs(isSlotNamed and WITH_SLOT[word] or {}) do
		if set[other] then
			return true
		end
	end
	return false
end

-- "+7 agi boots": the amount an enchant gives, from its own description in the game.
local amounts = {}
local function Amount(enchant)
	local id = enchant.recipe.id
	if amounts[id] == nil then
		local text = C_Spell.GetSpellDescription and C_Spell.GetSpellDescription(id) or ""
		amounts[id] = tonumber(text:match("by (%d+)") or text:match("%+(%d+)") or "") or false
	end
	return amounts[id]
end

local function SlotIn(set)
	for slot, words in pairs(SLOTS) do
		for word in pairs(words) do
			if set[word] then
				return slot
			end
		end
	end
end

-- Whether a line names an amount: a number just before a stat, "+7 agi". A price is not one.
local function HasNumber(words)
	for index, word in ipairs(words) do
		local after = words[index + 1] or ""
		if tonumber(word) then
			for _, forms in pairs(SHORT_WORDS) do
				if forms[after] then
					return true
				end
			end
		end
	end
	return false
end

-- The enchant a line asks for, the best fit, or nil.
local function EnchantIn(words, links)
	for _, link in ipairs(links) do
		if link.kind == "enchant" or link.kind == "spell" then
			local enchant = enchantByID[link.id]
			if enchant then
				return enchant
			end
		end
	end
	local set = {}
	for _, word in ipairs(words) do
		set[word] = true
	end
	local slots = {}
	for slot, slotWords in pairs(SLOTS) do
		for word in pairs(slotWords) do
			slots[slot] = slots[slot] or set[word] or nil
		end
	end
	local best, bestScore = nil, 0
	local longest = 0 -- the most words of a name the line has whole, slot or no slot
	for _, enchant in ipairs(enchants) do
		local isSlotNamed = slots[enchant.slot] or (enchant.slot == "weapon" and slots["2h weapon"]) or false
		local slotOK = isSlotNamed or (enchant.isUnique and not next(slots))
		local hasName = true
		for _, word in ipairs(enchant.needs) do
			hasName = hasName and HasWord(set, word)
		end
		longest = hasName and math.max(longest, #enchant.needs) or longest
		if slotOK then
			local hasAll = true
			for _, word in ipairs(enchant.needs) do
				hasAll = hasAll and HasWordForSlot(set, word, isSlotNamed)
			end
			local tiersMatch = true
			for tier in pairs(TIERS) do
				tiersMatch = tiersMatch and (set[tier] or false) == (enchant.tiers[tier] or false)
			end
			local amount = hasAll and Amount(enchant)
			local byAmount = amount and set[tostring(amount)] or false
			-- "+7 agi boots" names its amount: an enchant that gives another is not it
			local otherAmount = amount and not byAmount and HasNumber(words)
			if hasAll and (tiersMatch or byAmount) and not otherAmount then
				-- "2h agi": a one-hand weapon enchant fits a 2H too, but the 2H one is what was asked for
				local isTwoHand = enchant.slot == "2h weapon" and slots["2h weapon"]
				local score = #enchant.needs + (byAmount and 2 or 0) + (tiersMatch and 1 or 0) + (isTwoHand and 0.5 or 0)
				if score > bestScore then
					best, bestScore = enchant, score
				end
			end
		end
	end
	-- "lf advanced mining": Mining needs no slot, but Advanced Mining fits the line better and needs
	-- one, so it is not named yet
	if best and not next(slots) and longest > #best.needs then
		return nil
	end
	return best
end

-- A made item a line names: by its link, or by its whole name.
local function ProductIn(words, links)
	for _, link in ipairs(links) do
		if link.kind == "item" and productsByItem[link.id] then
			return productsByItem[link.id]
		end
	end
	local best
	for index, word in ipairs(words) do
		for _, product in ipairs(products[word] or {}) do
			local isWhole = true
			for offset, part in ipairs(product.words) do
				isWhole = isWhole and words[index + offset - 1] == part
			end
			if isWhole and (not best or #product.words > #best.words) then
				best = product
			end
		end
	end
	return best and best.recipe
end

-- What a line asks for: a list of { service, key, name, canDo, skill, recipe, portal, level }, or
-- nothing for chatter, adverts and groups. A whisper needs no word like "wtb".
function ns.ReadRequest(text, isWhisper)
	local words, joined, links = Clean(text)
	if #words == 0 or #words > 25 or Intent(words, joined, isWhisper) ~= "buy" then
		return {}
	end
	if not enchants then
		BuildRecipes()
	end
	local found = {}
	if HasAny(words, PORTAL) then
		local cities, origin = PortalsIn(words)
		if #cities > 1 and not isWhisper then
			return {} -- several cities: someone listing what they sell
		end
		local portal, here = cities[1], Here()
		-- Where they are, when they say: your city, or somewhere else (another city, a town).
		local from = origin and (origin == here and "here" or "elsewhere") or nil
		if portal then
			local why = portal == here and "here" or not Knows(portal.spell) and "cannot" or not CanPort() and "runes" or nil
			table.insert(found, { service = "portals", key = "portal:" .. portal.key, name = "Portal to " .. portal.name, portal = portal,
				canDo = why == nil, why = why, from = from })
		elseif HasAny(words, BUY) or isWhisper then -- "wtb portal": any of yours will do, but not to where you are
			local any = false
			for _, known in ipairs(PORTALS) do
				any = any or (Knows(known.spell) and known ~= here)
			end
			local why = not any and "cannot" or not CanPort() and "runes" or nil
			table.insert(found, { service = "portals", key = "portal:any", name = "A portal", canDo = why == nil, why = why, from = from })
		end
	end
	if not HasAny(words, NOT_SUPPLY) and #words <= 12 then
		for kind, set in pairs({ water = WATER, food = FOOD }) do
			if HasAny(words, set) then
				local level = AskedLevel(words)
				local best = ns.ConjuredLevel(kind)
				local name = level and ("Level %d %s"):format(level, kind) or ((kind == "water" and "Water" or "Food"))
				table.insert(found, { service = "supplies", key = kind .. ":" .. (level or "any"), name = name, level = level, kind = kind,
					canDo = best > 0 and best >= (level or 0) })
			end
		end
	end
	local enchant = EnchantIn(words, links)
	if enchant then
		table.insert(found, { service = "craft:" .. ENCHANTING, skill = ENCHANTING, key = "recipe:" .. enchant.recipe.id, name = enchant.recipe.name:gsub("%s+", " "),
			recipe = enchant.recipe, canDo = ns.KnowsRecipe(enchant.recipe) })
	elseif not HasAny(words, ENCHANT) then
		local recipe = ProductIn(words, links)
		if recipe then
			table.insert(found, { service = "craft:" .. recipe.skill, skill = recipe.skill, key = "recipe:" .. recipe.id,
				name = recipe.name, recipe = recipe, canDo = ns.KnowsRecipe(recipe) })
		end
	end
	return found
end

-- Saved

local function Account()
	JournalDB = JournalDB or {}
	JournalDB.services = JournalDB.services or { days = {}, total = 0, count = 0, sales = {}, demand = {}, recent = {} }
	return JournalDB.services
end

local function Mine()
	JournalCharDB = JournalCharDB or {}
	JournalCharDB.services = JournalCharDB.services or { on = {} }
	return JournalCharDB.services
end

-- The services this character can sell: { key, name, icon, count, skill }.
function ns.MyServices()
	local list = {}
	local portals = 0
	for _, portal in ipairs(PORTALS) do
		portals = portals + (Knows(portal.spell) and 1 or 0)
	end
	if portals > 0 then
		table.insert(list, { key = "portals", name = "Portals", icon = 135744, count = portals })
	end
	local water, food = ns.ConjuredLevel("water"), ns.ConjuredLevel("food")
	if water > 0 or food > 0 then
		table.insert(list, { key = "supplies", name = "Food and water", icon = 135862, water = water, food = food })
	end
	for _, trade in ipairs(ns.MyTrades()) do
		if not GATHERING[trade.skill] and trade.skill ~= 185 and trade.skill ~= 129 then -- cooking and first aid are not sold
			local known = 0
			for _, recipe in ipairs(ns.CraftRecipes(trade.skill)) do
				known = known + (ns.KnowsRecipe(recipe) and 1 or 0)
			end
			if known > 0 then
				table.insert(list, { key = "craft:" .. trade.skill, name = trade.name, icon = trade.texture, count = known, skill = trade.skill })
			end
		end
	end
	return list
end

function ns.IsServiceOn(key)
	return Mine().on[key] == true
end

-- Portals and water are sold by the shop (Shop/, PortalShop's selling): it opens while either is on.
local function SyncShop()
	local shop = ns.Shop
	if not (shop and shop.started and shop.db) then
		return
	end
	local supplies = ns.IsServiceOn("supplies")
	if shop.db.profile.supplies ~= supplies then
		shop.db.profile.supplies = supplies
		if not supplies then
			shop.Supplies:Clear()
		end
	end
	shop.Portals:OnPortalsChanged()
	local wanted = ns.IsServiceOn("portals") or supplies
	if shop.Session:IsOpen() ~= wanted then
		shop.Session:SetOpen(wanted)
	end
	shop.Sync:Apply()
end
ns.SyncShop = SyncShop

-- PortalShop itself, still loaded: Journal's shop would answer the same people a second time.
function ns.PortalShopRunning()
	local isLoaded = C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded
	return isLoaded and isLoaded("PortalShop") and true or false
end

function ns.SetServiceOn(key, isOn)
	if isOn and (key == "portals" or key == "supplies") and ns.PortalShopRunning() then
		return -- not while PortalShop sells too (the Services page says so)
	end
	Mine().on[key] = isOn or nil
	if key == "portals" or key == "supplies" then
		SyncShop()
	end
	if ns.ShowServicePane and isOn then -- its small window opens with it; closing the shop leaves it open
		ns.ShowServicePane(key, true)
	end
	if ns.UpdateServicePaneButtons then
		ns.UpdateServicePaneButtons()
	end
	if ns.RefreshServices then
		ns.RefreshServices()
	end
end

-- True on a character with portals or conjured food and water: the one the portal shop is for.
function ns.SellsShop()
	for _, service in ipairs(ns.MyServices()) do
		if service.key == "portals" or service.key == "supplies" then
			return true
		end
	end
	return false
end

function ns.AnyServiceOn()
	return next(Mine().on) ~= nil
end

-- Demand: { [key] = { name, service, skill, recipe, count, last, phrase, asked = { [name] = time } } }
function ns.ServiceDemand()
	return Account().demand
end

function ns.RecentRequests()
	return Account().recent
end

-- What was heard, older than a month, goes: names of askers and lines of chat are not kept for good.
local function ForgetOld(account, now)
	for index = #account.recent, 1, -1 do
		if now - (account.recent[index].at or 0) > KEEP_HEARD then
			table.remove(account.recent, index)
		end
	end
	for _, demand in pairs(account.demand) do
		for name, at in pairs(demand.asked or {}) do
			if now - at > ASK_AGAIN then
				demand.asked[name] = nil
			end
		end
		if now - (demand.last or 0) > KEEP_HEARD then
			demand.phrase = nil
		end
	end
end

-- Forget every request heard and the shop's log (the Requests heard page).
function ns.ForgetRequests()
	local account = Account()
	account.recent = {}
	for _, demand in pairs(account.demand) do
		demand.asked, demand.phrase = {}, nil
	end
	if ns.Shop and ns.Shop.Log and ns.Shop.Log.Clear then
		ns.Shop.Log.Clear()
	end
end

-- isWhisper: a private line is counted, but its words are never saved.
local function Count(request, sender, text, result, isWhisper)
	local account, now = Account(), time()
	text = isWhisper and "" or text:sub(1, 120)
	local demand = account.demand[request.key]
	if not demand then
		demand = { name = request.name, service = request.service, skill = request.skill, recipe = request.recipe and request.recipe.id, count = 0, asked = {} }
		account.demand[request.key] = demand
	end
	if not demand.asked[sender] or now - demand.asked[sender] > ASK_AGAIN then
		demand.count = demand.count + 1
	end
	demand.asked[sender], demand.last = now, now
	if text ~= "" then
		demand.phrase = text
	end
	ForgetOld(account, now)
	-- One line per person and thing: a repeated yell moves its line to the top.
	for index = #account.recent, 1, -1 do
		local old = account.recent[index]
		if old.from == sender and old.name == request.name then
			table.remove(account.recent, index)
		end
	end
	table.insert(account.recent, 1, { at = now, from = sender, name = request.name, service = request.service, result = result, text = text })
	for index = #account.recent, MAX_RECENT + 1, -1 do
		account.recent[index] = nil
	end
end

-- Inviting

local invited, declined, customers, sellers, shopSaid = {}, {}, {}, {}, {}
local SELLER_TIME = 3600

-- "WTS portals", "selling water, /w": an advert for what a mage sells.
local function IsServiceAdvert(text)
	local words, joined = Clean(text)
	return Intent(words, joined, false) == "sell" and (HasAny(words, PORTAL) or HasAny(words, WATER) or HasAny(words, FOOD))
end

local function Short(name)
	return (name or ""):match("^[^-]+") or name
end

-- Players on the shop's block list are never invited, for portals or a craft.
local function IsBlocked(name)
	local shop = ns.Shop
	local blocked = shop and shop.db and shop.db.global.blocked
	return blocked and shop.Key and blocked[shop.Key(name)] ~= nil
end

-- A switch of Finding customers (the shop's profile), for crafts too.
local function ShopSetting(key)
	local shop = ns.Shop
	return shop and shop.db and shop.db.profile[key]
end

local function CanInvite(name)
	if ns.Shop.ServiceBusy() then
		return false, "busy"
	elseif UnitInParty(name) or UnitInRaid(name) then
		return false, "in your group"
	elseif IsBlocked(name) then
		return false, "blocked"
	elseif IsInGroup() and not UnitIsGroupLeader("player") then
		return false, "not your group to invite to"
	elseif not IsInRaid() and GetNumGroupMembers() >= 5 then
		if ShopSetting("autoRaid") and ns.Shop.GroupIsCustomers() then -- a full group of customers becomes a raid
			ns.Shop.MakeRaid()
		end
		return false, "group full"
	elseif invited[name] and GetTime() - invited[name] < INVITE_AGAIN then
		return false, "invited already"
	elseif declined[name] and GetTime() - declined[name] < QUIET_AFTER_DECLINE then
		return false, "declined before"
	end
	return true
end

-- Who a craft invites, for this character: invite[key] = { whisper = true/false, chat = true/false }.
-- Not set: as the shop's own switches say for every service (Invite people who whisper you, Invite
-- people asking in chat right away). A craft's own chat switch on invites from Trade too, wherever
-- they stand: a craft is made when they come to you, so they need not be near.
local INVITE_SETTING = { whisper = "autoInvite", chat = "inviteChat" }

-- Returns whether it invites, and whether that is the craft's own choice.
function ns.CraftInvite(key, kind)
	local own = Mine().invite and Mine().invite[key]
	if own and own[kind] ~= nil then
		return own[kind], true
	end
	return ShopSetting(INVITE_SETTING[kind]) == true, false
end

function ns.SetCraftInvite(key, kind, isOn)
	local mine = Mine()
	mine.invite = mine.invite or {}
	mine.invite[key] = mine.invite[key] or {}
	mine.invite[key][kind] = isOn
	if ns.RefreshServices then
		ns.RefreshServices()
	end
end

-- Customers at a time, for this character: limit.all for every service together, and
-- limit[key] for one, never above all. Nothing set: no limit but the group's own size.
local PENDING = 60 -- an invite not answered yet counts this long

local function Limits()
	local mine = Mine()
	mine.limit = mine.limit or {}
	return mine.limit
end

-- key: a service, or nil for all of them together.
function ns.ServiceLimit(key)
	local limits = Limits()
	local all = limits.all
	if not key then
		return all
	end
	local own = limits[key]
	if all and (not own or own > all) then
		return all
	end
	return own
end

-- count: a number of customers, or nil for no limit.
function ns.SetServiceLimit(key, count)
	count = tonumber(count)
	count = count and count >= 1 and math.floor(count) or nil
	Limits()[key or "all"] = count
	if ns.RefreshServices then
		ns.RefreshServices()
	end
	if ns.UpdateServicePane then
		ns.UpdateServicePane()
	end
end

-- What you add on top of the materials' cost (auction or vendor, the lower) when you use your own, in percent, for each
-- craft on this character.
local DEFAULT_MARKUP = 20

function ns.ServiceMarkup(key)
	local markup = Mine().markup
	return markup and key and markup[key] or DEFAULT_MARKUP
end

function ns.SetServiceMarkup(key, percent)
	percent = tonumber(percent)
	local mine = Mine()
	mine.markup = mine.markup or {}
	mine.markup[key] = percent and percent >= 0 and math.floor(percent + 0.5) or nil
	if ns.RefreshServices then
		ns.RefreshServices()
	end
	if ns.UpdateServicePane then
		ns.UpdateServicePane()
	end
end

-- Customers in your group (not friends who are in it too), and those invited a moment ago who have
-- not joined yet.
function ns.CustomersInGroup()
	local count = 0
	local shopCustomers = ns.Shop and ns.Shop.started and ns.Shop.Customers
	for _, unit in ipairs(IsInGroup() and ns.Shop.GroupUnits() or {}) do
		local name = UnitName(unit)
		if type(name) == "string" and not UnitIsUnit(unit, "player")
			and (customers[Short(name)] or (shopCustomers and shopCustomers:Find(ns.Shop.Key(name)))) then
			count = count + 1
		end
	end
	local now = GetTime()
	for name, at in pairs(invited) do
		if now - at < PENDING and not (UnitInParty(name) or UnitInRaid(name)) then
			count = count + 1
		end
	end
	local shop = ns.Shop and ns.Shop.started and ns.Shop.Customers
	for _, customer in ipairs(shop and shop:All() or {}) do
		if customer.status == "invited" and not customer.demo and not customer.unit then -- in the group: counted above
			count = count + 1
		end
	end
	return count
end

-- Room for one more customer of this service? Also says how many there are and the limit.
function ns.ServiceHasRoom(key)
	local limit = ns.ServiceLimit(key)
	local count = ns.CustomersInGroup()
	return not limit or count < limit, count, limit
end

local function Invite(name)
	invited[name] = GetTime()
	if ns.Shop.Rehearse("invite " .. tostring(name)) then
		return true
	end
	local invite = C_PartyInfo and C_PartyInfo.InviteUnit or InviteUnit
	return pcall(invite, name)
end

-- A line of chat: counted when it asks for something, and answered with an invite when it is
-- something you can do and its service is on.
-- where: "whisper", "say", "yell", "general", "trade" or another channel; guid: the sender's.
-- Like PortalShop, only people near you are invited at once: in say, yell or General, close enough
-- to see, or saying they are in your city. Trade reaches every city, so a request there without
-- that is listed, for you to invite with a click, unless a craft's own switch invites from chat
-- (ns.CraftInvite): then Trade is invited too.
function ns.HearRequest(sender, text, isWhisper, where, guid)
	local name = Short(sender)
	if name == "" or name == UnitName("player") then
		return
	end
	local class, unit
	if guid and GetPlayerInfoByGUID then
		local ok, _, englishClass = pcall(GetPlayerInfoByGUID, guid)
		class = ok and englishClass or nil
	end
	if guid and UnitTokenFromGUID then
		local ok, token = pcall(UnitTokenFromGUID, guid)
		unit = ok and token or nil
	end
	if IsServiceAdvert(text) then
		sellers[name] = GetTime() -- someone selling portals or water: their other lines are not requests
		return
	end
	if sellers[name] and GetTime() - sellers[name] < SELLER_TIME then
		return
	end
	local requests = ns.ReadRequest(text, isWhisper)
	if class == "MAGE" and requests[1] and (requests[1].service == "portals" or requests[1].service == "supplies") then
		return -- a mage asking for portals or water is selling them, or can make their own
	end
	where = where or (isWhisper and "whisper" or "trade")
	local isNear = isWhisper or where == "say" or where == "yell" or where == "general" or unit ~= nil
	for _, request in ipairs(requests) do
		local result
		if not request.canDo then
			result = request.why or "cannot"
		elseif request.from == "elsewhere" then
			result = "elsewhere"
		elseif not ns.IsServiceOn(request.service) then
			result = "off"
		elseif request.service == "portals" or request.service == "supplies" then
			local said = shopSaid[name] -- the shop answers these, as PortalShop did (ns.NoteShopResult)
			result = said and GetTime() - said.at < 2 and said.result or "shop"
		elseif not isWhisper and not ShopSetting("readChannels") then
			result = "not watching" -- Watch Trade, General, say and yell is off
		elseif isWhisper and not ns.CraftInvite(request.service, "whisper") -- Invite people who whisper you
			or not isWhisper and not ns.CraftInvite(request.service, "chat") -- Invite people asking in chat
			or not (isNear or request.from == "here" or select(2, ns.CraftInvite(request.service, "chat"))) then -- far, unless the craft says Trade too
			result = "listed"
			customers[name] = { request = request, at = GetTime(), isLead = true }
		elseif not ns.ServiceHasRoom(request.service) then -- as many customers as you take at a time
			result = "waiting"
			customers[name] = { request = request, at = GetTime(), isLead = true, isWaiting = true }
		else
			local ok, why = CanInvite(sender)
			if ok and Invite(sender) then
				result = "invited"
				customers[name] = { request = request, at = GetTime(), sender = sender }
			else
				result = why or "failed"
			end
		end
		Count(request, name, text, result, isWhisper)
		if ns.RefreshServices then
			ns.RefreshServices()
		end
		local isListed = result == "invited" or result == "listed" or result == "waiting"
		if isListed and ns.UpdateServicePane then
			ns.UpdateServicePane() -- a new customer opens the craft's window
		end
		if isListed then
			return -- one invite for one line
		end
	end
end

-- The shop's word on a request Journal counted: "invited", "listed", "ignored: city not offered"...
-- Both hear the same line, in either order: the word waits a moment for Journal's count.
function ns.NoteShopResult(sender, result)
	local name = Short(sender)
	shopSaid[name] = { result = result, at = GetTime() }
	for _, request in ipairs(Account().recent) do
		if request.from == name then
			if request.result == "shop" then
				request.result = result
			end
			break
		end
	end
	if ns.RefreshServices then
		ns.RefreshServices()
	end
end

-- Off the list: they asked, and you would rather not. isBlocked: never again, for any service.
function ns.ForgetCustomer(name, isBlocked)
	customers[name] = nil
	if isBlocked and ns.Shop and ns.Shop.Group then
		ns.Shop.Group:Block(name)
	end
	if ns.RefreshServices then
		ns.RefreshServices()
	end
end

-- Invite someone listed from trade: your click, not Journal's.
function ns.InviteLead(name)
	local customer = customers[name]
	if not (customer and customer.isLead) then
		return false
	end
	local ok, why = CanInvite(name)
	if ok and Invite(name) then
		customer.isLead, customer.at = nil, GetTime()
		if ns.RefreshServices then
			ns.RefreshServices()
		end
		return true
	end
	return false, why
end

-- Sales: a trade with someone who asked, after they asked

local trade = {}
local lastPortal

local function Today()
	return date("%Y-%m-%d")
end

local function RecordSale(name, gold)
	local customer = customers[name]
	if not (customer and gold > 0 and GetTime() - customer.at < CUSTOMER_TIME) then
		return
	end
	local request, account, key = customer.request, Account(), Today()
	local day = account.days[key] or { gold = 0, count = 0 }
	account.days[key] = day
	day.gold, day.count = day.gold + gold, day.count + 1
	account.total, account.count = account.total + gold, account.count + 1
	table.insert(account.sales, 1, { at = time(), service = request.service, name = request.name, gold = gold, from = name,
		by = UnitGUID("player") })
	if ShopSetting("paidSound") and ns.Shop.PlayCoins then
		ns.Shop.PlayCoins()
	end
	for index = #account.sales, MAX_SALES + 1, -1 do
		account.sales[index] = nil
	end
	customers[name] = nil
	if ns.RefreshServices then
		ns.RefreshServices()
	end
end

-- Gold earned on a day ("YYYY-MM-DD"), every service together: portals from the portal record,
-- which holds PortalShop's sales and Journal's own, and the rest from Journal's sales.
-- What this character earned on a day. offers: the service keys it has, so a sale saved before
-- sales knew their seller counts only where that service is one of them.
function ns.ServiceGoldOn(key, offers)
	local gold, count, me = 0, 0, UnitGUID("player")
	for _, sale in ipairs(Account().sales) do
		local isMine = sale.by == me or (sale.by == nil and (not offers or offers[sale.service]))
		if isMine and sale.service ~= "portals" and date("%Y-%m-%d", sale.at) == key then
			gold, count = gold + sale.gold, count + 1
		end
	end
	local portals = (not offers or offers.portals or offers.supplies) and ns.PortalGold().days[key] -- a mage's takings
	return gold + (portals and portals.gold or 0), count + (portals and portals.count or 0)
end

-- A day of the mage's takings split: water and food sales are kept with kind "supply", the rest is
-- portals. Returns the gold and the number of sales of the one asked for.
function ns.SplitMageDay(day, service)
	local water, sold = 0, 0
	for _, sale in ipairs(day.sales or {}) do
		if sale.kind == "supply" then
			water, sold = water + (sale.gold or 0), sold + 1
		end
	end
	if service == "supplies" then
		return water, sold
	end
	return math.max(0, (day.gold or 0) - water), math.max(0, (day.count or 0))
end

-- Gold earned from services: { days = { [key] = { gold, count } }, total, count, sales }
function ns.ServiceGold()
	return Account()
end

ns.ServiceCustomers = function()
	return customers
end

-- Someone in your group who came for a service: a full group of them may become a raid.
ns.IsServiceCustomer = function(name)
	return customers[Short(name)] ~= nil
end

local listener = CreateFrame("Frame")
listener:SetScript("OnEvent", function(_, event, ...)
	if event == "PLAYER_ENTERING_WORLD" then
		local isLogin, isReload = ...
		if isLogin or isReload then
			Mine().on = {} -- every service starts off, after a reload too: nothing is answered until you say so
			SyncShop()
		end
	elseif event == "CHAT_MSG_CHANNEL" or event == "CHAT_MSG_SAY" or event == "CHAT_MSG_YELL" or event == "CHAT_MSG_WHISPER" then
		local text, sender, _, _, _, _, _, _, channel = ...
		local guid = select(12, ...)
		local where = ({ CHAT_MSG_SAY = "say", CHAT_MSG_YELL = "yell", CHAT_MSG_WHISPER = "whisper" })[event]
		if not where then
			local base = type(channel) == "string" and channel:lower() or ""
			where = base:find("^general") and "general" or base:find("^trade") and "trade" or "channel"
		end
		pcall(ns.HearRequest, sender, text, event == "CHAT_MSG_WHISPER", where, guid)

	elseif event == "CHAT_MSG_SYSTEM" then
		local text = ...
		local who = ERR_DECLINE_GROUP_S and text:match(ERR_DECLINE_GROUP_S:gsub("%%s", "(.+)"))
		if who then
			declined[Short(who)] = GetTime()
		end
	elseif event == "TRADE_SHOW" then
		trade = { name = Short(UnitName("NPC")), gold = 0 }
	elseif event == "TRADE_MONEY_CHANGED" or event == "TRADE_ACCEPT_UPDATE" then
		trade.gold = GetTargetTradeMoney and GetTargetTradeMoney() or 0
	elseif event == "UI_INFO_MESSAGE" then
		local _, text = ...
		if text == ERR_TRADE_COMPLETE and trade.name then
			RecordSale(trade.name, trade.gold or 0)
			trade = {}
		end
	elseif event == "BAG_UPDATE_DELAYED" then
		if ns.UpdateServicePane then
			ns.UpdateServicePane() -- the rune count
		end
	elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
		local unit, _, spellID = ...
		for _, portal in ipairs(unit == "player" and PORTALS or {}) do
			if portal.spell == spellID then
				lastPortal = { key = portal.key, at = GetTime() }
				C_Timer.After(1.2, function() -- after the shop has counted the runes
					if ns.RefreshServices then
						ns.RefreshServices()
					end
				end)
			end
		end
	end
end)
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "CHAT_MSG_CHANNEL", "CHAT_MSG_SAY", "CHAT_MSG_YELL", "CHAT_MSG_WHISPER",
	"CHAT_MSG_SYSTEM", "TRADE_SHOW", "TRADE_MONEY_CHANGED", "TRADE_ACCEPT_UPDATE", "UI_INFO_MESSAGE", "UNIT_SPELLCAST_SUCCEEDED", "BAG_UPDATE_DELAYED" }) do
	pcall(listener.RegisterEvent, listener, event)
end
