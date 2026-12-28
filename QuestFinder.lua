-- Finds quests by interest: zone, faction, dungeon, reward or kind.
local _, ns = ...

local eligible = {} -- [questID] = can this character ever take it
local groups = {} -- [interest] = built options
local states = {} -- [questID] = { state, reason }, until something changes

local function Contains(list, value)
	for _, entry in ipairs(list) do
		if entry == value then
			return true
		end
	end
	return false
end

local function IsDone(questID)
	return C_QuestLog.IsQuestFlaggedCompleted(questID)
end

-- Faction, race and class never change during a session.
local function IsEligible(questID)
	if eligible[questID] == nil then
		local quest, info = ns.QUEST_MAP[questID], ns.QUEST_INFO[questID]
		local _, _, _, faction, classes, _, hidden = unpack(info or {}, 1, 7)
		local isForClass = not classes or bit.band(classes, 2 ^ (select(3, UnitClass("player")) - 1)) ~= 0
		eligible[questID] = quest ~= nil and info ~= nil and not hidden and isForClass
			and (not faction or faction == UnitFactionGroup("player"))
			and (not quest.races or Contains(quest.races, (select(3, UnitRace("player")))))
	end
	return eligible[questID]
end
ns.IsEligible = IsEligible

-- [profession name] = true for the player's professions.
function ns.PlayerProfessions()
	local names = {}
	for _, index in pairs({ GetProfessions() }) do
		names[(GetProfessionInfo(index))] = true
	end
	return names
end

local function SkillLevel(skillID)
	for _, index in pairs({ GetProfessions() }) do
		local _, _, level, _, _, _, lineID = GetProfessionInfo(index)
		if lineID == skillID then
			return level
		end
	end
	return 0
end
ns.SkillLevel = SkillLevel

-- { name, texture, level, highest, skill } for each profession you know.
function ns.MyTrades()
	local trades = {}
	for _, index in pairs({ GetProfessions() }) do
		local name, texture, level, highest, _, _, skill = GetProfessionInfo(index)
		table.insert(trades, { name = name, texture = texture, level = level, highest = highest, skill = skill })
	end
	return trades
end

local function FactionName(factionID)
	local faction = C_Reputation.GetFactionDataByID(factionID)
	return faction and faction.name or ns.FACTION_NAMES[factionID]
end

ns.FactionName = FactionName

local function Standing(factionID)
	local faction = C_Reputation.GetFactionDataByID(factionID)
	return faction and faction.currentStanding or 0
end

-- Where each standing starts, in reputation points as the game counts them: Hated to Exalted.
local STANDING_FLOORS = { -42000, -6000, -3000, 0, 3000, 9000, 21000, 42000 }

-- The game's own name for a standing: "Neutral" for 0 points.
local function StandingName(points)
	local level = 1
	for index, floor in ipairs(STANDING_FLOORS) do
		level = points >= floor and index or level
	end
	return _G["FACTION_STANDING_LABEL" .. level] or ""
end

ns.StandingAt = StandingName

-- "Needs Neutral with Timbermaw Hold", for a quest that needs a standing.
local function StandingNeed(quest)
	return ("Needs %s with %s"):format(StandingName(quest.standing[2]), FactionName(quest.standing[1]) or "a faction")
end

-- "you are Hostile, 3,400 to go": how far you are from the standing a quest needs, or nil when you have it.
function ns.StandingGap(questID)
	local quest = ns.QUEST_MAP[questID]
	local faction = quest and quest.standing and C_Reputation.GetFactionDataByID(quest.standing[1])
	local points = faction and faction.currentStanding or 0
	if not quest or not quest.standing or points >= quest.standing[2] then
		return nil
	end
	local now = faction and _G["FACTION_STANDING_LABEL" .. (faction.reaction or 0)] or StandingName(points)
	return ("you are %s, %s to go"):format(now, BreakUpLargeNumbers(quest.standing[2] - points)), StandingNeed(quest)
end

local function QuestName(questID)
	local info = ns.QUEST_INFO[questID]
	return info and info[1] or ("quest " .. questID)
end

local function FindState(questID)
	if IsDone(questID) then
		return "done"
	elseif C_QuestLog.IsOnQuest(questID) then
		return "active"
	end
	local quest = ns.QUEST_MAP[questID]
	if not quest then
		return "later", "Not in the quest guide"
	end
	for _, otherID in ipairs(quest.closedBy or {}) do
		if IsDone(otherID) or C_QuestLog.IsOnQuest(otherID) then
			return "closed"
		end
	end
	for _, otherID in ipairs(quest.all or {}) do
		if IsEligible(otherID) and not IsDone(otherID) then
			return "later", "After: " .. QuestName(otherID)
		end
	end
	local firstMissing
	for _, otherID in ipairs(quest.any or {}) do
		if IsDone(otherID) then
			firstMissing = nil
			break
		elseif IsEligible(otherID) then
			firstMissing = firstMissing or otherID
		end
	end
	if firstMissing then
		return "later", "After: " .. QuestName(firstMissing)
	elseif quest.min > UnitLevel("player") then
		return "later", "Needs level " .. quest.min
	elseif quest.skill and SkillLevel(quest.skill[1]) < quest.skill[2] then
		local skill = ns.SKILL_NAMES[quest.skill[1]] or "a skill"
		return "later", quest.skill[2] > 1 and ("Needs %s %d"):format(skill, quest.skill[2]) or "Needs " .. skill -- any Fishing at all
	elseif quest.standing and Standing(quest.standing[1]) < quest.standing[2] then
		return "later", StandingNeed(quest)
	elseif quest.event and not (type(quest.event) == "string" and ns.HolidayToday(quest.event)) then
		local back = type(quest.event) == "string" and ns.HolidayNext(quest.event) -- "Only during Darkmoon Faire, from 4 January"
		return "later", type(quest.event) == "string" and "Only during " .. quest.event .. (back and ", from " .. ns.Date("%d %B", back) or "")
			or "World event only"
	end
	return "ready"
end

-- Whether a quest can be picked up once the quests in willDo (a set of IDs) are handed in, and which of
-- them it waits for: for the tracker's route, which plans a chain's quests in order. A level, skill,
-- standing or event the quest needs and you lack is not counted on: false. Gaining a level on the way is not
-- foreseen.
function ns.QuestOpensAfter(questID, willDo)
	local quest = ns.QUEST_MAP[questID]
	if not quest or IsDone(questID) then
		return false
	end
	for _, otherID in ipairs(quest.closedBy or {}) do
		if IsDone(otherID) or C_QuestLog.IsOnQuest(otherID) then
			return false
		end
	end
	local after = {}
	for _, otherID in ipairs(quest.all or {}) do
		if IsEligible(otherID) and not IsDone(otherID) then
			if not willDo[otherID] then
				return false
			end
			table.insert(after, otherID)
		end
	end
	local isAnyDone, isAnyOpen, anyToDo = false, false, nil
	for _, otherID in ipairs(quest.any or {}) do
		if IsDone(otherID) then
			isAnyDone = true
			break
		elseif IsEligible(otherID) then
			isAnyOpen = true
			anyToDo = anyToDo or (willDo[otherID] and otherID or nil)
		end
	end
	if not isAnyDone and isAnyOpen then
		if not anyToDo then
			return false
		end
		table.insert(after, anyToDo)
	end
	if quest.min > UnitLevel("player") or (quest.skill and SkillLevel(quest.skill[1]) < quest.skill[2])
		or (quest.standing and Standing(quest.standing[1]) < quest.standing[2])
		or (quest.event and not (type(quest.event) == "string" and ns.HolidayToday(quest.event))) then
		return false
	end
	return true, after
end

-- Holidays on today, as the game's calendar has them (event quests are ready only then). The
-- calendar is asked for its data once; its month is read, never changed.
local holidays, holidaysAt
local calendar = CreateFrame("Frame")
calendar:RegisterEvent("PLAYER_LOGIN")
calendar:RegisterEvent("CALENDAR_UPDATE_EVENT_LIST")
calendar:SetScript("OnEvent", function(_, event)
	if event == "PLAYER_LOGIN" and C_Calendar and C_Calendar.OpenCalendar then
		pcall(C_Calendar.OpenCalendar)
	end
	holidays = nil
end)
-- Whether the realm's clock is inside one of the holiday's dates from the game's holiday table
-- (Data/QuestMap.lua). This client's calendar leaves some out: Feast of Winter Veil is not on it.
local function IsInHolidayDates(name)
	local dates = ns.HOLIDAY_DATES and ns.HOLIDAY_DATES[name]
	if not (dates and C_DateAndTime) then
		return false
	end
	local ok, now = pcall(C_DateAndTime.GetCurrentCalendarTime)
	if not (ok and now) then
		return false
	end
	local clock = time({ year = now.year, month = now.month, day = now.monthDay, hour = now.hour, min = now.minute })
	for _, date in ipairs(dates) do
		local year, month, day, hour, hours = unpack(date)
		-- One that comes every year may have started last year (Winter Veil runs into January).
		for _, startYear in ipairs(year == 0 and { now.year, now.year - 1 } or { year }) do
			local start = time({ year = startYear, month = month, day = day, hour = hour, min = 0 })
			if clock >= start and clock < start + hours * 3600 then
				return true
			end
		end
	end
	return false
end

-- When the holiday next starts, from the game's holiday table: a time(), or nil when the table has no later date.
function ns.HolidayNext(name)
	if not C_DateAndTime then
		return nil
	end
	local ok, now = pcall(C_DateAndTime.GetCurrentCalendarTime)
	if not (ok and now and ns.HOLIDAY_DATES and ns.HOLIDAY_DATES[name]) then
		return nil
	end
	local clock, soonest = time({ year = now.year, month = now.month, day = now.monthDay, hour = now.hour, min = now.minute }), nil
	for _, date in ipairs(ns.HOLIDAY_DATES[name]) do
		local year, month, day, hour = unpack(date)
		for _, startYear in ipairs(year == 0 and { now.year, now.year + 1 } or { year }) do
			local start = time({ year = startYear, month = month, day = day, hour = hour, min = 0 })
			if start > clock and (not soonest or start < soonest) then
				soonest = start
			end
		end
	end
	return soonest
end

-- "from 4 January": when the holiday of a quest is back, while it is not on. Nil when it is on, the quest
-- has no holiday, or the game's holiday table has no later date.
function ns.EventBack(questID)
	local event = (ns.QUEST_MAP[questID] or {}).event
	if type(event) ~= "string" or ns.HolidayToday(event) then
		return nil
	end
	local back = ns.HolidayNext(event)
	return back and "from " .. ns.Date("%d %B", back) or nil
end

-- For a quest whose event is not on now: "Darkmoon Faire from 4 January" (the next date in the game's
-- holiday table), or "only during Darkmoon Faire" when the table has none. Nil when it is on, or has no event.
function ns.EventWait(questID)
	local event = (ns.QUEST_MAP[questID] or {}).event
	if type(event) ~= "string" or ns.HolidayToday(event) then
		return nil
	end
	local back = ns.HolidayNext(event)
	return back and ("%s from %s"):format(event, ns.Date("%d %B", back)) or ("only during %s"):format(event)
end

function ns.HolidayToday(name)
	if not (C_Calendar and C_Calendar.GetNumDayEvents and C_Calendar.GetMonthInfo and C_DateAndTime) then
		return IsInHolidayDates(name)
	end
	if not holidays or GetTime() - holidaysAt > 600 then
		holidays, holidaysAt = {}, GetTime()
		local ok, now = pcall(C_DateAndTime.GetCurrentCalendarTime)
		local shown = C_Calendar.GetMonthInfo(0)
		if ok and now and shown then
			local offset = (now.year - shown.year) * 12 + now.month - shown.month
			for index = 1, C_Calendar.GetNumDayEvents(offset, now.monthDay) or 0 do
				local day = C_Calendar.GetDayEvent(offset, now.monthDay, index)
				if day and day.title then
					holidays[day.title] = true
				end
			end
		end
	end
	return holidays[name] == true or IsInHolidayDates(name)
end

-- Returns a state and, for "later", the reason:
-- ready: can be picked up now, active: in the quest log, later: not yet,
-- done: completed, closed: another quest replaced it.
function ns.QuestState(questID)
	local known = states[questID]
	if not known then
		known = { FindState(questID) }
		states[questID] = known
	end
	return known[1], known[2]
end

-- Call when quests, level, skills or reputation may have changed.
function ns.ForgetStates()
	wipe(states)
end

-- Collects quests under named options. Options are sorted by name.
local function Collector()
	local options, byName = {}, {}
	-- amount: how much the quest gives of what the option is about, for sorting by it
	local function Add(name, questID, note, amount)
		local option = byName[name]
		if not option then
			option = { name = name, quests = {}, notes = {}, amounts = {} }
			byName[name] = option
			table.insert(options, option)
		end
		if not option.notes[questID] then
			table.insert(option.quests, questID)
			option.notes[questID], option.amounts[questID] = note, amount
		elseif note ~= "" then
			option.notes[questID] = option.notes[questID] .. ", " .. note
		end
	end
	local function Finish()
		table.sort(options, function(a, b)
			return a.name < b.name
		end)
		return options
	end
	return Add, Finish
end

local function FactionOptions()
	local Add, Finish = Collector()
	local ids = {}
	for questID, quest in pairs(ns.QUEST_MAP) do
		local rep = IsEligible(questID) and quest.rep or {}
		for index = 1, #rep, 2 do
			local name = FactionName(rep[index])
			if name and rep[index + 1] > 0 and ns.IsFactionForMe(rep[index]) then -- a quest both sides take raises only your own
				Add(name, questID, ("+%d reputation"):format(rep[index + 1]), rep[index + 1])
				ids[name] = rep[index]
			end
		end
	end
	local options = Finish()
	for _, option in ipairs(options) do
		option.texture = ns.FactionIcon(ids[option.name])
		option.icon = not option.texture and ns.LORE_ICONS.faction or nil
	end
	return options
end

-- A dungeon's quests, plus every quest that has to be done before them.
local function DungeonOptions()
	local options = {}
	for _, dungeon in ipairs(ns.DUNGEONS) do
		local name, minLevel, maxLevel, isRaid, questIDs, mapID, x, y = unpack(dungeon, 1, 8)
		local option = { name = name, quests = {}, notes = {}, kind = "dungeons", key = name }
		option.low, option.high, option.isRaid = minLevel, maxLevel, isRaid
		option.entrance = mapID and { map = mapID, x = x / 100, y = y / 100 }
		option.keys, option.attune = dungeon.keys or {}, dungeon.attune or {}
		option.sub = ("%s, level %d-%d"):format(isRaid and "Raid" or "Dungeon", minLevel, maxLevel)
		local picture = ns.DungeonIcon(name, isRaid)
		option.texture, option.icon, option.glow = picture.texture, picture.atlas, picture.glow
		local function Add(questID, note)
			if IsEligible(questID) and not option.notes[questID] then
				table.insert(option.quests, questID)
				option.notes[questID] = note
				local quest = ns.QUEST_MAP[questID]
				for _, list in ipairs({ quest.all or {}, quest.any or {} }) do
					for _, earlierID in ipairs(list) do
						Add(earlierID, isRaid and "Leads to a raid quest" or "Leads to a dungeon quest")
					end
				end
			end
		end
		for _, questID in ipairs(questIDs) do
			Add(questID, isRaid and "Raid quest" or "Dungeon quest")
		end
		for _, questID in ipairs(questIDs) do -- may have been reached as a lead-in first
			if option.notes[questID] then
				option.notes[questID] = isRaid and "Raid quest" or "Dungeon quest"
			end
		end
		-- A raid, or a door that needs a key or an attunement, is worth a page without quests.
		if #option.quests > 0 or isRaid or #option.keys + #option.attune > 0 then
			table.insert(options, option)
		end
	end
	return options
end

function ns.IsWearable(itemID)
	local _, _, _, equipSlot = C_Item.GetItemInfoInstant(itemID)
	return equipSlot ~= nil and equipSlot ~= "" and not equipSlot:find("NON_EQUIP", 1, true)
end

local function RewardOptions()
	local Add, Finish = Collector()
	local pictures = {} -- the first reward of each kind shows what the kind is
	local items = {} -- [kind] = { [itemID] = the item, as an option of its own: its quests }
	for questID, quest in pairs(ns.QUEST_MAP) do
		for _, itemID in ipairs(IsEligible(questID) and quest.reward or {}) do
			local _, itemType, _, equipSlot, icon = C_Item.GetItemInfoInstant(itemID)
			local name = ns.IsWearable(itemID) and _G[equipSlot] or itemType or "Other"
			local itemName = ns.QUEST_ITEM_NAMES[itemID] -- every reward is named in the data
			Add(name, questID, itemName)
			pictures[name] = pictures[name] or icon
			items[name] = items[name] or {}
			local item = items[name][itemID]
			if not item then
				item = { name = itemName, itemID = itemID, texture = icon, quests = {}, notes = {} }
				items[name][itemID] = item
			end
			if not item.notes[questID] then
				table.insert(item.quests, questID)
				item.notes[questID] = ""
			end
		end
	end
	local options = Finish()
	for _, option in ipairs(options) do
		option.texture = pictures[option.name]
		option.items = {}
		for _, item in pairs(items[option.name]) do
			table.insert(option.items, item)
		end
		table.sort(option.items, function(a, b)
			return a.name < b.name or a.name == b.name and a.itemID < b.itemID
		end)
	end
	return options
end

-- Class, profession, event and other special quests.
-- The profession spells, whose icons the game has for each profession.
local PROFESSION_SPELLS = {
	Alchemy = 2259, Blacksmithing = 2018, Leatherworking = 2108, Tailoring = 3908, Engineering = 4036, Enchanting = 7411,
	Cooking = 2550, ["First Aid"] = 3273, Fishing = 7620, Herbalism = 2366, Mining = 2575,
}
local KIND_ATLASES = {
	Epic = "questlog-questtypeicon-legendary", Legendary = "questlog-questtypeicon-legendary", Special = "questlog-questtypeicon-important",
	Reputation = "questlog-questtypeicon-story", Invasion = "questlog-questtypeicon-pvp",
}

-- The picture of a kind of quest (class, profession, festival, event): an atlas, or a texture.
function ns.KindIcon(name)
	local spell = PROFESSION_SPELLS[name]
	local class = name:upper():gsub(" ", "")
	if spell then
		return nil, C_Spell.GetSpellTexture(spell)
	elseif LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[class] then
		return "classicon-" .. class:lower()
	elseif name == "Night Elf" then
		return nil, "Interface\\Icons\\INV_Misc_Head_Elf_02"
	elseif name == "Darkmoon Faire" then
		return nil, "Interface\\Icons\\INV_Misc_Ticket_Darkmoon_01"
	end
	return KIND_ATLASES[name] or "questlog-questtypeicon-clockyellow" -- seasons, festivals and events
end

-- The same kind as a bare mark, no background, to sit with the places' house in a list:
-- a profession's tool, the class quest mark for a class or a people, the clock for the rest.
function ns.KindMark(name)
	local class = name:upper():gsub(" ", "")
	if PROFESSION_SPELLS[name] then
		return "worldquest-icon-" .. name:lower():gsub(" ", "")
	elseif name == "Night Elf" or LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[class] then
		return "questlog-questtypeicon-class"
	elseif name == "Camping" then -- a skill of this realm, not a festival
		return "questlog-questtypeicon-quest"
	end
	return KIND_ATLASES[name] or "questlog-questtypeicon-clockyellow"
end

local function KindOptions()
	local Add, Finish = Collector()
	for questID in pairs(ns.QUEST_MAP) do
		local zone = IsEligible(questID) and ns.QUEST_INFO[questID][3] or 0
		if zone < 0 and ns.QUEST_SORTS[-zone] then
			Add(ns.QUEST_SORTS[-zone], questID, "")
		end
	end
	local options = Finish()
	for _, option in ipairs(options) do
		option.icon, option.texture = ns.KindIcon(option.name)
	end
	return options
end

ns.INTERESTS = {
	{ key = "zone", title = "Zone" }, -- the quests of the place shown
	{ key = "factions", title = "Factions", build = FactionOptions },
	{ key = "dungeons", title = "Instances", build = DungeonOptions },
	{ key = "items", title = "Items", build = RewardOptions },
	{ key = "other", title = "Other", build = KindOptions },
	{ key = "marks", title = "Tracked" },
}

ns.INTEREST = {} -- by key
for _, interest in ipairs(ns.INTERESTS) do
	ns.INTEREST[interest.key] = interest
end

function ns.InterestOptions(interest)
	if not interest.build then
		return {}
	end
	groups[interest.key] = groups[interest.key] or interest.build()
	return groups[interest.key]
end

-- Every quest that can be picked up on a map.
-- Whether a map lies in an area: the area itself, or for a continent or the world a map
-- inside it. A zone is only itself: a city inside it keeps its own quests.
local inside = {}
function ns.MapInArea(map, area)
	if map == area then
		return true
	end
	inside[area] = inside[area] or {}
	local known = inside[area][map]
	if known == nil then
		local info = C_Map.GetMapInfo(area)
		known = false
		if not info or info.mapType >= Enum.UIMapType.Zone then
			inside[area][map] = false
			return false
		end
		local at, steps = map, 0
		while at and at > 0 and steps < 10 do
			if at == area then
				known = true
				break
			end
			local info = C_Map.GetMapInfo(at)
			at, steps = info and info.parentMapID, steps + 1
		end
		inside[area][map] = known
	end
	return known
end

-- An option cut down to the quests that start in an area, or nil when none does. A dungeon
-- whose entrance is in the area keeps all its quests.
function ns.AreaOption(option, area)
	if option.entrance and ns.MapInArea(option.entrance.map, area) then
		return option
	end
	local copy = setmetatable({ quests = {} }, { __index = option })
	for _, questID in ipairs(option.quests) do
		for _, place in ipairs(ns.QuestPlaces(questID)) do
			if ns.MapInArea(place.map, area) then
				table.insert(copy.quests, questID)
				break
			end
		end
	end
	return #copy.quests > 0 and copy or nil
end

-- The quests that start in a zone, or anywhere in a continent.
function ns.ZoneOption(mapID)
	-- Inside a dungeon its own map has nothing (the data puts it all at the entrance): its quests instead.
	local mapName, instanceName = ns.MapName(mapID), IsInInstance and IsInInstance() and GetInstanceInfo() or nil
	for _, dungeon in ipairs(ns.DUNGEONS or {}) do
		if dungeon[1] == mapName or dungeon[1] == instanceName then
			for _, known in ipairs(ns.InterestOptions(ns.INTEREST.dungeons)) do
				if known.key == dungeon[1] then
					return known
				end
			end
		end
	end
	-- Where each quest starts, read straight from the data: whether one is here, not its places in order.
	local option = { name = mapName, quests = {}, notes = {} }
	for questID, quest in pairs(ns.QUEST_MAP) do
		if IsEligible(questID) then
			local isHere = false
			for _, index in ipairs(quest.at or {}) do
				local giver = ns.QUEST_STARTERS[index]
				for offset = 2, #giver, 3 do
					isHere = isHere or ns.MapInArea(giver[offset], mapID)
				end
			end
			if isHere then
				table.insert(option.quests, questID)
				option.notes[questID] = ""
			end
		end
	end
	return option
end

-- { giver = name, map = uiMapID, x = 0..1, y = 0..1 } for each place of people, creatures or objects.
-- The data puts all that is inside a dungeon at its entrance: such a place is marked inside it.
local entrances
local function DungeonAt(map, x, y)
	if not entrances then
		entrances = {}
		for _, dungeon in ipairs(ns.DUNGEONS or {}) do
			if dungeon[6] then -- a dungeon whose entrance is known
				entrances[dungeon[6]] = entrances[dungeon[6]] or {}
				table.insert(entrances[dungeon[6]], dungeon)
			end
		end
	end
	for _, dungeon in ipairs(entrances[map] or {}) do
		if math.abs(dungeon[7] - x) < 0.2 and math.abs(dungeon[8] - y) < 0.2 then
			return dungeon[1]
		end
	end
end

-- How far each place is from the player: a function of (map, x, y), x and y from 0 to 1. On
-- another continent is farther than anywhere on this one. Where the game gives no position (in
-- an instance), every place is as far, and lists keep their order.
-- Where a place of a map lies in the world never changes: kept, so lists sorted again and again as you
-- move ask the game once. { continent, x, y }, or false where the game cannot place it.
local worldGet, worldOf = nil, {}
local function WorldOf(map, x, y)
	local get = C_Map.GetWorldPosFromMapPos
	if get ~= worldGet then -- (another world: the tests')
		worldGet, worldOf = get, {}
	end
	local byX = worldOf[map]
	if not byX then
		byX = {}
		worldOf[map] = byX
	end
	local byY = byX[x]
	if not byY then
		byY = {}
		byX[x] = byY
	end
	local world = byY[y]
	if world == nil then
		local where, at = get(map, CreateVector2D(x, y))
		world = at and { where, at.x, at.y } or false
		byY[y] = world
	end
	return world
end

function ns.DistanceFromPlayer()
	local here = C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
	local position = here and C_Map.GetWorldPosFromMapPos and CreateVector2D and C_Map.GetPlayerMapPosition(here, "player")
	local continent, spot
	if position then
		continent, spot = C_Map.GetWorldPosFromMapPos(here, position)
	end
	local sx, sy = spot and spot.x, spot and spot.y
	return function(map, x, y)
		if not spot then
			return 0
		end
		local world = WorldOf(map, x, y)
		return world and world[1] == continent and math.sqrt((world[2] - sx) ^ 2 + (world[3] - sy) ^ 2) or math.huge
	end
end

-- The list nearest the player first; distanceOf(item, Distance) says how far an item is. Equals keep their order.
function ns.NearestFirst(list, distanceOf)
	local Distance, distance, order = ns.DistanceFromPlayer(), {}, {}
	for index, item in ipairs(list) do
		distance[index], order[index] = distanceOf(item, Distance), index
	end
	table.sort(order, function(a, b)
		local da, db = distance[a], distance[b]
		if da ~= db then
			return da < db
		end
		return a < b
	end)
	for index, at in ipairs(order) do
		order[index] = list[at]
	end
	return order
end

-- Where givers stand, the nearest to the player first: a giver in many towns is named by the closest.
-- The places themselves never change: made once for each list of givers (key: the data's own table), and
-- only sorted for where you stand now. A new list each time; the places in it are shared, never changed.
local placesOf = {} -- [list][key] = places
local function AllPlaces(list, indexes, key)
	local kept = placesOf[list]
	if not kept then
		kept = setmetatable({}, { __mode = "k" })
		placesOf[list] = kept
	end
	local places = key and kept[key]
	if places then
		return places
	end
	places = {}
	if type(indexes) == "function" then
		indexes = indexes()
	end
	for _, index in ipairs(indexes or {}) do
		local giver = list[index]
		for offset = 2, #giver, 3 do
			local map, x, y = giver[offset], giver[offset + 1], giver[offset + 2]
			table.insert(places, { giver = giver[1], map = map, x = x / 100, y = y / 100, inside = DungeonAt(map, x, y) })
		end
	end
	if key then
		kept[key] = places
	end
	return places
end

local function PlaceDistance(place, Distance)
	return Distance(place.map, place.x, place.y)
end

local function ReadPlaces(list, indexes, key)
	local places = AllPlaces(list, indexes, key)
	if #places > 1 then
		return ns.NearestFirst(places, PlaceDistance)
	end
	return { places[1] }
end

-- The nearest of them: ReadPlaces(...)[1], without sorting them all.
local function NearestPlace(list, indexes, key)
	local places = AllPlaces(list, indexes, key)
	if #places <= 1 then
		return places[1]
	end
	local Distance = ns.DistanceFromPlayer()
	local best, low = nil, nil
	for _, place in ipairs(places) do
		local d = Distance(place.map, place.x, place.y)
		if not best or d < low then
			best, low = place, d
		end
	end
	return best
end

-- "Westfall at 42.5, 71.7", or "inside The Deadmines (entrance: Westfall at 42.5, 71.7)".
function ns.WhereText(place)
	local at = ("%s at %.1f, %.1f"):format(ns.MapName(place.map), place.x * 100, place.y * 100)
	return place.inside and ("inside %s (entrance: %s)"):format(place.inside, at) or at
end

local NO_QUEST = {} -- quests the database does not know

function ns.QuestPlaces(questID)
	local at = (ns.QUEST_MAP[questID] or NO_QUEST).at
	return ReadPlaces(ns.QUEST_STARTERS, at, at)
end

-- Every place a quest is picked up, in the data's order, not sorted: the list itself, shared, only to read.
function ns.QuestPlacesKept(questID)
	local at = (ns.QUEST_MAP[questID] or NO_QUEST).at
	return AllPlaces(ns.QUEST_STARTERS, at, at)
end

-- The nearest place a quest is picked up: QuestPlaces(questID)[1], quicker.
function ns.QuestPlace(questID)
	local at = (ns.QUEST_MAP[questID] or NO_QUEST).at
	return NearestPlace(ns.QUEST_STARTERS, at, at)
end

function ns.FinishPlaces(questID)
	local quest = ns.QUEST_MAP[questID] or NO_QUEST
	local at = quest.to or quest.at
	return ReadPlaces(ns.QUEST_STARTERS, at, at)
end

-- { name, itemID or nil } for each objective, without its places: quick.
function ns.QuestGoalNames(questID)
	local goals = {}
	for _, goal in ipairs((ns.QUEST_MAP[questID] or NO_QUEST).goals or {}) do
		local itemID = goal[1] > 0 and goal[1] or nil
		local target = goal[2] and ns.QUEST_TARGETS[goal[2]]
		goals[#goals + 1] = { name = itemID and ns.ItemName(itemID) or target and target[1], itemID = itemID }
	end
	return goals
end

-- { name, itemID or nil, places } for each objective.
function ns.QuestGoals(questID)
	local goals = {}
	for _, goal in ipairs((ns.QUEST_MAP[questID] or NO_QUEST).goals or {}) do
		local itemID = goal[1] > 0 and goal[1] or nil
		local places = ReadPlaces(ns.QUEST_TARGETS, function()
			return { unpack(goal, 2) }
		end, goal)
		local name -- the item's, else the creature's or object's
		if itemID then
			name = ns.ItemName(itemID)
		else
			name = places[1] and places[1].giver
		end
		table.insert(goals, { name = name, itemID = itemID, places = places })
	end
	return goals
end

-- Whether a dungeon's quest is done inside it: an objective, or whoever takes it back, is there.
-- The data puts all that is inside a dungeon at its entrance.
function ns.QuestInside(questID, entrance)
	local function IsThere(place)
		return place.map == entrance.map and math.abs(place.x - entrance.x) < 0.002 and math.abs(place.y - entrance.y) < 0.002
	end
	for _, goal in ipairs(ns.QuestGoals(questID)) do
		for _, place in ipairs(goal.places) do
			if IsThere(place) then
				return true
			end
		end
	end
	for _, place in ipairs(ns.FinishPlaces(questID)) do
		if IsThere(place) then
			return true
		end
	end
	return false
end

-- The data's name, else the game's; nil while the game loads it (the book is drawn again when
-- it has it, UI.lua).
function ns.ItemName(itemID)
	local name = ns.QUEST_ITEM_NAMES[itemID] or C_Item.GetItemNameByID(itemID)
	if not name and C_Item.RequestLoadItemDataByID then
		C_Item.RequestLoadItemDataByID(itemID)
	end
	return name
end

local STATE_ORDER = { ready = 1, active = 2, later = 3, done = 4 }

local EASY = 10 -- levels below yours that make a quest a detour
function ns.IsEasy(level)
	return level < UnitLevel("player") - EASY
end

-- Quest entries of an option that match the search, easiest to pick up first.
function ns.FindQuests(option, search, onlyReady)
	local entries = {}
	for _, questID in ipairs(option.quests) do
		local state, reason = ns.QuestState(questID)
		if STATE_ORDER[state] and (state == "ready" or not onlyReady) then
			local info = ns.QUEST_INFO[questID]
			local entry = { id = questID, title = info[1], level = info[2], state = state, reason = reason, note = option.notes[questID] }
			if search == "" or ns.Matches(search, entry.title, tostring(questID), entry.note) then
				entry.places = ns.QuestPlaces(questID)
				table.insert(entries, entry)
			end
		end
	end
	table.sort(entries, function(a, b)
		if a.state ~= b.state then
			return STATE_ORDER[a.state] < STATE_ORDER[b.state]
		elseif ns.IsEasy(a.level) ~= ns.IsEasy(b.level) then
			return ns.IsEasy(b.level)
		elseif a.level ~= b.level then
			return a.level < b.level
		end
		return a.id < b.id
	end)
	return entries
end

-- Quests of an option that are not completed yet.
function ns.CountOpen(option)
	local count = 0
	for _, questID in ipairs(option.quests) do
		if not IsDone(questID) then
			count = count + 1
		end
	end
	return count
end

-- Where a quest starts when it has no place on the map.
function ns.StartNote(questID)
	local itemID = ((ns.QUEST_MAP[questID] or NO_QUEST)["from"] or {})[1]
	if itemID then
		return "Starts from an item: " .. (ns.QUEST_ITEM_NAMES[itemID] or itemID)
	end
	return "Pickup place unknown"
end
