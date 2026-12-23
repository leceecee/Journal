-- The Diary: the days of the adventure on the left page, one day in full on the right
-- page, and room to write about it.
local _, ns = ...

local DAYS = 60
local NOTES_HEIGHT = 260

local flows, notes
local openKey -- the open day, or nil for today
local search = ""

local function Add(entries, entry)
	table.insert(entries, entry)
end

local function List(values)
	if #values < 2 then
		return values[1] or ""
	end
	return table.concat(values, ", ", 1, #values - 1) .. " and " .. values[#values]
end

local function Names(values)
	local names = {}
	for _, value in ipairs(values or {}) do
		table.insert(names, value.name)
	end
	return names
end

-- A row's line: what happened, then the start of your note.
local function NoteLine(day, text)
	local note = day.record and day.record.note
	note = note and note:gsub("%s+", " "):match("^%s*(.-)%s*$")
	if note and #note > 50 then
		note = note:sub(1, 48):gsub("[\128-\191]*$", ""):gsub("%s*%S*$", "") .. "..."
	end
	if note and note ~= "" then
		return text ~= "" and ("%s. \"%s\""):format(text, note) or ("\"%s\""):format(note)
	end
	return text ~= "" and text or (day.spent > 0 and "Bought at the auction house") or "Nothing written down yet"
end

local function IsEmpty(day)
	return ns.DayText(day) == "" and day.portals + day.sold + day.spent == 0 and day.change == 0 and not (day.record and day.record.note)
end

local function Matches(day)
	if search == "" then
		return true
	end
	local record = day.record or {}
	local quests = {}
	for _, questID in ipairs(record.quests or {}) do
		table.insert(quests, (ns.QuestTitle(questID)) or "")
	end
	return ns.Matches(search, ns.Date("%A %d %B", day.time), ns.DayText(day), record.note or "", table.concat(quests, " "),
		table.concat(record.zones or {}, " "), table.concat(Names(record.treasures), " "), table.concat(Names(record.bosses), " "), table.concat(Names(record.recipes), " "))
end

-- "You died twice, to Felpaw Ravager." Who did it is known for deaths since the journal kept them.
local function DeathLine(count, key)
	local those = {}
	for _, death in ipairs(ns.Deaths()) do
		if death.killer and date("%Y-%m-%d", death.time) == key then
			table.insert(those, death)
		end
	end
	local text = count == 1 and "You died once" or ("You died %d times"):format(count)
	local foes = ns.RankedDeaths(those, function(death)
		return death.killer
	end)
	if #foes == 1 then
		return ("%s, to %s."):format(text, foes[1].name)
	elseif #foes > 1 then
		return ("%s, most often to %s."):format(text, foes[1].name)
	end
	return text .. "."
end

-- The day in a few sentences.
local function Story(day, isToday)
	local record, lines = day.record, {}
	if not record then
		return "The diary was not kept yet on this day. Only your sales are known."
	end
	for _, level in ipairs(record.levels) do
		Add(lines, ("You reached level %d."):format(level))
	end
	if #record.zones > 0 then
		Add(lines, ("Your road led through %s."):format(List(record.zones)))
	end
	if (record.xp or 0) > 0 then
		Add(lines, ("You earned %s experience."):format(BreakUpLargeNumbers(record.xp)))
	end
	if #record.quests > 0 then
		local paid = {}
		if (record.questGold or 0) > 0 then
			table.insert(paid, ns.Money(record.questGold))
		end
		if (record.questXP or 0) > 0 then
			table.insert(paid, BreakUpLargeNumbers(record.questXP) .. " experience")
		end
		local count = #record.quests == 1 and "one quest" or ("%d quests"):format(#record.quests)
		Add(lines, #paid > 0 and ("You finished %s, for %s."):format(count, List(paid)) or ("You finished %s."):format(count))
	end
	if record.bosses then
		Add(lines, ("%s fell."):format(List(Names(record.bosses))))
	end
	if record.flights and #record.flights > 0 then
		Add(lines, ("You found the flight %s at %s."):format(#record.flights == 1 and "point" or "points", List(Names(record.flights))))
	end
	-- One sentence a standing: "You are now Neutral with A, B and C."
	local labels, byLabel = {}, {}
	for _, standing in ipairs(record.standings or {}) do
		if not byLabel[standing.label] then
			byLabel[standing.label] = {}
			table.insert(labels, standing.label)
		end
		table.insert(byLabel[standing.label], standing.name)
	end
	for _, label in ipairs(labels) do
		Add(lines, ("You are now %s with %s."):format(label, List(byLabel[label])))
	end
	if (record.deaths or 0) > 0 then
		Add(lines, DeathLine(record.deaths, day.key))
	end
	if #lines == 0 then
		return isToday and "The day is young. What you do is written down here." or "A quiet day."
	end
	return table.concat(lines, " ")
end

local function AddNamed(entries, heading, values)
	if values and #values > 0 then
		Add(entries, { heading = heading })
		for _, value in ipairs(values) do
			local known = value.kind and ns.Lore(value.kind, value.id)
			Add(entries, known and ns.LoreEntry(known, value.count and value.count > 1 and "x" .. value.count or nil) or {
				name = value.name,
				onClick = function()
					ns.OpenTab("lookup", value.name:lower())
				end,
			})
		end
	end
end

local function AddGold(entries, day)
	-- What your purse did that day, then the parts of it the journal can name.
	local rows = {
		{ day.change >= 0 and "Gold gained" or "Gold lost", day.change, "Your purse from the first to the last moment you played: quests, loot, vendors, all of it" },
		{ "From quests", day.record and day.record.questGold or 0, day.record and day.record.turnIns and ("%d handed in"):format(#day.record.turnIns) },
		{ "From portals", day.portals, day.portalCount > 0 and ("%d opened"):format(day.portalCount) },
		{ "From auctions", day.sold, day.sales > 0 and ("%d sold"):format(day.sales) },
		{ "Spent on auctions", -day.spent },
	}
	local hasHeading = false
	for _, row in ipairs(rows) do
		if row[2] ~= 0 then
			if not hasHeading then
				Add(entries, { heading = "Gold" })
				hasHeading = true
			end
			Add(entries, {
				name = row[1], sub = row[3] or nil, right = (row[2] < 0 and "-" or "") .. ns.Money(math.abs(row[2])),
				onClick = function()
					ns.OpenTab("gold")
				end,
			})
		end
	end
end

-- A day's quests by zone, in the order of the first hand-in there: { zone, quests = { { id, count, money, xp } } }.
-- Days before the pay was kept have the IDs alone.
local function QuestGroups(record)
	local groups, byZone, seen = {}, {}, {}
	local turnIns = record.turnIns
	if not turnIns then
		turnIns = {}
		for _, questID in ipairs(record.quests or {}) do
			table.insert(turnIns, { id = questID })
		end
	end
	for _, turnIn in ipairs(turnIns) do
		local info = ns.QUEST_INFO[turnIn.id]
		local zone = info and info[3] ~= 0 and ns.QuestZoneName(turnIn.id) or turnIn.zone or "Other"
		local group = byZone[zone]
		if not group then
			group = { zone = zone, quests = {} }
			byZone[zone] = group
			table.insert(groups, group)
		end
		local quest = seen[turnIn.id]
		if quest then -- a repeatable one, done again
			quest.count = quest.count + 1
		else
			quest = { id = turnIn.id, count = 1, money = 0, xp = 0 }
			seen[turnIn.id] = quest
			table.insert(group.quests, quest)
		end
		quest.money, quest.xp = quest.money + (turnIn.money or 0), quest.xp + (turnIn.xp or 0)
	end
	return groups
end

local function ShowDay(day, isToday)
	local isWide, record = ns.ui.IsWide(), day.record or {}
	local entries = { { title = ns.Date("%A %d %B", day.time) }, { text = Story(day, isToday) } }
	AddNamed(entries, "Treasures", record.treasures)
	AddNamed(entries, "Bosses", record.bosses)
	AddNamed(entries, "Learned", record.recipes)
	AddGold(entries, day)
	local quests = {}
	if #(record.quests or {}) > 0 then
		local groups = QuestGroups(record)
		local count = ("Quests finished (%d)"):format(#record.quests)
		Add(quests, isWide and { title = count } or { heading = count }) -- its own page when wide, under the gold when not
		for _, group in ipairs(groups) do
			local zone = ("%s (%d)"):format(group.zone, #group.quests)
			Add(quests, isWide and { heading = zone } or { subheading = zone }) -- under the quests' own heading
			for _, quest in ipairs(group.quests) do
				local paid = {}
				if quest.money > 0 then
					table.insert(paid, ns.Money(quest.money))
				end
				if quest.xp > 0 then
					table.insert(paid, BreakUpLargeNumbers(quest.xp) .. " xp")
				end
				local entry = ns.QuestEntry(quest.id, "done", table.concat(paid, ", "))
				if entry then
					entry.dim = false
					if quest.count > 1 then
						entry.right = "x" .. quest.count
					end
					Add(quests, entry)
				end
			end
		end
	end
	if isWide then
		flows[3]:Fill(quests, day.key)
	else
		for _, entry in ipairs(quests) do
			Add(entries, entry)
		end
	end
	flows[2]:Fill(entries, day.key)
	notes:Load("In your own words", record.note or "")
end

-- The menu of the list of days.
local DAY_SORTS = { { key = "date", title = "Newest first" }, { key = "gold", title = "Most gold gained" } }
local DAY_ORDERS = {
	date = function(a, b)
		return a.day.time > b.day.time
	end,
	gold = function(a, b)
		return a.earned > b.earned
	end,
}
local DAY_SHOWS = {
	{ key = "written", title = "Days you wrote about" },
	{ key = "unwritten", title = "Days you did not write about" },
	{ key = "empty", title = "Days with nothing recorded" },
}

local function Choices()
	return ns.ListChoices("diary", "date", { empty = true })
end

function ns.ShowDiary(newSearch)
	search = newSearch
	-- Every day the diary has, at least the last 60 (sales are known for those).
	local first = ns.FirstDay()
	local count = DAYS
	if first then
		local year, month, day = first:match("(%d+)-(%d+)-(%d+)")
		local since = time({ year = tonumber(year), month = tonumber(month), day = tonumber(day), hour = 12 })
		count = math.max(DAYS, math.floor((time() - since) / 86400) + 2)
	end
	local days = ns.GoldDays(count)
	local today = days[#days]
	local open
	local choices = Choices()
	local hidden = choices.hidden
	local entries = { { title = "The story so far" } }
	for index = #days, 1, -1 do
		local day = days[index]
		local kind = IsEmpty(day) and "empty" or day.record and day.record.note and "written" or "unwritten"
		if (day == today or not hidden[kind]) and Matches(day) then
			if day.key == (openKey or today.key) then
				open = day
			end
			local earned, text = day.change, ns.DayText(day) -- what the purse did, every source counted
			Add(entries, {
				day = day,
				earned = earned,
				name = day == today and "Today" or ns.Date("%A %d %B", day.time),
				sub = NoteLine(day, text),
				right = earned ~= 0 and (earned < 0 and "-" or "+") .. ns.Money(math.abs(earned)) or nil,
				onClick = function()
					openKey = day ~= today and day.key or nil
					PlaySound(SOUNDKIT.IG_ABILITY_PAGE_TURN)
					ns.ShowDiary(search)
				end,
			})
		end
	end
	local title = table.remove(entries, 1)
	ns.SortBy(entries, choices, DAY_ORDERS)
	table.insert(entries, 1, title)
	open = open or (entries[2] and entries[2].day) or today -- a search can hide the open day
	for _, entry in ipairs(entries) do
		entry.selected = entry.day == open
	end
	if #entries == 1 then
		Add(entries, { text = "No day matches your search.", faded = true })
	end
	notes.key = open.key
	flows[1]:Fill(entries, "days" .. search)
	ShowDay(open, open == today)
end

-- Opens a day from another page.
function ns.OpenDay(key)
	openKey = key ~= date("%Y-%m-%d") and key or nil
	ns.OpenTab("diary")
end

function ns.CreateDiary(body)
	local panel = CreateFrame("Frame", nil, body)
	panel:SetAllPoints()
	flows = { ns.CreateFlow(panel), ns.CreateFlow(panel), ns.CreateFlow(panel) }
	notes = ns.CreateNotes(panel, "Click here to write about this day.", function(text)
		ns.WriteDay(notes.key, text)
	end, "diary", function()
		panel.Layout()
	end)
	panel.flows, panel.notes = flows, notes
	flows[1]:SetMenu(function(root)
		local function Changed()
			ns.ShowDiary(search)
		end
		ns.MenuSorts(root, Choices(), DAY_SORTS, Changed)
		root:CreateDivider()
		ns.MenuShows(root, Choices(), DAY_SHOWS, Changed)
	end)
	function panel.Layout()
		local ui = ns.ui
		local isWide = ui.IsWide()
		flows[1]:Place("left", 1, isWide and 2 or 1, ui.VIEWS_HEIGHT)
		flows[3].scroll:SetShown(isWide)
		local width, height
		if isWide then -- days, the day, your words, its quests
			flows[2]:Place("left", 2, 2)
			flows[3]:Place("right", 2, 2)
			width, height = ui.PlaceColumn(notes, "right", 1, 2)
		else
			width, height = ui.PlaceColumn(notes, "right", 1, 1)
			local notesHeight = notes:Height(NOTES_HEIGHT, height - 120)
			flows[2]:Place("right", 1, 1, 0, notesHeight + 10)
			ui.PlaceColumn(notes, "right", 1, 1, height - notesHeight)
			height = notesHeight
		end
		notes:Resize(width, height)
	end
	return panel
end
