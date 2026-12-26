-- Page content as a list of entries, drawn from top to bottom. Entry kinds:
-- { title }, { heading }, { text, faded }, { bar, max, label },
-- { chart = { { value or false, label }, ... } }: money for each day,
-- { name, sub, right, icon (atlas) or texture, gray, dim, selected, onClick, onEnter,
--   onMap, isOnMap }: onMap adds a map pin that shows the place, lit while it is shown.
-- { card = { portrait = unit or texture or atlas, name, sub, bars = { { value, max, extra, label, color, tip, onClick } } (or one bar),
--   tiles = { { texture, value, label, tip = { lines }, onClick, dim } } } }: a framed panel
--   that draws the eye, with a row of figures under a picture.
local _, ns = ...

local LINK_HEIGHT, SHORT_LINK_HEIGHT = 34, 22
local METER_HEIGHT = 5 -- the thin bar of entry.meter
local PIN_ROOM = 20
local BAR_HEIGHT = 18
local CHART_HEIGHT, CHART_GAP, CHART_LABELS = 72, 2, 16
local CHART_SCALE = 34 -- room on the right for the values of the reference lines

local CREATE, FILL = {}, {}

-- Text on the dark bars: the colour of the paper, not white, so it sits with the rest of the page.
local BAR_TEXT = { 0.90, 0.82, 0.64 }

-- Folded headings and cards, kept for every character. A heading is known by its words without
-- its count, so "Ready to hand in (5)" stays folded when it becomes (6).
local function FoldKey(text)
	return ((text or ""):gsub("%s*%(%d+[^)]*%)$", ""):gsub("%d+", "#"))
end

-- isFoldedByDefault: how it is until the player folds or unfolds it, which is then kept.
function ns.IsFolded(key, isFoldedByDefault)
	local kept = JournalCharDB and JournalCharDB.folded and JournalCharDB.folded[key]
	if kept == nil then
		return isFoldedByDefault or false
	end
	return kept
end

function ns.SetFolded(key, isFolded)
	JournalCharDB.folded = JournalCharDB.folded or {}
	JournalCharDB.folded[key] = isFolded and true or false
end

-- A folded heading opens while one of its quests is the one chosen, and folds again after.
-- Folding it by hand while it is open for that quest keeps it folded until another is chosen.
local heldShut = {} -- [fold key] = the chosen quest it was folded for

-- The small plus or minus that folds a part of the page away.
local function SetFoldArt(texture, isFolded)
	texture:SetTexture(isFolded and "Interface\\Buttons\\UI-PlusButton-Up" or "Interface\\Buttons\\UI-MinusButton-Up")
end

local function ToggleFold(owner)
	if owner.isOpenForChosen then
		heldShut[owner.foldKey] = owner.chosen
	else
		heldShut[owner.foldKey] = nil
		ns.SetFolded(owner.foldKey, not owner.isFolded)
	end
	PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
	if owner.rows.onFold then
		owner.rows.onFold()
	else
		ns.RefreshBook()
	end
end

function CREATE.title(rows)
	return ns.ui.AddText(rows.parent, ns.Font("GameFontNormalHuge"))
end

function FILL.title(text, entry, width)
	text:SetWidth(width)
	text:SetText(entry.title)
	return text:GetStringHeight() + 8
end

function CREATE.heading(rows)
	local frame = CreateFrame("Button", nil, rows.parent) -- a click folds what is under it
	frame.rows = rows
	frame:SetHeight(32)
	frame.text = ns.ui.AddText(frame, ns.Font("GameFontNormalLarge"))
	frame.text:SetPoint("TOPLEFT", 0, -6)
	frame.text:SetPoint("TOPRIGHT", -20, -6)
	frame.fold = frame:CreateTexture(nil, "OVERLAY")
	frame.fold:SetSize(14, 14)
	frame.fold:SetPoint("TOPRIGHT", -2, -8)
	frame:SetScript("OnClick", ToggleFold)
	frame:SetScript("OnEnter", function(self)
		self.fold:SetAlpha(1)
	end)
	frame:SetScript("OnLeave", function(self)
		self.fold:SetAlpha(self.isFolded and 1 or 0.45)
	end)
	frame.text:SetWordWrap(true) -- a long chain name takes two lines; the height is measured
	local divider = frame:CreateTexture(nil, "ARTWORK")
	divider:SetAtlas("spellbook-divider")
	divider:SetPoint("BOTTOMLEFT", 0, 2)
	divider:SetPoint("BOTTOMRIGHT", 0, 2)
	divider:SetHeight(7)
	return frame
end

function FILL.heading(frame, entry, width)
	frame:SetWidth(width)
	frame.text:SetText(entry.heading)
	frame.foldKey = entry.fold or FoldKey(entry.heading)
	frame.chosen = entry.chosen -- the chosen quest is under this heading
	frame.isOpenForChosen = entry.chosen ~= nil and heldShut[frame.foldKey] ~= entry.chosen
		and ns.IsFolded(frame.foldKey, entry.isFoldedByDefault)
	frame.isFolded = not frame.isOpenForChosen and (ns.IsFolded(frame.foldKey, entry.isFoldedByDefault)
		or (entry.chosen ~= nil and heldShut[frame.foldKey] == entry.chosen))
	SetFoldArt(frame.fold, frame.isFolded)
	frame.fold:SetAlpha(frame.isFolded and 1 or 0.45)
	local height = math.max(32, frame.text:GetStringHeight() + 16) -- grows with the text size setting
	frame:SetHeight(height)
	return height + 4
end

-- A smaller heading inside a section (a zone under Still to do): it folds with the section.
-- The headings' own font and colour, without their rule: it reads as part of the section above.
function CREATE.subheading(rows)
	local frame = CreateFrame("Frame", nil, rows.parent)
	frame.text = ns.ui.AddText(frame, ns.Font("GameFontNormalLarge"))
	frame.text:SetPoint("TOPLEFT", 0, -8)
	frame.text:SetPoint("TOPRIGHT", 0, -8)
	return frame
end

function FILL.subheading(frame, entry, width)
	frame:SetWidth(width)
	frame.text:SetText(entry.subheading)
	local height = frame.text:GetStringHeight() + 12
	frame:SetHeight(height)
	return height
end

function CREATE.text(rows)
	local text = ns.ui.AddText(rows.parent, ns.Font("GameFontNormal"))
	text:SetSpacing(3)
	return text
end

function FILL.text(text, entry, width)
	text:SetWidth(width)
	text:SetText(entry.text)
	text:SetTextColor(unpack(entry.faded and ns.ui.FADED_INK or ns.ui.INK))
	return text:GetStringHeight() + 8
end

local ShowBarTip -- below, with the cards

function CREATE.bar(rows)
	local bar = CreateFrame("StatusBar", nil, rows.parent)
	bar:SetHeight(BAR_HEIGHT)
	bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
	bar:SetStatusBarColor(0.55, 0.32, 0.08)
	local back = bar:CreateTexture(nil, "BACKGROUND")
	back:SetAllPoints()
	back:SetColorTexture(0.16, 0.10, 0.05, 0.75)
	bar.label = bar:CreateFontString(nil, "OVERLAY", ns.Font("GameFontHighlightSmall"))
	bar.label:SetPoint("CENTER")
	bar.label:SetTextColor(unpack(BAR_TEXT))
	bar:SetScript("OnEnter", function(self)
		ShowBarTip(self)
	end)
	bar:SetScript("OnLeave", GameTooltip_Hide)
	return bar
end

function FILL.bar(bar, entry, width)
	bar:SetWidth(width)
	bar:SetMinMaxValues(0, math.max(entry.max, 1))
	bar:SetValue(entry.bar)
	bar.label:SetText(entry.label)
	bar.data = entry -- entry.tip: lines for a tooltip at the mouse, as on a card's bar
	bar:EnableMouse(entry.tip ~= nil)
	return BAR_HEIGHT + 8
end

-- Round steps for faint reference lines: 1, 2 or 5 of a power of ten, three or four lines high.
-- Gives the step and the top of the chart, a whole number of steps.
function ns.ChartScale(highest)
	if highest < 3 then
		return nil, math.max(1, highest)
	end
	local rough = highest / 4
	local power = 10 ^ math.floor(math.log10(rough))
	local share = rough / power
	local step = (share <= 1 and 1 or share <= 2 and 2 or share <= 5 and 5 or 10) * power
	return step, math.ceil(highest / step - 1e-9) * step
end

-- "150g", "20s", "5c"
local function ShortMoney(copper)
	if copper >= 10000 then
		return ("%gg"):format(copper / 10000)
	elseif copper >= 100 then
		return ("%gs"):format(copper / 100)
	end
	return ("%dc"):format(copper)
end

local function GetChartLine(chart, index)
	local line = chart.lines[index]
	if not line then
		line = chart:CreateTexture(nil, "BACKGROUND")
		line:SetColorTexture(0.36, 0.25, 0.14, 0.18)
		line:SetHeight(1)
		line.label = ns.ui.AddText(chart, ns.Font("GameFontNormalSmall"), ns.ui.FADED_INK)
		line.label:SetJustifyH("RIGHT")
		chart.lines[index] = line
	end
	return line
end

-- One bar for each day. The whole column of a day can be pointed at, not only its bar.
local function GetChartDay(chart, index)
	local day = chart.days[index]
	if not day then
		day = CreateFrame("Frame", nil, chart)
		day:SetMouseMotionEnabled(true)
		day.light = day:CreateTexture(nil, "BACKGROUND")
		day.light:SetAllPoints()
		day.light:SetColorTexture(0.45, 0.28, 0.08, 0.2)
		day.light:Hide()
		day.bar = day:CreateTexture(nil, "ARTWORK")
		day.bar:SetColorTexture(0.55, 0.32, 0.08)
		day.bar:SetPoint("BOTTOMLEFT")
		day.bar:SetPoint("BOTTOMRIGHT")
		day:SetScript("OnEnter", function(self)
			self.light:Show()
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:SetText(self.data.label)
			GameTooltip:AddLine(self.data.value and ns.Money(self.data.value) or "Not known", 1, 1, 1)
			GameTooltip:Show()
		end)
		day:SetScript("OnLeave", function(self)
			self.light:Hide()
			GameTooltip:Hide()
		end)
		chart.days[index] = day
	end
	return day
end

function CREATE.chart(rows)
	local chart = CreateFrame("Frame", nil, rows.parent)
	chart.days, chart.lines = {}, {}
	chart:SetHeight(CHART_HEIGHT + CHART_LABELS)
	local base = chart:CreateTexture(nil, "ARTWORK")
	base:SetColorTexture(0.36, 0.25, 0.14, 0.6)
	base:SetHeight(1)
	chart.base = base
	chart.from = ns.ui.AddText(chart, ns.Font("GameFontNormalSmall"), ns.ui.FADED_INK)
	chart.from:SetPoint("BOTTOMLEFT")
	chart.to = ns.ui.AddText(chart, ns.Font("GameFontNormalSmall"), ns.ui.FADED_INK)
	chart.to:SetPoint("BOTTOMRIGHT", -CHART_SCALE, 0)
	return chart
end

function FILL.chart(chart, entry, width)
	local days, highest = entry.chart, 1
	for _, data in ipairs(days) do
		highest = math.max(highest, data.value or 0)
	end
	local lineStep, top = ns.ChartScale(highest)
	local count = lineStep and math.floor(top / lineStep + 0.5) or 0
	for index = 1, count do
		local line, y = GetChartLine(chart, index), CHART_LABELS + index / count * CHART_HEIGHT
		line:ClearAllPoints()
		line:SetPoint("BOTTOMLEFT", 0, y)
		line:SetPoint("BOTTOMRIGHT", -CHART_SCALE, y)
		line.label:ClearAllPoints()
		line.label:SetPoint("RIGHT", chart, "BOTTOMRIGHT", 0, y)
		line.label:SetText(ShortMoney(index * lineStep))
		line:Show()
		line.label:Show()
	end
	for index = count + 1, #chart.lines do
		chart.lines[index]:Hide()
		chart.lines[index].label:Hide()
	end
	highest = top
	chart.base:ClearAllPoints()
	chart.base:SetPoint("BOTTOMLEFT", 0, CHART_LABELS)
	chart.base:SetPoint("BOTTOMRIGHT", count > 0 and -CHART_SCALE or 0, CHART_LABELS)
	local step = (width - (count > 0 and CHART_SCALE or 0)) / math.max(1, #days)
	for index, data in ipairs(days) do
		local day = GetChartDay(chart, index)
		day.data = data
		day:SetSize(step - CHART_GAP, CHART_HEIGHT)
		day:ClearAllPoints()
		day:SetPoint("BOTTOMLEFT", (index - 1) * step, CHART_LABELS)
		day.bar:SetHeight(math.max(1, (data.value or 0) / highest * CHART_HEIGHT))
		day.bar:SetShown((data.value or 0) > 0)
		day:Show()
	end
	for index = #days + 1, #chart.days do
		chart.days[index]:Hide()
	end
	chart:SetWidth(width)
	chart.from:SetText(days[1] and days[1].label or "")
	chart.to:SetText(days[1] and days[#days].label or "")
	return CHART_HEIGHT + CHART_LABELS + 10
end

function CREATE.name(rows)
	local link = CreateFrame("Button", nil, rows.parent)
	link.light = link:CreateTexture(nil, "HIGHLIGHT") -- a darker shade keeps the ink readable
	link.light:SetAllPoints()
	link.light:SetColorTexture(0.45, 0.28, 0.08, 0.15)
	link.selected = link:CreateTexture(nil, "BACKGROUND")
	link.selected:SetAllPoints()
	link.selected:SetColorTexture(0.45, 0.28, 0.08, 0.25)
	-- A quest for the faction you watch: a faint green wash, stronger at the edge.
	link.favor = link:CreateTexture(nil, "BACKGROUND")
	link.favor:SetAllPoints()
	link.favor:SetColorTexture(0.25, 0.55, 0.15, 0.1)
	link.favorEdge = link:CreateTexture(nil, "BORDER")
	link.favorEdge:SetPoint("TOPLEFT")
	link.favorEdge:SetPoint("BOTTOMLEFT")
	link.favorEdge:SetWidth(2)
	link.favorEdge:SetColorTexture(0.25, 0.55, 0.15, 0.55)
	link.icon = link:CreateTexture(nil, "ARTWORK")
	link.icon:SetSize(18, 18)
	link.icon:SetPoint("LEFT", 2, 0)
	-- A dungeon: its picture in a circle over the swirl of the game's dungeon icon (entry.glow).
	link.glow = link:CreateTexture(nil, "BACKGROUND")
	link.glow:SetSize(30, 30)
	link.glow:SetPoint("CENTER", link.icon)
	link.round = link:CreateMaskTexture()
	link.round:SetAtlas("CircleMaskScalable")
	link.round:SetAllPoints(link.icon)
	-- The gold dragon of elite creatures, on the icon of a quest that is not for one player alone.
	link.elite = link:CreateTexture(nil, "OVERLAY")
	link.elite:SetAtlas("nameplates-icon-elite-gold")
	link.elite:SetSize(12, 12)
	link.elite:SetPoint("BOTTOMRIGHT", link.icon, "BOTTOMRIGHT", 5, -3)
	-- A small mark in the icon's corner (entry.badge, an atlas): loot from a chest, not a creature.
	link.badge = link:CreateTexture(nil, "OVERLAY")
	link.badge:SetSize(11, 11)
	link.badge:SetPoint("BOTTOMRIGHT", link.icon, "BOTTOMRIGHT", 4, -3)
	-- A quest only during a holiday (the Darkmoon Faire, Winter Veil): the game's round calendar button, as on
	-- its minimap (the left half of the texture is the button at rest), in the icon's other corner.
	link.season = link:CreateTexture(nil, "OVERLAY")
	link.season:SetTexture("Interface\\Calendar\\UI-Calendar-Button")
	link.season:SetTexCoord(0, 0.390625, 0, 0.78125)
	link.season:SetSize(12, 12)
	link.season:SetPoint("BOTTOMLEFT", link.icon, "BOTTOMLEFT", -4, -3)
	link.seasonTip = CreateFrame("Frame", nil, link) -- hovered: "Seasonal", the holiday, and when it is back
	link.seasonTip:SetAllPoints(link.season)
	link.seasonTip:SetScript("OnEnter", function(self)
		local questID = link.entry and link.entry.questID
		local event = questID and (ns.QUEST_MAP[questID] or {}).event
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText("Seasonal")
		if type(event) == "string" then
			GameTooltip:AddLine(ns.EventWait(questID) or (event .. ": on now"), 1, 1, 1, true)
		end
		GameTooltip:Show()
	end)
	link.seasonTip:SetScript("OnLeave", GameTooltip_Hide)
	-- The others in your party on this quest: one group mark each, fanned like a small hand of cards.
	link.party = {}
	link.right = ns.ui.AddText(link, ns.Font("GameFontNormalSmall"), ns.ui.FADED_INK)
	link.right:SetPoint("TOPRIGHT", -4, -5)
	link.name = ns.ui.AddText(link, ns.Font("GameFontNormal"))
	link.name:SetPoint("TOPLEFT", 24, -4)
	link.name:SetPoint("TOPRIGHT", link.right, "TOPLEFT", -6, 1)
	link.sub = ns.ui.AddText(link, ns.Font("GameFontHighlightSmall"), ns.ui.FADED_INK)
	link.sub:SetPoint("TOPLEFT", 24, -19)
	link.sub:SetJustifyV("TOP") -- the lines it shows sit under the name, even when a third is cut off
	-- entry.meter = { done, total }: a thin bar under the name, as in a game's completion screen.
	link.meter = CreateFrame("StatusBar", nil, link)
	link.meter:SetHeight(METER_HEIGHT)
	link.meter:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
	link.meter:SetStatusBarColor(0.55, 0.32, 0.08)
	link.meter.back = link.meter:CreateTexture(nil, "BACKGROUND")
	link.meter.back:SetAllPoints()
	link.meter.back:SetColorTexture(0.16, 0.10, 0.05, 0.35)
	link.name:SetWordWrap(false)
	link.sub:SetWordWrap(true) -- a long line takes a second one rather than ending in "..."; the height is measured
	link.sub:SetMaxLines(2)
	link:SetScript("OnClick", function(self)
		-- Shift-click on a quest, with the chat box open, puts its link there, as the game's lists do.
		if self.entry.questID and IsModifiedClick("CHATLINK") and ns.LinkQuestToChat(self.entry.questID) then
			return
		end
		if ns.PreviewItem(self.entry.itemID) then -- ctrl-click: try it on
			return
		end
		if self.entry.onClick then
			self.entry.onClick()
		end
	end)
	link:SetScript("OnEnter", function(self)
		if self.entry.unknown then -- its colour while you look at it
			self.icon:SetDesaturated(false)
			self.glow:SetDesaturated(false)
		end
		local isCut = self.name:IsTruncated() or self.sub:IsTruncated()
		local hasParty = self.entry.questID and ns.PartyOn(self.entry.questID, self.entry.partyWithDone)
		if self.entry.onEnter then
			self.entry.onEnter(self)
			if isCut and GameTooltip:IsOwned(self) then -- the row's own tooltip, then the text the row cuts
				GameTooltip:AddLine(" ")
				GameTooltip:AddLine(self.entry.name, 1, 1, 1, true)
				if self.entry.sub then
					GameTooltip:AddLine(self.entry.sub, nil, nil, nil, true)
				end
				GameTooltip:Show()
			end
		elseif isCut then -- the whole text, when the row cuts it
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetText(self.entry.name, 1, 1, 1, 1, true)
			if self.entry.sub then
				GameTooltip:AddLine(self.entry.sub, nil, nil, nil, true)
			end
			GameTooltip:Show()
		end
		if hasParty then -- who else in the party is on it, under whatever the row shows
			if not GameTooltip:IsOwned(self) then
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
				GameTooltip:SetText(self.entry.name, 1, 1, 1, 1, true)
			end
			ns.AddPartyLines(GameTooltip, self.entry.questID, self.entry.partyWithDone)
			GameTooltip:Show()
		end
	end)
	link:SetScript("OnLeave", function(self)
		self.icon:SetDesaturated(self.entry.gray or self.entry.unknown or false)
		ns.TintForStanding(self.icon, self.entry.gray and self.entry.needsStanding, nil, self.entry.gray)
		self.glow:SetDesaturated(not self.entry.glow and (self.entry.gray or self.entry.unknown) or false) -- a lone swirl, as filled
		GameTooltip_Hide()
	end)
	link.pin = CreateFrame("Button", nil, link)
	link.pin:SetSize(PIN_ROOM, 24)
	link.pin:SetPoint("TOPRIGHT", 0, -2)
	link.pin.icon = link.pin:CreateTexture(nil, "ARTWORK")
	link.pin.icon:SetSize(16, 16)
	link.pin.icon:SetPoint("CENTER")
	link.pin:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
	link.pin:SetScript("OnClick", function()
		link.entry.onMap()
	end)
	link.pin:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText("Show on the map")
		GameTooltip:Show()
	end)
	link.pin:SetScript("OnLeave", GameTooltip_Hide)
	return link
end

local SWIRLS = { Dungeon = true, Raid = true }

function FILL.name(link, entry, width)
	link.entry = entry
	link:SetWidth(width)
	-- entry.indent: a row that belongs to the one above it (a quest under its chain) sits further in.
	local x = (entry.indent or 0) * 18
	link.icon:SetPoint("LEFT", 2 + x, 0)
	link.name:SetPoint("TOPLEFT", 24 + x, -4)
	-- A quest's level, the [..] before its title, in the game's difficulty colour; the title in ink.
	local color = entry.levelColor
	link.name:SetText(color and entry.name:gsub("^(%b[])", ("|cff%02x%02x%02x%%1|r"):format(math.floor(color[1] * 255), math.floor(color[2] * 255), math.floor(color[3] * 255)), 1) or entry.name)
	link.name:SetTextColor(unpack(ns.ui.INK))
	link.sub:SetText(entry.sub or "")
	link.right:SetText(entry.right or "")
	link.right:SetPoint("TOPRIGHT", entry.onMap and -PIN_ROOM - 4 or -4, -5)
	link.pin:SetShown(entry.onMap ~= nil)
	if entry.onMap then
		link.pin.icon:SetAtlas(entry.isOnMap and "Waypoint-MapPin-Tracked" or "Waypoint-MapPin-Untracked")
	end
	-- The game's dungeon and raid swirls are small in their art: alone, with no picture of the place,
	-- one is drawn as large as the swirl behind a picture, so every dungeon row looks the same size.
	local swirl = not entry.glow and not entry.texture and SWIRLS[entry.icon] and entry.icon or nil
	link.icon:SetShown((entry.icon ~= nil or entry.texture ~= nil) and not swirl)
	-- gray: a quest state; unknown: a recipe or spell you do not have yet, gray until hovered.
	link.icon:SetDesaturated(entry.gray or entry.unknown or false)
	ns.TintForStanding(link.icon, entry.gray and entry.needsStanding, nil, entry.gray)
	link.elite:SetShown(entry.isElite or false)
	link.badge:SetShown(entry.badge ~= nil)
	link.season:SetShown(entry.questID ~= nil and type((ns.QUEST_MAP[entry.questID] or {}).event) == "string")
	link.seasonTip:SetShown(link.season:IsShown())
	local party = entry.questID and ns.PartyOn(entry.questID, entry.partyWithDone) or {}
	for index = 1, math.max(#party, #link.party) do
		local mark = link.party[index]
		if party[index] and index <= 4 then
			if not mark then
				mark = link:CreateTexture(nil, "OVERLAY", nil, 7 - index) -- the first on top
				mark:SetAtlas("questlog-questtypeicon-group")
				mark:SetSize(11, 11)
				mark:SetPoint("TOPRIGHT", link.icon, "TOPRIGHT", 4 - (index - 1) * 3, 4) -- clear of the name
				link.party[index] = mark
			end
			mark:Show()
		elseif mark then
			mark:Hide()
		end
	end
	if entry.badge then
		link.badge:SetAtlas(entry.badge)
	end
	link.glow:SetShown(entry.glow ~= nil or swirl ~= nil)
	link.glow:SetDesaturated(swirl ~= nil and (entry.gray or entry.unknown) or false)
	link.icon:SetSize(entry.glow and 15 or 18, entry.glow and 15 or 18) -- inside the swirl
	if swirl then
		link.glow:SetAtlas(swirl)
	end
	if entry.glow then
		link.glow:SetAtlas(entry.glow)
		link.icon:AddMaskTexture(link.round)
	else
		link.icon:RemoveMaskTexture(link.round)
	end
	if entry.icon then
		link.icon:SetTexCoord(0, 1, 0, 1)
		link.icon:SetAtlas(entry.icon)
	elseif entry.texture then
		link.icon:SetTexture(entry.texture)
		link.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93) -- without the border of item icons
	end
	link:SetAlpha(entry.dim and 0.6 or 1)
	link.selected:SetShown(entry.selected or false)
	link.favor:SetShown(entry.favored or false)
	link.favorEdge:SetShown(entry.favored or false)
	link:SetMouseClickEnabled(entry.onClick ~= nil)
	link.light:SetAlpha(entry.onClick and 1 or 0)
	-- Measured, so a larger text size in the settings still fits; never smaller than the usual row.
	local nameHeight = link.name:GetStringHeight()
	local meterRoom = 0
	link.meter:SetShown(entry.meter ~= nil)
	if entry.meter then
		link.meter:SetPoint("TOPLEFT", 24 + x, -(nameHeight + 7))
		link.meter:SetPoint("TOPRIGHT", -4, -(nameHeight + 7))
		link.meter:SetMinMaxValues(0, math.max(entry.meter[2], 1))
		link.meter:SetValue(entry.meter[1])
		meterRoom = METER_HEIGHT + 4
	end
	-- The width is given, not left to the anchors, so the text is measured as it will be drawn: a row
	-- laid out before the page is would measure two lines as one, and the next row would cover the second.
	link.sub:ClearAllPoints()
	link.sub:SetPoint("TOPLEFT", 24 + x, -(nameHeight + 6 + meterRoom))
	link.sub:SetWidth(width - 24 - x - (entry.onMap and PIN_ROOM + 4 or 4)) -- clear of the map pin
	local subHeight = 0
	if entry.sub then
		subHeight = link.sub:GetStringHeight() -- at most the two lines shown, the second ending in "..." when cut
		link.sub:SetHeight(subHeight)
	end
	local height = entry.sub and math.max(LINK_HEIGHT, nameHeight + meterRoom + subHeight + 12) or math.max(SHORT_LINK_HEIGHT, nameHeight + meterRoom + 9)
	link:SetHeight(height)
	return height
end

-- A framed panel: picture, name and line, a bar, and tiles of figures. Tiles wrap two or four to a row.
local CARD_PAD, CARD_ART, TILE_HEIGHT, TILE_ICON, CARD_BAR = 10, 40, 42, 26, 14

local function ShowTileTip(tile)
	local data = tile.data
	if not data.tip then
		return
	end
	GameTooltip:SetOwner(tile, "ANCHOR_RIGHT")
	GameTooltip:SetText(data.label and (data.value .. " " .. data.label) or data.value)
	for _, line in ipairs(data.tip) do
		GameTooltip:AddLine(line, 1, 1, 1, true)
	end
	if data.onClick then
		GameTooltip:AddLine("Click to open", 0.5, 0.8, 1)
	end
	GameTooltip:Show()
end

local function GetTile(card, index)
	local tile = card.tiles[index]
	if not tile then
		tile = CreateFrame("Button", nil, card)
		tile:SetHeight(TILE_HEIGHT)
		tile.light = tile:CreateTexture(nil, "HIGHLIGHT")
		tile.light:SetAllPoints()
		tile.light:SetColorTexture(0.45, 0.28, 0.08, 0.15)
		tile.icon = tile:CreateTexture(nil, "ARTWORK")
		tile.icon:SetSize(TILE_ICON, TILE_ICON)
		tile.icon:SetPoint("LEFT", 4, 0)
		tile.value = ns.ui.AddText(tile, ns.Font("GameFontNormalLarge"))
		tile.value:SetPoint("TOPLEFT", TILE_ICON + 10, -5)
		tile.value:SetPoint("TOPRIGHT", -2, -5)
		tile.value:SetWordWrap(false)
		tile.label = ns.ui.AddText(tile, ns.Font("GameFontHighlightSmall"), ns.ui.FADED_INK)
		tile.label:SetPoint("TOPLEFT", TILE_ICON + 10, -24)
		tile.label:SetPoint("TOPRIGHT", -2, -24)
		tile.label:SetWordWrap(false)
		tile:SetScript("OnEnter", ShowTileTip)
		tile:SetScript("OnLeave", GameTooltip_Hide)
		tile:SetScript("OnClick", function(self)
			if self.data.onClick then
				self.data.onClick()
			end
		end)
		card.tiles[index] = tile
	end
	return tile
end

function CREATE.card(rows)
	local card = CreateFrame("Frame", nil, rows.parent)
	local back = card:CreateTexture(nil, "BACKGROUND")
	back:SetAllPoints()
	back:SetColorTexture(0.45, 0.28, 0.08, 0.10)
	for _, side in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" }, { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
		local line = card:CreateTexture(nil, "BORDER")
		line:SetColorTexture(0.45, 0.30, 0.12, 0.7)
		line:SetPoint(side[1])
		line:SetPoint(side[2])
		-- One pixel of the screen exactly: a line of one interface unit can fall between pixels and fade.
		local SetThickness = side[1]:sub(1, 3) == side[2]:sub(1, 3) and "SetHeight" or "SetWidth"
		if PixelUtil then
			PixelUtil[SetThickness](line, 1)
		else
			line[SetThickness](line, 1)
		end
	end
	card.tiles = {}
	card.rows = rows
	card.foldButton = CreateFrame("Button", nil, card) -- in the top right corner of the frame
	card.foldButton:SetSize(14, 14)
	card.foldButton:SetPoint("TOPRIGHT", -4, -4)
	card.foldButton.rows = rows
	card.foldButton.art = card.foldButton:CreateTexture(nil, "ARTWORK")
	card.foldButton.art:SetAllPoints()
	card.foldButton:SetScript("OnClick", ToggleFold)
	card.foldButton:SetScript("OnEnter", function(self)
		self.art:SetAlpha(1)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText(ns.IsFolded(self.foldKey) and "Unfold" or "Fold away")
		GameTooltip:Show()
	end)
	card.foldButton:SetScript("OnLeave", function(self)
		self.art:SetAlpha(0.45)
		GameTooltip_Hide()
	end)
	card.art = card:CreateTexture(nil, "ARTWORK")
	card.art:SetSize(CARD_ART, CARD_ART)
	card.art:SetPoint("TOPLEFT", CARD_PAD, -CARD_PAD)
	card.ring = card:CreateTexture(nil, "OVERLAY")
	card.ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	-- The ring is drawn off-centre in its 64 px file: its middle at (21, 20), its opening 22 across.
	-- The portrait is made 25 of the file's pixels wide, a little more than the opening, so its edge
	-- tucks just under the ring; placed middle on middle at any scale.
	local ringSize = CARD_ART * 64 / 25
	card.ring:SetSize(ringSize, ringSize)
	card.ring:SetPoint("TOPLEFT", card.art, "CENTER", -ringSize * 21 / 64, ringSize * 20 / 64)
	-- The ring's band is a fifth too thick for the page: the portrait is drawn again over the band's inner
	-- edge, cut by the game's round mask. Measured in the game: the mask's circle is 85% of its square,
	-- and the opening's true middle is (20.45, 19), not (21, 20).
	card.face = card:CreateTexture(nil, "OVERLAY", nil, 1)
	card.face:SetSize(CARD_ART, CARD_ART)
	card.face:SetPoint("CENTER", card.ring, "TOPLEFT", ringSize * 20.45 / 64, -ringSize * 19 / 64)
	card.faceMask = card:CreateMaskTexture()
	card.faceMask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	card.faceMask:SetSize(CARD_ART * 26.6 / 25, CARD_ART * 26.6 / 25)
	card.faceMask:SetPoint("CENTER", card.face)
	card.face:AddMaskTexture(card.faceMask)
	card.name = ns.ui.AddText(card, ns.Font("GameFontNormalLarge"))
	card.name:SetPoint("TOPLEFT", CARD_PAD + CARD_ART + 10, -CARD_PAD - 3)
	card.name:SetPoint("TOPRIGHT", -CARD_PAD - 14, -CARD_PAD - 3)
	card.name:SetWordWrap(false)
	card.sub = ns.ui.AddText(card, ns.Font("GameFontHighlightSmall"), ns.ui.FADED_INK)
	card.sub:SetPoint("TOPLEFT", CARD_PAD + CARD_ART + 10, -CARD_PAD - 24)
	card.sub:SetPoint("TOPRIGHT", -CARD_PAD, -CARD_PAD - 24)
	card.sub:SetWordWrap(false)
	card.bars = {}
	return card
end

-- The tooltip of a card's bar, at the mouse. tip (or a function giving it) is a list of lines:
-- text, or { text, value = right-hand text, color = { r, g, b }, isHeading, isNote }.
function ShowBarTip(bar)
	local tip = bar.data.tip
	if not tip then
		return
	end
	GameTooltip:SetOwner(bar, "ANCHOR_CURSOR")
	for _, line in ipairs(type(tip) == "function" and tip() or tip) do
		line = type(line) == "table" and line or { line }
		local r, g, b = 1, 1, 1
		if line.color then
			r, g, b = unpack(line.color)
		elseif line.isHeading then
			r, g, b = NORMAL_FONT_COLOR:GetRGB()
		elseif line.isNote then
			r, g, b = 0.7, 0.7, 0.7
		end
		if line.value then
			local labelR, labelG, labelB = NORMAL_FONT_COLOR:GetRGB()
			GameTooltip:AddDoubleLine(line[1], line.value, labelR, labelG, labelB, r, g, b)
		else
			GameTooltip:AddLine(line[1], r, g, b, line.isNote or false)
		end
	end
	if bar.data.onClick then
		GameTooltip:AddLine("Click to open", 0.5, 0.8, 1)
	end
	GameTooltip:Show()
end

local function GetBar(card, index)
	if card.bars[index] then
		return card.bars[index]
	end
	local bar = CreateFrame("StatusBar", nil, card)
	bar:SetHeight(CARD_BAR)
	bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
	local back = bar:CreateTexture(nil, "BACKGROUND")
	back:SetAllPoints()
	back:SetColorTexture(0.16, 0.10, 0.05, 0.75)
	bar.extra = bar:CreateTexture(nil, "BORDER") -- rested: the part of the bar that goes twice as fast
	bar.extra:SetColorTexture(0.25, 0.45, 0.85, 0.55)
	bar.label = bar:CreateFontString(nil, "OVERLAY", ns.Font("GameFontHighlightSmall"))
	bar.label:SetPoint("CENTER")
	bar.label:SetTextColor(unpack(BAR_TEXT))
	bar:EnableMouse(true)
	bar:SetScript("OnEnter", ShowBarTip)
	bar:SetScript("OnLeave", GameTooltip_Hide)
	bar:SetScript("OnMouseUp", function(self)
		if self.data.onClick then
			self.data.onClick()
		end
	end)
	card.bars[index] = bar
	return bar
end

function FILL.card(card, entry, width)
	local data = entry.card
	card:SetWidth(width)
	card.foldButton.foldKey = "card " .. FoldKey(data.fold or data.name)
	local isFolded = ns.IsFolded(card.foldButton.foldKey)
	card.foldButton.isFolded = isFolded
	SetFoldArt(card.foldButton.art, isFolded)
	card.foldButton.art:SetAlpha(0.45) -- as faint as the other fold buttons
	local hasArt = data.portrait ~= nil
	card.art:SetShown(hasArt)
	card.ring:SetShown(hasArt and data.isRound or false)
	card.face:SetShown(hasArt and data.isRound and SetPortraitTexture ~= nil or false)
	if hasArt then
		card.art:SetTexCoord(0, 1, 0, 1)
		if data.isRound and SetPortraitTexture then
			SetPortraitTexture(card.art, data.portrait)
			SetPortraitTexture(card.face, data.portrait)
		elseif data.isAtlas then
			card.art:SetAtlas(data.portrait)
		else
			card.art:SetTexture(data.portrait)
			card.art:SetTexCoord(0.07, 0.93, 0.07, 0.93)
		end
	end
	local left = hasArt and CARD_PAD + CARD_ART + 10 or CARD_PAD
	card.name:SetText(data.name or "")
	card.sub:SetText(data.sub or "")
	local nameHeight = card.name:GetStringHeight()
	card.name:SetPoint("TOPLEFT", left, -CARD_PAD - 3)
	card.sub:SetPoint("TOPLEFT", left, -CARD_PAD - nameHeight - 6)
	card.sub:SetPoint("TOPRIGHT", -CARD_PAD, -CARD_PAD - nameHeight - 6)
	local textHeight = nameHeight + 6 + (data.sub and card.sub:GetStringHeight() or 0)
	local y = CARD_PAD + math.max((hasArt or data.sub) and CARD_ART + 6 or 26, textHeight + 6)
	local bars = isFolded and {} or data.bars or { data.bar }
	for index, info in ipairs(bars) do
		local bar, inner = GetBar(card, index), width - 2 * CARD_PAD
		bar.data = info
		bar:ClearAllPoints()
		bar:SetPoint("TOPLEFT", CARD_PAD, -y)
		bar:SetWidth(inner)
		bar:SetStatusBarColor(unpack(info.color or { 0.55, 0.32, 0.08 }))
		bar:SetMinMaxValues(0, math.max(info.max, 1))
		bar:SetValue(info.value)
		bar.label:SetText(info.label or "")
		local from, to = info.value / math.max(info.max, 1), math.min(1, (info.value + (info.extra or 0)) / math.max(info.max, 1))
		bar.extra:SetShown(to > from)
		bar.extra:ClearAllPoints()
		bar.extra:SetPoint("TOPLEFT", from * inner, 0)
		bar.extra:SetPoint("BOTTOMLEFT", from * inner, 0)
		bar.extra:SetWidth(math.max(1, (to - from) * inner))
		bar:Show()
		y = y + CARD_BAR + 6
	end
	for index = #bars + 1, #card.bars do
		card.bars[index]:Hide()
	end
	local tiles = not isFolded and data.tiles or {}
	-- Four figures a row when the widest one fits in a quarter, else two: a larger text size
	-- would cut them short.
	local widest = 0
	for index, info in ipairs(tiles) do
		local tile = GetTile(card, index)
		tile.value:SetText(info.value)
		tile.label:SetText(info.label or "")
		for _, text in ipairs({ tile.value, tile.label }) do
			widest = math.max(widest, text.GetUnboundedStringWidth and text:GetUnboundedStringWidth() or text:GetStringWidth())
		end
	end
	local columns = (width - 2 * CARD_PAD) / 4 >= widest + TILE_ICON + 14 and 4 or 2
	local tileWidth = (width - 2 * CARD_PAD) / columns
	local tileHeight = TILE_HEIGHT
	for index, info in ipairs(tiles) do -- measured first, so a larger text size still fits
		local tile = GetTile(card, index)
		tile.value:SetText(info.value)
		tile.label:SetText(info.label or "")
		local valueHeight = tile.value:GetStringHeight()
		tile.label:SetPoint("TOPLEFT", TILE_ICON + 10, -(valueHeight + 8))
		tile.label:SetPoint("TOPRIGHT", -2, -(valueHeight + 8))
		tileHeight = math.max(tileHeight, valueHeight + tile.label:GetStringHeight() + 16)
	end
	for index, info in ipairs(tiles) do
		local tile = GetTile(card, index)
		tile.data = info
		tile:SetSize(tileWidth, tileHeight)
		tile:ClearAllPoints()
		tile:SetPoint("TOPLEFT", CARD_PAD + (index - 1) % columns * tileWidth, -y - math.floor((index - 1) / columns) * tileHeight)
		tile.icon:SetTexture(info.texture)
		tile.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
		tile.icon:SetDesaturated(info.dim or false)
		tile:SetAlpha(info.dim and 0.65 or 1)
		tile:SetMouseClickEnabled(info.onClick ~= nil)
		tile.light:SetAlpha((info.onClick or info.tip) and 1 or 0)
		tile:Show()
	end
	for index = #tiles + 1, #card.tiles do
		card.tiles[index]:Hide()
	end
	y = y + math.ceil(#tiles / columns) * tileHeight + CARD_PAD - 4
	card:SetHeight(y)
	return y + 12
end

-- { grid = { { itemID, texture, count, quality, link, dim } or false, ... } }: slots as a bag shows
-- them, false for an empty one. Pointing at one shows the item's tooltip; a click looks it up.
local SLOT_SIZE, SLOT_GAP = 34, 3

local function ShowSlotTip(slot)
	local data = slot.data
	if not data then
		return
	end
	ns.ItemTooltipOwner(slot)
	if data.link then
		GameTooltip:SetHyperlink(data.link) -- with its enchant and random suffix
	else
		GameTooltip:SetItemByID(data.itemID)
	end
	GameTooltip:Show()
end

local function GetSlot(grid, index)
	if grid.slots[index] then
		return grid.slots[index]
	end
	local slot = CreateFrame("Button", nil, grid)
	slot:SetSize(SLOT_SIZE, SLOT_SIZE)
	slot.empty = slot:CreateTexture(nil, "BACKGROUND")
	slot.empty:SetTexture("Interface\\PaperDoll\\UI-Backpack-EmptySlot")
	slot.empty:SetAllPoints()
	slot.icon = slot:CreateTexture(nil, "ARTWORK")
	slot.icon:SetAllPoints()
	slot.border = slot:CreateTexture(nil, "OVERLAY")
	slot.border:SetTexture("Interface\\Common\\WhiteIconFrame")
	slot.border:SetAllPoints()
	slot.count = slot:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
	slot.count:SetPoint("BOTTOMRIGHT", -2, 2)
	slot:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
	slot:SetScript("OnEnter", ShowSlotTip)
	slot:SetScript("OnLeave", GameTooltip_Hide)
	slot:SetScript("OnClick", function(self)
		if self.data and not ns.PreviewItem(self.data.itemID, self.data.link) then
			ns.OpenLore("item", self.data.itemID)
		end
	end)
	grid.slots[index] = slot
	return slot
end

function CREATE.grid(rows)
	local grid = CreateFrame("Frame", nil, rows.parent)
	grid.slots = {}
	local back = grid:CreateTexture(nil, "BACKGROUND") -- the bag's dark cloth behind the slots
	back:SetAllPoints()
	back:SetColorTexture(0.16, 0.10, 0.05, 0.85)
	return grid
end

function FILL.grid(grid, entry, width)
	local cells = entry.grid
	local columns = math.max(1, math.floor((width - SLOT_GAP) / (SLOT_SIZE + SLOT_GAP)))
	local inner = columns * (SLOT_SIZE + SLOT_GAP) + SLOT_GAP
	for index, data in ipairs(cells) do
		local slot = GetSlot(grid, index)
		slot.data = data or nil
		slot:ClearAllPoints()
		slot:SetPoint("TOPLEFT", SLOT_GAP + (index - 1) % columns * (SLOT_SIZE + SLOT_GAP), -SLOT_GAP - math.floor((index - 1) / columns) * (SLOT_SIZE + SLOT_GAP))
		slot.icon:SetShown(data ~= false)
		slot.count:SetText(data and (data.count or 1) > 1 and data.count or "")
		local color = data and (data.quality or 1) >= 2 and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[data.quality]
		slot.border:SetShown(color and true or false)
		if data then
			slot.icon:SetTexture(data.texture or (data.itemID and C_Item.GetItemIconByID(data.itemID))) -- the item's own icon, loaded or not
			slot.icon:SetDesaturated(data.dim or false)
			slot:SetAlpha(data.dim and 0.35 or 1)
		else
			slot:SetAlpha(1)
		end
		if color then
			slot.border:SetVertexColor(color.r, color.g, color.b)
		end
		slot:EnableMouse(data ~= false)
		slot:Show()
	end
	for index = #cells + 1, #grid.slots do
		grid.slots[index]:Hide()
	end
	local height = math.ceil(#cells / columns) * (SLOT_SIZE + SLOT_GAP) + SLOT_GAP
	grid:SetSize(inner, math.max(height, 1))
	return height + 10
end

local KINDS = { "title", "heading", "subheading", "text", "bar", "chart", "card", "grid", "map", "picture", "name" }

-- A small map in the page (Preview.lua): entry.map = { key, spots = { spot, [spot.key] = spot } }.
-- It keeps its place and zoom while the key stays the same.
local MAP_WIDTH = 460 -- wider pages centre it

function CREATE.map(rows)
	local holder = CreateFrame("Frame", nil, rows.parent)
	holder.preview = ns.CreatePreview(holder, function() end)
	holder.preview:SetPoint("TOP")
	-- A map in a scrolling page: the wheel scrolls the page, Ctrl and the wheel zoom the map.
	local view = holder.preview.view
	local zoom = view and view:GetScript("OnMouseWheel")
	if zoom then
		view:SetScript("OnMouseWheel", function(self, delta)
			local scroll = rows.parent:GetParent()
			local scrollWheel = scroll and scroll:GetScript("OnMouseWheel")
			if IsControlKeyDown() or not scrollWheel then
				zoom(self, delta)
			else
				scrollWheel(scroll, delta)
			end
		end)
	end
	return holder
end

function FILL.map(holder, entry, width)
	local inner = math.min(width, MAP_WIDTH)
	local height = ns.PreviewHeight(inner)
	holder:SetSize(width, height)
	local preview = holder.preview
	if math.floor(preview:GetWidth()) ~= math.floor(inner) then
		preview:Resize(inner, height)
	end
	if not preview:ShowSpots(entry.map.key, "", entry.map.spots, entry.map.first) then
		return 0
	end
	return height + 10
end

-- A painting in the page: entry.picture = a texture file, shown square in a thin dark frame.
local PICTURE_SIZE = 220

function CREATE.picture(rows)
	local holder = CreateFrame("Frame", nil, rows.parent)
	holder.frame = holder:CreateTexture(nil, "BORDER")
	holder.frame:SetColorTexture(0.24, 0.15, 0.07, 0.9) -- the brown of the book's own frames
	holder.art = holder:CreateTexture(nil, "ARTWORK")
	return holder
end

function FILL.picture(holder, entry, width)
	local size = math.min(width - 8, PICTURE_SIZE)
	holder:SetSize(width, size + 4)
	holder.frame:ClearAllPoints()
	holder.frame:SetPoint("TOP", 0, 0)
	holder.frame:SetSize(size + 4, size + 4)
	holder.art:ClearAllPoints()
	holder.art:SetPoint("CENTER", holder.frame)
	holder.art:SetSize(size, size)
	holder.art:SetTexture(entry.picture)
	return size + 14
end

local function KindOf(entry)
	for _, kind in ipairs(KINDS) do
		if entry[kind] then
			return kind
		end
	end
end

-- Draws entries from y down and returns the next free y. Parts are reused.
local function Fill(rows, entries, y)
	rows.entries = entries
	local used, isSkipping = {}, false
	for _, entry in ipairs(entries) do
		local kind = KindOf(entry)
		if kind == "heading" or kind == "title" then -- a folded heading hides what comes up to the next
			isSkipping = false
		end
		if not isSkipping then
			used[kind] = (used[kind] or 0) + 1
			local pool = rows.pools[kind]
			local part = pool[used[kind]]
			if not part then
				part = CREATE[kind](rows)
				pool[used[kind]] = part
			end
			part:Show()
			part:ClearAllPoints()
			part:SetPoint("TOPLEFT", 0, -y - (kind == "card" and 2 or 0)) -- clear of the title above
			y = y + FILL[kind](part, entry, rows.width)
			isSkipping = kind == "heading" and part.isFolded
		end
	end
	for kind, pool in pairs(rows.pools) do
		for index = (used[kind] or 0) + 1, #pool do
			pool[index]:Hide()
		end
	end
	return y
end

function ns.CreateRows(parent, width)
	local rows = { parent = parent, width = width, pools = {}, Fill = Fill }
	for _, kind in ipairs(KINDS) do
		rows.pools[kind] = {}
	end
	return rows
end

-- The game only hides an unused scroll bar after the size of the page has changed.
function ns.UpdateScrollBar(scroll, contentHeight)
	local isNeeded = contentHeight > scroll:GetHeight() + 1
	scroll.ScrollBar:SetShown(isNeeded)
	if not isNeeded then
		scroll:SetVerticalScroll(0)
	end
end

-- How a list is sorted and what it shows, kept for every character: { sort, isReversed, hidden = { [key] = true } }.
-- defaultHidden: parts that start hidden, { [key] = true }.
function ns.ListChoices(key, defaultSort, defaultHidden)
	JournalDB = JournalDB or {}
	JournalDB.lists = JournalDB.lists or {}
	local choices = JournalDB.lists[key]
	if not choices then
		choices = { sort = defaultSort, hidden = CopyTable(defaultHidden or {}) }
		JournalDB.lists[key] = choices
	end
	return choices
end

-- "Sort by" in a list's menu: options = { { key, title } }. onChange runs after a pick.
function ns.MenuSorts(root, choices, options, onChange, canReverse)
	root:CreateTitle("Sort by")
	for _, option in ipairs(options) do
		root:CreateRadio(option.title, function()
			return choices.sort == option.key
		end, function()
			choices.sort = option.key
			onChange()
		end)
	end
	if canReverse ~= false then
		root:CreateCheckbox("Reverse order", function()
			return choices.isReversed or false
		end, function()
			choices.isReversed = not choices.isReversed
			onChange()
		end)
	end
end

-- "Show" in a list's menu: a tick for each part, then all of them on or off at once.
function ns.MenuShows(root, choices, options, onChange)
	root:CreateTitle("Show")
	for _, option in ipairs(options) do
		root:CreateCheckbox(option.title, function()
			return not choices.hidden[option.key]
		end, function()
			choices.hidden[option.key] = not choices.hidden[option.key] or nil
			onChange()
		end)
	end
	root:CreateDivider()
	root:CreateButton("Show all", function()
		choices.hidden = {}
		onChange()
	end)
	root:CreateButton("Hide all", function()
		for _, option in ipairs(options) do
			choices.hidden[option.key] = true
		end
		onChange()
	end)
end

-- Sorts a list by the chosen order: orders = { [key] = function(a, b) return a before b end }.
-- Equal entries keep the order they came in.
function ns.SortBy(list, choices, orders)
	local order = orders[choices.sort]
	if not order then
		return list
	end
	local position = {}
	for index, entry in ipairs(list) do
		position[entry] = index
	end
	table.sort(list, function(a, b)
		local first, second = a, b
		if choices.isReversed then
			first, second = b, a
		end
		if order(first, second) then
			return true
		elseif order(second, first) then
			return false
		end
		return position[a] < position[b]
	end)
	return list
end

-- The mouse wheel moves a few rows a notch (Scroll speed in the settings), not the game
-- template's half a page.
local WHEEL_ROW = 32
function ns.SetWheel(scroll)
	scroll:SetScript("OnMouseWheel", function(self, delta)
		local step = ns.Setting("scrollRows") * WHEEL_ROW * ns.Setting("textSize") / 100
		local value = math.max(0, math.min(self:GetVerticalScrollRange(), self:GetVerticalScroll() - delta * step))
		local bar = rawget(self, "ScrollBar") -- the template's own bar, a plain field of the frame
		if bar then
			bar:SetValue(value) -- the bar moves the page, and stays in step with it
		else
			self:SetVerticalScroll(value)
		end
	end)
end

-- Rows in a scrolling area. Filling it with the same key keeps the position.
local INNER_BAR = 24 -- a scroll bar and its small button, out of an inner column's width

function ns.CreateFlow(parent)
	local scroll = CreateFrame("ScrollFrame", nil, parent, "UIPanelScrollFrameTemplate")
	scroll.scrollBarHideable = 1
	ns.SetWheel(scroll)
	local content = CreateFrame("Frame", nil, scroll)
	content:SetSize(1, 1)
	scroll:SetScrollChild(content)
	local flow = { scroll = scroll, rows = ns.CreateRows(content, 1) }
	function flow.Fill(self, entries, key)
		local height = math.max(1, self.rows:Fill(entries, 0))
		content:SetHeight(height)
		ns.UpdateScrollBar(scroll, height)
		if key ~= self.key then
			self.key = key
			scroll:SetVerticalScroll(0)
		end
	end
	-- A small button above the scroll bar's top button, in the scroll bar's own gutter, opening this
	-- list's own menu. build(root) fills it, see ns.MenuSorts and ns.MenuShows. tip: what it does here.
	function flow.SetMenu(self, build, tip)
		if not self.menuButton then
			local button = CreateFrame("DropdownButton", nil, scroll) -- hidden with its list
			button:SetSize(18, 16) -- the scroll bar's buttons
			button:SetNormalAtlas("UI-QuestTrackerButton-Filter")
			button:SetPushedAtlas("UI-QuestTrackerButton-Filter-Pressed")
			button:SetHighlightAtlas("UI-QuestTrackerButton-Filter", "ADD")
			button:GetHighlightTexture():SetAlpha(0.4)
			button:SetPoint("TOPLEFT", scroll, "TOPRIGHT", 5, 0)
			scroll.ScrollBar:SetPoint("TOPLEFT", scroll, "TOPRIGHT", 6, -36) -- room for it above the bar
			button:HookScript("OnEnter", function(owner)
				GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
				GameTooltip:SetText(owner.tip)
				GameTooltip:Show()
			end)
			button:HookScript("OnLeave", GameTooltip_Hide)
			self.menuButton = button
		end
		self.menuButton.tip = tip or "Arrange this list"
		self.menuButton:SetupMenu(function(_, root)
			build(root)
		end)
	end

	-- Scrolls just enough to bring the selected row into view (a pick made elsewhere, on a map).
	function flow.ShowSelected(self)
		local top = content:GetTop()
		for _, link in ipairs(self.rows.pools.name or {}) do
			if link:IsShown() and link.entry and link.entry.selected and top and link:GetTop() then
				local from = top - link:GetTop()
				local to = from + (link:GetHeight() or 0)
				local value, seen = scroll:GetVerticalScroll(), scroll:GetHeight()
				if from < value or to > value + seen then
					local range = scroll:GetVerticalScrollRange()
					scroll:SetVerticalScroll(math.max(0, math.min(range, from - math.floor(seen / 3))))
				end
				return
			end
		end
	end

	-- Puts the flow in a column of a page, see PlaceColumn. Fill it again afterwards.
	function flow.Place(self, side, index, count, ...)
		local width, height = ns.ui.PlaceColumn(scroll, side, index, count, ...)
		if index < count then -- an inner column: the gap beside it is too narrow for the bar, it takes room of its own
			width = width - INNER_BAR
		end
		scroll:SetSize(width, height) -- the scroll bar hangs in the margin: every page's text lines up
		content:SetWidth(width)
		self.rows.width = width
	end
	return flow
end
