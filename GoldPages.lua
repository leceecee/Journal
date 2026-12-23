-- The Gold page of the Satchel: what you earned, and the story of each day.
local _, ns = ...

local CHART_DAYS = 30
local MAX_ITEMS = 10
local CITY_NAMES = { orgrimmar = "Orgrimmar", undercity = "Undercity", thunderbluff = "Thunder Bluff", stormwind = "Stormwind", ironforge = "Ironforge", darnassus = "Darnassus" }

local flows

local function Add(entries, entry)
	table.insert(entries, entry)
end

local function Plural(count, word)
	return ("%d %s%s"):format(count, word, count == 1 and "" or "s")
end

-- The sum of a field over the last days.
local function Sum(days, field, count)
	local sum = 0
	for index = math.max(1, #days - count + 1), #days do
		sum = sum + days[index][field]
	end
	return sum
end

local function AddChart(entries, days, field)
	local bars = {}
	for index, day in ipairs(days) do
		bars[index] = { value = day[field], label = ns.Date("%d %B", day.time) }
	end
	Add(entries, { chart = bars })
end

local function AddTotals(entries, days, field)
	for _, span in ipairs({ { "Today", 1 }, { "Last 7 days", 7 }, { "Last 30 days", 30 } }) do
		Add(entries, { name = span[1], right = ns.Money(Sum(days, field, span[2])) })
	end
end

local function AddPortals(entries, days)
	local portals = ns.PortalGold()
	if portals.count == 0 or not ns.SellsPortals() then
		return
	end
	Add(entries, { heading = "Portals sold, all your mages" }) -- the portal record is kept for the account
	AddChart(entries, days, "portals")
	AddTotals(entries, days, "portals")
	Add(entries, { name = "All time", sub = ("%s, %s in tips"):format(Plural(portals.count, "portal"), ns.Money(portals.tips or 0)), right = ns.Money(portals.total) })
	local cities = {}
	for city, count in pairs(portals.cities) do
		table.insert(cities, { name = CITY_NAMES[city] or city, count = count })
	end
	table.sort(cities, function(a, b)
		if a.count ~= b.count then
			return a.count > b.count
		end
		return a.name < b.name
	end)
	for _, city in ipairs(cities) do
		Add(entries, { name = city.name, right = Plural(city.count, "portal"), icon = "poi-town" })
	end
end

-- Enchants, water and crafts sold through Services; portals are counted above with PortalShop's.
local function AddServices(entries, days)
	local byDay, byService, me, offers = {}, {}, UnitGUID("player"), {}
	for _, service in ipairs(ns.MyServices()) do
		offers[service.key] = true
	end
	for _, sale in ipairs(ns.ServiceGold().sales) do
		local isMine = sale.by == me or (sale.by == nil and offers[sale.service]) -- this character's, as the Diary counts
		if isMine and sale.service ~= "portals" then
			local key = date("%Y-%m-%d", sale.at)
			byDay[key] = (byDay[key] or 0) + sale.gold
			local service = byService[sale.service] or { gold = 0, count = 0, name = sale.service }
			byService[sale.service] = service
			service.gold, service.count = service.gold + sale.gold, service.count + 1
		end
	end
	if not next(byService) then
		return
	end
	Add(entries, { heading = "Services sold" })
	for _, day in ipairs(days) do
		day.services = byDay[day.key] or 0
	end
	AddChart(entries, days, "services")
	AddTotals(entries, days, "services")
	for key, service in pairs(byService) do
		local skill = tonumber(key:match("^craft:(%d+)$"))
		Add(entries, { name = skill and ns.CRAFTS[skill] or (key == "supplies" and "Food and water") or key, right = ns.Money(service.gold), sub = Plural(service.count, "sale") })
	end
end

local function AddAuctions(entries, days)
	if Sum(days, "sales", CHART_DAYS) == 0 and Sum(days, "spent", CHART_DAYS) == 0 then
		return
	end
	Add(entries, { heading = "Auction sales" })
	AddChart(entries, days, "sold")
	AddTotals(entries, days, "sold")
	Add(entries, { name = "Spent on auctions, last 30 days", right = ns.Money(Sum(days, "spent", CHART_DAYS)) })
end

local function AddBestSellers(entries)
	local items = Goldwright and Goldwright.LedgerItems and Goldwright.LedgerItems(CHART_DAYS) or {}
	local sold = {}
	for _, item in ipairs(items) do
		if item.sold > 0 then
			table.insert(sold, item)
		end
	end
	if #sold == 0 then
		return
	end
	Add(entries, { heading = "Best sellers this month, all your characters" })
	for index = 1, math.min(MAX_ITEMS, #sold) do
		local item = sold[index]
		local known = ns.ItemByName(item.item) -- the ledger only keeps names
		local entry = known and ns.LoreEntry(known) or { name = item.item }
		entry.sub, entry.right = ("%d sold"):format(item.sold), ns.Money(item.net)
		Add(entries, entry)
	end
end

-- "reached level 54, 3 quests done, 5 portals, Felwood"
function ns.DayText(day)
	local parts, record = {}, day.record
	if record then
		for _, level in ipairs(record.levels) do
			table.insert(parts, "reached level " .. level)
		end
		if #record.quests > 0 then
			table.insert(parts, Plural(#record.quests, "quest") .. " done")
		end
	end
	if day.portalCount > 0 then
		table.insert(parts, Plural(day.portalCount, "portal"))
	end
	if day.sales > 0 then
		table.insert(parts, Plural(day.sales, "auction") .. " sold")
	end
	if record and record.treasures then
		table.insert(parts, Plural(#record.treasures, "treasure"))
	end
	if record and record.bosses then
		table.insert(parts, #record.bosses == 1 and "1 boss" or #record.bosses .. " bosses")
	end
	if record and #record.zones > 0 then
		table.insert(parts, table.concat(record.zones, ", ", 1, math.min(3, #record.zones)))
	end
	return table.concat(parts, ", ")
end

local function AddDays(entries, days)
	Add(entries, { title = "Day by day" })
	local isEmpty = true
	for index = #days, 1, -1 do
		local day = days[index]
		local text, earned = ns.DayText(day), day.portals + day.sold
		if text ~= "" or earned > 0 or day.change ~= 0 then
			isEmpty = false
			local change = day.change ~= 0 and ("your purse %s%s"):format(day.change > 0 and "+" or "", ns.Money(day.change)) or nil
			Add(entries, {
				name = ns.Date("%A %d %B", day.time),
				sub = text ~= "" and change and text .. ", " .. change or (change or text),
				right = earned > 0 and ns.Money(earned) or nil,
				onClick = function()
					ns.OpenDay(day.key)
				end,
			})
		end
	end
	if isEmpty then
		Add(entries, { text = "Your story starts today. Quests, levels, places and gold are written down here as you play.", faded = true })
	end
end

function ns.ShowGold()
	local days = ns.GoldDays(CHART_DAYS)
	local week = Sum(days, "portals", 7) + Sum(days, "sold", 7)
	local carry = "You carry " .. ns.Money(GetMoney())
	if week > 0 then
		carry = ("%s\nFrom portals and auctions in the last 7 days: %s"):format(carry, ns.Money(week))
	end
	local entries = { { title = "Gold" }, { text = carry, faded = true } }
	local isWide, count = ns.ui.IsWide(), 2
	AddPortals(entries, days)
	if isWide and #entries > 2 then
		flows[1]:Fill(entries, "gold")
		entries, count = {}, 0
	end
	AddServices(entries, days)
	AddAuctions(entries, days)
	if #entries == 2 and count == 2 then
		Add(entries, { text = "No sales yet. Gold from portals and auctions is counted here, day by day.", faded = true })
	end
	flows[count == 0 and 3 or 1]:Fill(entries, "gold")
	if count > 0 then
		flows[3]:Fill({}, "gold")
	end
	entries = {}
	AddDays(entries, days)
	if isWide then
		flows[2]:Fill(entries, "days")
		entries = {}
	end
	AddBestSellers(entries)
	flows[isWide and 4 or 2]:Fill(entries, "days")
end

function ns.CreateGold(body)
	local panel = CreateFrame("Frame", nil, body)
	panel:SetAllPoints()
	flows = { ns.CreateFlow(panel), ns.CreateFlow(panel), ns.CreateFlow(panel), ns.CreateFlow(panel) }
	panel.flows = flows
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
