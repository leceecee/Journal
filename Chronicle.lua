-- What happened on each day of the adventure, and the gold earned. Sales come from
-- PortalShop and Goldwright when they are installed. PortalShop's daily totals are
-- copied, so they stay in the journal whatever happens to that addon.
local _, ns = ...

local DAY = 86400

local function Today()
	return date("%Y-%m-%d")
end

-- This character's days: { quests = { IDs }, levels = { }, zones = { names }, first, last (money) }
-- and when there is something to tell: deaths, note, and lists of { name, kind, id, count }
-- called treasures, bosses, recipes and standings.
local function Days()
	JournalCharDB = JournalCharDB or {}
	JournalCharDB.days = JournalCharDB.days or {}
	return JournalCharDB.days
end

-- Whether the diary saw this character hand the quest in, on any day it kept.
function ns.EverHandedIn(questID)
	for _, day in pairs(Days()) do
		for _, id in ipairs(day.quests or {}) do
			if id == questID then
				return true
			end
		end
	end
	return false
end

-- The purse at the end of the latest day before this one, or nil.
local function LastPurse(days, key)
	local latest
	for other, day in pairs(days) do
		if other < key and day.last and (not latest or other > latest) then
			latest = other
		end
	end
	return latest and days[latest].last
end

local function OpenDay()
	local days, key = Days(), Today()
	local day = days[key]
	if not day then
		-- The purse as last seen: money that came after midnight, before the day was opened, counts.
		-- GetMoney() is 0 until the game has sent it, early in a login.
		day = { quests = {}, levels = {}, zones = {}, first = JournalCharDB.purse or LastPurse(days, key) or GetMoney() }
		days[key] = day
	elseif day.first == 0 and (LastPurse(days, key) or 0) > 0 then
		day.first = LastPurse(days, key) -- opened before the game told the purse: a day starts where the last one ended
	end
	return day
end

local function PortalStats()
	local global = PortalShopDB and PortalShopDB.global
	return global and global.stats or nil
end

-- Shared by all characters, like PortalShop's own numbers.
local function KeepPortalGold()
	JournalDB = JournalDB or {}
	JournalDB.portals = JournalDB.portals or { days = {}, total = 0, count = 0, cities = {} }
	local kept, stats = JournalDB.portals, PortalStats()
	if not stats then
		return kept
	end
	ns.Shop.Database.ImportStats(kept, stats) -- every day, with its sales (Shop/Database.lua)
	return kept
end
ns.PortalGold = KeepPortalGold

-- Adds something to a list of today, or counts it again.
local function Note(list, value)
	local day = OpenDay()
	day[list] = day[list] or {}
	for _, known in ipairs(day[list]) do
		if known.name == value.name and known.label == value.label then
			known.count = (known.count or 1) + (value.count or 1)
			return
		end
	end
	table.insert(day[list], value)
end

-- "You receive loot: %sx%d." as a pattern
local function Pattern(text)
	return "^" .. text:gsub("[%(%)%.%+%-%*%?%[%]%^%$]", "%%%0"):gsub("%%%%?s", "(.+)"):gsub("%%%%?d", "(%%d+)")
end

local LOOT = { Pattern(LOOT_ITEM_SELF_MULTIPLE), Pattern(LOOT_ITEM_SELF), Pattern(LOOT_ITEM_PUSHED_SELF_MULTIPLE), Pattern(LOOT_ITEM_PUSHED_SELF) }
local RARE = 3

local RECORD = {}

function RECORD.CHAT_MSG_LOOT(text)
	if issecretvalue(text) then
		return
	end
	for _, pattern in ipairs(LOOT) do
		local link, count = text:match(pattern)
		if link then
			local itemID, name = tonumber(link:match("item:(%d+)")), link:match("%[(.-)%]")
			if itemID and name and (C_Item.GetItemQualityByID(itemID) or 0) >= RARE then
				Note("treasures", { name = name, kind = "item", id = itemID, count = tonumber(count) or 1 })
			end
			return
		end
	end
end

function RECORD.ENCOUNTER_END(_, name, _, _, success)
	if not issecretvalue(name) and success == 1 then
		Note("bosses", { name = name })
	end
end

-- Every death: when, where, at what level, and the blow that did it when the game's death recap
-- tells. JournalCharDB.deaths = { { time, level, zone, map, x, y, killer, spell, amount } }, oldest first.
local MAX_DEATHS = 500

local function Readable(value)
	return value ~= nil and not (issecretvalue and issecretvalue(value)) and value or nil
end

-- The newest death recap's ID, or 0 when there is none.
local function NewestRecap()
	local recap, newest = C_DeathRecap, 0
	if not (recap and recap.HasRecapEvents) then
		return 0
	end
	for id = 1, 200 do
		local ok, has = pcall(recap.HasRecapEvents, id)
		if ok and has then
			newest = id
		elseif newest > 0 then
			break
		end
	end
	return newest
end

-- The killing blow from a recap newer than `after` (the one the last death used): the hit that went
-- over, else the last one. Returns it and the recap's ID; nil while this death's recap is not written yet.
local usedRecap = 0 -- this session's recap the last death was read from
local function KillingBlow(after)
	local recap = C_DeathRecap
	if not (recap and recap.HasRecapEvents and recap.GetRecapEvents) then
		return nil
	end
	local newest = NewestRecap()
	if newest <= after then
		return nil -- only an earlier death's recap so far
	end
	local ok, events = pcall(recap.GetRecapEvents, newest)
	if not ok or type(events) ~= "table" or #events == 0 then
		return nil
	end
	local blow = events[1]
	for _, event in ipairs(events) do
		if (Readable(event.overkill) or 0) > 0 then
			blow = event
			break
		end
	end
	local killer = Readable(blow.sourceName)
	local environment = Readable(blow.environmentalType)
	if not killer and environment then -- falling, drowning, lava: no one did it
		killer = _G["ACTION_ENVIRONMENTAL_DAMAGE_" .. tostring(environment):upper()]
	end
	return { killer = killer, spell = Readable(blow.spellName), amount = Readable(blow.amount) }, newest
end

function RECORD.PLAYER_DEAD()
	if not ns.Setting("recordDeaths") then
		return
	end
	local day = OpenDay()
	day.deaths = (day.deaths or 0) + 1
	local mapID = C_Map.GetBestMapForUnit("player")
	local spot = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
	local death = { time = time(), level = UnitLevel("player"), map = mapID, zone = mapID and ns.MapName(mapID) or GetRealZoneText() }
	if spot then
		death.x, death.y = spot:GetXY()
	end
	JournalCharDB.deaths = JournalCharDB.deaths or {}
	JournalCharDB.deathCount = math.max(JournalCharDB.deathCount or 0, #JournalCharDB.deaths) + 1
	table.insert(JournalCharDB.deaths, death)
	if #JournalCharDB.deaths > MAX_DEATHS then
		table.remove(JournalCharDB.deaths, 1)
	end
	-- The recap may be written a moment after the death: only one newer than the last death's is this one's.
	local tries = 0
	local function Read()
		tries = tries + 1
		local blow, id = KillingBlow(usedRecap)
		if blow then
			usedRecap = id
			death.killer, death.spell, death.amount = blow.killer, blow.spell, blow.amount
			ns.RefreshBook()
		elseif tries < 5 then
			C_Timer.After(1, Read)
		end
	end
	C_Timer.After(1, Read)
end

function ns.Deaths()
	return JournalCharDB and JournalCharDB.deaths or {}
end

-- Experience: today's total in the day, and this sitting's pace. A sitting goes on through
-- reloads and short breaks; after a break of the length set in the settings a new one starts.
-- Play without experience (a long flight, crafting) is not a break: while you are logged in
-- and not away, the sitting is kept going.

local paceTicker
local function Pace()
	JournalCharDB = JournalCharDB or {}
	local pace = JournalCharDB.pace
	if not pace or time() - (pace.seen or 0) > ns.Setting("paceBreak") * 60 then
		-- The new sitting starts from where the last one left off, so the next gain still counts for today.
		pace = { start = time(), earned = 0, xp = pace and pace.xp, level = pace and pace.level, max = pace and pace.max }
		JournalCharDB.pace = pace
	end
	pace.seen = time()
	return pace
end

local function CountExperience()
	local pace = Pace()
	local xp, level, max = UnitXP("player") or 0, UnitLevel("player"), UnitXPMax("player") or 0
	if pace.level then
		local gained = level > pace.level and (pace.max - pace.xp) + xp or level == pace.level and xp - pace.xp or 0
		if gained > 0 then
			pace.earned = pace.earned + gained
			local day = OpenDay()
			day.xp = (day.xp or 0) + gained
		end
	end
	pace.xp, pace.level, pace.max = xp, level, max
end

function RECORD.PLAYER_XP_UPDATE()
	CountExperience()
end

-- { perHour, earned, since, toLevel (seconds) }; perHour is nil until a sitting has lasted a few
-- minutes and brought some experience.
function ns.Pace()
	local pace = Pace()
	local playing = time() - pace.start
	local perHour = playing >= 300 and pace.earned > 0 and pace.earned / playing * 3600 or nil
	local left = (UnitXPMax("player") or 0) - (UnitXP("player") or 0)
	return { perHour = perHour, earned = pace.earned, since = pace.start, toLevel = perHour and left / perHour * 3600 or nil }
end

function RECORD.NEW_RECIPE_LEARNED(spellID)
	local name = C_Spell.GetSpellName(spellID)
	if name then
		Note("recipes", { name = name, kind = "recipe", id = spellID })
	end
end

-- A faction that likes you better than before. While the game is still loading it reads some or
-- every faction as Neutral: a pass of nothing but Neutral is skipped, and a rise is written down
-- only when it still holds a few seconds later, so a hated faction read as Neutral is no news.
local CONFIRM = 5
local function StillHigher(id, reaction)
	local faction = C_Reputation.GetFactionDataByID(id)
	return faction and faction.reaction and faction.reaction >= reaction
end

-- Reputation a quest really gives, as the game counts it: what each faction rose by in the moments
-- after a hand-in. JournalDB.questRep[questID] = { race = raceFile, gains = { [factionID] = amount } }.
-- ns.ApplySeenReputation puts it over the data when Journal loads.
local SETTLE = 2 -- seconds after a hand-in in which the game's reputation changes arrive
local standing, handIn = {}, nil

local function ReadStandings()
	for id in pairs(ns.FACTIONS) do
		local faction = C_Reputation.GetFactionDataByID(id)
		local value = faction and faction.currentStanding
		if value then
			if handIn and standing[id] and value ~= standing[id] then
				handIn.gains[id] = (handIn.gains[id] or 0) + value - standing[id]
			end
			standing[id] = value
		end
	end
end

local function StartHandIn(questID)
	ReadStandings() -- what it was before, if the game has not told us yet
	handIn = { quest = questID, gains = {} }
	local this = handIn
	C_Timer.After(SETTLE, function()
		ReadStandings()
		if handIn == this then
			handIn = nil
		end
		if next(this.gains) then
			JournalDB.questRep = JournalDB.questRep or {}
			JournalDB.questRep[this.quest] = { race = select(2, UnitRace("player")), gains = this.gains }
			ns.ApplySeenReputation(this.quest)
		end
	end)
end

-- The game spreads reputation by itself: a quarter to the other factions of your side, half among the
-- goblin towns, and all of it to each member when a side itself is rewarded. A quest's own factions are
-- those whose gain no other gain explains that way.
local SPREAD = {
	{ side = 67, share = 0.25, members = { 67, 68, 76, 81, 530, 911 } },
	{ side = 469, share = 0.25, members = { 469, 47, 54, 69, 72, 930 } },
	{ side = 169, share = 0.5, members = { 169, 21, 369, 470, 577, 2827 } },
}
local function Has(list, value)
	for _, item in ipairs(list) do
		if item == value then
			return true
		end
	end
	return false
end

local function Explains(from, amount, to, gain)
	for _, group in ipairs(SPREAD) do
		if Has(group.members, from) and Has(group.members, to) then
			local share = from == group.side and amount or amount * group.share
			return math.abs(gain - share) < 1
		end
	end
	return false
end

function ns.ApplySeenReputation(questID)
	local seen = JournalDB and JournalDB.questRep and JournalDB.questRep[questID]
	local quest = seen and ns.QUEST_MAP[questID]
	if not quest then
		return
	end
	local bonus = seen.race == "Human" and 1.1 or 1 -- Diplomacy
	local own = {}
	for id, gain in pairs(seen.gains) do
		local isSpread = false
		for other, amount in pairs(seen.gains) do
			isSpread = isSpread or (other ~= id and Explains(other, amount, id, gain))
		end
		if not isSpread and gain ~= 0 then
			own[id] = math.floor(gain / bonus + 0.5)
		end
	end
	local rep = {}
	for index = 1, #(quest.rep or {}), 2 do -- a faction the data lists and you gained nothing with stays
		if own[quest.rep[index]] == nil then
			table.insert(rep, quest.rep[index])
			table.insert(rep, quest.rep[index + 1])
		end
	end
	for id, amount in pairs(own) do
		table.insert(rep, id)
		table.insert(rep, amount)
	end
	quest.rep, quest.repSeen = rep, true
end

local standingsSettleAt
local LOADING_SETTLE = 10 -- seconds after a loading screen when the game's standings are not trusted
function RECORD.UPDATE_FACTION()
	ReadStandings()
	if GetTime() < (standingsSettleAt or 0) then
		return -- just after a loading screen the game misreads some standings: none is read or kept then
	end
	JournalCharDB = JournalCharDB or {}
	JournalCharDB.standings = JournalCharDB.standings or {}
	local known, now, isLoaded = JournalCharDB.standings, {}, false
	for id in pairs(ns.FACTIONS) do
		local faction = C_Reputation.GetFactionDataByID(id)
		if faction and faction.reaction then
			now[id] = faction
			isLoaded = isLoaded or faction.reaction ~= 4
		end
	end
	if not isLoaded then
		return
	end
	for id, faction in pairs(now) do
		-- One standing up is news. A jump of more (Hated to Neutral) is the game misreading while it loads:
		-- no gain crosses a whole standing's width at once.
		if known[id] and faction.reaction == known[id] + 1 then
			local reaction, name = faction.reaction, faction.name
			C_Timer.After(CONFIRM, function()
				if StillHigher(id, reaction) then
					Note("standings", { name = name, label = _G["FACTION_STANDING_LABEL" .. reaction] })
				end
			end)
		end
		known[id] = faction.reaction
	end
end

-- Flight points. The game names the known ones only while a flight map is open, so they are
-- noted then; and "New flight path discovered" counts the flight master next to the player.
local function Flights()
	JournalCharDB = JournalCharDB or {}
	JournalCharDB.flights = JournalCharDB.flights or { known = {}, masters = {}, points = {} }
	JournalCharDB.flights.seen = JournalCharDB.flights.seen or {} -- every point a flight map has shown, learned or not
	return JournalCharDB.flights
end

-- The flight master of the player's side nearest to the player, on the map they are on.
local function MasterHere()
	local mapID = C_Map.GetBestMapForUnit("player")
	local position = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
	if not position then
		return nil
	end
	local x, y = position:GetXY()
	local side = UnitFactionGroup("player") == "Horde" and "H" or "A"
	local best, bestGap
	for _, service in ipairs(ns.SERVICES[mapID] or {}) do
		local kind, name, sx, sy, sides = unpack(service, 1, 5)
		local gap = (sx / 100 - x) ^ 2 + (sy / 100 - y) ^ 2
		if kind == "flight" and sides:find(side, 1, true) and (not bestGap or gap < bestGap) then
			best, bestGap = name, gap
		end
	end
	return best
end

local function Learned(flights, point, master)
	if master then
		flights.masters[master] = true
	end
	if point and not flights.known[point] then
		flights.known[point] = true
		Note("flights", { name = point })
	elseif master and not point then
		Note("flights", { name = master })
	end
end

function RECORD.TAXIMAP_OPENED()
	local flights = Flights()
	local known = {}
	for index = 1, NumTaxiNodes() do
		local point, kind = TaxiNodeName(index), TaxiNodeGetType(index)
		if kind == "CURRENT" then -- the game's own word on which flight point this flight master serves
			local master = MasterHere()
			if master then
				flights.points[master] = point
				flights.masters[master] = true
			end
		end
		-- News only when an earlier flight map showed this point as not learned: the first look at a
		-- continent's map tells nothing about when its points were found.
		local wasMissing = point and flights.seen[point] and not flights.known[point]
		if point and kind ~= "NONE" then
			flights.seen[point] = true
		end
		if point and (kind == "CURRENT" or kind == "REACHABLE") then -- "DISTANT" ones are not learned yet
			known[point] = true
			if wasMissing then
				Note("flights", { name = point })
			end
		end
	end
	for point in pairs(flights.known) do -- the other continent is not on this map: keep what is known there
		if not known[point] and not ns.OnThisTaxiMap(point) then
			known[point] = true
		end
	end
	flights.known, flights.checked = known, time()
end

function RECORD.UI_INFO_MESSAGE(_, message)
	if message == ERR_NEWTAXIPATH then
		local master = MasterHere()
		Learned(Flights(), master and (Flights().points[master] or ns.FLIGHT_POINTS[master]), master)
	end
end

-- Whether a flight point is named on the flight map open now.
function ns.OnThisTaxiMap(point)
	for index = 1, NumTaxiNodes() do
		if TaxiNodeName(index) == point then
			return true
		end
	end
	return false
end

-- "known", "missing", or nil when the book cannot tell yet.
function ns.FlightStatus(master)
	local flights = JournalCharDB and JournalCharDB.flights
	if not flights then
		return nil
	end
	local point = flights.points[master] or ns.FLIGHT_POINTS[master]
	if flights.masters[master] or point and flights.known[point] then
		return "known"
	end
	-- Only a point a flight map has shown is surely not learned: the other continent's map may not have been opened.
	return point and flights.seen and flights.seen[point] and "missing" or nil
end

-- When and where this character was last seen, kept up while playing; on login the
-- old value becomes "last time you played".
local function Seen()
	local mapID = C_Map.GetBestMapForUnit("player")
	local old = JournalCharDB.lastSeen
	-- At logout the map is often unknown already: keep the zone seen last.
	JournalCharDB.lastSeen = { time = time(), zone = mapID and ns.MapName(mapID) or old and old.zone or nil }
end

function RECORD.PLAYER_ENTERING_WORLD(isLogin)
	standingsSettleAt = GetTime() + LOADING_SETTLE
	JournalCharDB = JournalCharDB or {}
	if isLogin and JournalCharDB.lastSeen then
		JournalCharDB.lastVisit = JournalCharDB.lastSeen -- kept through a reload
	end
	local money = GetMoney()
	if money > 0 or (JournalCharDB.purse or 0) == 0 then -- 0 early in a login is the game not telling yet
		OpenDay().last = money
		JournalCharDB.purse = money
	end
	KeepPortalGold()
	CountExperience()
	Seen()
	if not paceTicker then
		paceTicker = C_Timer.NewTicker(60, function()
			if not UnitIsAFK("player") then
				Pace()
			end
		end)
	end
end

function RECORD.PLAYER_LOGOUT()
	Pace()
	Seen()
end

function RECORD.PLAYER_MONEY()
	OpenDay().last = GetMoney()
	JournalCharDB.purse = GetMoney()
end

-- A quest handed in: what it paid, and where. quests keeps the IDs alone, as days before this did.
function RECORD.QUEST_TURNED_IN(questID, xp, money)
	StartHandIn(questID)
	local day = OpenDay()
	table.insert(day.quests, questID)
	local mapID = C_Map.GetBestMapForUnit("player")
	day.turnIns = day.turnIns or {}
	table.insert(day.turnIns, { id = questID, money = money or 0, xp = xp or 0, at = time(), zone = mapID and ns.MapName(mapID) or nil })
	day.questGold = (day.questGold or 0) + (money or 0)
	day.questXP = (day.questXP or 0) + (xp or 0)
	ns.Unpin({ kind = "quest", key = questID })
	ns.ForgetQuestMarks(questID)
end

function RECORD.PLAYER_LEVEL_UP(level)
	table.insert(OpenDay().levels, level)
end

function RECORD.ZONE_CHANGED_NEW_AREA()
	local mapID = C_Map.GetBestMapForUnit("player")
	local info = mapID and C_Map.GetMapInfo(mapID)
	-- In flight between zones the game names the continent: that is no place the road led through.
	local name = info and info.mapType ~= (Enum.UIMapType and Enum.UIMapType.Continent or 2) and ns.MapName(mapID) or ""
	local zones = OpenDay().zones
	for _, known in ipairs(zones) do
		if known == name then
			return
		end
	end
	if name ~= "" then
		table.insert(zones, name)
	end
	Seen()
end

local recorder = CreateFrame("Frame")
recorder:RegisterEvent("PLAYER_ENTERING_WORLD")
recorder:RegisterEvent("PLAYER_MONEY")
recorder:RegisterEvent("QUEST_TURNED_IN")
recorder:RegisterEvent("PLAYER_LEVEL_UP")
recorder:RegisterEvent("ZONE_CHANGED_NEW_AREA")
recorder:RegisterEvent("CHAT_MSG_LOOT")
recorder:RegisterEvent("ENCOUNTER_END")
recorder:RegisterEvent("PLAYER_DEAD")
recorder:RegisterEvent("PLAYER_XP_UPDATE")
recorder:RegisterEvent("NEW_RECIPE_LEARNED")
recorder:RegisterEvent("UPDATE_FACTION")
recorder:RegisterEvent("PLAYER_LOGOUT")
recorder:RegisterEvent("TAXIMAP_OPENED")
recorder:RegisterEvent("UI_INFO_MESSAGE")
recorder:SetScript("OnEvent", function(_, event, ...)
	if RECORD[event] then
		RECORD[event](...)
	end
end)

-- Auction sales and purchases by day, from Goldwright's ledger. The ledger is kept for the whole
-- account; only what this character's mailbox took in counts ("Name-Realm", "Name-" or "Name").
local function IsMine(event)
	return event.char ~= nil and event.char:match("^([^%-]+)") == UnitName("player")
end

local function Auctions(days)
	local byDay = {}
	local events = Goldwright and Goldwright.LedgerEvents and Goldwright.LedgerEvents(days) or {}
	for _, event in ipairs(events) do
		local key = IsMine(event) and date("%Y-%m-%d", event.t)
		if key then
			byDay[key] = byDay[key] or { sold = 0, spent = 0, sales = 0 }
			local day = byDay[key]
			if event.kind == "sold" then
				day.sold, day.sales = day.sold + (event.money or 0) - (event.cut or 0), day.sales + 1
			elseif event.kind == "bought" then
				day.spent = day.spent + (event.money or 0)
			end
		end
	end
	return byDay
end

-- The first day this character's diary has, as "YYYY-MM-DD", or nil.
function ns.FirstDay()
	local first
	for key in pairs(Days()) do
		first = (not first or key < first) and key or first
	end
	return first
end

function ns.SellsPortals()
	return select(2, UnitClass("player")) == "MAGE"
end

-- The last days, oldest first: { key, time, portals, portalCount, sold, spent, change, record }
function ns.GoldDays(count)
	-- PortalShop counts for the whole account; only a mage opens portals, so only a mage's book shows them.
	local portals = ns.SellsPortals() and KeepPortalGold().days or {}
	local list, auctions, own = {}, Auctions(count), Days()
	local today = date("*t")
	for back = count - 1, 0, -1 do
		-- Midday, a calendar day at a time: a summer-time hour can neither skip nor repeat a day.
		local time = time({ year = today.year, month = today.month, day = today.day - back, hour = 12 })
		local key = date("%Y-%m-%d", time)
		local portal, auction, record = portals[key] or {}, auctions[key] or {}, own[key]
		table.insert(list, {
			key = key, time = time, portals = portal.gold or 0, portalCount = portal.count or 0,
			sold = auction.sold or 0, sales = auction.sales or 0, spent = auction.spent or 0,
			change = record and record.last and record.first and record.last - record.first or 0, record = record,
		})
	end
	return list
end

-- Saves the player's own words about a day.
function ns.WriteDay(key, text)
	local days = Days()
	days[key] = days[key] or key == Today() and OpenDay() or { quests = {}, levels = {}, zones = {} }
	days[key].note = text ~= "" and text or nil
end
