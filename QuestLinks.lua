-- Journal is where quests are read. When the game would open one of its own quest pages (a click
-- on the objective tracker, a quest popup, the map's quest list), Journal opens the quest instead
-- and the game's page is closed again. Only that is changed: the tracker and the map are the game's.
-- An item linked in chat opens its page in the book the same way, when Journal knows the item.
local _, ns = ...

local lastID, lastAt = nil, 0
local SAME_CLICK = 0.2 -- one click can pass through more than one of the game's functions

-- The game's own quest pages, closed again. Every time: a quick second click must not leave them up.
local function HideGamePages()
	if WorldMapFrame and WorldMapFrame:IsShown() then
		HideUIPanel(WorldMapFrame)
	end
	if QuestLogFrame and QuestLogFrame:IsShown() then
		HideUIPanel(QuestLogFrame)
	end
end

local function Redirect(questID)
	if not (questID and questID > 0 and ns.Setting("journalOpensQuests") and ns.OpenQuest) then
		return
	end
	if InCombatLockdown() then
		return -- the game's own pages stay as they are in a fight
	end
	HideGamePages()
	C_Timer.After(0, function() -- and once more, should the game open its page after this hook
		if not InCombatLockdown() then
			HideGamePages()
		end
	end)
	local now = GetTime()
	if questID == lastID and now - lastAt < SAME_CLICK then
		return
	end
	lastID, lastAt = questID, now
	if ns.ShowsQuest and ns.ShowsQuest(questID) then
		JournalFrame:Hide() -- the same quest clicked again: the book closes, as the game's log would
		return
	end
	ns.OpenQuest(questID)
end

-- A quest log index (the older log) to the quest's ID.
local function FromIndex(index)
	local info = index and C_QuestLog.GetInfo and C_QuestLog.GetInfo(index)
	if info then
		return info.questID
	end
	return index and select(8, GetQuestLogTitle(index))
end

local function Hook()
	for _, name in ipairs({ "QuestMapFrame_OpenToQuestDetails", "QuestMapFrame_ShowQuestDetails" }) do
		if type(_G[name]) == "function" then
			hooksecurefunc(name, Redirect)
		end
	end
	-- The tracker's own click, in case it opens the quest by another way: a plain left click only
	-- (shift and the other modified clicks keep what the game does with them).
	for _, name in ipairs({ "QuestObjectiveTracker", "CampaignQuestObjectiveTracker" }) do
		local tracker = _G[name]
		if type(tracker) == "table" and type(tracker.OnBlockHeaderClick) == "function" then
			hooksecurefunc(tracker, "OnBlockHeaderClick", function(_, block, button)
				if button == "LeftButton" and not IsModifiedClick() and block then
					Redirect(block.id)
				end
			end)
		end
	end
	-- A quest or an item linked in chat: a plain left click opens it in the book instead of the game's
	-- small window. Modified clicks (shift to put the link in chat, ctrl to try it on) and what Journal
	-- has no page for stay the game's.
	if type(SetItemRef) == "function" then
		hooksecurefunc("SetItemRef", function(link, _, button)
			if type(link) ~= "string" or button == "RightButton" or IsModifiedClick() or InCombatLockdown() then
				return
			end
			local questID = tonumber(link:match("^quest:(%d+)") or nil)
			local itemID = tonumber(link:match("^item:(%d+)") or nil)
			local opens
			if questID and ns.QUEST_INFO and ns.QUEST_INFO[questID] and ns.Setting("journalOpensQuests") then
				opens = function()
					Redirect(questID)
				end
			elseif itemID and ns.Setting("journalOpensItems") and ns.Lore("item", itemID) then
				opens = function()
					ns.OpenLore("item", itemID)
				end
			end
			if opens then
				if ItemRefTooltip and ItemRefTooltip:IsShown() then
					ItemRefTooltip:Hide()
				end
				opens()
			end
		end)
	end
	if type(QuestLog_OpenToQuest) == "function" then
		hooksecurefunc("QuestLog_OpenToQuest", function(index)
			Redirect(FromIndex(index))
		end)
	end
end

-- The quest log key (L): while the setting is on, the keys bound to the game's quest log press
-- this button instead, which opens the book. An override binding lasts for the session only and is
-- never saved: the player's own key bindings are not touched. It cannot change in a fight.
local keyButton = CreateFrame("Button", "JournalQuestLogKey", UIParent)
keyButton:SetScript("OnClick", function()
	if SlashCmdList.JOURNAL then
		SlashCmdList.JOURNAL("")
	end
end)

local isKeyWaiting = false
function ns.UpdateQuestLogKey()
	if InCombatLockdown() then
		isKeyWaiting = true -- after the fight
		return
	end
	isKeyWaiting = false
	local keys = ns.Setting("keyOpensJournal") and { GetBindingKey("TOGGLEQUESTLOG") } or {}
	local bound = table.concat(keys, " ")
	if bound == keyButton.bound then
		return -- nothing changed (setting a binding fires UPDATE_BINDINGS again)
	end
	keyButton.bound = bound
	ClearOverrideBindings(keyButton)
	for _, key in ipairs(keys) do
		SetOverrideBindingClick(keyButton, false, key, "JournalQuestLogKey")
	end
end

-- The game's own quest log, for the row on the Journal page.
function ns.OpenGameQuestLog()
	ToggleQuestLog()
end

local watcher = CreateFrame("Frame")
watcher:RegisterEvent("PLAYER_LOGIN")
watcher:RegisterEvent("UPDATE_BINDINGS") -- the player moved the quest log to another key
watcher:RegisterEvent("PLAYER_REGEN_ENABLED")
local isHooked = false
watcher:SetScript("OnEvent", function(self, event)
	if not isHooked then -- the first event is the login
		isHooked = true
		pcall(Hook)
		ns.UpdateQuestLogKey()
	elseif event == "UPDATE_BINDINGS" or isKeyWaiting then
		ns.UpdateQuestLogKey()
	end
end)
