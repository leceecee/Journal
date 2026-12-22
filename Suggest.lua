-- The book's search box: while you type, the ten likeliest things in the whole game drop down under
-- it. A quest opens its page, a zone the map, a dungeon its page, anything else its Lookup page.
local _, ns = ...

local MAX_SHOWN = 10
local MIN_TEXT = 2
local ROW_HEIGHT = 30
local WIDTH = 320
local QUEST_ICON = "Interface\\Icons\\INV_Misc_Note_01"
local LORE_KINDS = { "item", "creature", "recipe", "object", "faction" }
-- Only to break ties: a place first, then things, then quests; a quest in your log before them all.
local KIND_ORDER = { carried = 0, zone = 1, dungeon = 1, item = 2, creature = 3, recipe = 4, object = 5, faction = 6, chain = 7, quest = 8 }

local box, list

-- How well a name fits: whole name, start of the name, start of a word, anywhere. Lower is better.
local function Fit(name, text)
	name = name:lower()
	local fit = name == text and 0 or name:find(text, 1, true) == 1 and 1 or name:find(" " .. text, 1, true) and 2 or 3
	return fit * 1000 + #name
end

local function Has(name, words)
	name = name:lower()
	for _, word in ipairs(words) do
		if not name:find(word, 1, true) then
			return false
		end
	end
	return true
end

-- { name, sub, icon or texture, score, Open }, the best first, at most `limit`.
function ns.Suggestions(text, limit)
	text = strtrim(text or ""):lower()
	local found, words = {}, {}
	if #text < MIN_TEXT then
		return found
	end
	for word in text:gmatch("%S+") do
		table.insert(words, word)
	end
	local function Offer(kind, name, sub, Open, look)
		local suggestion = { name = name, sub = sub, Open = Open, score = Fit(name, text) * 10 + KIND_ORDER[kind] }
		for key, value in pairs(look or {}) do
			suggestion[key] = value
		end
		table.insert(found, suggestion)
	end
	for _, zone in ipairs(ns.Zones()) do
		if Has(zone.name, words) then
			local mapID = ns.MapByName(zone.name)
			if zone.isPlace and mapID then
				Offer("zone", zone.name, "Zone, on the map", function()
					ns.FocusZone(mapID)
				end, { icon = "poi-town" })
			elseif not zone.isPlace then
				Offer("zone", zone.name, "Quests", function()
					ns.OpenItem(zone)
				end, { icon = "questlog-questtypeicon-class" })
			end
		end
	end
	for _, dungeon in ipairs(ns.Dungeons()) do
		if Has(dungeon.name, words) then
			Offer("dungeon", dungeon.name, dungeon.isRaid and "Raid" or "Dungeon", function()
				ns.OpenItem(dungeon)
			end, { icon = dungeon.isRaid and "Raid" or "Dungeon" })
		end
	end
	for _, chain in ipairs(ns.Chains()) do
		if Has(chain.name, words) then
			Offer("chain", chain.name, "Quest chain", function()
				ns.OpenItem(chain)
			end, { icon = "questlog-questtypeicon-story" })
		end
	end
	-- Quests by title: one row a title, the one you carry or can do first.
	local byTitle = {}
	for questID, info in pairs(ns.QUEST_INFO) do
		local title = type(info[1]) == "string" and info[1]
		if title and title:sub(1, 1) ~= "<" and Has(title, words) then
			local rank = (ns.LogQuest(questID) and 0 or ns.IsEligible(questID) and 1 or 2) * 1e7 + questID
			if not byTitle[title] or rank < byTitle[title].rank then
				byTitle[title] = { rank = rank, id = questID, level = info[2] or 0 }
			end
		end
	end
	for title, best in pairs(byTitle) do
		if best.rank < 2e7 then -- one this character can have
			local sub = (best.rank < 1e7 and "In your log, quest" or "Quest") .. (best.level > 0 and (", level %d"):format(best.level) or "")
			Offer(best.rank < 1e7 and "carried" or "quest", title, sub, function()
				ns.OpenQuest(best.id)
			end, { texture = QUEST_ICON })
		end
	end
	local here = C_Map.GetBestMapForUnit("player")
	for _, kind in ipairs(LORE_KINDS) do
		for _, entry in ipairs(ns.FindLore(kind, text)) do
			Offer(kind, entry.name, nil, function()
				ns.OpenLore(entry.kind, entry.id)
			end, { lore = entry })
			if entry.kind == "creature" and (entry.isTrainer or ns.TrainerCraft(entry.id)) then
				-- A trainer is found by what it trains, not its name: the ones where you are come first.
				local place = entry.places and entry.places[1]
				found[#found].score = found[#found].score - (place and place.map == here and 5000 or 0) -- more than a name's length, less than a better match
			end
		end
	end
	table.sort(found, function(a, b)
		if a.score ~= b.score then
			return a.score < b.score
		end
		return a.name < b.name
	end)
	for index = #found, (limit or MAX_SHOWN) + 1, -1 do
		found[index] = nil
	end
	for _, suggestion in ipairs(found) do -- a thing's own line and picture, only for the few shown
		if suggestion.lore then
			local entry = ns.LoreEntry(suggestion.lore)
			suggestion.name, suggestion.sub, suggestion.icon, suggestion.texture = entry.name, entry.sub, entry.icon, entry.texture
		end
	end
	return found
end

local function Hide()
	if list then
		list:Hide()
	end
end

local function Go(index)
	local suggestion = list and list.found[index]
	if not suggestion then
		return false
	end
	Hide()
	box:ClearFocus()
	PlaySound(SOUNDKIT.IG_ABILITY_PAGE_TURN)
	suggestion.Open()
	return true
end

local function Select(index)
	list.chosen = index
	for at, row in ipairs(list.rows) do
		row.chosen:SetShown(at == index)
	end
end

local function CreateRow(index)
	local row = CreateFrame("Button", nil, list)
	row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
	row.chosen = row:CreateTexture(nil, "BACKGROUND")
	row.chosen:SetAllPoints()
	row.chosen:SetColorTexture(1, 0.82, 0, 0.12)
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(20, 20)
	row.icon:SetPoint("LEFT", 2, 0)
	row.name = row:CreateFontString(nil, "OVERLAY", ns.Font("GameFontHighlight")) -- the book's text size
	row.name:SetPoint("TOPLEFT", 28, -3)
	row.name:SetPoint("RIGHT", -4, 0)
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)
	row.sub = row:CreateFontString(nil, "OVERLAY", ns.Font("GameFontDisableSmall"))
	row.sub:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -1)
	row.sub:SetPoint("RIGHT", -4, 0)
	row.sub:SetJustifyH("LEFT")
	row.sub:SetWordWrap(false)
	row:SetScript("OnClick", function()
		Go(index)
	end)
	row:SetScript("OnEnter", function()
		Select(index)
	end)
	return row
end

local function Fill(text)
	local found = ns.Suggestions(text)
	if #found == 0 or not box:HasFocus() then
		Hide()
		return
	end
	-- The last row opens Lookup with every match, as its own page lists them.
	table.insert(found, {
		name = "See every result", sub = ("Look up \"%s\" in the whole game"):format(strtrim(text)),
		icon = "communities-icon-searchmagnifyingglass",
		Open = function()
			ns.OpenTab("lookup", strtrim(text):lower())
		end,
	})
	list.found = found
	local height = math.max(ROW_HEIGHT, math.ceil(ROW_HEIGHT * ns.Setting("textSize") / 100)) -- rows grow with the text
	for index, suggestion in ipairs(found) do
		local row = list.rows[index] or CreateRow(index)
		list.rows[index] = row
		row:SetHeight(height)
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", 6, -6 - (index - 1) * height)
		row:SetPoint("TOPRIGHT", -6, -6 - (index - 1) * height)
		row.name:SetText(suggestion.name)
		row.sub:SetText(suggestion.sub or "")
		if suggestion.texture then
			row.icon:SetTexture(suggestion.texture)
		elseif suggestion.icon then
			row.icon:SetAtlas(suggestion.icon)
		else
			row.icon:SetTexture(nil)
		end
		row:Show()
	end
	for index = #found + 1, #list.rows do
		list.rows[index]:Hide()
	end
	list:SetHeight(#found * height + 12)
	Select(1)
	list:Show()
end

-- Called once by the book, with its search box.
function ns.AttachSuggestions(searchBox)
	box = searchBox
	list = CreateFrame("Frame", nil, searchBox, "TooltipBackdropTemplate")
	list:SetFrameStrata("TOOLTIP")
	list:SetWidth(WIDTH)
	list:SetPoint("TOPRIGHT", searchBox, "BOTTOMRIGHT", 0, -2)
	list.paper = list:CreateTexture(nil, "BACKGROUND", nil, -8) -- solid: the page behind must not show through
	list.paper:SetPoint("TOPLEFT", 3, -3)
	list.paper:SetPoint("BOTTOMRIGHT", -3, 3)
	list.paper:SetColorTexture(0.06, 0.05, 0.04, 0.97)
	list:Hide()
	list.rows, list.found, list.chosen = {}, {}, 1
	box.suggestions = list
	local typing = 0 -- the search runs once typing pauses, not on every key
	box:HookScript("OnTextChanged", function(self, isTyped)
		if isTyped then
			typing = typing + 1
			local this = typing
			C_Timer.After(0.15, function()
				if this == typing then
					Fill(self:GetText())
				end
			end)
		end
	end)
	box:HookScript("OnEnterPressed", function()
		if list:IsShown() then
			Go(list.chosen)
		end
	end)
	box:HookScript("OnArrowPressed", function(_, key)
		if list:IsShown() then
			local count = #list.found
			Select(((list.chosen - 1 + (key == "UP" and -1 or key == "DOWN" and 1 or 0)) % count) + 1)
		end
	end)
	box:HookScript("OnEscapePressed", Hide)
	box:HookScript("OnEditFocusLost", function()
		C_Timer.After(0.2, function() -- a click on a row lands first
			if not box:HasFocus() then
				Hide()
			end
		end)
	end)
	box:HookScript("OnHide", Hide)
end
