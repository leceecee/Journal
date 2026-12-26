-- Places the player marked on the map while planning. They stay until they are removed.
-- Saved as { kind, key, stop or map } when the database knows the place, or with the place itself.
local _, ns = ...

local MAX_PLACES = 40 -- saved for a place the database cannot find again

local function Saved()
	JournalCharDB = JournalCharDB or {}
	JournalCharDB.marks = JournalCharDB.marks or {}
	return JournalCharDB.marks
end

local function KeyOf(mark)
	return table.concat({ mark.kind, tostring(mark.key), tostring(mark.stop or mark.map or "") }, ":")
end

-- What to save for a spot: { title, name, icon, places, mark, item (what to farm there) }.
local function MarkFor(spot)
	if spot.mark then
		return spot.mark
	end
	local places = {}
	for index = 1, math.min(MAX_PLACES, #spot.places) do
		local place = spot.places[index]
		places[index] = { giver = place.giver, map = place.map, x = place.x, y = place.y }
	end
	return { kind = "place", key = spot.title .. "/" .. spot.name, map = places[1].map, title = spot.title, name = spot.name, icon = spot.icon, places = places, item = spot.item }
end

local function IndexOf(mark)
	for index, saved in ipairs(Saved()) do
		if KeyOf(saved) == KeyOf(mark) then
			return index
		end
	end
end

function ns.IsMarked(spot)
	return IndexOf(MarkFor(spot)) ~= nil
end

function ns.ToggleMark(spot)
	local mark = MarkFor(spot)
	local index = IndexOf(mark)
	if index then
		table.remove(Saved(), index)
	else
		table.insert(Saved(), mark)
	end
	PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
end

function ns.ClearMarks()
	wipe(Saved())
end

-- Forgets the stops of a quest that is handed in.
function ns.ForgetQuestMarks(questID)
	local marks = Saved()
	for index = #marks, 1, -1 do
		if marks[index].kind == "quest" and marks[index].key == questID then
			table.remove(marks, index)
		end
	end
end

-- A quest's marked stops go as you pass them: the pick-up once the quest is in the log, its goals
-- once they are complete, all of them once it is handed in.
-- Asked of the game, not of states remembered since the book last looked: the quest may have been
-- taken with the book closed.
local function IsPassed(mark)
	if mark.kind ~= "quest" then
		return false
	elseif C_QuestLog.IsQuestFlaggedCompleted(mark.key) then
		return true
	elseif not C_QuestLog.IsOnQuest(mark.key) then
		return false
	end
	return mark.stop == "Pick up" or (mark.stop ~= "Hand in" and C_QuestLog.IsComplete(mark.key))
end
ns.IsStopPassed = IsPassed -- a quest page's stops on the game's map go the same way

function ns.TidyMarks()
	local marks, isChanged = Saved(), false
	for index = #marks, 1, -1 do
		if IsPassed(marks[index]) then
			table.remove(marks, index)
			isChanged = true
		end
	end
	return isChanged
end

local tidier = CreateFrame("Frame")
tidier:SetScript("OnEvent", function()
	if ns.TidyMarks() then
		ns.RefreshWorldMap()
		ns.RefreshBook()
	end
end)
for _, event in ipairs({ "PLAYER_LOGIN", "QUEST_ACCEPTED", "QUEST_LOG_UPDATE" }) do
	tidier:RegisterEvent(event)
end

-- The spot a mark stands for, or nil when the database no longer has it.
local function Find(mark)
	if mark.kind == "place" then
		return mark
	elseif mark.kind == "quest" then
		for _, spot in ipairs(ns.QuestSpots(mark.key)) do
			if spot.title == mark.stop then
				return spot
			end
		end
		return nil
	end
	local entry = ns.Lore(mark.kind, mark.key)
	if not entry then
		return nil
	end
	local places = {}
	for _, place in ipairs(entry.places) do
		if not mark.map or place.map == mark.map then
			table.insert(places, place)
		end
	end
	return { title = mark.kind == "object" and "Gather or open" or "Creature", name = entry.name, icon = ns.LORE_ICONS[mark.kind], places = places }
end

-- Marks as entries for a map: { id, isMark, state, icon, title, name, note, places, mark, spot }.
function ns.Marks()
	local entries = {}
	for _, mark in ipairs(Saved()) do
		local spot = Find(mark)
		if spot and spot.places[1] then
			local about = spot.title
			if mark.kind == "quest" then
				local title = ns.QuestTitle(mark.key)
				about = title and (spot.title .. " for " .. title) or spot.title
			end
			table.insert(entries, {
				id = "mark:" .. KeyOf(mark), isMark = true, state = "spot", icon = spot.icon, title = about, name = spot.name,
				note = about .. ": " .. spot.name, places = spot.places, mark = mark,
				spot = { title = spot.title, name = spot.name, icon = spot.icon, places = spot.places, mark = mark },
			})
		end
	end
	return entries
end
