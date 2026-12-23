-- Every time you died: who did it, where, and at what level. A page to read back, not a warning.
local _, ns = ...

local MAX_LISTED, MAX_RANKED = 60, 8
local WEEK = 7 * 86400

local flows

local function Add(entries, entry)
	table.insert(entries, entry)
end

local function Killer(death)
	return death.killer or "Killer not recorded"
end

-- { { name, count } } most first.
local function Ranked(deaths, keyOf)
	local counts, order = {}, {}
	for _, death in ipairs(deaths) do
		local key = keyOf(death)
		if key then
			if not counts[key] then
				table.insert(order, key)
			end
			counts[key] = (counts[key] or 0) + 1
		end
	end
	table.sort(order, function(a, b)
		return counts[a] > counts[b] or counts[a] == counts[b] and a < b
	end)
	local ranked = {}
	for _, key in ipairs(order) do
		table.insert(ranked, { name = key, count = counts[key] })
	end
	return ranked
end
ns.RankedDeaths = Ranked

local function Times(count)
	return count == 1 and "once" or count == 2 and "twice" or count .. " times"
end
ns.Times = Times

-- "Felwood, level 53, Fireball for 1,234"
local function DeathText(death)
	local parts = { death.zone, "level " .. death.level } -- both written down at the moment of death
	if death.spell then
		table.insert(parts, death.amount and ("%s for %s"):format(death.spell, BreakUpLargeNumbers(death.amount)) or death.spell)
	elseif death.amount then -- a blow without a spell: a melee hit
		table.insert(parts, ("a melee hit for %s"):format(BreakUpLargeNumbers(death.amount)))
	end
	return table.concat(parts, ", ")
end

local function ShowSpot(death)
	if death.map and death.x then
		ns.ShowPlace({ title = "Died", name = Killer(death), icon = "poi-graveyard-neutral", places = { { giver = Killer(death), map = death.map, x = death.x, y = death.y } } })
	end
end

-- The menus: the order of the list of deaths and which part of it shows, and the parts of the summary.
local DEATH_SORTS = {
	{ key = "newest", title = "Newest first" },
	{ key = "killer", title = "Killer" },
	{ key = "place", title = "Place" },
	{ key = "level", title = "Level" },
}
local DEATH_ORDERS = {
	newest = function(a, b)
		return a.time > b.time
	end,
	killer = function(a, b)
		return Killer(a) < Killer(b)
	end,
	place = function(a, b)
		return a.zone < b.zone
	end,
	level = function(a, b)
		return a.level < b.level
	end,
}
local DEATH_SHOWS = { { key = "week", title = "The last 7 days" }, { key = "earlier", title = "Earlier" } }
local RANK_SHOWS = { { key = "foes", title = "Killed you most" }, { key = "places", title = "Where you died most" } }

local function ListChoices()
	return ns.ListChoices("deaths", "newest")
end

local function RankChoices()
	return ns.ListChoices("deathRanks", nil)
end

function ns.ShowDeaths()
	local deaths = ns.Deaths()
	local isWide = ns.ui.IsWide()
	local entries = { { title = "Deaths" } }
	local isRecording = ns.Setting("recordDeaths")
	-- The menus only where there is something to sort; the ranks' own menu goes with the ranks.
	flows[1].menuButton:SetShown(#deaths > 0 and not isWide)
	flows[3].menuButton:SetShown(#deaths > 0 and isWide)
	flows[2].menuButton:SetShown(#deaths > 0)
	if not isRecording then
		Add(entries, { text = "Deaths are not being written down: Record deaths is off in the settings.", faded = true })
	end
	if #deaths == 0 then
		if isRecording then
			Add(entries, { text = "You have not died since the journal started counting. Long may it last.", faded = true })
		end
		flows[1]:Fill(entries, "deaths")
		for index = 2, 4 do
			flows[index]:Fill({}, "deaths")
		end
		return
	end
	local week, since = 0, time() - WEEK
	for _, death in ipairs(deaths) do
		week = week + (death.time >= since and 1 or 0)
	end
	local foes = Ranked(deaths, function(death)
		return death.killer
	end)
	local places = Ranked(deaths, function(death)
		return death.zone
	end)
	-- The oldest are let go after a while; the count keeps them all.
	local total = math.max(#deaths, JournalCharDB.deathCount or 0)
	local countTip = { ("The first one kept here: %s."):format(ns.Date("%d %B %Y", deaths[1].time)) }
	if total > #deaths then
		table.insert(countTip, total - #deaths == 1 and "The oldest is no longer kept here." or ("The oldest %d are no longer kept here."):format(total - #deaths))
	end
	local tiles = {
		{ texture = "Interface\\Icons\\Ability_Rogue_FeignDeath", value = tostring(total), label = "deaths in all", tip = countTip },
		{ texture = "Interface\\Icons\\INV_Misc_PocketWatch_02", value = tostring(week), label = "in the last 7 days", dim = week == 0 },
	}
	if foes[1] then
		table.insert(tiles, { texture = "Interface\\Icons\\Ability_Creature_Cursed_02", value = foes[1].name, label = "killed you " .. Times(foes[1].count),
			tip = { ("%s killed you %s."):format(foes[1].name, Times(foes[1].count)) } })
	end
	if places[1] then
		table.insert(tiles, { texture = "Interface\\Icons\\INV_Misc_Map_01", value = places[1].name, label = "you died there " .. Times(places[1].count),
			tip = { ("You died in %s %s."):format(places[1].name, Times(places[1].count)) } })
	end
	Add(entries, { card = { name = total == 1 and "1 death" or ("%d deaths"):format(total), sub = "Click one below to see where it happened.", tiles = tiles } })
	-- Who and where: under the card, or on the next column of a wide book.
	local ranks, rankHidden = {}, RankChoices().hidden
	if not rankHidden.foes then
		Add(ranks, { heading = "Killed you most" })
	end
	for index = 1, rankHidden.foes and 0 or math.min(MAX_RANKED, #foes) do
		Add(ranks, { name = foes[index].name, right = Times(foes[index].count), onClick = function()
			ns.LookUp(foes[index].name, true)
		end })
	end
	if #foes == 0 and not rankHidden.foes then
		Add(ranks, { text = "The game did not say who.", faded = true })
	end
	if not rankHidden.places then
		Add(ranks, { heading = "Where you died most" })
	end
	for index = 1, rankHidden.places and 0 or math.min(MAX_RANKED, #places) do
		Add(ranks, { name = places[index].name, right = Times(places[index].count) })
	end
	local choices, listed = ListChoices(), {}
	for _, death in ipairs(deaths) do
		if not choices.hidden[death.time >= since and "week" or "earlier"] then
			table.insert(listed, death) -- a copy of the list: the saved one stays in the order it happened
		end
	end
	ns.SortBy(listed, choices, DEATH_ORDERS)
	local recent = { { heading = choices.sort == "newest" and not choices.isReversed and "Most recent" or "Your deaths" } }
	for index = 1, math.min(MAX_LISTED, #listed) do
		local death = listed[index]
		Add(recent, {
			icon = "poi-graveyard-neutral",
			name = Killer(death),
			sub = DeathText(death),
			right = ns.Date("%d %b", death.time) .. date(", %H:%M", death.time),
			onClick = death.map and death.x and function()
				ShowSpot(death)
			end or nil,
		})
	end
	if #listed > MAX_LISTED then
		Add(recent, { text = ("And %d more."):format(#listed - MAX_LISTED), faded = true })
	elseif #listed == 0 then
		Add(recent, { text = "None in the part you chose to show.", faded = true })
	end
	if isWide then
		flows[1]:Fill(entries, "deaths")
		flows[3]:Fill(ranks, "deaths")
		flows[2]:Fill(recent, "deathlist")
		flows[4]:Fill({}, "deathlist")
		return
	end
	for _, entry in ipairs(ranks) do
		Add(entries, entry)
	end
	flows[1]:Fill(entries, "deaths")
	flows[2]:Fill(recent, "deathlist")
end

function ns.CreateDeaths(body)
	local panel = CreateFrame("Frame", nil, body)
	panel:SetAllPoints()
	flows = { ns.CreateFlow(panel), ns.CreateFlow(panel), ns.CreateFlow(panel), ns.CreateFlow(panel) }
	panel.flows = flows
	for _, index in ipairs({ 1, 3 }) do -- the ranks: under the card, or their own column in a wide book
		flows[index]:SetMenu(function(root)
			ns.MenuShows(root, RankChoices(), RANK_SHOWS, ns.ShowDeaths)
		end, "Choose what this page shows")
	end
	flows[2]:SetMenu(function(root)
		ns.MenuSorts(root, ListChoices(), DEATH_SORTS, ns.ShowDeaths)
		root:CreateDivider()
		ns.MenuShows(root, ListChoices(), DEATH_SHOWS, ns.ShowDeaths)
	end)
	function panel.Layout()
		local isWide = ns.ui.IsWide()
		local count = isWide and 2 or 1
		flows[1]:Place("left", 1, count, ns.ui.VIEWS_HEIGHT)
		flows[2]:Place("right", 1, count)
		flows[3]:Place("left", 2, 2)
		flows[4]:Place("right", 2, 2)
		flows[3].scroll:SetShown(isWide)
		flows[4].scroll:SetShown(isWide)
	end
	return panel
end
