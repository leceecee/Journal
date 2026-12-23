-- Collects quests and quest items, and turns them into text or a copy code.
local _, ns = ...

ns.CODE_PREFIX = "JN1:" -- QS1: codes from before the rename still open in the viewer

local QUEST_ITEM_CLASS = Enum.ItemClass.Questitem

-- Keyring, backpack, four bags, reagent bag. Missing bags report 0 slots.
local BAGS = {
	Enum.BagIndex.Keyring,
	Enum.BagIndex.Backpack,
	Enum.BagIndex.Bag_1,
	Enum.BagIndex.Bag_2,
	Enum.BagIndex.Bag_3,
	Enum.BagIndex.Bag_4,
	Enum.BagIndex.ReagentBag,
}

local function Clean(text)
	text = text or ""
	text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:]*:", ""):gsub("|r", "")
	text = text:gsub("|T.-|t", ""):gsub("|A.-|a", ""):gsub("|n", " ")
	return (text:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
end

-- "3/8 Wolf Meat" and "Wolf Meat: 3/8" both become "Wolf Meat".
local function ObjectiveItemName(text)
	local name = text:gsub("%d+%s*/%s*%d+", "")
	name = name:gsub("：", "")
	return (name:gsub("^[%s:]+", ""):gsub("[%s:]+$", ""))
end

-- Item-to-quest links seen in the quest log, remembered per character.
-- They fill gaps in the bundled ITEM_QUESTS data.
local function Memory()
	JournalCharDB = JournalCharDB or {}
	JournalCharDB.itemQuests = JournalCharDB.itemQuests or {}
	JournalCharDB.questTitles = JournalCharDB.questTitles or {}
	return JournalCharDB
end

local function QuestTitle(questID)
	local title = C_QuestLog.GetTitleForQuestID(questID)
	if title and title ~= "" then
		return Clean(title)
	end
	local info = ns.QUEST_INFO[questID]
	return info and info[1] or Memory().questTitles[questID] or ns.GameQuestTitle(questID)
end

-- Returns the quests, plus what is needed to match items to them:
-- names (objective item names), ids (usable quest items) and texts (quest text).
local function CollectQuests()
	local quests, wanted, stories = {}, { names = {}, ids = {}, texts = {} }, {}
	local zone = ""
	for index = 1, (C_QuestLog.GetNumQuestLogEntries()) do
		local info = C_QuestLog.GetInfo(index)
		if info and info.isHeader then
			zone = Clean(info.title)
		elseif info and not info.isHidden then
			local questID = info.questID
			local quest = {
				id = questID,
				title = Clean(info.title),
				level = info.level,
				zone = zone,
				objectives = {},
			}
			if C_QuestLog.IsFailed(questID) then
				quest.status = "failed"
			elseif C_QuestLog.IsComplete(questID) then
				quest.status = "complete"
			end
			for _, objective in ipairs(C_QuestLog.GetQuestObjectives(questID) or {}) do
				local text = Clean(objective.text)
				if text ~= "" then
					table.insert(quest.objectives, { text = text, done = objective.finished and true or false })
					local name = ObjectiveItemName(text)
					if objective.type == "item" and name ~= "" then -- empty until the game has loaded the item
						wanted.names[name] = questID
					end
				end
			end
			local specialLink = GetQuestLogSpecialItemInfo(index)
			local specialID = specialLink and tonumber(specialLink:match("item:(%d+)"))
			if specialID then
				wanted.ids[specialID] = questID
			end
			local description, summary = GetQuestLogQuestText(index)
			stories[questID] = { goal = summary or "", description = description or "" }
			table.insert(wanted.texts, { id = questID, text = (Clean(description) .. " " .. Clean(summary)):lower() })
			table.insert(quests, quest)
		end
	end
	return quests, wanted, stories
end

local function FindActiveQuest(itemID, name, isQuestItem, wanted)
	local questID = wanted.names[name] or wanted.ids[itemID]
	if questID or not isQuestItem then
		return questID
	end
	-- Letters and parcels are often only mentioned in the quest text.
	if #name >= 4 then
		for _, quest in ipairs(wanted.texts) do
			if quest.text:find(name:lower(), 1, true) then
				return quest.id
			end
		end
	end
end

-- Can this character still hand the item in for this quest?
local function StillUseful(questID)
	local info = ns.QUEST_INFO[questID]
	if info then
		local _, _, _, faction, classes, repeatable, hidden = unpack(info, 1, 7)
		if hidden or (faction and faction ~= UnitFactionGroup("player")) then
			return false
		end
		if classes and bit.band(classes, 2 ^ (select(3, UnitClass("player")) - 1)) == 0 then
			return false
		end
		if repeatable then
			return true
		end
	end
	return not C_QuestLog.IsQuestFlaggedCompleted(questID)
end

-- active:   a quest in the log needs it
-- starter:  begins a quest that is not done yet
-- upcoming: belongs to a quest that is unfinished or repeatable
-- leftover: its quest is completed and no other quest needs it
-- unknown:  a quest item that matches nothing we know about
local function Classify(itemID, activeQuest, questInfo)
	if activeQuest then
		return "active", activeQuest
	end
	local starts = questInfo.questID
	if starts and not C_QuestLog.IsQuestFlaggedCompleted(starts) then
		return (questInfo.isActive or C_QuestLog.IsOnQuest(starts)) and "active" or "starter", starts
	end

	local related = {}
	for _, questID in ipairs(ns.ITEM_QUESTS[itemID] or {}) do
		table.insert(related, questID)
	end
	for questID in pairs(Memory().itemQuests[itemID] or {}) do
		table.insert(related, questID)
	end
	table.sort(related)
	local doneQuest = starts
	for _, questID in ipairs(related) do
		if StillUseful(questID) then
			return "upcoming", questID
		end
		if C_QuestLog.IsQuestFlaggedCompleted(questID) then
			doneQuest = doneQuest or questID
		end
	end
	if doneQuest then
		return "leftover", doneQuest
	end
	return "unknown"
end

local function CollectItems(wanted)
	local items, byID = {}, {}
	for _, bag in ipairs(BAGS) do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			local itemID = info and info.itemID
			if itemID and byID[itemID] then
				byID[itemID].count = byID[itemID].count + info.stackCount
			elseif itemID then
				local name = info.itemName
				if not name or name == "" then
					name = info.hyperlink and info.hyperlink:match("%[(.-)%]") or ""
				end
				name = Clean(name)
				if name == "" then -- not loaded yet, right after a reload: the data's or the game's name
					name = ns.ItemName(itemID) or ""
				end
				local questInfo = C_Container.GetContainerItemQuestInfo(bag, slot)
				local classID = select(6, C_Item.GetItemInfoInstant(itemID))
				local isQuestItem = questInfo.isQuestItem or questInfo.questID ~= nil or classID == QUEST_ITEM_CLASS
				local activeQuest = name ~= "" and FindActiveQuest(itemID, name, isQuestItem, wanted)
				if name ~= "" and (isQuestItem or activeQuest) then -- an unnamed one waits for the next reading
					if activeQuest then
						local known = Memory().itemQuests
						known[itemID] = known[itemID] or {}
						known[itemID][activeQuest] = true
					end
					local status, questID = Classify(itemID, activeQuest, questInfo)
					local item = {
						id = itemID,
						name = name,
						count = info.stackCount,
						status = status,
						quest = questID,
						questTitle = questID and QuestTitle(questID),
					}
					byID[itemID] = item
					table.insert(items, item)
				end
			end
		end
	end
	table.sort(items, function(a, b)
		if a.name ~= b.name then
			return a.name < b.name
		end
		return a.id < b.id
	end)
	return items
end

-- First stack of an item that can be picked up: bag, slot, stack size.
function ns.FindStack(itemID)
	for _, bag in ipairs(BAGS) do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and info.itemID == itemID and not info.isLocked then
				return bag, slot, info.stackCount
			end
		end
	end
end

function ns.ZoneName(zone)
	local name
	if zone and zone > 0 then
		name = C_Map.GetAreaInfo(zone)
	elseif zone and zone < 0 then
		name = ns.QUEST_SORTS[-zone]
	end
	return name or "Other"
end

-- A quest's place: its zone, or its kind ("Seasonal", "Mage"). "Special" says nothing about a
-- place, so such a quest is put where it starts.
local SPECIAL = 284
function ns.QuestZoneName(questID)
	local info = ns.QUEST_INFO[questID]
	local zone = info and info[3]
	if zone == -SPECIAL then
		local place = ns.QuestPlaces and ns.QuestPlaces(questID)[1]
		return place and ns.MapName(place.map) or "Other"
	end
	return ns.ZoneName(zone)
end

-- Completed quests sorted by zone, level and title. The game also counts
-- internal quests without a name, which are left out.
function ns.CollectCompleted()
	local completed = {}
	for _, questID in ipairs(C_QuestLog.GetAllCompletedQuestIDs()) do
		local title = QuestTitle(questID)
		if title then
			local info = ns.QUEST_INFO[questID] or {}
			table.insert(completed, { id = questID, title = title, level = info[2] or 0, zone = ns.QuestZoneName(questID) })
		end
	end
	table.sort(completed, function(a, b)
		if a.zone ~= b.zone then
			return a.zone < b.zone
		elseif a.level ~= b.level then
			return a.level < b.level
		elseif a.title ~= b.title then
			return a.title < b.title
		end
		return a.id < b.id
	end)
	return completed
end

-- Plain text search, ignoring upper and lower case. search is already lower case.
function ns.Matches(search, ...)
	for index = 1, select("#", ...) do
		local text = select(index, ...)
		if text and text:lower():find(search, 1, true) then
			return true
		end
	end
	return false
end

-- Returns the report, plus each quest's story text, which is shown but not exported.
function ns.Collect()
	local quests, wanted, stories = CollectQuests()
	for _, quest in ipairs(quests) do
		Memory().questTitles[quest.id] = quest.title
	end
	return { v = 1, quests = quests, items = CollectItems(wanted) }, stories
end

-- Shared by the window and the text report, in display order.
ns.ITEM_GROUPS = {
	{ status = "active", title = "Needed for current quests", link = "for" },
	{ status = "starter", title = "Starts a new quest", link = "starts" },
	{ status = "upcoming", title = "For quests you have not finished", link = "for" },
	{ status = "leftover", title = "Left over from completed quests", link = "from" },
	{ status = "unknown", title = "No matching quest (check before deleting)", link = "for" },
}

function ns.ItemsWithStatus(data, status)
	local found = {}
	for _, item in ipairs(data.items) do
		if item.status == status then
			table.insert(found, item)
		end
	end
	return found
end

-- isForPlayer: the book's words, the quest's name only; the export keeps the quest ID.
function ns.ItemNote(item, group, isForPlayer)
	if not item.quest then
		return nil
	end
	if isForPlayer then
		local title = item.questTitle or ns.QuestTitle(item.quest)
		local note = title and ("%s %s"):format(group.link, title) or ("%s a quest"):format(group.link)
		local wait = group.status ~= "leftover" and ns.EventWait(item.quest) -- kept for when its holiday is back
		return wait and ("%s; %s"):format(note, wait) or note
	end
	if not item.questTitle then
		return ("%s quest %d"):format(group.link, item.quest)
	end
	return ("%s %s (quest %d)"):format(group.link, item.questTitle, item.quest)
end

function ns.ToText(data)
	local lines = { ("QUEST LOG (%d)"):format(#data.quests) }
	local zone
	for _, quest in ipairs(data.quests) do
		if quest.zone ~= zone then
			zone = quest.zone
			table.insert(lines, "")
			table.insert(lines, "== " .. zone .. " ==")
		end
		local status = quest.status and (" (" .. quest.status .. ")") or ""
		table.insert(lines, ("[%d] %s - ID %d%s"):format(quest.level, quest.title, quest.id, status))
		for _, objective in ipairs(quest.objectives) do
			table.insert(lines, ("    [%s] %s"):format(objective.done and "x" or " ", objective.text))
		end
	end
	table.insert(lines, "")
	table.insert(lines, ("QUEST ITEMS (%d)"):format(#data.items))
	for _, group in ipairs(ns.ITEM_GROUPS) do
		local items = ns.ItemsWithStatus(data, group.status)
		if #items > 0 then
			table.insert(lines, "")
			table.insert(lines, "== " .. group.title .. " ==")
			for _, item in ipairs(items) do
				local note = ns.ItemNote(item, group)
				table.insert(lines, ("%dx %s - ID %d%s"):format(item.count, item.name, item.id, note and (", " .. note) or ""))
			end
		end
	end
	return table.concat(lines, "\n")
end

function ns.CompletedToText(completed)
	local lines = { ("COMPLETED QUESTS (%d)"):format(#completed) }
	local zone
	for _, quest in ipairs(completed) do
		if quest.zone ~= zone then
			zone = quest.zone
			table.insert(lines, "")
			table.insert(lines, "== " .. zone .. " ==")
		end
		table.insert(lines, ("[%d] %s - ID %d"):format(quest.level, quest.title, quest.id))
	end
	return table.concat(lines, "\n")
end

function ns.ToCode(data)
	local json = C_EncodingUtil.SerializeJSON(data)
	local packed = C_EncodingUtil.CompressString(json, Enum.CompressionMethod.Zlib, Enum.CompressionLevel.OptimizeForSize)
	return ns.CODE_PREFIX .. C_EncodingUtil.EncodeBase64(packed)
end
