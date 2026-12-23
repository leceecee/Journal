-- Quests shared with your party: who else in it is on a quest, and how far along.
-- Journals in one party tell each other their quest logs over the game's hidden addon channel:
-- nothing shows in chat. A member without Journal is still seen on a quest, as far as the game says.
-- Only your own party is shown: in a raid, your own group of five, though the messages go over the raid's channel.
local _, ns = ...

local PREFIX, PROTOCOL = "JournalParty", 1
local MAX_QUESTS, MAX_OBJECTIVES, MAX_COUNT = 50, 10, 100000 -- what a quest log can hold; more is not a log
local MAX_ASK = 100 -- quests asked about in one message
local READY, FAILED = 1, 2

local Party = {}
ns.Party = Party
-- [name] = { quests = { [questID] = { state, fulfilled, required, ... } }, states = { [questID] = { state, reason } } },
-- or { protocol = n } for another Journal version
local members = {}
local asked, asking = {}, nil -- quests asked about (done? can pick up?): once, until a log changes the answer
local STATES = { ready = true, active = true, later = true, done = true, closed = true } -- see ns.QuestState
local suggested, mySuggestions = {}, {} -- [questID] = who suggested it to you; [questID] = true, ones you sent
local sentLog, sharePending, refreshPending, waitedOutFight, sharedAt
local seen = {} -- [name] = true: in the party and asked for their log, until they leave
local units -- the party's units, until the roster changes
local toAnswer, answerCount, answerPending = {}, 0, false -- questions from the party, answered together
local suggestedAt = {} -- [name] = when their last suggestion was printed
local MAX_WAITING = MAX_ASK * 5 -- questions waiting for an answer; more are dropped

local function IsOn()
	return ns.Setting("shareParty") and Party.SendCommMessage ~= nil
end

local function NameOf(unit)
	local name = GetUnitName(unit, true)
	if not name or name == UNKNOWNOBJECT then -- not loaded yet: named when the game has them
		return nil
	end
	return Ambiguate(name, "none")
end

-- The others in your party, as units: in a raid, those in your own group. Kept until the roster changes.
local function PartyUnits()
	if units then
		return units
	end
	units = {}
	if IsInRaid() then
		local roster, mine = {}, nil
		for index = 1, GetNumGroupMembers() do
			local name, _, subgroup = GetRaidRosterInfo(index)
			if name then
				local unit = "raid" .. index
				if UnitIsUnit(unit, "player") then
					mine = subgroup
				else
					table.insert(roster, { unit = unit, subgroup = subgroup })
				end
			end
		end
		for _, member in ipairs(roster) do
			if member.subgroup == mine then
				table.insert(units, member.unit)
			end
		end
	else
		for index = 1, GetNumSubgroupMembers() do
			table.insert(units, "party" .. index)
		end
	end
	return units
end

local function MemberNames()
	local names = {}
	for _, unit in ipairs(PartyUnits()) do
		local name = NameOf(unit)
		if name then
			names[name] = unit
		end
	end
	return names
end

local function Channel()
	local home = LE_PARTY_CATEGORY_HOME or 1
	if IsInRaid() then
		return IsInRaid(home) and "RAID" or "INSTANCE_CHAT"
	elseif IsInGroup() then
		return IsInGroup(home) and "PARTY" or "INSTANCE_CHAT"
	end
end

-- Your quest log, from the game: for each quest its state and each objective's count.
local function OwnLog()
	local quests = {}
	for index = 1, (C_QuestLog.GetNumQuestLogEntries()) do
		local info = C_QuestLog.GetInfo(index)
		if info and not info.isHeader and not info.isHidden and info.questID then
			local questID = info.questID
			local counts = { C_QuestLog.IsFailed(questID) and FAILED or C_QuestLog.IsComplete(questID) and READY or 0 }
			for _, objective in ipairs(C_QuestLog.GetQuestObjectives(questID) or {}) do
				table.insert(counts, objective.numFulfilled or 0)
				table.insert(counts, objective.numRequired or 0)
			end
			quests[questID] = counts
		end
	end
	return quests
end

-- A log another player sent, kept only when it is one: anything else is dropped whole.
local function CheckedLog(quests)
	if type(quests) ~= "table" then
		return nil
	end
	local checked, count = {}, 0
	for questID, counts in pairs(quests) do
		count = count + 1
		if count > MAX_QUESTS or type(questID) ~= "number" or questID < 1 or questID % 1 ~= 0 or type(counts) ~= "table"
			or #counts > 1 + MAX_OBJECTIVES * 2 or #counts % 2 ~= 1 then -- the state, then each objective's two counts
			return nil
		end
		for index = 1, #counts do
			local value = counts[index]
			if type(value) ~= "number" or value < 0 or value > MAX_COUNT or value % 1 ~= 0 then
				return nil
			end
		end
		checked[questID] = counts
	end
	return checked
end

local function IsQuestID(value)
	return type(value) == "number" and value >= 1 and value <= 10000000 and value % 1 == 0
end

local function CheckedAsk(ids)
	if type(ids) ~= "table" or #ids > MAX_ASK then
		return nil
	end
	for index = 1, #ids do
		if not IsQuestID(ids[index]) then
			return nil
		end
	end
	return ids
end

-- Answers: [questID] = { state, reason }, as their Journal sees the quest for them.
local function CheckedStates(answers)
	if type(answers) ~= "table" then
		return nil
	end
	local count = 0
	for questID, answer in pairs(answers) do
		count = count + 1
		if count > MAX_ASK or not IsQuestID(questID) or type(answer) ~= "table" or not STATES[answer[1]]
			or (answer[2] ~= nil and (type(answer[2]) ~= "string" or #answer[2] > 100)) then
			return nil
		end
	end
	return answers
end

-- The pages show the change once, however many messages came together.
local function Changed()
	if refreshPending then
		return
	end
	refreshPending = true
	C_Timer.After(1, function()
		refreshPending = false
		ns.RefreshBook()
	end)
end

local function Send(text)
	local channel = Channel()
	if channel then
		pcall(Party.SendCommMessage, Party, PREFIX, text, channel, nil, "BULK") -- a place where the game holds messages back costs only this
	end
end

-- What waits for the end of a fight: a log to share, asking or answering, and questions to answer.
local function WaitOutFight(ask, force, answer)
	waitedOutFight = waitedOutFight or {}
	waitedOutFight.ask = waitedOutFight.ask or ask
	waitedOutFight.force = waitedOutFight.force or force
	waitedOutFight.answer = waitedOutFight.answer or answer
end

-- Your log to your party, when it changed; ask: they answer with theirs; force: sent even unchanged,
-- as an answer. Never in a fight: after it.
local function ShareLog(ask, force)
	if not IsOn() or not Channel() then
		return
	end
	if InCombatLockdown() then
		WaitOutFight(ask, force)
		return
	end
	local log = OwnLog()
	local text = Party:Serialize(log)
	if text == sentLog and not ask and not force then
		return
	end
	sentLog = text
	Send(Party:Serialize("log", PROTOCOL, log, ask or false))
end

-- A kill or a loot brings several events, and a party asks all at once: one message for all of them.
-- An answer goes at most once in 5 seconds, however often they ask.
local function SendPending()
	local pending = sharePending
	if pending.force and sharedAt and GetTime() < sharedAt + 5 then -- too soon after the last answer: it waits
		C_Timer.After(sharedAt + 5 - GetTime(), SendPending)
		return
	end
	sharePending = nil
	if pending.force then
		sharedAt = GetTime()
	end
	ShareLog(pending.ask, pending.force)
end

local function ScheduleShare(ask, force)
	if sharePending then
		sharePending.ask = sharePending.ask or ask
		sharePending.force = sharePending.force or force
		return
	end
	sharePending = { ask = ask, force = force }
	C_Timer.After(2, SendPending)
end

-- Where you stand with the quests the party asked about: done, can pick up, not yet.
-- One answer for every question of the moment, to the whole party; never in a fight: after it.
local function Answer()
	answerPending = false
	if not IsOn() or not Channel() then
		toAnswer, answerCount = {}, 0
		return
	end
	if InCombatLockdown() then
		WaitOutFight(false, false, true)
		return
	end
	local answers, count = {}, 0
	for questID in pairs(toAnswer) do
		local state, reason = ns.QuestState(questID)
		answers[questID] = { state, type(reason) == "string" and reason:sub(1, 100) or nil }
		count = count + 1
		if count == MAX_ASK then
			Send(Party:Serialize("states", PROTOCOL, answers))
			answers, count = {}, 0
		end
	end
	if count > 0 then
		Send(Party:Serialize("states", PROTOCOL, answers))
	end
	toAnswer, answerCount = {}, 0
end

local function ScheduleAnswer()
	if not answerPending then
		answerPending = true
		C_Timer.After(1, Answer)
	end
end

function Party:OnCommReceived(prefix, text, _, sender)
	if prefix ~= PREFIX or not IsOn() or type(sender) ~= "string" then
		return
	end
	local name = Ambiguate(sender, "none")
	if name == NameOf("player") or not MemberNames()[name] then
		return
	end
	local ok, kind, protocol, quests, ask = self:Deserialize(text)
	if not ok or type(kind) ~= "string" or type(protocol) ~= "number" then
		return
	end
	if protocol ~= PROTOCOL then -- another Journal version: seen as one without Journal
		members[name] = { protocol = protocol }
	elseif kind == "off" then
		members[name] = nil
	elseif kind == "log" then
		local log = CheckedLog(quests)
		if not log then
			return
		end
		local member = members[name]
		if member and member.quests then
			local isChanged = false
			for questID in pairs(member.quests) do
				isChanged = isChanged or not log[questID]
			end
			for questID in pairs(log) do
				isChanged = isChanged or not member.quests[questID]
			end
			if isChanged then -- a quest picked up, handed in or abandoned: what they can pick up may have changed
				member.states, asked = {}, {}
			end
			member.quests = log
		else
			members[name] = { quests = log, states = {} }
			asked = {} -- their answers to anything asked before this were not kept: asked again
		end
		if ask == true then
			ScheduleShare(false, true)
		end
	elseif kind == "ask" then -- where do you stand with these: the answer goes to the party
		local ids = CheckedAsk(quests)
		if ids then
			for _, questID in ipairs(ids) do
				if not toAnswer[questID] and answerCount < MAX_WAITING then
					toAnswer[questID], answerCount = true, answerCount + 1
				end
			end
			if answerCount > 0 then
				ScheduleAnswer()
			end
		end
		return
	elseif kind == "states" then
		local answers, member = CheckedStates(quests), members[name]
		if not (answers and member and member.states) then
			return
		end
		for questID, answer in pairs(answers) do
			member.states[questID] = answer
		end
	elseif kind == "suggest" then
		if not IsQuestID(quests) or not ns.QuestTitle(quests) then
			return
		end
		if suggested[quests] ~= name then
			suggested[quests] = name
			if not suggestedAt[name] or GetTime() - suggestedAt[name] >= 3 then -- many at once: shown on the pages, not all in chat
				suggestedAt[name] = GetTime()
				ns.Print(("%s suggests %s."):format(name, ns.QuestLink(quests))) -- in your own chat window: only you see it
			end
		end
	else
		return
	end
	Changed()
end

-- Asks the party's Journals whether they have done this quest, with every other one asked
-- in the same moment, in one message.
local function AskStates(questID)
	if asked[questID] then
		return
	end
	asked[questID] = true
	if asking then
		table.insert(asking, questID)
		return
	end
	asking = { questID }
	C_Timer.After(0.5, function()
		local ids = asking
		asking = nil
		if not (IsOn() and Channel()) or InCombatLockdown() then
			for _, id in ipairs(ids) do
				asked[id] = nil -- asked later, when it shows again
			end
			return
		end
		for first = 1, #ids, MAX_ASK do
			Send(Party:Serialize("ask", PROTOCOL, { unpack(ids, first, math.min(#ids, first + MAX_ASK - 1)) }))
		end
	end)
end

-- Those who left the party are forgotten; anyone new is asked for their log, once, Journal or not.
local function RosterChanged()
	units = nil
	local names, isNew = MemberNames(), false
	for name in pairs(members) do
		if not names[name] then
			members[name] = nil
		end
	end
	for name in pairs(seen) do
		if not names[name] then
			seen[name], suggestedAt[name] = nil, nil
		end
	end
	for name in pairs(names) do
		if not seen[name] then
			seen[name], isNew = true, true
		end
	end
	if isNew then
		asked, mySuggestions = {}, {} -- the newcomer has not been asked or suggested anything yet
		ScheduleShare(true)
	end
	if not IsInGroup() then
		suggested, mySuggestions = {}, {}
	end
	Changed()
end

-- One of them gained a level: what they can pick up is asked again.
local function LevelChanged(unit)
	if type(unit) ~= "string" or not (unit:find("^party%d") or unit:find("^raid%d")) then
		return
	end
	local member = members[NameOf(unit) or ""]
	if member and member.states then
		member.states, asked = {}, {}
		Changed()
	end
end

-- The others in your party on this quest, in party order:
-- { name, unit, class, hasJournal, isReady, isFailed, isDone, isSuggester, counts = { fulfilled, required, ... } }.
-- withDone: those who have done it too (a chain's steps, a quest's own page). nil when none.
function ns.PartyOn(questID, withDone)
	if type(questID) ~= "number" or not ns.Setting("shareParty") or not IsInGroup() then
		return nil
	end
	local found
	for _, unit in ipairs(PartyUnits()) do
		local name = NameOf(unit)
		local member = name and members[name]
		local entry
		if member and member.quests then
			local counts = member.quests[questID]
			if counts then
				entry = { hasJournal = true, isReady = counts[1] == READY, isFailed = counts[1] == FAILED, counts = { unpack(counts, 2) } }
			elseif withDone and member.states[questID] then
				entry = member.states[questID][1] == "done" and { hasJournal = true, isDone = true } or nil
			elseif withDone then
				AskStates(questID)
			end
			if not entry and suggested[questID] == name then
				entry = { hasJournal = true, isSuggester = true }
			end
		elseif name and C_QuestLog.IsUnitOnQuest then
			-- In some places the game keeps this to itself: then it is not known, and not shown.
			local ok, isOn = pcall(function()
				return C_QuestLog.IsUnitOnQuest(unit, questID) and true or false
			end)
			if ok and isOn then
				entry = {}
			end
		end
		if entry then
			entry.name, entry.unit, entry.class = name, unit, select(2, UnitClass(unit))
			found = found or {}
			table.insert(found, entry)
		end
	end
	return found
end

-- How far one of them is: "ready to hand in", "5/8, 2/4", or "on it" when that is all that is known.
function ns.PartyProgress(member)
	if member.isSuggester then
		return "suggested it"
	elseif member.isDone then
		return "done"
	elseif member.isReady then
		return "ready to hand in"
	elseif member.isFailed then
		return "failed"
	end
	local parts = {}
	for index = 1, #(member.counts or {}), 2 do
		if (member.counts[index + 1] or 0) > 0 then
			table.insert(parts, member.counts[index] .. "/" .. member.counts[index + 1])
		end
	end
	return #parts > 0 and table.concat(parts, ", ") or "on it"
end

-- "Earl 5/8, Kim ready to hand in": the party on this quest, for one line of text. nil when none.
function ns.PartyLine(questID, withDone)
	local party = ns.PartyOn(questID, withDone)
	if not party then
		return nil
	end
	local parts = {}
	for _, member in ipairs(party) do
		table.insert(parts, member.name .. " " .. ns.PartyProgress(member))
	end
	return table.concat(parts, ", ")
end

-- The party under a tooltip already shown: one line each, the name in its class colour.
function ns.AddPartyLines(tooltip, questID, withDone)
	local party = ns.PartyOn(questID, withDone)
	if not party then
		return false
	end
	if (tooltip:NumLines() or 0) > 1 then -- apart from what the tooltip says already; a bare name needs no gap
		tooltip:AddLine(" ")
	end
	for _, member in ipairs(party) do
		local color = member.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[member.class]
		tooltip:AddDoubleLine(member.name, ns.PartyProgress(member), color and color.r or 1, color and color.g or 1, color and color.b or 1, 1, 1, 1)
	end
	return true
end

-- Someone else in your party runs Journal, and so can be sent a suggestion.
function ns.PartyHasJournal()
	if not IsOn() or not IsInGroup() then
		return false
	end
	for name in pairs(MemberNames()) do
		if members[name] and members[name].quests then
			return true
		end
	end
	return false
end

-- Suggests a quest to the party's Journals: a line in their own chat window, and you on its page
-- and rows for them. Nothing is accepted for anyone.
function ns.PartySuggest(questID)
	if not ns.PartyHasJournal() or not IsQuestID(questID) or InCombatLockdown() then
		return false
	end
	mySuggestions[questID] = true
	Send(Party:Serialize("suggest", PROTOCOL, questID))
	return true
end

-- The others in your party who can pick this quest up now, as their own Journal sees it:
-- a list of names, or nil. Asks them, the first time; the page fills in when they answer.
function ns.PartyCanDo(questID)
	if not IsOn() or not IsInGroup() then
		return nil
	end
	local found
	for name in pairs(MemberNames()) do
		local member = members[name]
		if member and member.states then
			local answer = member.states[questID]
			if not answer then
				AskStates(questID)
			elseif answer[1] == "ready" then
				found = found or {}
				table.insert(found, name)
			end
		end
	end
	if found then
		table.sort(found)
	end
	return found
end

function ns.PartySuggested(questID)
	return mySuggestions[questID] == true
end

-- The setting: turned off, the party is told to forget you, and you them.
function ns.PartySettingChanged(isOn)
	if isOn then
		sentLog = nil
		ScheduleShare(true)
	else
		-- In a fight nothing is sent: what waited is dropped, and "off" goes once it is over.
		waitedOutFight = InCombatLockdown() and { off = true } or nil
		if Party.SendCommMessage and Channel() and not InCombatLockdown() then
			Send(Party:Serialize("off", PROTOCOL))
		end
		members, sentLog, asked, suggested, mySuggestions, seen = {}, nil, {}, {}, {}, {}
		toAnswer, answerCount = {}, 0
	end
	Changed()
end

local watcher = CreateFrame("Frame")
watcher:RegisterEvent("ADDON_LOADED")
watcher:SetScript("OnEvent", function(self, event, name)
	if event == "ADDON_LOADED" then
		if name ~= "Journal" then
			return
		end
		self:UnregisterEvent("ADDON_LOADED")
		local comm, serializer = LibStub and LibStub("AceComm-3.0", true), LibStub and LibStub("AceSerializer-3.0", true)
		if not (comm and serializer) then
			return
		end
		comm:Embed(Party)
		serializer:Embed(Party)
		Party:RegisterComm(PREFIX)
		self:RegisterEvent("GROUP_ROSTER_UPDATE")
		self:RegisterEvent("PLAYER_ENTERING_WORLD")
		self:RegisterEvent("QUEST_LOG_UPDATE")
		self:RegisterEvent("PLAYER_REGEN_ENABLED")
		self:RegisterEvent("UNIT_LEVEL")
	elseif event == "GROUP_ROSTER_UPDATE" then
		RosterChanged()
	elseif event == "PLAYER_ENTERING_WORLD" then
		sentLog, units = nil, nil
		if IsInGroup() then
			ScheduleShare(true)
		end
	elseif event == "UNIT_LEVEL" then
		LevelChanged(name)
	elseif event == "PLAYER_REGEN_ENABLED" then
		local waited = waitedOutFight
		waitedOutFight = nil
		if waited and waited.off and not ns.Setting("shareParty") then -- turned off during the fight
			if Party.SendCommMessage then
				Send(Party:Serialize("off", PROTOCOL))
			end
		elseif waited then
			ScheduleShare(waited.ask, waited.force)
			if waited.answer then
				ScheduleAnswer()
			end
		end
	elseif event == "QUEST_LOG_UPDATE" and IsInGroup() then
		ScheduleShare(false)
	end
end)
