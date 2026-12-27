-- A two-page tome in the style of the Forever spellbook.
local _, ns = ...

local MIN_WIDTH, MIN_HEIGHT = 900, 950 -- small enough for a 768 high screen at 0.8 scale
local TABS_HEIGHT = 34 -- the tabs hang below the book
-- Space around the two pages inside the book
local OUTER_LEFT, SPINE_LEFT, SPINE_RIGHT, OUTER_RIGHT = 48, 36, 36, 48 -- the art is symmetric about the spine; scroll bars hang in these margins
local PAGE_TOP, PAGE_BOTTOM = 64, 73
local COLUMN_GAP = 20
local WIDE_PAGE = 820 -- pages from this width hold two columns
local EDGE_PART, EDGE_WIDTH, EDGE_HEIGHT = 0.2, 111, 119 -- the borders of the page art keep their shape
local ROW_HEIGHT, MIN_ROW_WIDTH = 62, 400
local BACKPLATE_ALPHA = 0.33
local SEARCH_WIDTH = 210 -- the search box in the top right corner
local VIEWS_HEIGHT = 28 -- the row of views on top of the left page

local INK = { 0.20, 0.12, 0.05 }
local FADED_INK = { 0.29, 0.19, 0.09 } -- quieter than the ink, still easy to read on the paper

local book, exporter
local pageWidth, pageHeight = 0, 0
local rows, rowsPerColumn, rowsPerPage, rowsPerSpread = {}, 1, 1, 2
local data, stories, completed
local searches = {} -- [view key] = lower case search text
local view, spread -- the open view, see TABS; the open pages of a list
local format = "text"
local exportKind = "report" -- or "completed"

-- Dark ink on parchment: standard fonts without their drop shadow.
local function AddText(parent, font, color)
	local text = parent:CreateFontString(nil, "ARTWORK", font)
	text:SetTextColor(unpack(color or INK))
	text:SetShadowColor(0, 0, 0, 0)
	text:SetJustifyH("LEFT")
	return text
end

-- Entries shown on the item tabs: { header = text } or { icon, name, sub, item or quest }.

-- What a row says about an item: its quest, or else what it is worth, so an unknown
-- leftover is not just a number.
local function ItemLine(item, note)
	if note then
		return note
	end
	local lore = ns.Lore("item", item.id)
	local worth = lore and lore.price and lore.price > 0 and ("Sells to a vendor for %s. "):format(ns.Money(lore.price)) or ""
	return ("%sClick to read about it"):format(worth)
end

local function ItemEntries(wantedStatus)
	local entries = {}
	for _, group in ipairs(ns.ITEM_GROUPS) do
		local items = wantedStatus[group.status] and ns.ItemsWithStatus(data, group.status) or {}
		if #items > 0 then
			table.insert(entries, { header = group.title })
		end
		for _, item in ipairs(items) do
			local note = ns.ItemNote(item, group, true)
			table.insert(entries, {
				icon = C_Item.GetItemIconByID(item.id),
				name = item.count > 1 and ("%s x%d"):format(item.name, item.count) or item.name,
				sub = ItemLine(item, note),
				item = item,
			})
		end
	end
	return entries
end

-- The tabs below the book. A tab with several views has a row of buttons for them.
local TABS = {
	{
		title = "Journal",
		views = {
			{ key = "journal", title = "Today", panel = "journal", export = "report" },
			{ key = "diary", title = "Diary", panel = "diary" },
			{ key = "training", title = "Training", panel = "training" },
			{ key = "deaths", title = "Deaths", panel = "deaths" },
		},
	},
	{
		title = "Quests",
		views = {
			{ key = "log", title = "My log", panel = "workspace" },
			{ key = "zones", title = "Zones", panel = "workspace" },
			{ key = "dungeons", title = "Instances", panel = "workspace" }, -- dungeons and raids: the game's own word for both
			{ key = "chains", title = "Chains", panel = "workspace" },
			{ key = "other", title = "Other", panel = "workspace" },
			{ key = "completed", title = "Done", panel = "done", export = "completed" },
		},
	},
	{ title = "World", views = { { key = "map", title = "World", panel = "map" } } },
	{ title = "Professions", views = { { key = "professions", title = "Professions", panel = "crafts" } } },
	{ title = "Lookup", views = { { key = "lookup", title = "Lookup", panel = "lookup" } } },
	{
		title = "Satchel",
		views = {
			{ key = "stock", title = "Items", panel = "satchel" },
			{
				key = "items",
				title = "Quest items",
				panel = "list",
				entries = function()
					return ItemEntries({ active = true, starter = true, upcoming = true })
				end,
				empty = "No items for current or future quests in your bags.",
			},
			{
				key = "leftovers",
				title = "Leftovers",
				panel = "list",
				entries = function()
					return ItemEntries({ leftover = true, unknown = true })
				end,
				empty = "No leftover quest items. Your bags are tidy.",
			},
			{ key = "gold", title = "Gold", panel = "gold" },
		},
	},
	{ title = "Services", views = { { key = "services", title = "Services", panel = "services" } } },
}
ns.QUEST_VIEWS = TABS[2].views
local PANELS = { "journal", "diary", "workspace", "map", "crafts", "lookup", "list", "gold", "training", "deaths", "satchel", "services", "done" }
local VIEWS = {} -- by key
for index, tab in ipairs(TABS) do
	tab.view = tab.views[1] -- the view it opens on: the last one used
	for _, info in ipairs(tab.views) do
		info.tab = index
		VIEWS[info.key] = info
	end
end
VIEWS.instances = VIEWS.dungeons -- its old name, for /journal instances
-- Other names for "/journal <name>"
VIEWS.quests, VIEWS.planner, VIEWS.done, VIEWS.satchel, VIEWS.today = VIEWS.log, VIEWS.zones, VIEWS.completed, VIEWS.items, VIEWS.journal
view, spread = VIEWS.journal, 1

-- A header never sits alone at the bottom of a column.
local function Paginate(entries)
	local slots = {}
	for _, entry in ipairs(entries) do
		if entry.header and #slots % rowsPerColumn == rowsPerColumn - 1 then
			table.insert(slots, false)
		end
		table.insert(slots, entry)
	end
	return slots
end

local function ShowRowTooltip(row)
	local entry = row.entry
	if not entry or entry.header then
		return
	end
	ns.ItemTooltipOwner(row)
	row.backplate:SetAlpha(1)
	if entry.item then
		GameTooltip:SetItemByID(entry.item.id)
		GameTooltip:AddLine("Click to look it up", 0.5, 0.8, 1)
		if ns.CanDelete(entry.item) then
			GameTooltip:AddLine("Shift-click to delete", 1, 0.3, 0.3)
		end
	else
		GameTooltip:SetText(entry.name)
		GameTooltip:AddLine(entry.quest.zone, 1, 1, 1)
		GameTooltip:AddLine("Click to read it again", 0.5, 0.8, 1)
	end
	GameTooltip:Show()
end

local function HideRowTooltip(row)
	row.backplate:SetAlpha(BACKPLATE_ALPHA)
	GameTooltip:Hide()
end

local function ClickRow(row, button)
	local entry = row.entry
	if button ~= "LeftButton" or not entry or entry.header or not row:IsMouseOver() then
		return
	elseif entry.quest then
		ns.OpenQuest(entry.quest.id)
	elseif ns.PreviewItem(entry.item.id) then -- ctrl-click: try it on
		return
	elseif not IsShiftKeyDown() then
		ns.LookUpItem(entry.item.id, entry.item.name)
	elseif ns.CanDelete(entry.item) then
		ns.ConfirmDelete(entry.item)
	end
end

local function CreateRow(parent)
	local row = CreateFrame("Frame", nil, parent)
	row:EnableMouse(true)
	row:SetScript("OnEnter", ShowRowTooltip)
	row:SetScript("OnLeave", HideRowTooltip)
	row:SetScript("OnMouseUp", ClickRow)

	row.backplate = row:CreateTexture(nil, "BACKGROUND")
	row.backplate:SetAtlas("spellbook-item-backplate")
	row.backplate:SetPoint("TOPLEFT", 18, -4)
	row.backplate:SetPoint("BOTTOMRIGHT", 0, 4)
	row.backplate:SetAlpha(BACKPLATE_ALPHA)

	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(33, 33)
	row.icon:SetPoint("LEFT", 5, 1)
	row.border = row:CreateTexture(nil, "OVERLAY")
	row.border:SetAtlas("spellbook-item-iconframe")
	row.border:SetSize(42, 40)
	-- The frame's square window sits up and right of the art's middle (its scrollwork hangs
	-- off the left and bottom), so the art is offset to put that window on the icon.
	row.border:SetPoint("CENTER", row.icon, "CENTER", -3, -2)

	row.name = AddText(row, ns.Font("GameFontNormalLarge"))
	row.name:SetPoint("TOPLEFT", 50, -6)
	row.name:SetPoint("RIGHT", -4, 0)
	row.name:SetWordWrap(false)
	row.sub = AddText(row, ns.Font("GameFontHighlightSmall"), FADED_INK)
	row.sub:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -3)
	row.sub:SetPoint("RIGHT", -4, 0)
	row.sub:SetMaxLines(2)

	row.header = AddText(row, ns.Font("GameFontNormalLarge"))
	row.header:SetPoint("BOTTOMLEFT", 2, 16)
	row.header:SetPoint("RIGHT", -4, 0)
	row.header:SetWordWrap(false)
	row.divider = row:CreateTexture(nil, "ARTWORK")
	row.divider:SetAtlas("spellbook-divider")
	row.divider:SetPoint("BOTTOMLEFT", 0, 6)
	row.divider:SetPoint("BOTTOMRIGHT", 0, 6)
	row.divider:SetHeight(7)
	return row
end

local function FillRow(row, entry)
	row.entry = entry
	row:SetShown(entry and true or false)
	if not entry then
		return
	end
	local isHeader = entry.header ~= nil
	row.header:SetShown(isHeader)
	row.divider:SetShown(isHeader)
	for _, part in ipairs({ row.backplate, row.icon, row.border, row.name, row.sub }) do
		part:SetShown(not isHeader)
	end
	if isHeader then
		row.header:SetText(entry.header)
	else
		row.icon:SetTexture(entry.icon)
		if entry.item then -- an item icon has its own square edge; the frame is its border
			row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
		else
			row.icon:SetTexCoord(0, 1, 0, 1)
		end
		row.name:SetText(entry.name)
		row.sub:SetText(entry.sub)
	end
end

local SelectView

local function ShowList()
	local slots = Paginate(view.entries())
	local spreads = math.max(1, math.ceil(#slots / rowsPerSpread))
	spread = math.min(spread, spreads)
	for index, row in ipairs(rows) do
		FillRow(row, index <= rowsPerSpread and slots[(spread - 1) * rowsPerSpread + index] or nil)
	end
	book.empty:SetText(#slots == 0 and view.empty or "")
	book.list.pageText:SetFormattedText("Page %d / %d", spread, spreads)
	book.list.prev:SetEnabled(spread > 1)
	book.list.next:SetEnabled(spread < spreads)
	for _, part in ipairs({ book.list.pageText, book.list.prev, book.list.next }) do
		part:SetShown(spreads > 1) -- no pager when everything fits
	end
end

local function SelectExport()
	exporter.editBox:SetFocus()
	exporter.editBox:HighlightText()
end

local function ShowExport()
	exporter.textButton:SetEnabled(format ~= "text")
	exporter.codeButton:SetEnabled(format ~= "code")
	local isCompleted = exportKind == "completed"
	if isCompleted then
		completed = completed or ns.CollectCompleted() -- only the export uses it
	end
	exporter:SetTitle(isCompleted and "Export finished quests" or "Export report")
	local output
	if format == "code" then
		output = ns.ToCode(isCompleted and { v = 1, completed = completed } or data)
	else
		output = isCompleted and ns.CompletedToText(completed) or ns.ToText(data)
	end
	if output ~= exporter.output then -- keep the selection when nothing changed
		exporter.output = output
		exporter.editBox:SetText(output)
		exporter.editBox:SetCursorPosition(0)
		exporter.scroll:SetVerticalScroll(0)
	end
end

local function ShowTab()
	local search = view.panel == "lookup" and searches[view.key] or ""
	for _, name in ipairs(PANELS) do
		book[name]:SetShown(name == view.panel)
	end
	local views = TABS[view.tab].views
	book.views:SetShown(#views > 1)
	book.views:Fill(views, view.key, function(chosen)
		PlaySound(SOUNDKIT.IG_ABILITY_PAGE_TURN)
		SelectView(chosen)
	end)
	if view.panel == "journal" then
		ns.ShowJournal(data, search)
	elseif view.panel == "diary" then
		ns.ShowDiary(search)
	elseif view.panel == "workspace" then
		ns.ShowWorkspace(search)
	elseif view.panel == "map" then
		ns.ShowMapPages(search)
	elseif view.panel == "crafts" then
		ns.ShowCrafts(search)
	elseif view.panel == "lookup" then
		ns.ShowLookup(search)
	elseif view.panel == "gold" then
		ns.ShowGold()
	elseif view.panel == "training" then
		ns.ShowTraining()
	elseif view.panel == "deaths" then
		ns.ShowDeaths()
	elseif view.panel == "satchel" then
		ns.ShowSatchel(search)
	elseif view.panel == "services" then
		ns.ShowServices()
	elseif view.panel == "done" then
		ns.ShowDone(search)
	else
		ShowList()
	end
end

local function Refresh()
	ns.ForgetStates()
	ns.ForgetWorth()
	data, stories = ns.Collect()
	ns.SetReport(data, stories)
	completed = nil -- built again when the export asks for it
	ShowTab()
	if view.panel ~= "map" and ns.IsMapWindowShown() then
		ns.ShowMapPages(ns.MapSearch())
	end
	if exporter and exporter:IsShown() then
		ShowExport()
	end
end

-- The box in the top right searches everything, from every page (its suggestions, Suggest.lua).
-- It narrows no page: only Lookup, the page of every result, follows what is typed.
local function Search(box)
	local search = strtrim(box:GetText()):lower()
	if view.panel == "lookup" and search ~= (searches[view.key] or "") then
		searches[view.key] = search
		spread = 1
		ShowTab()
	end
end


function SelectView(newView)
	local isArriving = view ~= newView -- from another view, not the same one picked again
	view, spread = newView, 1
	TABS[view.tab].view = view
	PanelTemplates_SetTab(book, view.tab)
	book.exportButton:SetShown(view.export ~= nil)
	exportKind = view.export or exportKind -- an open export window follows the view
	book.search:Show() -- on every page: it finds anything in the game
	book.search:SetText(view.panel == "lookup" and searches[view.key] or "") -- Lookup keeps what it looked up
	book.search.Instructions:SetText("Search")
	ns.ui.StyleSearch(book.search)
	book.search:ClearFocus()
	if view.panel == "workspace" then
		ns.SetWorkspaceView(view.key, isArriving)
	end
	if view.panel ~= "lookup" then
		ns.LeaveLookup()
	end
	Refresh()
end

local function TurnPage(step)
	spread = spread + step
	PlaySound(SOUNDKIT.IG_ABILITY_PAGE_TURN)
	ShowList()
end

local function IsWide()
	return pageWidth >= WIDE_PAGE
end

-- Puts a region in one of the columns of a page, top units below the page's top.
-- bottom: space to leave below it. Returns its size. The region's parent has to fill the body of the book.
local function PlaceColumn(region, side, index, count, top, bottom)
	local width = math.floor((pageWidth - COLUMN_GAP * (count - 1)) / count)
	local x = (index - 1) * (width + COLUMN_GAP)
	local y = -PAGE_TOP - (top or 0)
	region:ClearAllPoints()
	if side == "left" then
		region:SetPoint("TOPLEFT", book.body, "TOPLEFT", OUTER_LEFT + x, y)
	else
		region:SetPoint("TOPLEFT", book.body, "TOP", SPINE_RIGHT + x, y)
	end
	local height = pageHeight - (top or 0) - (bottom or 0)
	region:SetSize(width, height)
	return width, height
end

local function CreatePageButton(parent, direction, onClick)
	local button = CreateFrame("Button", nil, parent)
	local art = "Interface\\Buttons\\UI-SpellbookIcon-" .. direction .. "Page-"
	button:SetSize(32, 32)
	button:SetNormalTexture(art .. "Up")
	button:SetPushedTexture(art .. "Down")
	button:SetDisabledTexture(art .. "Disabled")
	button:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
	button:SetScript("OnClick", onClick)
	return button
end

-- Page arrows and page number in the bottom right corner.
local function AddPager(panel, turnPage)
	panel.next = CreatePageButton(panel, "Next", function()
		turnPage(1)
	end)
	panel.next:SetPoint("BOTTOMRIGHT", -56, 30)
	panel.prev = CreatePageButton(panel, "Prev", function()
		turnPage(-1)
	end)
	panel.prev:SetPoint("RIGHT", panel.next, "LEFT", -4, 0)
	panel.pageText = AddText(panel, ns.Font("GameFontNormal"))
	panel.pageText:SetPoint("RIGHT", panel.prev, "LEFT", -8, 0)
end

local function CreateButton(parent, label, onClick)
	local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	button:SetSize(130, 24)
	button:SetNormalFontObject(ns.Font("GameFontNormal")) -- follows the text size setting
	button:SetHighlightFontObject(ns.Font("GameFontHighlight"))
	button:SetDisabledFontObject(ns.Font("GameFontDisable"))
	button:SetText(label)
	button:SetScript("OnClick", onClick)
	return button
end

local function SetSmallFont(button)
	button:SetNormalFontObject(ns.Font("GameFontNormalSmall"))
	button:SetHighlightFontObject(ns.Font("GameFontHighlightSmall"))
	button:SetDisabledFontObject(ns.Font("GameFontHighlightSmall")) -- the chosen one is white
end

-- The lists of completed quests and items: as many rows and columns as fit.
local function LayoutList()
	rowsPerColumn = math.max(2, math.floor((pageHeight - VIEWS_HEIGHT) / ROW_HEIGHT))
	local columns = math.max(1, math.floor((pageWidth + COLUMN_GAP) / (MIN_ROW_WIDTH + COLUMN_GAP)))
	rowsPerPage = rowsPerColumn * columns
	rowsPerSpread = rowsPerPage * 2
	for index = 1, rowsPerSpread do
		rows[index] = rows[index] or CreateRow(book.list)
		local place = (index - 1) % rowsPerPage
		local side = index <= rowsPerPage and "left" or "right"
		PlaceColumn(rows[index], side, math.floor(place / rowsPerColumn) + 1, columns, VIEWS_HEIGHT + place % rowsPerColumn * ROW_HEIGHT)
		rows[index]:SetHeight(ROW_HEIGHT)
	end
end

local function CreateList(body)
	book.list = CreateFrame("Frame", nil, body)
	book.list:SetAllPoints()
	book.list.Layout = LayoutList
	book.list.rows = rows
	book.empty = AddText(book.list, ns.Font("GameFontNormalLarge"))
	book.empty:SetPoint("TOPLEFT", OUTER_LEFT + 2, -PAGE_TOP - VIEWS_HEIGHT - 12)
	AddPager(book.list, TurnPage)
end

local function ClearSearch()
	searches[view.key] = ""
	book.search:SetText("")
	book.search:ClearFocus()
end

-- Types into the search box in the top right, as if the player did: a page's own box mirrors it.
local function SetSearch(text)
	if book.search:GetText() ~= text then
		book.search:SetText(text)
		Search(book.search)
	end
end

-- The text in the top box, as typed.
local function GetSearchText()
	return book.search:GetText()
end

-- A row of small buttons of which one is chosen.
local function CreateChoices(parent)
	local bar = CreateFrame("Frame", nil, parent)
	local buttons = {}
	bar.buttons = buttons
	-- options: { key, title }. onPick(option) is called for a click.
	function bar.Fill(self, options, chosenKey, onPick)
		local total, PAD = self:GetWidth(), 12
		local widths, needed = {}, 0
		for index, option in ipairs(options) do
			local button = buttons[index]
			if not button then
				button = CreateButton(self, "", function(clicked)
					clicked.onPick(clicked.option)
				end)
				SetSmallFont(button)
				buttons[index] = button
			end
			button.option, button.onPick = option, onPick
			button:SetText(option.title)
			widths[index] = button:GetFontString():GetStringWidth() + PAD
			needed = needed + widths[index]
		end
		-- Each as wide as its word, the room left shared out; only when the words cannot all fit
		-- are they the same width and shortened, by measuring, so it holds at any text size.
		local fits = needed <= total
		local extra = fits and (total - needed) / math.max(#options, 1) or 0
		local left = 0
		for index, option in ipairs(options) do
			local button = buttons[index]
			local width = fits and widths[index] + extra or total / math.max(#options, 1)
			local text, label = option.title, button:GetFontString()
			button:SetText(text)
			while label:GetStringWidth() > width - PAD and #text > 3 do
				text = text:sub(1, -2)
				button:SetText(text .. "...")
			end
			button:SetSize(width, math.max(20, label:GetStringHeight() + 8))
			button:ClearAllPoints()
			button:SetPoint("LEFT", left, 0)
			left = left + width
			button:SetEnabled(option.key ~= chosenKey)
			button:Show()
		end
		for index = #options + 1, #buttons do
			buttons[index]:Hide()
		end
	end
	return bar
end

-- A drop-down for a filter or an order, filled like CreateChoices. An option with the
-- key "reverse" turns the order around, and so does choosing the order already chosen.
local function CreateMenu(parent)
	local menu = CreateFrame("DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
	if menu.Text then
		menu.Text:SetFontObject(ns.Font("GameFontHighlightSmall")) -- follows the text size
	end
	function menu.Fill(self, options, chosenKey, onPick, isReversed)
		self.options, self.chosenKey = options, chosenKey
		local reverse
		for _, option in ipairs(options) do
			if option.key == "reverse" then
				reverse = option
			end
		end
		self:SetupMenu(function(_, root)
			for _, option in ipairs(options) do
				if option.key == "reverse" then
					root:CreateDivider()
					root:CreateCheckbox(option.title, function()
						return isReversed or false
					end, function()
						onPick(option)
					end)
				else
					root:CreateRadio(option.title, function()
						return option.key == chosenKey
					end, function()
						onPick(reverse and option.key == chosenKey and reverse or option) -- again: the other way round
					end)
				end
			end
		end)
		for _, option in ipairs(options) do
			if option.key == chosenKey then
				self:OverrideText(option.title .. (isReversed and ", reversed" or ""))
			end
		end
	end
	return menu
end

-- A small button that only shows an icon. Its tooltip says what it does.
local function CreateIconButton(parent, atlas, tooltip, onClick)
	local button = CreateFrame("Button", nil, parent)
	button:SetSize(24, 24)
	button.icon = button:CreateTexture(nil, "ARTWORK")
	button.icon:SetSize(20, 20)
	button.icon:SetPoint("CENTER")
	button.icon:SetAtlas(atlas)
	button:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
	button.tooltip = tooltip
	button:SetScript("OnClick", onClick)
	button:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(self.tooltip)
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", GameTooltip_Hide)
	return button
end

-- The star that pins the open page to the journal.
local function CreatePinButton(parent, onClick)
	local button = CreateIconButton(parent, "auctionhouse-icon-favorite-off", "", onClick)
	function button.SetPinned(self, isPinned)
		self.isPinned = isPinned
		self.icon:SetAtlas(isPinned and "auctionhouse-icon-favorite" or "auctionhouse-icon-favorite-off")
		self.tooltip = isPinned and "Remove from your pursuits" or "Add to your pursuits"
	end
	return button
end

-- A check box in the bottom left corner, unless it is moved.
local function AddCheck(panel, label, onChange)
	local check = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
	check:SetSize(24, 24)
	check:SetPoint("BOTTOMLEFT", OUTER_LEFT, 34)
	check:SetScript("OnClick", function(self)
		onChange(self:GetChecked() and true or false)
	end)
	local text = AddText(panel, ns.Font("GameFontNormalSmall"))
	text:SetPoint("LEFT", check, "RIGHT", 2, 0)
	text:SetText(label)
	check.label = text
	return check
end

-- A line saying what a button does, shown while the mouse is on it.
local function AddTooltip(button, text)
	button:HookScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(text, 1, 1, 1, 1, true)
		GameTooltip:Show()
	end)
	button:HookScript("OnLeave", GameTooltip_Hide)
end

-- A search box in the addon's own small font, as its menus: what you type in white, the hint
-- in light grey (the game's own hint grey is too dim on the box). Again when the text size changes.
local SEARCH_HINT = { 0.78, 0.78, 0.78 }
local function StyleSearch(box)
	box:SetFontObject(ns.Font("GameFontHighlightSmall"))
	box.Instructions:SetFontObject(ns.Font("GameFontHighlightSmall"))
	box.Instructions:SetTextColor(unpack(SEARCH_HINT))
end

-- Shared with the other pages.
ns.ui = {
	StyleSearch = StyleSearch,
	AddTooltip = AddTooltip,
	INK = INK,
	VIEWS_HEIGHT = VIEWS_HEIGHT,
	AddCheck = AddCheck,
	CreateChoices = CreateChoices,
	CreateMenu = CreateMenu,
	CreateIconButton = CreateIconButton,
	CreatePinButton = CreatePinButton,
	SEARCH_WIDTH = SEARCH_WIDTH,
	SetSmallFont = SetSmallFont,
	PlaceColumn = PlaceColumn,
	IsWide = IsWide,
	FADED_INK = FADED_INK,
	AddText = AddText,
	AddPager = AddPager,
	CreateButton = CreateButton,
	CreatePageButton = CreatePageButton,
	ClearSearch = ClearSearch,
	SetSearch = SetSearch,
	GetSearchText = GetSearchText,
}

local function MakeWindow(name, title, width, height)
	local window = CreateFrame("Frame", name, UIParent, "PortraitFrameTemplate")
	window:Hide()
	window:SetSize(width, height)
	window:SetPoint("CENTER")
	window:SetToplevel(true)
	window:SetClampedToScreen(true)
	window:SetMovable(true)
	window:EnableMouse(true)
	window:RegisterForDrag("LeftButton")
	window:SetScript("OnDragStart", window.StartMoving)
	window:SetScript("OnDragStop", window.StopMovingOrSizing)
	window:SetTitle(title)
	window:SetPortraitToAsset("Interface\\Icons\\INV_Misc_Book_09")
	if name ~= "JournalFrame" then -- the book follows its setting, see Settings.lua
		table.insert(UISpecialFrames, name) -- Escape closes it
	end
	return window
end
ns.ui.MakeWindow = MakeWindow

-- The page art was made for a smaller book, so its borders keep their size and
-- only the middle is stretched.
local function AddPageArt(body, atlas, side)
	local info = C_Texture.GetAtlasInfo(atlas)
	local page = CreateFrame("Frame", nil, body)
	page:SetFrameLevel(body:GetFrameLevel())
	page:SetPoint("TOP" .. side)
	page:SetPoint("BOTTOM" .. (side == "LEFT" and "RIGHT" or "LEFT"), body, "BOTTOM")
	local left, top = info.leftTexCoord, info.topTexCoord
	local width, height = info.rightTexCoord - left, info.bottomTexCoord - top
	local function AddPart(fromX, toX, fromY, toY)
		local part = page:CreateTexture(nil, "BACKGROUND")
		part:SetTexture(info.file or info.filename)
		part:SetTexCoord(left + width * fromX, left + width * toX, top + height * fromY, top + height * toY)
		return part
	end
	local near, far = EDGE_PART, 1 - EDGE_PART
	local corners = {
		TOPLEFT = AddPart(0, near, 0, near), TOPRIGHT = AddPart(far, 1, 0, near),
		BOTTOMLEFT = AddPart(0, near, far, 1), BOTTOMRIGHT = AddPart(far, 1, far, 1),
	}
	for point, corner in pairs(corners) do
		corner:SetSize(EDGE_WIDTH, EDGE_HEIGHT)
		corner:SetPoint(point)
	end
	local function AddBetween(part, first, firstPoint, last, lastPoint)
		part:SetPoint("TOPLEFT", first, firstPoint)
		part:SetPoint("BOTTOMRIGHT", last, lastPoint)
	end
	AddBetween(AddPart(near, far, 0, near), corners.TOPLEFT, "TOPRIGHT", corners.TOPRIGHT, "BOTTOMLEFT")
	AddBetween(AddPart(near, far, far, 1), corners.BOTTOMLEFT, "TOPRIGHT", corners.BOTTOMRIGHT, "BOTTOMLEFT")
	AddBetween(AddPart(0, near, near, far), corners.TOPLEFT, "BOTTOMLEFT", corners.BOTTOMLEFT, "TOPRIGHT")
	AddBetween(AddPart(far, 1, near, far), corners.TOPRIGHT, "BOTTOMLEFT", corners.BOTTOMRIGHT, "TOPRIGHT")
	AddBetween(AddPart(near, far, near, far), corners.TOPLEFT, "BOTTOMRIGHT", corners.BOTTOMRIGHT, "TOPLEFT")
end

-- Rearranges every page for the current size of the book.
local function Layout()
	pageWidth = (book:GetWidth() - 6) / 2 - OUTER_LEFT - SPINE_LEFT
	pageHeight = book:GetHeight() - 24 - PAGE_TOP - PAGE_BOTTOM
	for _, name in ipairs(PANELS) do
		book[name].Layout()
	end
	PlaceColumn(book.views, "left", 1, IsWide() and 2 or 1)
	book.views:SetHeight(20)
end

-- While dragging, the size changes many times each frame. Once is enough.
local isLayoutPending = false
local function QueueLayout()
	if isLayoutPending or not book:IsShown() then
		return
	end
	isLayoutPending = true
	C_Timer.After(0, function()
		isLayoutPending = false
		Layout()
		ShowTab()
	end)
end

local function MaxSize()
	local scale = book:GetScale()
	return UIParent:GetWidth() / scale, UIParent:GetHeight() / scale - TABS_HEIGHT
end

local function IsFullScreen()
	local width, height = MaxSize()
	return book:GetWidth() > width - 2 and book:GetHeight() > height - 2
end

local function UpdateSizeButton()
	local art = IsFullScreen() and "RedButton-Condense" or "RedButton-Expand"
	book.sizeButton:SetNormalAtlas(art)
	book.sizeButton:SetPushedAtlas(art .. "-Pressed")
end

local function SaveSize()
	JournalCharDB = JournalCharDB or {}
	JournalCharDB.book = { math.floor(book:GetWidth()), math.floor(book:GetHeight()) }
end

-- Uses the saved size, as far as it fits. A screen too small for the smallest book scales it down.
local function FitScreen()
	local width, height = UIParent:GetWidth(), UIParent:GetHeight()
	book:SetScale(math.min(ns.Setting("scale") / 100, height / (MIN_HEIGHT + TABS_HEIGHT), width / MIN_WIDTH))
	local maxWidth, maxHeight = MaxSize()
	local saved = JournalCharDB and JournalCharDB.book or { MIN_WIDTH, MIN_HEIGHT }
	book:SetResizeBounds(MIN_WIDTH, MIN_HEIGHT, maxWidth, maxHeight)
	book:SetSize(math.max(MIN_WIDTH, math.min(saved[1], maxWidth)), math.max(MIN_HEIGHT, math.min(saved[2], maxHeight)))
	UpdateSizeButton()
end

local function ToggleFullScreen()
	local width, height = MaxSize()
	local isLeaving, normal = IsFullScreen(), book.normal
	if not isLeaving then
		-- Kept for the character, so leaving full screen after a reload still goes back.
		book.normal = { width = book:GetWidth(), height = book:GetHeight(), left = book:GetLeft(), top = book:GetTop() }
		JournalCharDB = JournalCharDB or {}
		JournalCharDB.bookNormal = book.normal
	end
	normal = normal or (JournalCharDB and JournalCharDB.bookNormal)
	book:ClearAllPoints()
	if not isLeaving then
		book:SetPoint("TOP")
		book:SetSize(width, height)
	elseif normal then -- back to where it was
		book:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", normal.left, normal.top)
		book:SetSize(normal.width, normal.height)
		if ns.Setting("keepPosition") then
			JournalCharDB.bookPosition = { normal.left * book:GetScale(), normal.top * book:GetScale() }
		end
	else
		book:SetPoint("CENTER")
		book:SetSize(MIN_WIDTH, MIN_HEIGHT)
	end
	SaveSize()
	UpdateSizeButton()
end

local function AddGrip(window, onDone)
	local grip = CreateFrame("Button", nil, window)
	grip:SetSize(20, 20)
	grip:SetPoint("BOTTOMRIGHT", -6, 6)
	grip:SetFrameLevel(window:GetFrameLevel() + 50)
	local art = "Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-"
	grip:SetNormalTexture(art .. "Up")
	grip:SetHighlightTexture(art .. "Highlight")
	grip:SetPushedTexture(art .. "Down")
	grip:SetScript("OnMouseDown", function()
		window:StartSizing("BOTTOMRIGHT")
	end)
	grip:SetScript("OnMouseUp", function()
		window:StopMovingOrSizing()
		onDone()
	end)
	window.grip = grip
end
ns.ui.AddGrip = AddGrip

-- Drag the corner for any size, or use the button for the whole screen and back.
local function AddSizeControls()
	book:SetResizable(true)
	AddGrip(book, function()
		SaveSize()
		UpdateSizeButton()
	end)
	book.sizeButton = CreateFrame("Button", nil, book)
	book.sizeButton:SetSize(24, 24)
	book.sizeButton:SetFrameLevel(book:GetFrameLevel() + 520) -- above the title bar
	book.sizeButton:SetPoint("TOPRIGHT", -24, 0)
	book.sizeButton:SetScript("OnClick", ToggleFullScreen)
	book.sizeButton:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:SetText(IsFullScreen() and "Back to its own size" or "Fill the screen")
		GameTooltip:Show()
	end)
	book.sizeButton:SetScript("OnLeave", GameTooltip_Hide)
	-- The settings, next to the size button.
	book.settingsButton = CreateFrame("Button", nil, book)
	book.settingsButton:SetSize(20, 20)
	book.settingsButton:SetFrameLevel(book:GetFrameLevel() + 520)
	book.settingsButton:SetPoint("RIGHT", book.sizeButton, "LEFT", -2, 0)
	book.settingsButton:SetNormalAtlas("GM-icon-settings")
	book.settingsButton:SetHighlightAtlas("GM-icon-settings-hover")
	book.settingsButton:SetPushedAtlas("GM-icon-settings-pressed")
	book.settingsButton:SetScript("OnClick", ns.OpenSettings)
	book.settingsButton:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:SetText("Settings")
		GameTooltip:Show()
	end)
	book.settingsButton:SetScript("OnLeave", GameTooltip_Hide)
	book:SetScript("OnSizeChanged", QueueLayout)
end

local function CreateExporter()
	exporter = MakeWindow("JournalExportFrame", "Export report", 540, 480)
	exporter:SetFrameStrata("DIALOG") -- above the book

	local label = exporter:CreateFontString(nil, "ARTWORK", ns.Font("GameFontNormal"))
	label:SetPoint("TOPLEFT", 70, -36)
	label:SetText("Press Ctrl+C to copy")
	local selectAll = CreateButton(exporter, "Select all", SelectExport)
	selectAll:SetPoint("TOPRIGHT", -14, -30)

	local block = CreateFrame("Frame", nil, exporter)
	block:SetPoint("TOPLEFT", 14, -66)
	block:SetPoint("BOTTOMRIGHT", -14, 66)
	local background = block:CreateTexture(nil, "BACKGROUND")
	background:SetAllPoints()
	background:SetColorTexture(0.06, 0.05, 0.04, 0.92)

	exporter.scroll = CreateFrame("ScrollFrame", nil, block, "UIPanelScrollFrameTemplate")
	exporter.scroll:SetPoint("TOPLEFT", 8, -8)
	exporter.scroll:SetPoint("BOTTOMRIGHT", -28, 8)
	local editBox = CreateFrame("EditBox", nil, exporter.scroll)
	editBox:SetMultiLine(true)
	editBox:SetAutoFocus(false)
	editBox:SetFontObject(ns.Font("ChatFontNormal"))
	editBox:SetWidth(470)
	editBox:SetScript("OnEscapePressed", function()
		exporter:Hide()
	end)
	-- Undo accidental typing so the copied report is always intact.
	editBox:SetScript("OnTextChanged", function(self, userInput)
		if userInput then
			self:SetText(exporter.output)
			self:HighlightText()
		end
	end)
	exporter.scroll:SetScrollChild(editBox)
	exporter.editBox = editBox

	local function FormatButton(label, newFormat)
		return CreateButton(exporter, label, function()
			format = newFormat
			ShowExport()
			SelectExport()
		end)
	end
	exporter.textButton = FormatButton("Readable text", "text")
	exporter.textButton:SetPoint("BOTTOMLEFT", 14, 34)
	exporter.codeButton = FormatButton("Copy code", "code")
	exporter.codeButton:SetPoint("LEFT", exporter.textButton, "RIGHT", 8, 0)
	local help = exporter:CreateFontString(nil, "ARTWORK", ns.Font("GameFontHighlightSmall"))
	help:SetPoint("BOTTOMLEFT", 16, 14)
	help:SetText("Press Ctrl+C to copy the text: it reads anywhere, for anyone.")
	-- The shorter code only opens in a viewer page that is not published yet: text only until it is.
	exporter.textButton:Hide()
	exporter.codeButton:Hide()
end

local function ToggleExport()
	if not exporter then
		CreateExporter()
	end
	if exporter:IsShown() then
		exporter:Hide()
		return
	end
	exporter:Show()
	Refresh()
	SelectExport()
end

local function CreateBook()
	book = MakeWindow("JournalFrame", "Journal", MIN_WIDTH, MIN_HEIGHT)
	book:SetClampRectInsets(0, 0, 0, -TABS_HEIGHT)

	local body = CreateFrame("Frame", nil, book)
	book.body = body
	body:SetPoint("TOPLEFT", 3, -20)
	body:SetPoint("BOTTOMRIGHT", -3, 4)
	AddPageArt(body, "spellbook-Page-Left-C60", "LEFT")
	AddPageArt(body, "spellbook-Page-Right-C60", "RIGHT")

	CreateList(body)
	book.journal = ns.CreateJournal(body)
	book.diary = ns.CreateDiary(body)
	book.workspace = ns.CreateWorkspace(body)
	book.map = ns.CreateMapPages(body)
	book.lookup = ns.CreateLookup(body)
	book.crafts = ns.CreateCrafts(body)
	book.gold = ns.CreateGold(body)
	book.training = ns.CreateTraining(body)
	book.deaths = ns.CreateDeaths(body)
	book.satchel = ns.CreateSatchel(body)
	book.services = ns.CreateServices(body)
	book.done = ns.CreateDone(body)
	book.views = CreateChoices(body)
	local export = CreateButton(body, "Export", ToggleExport)
	export:SetPoint("BOTTOMLEFT", OUTER_LEFT, 34)
	book.exportButton = export
	book.search = CreateFrame("EditBox", nil, body, "SearchBoxTemplate")
	book.search:SetSize(SEARCH_WIDTH, 22)
	book.search:SetPoint("TOPRIGHT", -42, -12) -- the same place on every page
	local typing = 0 -- Lookup follows the box once typing pauses, not on every key
	book.search:HookScript("OnTextChanged", function(box)
		typing = typing + 1
		local this = typing
		C_Timer.After(0.15, function()
			if this == typing then
				Search(box)
			end
		end)
	end)
	ns.AttachSuggestions(book.search) -- the likeliest things in the game, under the box

	-- PanelTabButtonTemplate adds each button to book.Tabs by itself.
	for index, info in ipairs(TABS) do
		local button = CreateFrame("Button", nil, book, "PanelTabButtonTemplate")
		button:SetText(info.title)
		button:SetScript("OnClick", function()
			PlaySound(SOUNDKIT.IG_ABILITY_PAGE_TURN)
			SelectView(info.view)
		end)
		if index == 1 then
			button:SetPoint("TOPLEFT", book, "BOTTOMLEFT", 22, 2)
		end
	end
	PanelTemplates_SetNumTabs(book, #TABS)
	AddSizeControls()

	book:HookScript("OnDragStop", function()
		if ns.Setting("keepPosition") then
			JournalCharDB = JournalCharDB or {}
			-- In the screen's own units, so a change of book size in the settings keeps the place.
			JournalCharDB.bookPosition = { book:GetLeft() * book:GetScale(), book:GetTop() * book:GetScale() }
		end
	end)
	book:SetScript("OnShow", function()
		FitScreen()
		ns.ForgetLookupList()
		local position = ns.Setting("keepPosition") and JournalCharDB and JournalCharDB.bookPosition
		if position then
			book:ClearAllPoints()
			book:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", position[1] / book:GetScale(), position[2] / book:GetScale())
		end
		book:SetAlpha(ns.Setting("opacity") / 100)
		if view and view.panel == "workspace" then
			ns.WorkspaceOpened() -- the book opens on My log: where you are now
		end
		Layout()
		PlaySound(SOUNDKIT.IG_SPELLBOOK_OPEN)
	end)
	book:SetScript("OnHide", function()
		PlaySound(SOUNDKIT.IG_SPELLBOOK_CLOSE)
	end)
end

-- After a change of size or text size in the settings.
function ns.FitBook()
	if book and book:IsShown() then
		FitScreen()
		QueueLayout()
	end
end

function ns.RelayoutBook()
	if book and book:IsShown() then
		QueueLayout()
	end
end

function ns.RefreshBook()
	if book and (book:IsShown() or ns.IsMapWindowShown()) then
		Refresh()
	end
end

function ns.CurrentView()
	return view.key
end

function ns.ViewTitle(key)
	return VIEWS[key].title
end

-- Goes back to a view as it was left.
function ns.ReturnTo(key)
	PlaySound(SOUNDKIT.IG_ABILITY_PAGE_TURN)
	SelectView(VIEWS[key])
end

-- Opens one of the views, with a search or without.
-- From anywhere (the tracker, the map), so the book is made and shown when it is not yet.
function ns.OpenTab(key, search)
	if not book then
		CreateBook()
	end
	book:Show()
	searches[VIEWS[key].key] = search or ""
	PlaySound(SOUNDKIT.IG_ABILITY_PAGE_TURN)
	SelectView(VIEWS[key])
end

-- "/journal" opens and closes the book. A tab or view, "full", a quest ID, part of a
-- zone, dungeon or chain name, or anything else in the game opens that directly.
local function OpenByName(text)
	if VIEWS[text] then
		ns.OpenTab(text)
		return true
	end
	local questID = tonumber(text)
	if questID and (ns.QUEST_INFO[questID] or ns.LogQuest(questID)) then
		ns.OpenQuest(questID)
		return true
	end
	local function OpenItem(lists, isMatch)
		for _, items in ipairs(lists) do
			for _, item in ipairs(items) do
				if isMatch(item.name:lower()) then
					ns.OpenItem(item)
					return true
				end
			end
		end
	end
	local function IsExact(name)
		return name == text
	end
	-- Part of a name, but only from the start of a word, and only for three letters or more:
	-- "help" should not open a whelp.
	local function IsPart(name)
		return #text >= 3 and (name:find(text, 1, true) == 1 or name:find(" " .. text, 1, true) ~= nil)
	end
	-- A quest by its title: one this character can do first, the lowest ID among equals.
	local function OpenQuestTitled(isMatch, inLog)
		local best
		for id, info in pairs(ns.QUEST_INFO) do
			-- "<UNUSED>" and "<NYI>" titles are left-overs in the data, not quests.
			if type(info[1]) == "string" and info[1]:sub(1, 1) ~= "<" and isMatch(info[1]:lower()) and (not inLog or ns.LogQuest(id)) then
				local rank = (ns.LogQuest(id) and 0 or ns.IsEligible(id) and 1 or 2) * 1e7 + id
				best = (not best or rank < best[1]) and { rank, id } or best
			end
		end
		if best then
			ns.OpenQuest(best[2])
			return true
		end
	end
	-- A zone with no quests for this character still has its travel and dungeons on the map page.
	local function OpenMap()
		local mapID = ns.MapNamed(text)
		if mapID then
			ns.FocusZone(mapID)
			return true
		end
	end
	local places = { ns.Dungeons(), ns.Zones() }
	-- A quest you carry before a thing of the same name, the thing before any other quest:
	-- "runecloth" is the cloth, not the Timbermaw quest that asks for it.
	return OpenItem(places, IsExact) or OpenMap() or OpenQuestTitled(IsExact, true) or ns.LookUp(text, true) or OpenQuestTitled(IsExact) or OpenItem(places, IsPart)
		or (#text >= 3 and ns.LookUp(text, false, true)) or OpenItem({ ns.Chains() }, IsPart) or OpenQuestTitled(IsPart)
end

SLASH_JOURNAL1 = "/journal"
SlashCmdList.JOURNAL = function(message)
	local text = strtrim(message or ""):lower()
	if not book then
		CreateBook()
	end
	if text == "" and book:IsShown() then
		book:Hide()
		return
	end
	if text == "help" or text == "?" then
		for _, line in ipairs({
			"/journal: open or close the book.",
			"/journal <name>: turn to a quest, zone, dungeon, item, creature, recipe or page by name.",
			"/journal export: this page as text to copy.",
			"/journal route: your route's stops in order, and where each is done.",
			"/journal full: fill the screen.",
			"/journal settings: the settings (also a right-click on the minimap button).",
			"/journal rehearse: try the services with nothing sent to anyone, until the next reload.",
			("Journal %s. Problems and ideas: %s"):format(ns.Version(), ns.ISSUES),
		}) do
			ns.Print(line)
		end
		return
	end
	if text == "route" then
		ns.PrintRoute()
		return
	end
	if text == "settings" or text == "options" then
		ns.OpenSettings()
		return
	end
	if text == "rehearse" then -- the services, to try out: nothing reaches anyone until the next reload
		ns.rehearsal = not ns.rehearsal
		ns.Print(ns.rehearsal and "Rehearsal on: the services run, but invites, whispers, adverts and word to other mages are only printed here. Ends at the next reload."
			or "Rehearsal off: the services reach people again.")
		return
	end
	local wasShown = book:IsShown()
	if not wasShown then
		book:Show()
		SelectView(text == "" and view or VIEWS.journal) -- opened plainly: back to the page it was on
	end
	if text == "full" then
		ToggleFullScreen()
	elseif text == "export" then
		ToggleExport()
	elseif text ~= "" and not OpenByName(text) then
		local better = #text >= 3 and ns.SuggestSearch(text)
		if better and OpenByName(better) then -- a typo: open what was meant, and say so
			ns.Print(("No match for \"%s\", showing %s instead."):format(text, better))
			return
		end
		book:SetShown(wasShown) -- nothing to show: leave the screen as it was
		ns.Print(("Nothing found for %s. Try a quest, zone, item or creature name, or /journal help."):format(text))
	end
end

-- Keep learning which items belong to which quests, at most once every 2 seconds
-- (faster while the book is open, so deleted items disappear promptly).
local watcher = CreateFrame("Frame")
local scanPending = false
watcher:RegisterEvent("PLAYER_ENTERING_WORLD")
watcher:RegisterEvent("BAG_UPDATE_DELAYED")
watcher:RegisterEvent("QUEST_LOG_UPDATE")
watcher:RegisterEvent("QUEST_WATCH_LIST_CHANGED")
watcher:RegisterEvent("GROUP_ROSTER_UPDATE")
watcher:RegisterEvent("PLAYER_LEVEL_UP")
watcher:RegisterEvent("SKILL_LINES_CHANGED")
watcher:RegisterEvent("PLAYER_MONEY")
watcher:RegisterEvent("UPDATE_FACTION")
watcher:RegisterEvent("PLAYER_XP_UPDATE") -- the bars on the home page
watcher:RegisterEvent("PLAYER_DEAD") -- the Deaths page
watcher:RegisterEvent("UPDATE_INVENTORY_DURABILITY")
watcher:RegisterEvent("GET_ITEM_INFO_RECEIVED") -- an item's name the game had not loaded yet
watcher:RegisterEvent("PLAYER_REGEN_ENABLED") -- what waited out a fight
local waitedOutFight
-- Items the game has answered for once. Some it answers again and again and never loads (ones this
-- server does not hold): a second answer redraws nothing, or each redraw would ask, and be answered, anew.
local answered = {}
function ns.ItemAnswered(itemID)
	return answered[itemID] == true
end
watcher:SetScript("OnEvent", function(_, event, itemID)
	if event == "GET_ITEM_INFO_RECEIVED" then
		if not itemID or answered[itemID] then
			return
		end
		answered[itemID] = true
	end
	if InCombatLockdown() then -- in a fight the book stays as it is; it catches up when the fight ends
		waitedOutFight = true
		return
	end
	if event == "PLAYER_REGEN_ENABLED" and not waitedOutFight then
		return
	end
	waitedOutFight = nil
	if scanPending then
		return
	end
	scanPending = true
	local isOpen = book and book:IsShown()
	C_Timer.After(isOpen and 0.5 or 2, function() -- a kill brings several events: one refresh for all of them
		scanPending = false
		if book and (book:IsShown() or ns.IsMapWindowShown() or (exporter and exporter:IsShown())) then
			Refresh()
		else
			ns.Collect()
		end
	end)
end)
