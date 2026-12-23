-- The Done tab: how far you are, as bundles of bars. The left page chooses a bundle (the zones of a
-- continent, dungeons, raids, chains, the rest); the right page shows each of its parts, and opens
-- one on a click. A search lists the finished quests that match, as the record did.
local _, ns = ...

local QUEST_ICON = "Interface\\Icons\\INV_Misc_Note_01"
local LATELY_DAYS = 14

local flows

local function Add(entries, entry)
	table.insert(entries, entry)
end

local function Percent(done, total)
	return total > 0 and math.floor(done / total * 100) or 0
end

-- The continent a zone lies on, by the game's maps, or nil.
local function ContinentName(mapID)
	local info = mapID and C_Map.GetMapInfo(mapID)
	for _ = 1, 8 do
		if not info then
			return nil
		elseif info.mapType == Enum.UIMapType.Continent then
			return info.name
		end
		info = info.parentMapID and info.parentMapID > 0 and C_Map.GetMapInfo(info.parentMapID) or nil
	end
	return nil
end

-- A part: { name, icon, done, total, item }. Parts with nothing to do for this character are left out.
local function Part(item, icon)
	local count = ns.Progress(item)
	if count.total == 0 then
		return nil
	end
	return { name = item.name, icon = icon, done = count.done, total = count.total, item = item }
end

-- { { key, name, icon, unit, parts, done, total } }, in a fixed order.
local function Bundles()
	local bundles, byKey = {}, {}
	local function Bundle(key, name, icon, unit)
		if not byKey[key] then
			byKey[key] = { key = key, name = name, icon = icon, unit = unit or "quests", parts = {} }
			table.insert(bundles, byKey[key])
		end
		return byKey[key]
	end
	local here = ContinentName(C_Map.GetBestMapForUnit("player"))
	if here then
		Bundle("zones:" .. here, here, "poi-town") -- your own continent first
	end
	for _, zone in ipairs(ns.Places()) do
		local continent = ContinentName(ns.MapByName(zone.name)) or "Other places"
		local part = Part(zone, "poi-town")
		if part then
			table.insert(Bundle("zones:" .. continent, continent, "poi-town").parts, part)
		end
	end
	for _, dungeon in ipairs(ns.Dungeons()) do
		local part = Part(dungeon, "Dungeon")
		if part then
			table.insert(dungeon.isRaid and Bundle("raids", "Raids", "Raid").parts or Bundle("dungeons", "Dungeons", "Dungeon").parts, part)
		end
	end
	for _, zone in ipairs(ns.OtherZones()) do
		local part = Part(zone, "questlog-questtypeicon-quest")
		if part then
			table.insert(Bundle("other", "Class, professions and events", "questlog-questtypeicon-quest").parts, part)
		end
	end
	local chains = Bundle("chains", "Quest chains", "questlog-questtypeicon-story", "chains")
	for _, chain in ipairs(ns.Chains()) do
		local progress = ns.ChainProgress(chain)
		table.insert(chains.parts, { name = chain.name, icon = "questlog-questtypeicon-story", done = progress.done, total = progress.total, item = chain })
	end
	local found = {}
	for _, bundle in ipairs(bundles) do
		bundle.done, bundle.total = 0, 0
		for _, part in ipairs(bundle.parts) do
			if bundle.unit == "chains" then -- a chain counts once it is finished
				bundle.done, bundle.total = bundle.done + (part.done == part.total and 1 or 0), bundle.total + 1
			else
				bundle.done, bundle.total = bundle.done + part.done, bundle.total + part.total
			end
		end
		if bundle.total > 0 then
			table.insert(found, bundle)
		end
	end
	return found
end

local function Chosen(bundles)
	local key = JournalCharDB and JournalCharDB.doneBundle
	for _, bundle in ipairs(bundles) do
		if bundle.key == key then
			return bundle
		end
	end
	return bundles[1]
end

local function BundleEntry(bundle, isChosen)
	return {
		icon = bundle.icon, name = bundle.name,
		right = Percent(bundle.done, bundle.total) .. "%",
		meter = { bundle.done, bundle.total },
		sub = ("%d of %d %s %s"):format(bundle.done, bundle.total, bundle.unit, bundle.unit == "chains" and "finished" or "done"),
		selected = isChosen,
		onClick = function()
			JournalCharDB.doneBundle = bundle.key
			PlaySound(SOUNDKIT.IG_ABILITY_PAGE_TURN)
			ns.ShowDone("")
		end,
	}
end

-- The quests the diary saw you hand in over the last two weeks, newest first.
local function AddLately(entries)
	local days, rows = ns.GoldDays(LATELY_DAYS), {}
	for index = #days, 1, -1 do
		local day = days[index]
		local quests = day.record and day.record.quests or {}
		for at = #quests, 1, -1 do
			local questID = quests[at]
			local title, level = ns.QuestTitle(questID)
			if title then -- one the game has not named yet comes in when it answers
				table.insert(rows, {
					texture = QUEST_ICON, name = title,
					sub = (index == #days and "Today" or ns.Date("%A %d %B", day.time)) .. ((level or 0) > 0 and (", level %d"):format(level) or ""),
					onClick = function()
						ns.OpenQuest(questID)
					end,
				})
			end
		end
	end
	if #rows > 0 then
		Add(entries, { heading = ("Finished lately (%d)"):format(#rows) })
		for _, row in ipairs(rows) do
			Add(entries, row)
		end
	end
end

local function LeftPage(bundles, chosen)
	local entries = { { title = "Done" } }
	-- Each quest once, by the zone it is filed under, as on the Journal page. The bundles below
	-- overlap (a dungeon's quests are also its zone's), so their sum would count some twice.
	local overall = ns.OverallProgress()
	local done, total = overall.done, overall.total
	Add(entries, { bar = done, max = total, label = ("%d of %d known quests done, %d%%"):format(done, total, Percent(done, total)) })
	Add(entries, { text = "Repeatable quests and quests another choice closed do not count. A dungeon's quests also count for the zone they belong to.", faded = true })
	Add(entries, { heading = "Completion" })
	for _, bundle in ipairs(bundles) do
		Add(entries, BundleEntry(bundle, bundle == chosen))
	end
	AddLately(entries)
	return entries
end

local function RightPage(bundle)
	local entries = { { title = bundle.name } }
	Add(entries, { text = ("%d%%, %d of %d %s %s. Click one to open its page."):format(Percent(bundle.done, bundle.total), bundle.done, bundle.total,
		bundle.unit, bundle.unit == "chains" and "finished" or "done"), faded = true })
	local parts = {}
	for _, part in ipairs(bundle.parts) do
		table.insert(parts, part)
	end
	table.sort(parts, function(a, b) -- furthest along first; the finished ones lead
		local pa, pb = a.done / a.total, b.done / b.total
		if pa ~= pb then
			return pa > pb
		end
		return a.name < b.name
	end)
	for _, part in ipairs(parts) do
		local entry = ns.ItemEntry(part.item) -- the book's own icon for it: a dungeon's picture, a class mark
		entry.name, entry.badge = part.name, part.done == part.total and "common-icon-checkmark" or nil
		entry.right = Percent(part.done, part.total) .. "%"
		entry.meter = { part.done, part.total }
		entry.sub = ("%d of %d %s"):format(part.done, part.total, (bundle.unit == "chains" and "step" or "quest") .. (part.total == 1 and "" or "s"))
		entry.dim = part.done == 0
		entry.onClick = function()
			ns.OpenItem(part.item)
		end
		Add(entries, entry)
	end
	return entries
end

-- The finished quests that match a search, by zone.
local function SearchPage(search)
	local entries = { { title = "Finished quests" } }
	local zone, count, heading = nil, 0, nil
	for _, quest in ipairs(ns.CollectCompleted()) do
		if ns.Matches(search, quest.title, quest.zone, tostring(quest.id)) then
			if quest.zone ~= zone then
				zone, count = quest.zone, 0
				heading = { heading = "" }
				Add(entries, heading)
			end
			count = count + 1
			heading.heading = ("%s (%d)"):format(zone, count)
			Add(entries, {
				texture = QUEST_ICON, name = quest.title, sub = ("Level %d"):format(quest.level),
				onClick = function()
					ns.OpenQuest(quest.id)
				end,
			})
		end
	end
	if #entries == 1 then
		Add(entries, { text = "Nothing matches your search.", faded = true })
	end
	return entries
end

function ns.ShowDone(search)
	JournalCharDB = JournalCharDB or {}
	local bundles = Bundles()
	local chosen = Chosen(bundles)
	flows[1]:Fill(LeftPage(bundles, chosen), "done")
	if search and search ~= "" then
		flows[2]:Fill(SearchPage(search), "done search " .. search)
	elseif chosen then
		flows[2]:Fill(RightPage(chosen), "done " .. chosen.key)
	else
		flows[2]:Fill({ { title = "Done" }, { text = "No finished quests yet.", faded = true } }, "done")
	end
end

function ns.CreateDone(body)
	local panel = CreateFrame("Frame", nil, body)
	panel:SetAllPoints()
	flows = { ns.CreateFlow(panel), ns.CreateFlow(panel) }
	panel.flows = flows
	function panel.Layout()
		flows[1]:Place("left", 1, 1, ns.ui.VIEWS_HEIGHT)
		flows[2]:Place("right", 1, 1)
	end
	return panel
end
