-- The first spread of the book. Left: you, today, and what you are after. Right: where
-- your quests take you, and what else is worth a look. A search looks through the whole game.
local _, ns = ...

local MAX_TRAVELS, MAX_CHAINS, MAX_DUNGEONS, MAX_ZONES = 7, 5, 3, 4
local NOTES_HEIGHT = 190
local WIDE_FACTOR = 2 -- a wide book has room for longer lists

local flows, notes

local function Add(entries, entry)
	table.insert(entries, entry)
end

local function AddItems(entries, heading, items, emptyText)
	Add(entries, { heading = heading })
	for _, item in ipairs(items) do
		Add(entries, ns.ItemEntry(item))
	end
	if #items == 0 then
		Add(entries, { text = emptyText, faded = true })
	end
end

local MAX_ZONE_LINES = 20

local function RecipesLeft(count)
	return count == 1 and "1 recipe you do not know yet" or ("%d recipes you do not know yet"):format(count)
end

local function OverallProgress()
	local total = { done = 0, total = 0, zones = {} }
	for _, zone in ipairs(ns.Zones()) do
		local count = ns.Progress(zone)
		total.done, total.total = total.done + count.done, total.total + count.total
		if count.total > 0 then
			table.insert(total.zones, { name = zone.name, done = count.done, total = count.total,
				isZone = zone.isPlace and not ns.IsDungeonName(zone.name) })
		end
	end
	return total
end
ns.OverallProgress = OverallProgress -- the Done tab's bar counts the same way

-- The tooltip of the known quests bar: each zone you have quested in, most done first.
-- Dungeons, class quests and the like count in the total but are not listed.
local function ZoneProgressTip(overall)
	return function()
		local started, untouched = {}, 0
		for _, zone in ipairs(overall.zones) do
			if zone.isZone and zone.done > 0 then
				table.insert(started, zone)
			elseif zone.isZone then
				untouched = untouched + 1
			end
		end
		table.sort(started, function(a, b)
			return a.done > b.done or a.done == b.done and a.name < b.name
		end)
		local lines = { { "Known quests", isHeading = true, value = ("%d%%"):format(overall.done / math.max(overall.total, 1) * 100) } }
		for index = 1, math.min(MAX_ZONE_LINES, #started) do
			local zone = started[index]
			table.insert(lines, { zone.name, value = ("%d / %d  %d%%"):format(zone.done, zone.total, zone.done / zone.total * 100),
				color = zone.done == zone.total and { 0.3, 1, 0.3 } or nil })
		end
		if #started > MAX_ZONE_LINES then
			table.insert(lines, { ("And %d more zones you have quested in."):format(#started - MAX_ZONE_LINES), isNote = true })
		end
		if untouched > 0 then
			table.insert(lines, { untouched == 1 and "1 zone with no quest done yet." or ("%d zones with no quest done yet."):format(untouched), isNote = true })
		end
		table.insert(lines, { "Dungeons, battlegrounds and class quests count in the total.", isNote = true })
		return lines
	end
end

-- "2 to hand in here, 8 to do here, 3 to pick up": where you go, not which zone a quest is filed under
local function TravelText(finished, active, ready, easy)
	local parts = {}
	for _, part in ipairs({ { finished, "%d to hand in here" }, { active, "%d to do here" }, { ready, "%d to pick up" }, { easy or 0, "%d far below your level" } }) do
		if part[1] > 0 then
			table.insert(parts, part[2]:format(part[1]))
		end
	end
	return #parts > 0 and table.concat(parts, ", ") or "Nothing to do here right now"
end

local function AddHere(entries)
	local mapID = C_Map.GetBestMapForUnit("player")
	if not mapID then
		return
	end
	local finished, active = 0, 0
	local zone = { kind = "zones", name = ns.MapName(mapID), quests = {} }
	for _, item in ipairs(ns.Zones()) do
		zone = item.name == zone.name and item or zone
	end
	local ready, _, easy = ns.OpenCount(zone) -- counted like the zone's page
	for _, place in ipairs(ns.Travels()) do
		if place.name == ns.MapName(mapID) then
			finished, active = place.finished, place.active
		end
	end
	-- Quests here for the faction you watch, to pick up now.
	local favored, faction = 0, nil
	for _, questID in ipairs(ns.ItemQuestIDs(zone)) do
		local raise, name = ns.WatchedRaise(questID)
		if raise and ns.QuestState(questID) == "ready" then
			favored, faction = favored + 1, name
		end
	end
	local sub = TravelText(finished, active, ready, easy)
	if favored > 0 then
		sub = ("%s; %d for %s"):format(sub, favored, faction)
	end
	Add(entries, { heading = "You are here" })
	Add(entries, {
		icon = "Waypoint-MapPin-Tracked",
		name = ns.MapName(mapID),
		sub = sub,
		favored = favored > 0,
		onClick = function()
			ns.OpenItem(zone) -- the zone's page, like every other zone on this page
		end,
	})
end

local function AddFinished(entries, quests)
	local finished = {}
	for _, quest in ipairs(quests) do
		if quest.status == "complete" then
			table.insert(finished, quest)
		end
	end
	-- The nearest hand-in first (FinishPlaces gives each quest's nearest place); those waiting for their event last.
	finished = ns.NearestFirst(finished, function(quest, Distance)
		local place = ns.FinishPlaces(quest.id)[1]
		return place and place.map and Distance(place.map, place.x, place.y) or math.huge
	end)
	local now, waiting = {}, {}
	for _, quest in ipairs(finished) do
		table.insert(ns.EventWait(quest.id) and waiting or now, quest)
	end
	for _, quest in ipairs(waiting) do
		table.insert(now, quest)
	end
	finished = now
	Add(entries, { heading = ("Ready to hand in (%d)"):format(#finished) })
	for _, quest in ipairs(finished) do
		-- Where it is handed in, not the heading it sits under in the log.
		local place = ns.FinishPlaces(quest.id)[1]
		local where = place and place.map and ns.MapName(place.map)
		Add(entries, {
			icon = ns.QuestAtlas(quest.id, true),
			name = ns.QuestName(quest.id, quest.level, quest.title),
			isElite = select(2, ns.QuestName(quest.id, quest.level, quest.title)),
			levelColor = ns.QuestLevelInk(quest.id, quest.level),
			questID = quest.id, -- shift-click links it in chat
			-- A quest waiting for its event says when the event is back.
			sub = table.concat({ where and where ~= "" and ((place.giver and place.giver ~= "") and ("%s, %s"):format(place.giver, where) or where) or quest.zone or "", ns.EventWait(quest.id) }, "; "):gsub("^; ", ""),
			onClick = function()
				ns.OpenQuest(quest.id)
			end,
		})
	end
	if #finished == 0 then
		Add(entries, { text = #quests > 0 and "None of your quests are finished yet." or "Your quest log is empty.", faded = true })
	end
	if #quests > 0 then
		Add(entries, {
			icon = "questlog-questtypeicon-quest",
			name = #quests == 1 and "The 1 quest in your log" or ("All %d quests in your log"):format(#quests),
			onClick = function()
				ns.OpenTab("log")
			end,
		})
	end
end

local function AddUnfinished(entries, quests)
	local unfinished = {}
	for _, quest in ipairs(quests) do
		if quest.status ~= "complete" then
			table.insert(unfinished, quest)
		end
	end
	if #unfinished == 0 then
		return
	end
	Add(entries, { heading = ("Still to do (%d)"):format(#unfinished) })
	for _, quest in ipairs(unfinished) do
		local missing = ns.MissingText(quest.id)
		Add(entries, {
			icon = ns.QuestAtlas(quest.id, true),
			gray = true,
			name = ns.QuestName(quest.id, quest.level, quest.title),
			isElite = select(2, ns.QuestName(quest.id, quest.level, quest.title)),
			levelColor = ns.QuestLevelInk(quest.id, quest.level),
			questID = quest.id, -- shift-click links it in chat
			sub = missing and (quest.zone .. " - " .. missing) or quest.zone,
			onClick = function()
				ns.OpenQuest(quest.id)
			end,
		})
	end
end

local function AddBags(entries, report)
	local function Count(status)
		return #ns.ItemsWithStatus(report, status)
	end
	local inUse, unknown = Count("active") + Count("starter") + Count("upcoming"), Count("unknown")
	local leftovers = Count("leftover") + unknown
	Add(entries, {
		icon = leftovers > 0 and "questlog-questtypeicon-questfailed" or "questlog-questtypeicon-quest",
		name = leftovers > 0 and (leftovers == 1 and "1 quest item you no longer need" or leftovers .. " quest items you no longer need") or "No quest item left over in your bags",
		sub = (leftovers > 0 and (unknown > 0 and ("Check before deleting: no quest Journal knows of uses %s."):format(leftovers == 1 and "it" or "them") or "Safe to sell or throw away.") .. (inUse > 0 and " " or "") or "") .. (inUse > 0 and (inUse == 1 and "1 quest item" or inUse .. " quest items") .. " still needed" .. (Count("starter") > 0 and ", " .. Count("starter") .. " of them can start a quest" or "") or ""),
		onClick = function()
			ns.OpenTab(leftovers > 0 and "leftovers" or "items")
		end,
	})
end

-- What was done and earned today, with the way to its page in the diary.
local AWAY = 4 * 3600 -- a break this long makes "last time you played" worth telling

-- A day as the book writes it, "Tuesday 1 December": the day of the month without the leading zero.
function ns.Date(format, when)
	return (date(format, when):gsub("%f[%w]0(%d)", "%1"))
end

-- "Last night at 00:09, 9 hours ago", "Yesterday at 21:40", "Friday 18 December at 20:15".
function ns.WhenText(when)
	local hours = math.floor((time() - when) / 3600)
	local clock = date("%H:%M", when)
	local today, day = date("%Y-%m-%d"), date("%Y-%m-%d", when)
	local ago = hours >= 1 and hours < 48 and (", %d hour%s ago"):format(hours, hours == 1 and "" or "s") or ""
	if day == today then
		return (tonumber(date("%H", when)) < 6 and "Last night at %s" or "Today at %s"):format(clock) .. ago
	elseif day == date("%Y-%m-%d", time() - 86400) then
		return ("Yesterday at %s"):format(clock) .. ago
	end
	return ("%s at %s"):format(ns.Date("%A %d %B", when), clock)
end

local function AddToday(entries)
	local day = ns.GoldDays(1)[1]
	local text = ns.DayText(day)
	local earned = day.portals + day.sold
	Add(entries, { heading = "Today" })
	local visit = JournalCharDB and JournalCharDB.lastVisit
	if visit and time() - visit.time >= AWAY then
		local key = date("%Y-%m-%d", visit.time)
		Add(entries, {
			texture = "Interface\\Icons\\INV_Misc_PocketWatch_01",
			name = "Last time you played",
			sub = ns.WhenText(visit.time) .. (visit.zone and (", in " .. visit.zone) or ""),
			onClick = function()
				ns.OpenDay(key)
			end,
		})
	end
	Add(entries, {
		texture = "Interface\\Icons\\INV_Misc_Note_01",
		name = ns.Date("%A %d %B"),
		sub = text ~= "" and text or (earned > 0 and "Sales so far. Click to write about the day." or "The day is young. Click to write about it."),
		right = earned > 0 and "+" .. ns.Money(earned) or nil,
		onClick = function()
			ns.OpenDay(day.key)
		end,
	})
	Add(entries, {
		texture = "Interface\\Icons\\INV_Misc_Coin_01",
		name = "You carry " .. ns.Money(GetMoney()),
		onClick = function()
			ns.OpenTab("gold")
		end,
	})
end

-- Everything pinned: zones, dungeons and chains first, then things from Lookup.
local function AddPursuits(entries)
	Add(entries, { heading = "Your pursuits" })
	local count = #entries
	-- A quest and its chain go together: a pursued chain carries its pursued quests under it; a
	-- quest pursued alone carries its chain under it, to open; a chain alone is just the chain.
	local pinned, nested = ns.PinnedQuests(), {}
	for _, item in ipairs(ns.PlannedItems()) do
		Add(entries, ns.ItemEntry(item))
		for _, questID in ipairs(pinned) do
			local chain = ns.ChainOf(questID)
			if item.kind == "chains" and chain and chain.key == item.key then
				nested[questID] = true
				local entry = ns.QuestEntry(questID)
				if entry then
					entry.indent = 1
					Add(entries, entry)
				end
			end
		end
	end
	for _, questID in ipairs(pinned) do
		if not nested[questID] then
			Add(entries, ns.QuestEntry(questID))
			local chain = ns.ChainOf(questID)
			if chain then
				local entry = ns.ItemEntry(chain)
				entry.indent = 1
				Add(entries, entry)
			end
		end
	end
	for _, entry in ipairs(ns.PinnedLore()) do
		Add(entries, ns.PursuitEntry(entry))
	end
	local marks = #ns.Marks()
	if marks > 0 then
		Add(entries, {
			icon = "Waypoint-MapPin-Tracked",
			name = marks == 1 and "1 place tracked on your map" or marks .. " places tracked on your map",
			onClick = ns.OpenMarks,
		})
	end
	if #entries == count then
		Add(entries, { text = "Nothing yet. The star on a page pins it here: a quest, a zone, a dungeon, an item, a recipe or a faction.", faded = true })
	end
end

-- Your professions, each with the way to its recipes.
function ns.TradeRows()
	local rows = {}
	for _, trade in ipairs(ns.MyTrades()) do
		local hasRecipes, isGathering = #ns.CraftRecipes(trade.skill) > 0, ns.IsGathering(trade.skill)
		Add(rows, {
			texture = trade.texture,
			name = trade.name,
			sub = isGathering and "What to gather, by your skill" -- a gatherer's way is its nodes, not its few recipes
				or hasRecipes and RecipesLeft(#ns.MissingRecipes(trade.skill)) or nil,
			right = ("%d / %d"):format(trade.level, trade.highest),
			onClick = (hasRecipes or isGathering) and function()
				ns.OpenCraft(trade.skill, nil, isGathering or nil)
			end or nil,
		})
	end
	return rows
end

local function AddTrades(entries)
	local rows = ns.TradeRows()
	if #rows > 0 then
		Add(entries, { heading = "Your professions" })
	end
	for _, row in ipairs(rows) do
		Add(entries, row)
	end
end

-- "41.2k", "1.3m"
local function Short(number)
	if number >= 1e6 then
		return ("%.1fm"):format(number / 1e6)
	elseif number >= 1e4 then
		return ("%.0fk"):format(number / 1e3)
	elseif number >= 1e3 then
		return ("%.1fk"):format(number / 1e3)
	end
	return tostring(math.floor(number))
end

-- "1 h 20 m", "45 m"
local function Duration(seconds)
	local minutes = math.max(1, math.floor(seconds / 60 + 0.5))
	if minutes < 60 then
		return minutes .. " m"
	end
	return ("%d h %d m"):format(math.floor(minutes / 60), minutes % 60)
end
ns.Duration = Duration

-- Experience the quests in the log give, as the game counts it for you now.
local function LogExperience()
	local ready, all, readyCount = 0, 0, 0
	for _, questID in ipairs(ns.AllLogQuests()) do
		local ok, xp = pcall(GetQuestLogRewardXP, questID)
		xp = ok and xp or 0
		all = all + xp
		if C_QuestLog.IsComplete(questID) then
			ready, readyCount = ready + xp, readyCount + 1
		end
	end
	return ready, all, readyCount
end

-- You, and how fast you are going: a picture, the bar to the next level and four figures.
local function AddLevelCard(entries)
	local level = UnitLevel("player")
	local needed, rested, xp = UnitXPMax("player") or 0, GetXPExhaustion() or 0, UnitXP("player") or 0
	local isMax = needed == 0 or (GetMaxPlayerLevel and level >= GetMaxPlayerLevel())
	local card = {
		portrait = "player",
		isRound = true,
		name = ("Level %d %s"):format(level, (UnitClass("player"))),
		sub = (UnitRace("player")) .. (rested > 0 and not isMax and (", rested for %d%% of a level"):format(rested / needed * 100) or ""),
		tiles = {},
	}
	local day = JournalCharDB and JournalCharDB.days and JournalCharDB.days[date("%Y-%m-%d")]
	local watched = ns.WatchedFaction()
	-- One tooltip for both bars: where you stand with your level and with the faction you watch.
	local function Progress()
		local lines, number = {}, BreakUpLargeNumbers
		if not isMax then
			table.insert(lines, { ("Level %d"):format(level), isHeading = true, value = ("%d%%"):format(xp / needed * 100) })
			table.insert(lines, { "Experience", value = ("%s / %s"):format(number(xp), number(needed)) })
			table.insert(lines, { ("To level %d"):format(level + 1), value = number(needed - xp) })
			if rested > 0 then
				table.insert(lines, { "Rested", value = ("%s (%d%% of a level)"):format(number(rested), rested / needed * 100), color = { 0.45, 0.65, 1 } })
				table.insert(lines, { "Kills give twice the experience while rested.", isNote = true })
			else
				table.insert(lines, { "Not rested. An inn or a city rests you.", isNote = true })
			end
		end
		if watched then
			if #lines > 0 then
				table.insert(lines, " ")
			end
			table.insert(lines, { watched.name, isHeading = true, value = ns.StandingName(watched.reaction) })
			if watched.max > 0 then
				table.insert(lines, { "Reputation", value = ("%s / %s"):format(number(watched.value), number(watched.max)) })
				if watched.reaction < 8 then -- nothing comes after Exalted
					table.insert(lines, { "To " .. ns.StandingName(watched.reaction + 1), value = number(watched.max - watched.value) })
				end
			end
		end
		return lines
	end
	card.bars = {}
	if not isMax then
		table.insert(card.bars, { value = xp, max = needed, extra = rested, label = ("%d%% to level %d"):format(xp / needed * 100, level + 1), tip = Progress })
	end
	if watched then
		local color = FACTION_BAR_COLORS and FACTION_BAR_COLORS[watched.reaction]
		table.insert(card.bars, {
			value = watched.max > 0 and watched.value or 1,
			max = math.max(watched.max, 1),
			label = watched.max > 0 and ("%s: %s %d%%"):format(watched.name, ns.StandingName(watched.reaction), watched.value / watched.max * 100) or ("%s: %s"):format(watched.name, ns.StandingName(watched.reaction)),
			color = color and { color.r, color.g, color.b },
			tip = Progress,
			onClick = function()
				ns.OpenLore("faction", watched.id)
			end,
		})
	end
	if not isMax then
		local pace = ns.Pace()
		table.insert(card.tiles, {
			texture = "Interface\\Icons\\Spell_Holy_BorrowedTime",
			value = pace.perHour and Short(pace.perHour) or Short(pace.earned),
			label = pace.perHour and "experience an hour" or "experience this sitting", -- the hourly pace after 5 minutes
			dim = not pace.perHour and pace.earned == 0,
			tip = {
				("%s experience in %s of play this sitting."):format(BreakUpLargeNumbers(pace.earned), Duration(time() - pace.since)),
				("A break of %d minutes starts a new sitting."):format(ns.Setting("paceBreak")),
			},
		})
		local left = needed - xp
		table.insert(card.tiles, {
			texture = "Interface\\Icons\\INV_Misc_PocketWatch_01",
			value = pace.toLevel and Duration(pace.toLevel) or BreakUpLargeNumbers(left),
			label = ("to level %d"):format(level + 1),
			tip = { pace.toLevel and ("At this sitting's pace of %s an hour."):format(BreakUpLargeNumbers(math.floor(pace.perHour))) or "Time to level shows once there is a pace.", ("%s experience to go%s."):format(BreakUpLargeNumbers(left), rested > 0 and (", %s of it rested (twice as fast from kills)"):format(BreakUpLargeNumbers(math.min(rested, left))) or "") },
		})
		local ready, all, readyCount = LogExperience()
		table.insert(card.tiles, {
			texture = "Interface\\Icons\\INV_Misc_Book_08",
			value = ("%d%%"):format(ready / needed * 100),
			label = "of a level to hand in",
			dim = ready == 0,
			tip = {
				(readyCount == 1 and "1 finished quest gives %s experience." or ("%d finished quests give %%s experience."):format(readyCount)):format(BreakUpLargeNumbers(ready)),
				("Everything in your log gives %s, %d%% of a level."):format(BreakUpLargeNumbers(all), all / needed * 100),
				"Experience as the game gives it at your current level.",
			},
			onClick = function()
				ns.OpenTab("log")
			end,
		})
	end
	local earned = day and day.xp or 0
	table.insert(card.tiles, {
		texture = "Interface\\Icons\\INV_Scroll_03",
		value = Short(earned),
		label = "experience today",
		dim = earned == 0,
		tip = { ("%s experience since midnight."):format(BreakUpLargeNumbers(earned)) },
		onClick = function()
			ns.OpenDay(date("%Y-%m-%d"))
		end,
	})
	Add(entries, { card = card })
end

-- Before you set out: the trainer, your hearthstone, your gear, riding, and errands in town.
local HEARTHSTONE = 6948
-- Apprentice Riding from 40: Forever's first-mount quests ("Your First Feline Friend" and the rest) need level 40 and it.
local RIDING, RIDING_LEVEL = 33388, 40

local function LowestDurability()
	local lowest, item
	for slot = 1, 19 do
		local current, maximum = GetInventoryItemDurability(slot)
		if current and maximum and maximum > 0 and (not lowest or current / maximum < lowest) then
			lowest, item = current / maximum, GetInventoryItemLink("player", slot)
		end
	end
	return lowest, item
end

local function AddTownCard(entries)
	local tiles = {}
	local trainer, training = ns.TrainerTile()
	table.insert(tiles, trainer)
	local home = GetBindLocation and GetBindLocation()
	if home then
		local start, duration = C_Container.GetItemCooldown(HEARTHSTONE)
		local wait = start and start > 0 and duration > 0 and start + duration - GetTime() or 0
		table.insert(tiles, {
			texture = "Interface\\Icons\\INV_Misc_Rune_01",
			value = home,
			label = wait > 0 and ("hearthstone in %s"):format(Duration(wait)) or "hearthstone ready",
			dim = wait > 0,
			tip = { ("Your hearthstone takes you to %s."):format(home) },
		})
	end
	local lowest, item = LowestDurability()
	if lowest then
		table.insert(tiles, {
			texture = "Interface\\Icons\\Trade_BlackSmithing",
			value = ("%d%%"):format(lowest * 100),
			label = lowest < 0.25 and "badly worn" or "lowest durability",
			dim = lowest >= 0.5,
			tip = { item and ("Most worn: %s"):format(item) or "Your most worn item." },
		})
	end
	local level = UnitLevel("player")
	if level >= RIDING_LEVEL - 5 and not IsPlayerSpell(RIDING) then
		table.insert(tiles, {
			texture = "Interface\\Icons\\Ability_Mount_Raptor",
			value = level >= RIDING_LEVEL and "Ready" or ("At %d"):format(RIDING_LEVEL),
			label = "riding",
			tip = { ("Riding can be learned from level %d."):format(RIDING_LEVEL) },
		})
	end
	local classQuests = ns.ClassQuests()
	if #classQuests.ready + #classQuests.active + #classQuests.soon > 0 then
		table.insert(tiles, {
			texture = "Interface\\Icons\\INV_Misc_Note_02",
			value = tostring(#classQuests.ready + #classQuests.active),
			label = #classQuests.ready + #classQuests.active == 1 and "class quest" or "class quests",
			dim = #classQuests.ready + #classQuests.active == 0,
			tip = { ("%d to pick up, %d in your log, %d coming up in the next levels."):format(#classQuests.ready, #classQuests.active, #classQuests.soon) },
			onClick = function()
				ns.OpenTab("training")
			end,
		})
	end
	Add(entries, { card = { name = "Before you set out", tiles = tiles } })
	local errands = ns.Errands(training, classQuests)
	if errands and errands.count > 0 and errands.city == C_Map.GetBestMapForUnit("player") then
		Add(entries, {
			icon = "Waypoint-MapPin-Tracked",
			name = "Errands in " .. ns.MapName(errands.city),
			sub = ns.ErrandText(errands),
			onClick = function()
				ns.FocusZone(errands.city) -- the city's page on the World tab
			end,
		})
	end
end

-- Where the quests in the log take you. Returns the names of the places.
-- The menus of the two pages: which parts they show, and the order of the places your quests take you.
local LEFT_SHOWS = {
	{ key = "town", title = "Before you set out" },
	{ key = "progress", title = "Known quests done" },
	{ key = "here", title = "You are here" },
	{ key = "today", title = "Today" },
	{ key = "pursuits", title = "Your pursuits" },
	{ key = "trades", title = "Your professions" },
	{ key = "finished", title = "Ready to hand in" },
	{ key = "unfinished", title = "Still to do" },
}
local RIGHT_SHOWS = {
	{ key = "travels", title = "Where your quests take you" },
	{ key = "chains", title = "Chains you started" },
	{ key = "dungeons", title = "Dungeons & raids near your level" },
	{ key = "zones", title = "New places for your level" },
}
local TRAVEL_SORTS = {
	{ key = "most", title = "Most to do" },
	{ key = "name", title = "Name" },
}
local TRAVEL_ORDERS = {
	most = function(a, b)
		return a.finished + a.active > b.finished + b.active
	end,
	name = function(a, b)
		return a.name < b.name
	end,
}

local function LeftChoices()
	return ns.ListChoices("home", nil)
end

local function RightChoices()
	return ns.ListChoices("homeRoad", "most")
end

local function AddTravels(entries, limit)
	local travels, listed, recipes = ns.SortBy(ns.Travels(), RightChoices(), TRAVEL_ORDERS), {}, {}
	for _, craft in ipairs(ns.MyCrafts()) do -- missing ones the player has the skill for, per zone
		for _, zone in ipairs(ns.RecipeZones(craft.skill)) do
			recipes[zone.name] = (recipes[zone.name] or 0) + zone.count
		end
	end
	Add(entries, { heading = "Where your quests take you" })
	for index, place in ipairs(travels) do
		listed[place.name] = true
		if index <= limit then
			local item = place.item
			local ready = item and item.kind == "zones" and ns.OpenCount(item) or 0 -- counted like the zone's page
			local entry = item and ns.ItemEntry(item) or { name = place.name, icon = "poi-town" }
			local count = recipes[place.name]
			entry.sub = TravelText(place.finished, place.active, ready)
			entry.right = count and (count == 1 and "1 recipe to find" or count .. " recipes to find") or nil
			Add(entries, entry)
		end
	end
	if #travels == 0 then
		Add(entries, { text = "Your quest log is empty.", faded = true })
	end
	return listed
end

-- Zones for your level that no quest in the log leads to.
local function FreshZones(listed, limit)
	local zones, mapID = {}, C_Map.GetBestMapForUnit("player")
	local here = mapID and ns.MapName(mapID) -- under "You are here" already, and not new to you
	for _, zone in ipairs(ns.SuggestZones(30)) do
		if not listed[zone.name] and zone.name ~= here and #zones < limit then
			table.insert(zones, zone)
		end
	end
	return zones
end

-- On a wide book the next section starts in a column of its own.
local function NextColumn(index, entries)
	if not ns.ui.IsWide() then
		return entries
	end
	flows[index]:Fill(entries, "column")
	return {}
end

local function ShowIdeas(search)
	local isWide = ns.ui.IsWide()
	if search ~= "" then
		local entries = ns.LoreResults(search) or { { text = "Nothing in the game matches that.", faded = true } }
		table.insert(entries, 1, { title = "Looking up: " .. search })
		flows[3]:Fill(entries, "search" .. search)
		flows[4]:Fill({}, "search")
		flows[3].menuButton:Hide() -- its choices are for the road, not for what was looked up
		return
	end
	flows[3].menuButton:Show()
	local factor, hidden = isWide and WIDE_FACTOR or 1, RightChoices().hidden
	local entries = { { title = "On the road" } }
	local listed = {}
	if not hidden.travels then
		listed = AddTravels(entries, MAX_TRAVELS * factor)
	end
	if not hidden.chains then
		AddItems(entries, "Chains you started", ns.SuggestChains(MAX_CHAINS * factor), "No started chain has a step you can do right now.")
	end
	entries = NextColumn(3, entries)
	if not hidden.dungeons then
		AddItems(entries, "Dungeons & raids near your level", ns.SuggestDungeons(MAX_DUNGEONS * factor), "No dungeon has quests for your level right now.")
	end
	if not hidden.zones then
		AddItems(entries, "New places for your level", FreshZones(listed, MAX_ZONES * factor), "Every zone for your level is on your way already.")
	end
	flows[isWide and 4 or 3]:Fill(entries, "ideas")
end

function ns.ShowJournal(report, search)
	local level = UnitLevel("player")
	local overall = OverallProgress()
	local entries = {
		{ title = ("The journal of %s"):format(UnitName("player") or "") },
	}
	if ns.Setting("keyOpensJournal") then -- its key opens the book, so the game's own log is here
		local key = GetBindingKey("TOGGLEQUESTLOG")
		Add(entries, { texture = "Interface\\QuestFrame\\UI-QuestLog-BookIcon", name = "The game's quest log",
			sub = key and ("%s opens Journal: this opens the game's own window"):format(GetBindingText(key)) or "The game's own window",
			onClick = function()
				ns.OpenGameQuestLog()
			end })
	end
	local hidden = LeftChoices().hidden
	local function Part(key, add, ...)
		if not hidden[key] then
			add(entries, ...)
		end
	end
	AddLevelCard(entries)
	Part("town", AddTownCard)
	Part("progress", Add, { bar = overall.done, max = overall.total, label = ("%d of %d known quests done"):format(overall.done, overall.total),
		tip = ZoneProgressTip(overall) })
	local isWide = ns.ui.IsWide()
	Part("here", AddHere)
	Part("today", AddToday)
	Part("today", AddBags, report)
	Part("pursuits", AddPursuits)
	if isWide then
		Part("trades", AddTrades)
		entries = NextColumn(1, entries)
	end
	Part("finished", AddFinished, report.quests)
	if isWide then
		Part("unfinished", AddUnfinished, report.quests)
	else
		Part("trades", AddTrades)
	end
	flows[isWide and 2 or 1]:Fill(entries, "journal")
	notes:Load("Your notes", JournalCharDB.notes or "")
	ShowIdeas(search)
end

function ns.CreateJournal(body)
	local panel = CreateFrame("Frame", nil, body)
	panel:SetAllPoints()
	flows = {}
	for index = 1, 4 do
		flows[index] = ns.CreateFlow(panel)
	end
	panel.flows = flows
	flows[1]:SetMenu(function(root)
		local options = {}
		for _, option in ipairs(LEFT_SHOWS) do
			if option.key ~= "unfinished" or ns.ui.IsWide() then -- only a wide book has room for it
				table.insert(options, option)
			end
		end
		ns.MenuShows(root, LeftChoices(), options, ns.RefreshBook)
	end, "Choose what this page shows")
	flows[3]:SetMenu(function(root)
		ns.MenuSorts(root, RightChoices(), TRAVEL_SORTS, ns.RefreshBook)
		root:CreateDivider()
		ns.MenuShows(root, RightChoices(), RIGHT_SHOWS, ns.RefreshBook)
	end)
	notes = ns.CreateNotes(panel, "Click here to write.", function(text)
		JournalCharDB.notes = text
	end, "journal", function()
		panel.Layout()
	end)
	panel.notes = notes
	function panel.Layout()
		local count = ns.ui.IsWide() and 2 or 1
		flows[1]:Place("left", 1, count, ns.ui.VIEWS_HEIGHT)
		flows[2]:Place("left", 2, 2)
		local _, height = ns.ui.PlaceColumn(notes, "right", count, count)
		local notesHeight = notes:Height(NOTES_HEIGHT, height - 120) -- the list above keeps some room
		flows[3]:Place("right", 1, count, 0, count == 1 and notesHeight + 10 or 0)
		flows[4]:Place("right", 2, 2, 0, notesHeight + 10)
		flows[2].scroll:SetShown(count == 2)
		flows[4].scroll:SetShown(count == 2)
		local width = ns.ui.PlaceColumn(notes, "right", count, count, height - notesHeight)
		notes:Resize(width, notesHeight)
	end
	return panel
end
