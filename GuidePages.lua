-- Describes zones, dungeons, chains and quests as page entries (see Rows.lua).
local _, ns = ...

local STATE_NAMES = { ready = "Available", active = "In your log", done = "Done", closed = "No longer available" }
local SERVICE_NAMES = { flight = "Flight master", innkeeper = "Inn" }
local MAX_RECIPES = 6
local MAX_BEASTS = 12
local SERVICE_ICONS = { flight = "FlightMaster", innkeeper = "poi-town" }

function ns.StateText(state, reason)
	return reason or STATE_NAMES[state]
end

function ns.MapName(mapID)
	local info = C_Map.GetMapInfo(mapID)
	return info and info.name or ""
end

local function Add(entries, entry)
	table.insert(entries, entry)
end

-- Quests

-- The game's own quest marks: blue for a quest that can be done again, as on the game's map.
function ns.QuestAtlas(questID, isHandIn)
	local info = ns.QUEST_INFO[questID]
	if info and info[6] then
		return isHandIn and "QuestRepeatableTurnin" or "QuestDaily"
	end
	return isHandIn and "QuestTurnin" or "QuestNormal"
end

-- A quest for later that needs a standing you do not have: its grey mark is green, so it stands out
-- among the quests that wait only for a level or another quest. Not the green of a row that raises
-- the standing you watch.
function ns.NeedsStanding(questID)
	return ns.QuestState(questID) == "later" and ns.StandingGap(questID) ~= nil
end

-- Tints a greyed quest mark green when its quest needs a standing; back to its own colour when not.
-- Locked as the grey ones are: the game's green, softened, and as faint as the grey marks on the
-- game's map, so it never outshines a quest you can take. alpha: the mark's own when not green.
-- isLocked: the mark is a quest's you cannot take yet. A repeatable one keeps its blue, as faint as
-- the green, so a quest you can do again never passes for one you can do only once.
local STANDING_ALPHA, SOFTEN = 0.75, 0.4
local REPEATABLE = { QuestDaily = true, QuestRepeatableTurnin = true }
function ns.TintForStanding(texture, isStanding, alpha, isLocked)
	local green = GREEN_FONT_COLOR
	if isLocked and not isStanding and REPEATABLE[texture:GetAtlas() or ""] then
		texture:SetDesaturated(false)
		texture:SetVertexColor(1, 1, 1)
		texture:SetAlpha(STANDING_ALPHA)
	elseif isStanding and green then
		texture:SetVertexColor(green.r + (1 - green.r) * SOFTEN, green.g + (1 - green.g) * SOFTEN, green.b + (1 - green.b) * SOFTEN)
		texture:SetAlpha(STANDING_ALPHA)
	else
		texture:SetVertexColor(1, 1, 1)
		texture:SetAlpha(alpha or 1)
	end
end

local function StateIcon(questID, state)
	if state == "done" then
		return "common-icon-checkmark", false
	elseif state == "closed" then
		return "questlog-questtypeicon-lock", false
	elseif state == "active" then
		return ns.QuestAtlas(questID, true), not C_QuestLog.IsComplete(questID) -- coloured when ready to hand in
	end
	return ns.QuestAtlas(questID), state ~= "ready"
end

local function StartText(questID)
	local place = ns.QuestPlaces(questID)[1]
	if place then
		return place.giver .. ", " .. ns.WhereText(place)
	end
	return ns.StartNote(questID)
end

local function QuestTooltip(link)
	local questID = link.entry.questID
	local title, level = ns.QuestTitle(questID)
	if not title then
		return
	end
	GameTooltip:SetOwner(link, "ANCHOR_RIGHT")
	GameTooltip:SetText(title)
	local tag = ns.QuestTag(questID)
	GameTooltip:AddLine(ns.QuestLevelText(questID, level), 1, 1, 1)
	GameTooltip:AddLine("Starts: " .. StartText(questID), 1, 1, 1, true)
	local rewards = (ns.QUEST_MAP[questID] or {}).reward
	local tags = ns.QuestTags(questID)
	local raise, faction = ns.WatchedRaise(questID)
	if raise then
		GameTooltip:AddLine(("Raises %s, the faction you watch."):format(faction), 0.4, 0.9, 0.4, true)
	end
	for _, key in ipairs({ "rep", "trade", "loot", "chain", "travel" }) do
		local tag = tags[key]
		if tag and not (key == "loot" and rewards) then -- the rewards are shown below, with their pictures
			GameTooltip:AddLine(tag, 1, 0.82, 0, true)
		end
	end
	if rewards then
		GameTooltip:AddLine(ns.QUEST_MAP[questID].choice and "Choose one:" or "You get:", 1, 0.82, 0)
		for _, itemID in ipairs(rewards) do
			local quality = C_Item.GetItemQualityByID(itemID)
			local color = quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
			local r, g, b = 1, 1, 1
			if color then
				r, g, b = color.r, color.g, color.b
			end
			local icon = C_Item.GetItemIconByID(itemID) -- the game knows every item's icon, loaded or not
			GameTooltip:AddLine((icon and ("|T%s:16:16:0:0:64:64:5:59:5:59|t "):format(icon) or "") .. ns.QUEST_ITEM_NAMES[itemID], r, g, b) -- every reward is named in the data
		end
	end
	GameTooltip:Show()
end

local TAG_NAMES = { E = "Elite", D = "Dungeon", R = "Raid", P = "PvP" }

local CLIENT_TAGS = { [1] = "E", [41] = "P", [62] = "R", [81] = "D" }

-- "Elite", "Group of 3", "Dungeon", "Raid", "PvP", or nil for a quest to do alone.
-- The game knows the tags of its own quests, Forever's included; the database fills in the rest.
function ns.QuestTag(questID)
	if not ns.Setting("questTags") then
		return nil
	end
	local tag = ns.QUEST_TAGS and ns.QUEST_TAGS[questID]
	local info = C_QuestLog.GetQuestTagInfo and C_QuestLog.GetQuestTagInfo(questID)
	local fromGame = info and CLIENT_TAGS[info.tagID]
	if fromGame and not (fromGame == "E" and tag and tag:sub(1, 1) == "G") then
		tag = fromGame
	end
	if not tag then
		return nil
	end
	return TAG_NAMES[tag] or ("Group of %s"):format(tag:sub(2))
end

-- The lowest level a quest is open to, when that is far below its own level (faction, event and
-- season quests open to all), else nil.
local OPEN_GAP = 15
function ns.QuestOpenFrom(questID, level)
	local quest = ns.QUEST_MAP[questID]
	local min = quest and quest.min
	if min and level and min > 0 and level - min >= OPEN_GAP then
		return min
	end
end

-- The game's own difficulty of a quest's level for you (red, orange, yellow, green, grey), in
-- inks that read on the paper: the game's bright yellow would vanish on it. Only the level wears it.
local LEVEL_INKS = {
	-- difficult (the game's yellow, at your level) has none: the plain ink, as gold does not read on the paper.
	impossible = { 0.78, 0.0, 0.0 }, verydifficult = { 0.80, 0.30, 0.0 },
	standard = { 0.0, 0.40, 0.0 }, trivial = { 0.30, 0.28, 0.26 },
}
function ns.LevelInk(level)
	local color = level and level > 0 and GetQuestDifficultyColor and GetQuestDifficultyColor(level)
	for key, known in pairs(QuestDifficultyColors or {}) do
		if known == color and LEVEL_INKS[key] then
			return LEVEL_INKS[key]
		end
	end
	return nil
end

-- Puts a quest's link in the open chat box. The game's own link when it has one (a quest in
-- the log), else one in the game's form. Returns true when it went in.
function ns.LinkQuestToChat(questID)
	-- Newer clients keep it in ChatFrameUtil; older ones as a global.
	local insert = (ChatFrameUtil and ChatFrameUtil.InsertLink) or ChatEdit_InsertLink
	if not insert then
		return false
	end
	local link = ns.QuestLink(questID)
	return link ~= nil and insert(link) and true or false
end

-- A quest's chat link, as the game makes it, or made from what the book knows. nil when unnamed.
function ns.QuestLink(questID)
	local link = GetQuestLink and GetQuestLink(questID)
	if not link then
		local title, level = ns.QuestTitle(questID)
		if not title then
			return nil
		end
		link = ("|cffffff00|Hquest:%d:%d|h[%s]|h|r"):format(questID, level or 0, title)
	end
	return link
end

-- A quest's level colour, or nil for one open across a range of levels (seasonal quests, the
-- Darkmoon Faire): their level is only the entry, not how hard they are.
function ns.QuestLevelInk(questID, level)
	if ns.QuestOpenFrom(questID, level) then
		return nil
	end
	return ns.LevelInk(level)
end

-- "[54+] Ley of the Land": the + of the game's own quest log for a quest that is not for one player
-- alone (elite, group, dungeon, raid); "[1-60] Title" for one open far below its level. Gives the
-- name and whether it has the +.
function ns.QuestName(questID, level, title)
	local tag = ns.QuestTag(questID)
	local isElite = tag ~= nil and tag ~= "PvP"
	local open = ns.QuestOpenFrom(questID, level)
	if not level or level <= 0 then -- not known yet: no "[0]"
		return title, isElite
	end
	return ("[%s%d%s] %s"):format(open and (open .. "-") or "", level, isElite and "+" or "", title), isElite
end

-- "Level 54, elite, open from level 1"; without the level while it is not known ("Elite").
function ns.QuestLevelText(questID, level)
	local tag = ns.QuestTag(questID)
	local parts = {}
	if level and level > 0 then
		table.insert(parts, "Level " .. level)
	end
	if tag then
		table.insert(parts, #parts == 0 and tag or tag:lower())
	end
	local open = ns.QuestOpenFrom(questID, level)
	if open then
		table.insert(parts, "open from level " .. open)
	end
	return table.concat(parts, ", ")
end

-- state and note are optional: the current state, and its description. nil for a quest the game
-- has not named yet: it comes in when the game answers.
function ns.QuestEntry(questID, state, note)
	if not ns.QuestTitle(questID) then
		return nil
	end
	local reason
	if not state then
		state, reason = ns.QuestState(questID)
	end
	local title, level = ns.QuestTitle(questID)
	local icon, isGray = StateIcon(questID, state)
	local place = ns.QuestPlaces(questID)[1]
	local text = note or ns.StateText(state, reason)
	if place and state ~= "done" and state ~= "active" then
		text = text .. ", " .. ns.MapName(place.map)
	end
	local tag = state ~= "done" and ns.QuestTag(questID)
	if tag then
		text = tag .. ", " .. text
	end
	local name, isElite = ns.QuestName(questID, level, title)
	return {
		questID = questID,
		name = name,
		isElite = isElite and state ~= "done",
		levelColor = state ~= "done" and state ~= "closed" and ns.QuestLevelInk(questID, level) or nil,
		sub = text,
		icon = icon,
		gray = isGray,
		needsStanding = state == "later" and ns.NeedsStanding(questID),
		dim = state == "done" or state == "closed",
		favored = state ~= "done" and state ~= "closed" and ns.WatchedRaise(questID) ~= nil,
		onEnter = QuestTooltip,
		onClick = function()
			ns.OpenQuest(questID)
		end,
	}
end

-- Guide items

local function LevelText(item)
	if item.low == item.high then
		return "level " .. item.low
	end
	return ("level %d-%d"):format(item.low, item.high)
end

local ITEM_ICONS = { zones = "poi-town", dungeons = "Dungeon", chains = "questlog-questtypeicon-story" }

-- A link that opens a zone, dungeon or chain.
function ns.ItemEntry(item)
	local entry = { name = item.name, item = item, icon = item.isRaid and "Raid" or ITEM_ICONS[item.kind] }
	if item.isKind then -- its own bare mark: a profession's tool, a class, a festival's clock
		entry.icon = ns.KindMark(item.name)
	end
	if item.kind == "dungeons" then -- its picture, round over the swirl, where the game has one
		local picture = ns.DungeonIcon(item.name, item.isRaid)
		entry.icon, entry.texture, entry.glow = picture.atlas, picture.texture, picture.glow
	end
	entry.onClick = function()
		ns.OpenItem(item)
	end
	if item.kind == "chains" then
		local progress = ns.ChainProgress(item)
		entry.right = ("%d/%d done"):format(progress.done, progress.total)
		-- Finished: the green tick, as on the Done tab. Greyed only when another choice closed it.
		entry.dim = progress.isClosed
		entry.badge = progress.done == progress.total and not progress.isClosed and "common-icon-checkmark" or nil
		if progress.next then
			local state = progress.states[progress.next]
			entry.sub = ("Next: %s (%s)"):format(ns.QUEST_INFO[progress.next][1], ns.StateText(state[1], state[2]))
		else
			entry.sub = "Finished"
		end
		if progress.isClosed then
			entry.sub = "Closed by another quest you chose"
		end
		if item.ending then -- another chain has the same name
			entry.sub = ("Ends with %s. %s"):format(item.ending, entry.sub)
		end
		return entry
	end
	if item.isWholeLog then
		entry.sub = ("Every quest in your log, %d"):format(#item.quests)
		return entry
	elseif item.kind == "log" then
		entry.sub = ("%s, %d in your log"):format(LevelText(item):gsub("^l", "L"), #ns.LogQuestsInZone(item.name))
		return entry
	end
	local count = ns.Progress(item)
	entry.right = count.total > 0 and ("%d/%d done"):format(count.done, count.total) or "Repeatable" -- nothing to finish
	local parts, ready, active = { (LevelText(item):gsub("^l", "L")) }, ns.OpenCount(item)
	if ready > 0 then
		table.insert(parts, ready .. " to pick up")
	end
	if active > 0 then
		table.insert(parts, active .. " in your log")
	end
	entry.sub = table.concat(parts, ", ")
	entry.dim = count.total > 0 and count.done == count.total
	return entry
end

local function AddProgress(entries, item)
	local count = ns.Progress(item)
	Add(entries, { bar = count.done, max = count.total, label = ("%d of %d quests done"):format(count.done, count.total) })
end

-- Where life in a zone is: the middle of its quest givers. The middle of the map can be open sea.
local middles = {}
local function Middle(mapID)
	if not middles[mapID] then
		local x, y, count = 0, 0, 0
		for _, giver in ipairs(ns.QUEST_STARTERS) do
			for offset = 2, #giver, 3 do
				if giver[offset] == mapID then
					x, y, count = x + giver[offset + 1], y + giver[offset + 2], count + 1
				end
			end
		end
		middles[mapID] = count > 0 and { x / count / 100, y / count / 100 } or { 0.5, 0.5 }
	end
	return middles[mapID]
end

-- How many square yards a map covers.
local function Size(mapID)
	local _, low = C_Map.GetWorldPosFromMapPos(mapID, CreateVector2D(0, 0))
	local _, high = C_Map.GetWorldPosFromMapPos(mapID, CreateVector2D(1, 1))
	return low and high and math.abs((high.x - low.x) * (high.y - low.y)) or 0
end

-- A spot in the world that lies on a map: Orgrimmar's flight master lies on Durotar.
local function IsOnMap(continent, spot, mapID)
	if not C_Map.GetMapPosFromWorldPos then
		return false
	end
	local _, place = C_Map.GetMapPosFromWorldPos(continent, spot, mapID)
	return place ~= nil and place.x >= 0 and place.x <= 1 and place.y >= 0 and place.y <= 1
end

-- The flight master to use for a zone without its own: one in a city inside the zone
-- (Orgrimmar in Durotar), else the nearest on the same continent.
function ns.NearestFlight(mapID)
	if not (C_Map.GetWorldPosFromMapPos and CreateVector2D) then
		return nil
	end
	local middle = Middle(mapID)
	local continent, here = C_Map.GetWorldPosFromMapPos(mapID, CreateVector2D(middle[1], middle[2]))
	if not continent then
		return nil
	end
	local side = UnitFactionGroup("player") == "Horde" and "H" or "A"
	local best, bestGap
	for otherID, services in pairs(ns.SERVICES) do
		local isCity = otherID ~= mapID and Size(otherID) < Size(mapID) / 4 -- the game gives cities the continent as parent
		for _, service in ipairs(services) do
			local kind, name, x, y, sides = unpack(service, 1, 5)
			if kind == "flight" and sides:find(side, 1, true) then
				local where, spot = C_Map.GetWorldPosFromMapPos(otherID, CreateVector2D(x / 100, y / 100))
				if where == continent and spot then
					local isInside = isCity and IsOnMap(continent, spot, mapID)
					local gap = isInside and -1 or (spot.x - here.x) ^ 2 + (spot.y - here.y) ^ 2
					if not bestGap or gap < bestGap then
						best, bestGap = { name = name, map = otherID, x = x / 100, y = y / 100, isInside = isInside }, gap
					end
				end
			end
		end
	end
	return best
end

-- "Flight master in Orgrimmar, you have this flight point".
local function FlightText(name, where)
	local status = ns.FlightStatus(name)
	return SERVICE_NAMES.flight .. where .. (status == "known" and ", you have this flight point" or status == "missing" and ", not learned yet" or "")
end

local function AddServices(entries, mapID)
	local side = UnitFactionGroup("player") == "Horde" and "H" or "A"
	local hasHeading, hasFlight = false, false
	for _, service in ipairs(mapID and ns.SERVICES[mapID] or {}) do
		local kind, name, x, y, sides = unpack(service, 1, 5)
		if sides:find(side, 1, true) then
			if not hasHeading then
				Add(entries, { heading = "Travel" })
				hasHeading = true
			end
			local spot = { title = SERVICE_NAMES[kind], name = name, icon = SERVICE_ICONS[kind], places = { { giver = name, map = mapID, x = x / 100, y = y / 100 } } }
			Add(entries, {
				icon = spot.icon, name = name, right = ("%.1f, %.1f"):format(x, y), isPlace = true,
				sub = kind == "flight" and FlightText(name, "") or spot.title,
				onClick = function()
					ns.ShowPlace(spot)
				end,
			})
			hasFlight = hasFlight or kind == "flight"
		end
	end
	if mapID and not hasFlight then
		local nearest = ns.NearestFlight(mapID)
		if nearest then
			if not hasHeading then
				Add(entries, { heading = "Travel" })
				hasHeading = true
			end
			Add(entries, {
				icon = SERVICE_ICONS.flight, isPlace = true,
				name = nearest.isInside and nearest.name or "No flight master here for you",
				sub = nearest.isInside and FlightText(nearest.name, " in " .. ns.MapName(nearest.map))
					or ("Nearest: %s in %s"):format(nearest.name, ns.MapName(nearest.map)),
				onClick = function()
					ns.ShowPlace({ title = SERVICE_NAMES.flight, name = nearest.name, icon = SERVICE_ICONS.flight, places = { { giver = nearest.name, map = nearest.map, x = nearest.x, y = nearest.y } } })
				end,
			})
		end
	end
end

-- The factions whose standing the zone's quests wait for: how far you are, how many quests wait, and
-- what the faction gives, so you can tell whether winning it is worth it. Its row opens its page.
local function AddFactions(entries, quests)
	local byFaction, order = {}, {}
	for _, questID in ipairs(quests or {}) do
		local quest = ns.QUEST_MAP[questID]
		if quest and quest.standing and ns.NeedsStanding(questID) then
			local factionID, need = quest.standing[1], quest.standing[2]
			local found = byFaction[factionID]
			if not found then
				found = { count = 0, need = need }
				byFaction[factionID] = found
				table.insert(order, factionID)
			end
			found.count, found.need = found.count + 1, math.min(found.need, need)
		end
	end
	for index, factionID in ipairs(order) do
		local lore = ns.Lore("faction", factionID)
		if lore then
			if index == 1 then
				Add(entries, { heading = "Factions here" })
			end
			local found, known = byFaction[factionID], C_Reputation.GetFactionDataByID(factionID)
			local points = known and known.currentStanding or 0
			local now = known and known.reaction and ns.StandingName(known.reaction) or ns.StandingAt(points)
			local parts = {
				("%s, %s to %s"):format(now, BreakUpLargeNumbers(found.need - points), ns.StandingAt(found.need)),
				found.count == 1 and "1 quest here waits for it" or ("%d quests here wait for it"):format(found.count),
			}
			local low, high
			for _, reward in ipairs(lore.rewards) do
				low, high = math.min(low or reward.standing, reward.standing), math.max(high or reward.standing, reward.standing)
			end
			if low then -- the data counts standings from 0: 4 is Friendly
				table.insert(parts, low == high and "rewards at " .. ns.StandingName(low + 1)
					or ("rewards from %s to %s"):format(ns.StandingName(low + 1), ns.StandingName(high + 1)))
			end
			local entry = ns.LoreEntry(lore)
			entry.sub = table.concat(parts, " - ")
			Add(entries, entry)
		end
	end
end

local function AddDungeons(entries, mapID)
	local hasHeading = false
	for _, dungeon in ipairs(mapID and ns.Dungeons() or {}) do
		if dungeon.entrance and dungeon.entrance.map == mapID then
			if not hasHeading then
				Add(entries, { heading = "Dungeons & raids here" })
				hasHeading = true
			end
			Add(entries, ns.ItemEntry(dungeon))
		end
	end
end

-- What the zone can teach the player's professions.
local function AddRecipes(entries, mapID)
	local found = ns.RecipesOnMap(mapID)
	if #found > 0 then
		Add(entries, { heading = ("Recipes you can find here (%d)"):format(#found) })
	end
	for index = 1, math.min(#found, MAX_RECIPES) do
		local recipe = found[index].recipe
		local entry = ns.LoreEntry(recipe, ns.RecipeSkillText(recipe))
		entry.sub = ns.WayText(found[index].way, mapID)
		Add(entries, entry)
	end
	if #found > MAX_RECIPES then
		Add(entries, {
			name = "See all under Professions",
			onClick = function()
				ns.OpenCraft(found[1].recipe.skill, mapID)
			end,
		})
	end
end

-- For each gathering profession you have: what it can take here, best for your skill first.
local MAX_GATHER = 6
local function AddGathering(entries, mapID)
	for _, trade in ipairs(mapID and ns.MyTrades() or {}) do
		local found = ns.IsGathering(trade.skill) and ns.GatherList(trade.skill, { mapID }) or {}
		if #found > 0 then
			Add(entries, { heading = ("%s here (%d)"):format(trade.name, #found) })
			for index = 1, math.min(#found, MAX_GATHER) do
				Add(entries, ns.GatherRow(trade.skill, found[index], { mapID }))
			end
			Add(entries, {
				name = #found > MAX_GATHER and ("All %d, and where to go next"):format(#found) or "Where to go next for your skill",
				onClick = function()
					ns.OpenCraft(trade.skill, nil, true)
				end,
			})
		end
	end
end

-- For a cook: the ingredients found here for the recipes that still raise your skill.
local function AddCooking(entries, mapID)
	local cooks = false
	for _, trade in ipairs(mapID and ns.MyTrades() or {}) do
		cooks = cooks or ns.IsCooking(trade.skill)
	end
	local found = cooks and ns.CookIngredients({ mapID }) or {}
	if #found == 0 then
		return
	end
	Add(entries, { heading = ("Cooking here (%d)"):format(#found) })
	for index = 1, math.min(#found, MAX_GATHER) do
		Add(entries, ns.CookRow(found[index], { mapID }))
	end
	Add(entries, {
		name = "Every ingredient for your recipes",
		onClick = function()
			ns.OpenCraft(ns.COOKING, nil, "ingredients")
		end,
	})
end

-- For a hunter: the beasts to tame here, and what each brings to Beast Training.
local function AddBeasts(entries, mapID)
	if not (mapID and ns.IsHunter()) then
		return
	end
	local found = ns.BeastsOnMap(mapID)
	if #found == 0 then
		return
	end
	Add(entries, { heading = ("Beasts to tame (%d)"):format(#found) })
	for index = 1, math.min(#found, MAX_BEASTS) do
		Add(entries, ns.BeastEntry(found[index].beast, found[index].creature))
	end
	if #found > MAX_BEASTS then
		local newer = 0
		for index = MAX_BEASTS + 1, #found do
			newer = newer + (found[index].isNew and 1 or 0)
		end
		local text = newer > 0 and ("And %d more, %d of them new to you."):format(#found - MAX_BEASTS, newer)
			or ("And %d more that bring nothing new."):format(#found - MAX_BEASTS)
		Add(entries, { text = text, faded = true })
	end
end

-- What a place is and what goes on there, from its story; it folds away like any heading,
-- and stays folded on every page once folded.
-- Lore opens short: the first paragraph and the start of the second, then "Read more". Which places
-- are read in full is kept for this character; the Lore heading folds as every heading does.
local LORE_FIRST, LORE_SECOND, LORE_SHORT = 520, 170, 700

local function LorePreview(text)
	if #text <= LORE_SHORT then
		return nil -- short enough to read whole
	end
	local first, rest = text:match("^(.-)\n\n(.+)$")
	first = first or text
	if #first > LORE_FIRST then -- a long first paragraph: whole sentences up to the budget
		local head = first:sub(1, LORE_FIRST)
		return (head:match("^(.*[%.!?])%s") or head:match("^(.*)%s") or head) .. " ..."
	end
	if not rest then
		return nil
	end
	local second = rest:match("^[^\n]+") or rest
	local part = second:sub(1, LORE_SECOND):match("^(.*%S)%s") or second:sub(1, LORE_SECOND)
	return first .. "\n\n" .. part .. " ..."
end

function ns.IsLoreOpen(name)
	return JournalCharDB and JournalCharDB.loreOpen and JournalCharDB.loreOpen[name] or false
end

function ns.SetLoreOpen(name, isOpen)
	JournalCharDB = JournalCharDB or {}
	JournalCharDB.loreOpen = JournalCharDB.loreOpen or {}
	JournalCharDB.loreOpen[name] = isOpen or nil
end

-- text: the story; key: what "read in full" is kept under (a place's name, or "boss <id>").
function ns.AddLoreText(entries, key, text)
	local name = key
	Add(entries, { heading = "Lore" })
	local preview, isOpen = LorePreview(text), ns.IsLoreOpen(name)
	Add(entries, { text = (preview and not isOpen) and preview or text })
	if preview then
		Add(entries, {
			icon = isOpen and "common-icon-backarrow" or "communities-icon-addchannelplus",
			name = isOpen and "Show less" or "Read more",
			onClick = function()
				ns.SetLoreOpen(name, not isOpen)
				ns.RefreshBook()
			end,
		})
	end
end

local function AddLore(entries, name)
	local text = ns.PLACE_LORE and ns.PLACE_LORE[name]
	if text then
		ns.AddLoreText(entries, name, text)
	end
end

-- Unfinished chains that pass through a zone, started ones first.
local function AddChains(entries, zoneName)
	local started, fresh = {}, {}
	for _, chain in ipairs(ns.Chains()) do
		for _, name in ipairs(chain.zones) do
			if name == zoneName then
				local progress = ns.ChainProgress(chain)
				if progress.next and not progress.isClosed then
					table.insert(progress.done > 0 and started or fresh, chain)
				end
			end
		end
	end
	for _, chain in ipairs(fresh) do
		table.insert(started, chain)
	end
	if #started > 0 then
		Add(entries, { heading = ("Quest chains (%d)"):format(#started) })
	end
	for _, chain in ipairs(started) do
		Add(entries, ns.ItemEntry(chain))
	end
end

function ns.ZoneEntries(name)
	local entries = { { title = name } }
	local zone, mapID = ns.ZoneByName(name), ns.MapByName(name)
	if zone then
		Add(entries, { text = "Quests " .. LevelText(zone), faded = true })
	end
	AddLore(entries, name)
	if zone then
		AddProgress(entries, zone)
	end
	AddServices(entries, mapID)
	AddFactions(entries, zone and zone.quests)
	AddDungeons(entries, mapID)
	AddRecipes(entries, mapID)
	AddGathering(entries, mapID)
	AddCooking(entries, mapID)
	AddBeasts(entries, mapID)
	AddChains(entries, name)
	if not zone and #entries == 1 then
		Add(entries, { text = "The quest guide has nothing about this place.", faded = true })
	end
	return entries
end

-- Every step of a chain in order. currentID is marked.
function ns.StepEntries(chain, currentID)
	local entries = {}
	local progress = ns.ChainProgress(chain)
	for index, questID in ipairs(chain.quests) do
		local state, reason = unpack(progress.states[questID], 1, 2)
		local zone = ns.QuestZoneName(questID)
		local entry = ns.QuestEntry(questID, state, ns.StateText(state, reason))
		entry.name = ("%d. %s"):format(index, entry.name)
		entry.sub = ("%s, %s"):format(zone, ns.StateText(state, reason))
		entry.selected = questID == currentID
		entry.partyWithDone = true -- the party's mark for those who have done the step, too
		Add(entries, entry)
	end
	return entries
end

-- Where a dungeon or raid is, as spots for a small map: its entrance.
function ns.DungeonSpots(item)
	local place = item.entrance
	if not place then
		return {}
	end
	local spot = { key = 1, title = "Entrance", name = item.name, icon = item.isRaid and "Raid" or "Dungeon",
		places = { { giver = item.name, map = place.map, x = place.x, y = place.y } } }
	return { spot }
end

-- The top of an open zone, dungeon or chain. hasMap: a map beside the page shows the entrance
-- already, so the page needs none of its own.
function ns.ItemHeader(item, hasMap)
	local entries = { { title = item.name } }
	if item.kind == "chains" then
		local progress = ns.ChainProgress(item)
		Add(entries, { text = ("%d steps, %s\nStarts with %s"):format(#item.quests, LevelText(item), (ns.QuestTitle(item.quests[1])))
			.. (#item.zones > 0 and "\nThrough " .. table.concat(item.zones, ", ") or ""), faded = true })
		Add(entries, { bar = progress.done, max = progress.total, label = ("%d of %d steps done"):format(progress.done, progress.total) })
		if progress.isClosed then
			Add(entries, { text = "A step is closed because you chose another quest, so this chain cannot be finished." })
		end
		return entries
	elseif item.kind == "log" then
		if item.isWholeLog then
			Add(entries, { bar = #item.quests, max = ns.LOG_SIZE, label = ("%d of %d quests"):format(#item.quests, ns.LOG_SIZE) })
		end
		return entries
	end
	local text = item.kind == "zones" and "Quests " .. LevelText(item) or (item.isRaid and "Raid, " or "Dungeon, ") .. LevelText(item)
	local place = item.entrance
	Add(entries, { text = text, faded = true })
	local spots = item.kind == "dungeons" and ns.DungeonSpots(item) or {}
	if spots[1] and not hasMap then -- the map heads the page: where it is, first
		Add(entries, { map = { key = "entrance/" .. item.name, spots = spots } })
	end
	if item.kind == "dungeons" then -- who is inside and how to get in, then its story
		for _, part in ipairs({ ns.BossEntries(item), ns.GettingInEntries(item) }) do
			for _, entry in ipairs(part) do
				Add(entries, entry)
			end
		end
	end
	if item.kind == "dungeons" or item.kind == "zones" then
		AddLore(entries, item.name)
	end
	if spots[1] then
		local spot = spots[1]
		Add(entries, {
			icon = spot.icon, name = "Entrance", sub = ("%s at %.1f, %.1f"):format(ns.MapName(place.map), place.x * 100, place.y * 100), isPlace = true,
			onClick = function()
				ns.ShowOnGameMap(place.map, { spots = { spot }, chosen = spot }) -- the game's map: the page stays open
			end,
		})
	end
	if item.kind == "dungeons" then
		if #item.quests == 0 then
			return entries
		end
		Add(entries, { heading = "Quests" })
	end
	AddProgress(entries, item)
	if item.kind == "zones" then
		AddServices(entries, ns.MapByName(item.name)) -- where to land and rest, before the long quest lists
		AddFactions(entries, item.quests) -- the standing its quests wait for, and what it gives
	end
	return entries
end

-- What else is in a zone: dungeons, recipes and chains.
function ns.ItemFooter(item)
	local entries = {}
	if item.kind == "zones" then
		local mapID = ns.MapByName(item.name)
		AddDungeons(entries, mapID)
		AddRecipes(entries, mapID)
		AddGathering(entries, mapID)
		AddCooking(entries, mapID)
		AddChains(entries, item.name)
	end
	return entries
end

-- Where a quest takes you from start to finish. Each row knows its spot on the map.
function ns.RouteEntries(questID)
	local entries = {}
	local spots = ns.QuestSpots(questID)
	if #spots > 0 then
		Add(entries, { heading = "Where to go" })
	end
	local wait = ns.EventWait(questID) -- givers at an event are there only while it is on
	for _, spot in ipairs(spots) do
		local place = spot.places[1]
		local isGiver = spot.title == "Pick up" or spot.title == "Hand in"
		Add(entries, {
			spot = spot.key,
			icon = spot.icon,
			name = ("%s: %s"):format(spot.title, spot.name),
			sub = (place.giver ~= spot.name and place.giver .. ", " or "") .. ns.WhereText(place) .. (wait and isGiver and "; " .. wait or ""),
		})
	end
	return entries, spots
end

-- What else matters about a quest: the reputation it gives, and its chain. Where it leads, the
-- reward and the rest are on the quest's page already.
function ns.TrailEntries(questID)
	local entries = {}
	local rep = ns.QuestTags(questID).rep
	if rep then
		Add(entries, { heading = "Reputation" })
		Add(entries, { text = rep })
	end
	local chain = ns.ChainOf(questID)
	if chain then
		local step = 0
		for index, id in ipairs(chain.quests) do
			step = id == questID and index or step
		end
		Add(entries, { heading = "Quest chain: " .. chain.name }) -- the steps go below, so a long name still fits
		Add(entries, { text = step > 0 and ("This is step %d of %d."):format(step, #chain.quests) or ("%d steps."):format(#chain.quests) })
		for _, entry in ipairs(ns.StepEntries(chain, questID)) do
			Add(entries, entry)
		end
	end
	return entries
end
