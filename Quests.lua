-- Facts about one quest, from the quest log when it is there and the database otherwise.
local _, ns = ...

local log = { byID = {}, byZone = {}, zones = {}, stories = {}, items = {} }

-- Called with every new report, see ns.Collect.
function ns.SetReport(report, stories)
	log = { byID = {}, byZone = {}, zones = {}, stories = stories, items = report.items }
	for _, quest in ipairs(report.quests) do
		log.byID[quest.id] = quest
		if not log.byZone[quest.zone] then
			log.byZone[quest.zone] = {}
			table.insert(log.zones, quest.zone) -- in quest log order
		end
		table.insert(log.byZone[quest.zone], quest.id)
	end
end

ns.LOG_SIZE = C_QuestLog.GetMaxNumQuestsCanAccept and C_QuestLog.GetMaxNumQuestsCanAccept() or 25

-- Every quest in the log, in its order.
function ns.AllLogQuests()
	local ids = {}
	for _, zone in ipairs(log.zones) do
		for _, questID in ipairs(log.byZone[zone]) do
			table.insert(ids, questID)
		end
	end
	return ids
end

function ns.LogQuest(questID)
	return log.byID[questID]
end

function ns.LogZones()
	return log.zones
end

function ns.LogQuestsInZone(zone)
	return log.byZone[zone] or {}
end

function ns.BagItems(questID)
	local items = {}
	for _, item in ipairs(log.items) do
		if item.status == "active" and item.quest == questID then
			table.insert(items, item)
		end
	end
	return items
end

-- Returns title and level.
-- Not in any database: the game knows the title once it has seen the quest, and loads it when asked.
-- When it answers, the open book is drawn again, so "Quest 123" gives way to the title.
local asked = {}
local loader = CreateFrame("Frame")
loader:RegisterEvent("QUEST_DATA_LOAD_RESULT")
loader:SetScript("OnEvent", function(_, _, questID, isLoaded)
	if asked[questID] then
		asked[questID] = nil
		if isLoaded and ns.RefreshBook then
			ns.RefreshBook()
		end
	end
end)
function ns.GameQuestTitle(questID)
	local title = C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(questID)
	if title and title ~= "" then
		return title
	end
	if C_QuestLog.RequestLoadQuestByID and not asked[questID] then
		asked[questID] = true
		C_QuestLog.RequestLoadQuestByID(questID)
	end
end

function ns.QuestTitle(questID)
	local quest, info = log.byID[questID], ns.QUEST_INFO[questID]
	if quest then
		return quest.title, quest.level
	elseif info then
		return info[1], info[2]
	end
	-- A title seen in your quest log before (kept by Export.lua), else the game's, once it answers.
	local title = JournalCharDB and JournalCharDB.questTitles and JournalCharDB.questTitles[questID] or ns.GameQuestTitle(questID)
	if title then
		return title, C_QuestLog.GetQuestDifficultyLevel and C_QuestLog.GetQuestDifficultyLevel(questID) or 0
	end
	return nil, 0 -- not known yet: the book is drawn again when the game answers
end

-- The database keeps the game's codes: $B new line, $N name, $C class, $R race, $G male:female;
local function ReplaceCodes(text)
	local name, class, race = UnitName("player") or "", (UnitClass("player")), (UnitRace("player"))
	local isFemale = UnitSex("player") == 3
	text = text:gsub("%$[Gg]%s*([^:;]*):([^;]*);", function(male, female)
		return strtrim(isFemale and female or male)
	end)
	local words = { B = "\n", N = name, C = class, R = race }
	return (text:gsub("%$([BbNnCcRr])", function(code)
		return words[code:upper()]
	end))
end

-- Returns what to do and the story.
function ns.QuestText(questID)
	local story, text = log.stories[questID], ns.QUEST_TEXT[questID]
	if story then
		return story.goal, story.description
	elseif text then
		return ReplaceCodes(text[1]), ReplaceCodes(text[2])
	end
	return "", ""
end

-- What a quest gives the faction you watch (its bar on the home page): amount and name, or nil.
-- Journal marks such quests with a faint glow wherever they are listed.
function ns.WatchedRaise(questID)
	local watched = ns.WatchedFaction and ns.WatchedFaction()
	local rep = watched and ns.QUEST_MAP[questID] and ns.QUEST_MAP[questID].rep
	for index = 1, rep and #rep or 0, 2 do
		if rep[index] == watched.id and rep[index + 1] > 0 then
			return rep[index + 1], watched.name
		end
	end
end

-- Why a quest may be interesting. Keys are the filters of the quest list; the party's view adds its own.
function ns.QuestTags(questID)
	local tags = {}
	local quest, info = ns.QUEST_MAP[questID], ns.QUEST_INFO[questID]
	if not quest or not info then
		return tags
	end
	local rep = {}
	for index = 1, #(quest.rep or {}), 2 do
		local name = quest.rep[index + 1] > 0 and ns.IsFactionForMe(quest.rep[index]) and ns.FactionName(quest.rep[index])
		if name then
			table.insert(rep, ("+%d %s"):format(quest.rep[index + 1], name))
		end
	end
	tags.rep = rep[1] and table.concat(rep, ", ") or nil

	local sort = info[3] < 0 and ns.QUEST_SORTS[-info[3]]
	if quest.skill and ns.SkillLevel(quest.skill[1]) > 0 then
		tags.trade = ("%s %d"):format(ns.SKILL_NAMES[quest.skill[1]] or "Profession", quest.skill[2])
	elseif sort and ns.PlayerProfessions()[sort] then
		tags.trade = sort
	end

	for _, itemID in ipairs(quest.reward or {}) do
		if not tags.loot and ns.IsWearable(itemID) then
			tags.loot = "Reward: " .. ns.QUEST_ITEM_NAMES[itemID] -- every reward is named in the data
		end
	end
	if not tags.loot then
		local rewardQuest, itemID = ns.ChainReward(questID)
		tags.loot = rewardQuest and ("Leads to %s from %s"):format(ns.QUEST_ITEM_NAMES[itemID], (ns.QuestTitle(rewardQuest))) or nil
	end

	local chain = ns.ChainOf(questID)
	tags.chain = chain and ("Chain of %d: %s"):format(#chain.quests, chain.name) or nil

	local leads, lastVerb = {}, nil
	for _, lead in ipairs(ns.LeadsTo(questID)) do
		table.insert(leads, lead[1] == lastVerb and lead[2] or (lead[1] .. " " .. lead[2]))
		lastVerb = lead[1]
	end
	tags.travel = leads[1] and table.concat(leads, ", ") or nil
	return tags
end

-- Places to show for a quest: { key, title, name, icon, places }.
function ns.QuestSpots(questID)
	local spots = {}
	local function Add(title, name, icon, places)
		if places[1] then
			table.insert(spots, { key = #spots + 1, title = title, name = name or places[1].giver, icon = icon, places = places, mark = { kind = "quest", key = questID, stop = title } })
		end
	end
	Add("Pick up", nil, ns.QuestAtlas(questID), ns.QuestPlaces(questID))
	-- Several goals can send you after the same thing.
	local goals, byName = {}, {}
	for _, goal in ipairs(ns.QuestGoals(questID)) do
		local known = goal.name and byName[goal.name]
		if not goal.name then
			-- an item the game has not named yet: it comes when the game has it
		elseif known then
			for _, place in ipairs(goal.places) do
				table.insert(known.places, place)
			end
		else
			known = { name = goal.name, places = { unpack(goal.places) } }
			byName[goal.name] = known
			table.insert(goals, known)
		end
	end
	for index, goal in ipairs(goals) do
		Add(#goals == 1 and "Objective" or ("Goal " .. index), goal.name, "VignetteKill", goal.places)
	end
	Add("Hand in", nil, ns.QuestAtlas(questID, true), ns.FinishPlaces(questID))
	return spots
end
