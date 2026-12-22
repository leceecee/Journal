-- Quests on your list stand out where a quest giver offers them: a soft glow and Journal's book in
-- the giver's list, and a line on the quest's page. On your list: ns.WantedQuests (WorldMap.lua).
-- Nothing is clicked or accepted for you.
local _, ns = ...

local BOOK = "Interface\\Icons\\INV_Misc_Book_09" -- Journal's own icon

local function Book(parent, size)
	local book = parent:CreateTexture(nil, "OVERLAY")
	book:SetTexture(BOOK)
	book:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	book:SetSize(size, size)
	return book
end

-- The book and glow on a button of the giver's list, shown or hidden: buttons are reused.
-- isWanted: true for one of your pursuits (glow and book), "faction" for one that raises the
-- faction you watch (a fainter green glow, no book).
local function Mark(button, isWanted)
	if not isWanted and not button.journalStar then
		return
	end
	if not button.journalStar then
		button.journalGlow = button:CreateTexture(nil, "BACKGROUND")
		button.journalGlow:SetPoint("TOPLEFT", -2, 1)
		button.journalGlow:SetPoint("BOTTOMRIGHT", 2, -1)
		button.journalGlow:SetColorTexture(1, 0.82, 0.2, 0.18)
		button.journalStar = Book(button, 14)
		button.journalStar:SetPoint("TOPRIGHT", button, "TOPRIGHT", -4, -1) -- level with the first line of a long title
	end
	local isFaction = isWanted == "faction"
	if isFaction then
		button.journalGlow:SetColorTexture(0.3, 0.8, 0.2, 0.12)
	else
		button.journalGlow:SetColorTexture(1, 0.82, 0.2, 0.18)
	end
	button.journalGlow:SetShown(isWanted and true or false)
	button.journalStar:SetShown(isWanted == true)
end
ns.MarkQuestButton = Mark

-- Whether a line of the gossip list is a quest to pick up that is on your list.
local function Wanted(questID, wanted)
	if wanted[questID] then
		return true
	end
	return ns.WatchedRaise(questID) and "faction" or false
end

local function IsWantedGossip(data, wanted)
	local questID = data and data.info and data.info.questID
	local kind = questID and Wanted(questID, wanted)
	if not kind then
		return false
	end
	if GOSSIP_BUTTON_TYPE_AVAILABLE_QUEST and data.buttonType then
		return data.buttonType == GOSSIP_BUTTON_TYPE_AVAILABLE_QUEST and kind
	end
	return not (C_QuestLog.IsOnQuest and C_QuestLog.IsOnQuest(questID)) and kind -- one in your log is to hand in
end

-- The gossip list scrolls, and its buttons are reused for other lines: each is marked as it is filled.
local wantedNow = {}
local hooked
local function MarkGossip()
	local box = GossipFrame and GossipFrame.GreetingPanel and GossipFrame.GreetingPanel.ScrollBox
	if not (box and box.ForEachFrame) then
		return
	end
	wantedNow = ns.WantedQuests()
	if not hooked and ScrollUtil and ScrollUtil.AddInitializedFrameCallback then
		hooked = true
		ScrollUtil.AddInitializedFrameCallback(box, function(_, button, data)
			pcall(Mark, button, IsWantedGossip(data, wantedNow))
		end, box, false)
	end
	box:ForEachFrame(function(button, data)
		Mark(button, IsWantedGossip(data, wantedNow))
	end)
end

-- The greeting of a giver with several quests: buttons from a pool, or numbered ones in older frames.
local function GreetingButtons()
	local buttons = {}
	local pool = QuestFrameGreetingPanel and QuestFrameGreetingPanel.titleButtonPool
	if pool then
		for button in pool:EnumerateActive() do
			table.insert(buttons, button)
		end
	else
		for index = 1, MAX_NUM_QUESTS or 32 do
			local button = _G["QuestTitleButton" .. index]
			if button and button:IsShown() then
				table.insert(buttons, button)
			end
		end
	end
	return buttons
end

local function MarkGreeting()
	local wanted, byTitle = ns.WantedQuests(), {}
	for questID in pairs(wanted) do
		local title = ns.QuestTitle(questID)
		if title then
			byTitle[title] = true
		end
	end
	local function ByTitle(title) -- no quest ID: only pursuits are known by their title
		return byTitle[title] == true
	end
	for _, button in ipairs(GreetingButtons()) do
		local isWanted = false
		if button.isActive == 0 then -- a quest to pick up, not one to hand in
			local id = button:GetID()
			local questID = GetAvailableQuestInfo and select(5, GetAvailableQuestInfo(id))
			if questID then
				isWanted = Wanted(questID, wanted)
			else -- no quest ID here: by its title
				isWanted = ByTitle(GetAvailableTitle and GetAvailableTitle(id) or "")
			end
		end
		Mark(button, isWanted)
	end
end

-- The quest's own page, before it is accepted.
local note
local function MarkDetail()
	if not QuestFrame then
		return
	end
	if not note then
		note = CreateFrame("Frame", nil, QuestFrame)
		note:SetSize(220, 18)
		note:SetPoint("BOTTOM", QuestFrame, "TOP", 0, 2)
		note.star = Book(note, 16)
		note.star:SetPoint("LEFT")
		note.text = note:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		note.text:SetPoint("LEFT", note.star, "RIGHT", 4, 0)
	end
	local questID = GetQuestID and GetQuestID()
	local kind = questID and questID ~= 0 and Wanted(questID, ns.WantedQuests())
	local raise, faction = questID and ns.WatchedRaise(questID)
	note.star:SetShown(kind == true)
	note.text:ClearAllPoints()
	note.text:SetPoint("LEFT", kind == true and note.star or note, kind == true and "RIGHT" or "LEFT", 4, 0)
	note.text:SetText(kind == true and "One of your pursuits" or raise and ("+%d %s"):format(raise, faction) or "")
	note.text:SetTextColor(kind == true and 1 or 0.45, kind == true and 0.82 or 0.9, kind == true and 0 or 0.35)
	note:SetShown(kind and true or false)
end

local function Soon(callback)
	C_Timer.After(0, function()
		pcall(callback) -- the giver's frames are the game's: a change there must not break Journal
	end)
end

local watcher = CreateFrame("Frame")
watcher:SetScript("OnEvent", function(_, event)
	if note and (event == "GOSSIP_SHOW" or event == "QUEST_GREETING") then
		note:Hide()
	end
	if event == "GOSSIP_SHOW" then
		Soon(MarkGossip)
	elseif event == "QUEST_GREETING" then
		Soon(MarkGreeting)
	elseif event == "QUEST_DETAIL" then
		Soon(MarkDetail)
	elseif note then -- QUEST_FINISHED, QUEST_PROGRESS, QUEST_COMPLETE: another page
		note:Hide()
	end
end)
for _, event in ipairs({ "GOSSIP_SHOW", "QUEST_GREETING", "QUEST_DETAIL", "QUEST_FINISHED", "QUEST_PROGRESS", "QUEST_COMPLETE" }) do
	watcher:RegisterEvent(event)
end
