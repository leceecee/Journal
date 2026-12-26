-- One quest, drawn like the game's own quest log page. A quest that is not in the
-- log is shown on grey parchment, with everything the database knows about it.
local _, ns = ...

-- Where a quest is picked up, as a place Track keeps for "To pick up".
local function PickUpSpot(questID)
	for _, spot in ipairs(ns.QuestSpots(questID)) do
		if spot.title == "Pick up" then
			return spot
		end
	end
end

local PADDING = 12
local BUTTON_ROW = 24
local ITEM_COLUMN, ITEM_ROW = 196, 38
local MIN_TEXT_HEIGHT = 220 -- the location map gives way to the quest text
local REWARD_TEXT = { 0.95, 0.84, 0.62 } -- readable on the dark rewards panel
local DONE_COLOR = "|cff4a4a4a"
local MAX_REWARD_TRIES = 5

local rewardCache = {} -- [questID] = { tries, isLoaded, choices, items, xp, money }

-- Some reward calls only answer for the selected quest, so select it briefly.
local function ReadRewards(questID)
	local rewards = rewardCache[questID] or { tries = 0 }
	if rewards.isLoaded or rewards.tries >= MAX_REWARD_TRIES then
		return rewards
	end
	rewardCache[questID] = rewards
	rewards.tries = rewards.tries + 1
	rewards.isLoaded = true
	rewards.choices, rewards.items, rewards.xp, rewards.money = {}, {}, 0, 0
	if not C_QuestLog.ShouldShowQuestRewards(questID) then
		rewards.isLoaded = false
		return rewards
	end

	local function Add(list, name, icon, count, quality, itemID)
		if name and name ~= "" then
			table.insert(list, { name = name, icon = icon, count = count, quality = quality, itemID = itemID })
		else
			rewards.isLoaded = false -- the server has not sent this item yet
		end
	end

	local previous = C_QuestLog.GetSelectedQuest()
	C_QuestLog.SetSelectedQuest(questID)
	for index = 1, GetNumQuestLogChoices(questID, false) do
		local name, icon, count, quality, _, itemID = GetQuestLogChoiceInfo(index)
		Add(rewards.choices, name, icon, count, quality, itemID)
	end
	for index = 1, GetNumQuestLogRewards(questID) do
		local name, icon, count, quality, _, itemID = GetQuestLogRewardInfo(index)
		Add(rewards.items, name, icon, count, quality, itemID)
	end
	rewards.xp, rewards.money = GetQuestLogRewardXP() or 0, GetQuestLogRewardMoney() or 0
	C_QuestLog.SetSelectedQuest(previous)

	for _, spellID in ipairs(C_QuestInfoSystem.GetQuestRewardSpells(questID) or {}) do
		local spell = C_QuestInfoSystem.GetQuestRewardSpellInfo(questID, spellID)
		if spell and spell.texture then
			table.insert(rewards.items, { name = spell.name, icon = spell.texture, count = 1, spellID = spellID })
		end
	end
	for _, currency in ipairs(C_QuestInfoSystem.GetQuestRewardCurrencies(questID) or {}) do
		table.insert(rewards.items, { name = currency.name, icon = currency.texture, count = currency.totalRewardAmount, quality = currency.quality })
	end
	return rewards
end

local function ShowItemTooltip(button)
	local entry = button.entry
	ns.ItemTooltipOwner(button)
	if entry.itemID then
		GameTooltip:SetItemByID(entry.itemID)
		local compare = ns.CompareGear(entry.itemID)
		if compare then
			GameTooltip:AddLine(" ")
			for _, line in ipairs(ns.GearLines(compare)) do
				GameTooltip:AddLine(line[1], line[2], line[3], line[4])
			end
		end
		GameTooltip:AddLine("Click to look it up", 0.5, 0.8, 1)
	elseif entry.spellID then
		GameTooltip:SetSpellByID(entry.spellID)
	else
		GameTooltip:SetText(entry.name)
	end
	GameTooltip:Show()
end

-- Shift-click links it in chat, a plain click opens its page.
local function ClickItem(button)
	local itemID = button.entry.itemID
	if not itemID then
		return
	elseif not IsModifiedClick() then
		ns.LookUpItem(itemID, button.entry.name)
		return
	end
	local _, link = C_Item.GetItemInfo(itemID)
	if link then
		HandleModifiedItemClick(link)
	end
end

-- A grid of the game's small item buttons. Returns its height.
local function ShowItems(grid, entries, y)
	local columns, rowHeight = math.max(1, math.floor(grid.width / ITEM_COLUMN)), ITEM_ROW
	for index, entry in ipairs(entries) do
		local button = grid.buttons[index]
		if not button then
			button = CreateFrame("Button", nil, grid.parent, "SmallItemButtonTemplate")
			button:SetScript("OnEnter", ShowItemTooltip)
			button:SetScript("OnLeave", GameTooltip_Hide)
			button:SetScript("OnClick", ClickItem)
			button.better = button:CreateTexture(nil, "OVERLAY")
			button.better:SetAtlas("bags-greenarrow")
			button.better:SetSize(14, 14)
			button.better:SetPoint("TOPLEFT", button.Icon or button, "TOPLEFT", -2, 2)
			grid.buttons[index] = button
		end
		button.entry = entry
		button.Name:SetFontObject(ns.Font("GameFontHighlightSmall")) -- the template's own font, at the book's text size
		button.Name:SetMaxLines(2)
		button.Name:SetText(entry.name)
		SetItemButtonTexture(button, entry.icon)
		SetItemButtonCount(button, entry.count)
		-- Gear you could wear: marked when better in every stat, red like the bags show it when you cannot use it.
		local compare = entry.itemID and ns.CompareGear(entry.itemID)
		button.better:SetShown(compare and compare.isBetter or false)
		if button.Icon then
			if compare and not compare.canUse then
				button.Icon:SetVertexColor(1, 0.1, 0.1)
			else
				button.Icon:SetVertexColor(1, 1, 1)
			end
		end
		-- This button has no quality border, so the name shows the quality.
		local r, g, b = C_Item.GetItemQualityColor(entry.quality or 1)
		if grid.isOnPaper and (entry.quality or 1) <= 1 then
			r, g, b = unpack(ns.ui.INK) -- white is unreadable on parchment
		end
		button.Name:SetTextColor(r, g, b)
		button.Name:SetShadowColor(0, 0, 0, grid.isOnPaper and 0 or 1)
		button:Show()
		rowHeight = math.max(rowHeight, button.Name:GetStringHeight() + 12) -- two lines of larger text still fit
	end
	for index, button in ipairs(grid.buttons) do
		if index <= #entries then
			button:ClearAllPoints()
			button:SetPoint("TOPLEFT", grid.x + (index - 1) % columns * ITEM_COLUMN, -y - math.floor((index - 1) / columns) * rowHeight)
		end
	end
	for index = #entries + 1, #grid.buttons do
		grid.buttons[index]:Hide()
	end
	return math.ceil(#entries / columns) * rowHeight
end

-- Puts text at y and returns the next free y. Empty text takes no space.
local function PlaceText(region, text, y, gap)
	region:SetShown(text ~= "")
	if text == "" then
		return y
	end
	region:SetText(text)
	region:SetPoint("TOPLEFT", region.x, -y)
	return y + region:GetStringHeight() + gap
end

local function ObjectiveLines(quest)
	local lines = {}
	for _, objective in ipairs(quest.objectives) do
		if objective.done then
			table.insert(lines, DONE_COLOR .. QUEST_DASH .. objective.text .. " (" .. COMPLETE .. ")|r")
		else
			table.insert(lines, QUEST_DASH .. objective.text)
		end
	end
	return table.concat(lines, "\n")
end

local function ItemEntry(itemID, name, count)
	return { name = name or ns.ItemName(itemID), icon = C_Item.GetItemIconByID(itemID), count = count or 1,
		quality = C_Item.GetItemQualityByID(itemID), itemID = itemID }
end

-- Items of the quest, and the title above them.
local function QuestItems(questID, isActive)
	local entries = {}
	if isActive then
		for _, item in ipairs(ns.BagItems(questID)) do
			table.insert(entries, ItemEntry(item.id, item.name, item.count))
		end
		return entries, "In your bags"
	end
	for _, goal in ipairs(ns.QuestGoals(questID)) do
		if goal.itemID then
			table.insert(entries, ItemEntry(goal.itemID))
		end
	end
	for _, itemID in ipairs((ns.QUEST_MAP[questID] or {}).given or {}) do
		table.insert(entries, ItemEntry(itemID))
	end
	return entries, "Quest items"
end

local function KnownRewards(questID)
	local quest = ns.QUEST_MAP[questID] or {}
	-- The database's experience is the quest's full amount: none at the level cap, less if you are
	-- well above the quest, so it is shown as "up to".
	local atCap = UnitLevel("player") >= (GetMaxPlayerLevel and GetMaxPlayerLevel() or 60)
	local rewards = { choices = {}, items = {}, xp = atCap and 0 or quest.xp or 0, money = 0, isUpTo = true }
	for _, itemID in ipairs(quest.reward or {}) do
		table.insert(quest.choice and rewards.choices or rewards.items, ItemEntry(itemID))
	end
	return rewards
end

local function FillRewards(sheet, rewards)
	local panel = sheet.rewards
	local earned = {}
	if rewards.xp > 0 then
		table.insert(earned, EXPERIENCE_COLON .. (rewards.isUpTo and " up to " or " ") .. BreakUpLargeNumbers(rewards.xp))
	end
	if rewards.money > 0 then
		table.insert(earned, GetMoneyString(rewards.money))
	end
	local hasChoices, hasFixed = #rewards.choices > 0, #rewards.items > 0 or #earned > 0
	panel:SetShown(hasChoices or hasFixed)
	if not hasChoices and not hasFixed then
		return 0
	end
	local y = 54
	y = PlaceText(panel.chooseText, hasChoices and REWARD_CHOICES or "", y, 4)
	y = y + ShowItems(panel.choices, rewards.choices, y)
	y = PlaceText(panel.receiveText, hasFixed and (hasChoices and REWARD_ITEMS or REWARD_ITEMS_ONLY) or "", y, 4)
	y = PlaceText(panel.earned, table.concat(earned, "    "), y, 6)
	y = y + ShowItems(panel.items, rewards.items, y) + 8
	panel:SetHeight(y)
	return y
end

local function UpdateButtons(sheet, questID, isActive)
	-- The star pursues the quest or stops, in your log or not; a quest you have done is not started again.
	local isPursued = ns.IsPlanned({ kind = "quest", key = questID })
	sheet.pin:SetPinned(isPursued)
	sheet.pin:SetShown(isPursued or ns.QuestState(questID) ~= "done")
	for _, button in ipairs({ sheet.abandon, sheet.share }) do
		button:SetShown(isActive)
	end
	sheet.pinQuest:SetShown(not isActive)
	sheet.planChain:SetShown(not isActive)
	-- Suggest: to the others in your party who run Journal, for a quest the game cannot share.
	local canSuggest = ns.PartyHasJournal()
	sheet.suggest:SetShown(not isActive and canSuggest)
	sheet.track:ClearAllPoints()
	sheet.track:SetPoint("LEFT", isActive and sheet.share or canSuggest and sheet.suggest or sheet.planChain, "RIGHT")
	sheet.suggest:SetEnabled(not ns.PartySuggested(questID))
	sheet.suggest:SetText(ns.PartySuggested(questID) and "Suggested" or "Suggest")
	if not isActive then
		local spot = PickUpSpot(questID)
		sheet.track:SetShown(spot ~= nil and ns.QuestState(questID) ~= "done")
		sheet.track:SetText(spot and ns.IsMarked(spot) and UNTRACK_QUEST_ABBREV or TRACK_QUEST_ABBREV)
		sheet.track:SetEnabled(true)
		local chain = ns.ChainOf(questID)
		local isPinned = ns.IsPlanned({ kind = "quest", key = questID })
		sheet.pinQuest:SetEnabled(isPinned or ns.QuestState(questID) ~= "done")
		sheet.pinQuest:SetText(isPinned and "Stop pursuing" or "Pursue quest")
		sheet.planChain:SetEnabled(chain ~= nil)
		sheet.planChain:SetText(chain and ns.IsPlanned(chain) and "Stop the chain" or "Pursue chain")
		return
	end
	local isDisabled = C_QuestLog.IsQuestDisabledForSession(questID)
	local isWatched = QuestUtils_IsQuestWatched(questID)
	local canTrack
	if isWatched then
		canTrack = QuestUtil.CanRemoveQuestWatch()
	else
		canTrack = not isDisabled
	end
	sheet.abandon:SetEnabled((not isDisabled and C_QuestLog.CanAbandonQuest(questID)) and true or false)
	sheet.isSuggesting = not C_QuestLog.IsPushableQuest(questID) and canSuggest
	if sheet.isSuggesting then
		sheet.share:SetEnabled(not ns.PartySuggested(questID))
		sheet.share:SetText(ns.PartySuggested(questID) and "Suggested" or "Suggest")
	else
		sheet.share:SetEnabled((not isDisabled and C_QuestLog.IsPushableQuest(questID) and IsInGroup()) and true or false)
		sheet.share:SetText(SHARE_QUEST_ABBREV)
	end
	sheet.track:Show()
	sheet.track:SetEnabled(canTrack and true or false)
	sheet.track:SetText(isWatched and UNTRACK_QUEST_ABBREV or TRACK_QUEST_ABBREV)
end

local function StatusText(questID, quest)
	if quest then
		return quest.status and (", " .. quest.status) or ""
	end
	local state, reason = ns.QuestState(questID)
	local text = ns.StateText(state, reason) -- "Only during Hallow's End" reads "only during Hallow's End" here
	local gap, need = ns.StandingGap(questID)
	if gap and state == "later" then -- "needs Neutral with Timbermaw Hold: you are Hostile, 3,400 to go"
		text = (reason == need and text or text .. ", " .. need:sub(1, 1):lower() .. need:sub(2)) .. ": " .. gap
	end
	return ", " .. (text:match("^%u%l") and text:sub(1, 1):lower() .. text:sub(2) or text)
end

-- questID may be nil. The location map and quest trail are left out when they have their own column.
function ns.FillQuestSheet(sheet, questID, hasOwnColumn)
	if questID and not ns.QuestTitle(questID) then
		questID = nil -- the game has not named it yet: the sheet comes when it answers
	end
	sheet:SetShown(questID ~= nil)
	if not questID then
		sheet.questID = nil
		return
	end
	local quest = ns.LogQuest(questID)
	local isActive = quest ~= nil
	local title, level = ns.QuestTitle(questID)
	local goal, story = ns.QuestText(questID)
	sheet.paper:SetDesaturated(not isActive)
	local shade = isActive and 1 or 0.78 -- without color alone the paper looks white
	sheet.paper:SetVertexColor(shade, shade, shade)

	local below = BUTTON_ROW + FillRewards(sheet, isActive and ReadRewards(questID) or KnownRewards(questID))
	if hasOwnColumn then
		sheet.preview:Hide()
	else
		local room = sheet:GetHeight() - below - MIN_TEXT_HEIGHT
		local width = math.min(sheet:GetWidth() - 8, math.floor((room - ns.PreviewHeight(0)) * 1.5))
		if width > 200 and math.floor(sheet.preview:GetWidth()) ~= width then
			sheet.preview:Resize(width, ns.PreviewHeight(width))
		end
		if width > 200 and sheet.preview:ShowQuest(questID) then
			sheet.preview:ClearAllPoints()
			sheet.preview:SetPoint("BOTTOM", 0, below + 4)
			below = below + ns.PreviewHeight(width) + 4
		else
			sheet.preview:Hide()
		end
	end
	sheet.scroll:SetHeight(sheet:GetHeight() - below - 22)
	local function Redraw()
		ns.FillQuestSheet(sheet, questID, hasOwnColumn)
	end

	local y = PlaceText(sheet.title, title, 0, 4)
	local meta = (ns.QuestLevelText(questID, level) .. StatusText(questID, quest)):gsub("^, ", ""):gsub("^%l", string.upper)
	local party = ns.PartyLine(questID, true) -- the others in your party on it, or done with it
	if party then
		meta = meta .. " - " .. party
	end
	y = PlaceText(sheet.meta, meta, y, 10)
	-- "needs Neutral with Timbermaw Hold": the line opens the faction's page, its rewards and how to win it.
	local standing = not quest and ns.StandingGap(questID) and ns.QUEST_MAP[questID].standing
	sheet.metaLink.factionID = standing and ns.Lore("faction", standing[1]) and standing[1] or nil
	sheet.metaLink:SetShown(sheet.metaLink.factionID ~= nil)
	y = PlaceText(sheet.goal, goal, y, 10)
	y = PlaceText(sheet.objectives, quest and ObjectiveLines(quest) or "", y, 10)
	local route, spots = {}, {}
	if not hasOwnColumn then
		route, spots = ns.RouteEntries(questID)
	end
	y = sheet.route:Fill(sheet.preview:LinkRows(route, Redraw, spots), y) + (#route > 0 and 8 or 0)
	local items, itemsTitle = QuestItems(questID, isActive)
	y = PlaceText(sheet.itemsTitle, #items > 0 and itemsTitle or "", y, 6)
	y = y + ShowItems(sheet.items, items, y) + (#items > 0 and 8 or 0)
	y = PlaceText(sheet.descriptionTitle, story ~= "" and QUEST_DESCRIPTION or "", y, 6)
	y = PlaceText(sheet.description, story, y, 10)
	y = sheet.trail:Fill(hasOwnColumn and {} or ns.TrailEntries(questID), y)
	sheet.content:SetHeight(math.max(y, 1))
	ns.UpdateScrollBar(sheet.scroll, y)

	if sheet.questID ~= questID then -- keep the reading position on a refresh
		sheet.questID = questID
		sheet.scroll:SetVerticalScroll(0)
	end
	UpdateButtons(sheet, questID, isActive)
end

local function AddQuestText(sheet, parent, font, x)
	local text = parent:CreateFontString(nil, "ARTWORK", font)
	text:SetJustifyH("LEFT")
	text.x = x
	table.insert(sheet.texts, text)
	return text
end

local function CreateRewardsPanel(sheet)
	local panel = CreateFrame("Frame", nil, sheet)
	panel:SetPoint("BOTTOMLEFT", 0, BUTTON_ROW)
	panel:SetPoint("BOTTOMRIGHT", 0, BUTTON_ROW)
	panel:SetClipsChildren(true)
	local top = panel:CreateTexture(nil, "BACKGROUND")
	top:SetAtlas("QuestLog-reward-header-top")
	top:SetPoint("TOPLEFT")
	top:SetPoint("TOPRIGHT")
	top:SetHeight(56)
	local tile = panel:CreateTexture(nil, "BACKGROUND")
	tile:SetAtlas("QuestLog-reward-tile-vertical")
	tile:SetPoint("TOPLEFT", top, "BOTTOMLEFT")
	tile:SetPoint("BOTTOMRIGHT")
	local label = panel:CreateFontString(nil, "ARTWORK", ns.Font("QuestTitleFont"))
	label:SetPoint("TOP", 0, -22)
	label:SetText(REWARDS)
	label:SetTextColor(unpack(REWARD_TEXT))

	panel.chooseText = AddQuestText(sheet, panel, ns.Font("QuestFont"), PADDING)
	panel.receiveText = AddQuestText(sheet, panel, ns.Font("QuestFont"), PADDING)
	panel.earned = AddQuestText(sheet, panel, ns.Font("QuestFont"), PADDING)
	for _, text in ipairs({ panel.chooseText, panel.receiveText, panel.earned }) do
		text:SetTextColor(unpack(REWARD_TEXT))
	end
	panel.choices = { parent = panel, buttons = {}, x = PADDING }
	panel.items = { parent = panel, buttons = {}, x = PADDING }
	return panel
end

-- Fits the sheet into its column. Fill it again afterwards.
local function Resize(sheet, width, height)
	sheet:SetSize(width, height)
	local textWidth = width - PADDING - 34
	sheet.content:SetWidth(textWidth)
	sheet.scroll:SetWidth(textWidth)
	for _, text in ipairs(sheet.texts) do
		text:SetWidth(textWidth)
	end
	sheet.title:SetWidth(textWidth - 24) -- clear of the star
	sheet.items.width, sheet.route.width, sheet.trail.width = textWidth, textWidth, textWidth
	sheet.rewards.choices.width, sheet.rewards.items.width = width - PADDING, width - PADDING
	local buttonWidth = math.floor(width / 3)
	for _, button in ipairs({ sheet.abandon, sheet.share, sheet.track }) do
		button:SetSize(buttonWidth, 22)
	end
	sheet.pinQuest:SetSize(buttonWidth, 22)
	sheet.planChain:SetSize(buttonWidth, 22)
	sheet.suggest:SetSize(buttonWidth, 22)
end

function ns.CreateQuestSheet(parent)
	local ui = ns.ui
	local sheet = CreateFrame("Frame", nil, parent)
	sheet.texts, sheet.Resize = {}, Resize
	sheet.paper = sheet:CreateTexture(nil, "BACKGROUND")
	sheet.paper:SetAtlas("QuestDetailsBackgrounds")
	sheet.paper:SetPoint("TOPLEFT")
	sheet.paper:SetPoint("BOTTOMRIGHT", 0, BUTTON_ROW)
	local border = CreateFrame("Frame", nil, sheet, "QuestLogBorderFrameTemplate")
	border:ClearAllPoints()
	border:SetPoint("TOPLEFT", -3, 4)
	border:SetPoint("BOTTOMRIGHT", 3, BUTTON_ROW - 5)

	sheet.scroll = CreateFrame("ScrollFrame", nil, sheet, "UIPanelScrollFrameTemplate")
	sheet.scroll.scrollBarHideable = 1 -- only show the bar for long quests
	ns.SetWheel(sheet.scroll)
	sheet.scroll:SetPoint("TOPLEFT", PADDING, -14)
	sheet.content = CreateFrame("Frame", nil, sheet.scroll)
	sheet.content:SetSize(1, 1)
	sheet.scroll:SetScrollChild(sheet.content)

	sheet.title = AddQuestText(sheet, sheet.content, ns.Font("QuestTitleFont"), 0)
	sheet.meta = AddQuestText(sheet, sheet.content, ns.Font("QuestFontNormalSmall"), 0)
	sheet.metaLink = CreateFrame("Button", nil, sheet.content)
	sheet.metaLink:SetAllPoints(sheet.meta)
	sheet.metaLink:Hide()
	sheet.metaLink:SetScript("OnClick", function(self)
		ns.OpenLore("faction", self.factionID)
	end)
	sheet.metaLink:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(ns.FactionName(self.factionID) or "", 1, 1, 1)
		GameTooltip:AddLine("Click to see what they offer and how to win their standing", nil, nil, nil, true)
		GameTooltip:Show()
	end)
	sheet.metaLink:SetScript("OnLeave", GameTooltip_Hide)
	sheet.pin = ui.CreatePinButton(sheet.content, function() -- the same star as other pages
		ns.TogglePlan({ kind = "quest", key = sheet.questID })
		ns.RefreshBook()
	end)
	sheet.pin:SetPoint("TOPRIGHT", 2, 3)
	sheet.goal = AddQuestText(sheet, sheet.content, ns.Font("QuestFont"), 0)
	sheet.objectives = AddQuestText(sheet, sheet.content, ns.Font("QuestFontNormalSmall"), 0)
	sheet.itemsTitle = AddQuestText(sheet, sheet.content, ns.Font("QuestTitleFont"), 0)
	sheet.items = { parent = sheet.content, buttons = {}, x = 0, isOnPaper = true }
	sheet.descriptionTitle = AddQuestText(sheet, sheet.content, ns.Font("QuestTitleFont"), 0)
	sheet.description = AddQuestText(sheet, sheet.content, ns.Font("QuestFont"), 0)
	sheet.route, sheet.trail = ns.CreateRows(sheet.content, 1), ns.CreateRows(sheet.content, 1)
	sheet.rewards = CreateRewardsPanel(sheet)
	sheet.preview = ns.CreatePreview(sheet, function()
		ns.FillQuestSheet(sheet, sheet.questID)
	end)

	-- The game's own quest log actions. Abandoning asks for confirmation.
	local function AddAction(label, action)
		return ui.CreateButton(sheet, label, function()
			if C_QuestLog.IsOnQuest(sheet.questID) then
				action(sheet.questID)
			end
		end)
	end
	sheet.abandon = AddAction(ABANDON_QUEST_ABBREV, QuestMapQuestOptions_AbandonQuest)
	sheet.abandon:SetPoint("BOTTOMLEFT")
	local SUGGEST_TIP = "Tell the others in your party who use Journal about this quest: a line in their chat window, and your name on its page for them. Nothing is accepted for anyone."
	local function Suggest()
		if ns.PartySuggest(sheet.questID) then
			ns.RefreshBook()
		end
	end
	sheet.share = AddAction(SHARE_QUEST_ABBREV, function(questID)
		if sheet.isSuggesting then -- one the game cannot share: suggested to the party's Journals
			Suggest()
		else
			QuestMapQuestOptions_ShareQuest(questID)
		end
	end)
	sheet.share:SetPoint("LEFT", sheet.abandon, "RIGHT")
	sheet.share:SetMotionScriptsWhileDisabled(true) -- grayed, it still says why
	sheet.share:HookScript("OnEnter", function(self) -- as Suggest, it says what that does
		local questID, tip = sheet.questID, nil
		if sheet.isSuggesting then
			tip = SUGGEST_TIP
		elseif not self:IsEnabled() and questID then
			tip = not C_QuestLog.IsPushableQuest(questID) and "The game does not let this quest be shared."
				or not IsInGroup() and "Join a party to share this quest."
				or nil
		end
		if tip then
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetText(tip, 1, 1, 1, 1, true)
			GameTooltip:Show()
		end
	end)
	sheet.share:HookScript("OnLeave", GameTooltip_Hide)
	-- Track: a quest in your log as the game tracks it; one to pick up goes under "To pick up".
	sheet.track = ui.CreateButton(sheet, TRACK_QUEST_ABBREV, function()
		local questID = sheet.questID
		if C_QuestLog.IsOnQuest(questID) then
			QuestMapQuestOptions_TrackQuest(questID)
		else
			local spot = PickUpSpot(questID)
			if spot then
				ns.ToggleMark(spot)
				ns.RefreshBook()
			end
		end
	end)

	sheet.pinQuest = ui.CreateButton(sheet, "Pursue quest", function()
		ns.TogglePlan({ kind = "quest", key = sheet.questID })
		ns.RefreshBook()
	end)
	sheet.pinQuest:SetPoint("BOTTOMLEFT")
	sheet.planChain = ui.CreateButton(sheet, "Pursue chain", function()
		ns.TogglePlan(ns.ChainOf(sheet.questID))
		ns.RefreshBook()
	end)
	sheet.planChain:SetPoint("LEFT", sheet.pinQuest, "RIGHT")
	sheet.suggest = ui.CreateButton(sheet, "Suggest", Suggest)
	sheet.suggest:SetPoint("LEFT", sheet.planChain, "RIGHT")
	sheet.suggest:Hide()
	ns.ui.AddTooltip(sheet.suggest, SUGGEST_TIP)
	ns.ui.AddTooltip(sheet.pinQuest, "Keep it under Your pursuits on Today, with its stops on your map")
	ns.ui.AddTooltip(sheet.planChain, "Keep the whole chain under Your pursuits, its next step on your map")
	return sheet
end
