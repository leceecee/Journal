-- Which Journal is newest: Journals in your party, raid and guild tell each other their version over
-- the game's hidden addon channel (nothing shows in chat), and a newer one is named once in chat. A
-- version heard is remembered, so the greeting on the next login still names it.
local _, ns = ...

local PREFIX = "JournalVersion"
local AGAIN = 60 -- seconds before your version goes to the same channel again
local ANSWER_WAIT = 5 -- at most, seconds before an older Journal is told about yours: one answer is enough

local Comm = {}
ns.VersionComm = Comm -- what other Journals say arrives here
local sentAt = {} -- [channel] = when your version last went there
local answering = {} -- [channel] = true while an answer waits
local isTold -- a newer version named in chat this session

-- "1.5.3" against "1.5.10": -1, 0 or 1, by each number in turn. nil for what is not a version.
local function Compare(a, b)
	if type(a) ~= "string" or type(b) ~= "string" or not a:match("^%d+[%.%d]*$") or not b:match("^%d+[%.%d]*$") then
		return nil
	end
	local x, y = {}, {}
	for n in a:gmatch("%d+") do
		x[#x + 1] = tonumber(n)
	end
	for n in b:gmatch("%d+") do
		y[#y + 1] = tonumber(n)
	end
	for index = 1, math.max(#x, #y) do
		local p, q = x[index] or 0, y[index] or 0
		if p ~= q then
			return p < q and -1 or 1
		end
	end
	return 0
end
ns.CompareVersions = Compare

-- A newer version heard, now or on an earlier day; forgotten once you have it.
function ns.NewerVersion()
	local heard = JournalDB and JournalDB.newerVersion
	if heard and Compare(heard, ns.Version()) == 1 then
		return heard
	end
	if JournalDB then
		JournalDB.newerVersion = nil
	end
end

local function Channels()
	local list = {}
	if IsInRaid() then
		table.insert(list, (IsInRaid(LE_PARTY_CATEGORY_HOME) and "RAID") or "INSTANCE_CHAT")
	elseif IsInGroup() then
		table.insert(list, (IsInGroup(LE_PARTY_CATEGORY_HOME) and "PARTY") or "INSTANCE_CHAT")
	end
	if IsInGuild() then
		table.insert(list, "GUILD")
	end
	return list
end

local function Send(channel)
	if (sentAt[channel] and GetTime() - sentAt[channel] < AGAIN) or ns.Version() == "" then
		return
	end
	sentAt[channel] = GetTime()
	pcall(Comm.SendCommMessage, Comm, PREFIX, ns.Version(), channel, nil, "BULK")
end

local function SendAll()
	for _, channel in ipairs(Channels()) do
		Send(channel)
	end
end

function Comm:OnCommReceived(prefix, text, channel, sender)
	if prefix ~= PREFIX or type(text) ~= "string" or type(sender) ~= "string" then
		return
	end
	if Ambiguate(sender, "none") == UnitName("player") then
		return
	end
	local order = Compare(text, ns.Version())
	if order == 1 then
		if not (JournalDB.newerVersion and Compare(JournalDB.newerVersion, text) >= 0) then
			JournalDB.newerVersion = text
		end
		if not isTold then
			isTold = true
			ns.Print(("A newer Journal is out: %s (you have %s). Get it from CurseForge or %s."):format(text, ns.Version(), ns.RELEASES))
		end
		answering[channel] = nil -- someone newer has spoken: no need to answer
	elseif order == 0 then
		answering[channel] = nil -- yours was said already
	elseif order == -1 and not answering[channel] then
		-- An older Journal: told about yours, after a moment, unless another Journal says it first.
		answering[channel] = true
		C_Timer.After(1 + math.random() * (ANSWER_WAIT - 1), function()
			if answering[channel] then
				answering[channel] = nil
				Send(channel)
			end
		end)
	end
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:SetScript("OnEvent", function(self, event, name)
	if event == "ADDON_LOADED" then
		if name ~= "Journal" then
			return
		end
		self:UnregisterEvent("ADDON_LOADED")
		local comm = LibStub and LibStub("AceComm-3.0", true)
		if not comm then
			return
		end
		comm:Embed(Comm)
		Comm:RegisterComm(PREFIX)
		self:RegisterEvent("PLAYER_ENTERING_WORLD")
		self:RegisterEvent("GROUP_JOINED")
		self:RegisterEvent("PLAYER_GUILD_UPDATE")
	elseif event == "PLAYER_ENTERING_WORLD" then
		self:UnregisterEvent("PLAYER_ENTERING_WORLD")
		C_Timer.After(10, SendAll) -- once the guild and group are known
	elseif event == "GROUP_JOINED" or event == "PLAYER_GUILD_UPDATE" then
		C_Timer.After(2, SendAll)
	end
end)
