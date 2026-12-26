-- The Quests tab: find a zone, dungeon or chain, see its quests, and read one quest
-- with its map. Columns: finder, ledger, quest, map. A wide book shows all four. A normal
-- one shows finder and ledger to browse, or ledger and quest to read. My log needs no
-- finder there: the tabs along the top hold its zones, and a menu beside the filters opens any
-- zone or dungeon under All zones, to browse its quests.
local _, ns = ...

local MAX_TAB_WIDTH, MIN_TAB_WIDTH, TAB_GAP, TAB_PADDING = 190, 70, 3, 30
-- The tab strip: its first tab this far from the left; the arrow that slides it this far from the search box.
local TAB_LEFT, ARROW_SIZE, ARROW_RIGHT = 76, 24, 56
local CONTROLS_HEIGHT, ICON_SIZE, BACK_WIDTH = 34, 26, 92

local TabItems
-- By the key of the book's view.
local KINDS = {
	log = function()
		return (TabItems())
	end,
	zones = ns.Places,
	dungeons = ns.Dungeons,
	chains = ns.Chains,
	other = ns.OtherZones,
}

local panel
local kind = "log"
local isReading = true -- only matters for a normal book
local finder = { sort = "level", isReversed = false, onlyMyLevel = true, hideFinished = true }
local ledger = { filter = "all", sort = "status", isReversed = false, search = "" }
local opened = {} -- [kind] = the item last open there
local browsed -- a zone or dungeon from the zone menu, shown under All zones
local open -- the item open now
local willRead = false -- a link is about to open an item
local boss -- { dungeon, index }: a boss's page open in place of a quest
local leftBoss -- the boss page a quest was opened from: the right page's way back to it
local fromWhole -- the zone a quest of All zones was opened in: its way back to All zones
local wholeLog = { kind = "log", key = "*", name = "All zones", isWholeLog = true, quests = {}, notes = {}, low = 0, high = 0 }
local questID, isLinked -- the open quest, and whether a link led to it
local listed = {} -- quest IDs in the ledger
local logItems = {} -- [zone name] = item for log headers the guide does not know
local firstTab = 1
local search = ""
local Show, Layout

-- Items on the tab strip

local function LogItem(zone)
	local item = ns.GuideItem("dungeons", zone) or ns.ZoneByName(zone) or logItems[zone]
	if not item then
		item = { kind = "log", key = zone, name = zone, quests = {}, notes = {}, low = 0, high = 0 }
		logItems[zone] = item
	end
	if item.kind == "log" then
		local ids = ns.LogQuestsInZone(zone)
		for index, id in ipairs(ids) do
			local _, level = ns.QuestTitle(id)
			item.low = index == 1 and level or math.min(item.low, level)
			item.high = index == 1 and level or math.max(item.high, level)
		end
	end
	return item
end

-- Continents: which one a tab's zone or dungeon is on, and which one the player is on.
local continentOfZone -- [zone name] = continent name, from the game's own maps

local function ContinentOfMap(mapID)
	for _ = 1, 10 do
		local info = mapID and C_Map.GetMapInfo(mapID)
		if not info then
			return nil
		elseif info.mapType == Enum.UIMapType.Continent then
			return info.name
		end
		mapID = info.parentMapID
	end
end

local function ContinentOf(item)
	if item.isWholeLog then
		return nil
	elseif item.entrance then -- a dungeon: where its door is
		return ContinentOfMap(item.entrance.map)
	end
	if not continentOfZone then
		local found = {}
		for _, continent in ipairs(ns.Continents()) do
			for _, zone in ipairs(continent.zones) do
				found[zone.name] = continent.name
			end
		end
		continentOfZone = next(found) and found or nil -- the maps may not be ready yet: ask again later
		return found[item.name]
	end
	return continentOfZone[item.name]
end

local function PlayerContinent()
	return ContinentOfMap(C_Map.GetBestMapForUnit("player"))
end

-- All zones first, then the zone you are in, then the others by how many of your quests they
-- hold, most first, so a busy zone is never out of sight past the arrow. item.away: the
-- continent's name when it is not yours (quieter ink).
function TabItems()
	local items, seen, zones = {}, {}, {}
	local here = PlayerContinent()
	local mapID = C_Map.GetBestMapForUnit("player")
	local hereZone = mapID and ns.MapName(mapID)
	wholeLog.quests = ns.AllLogQuests()
	if #wholeLog.quests > 0 then
		seen[wholeLog] = true
		table.insert(items, wholeLog)
	end
	for order, zone in ipairs(ns.LogZones()) do
		local item = LogItem(zone)
		if item and not seen[item] then
			seen[item] = true
			local continent = ContinentOf(item)
			item.away = here and continent and continent ~= here and continent or nil
			table.insert(zones, { item = item, order = order, count = #ns.LogQuestsInZone(zone), isHere = item.name == hereZone })
		end
	end
	table.sort(zones, function(a, b)
		if a.isHere ~= b.isHere then
			return a.isHere
		elseif a.count ~= b.count then
			return a.count > b.count
		end
		return a.order < b.order -- the log's order
	end)
	for _, zone in ipairs(zones) do
		table.insert(items, zone.item)
	end
	return items, seen
end

-- The tab of the zone you are in, if your log has quests there; otherwise All zones.
local function HereTab()
	local items, seen = TabItems()
	local mapID = C_Map.GetBestMapForUnit("player")
	local zone = mapID and ns.MapName(mapID)
	for _, item in ipairs(items) do
		if zone and item.name == zone and not item.isWholeLog then
			return item
		end
	end
	return seen[wholeLog] and wholeLog or items[1]
end

-- The view that lists an item.
local function ViewOf(item)
	if item.kind == "zones" and (not item.isPlace or ns.IsDungeonName(item.name)) then
		return "other"
	end
	return item.kind
end

local function TabWidth(item)
	panel.measure:SetText(item.name)
	return math.max(MIN_TAB_WIDTH, math.min(MAX_TAB_WIDTH, math.ceil(panel.measure:GetStringWidth()) + TAB_PADDING))
end

-- How many tabs fit on the strip, counting from a tab.
local function TabsFrom(items, first)
	local used, count = 0, 0
	while items[first + count] do
		used = used + TabWidth(items[first + count]) + (count > 0 and TAB_GAP or 0)
		-- up to the right arrow, and a gap before it: a tab never runs under it
		if used > panel:GetWidth() - TAB_LEFT - ARROW_RIGHT - ns.ui.SEARCH_WIDTH - ARROW_SIZE - TAB_GAP then
			break
		end
		count = count + 1
	end
	return math.max(count, math.min(1, #items))
end

local function GetTab(index)
	local button = panel.Tabs and panel.Tabs[index]
	if not button then
		-- The template adds each button to panel.Tabs by itself.
		button = CreateFrame("Button", nil, panel, "PanelTopTabButtonTemplate")
		button:SetScript("OnClick", function(self)
			PlaySound(SOUNDKIT.IG_ABILITY_PAGE_TURN)
			opened.log, isLinked, browsed = self.item, false, nil
			Show()
		end)
		button:HookScript("OnEnter", function(self)
			if self.item and self.item.away then
				GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
				GameTooltip:SetText(self.item.name)
				GameTooltip:AddLine(("In %s, not the continent you are on."):format(self.item.away), 1, 1, 1, true)
				GameTooltip:Show()
			end
		end)
		button:HookScript("OnLeave", GameTooltip_Hide)
		if index == 1 then
			button:SetPoint("BOTTOMLEFT", panel, "TOPLEFT", TAB_LEFT, -56)
		else
			button:SetPoint("LEFT", panel.Tabs[index - 1], "RIGHT", TAB_GAP, 0)
		end
	end
	return button
end

local function HasTabs()
	return kind == "log" -- in the wide book too
end

local function ShowTabs(items)
	if not HasTabs() then
		items = {}
	end
	while firstTab > 1 and firstTab - 1 + TabsFrom(items, firstTab - 1) > #items do
		firstTab = firstTab - 1 -- leave no empty space at the end
	end
	local count = TabsFrom(items, firstTab)
	for index = 1, count do
		local button, item = GetTab(index), items[firstTab + index - 1]
		local width = TabWidth(item)
		button.item = item
		button:Show()
		button:SetText(item.name)
		panel.minTabWidth, panel.maxTabWidth = width, width -- read by the tab template
		PanelTemplates_TabResize(button, nil, nil, width, width)
		local isSelected = item == open or (browsed and item.isWholeLog)
		if isSelected then
			PanelTemplates_SelectTab(button)
		else
			PanelTemplates_DeselectTab(button)
		end
	end
	for index = count + 1, #(panel.Tabs or {}) do
		panel.Tabs[index]:Hide()
	end
	panel.tabsLeft:SetShown(firstTab > 1)
	panel.tabsRight:SetShown(firstTab + count - 1 < #items)
end

-- Slide the strip just far enough to show the open tab.
local function RevealOpenTab(items)
	for index, item in ipairs(items) do
		if item == open then
			firstTab = math.max(1, math.min(firstTab, index))
			while firstTab < index and firstTab + TabsFrom(items, firstTab) - 1 < index do
				firstTab = firstTab + 1
			end
		end
	end
end

-- Columns

-- The map and pin buttons: for the page shown, but not for a list of your log.
local function HasIcons()
	return open ~= nil and open.kind ~= "log"
end

local function IsShown(column)
	if ns.ui.IsWide() then
		return true
	elseif isReading then
		return column == "ledger" or column == "quest"
	end
	return column == "finder" or column == "ledger"
end

-- Returns the new sort key; choosing Reverse turns the order around.
local function PickSort(options, key)
	if key == "reverse" then
		options.isReversed = not options.isReversed
	else
		options.sort, options.isReversed = key, false
	end
	Show()
end

local function IsFinished(item)
	if item.kind ~= "chains" then
		return false
	end
	local progress = ns.ChainProgress(item)
	return progress.done == progress.total and not progress.isClosed
end

local function ItemMatches(item)
	if kind ~= "log" and finder.onlyMyLevel and not ns.IsForMyLevel(item) then
		return false
	elseif kind == "chains" and finder.hideFinished and IsFinished(item) then
		return false
	elseif search == "" or ns.Matches(search, item.name) then
		return true
	end
	for _, id in ipairs(item.quests) do
		if ns.Matches(search, (ns.QuestTitle(id)), tostring(id)) then
			return true
		end
	end
	return false
end

local function ShowFinder()
	local items, hidden, finished = {}, 0, 0
	for _, item in ipairs(KINDS[kind]()) do
		if ItemMatches(item) then
			table.insert(items, item)
		elseif kind == "chains" and finder.hideFinished and IsFinished(item) then -- left out as finished?
			finder.hideFinished = false
			finished = finished + (ItemMatches(item) and 1 or 0)
			finder.hideFinished = true
		elseif kind ~= "log" and finder.onlyMyLevel then -- left out by the level alone?
			finder.onlyMyLevel = false
			hidden = hidden + (ItemMatches(item) and 1 or 0)
			finder.onlyMyLevel = true
		end
	end
	local entries = ns.ItemList(items, finder, open)
	if #items == 0 and hidden == 0 and finished == 0 then
		entries = { { text = "Nothing found." } }
	elseif #items == 0 then
		entries = {}
	end
	if finished > 0 then
		table.insert(entries, {
			icon = "common-icon-checkmark",
			name = finished == 1 and "1 finished chain" or ("%d finished chains"):format(finished),
			sub = "Hide finished leaves them out: click to show them",
			onClick = function()
				finder.hideFinished = false
				panel.hideFinished:SetChecked(false)
				Show()
			end,
		})
	end
	if hidden > 0 then -- say so, rather than hide them without a word
		table.insert(entries, {
			icon = "communities-icon-searchmagnifyingglass",
			name = ("%d more for other levels"):format(hidden),
			sub = "For my level leaves them out: click to show everything",
			onClick = function()
				finder.onlyMyLevel = false
				panel.myLevel:SetChecked(false)
				Show()
			end,
		})
	end
	panel.finderSort:Fill(ns.ITEM_SORTS_BY, finder.sort, function(chosen)
		PickSort(finder, chosen.key)
	end, finder.isReversed)
	if not open then -- the first one listed
		for _, entry in ipairs(entries) do
			if entry.item and not open then
				open, opened[kind], entry.selected = entry.item, entry.item, true
			end
		end
	end
	panel.finder:Fill(entries, table.concat({ kind, finder.sort, tostring(finder.isReversed), search, tostring(finder.onlyMyLevel), tostring(finder.hideFinished) }, "/"))
end

local function AddAll(entries, more)
	for _, entry in ipairs(more) do
		table.insert(entries, entry)
	end
end

-- A search looks through every tab.
local function LedgerEntries(items)
	ledger.search = kind == "log" and search or ""
	if ledger.search == "" or browsed then -- a browsed zone is searched on its own
		local entries = ns.ItemHeader(open, ns.ui.IsWide()) -- the wide book has its map column
		if open.kind == "dungeons" and #open.quests == 0 then -- a raid with no quests: its page is getting in and bosses
			return entries, {}
		end
		local rows, ids = ns.Ledger(open, ledger)
		AddAll(entries, rows)
		AddAll(entries, ns.ItemFooter(open))
		return entries, ids
	end
	local entries, ids, seen = {}, {}, {}
	for _, item in ipairs(items) do
		local rows, found = {}, {}
		if not item.isWholeLog then
			rows, found = ns.Ledger(item, ledger)
		end
		local isFirst = true
		for _, row in ipairs(rows) do
			if row.questID and not seen[row.questID] then
				seen[row.questID] = true
				if isFirst then
					table.insert(entries, { heading = item.name })
					isFirst = false
				end
				table.insert(entries, row)
			end
		end
		AddAll(ids, found)
	end
	if #entries == 0 then
		entries[1] = { text = "No quests match your search." }
	end
	return entries, ids
end

local function IndexOf(id)
	for index, listedID in ipairs(listed) do
		if listedID == id then
			return index
		end
	end
end

local function ShowLedger(items)
	ledger.selectedID = questID
	local entries
	entries, listed = LedgerEntries(items)
	if not isLinked and not IndexOf(questID) then
		-- A dungeon in the wide book opens on itself: its entrance on the map, no quest picked.
		local isOwnPage = open.kind == "dungeons" and ns.ui.IsWide()
		questID = not isOwnPage and listed[1] or nil
	end
	for _, entry in ipairs(entries) do
		if entry.questID then
			entry.selected = entry.questID == questID
		end
	end
	panel.filters:Fill(ns.QuestFilters(), ns.ShownQuestFilter(ledger.filter), function(chosen)
		ledger.filter, isLinked = chosen.key, false
		Show()
	end)
	panel.ledgerSort:Fill(ns.QUEST_SORTS_BY, ledger.sort, function(chosen)
		PickSort(ledger, chosen.key)
	end, ledger.isReversed)
	panel.ledger:Fill(entries, table.concat({ open.kind, open.key, ns.ShownQuestFilter(ledger.filter), ledger.sort, tostring(ledger.isReversed), ledger.search }, "/"))
	panel.plan:SetShown(open.kind ~= "log")
	panel.plan:SetPinned(open.kind ~= "log" and ns.IsPlanned(open))
	panel.map:SetShown(open.kind ~= "log")
end

local function ShowMapColumn()
	local entries, spots = {}, {}
	if questID then
		if not panel.preview:ShowQuest(questID) then
			panel.preview:Hide()
		end
		entries, spots = ns.RouteEntries(questID)
		AddAll(entries, ns.TrailEntries(questID))
	elseif open and open.kind == "dungeons" then -- no quest picked: where the dungeon is
		spots = ns.DungeonSpots(open)
		if not panel.preview:ShowSpots("entrance/" .. open.name, "", spots) then
			panel.preview:Hide()
		end
	else
		panel.preview:Hide()
	end
	panel.trail:Fill(panel.preview:LinkRows(entries, ShowMapColumn, spots), questID)
end

local function SetColumnShown(column, parts)
	for _, part in ipairs(parts) do
		part:SetShown(column)
	end
end

-- The zone menu: your log, the zone you are in, then every zone with quests by continent, and dungeons.
-- A zone with quests in your log goes to its tab; another is shown under All zones.
local function Browse(item)
	local _, hasTab = TabItems()
	isLinked = false
	if item == nil then
		browsed, opened.log = nil, wholeLog
	elseif hasTab[item] then
		browsed, opened.log = nil, item
	else
		browsed = item
	end
	Show()
end

-- What the zone menu shows: the zone browsed, or the tab's.
local function ShownZone()
	if browsed then
		return browsed
	end
	local item = opened.log
	return item and not item.isWholeLog and item or nil
end

local function ZoneMenu(root)
	local function Radio(menu, text, item)
		menu:CreateRadio(text, function()
			return ShownZone() == item
		end, function()
			Browse(item)
		end)
	end
	root:CreateTitle("Show the quests of")
	Radio(root, "All zones", nil)
	local here = C_Map.GetBestMapForUnit("player")
	local zone = here and ns.ZoneByName(ns.MapName(here))
	if zone then
		Radio(root, "Your zone: " .. zone.name, zone)
	end
	root:CreateDivider()
	for _, continent in ipairs(ns.Continents()) do
		local zones = {}
		for _, child in ipairs(continent.zones) do
			table.insert(zones, ns.ZoneByName(child.name)) -- only zones with quests
		end
		if #zones > 0 then
			local menu = root:CreateButton(continent.name)
			for _, item in ipairs(zones) do
				Radio(menu, item.name, item)
			end
		end
	end
	local dungeons = {}
	for _, item in ipairs(ns.Dungeons()) do
		table.insert(dungeons, item)
	end
	table.sort(dungeons, function(a, b)
		if a.low ~= b.low then
			return a.low < b.low
		end
		return a.name < b.name
	end)
	if #dungeons > 0 then
		local menu = root:CreateButton("Dungeons & raids")
		for _, item in ipairs(dungeons) do
			Radio(menu, ("%s (%d-%d)"):format(item.name, item.low, item.high), item)
		end
	end
end

function Show()
	local items, seen = TabItems()
	open = opened[kind]
	if kind == "log" and browsed then
		open = browsed
	elseif kind == "log" and not seen[open] then
		open = items[1]
		opened.log = open
	elseif kind == "zones" and not open then -- the zone you are in
		local mapID = C_Map.GetBestMapForUnit("player")
		local zone = mapID and ns.ZoneByName(ns.MapName(mapID))
		open = zone and ViewOf(zone) == kind and zone or nil
	end
	local isWide = ns.ui.IsWide()
	RevealOpenTab(items)
	ShowTabs(items)
	SetColumnShown(IsShown("finder"), { panel.finderSort, panel.finder.scroll })
	SetColumnShown(IsShown("finder") and kind ~= "log", { panel.myLevel, panel.myLevel.label })
	SetColumnShown(IsShown("finder") and kind == "chains", { panel.hideFinished, panel.hideFinished.label })
	if IsShown("finder") or not open then
		ShowFinder()
	end
	if panel.hasIcons ~= HasIcons() then -- after the finder, which may choose the first item of a tab
		Layout() -- a zone's page brings the map and pin buttons: room is made for them
	end
	local hasItem = open ~= nil
	SetColumnShown(hasItem and IsShown("ledger"), { panel.plan, panel.map, panel.filters, panel.ledgerSort, panel.ledger.scroll })
	panel.zoneMenu:SetShown(kind == "log" and IsShown("ledger"))
	panel.zoneMenu:OverrideText(ShownZone() and ShownZone().name or "All zones")
	panel.list:SetShown(hasItem and isReading and not isWide and kind ~= "log")
	SetColumnShown(hasItem and isWide, { panel.trail.scroll })
	panel.preview:SetShown(hasItem and isWide)
	panel.empty:SetText(not hasItem and kind == "log" and "Your quest log is empty." or "")
	panel.empty:SetShown(not hasItem and isReading and not isWide)
	if hasItem then
		ShowLedger(items)
	else
		questID, listed = nil, {}
	end
	if boss and boss.dungeon ~= open then
		boss = nil -- another item: its boss page closes
	end
	if leftBoss and leftBoss.dungeon ~= open then
		leftBoss = nil
	end
	if fromWhole and (kind ~= "log" or fromWhole ~= open) then
		fromWhole = nil -- another zone or tab: the way back is gone
	end
	local showsBoss = boss ~= nil and IsShown("quest")
	-- The right page's way back from a quest to what it showed before: the boss page it was opened
	-- from, or (a normal book) the item's own page. Not in your log, which has no page of its own.
	local backTo = leftBoss and open.name or fromWhole and wholeLog.name
		or kind ~= "log" and isReading and not isWide and open.name
	local canGoBack = hasItem and not showsBoss and IsShown("quest") and questID ~= nil and backTo
	panel.bossBack:SetShown(canGoBack and true or false)
	if canGoBack then -- as wide as the name (Un'Goro Crater), clear of the page count on the right
		panel.bossBack:SetText("< " .. backTo)
		local label, widest = panel.bossBack:GetFontString(), math.floor(panel.sheet:GetWidth() * 0.55)
		label:SetWidth(0)
		local width = math.max(BACK_WIDTH, math.min(widest, math.ceil(label:GetStringWidth()) + 28))
		panel.bossBack:SetWidth(width)
		label:SetWidth(width - 20)
		label:SetWordWrap(false)
	end
	ns.FillQuestSheet(panel.sheet, IsShown("quest") and not showsBoss and questID or nil, isWide)
	panel.bossPage.scroll:SetShown(showsBoss)
	if showsBoss then
		panel.bossPage:Fill(ns.BossPage(boss.dungeon, boss.index), "boss/" .. boss.dungeon.name .. "/" .. boss.index)
	end
	if hasItem and isWide then
		ShowMapColumn()
	end
	local index, count, word = IndexOf(questID), #listed, "Quest"
	if showsBoss then -- the arrows turn between the bosses
		index, count, word = boss.index, #ns.InstanceBosses(boss.dungeon), "Boss"
	end
	local hasPager = IsShown("quest") and index ~= nil
	panel.pageText:SetText(hasPager and ("%s %d / %d"):format(word, index, count) or "")
	panel.prev:SetShown(hasPager)
	panel.next:SetShown(hasPager)
	panel.prev:SetEnabled(hasPager and index > 1)
	panel.next:SetEnabled(hasPager and index < count)
end

local function TurnPage(step)
	if boss then
		local count = #ns.InstanceBosses(boss.dungeon)
		if boss.index + step >= 1 and boss.index + step <= count then
			PlaySound(SOUNDKIT.IG_ABILITY_PAGE_TURN)
			boss.index = boss.index + step
			Show()
		end
		return
	end
	local index = IndexOf(questID)
	if index and listed[index + step] then
		PlaySound(SOUNDKIT.IG_ABILITY_PAGE_TURN)
		questID, isLinked = listed[index + step], false
		Show()
	end
end

-- Called by the book

function ns.ShowWorkspace(newSearch)
	if newSearch ~= search then
		search = newSearch
		isLinked = isLinked and search == ""
	end
	Show()
end

-- Called when the player picks one of the book's views.
-- My log was just opened: show where you are, unless a link is taking you to a quest.
local function Arrive()
	if not willRead then
		opened.log, browsed, isLinked = HereTab(), nil, false
	end
end

-- The book opens on My log.
function ns.WorkspaceOpened()
	if kind == "log" then
		Arrive()
	end
end

-- isArriving: the view was just picked from another one, not picked again.
function ns.SetWorkspaceView(newKind, isArriving)
	if newKind == "log" and isArriving then
		Arrive()
	end
	kind, isReading, willRead = newKind, newKind == "log" or willRead, false
	for _, view in ipairs(ns.QUEST_VIEWS) do
		if view.key == kind then
			panel.list:SetText("< " .. view.title)
		end
	end
	Layout()
end

local function Read(newReading)
	isReading = newReading
	Layout()
	Show()
end

-- Is the book open with this quest on its page? (A second click on the tracker closes it.)
function ns.ShowsQuest(id)
	return panel ~= nil and panel:IsShown() and JournalFrame and JournalFrame:IsShown()
		and questID == id and boss == nil and IsShown("quest")
end

-- Opens a quest from anywhere: under the open item when it is listed there.
function ns.OpenQuest(id)
	-- A quest picked under All zones opens in its own zone, with a way back to All zones.
	local logQuest = ns.LogQuest(id)
	if logQuest and kind == "log" and open and open.isWholeLog and not browsed and panel and panel:IsVisible() then
		local zone = LogItem(logQuest.zone)
		opened.log, fromWhole, leftBoss = zone, zone, nil
		questID, isLinked, boss = id, true, nil
		Read(true)
		return
	end
	local isHere = open and panel and panel:IsVisible() and IndexOf(id) -- IsVisible: in an open book
	leftBoss = isHere and boss or leftBoss
	questID, isLinked, boss = id, true, nil
	if not isHere then
		local quest, info = ns.LogQuest(id), ns.QUEST_INFO[id]
		local zone = not quest and info and ns.QuestZoneName(id)
		local item = quest and LogItem(quest.zone) or (zone and (ns.GuideItem("dungeons", zone) or ns.ZoneByName(zone)))
		local view = item and not quest and ViewOf(item) or "log"
		if view == "log" then
			browsed = nil -- a quest in your log opens under its own tab
		end
		if item then
			opened[view] = item
		end
		if not (panel and panel:IsVisible()) or view ~= kind then
			willRead = true
			ns.OpenTab(view)
			return
		end
	end
	Read(true)
end

-- Opens a zone, dungeon or chain. The finder stays in view when it is used.
function ns.OpenItem(item)
	local view = ViewOf(item)
	if view == "log" then
		browsed = nil -- the item asked for, not the zone browsed before
	end
	opened[view], isLinked = item, false
	if item.kind == "dungeons" then
		-- A dungeon opens as a boss does: its page on the left, its first boss on the right.
		questID = nil
		boss = #ns.InstanceBosses(item) > 0 and { dungeon = item, index = 1 } or nil
	end
	if panel and panel:IsShown() and view == kind then
		if item.kind == "dungeons" then
			PlaySound(SOUNDKIT.IG_ABILITY_PAGE_TURN)
			Read(true)
		else
			Show()
		end
	else
		willRead = true
		ns.OpenTab(view)
	end
end

-- A boss's page, in the book: on the right of the dungeon it is in. index: its place there.
function ns.OpenBoss(dungeon, index)
	opened.dungeons, boss, questID, isLinked = dungeon, { dungeon = dungeon, index = index }, nil, false
	if panel and panel:IsShown() and kind == "dungeons" then
		PlaySound(SOUNDKIT.IG_ABILITY_PAGE_TURN)
		Read(true)
	else
		willRead = true
		ns.OpenTab("dungeons")
	end
end

-- Back to the dungeon's own page.
function ns.CloseBoss()
	boss = nil
	PlaySound(SOUNDKIT.IG_ABILITY_PAGE_TURN)
	if ns.ui.IsWide() then
		Show()
	else
		Read(false)
	end
end

function Layout()
	local ui = ns.ui
	local isWide = ui.IsWide()
	local count = isWide and 2 or 1
	local width = ui.PlaceColumn(panel.finderSort, "left", 1, count, ui.VIEWS_HEIGHT)
	panel.finderSort:SetSize(math.floor(width * 0.5), 24)
	panel.myLevel:ClearAllPoints()
	panel.myLevel:SetPoint("LEFT", panel.finderSort, "RIGHT", 10, 0)
	panel.hideFinished:ClearAllPoints()
	panel.hideFinished:SetPoint("LEFT", panel.myLevel.label, "RIGHT", 12, 0)
	panel.finder:Place("left", 1, count, ui.VIEWS_HEIGHT + CONTROLS_HEIGHT)

	-- One line above the ledger: the way back, what to show in which order, map and pin.
	local side, top = "left", 0
	if not isWide and isReading then
		top = ui.VIEWS_HEIGHT -- the book's views are above it
	elseif not isWide then
		side = "right"
	end
	width = ui.PlaceColumn(panel.controls, side, count, count, top)
	panel.controls:SetHeight(24)
	local back = not isWide and isReading and kind ~= "log" and BACK_WIDTH + 6 or 0
	local menus = kind == "log" and 3 or 2 -- My log has the zone menu first
	panel.hasIcons = HasIcons()
	local icons = panel.hasIcons and ICON_SIZE * 2 or 0
	local menu = math.floor((width - back - icons - 6 * menus) / menus)
	panel.zoneMenu:SetSize(menu, 24)
	panel.zoneMenu:ClearAllPoints()
	panel.zoneMenu:SetPoint("LEFT", panel.controls, "LEFT", back, 0)
	panel.filters:SetSize(menu, 24)
	panel.filters:ClearAllPoints()
	if kind == "log" then
		panel.filters:SetPoint("LEFT", panel.zoneMenu, "RIGHT", 6, 0)
	else
		panel.filters:SetPoint("LEFT", panel.controls, "LEFT", back, 0)
	end
	panel.ledgerSort:SetSize(menu, 24)
	panel.ledgerSort:SetPoint("LEFT", panel.filters, "RIGHT", 6, 0)
	panel.ledger:Place(side, count, count, top + CONTROLS_HEIGHT)
	panel.empty:ClearAllPoints()
	panel.empty:SetPoint("TOPLEFT", panel.controls, "BOTTOMLEFT", 2, -12)
	panel.empty:SetWidth(width - 4)

	local height
	width, height = ui.PlaceColumn(panel.sheet, "right", 1, isWide and 2 or 1)
	panel.sheet:Resize(width, height)
	panel.bossPage:Place("right", 1, isWide and 2 or 1, 0) -- where the quest sheet is
	if isWide then
		width = ui.PlaceColumn(panel.preview, "right", 2, 2)
		local mapHeight = ns.PreviewHeight(width)
		panel.preview:Resize(width, mapHeight)
		panel.trail:Place("right", 2, 2, mapHeight + 8)
	end
end

-- The finder's and ledger's choices are kept for this character between sessions.
local function KeepChoices()
	JournalCharDB = JournalCharDB or {}
	local kept = JournalCharDB.questLists or {}
	JournalCharDB.questLists = kept
	for key, defaults in pairs({ finder = finder, ledger = ledger }) do
		kept[key] = kept[key] or {}
		for field, value in pairs(defaults) do
			if kept[key][field] == nil then
				kept[key][field] = value
			end
		end
	end
	finder, ledger = kept.finder, kept.ledger
	ledger.search, ledger.selectedID = "", nil -- these belong to the moment
end

function ns.CreateWorkspace(body)
	KeepChoices()
	local ui = ns.ui
	panel = CreateFrame("Frame", nil, body)
	panel:SetAllPoints()
	panel.Layout = Layout
	panel.finderSort, panel.finder = ui.CreateMenu(panel), ns.CreateFlow(panel)
	panel.myLevel = ui.AddCheck(panel, "For my level", function(isChecked)
		finder.onlyMyLevel = isChecked
		Show()
	end)
	panel.myLevel:SetChecked(finder.onlyMyLevel)
	panel.hideFinished = ui.AddCheck(panel, "Hide finished", function(isChecked)
		finder.hideFinished = isChecked
		Show()
	end)
	panel.hideFinished:SetChecked(finder.hideFinished)

	panel.controls = CreateFrame("Frame", nil, panel)
	panel.list = ui.CreateButton(panel, "", function()
		PlaySound(SOUNDKIT.IG_ABILITY_PAGE_TURN)
		Read(false)
	end)
	panel.list:SetSize(BACK_WIDTH, 24)
	panel.list:SetPoint("LEFT", panel.controls)
	panel.plan = ui.CreatePinButton(panel, function()
		ns.TogglePlan(open)
		Show()
	end)
	panel.plan:SetPoint("RIGHT", panel.controls)
	panel.map = ui.CreateIconButton(panel, "Waypoint-MapPin-Untracked", "Show on the map", function()
		-- The game's map, the page stays open: its quests to pick up, and a dungeon's entrance.
		local first = open.entrance or (open.quests and open.quests[1] and ns.QuestPlaces(open.quests[1])[1])
		ns.ShowOnGameMap(open.kind == "zones" and ns.MapByName(open.name) or first and first.map, { item = open })
	end)
	panel.map:SetPoint("RIGHT", panel.plan, "LEFT", -2, 0)
	panel.filters, panel.ledgerSort, panel.ledger = ui.CreateMenu(panel), ui.CreateMenu(panel), ns.CreateFlow(panel)
	panel.zoneMenu = CreateFrame("DropdownButton", nil, panel, "WowStyle1DropdownTemplate")
	if panel.zoneMenu.Text then
		panel.zoneMenu.Text:SetFontObject(ns.Font("GameFontHighlightSmall"))
	end
	panel.zoneMenu:SetupMenu(function(_, root)
		ZoneMenu(root)
	end)
	panel.empty = ui.AddText(panel, ns.Font("GameFontNormalLarge"))
	panel.empty:SetWordWrap(true)

	panel.sheet = ns.CreateQuestSheet(panel)
	panel.bossPage = ns.CreateFlow(panel)
	-- From a quest back to the page it was opened from.
	panel.bossBack = ui.CreateButton(panel, "", function()
		PlaySound(SOUNDKIT.IG_ABILITY_PAGE_TURN)
		if leftBoss then
			boss, leftBoss = leftBoss, nil
			Show()
		elseif fromWhole then
			opened.log, fromWhole = wholeLog, nil -- All zones again, the quest still picked there
			Show()
		else
			Read(false) -- the item's page back on the right, its list on the left
		end
	end)
	panel.bossBack:SetSize(BACK_WIDTH, 22)
	panel.bossBack:Hide()
	panel.preview, panel.trail = ns.CreatePreview(panel, ShowMapColumn), ns.CreateFlow(panel)

	panel.measure = ui.AddText(panel, "GameFontNormalSmall") -- the tabs are the game's, in its own font
	panel.measure:Hide()
	local function AddSlider(direction, step, ...)
		local button = ui.CreatePageButton(panel, direction, function()
			firstTab = firstTab + step
			ShowTabs((TabItems()))
		end)
		button:SetSize(ARROW_SIZE, ARROW_SIZE)
		button:SetPoint(...)
		return button
	end
	panel.tabsLeft = AddSlider("Prev", -1, "BOTTOMLEFT", body, "TOPLEFT", 50, -54)
	panel.tabsRight = AddSlider("Next", 1, "BOTTOMRIGHT", body, "TOPRIGHT", -ARROW_RIGHT - ui.SEARCH_WIDTH, -54)
	ui.AddPager(panel, TurnPage)
	panel.bossBack:SetPoint("LEFT", panel.sheet, "LEFT") -- on the arrows' row, at the page's left
	panel.bossBack:SetPoint("TOP", panel.prev, "TOP", 0, -1)
	return panel
end
