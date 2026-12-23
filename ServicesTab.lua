-- The Services tab: what this character can sell, each with its own switch; who asked lately and
-- what came of it; and what people ask for most, so you know which recipes would sell.
local _, ns = ...

local MAX_RECENT, MAX_DEMAND, CHART_DAYS = 12, 12, 30
local DAY = 86400
local RESULTS = {
	invited = "invited", cannot = "you cannot do it yet", off = "its service was off", busy = "you were busy",
	["in your group"] = "already in your group", ["not your group to invite to"] = "you were not leading your group",
	["group full"] = "your group was full", ["invited already"] = "invited a moment before", ["declined before"] = "declined before",
	failed = "the invite failed", here = "you are in that city", runes = "no Rune of Portals",
	elsewhere = "they are in another place", listed = "listed: maybe in another city",
	waiting = "waiting: as many customers as you take are in your group", blocked = "on your block list",
	["not watching"] = "you do not watch chat",
}
local ON_COLOR, OFF_COLOR = "|cff1a7a1a", "|cff5a4a3a" -- dark enough for the parchment

local flows, chosen, shopPage, shopArg

local function Add(entries, entry)
	table.insert(entries, entry)
end

local function Ago(when)
	local seconds = time() - (when or 0)
	if seconds < 3600 then
		return ("%d min ago"):format(math.max(1, math.floor(seconds / 60)))
	elseif seconds < DAY then
		return ("%d h ago"):format(math.floor(seconds / 3600))
	end
	local days = math.floor(seconds / DAY)
	return days == 1 and "1 day ago" or ("%d days ago"):format(days)
end

local function OfferText(service)
	if service.key == "portals" then
		return service.count == 1 and "1 portal" or ("%d portals"):format(service.count)
	elseif service.key == "supplies" then
		local parts = {}
		if service.food > 0 then -- food first, as in the service's name
			table.insert(parts, ("food to level %d"):format(service.food))
		end
		if service.water > 0 then
			table.insert(parts, ("water to level %d"):format(service.water))
		end
		return table.concat(parts, ", "):gsub("^%l", string.upper)
	end
	return service.count == 1 and "1 recipe you know" or ("%d recipes you know"):format(service.count)
end

-- Whether a counted request can be done now: a recipe learned since, a portal, water of that level.
local function CanDoNow(demand, key)
	if demand.recipe then
		local recipe = ns.Lore("recipe", demand.recipe)
		return recipe and ns.KnowsRecipe(recipe) or false
	end
	local portal = key:match("^portal:(.+)$")
	if portal then
		for _, known in ipairs(ns.SERVICE_PORTALS) do
			if (portal == "any" or known.key == portal) and C_SpellBook.IsSpellKnown(known.spell) then
				return true
			end
		end
		return false
	end
	local kind, level = key:match("^(%a+):(%w+)$")
	if kind == "water" or kind == "food" then
		local best = ns.ConjuredLevel(kind)
		return best > 0 and best >= (tonumber(level) or 0)
	end
	return false
end

-- The counted requests of one service, or of all: { key, demand, canDo }, most asked first.
local function Demand(service)
	local list = {}
	for key, demand in pairs(ns.ServiceDemand()) do
		if not service or demand.service == service then
			table.insert(list, { key = key, demand = demand, canDo = CanDoNow(demand, key) })
		end
	end
	table.sort(list, function(a, b)
		if a.demand.count ~= b.demand.count then
			return a.demand.count > b.demand.count
		end
		return (a.demand.last or 0) > (b.demand.last or 0)
	end)
	return list
end

local function DemandEntry(item, showCraft)
	local demand = item.demand
	local recipe = demand.recipe and ns.Lore("recipe", demand.recipe)
	local entry = recipe and ns.LoreEntry(recipe) or { name = demand.name, icon = "communities-icon-chat" }
	entry.name = demand.name
	local craft = showCraft and demand.skill and ns.CRAFTS[demand.skill]
	entry.sub = ("%s%s, last %s"):format(craft and craft .. ": " or "", demand.count == 1 and "asked once" or ("asked by %d"):format(demand.count), Ago(demand.last))
	local here = ns.ServiceHere()
	local isHere = here and item.key == "portal:" .. here.key and ns.SellsShop() -- "not here" only to a mage
	entry.right = isHere and "Not here" or item.canDo and "You can" or nil
	local onEnter = entry.onEnter
	entry.onEnter = function(self)
		if onEnter then
			onEnter(self)
		else
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetText(demand.name)
		end
		if demand.phrase then
			GameTooltip:AddLine(" ")
			GameTooltip:AddLine(("Last asked: \"%s\""):format(demand.phrase), 0.8, 0.8, 0.8, true)
		end
		GameTooltip:Show()
	end
	return entry
end

local function SumDays(days, count)
	local sum = 0
	for back = 0, count - 1 do
		local day = days[date("%Y-%m-%d", time() - back * DAY)]
		sum = sum + (day and day.gold or 0)
	end
	return sum
end

-- What a service earned, from the sales Journal saw. Portals: the portal record, with every
-- portal PortalShop sold before Journal did.
local function Earned(service)
	if service == "portals" or service == "supplies" then -- one record holds both: split by the kind of sale
		local record = ns.PortalGold()
		local days, total, count = {}, 0, 0
		for key, day in pairs(record.days) do
			local gold, sold = ns.SplitMageDay(day, service)
			if gold > 0 then
				days[key] = { gold = gold }
				total, count = total + gold, count + sold
			end
		end
		if service == "portals" then -- the record's own totals reach back before its kept days
			local water = 0
			for _, day in pairs(record.days) do
				water = water + ns.SplitMageDay(day, "supplies")
			end
			return days, math.max(0, (record.total or 0) - water), record.count or count
		end
		return days, total, count
	end
	local days, total, count, me = {}, 0, 0, UnitGUID("player")
	for _, sale in ipairs(ns.ServiceGold().sales) do
		if sale.service == service and (sale.by == nil or sale.by == me) then -- nil: sold before sales knew their seller
			local key = date("%Y-%m-%d", sale.at)
			days[key] = days[key] or { gold = 0 }
			days[key].gold = days[key].gold + sale.gold
			total, count = total + sale.gold, count + 1
		end
	end
	return days, total, count
end

ns.ServiceEarned = Earned

local LimitRow, CraftShop -- further down

-- One request as a row: who, for what, and what came of it.
function ns.RequestEntry(request)
	return {
		icon = request.result == "invited" and "groupfinder-icon-friend" or "communities-icon-chat",
		name = request.name,
		sub = ("%s, %s"):format(request.from, RESULTS[request.result] or request.result),
		right = Ago(request.at),
		dim = request.result ~= "invited",
		onEnter = function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetText(request.from)
			GameTooltip:AddLine(request.text ~= "" and request.text or "In a whisper: its words are not kept.", 1, 1, 1, true)
			GameTooltip:Show()
		end,
	}
end

local function AddEarned(entries, service)
	local days, total, count = Earned(service)
	if count == 0 then
		return
	end
	Add(entries, { heading = "Earned" })
	local bars = {}
	for back = CHART_DAYS - 1, 0, -1 do
		local when = time() - back * DAY
		local day = days[date("%Y-%m-%d", when)]
		table.insert(bars, { value = day and day.gold or 0, label = ns.Date("%d %B", when) })
	end
	Add(entries, { chart = bars })
	for _, span in ipairs({ { "Today", 1 }, { "Last 7 days", 7 }, { "Last 30 days", 30 } }) do
		Add(entries, { name = span[1], right = ns.Money(SumDays(days, span[2])) })
	end
	Add(entries, { name = "All time", sub = ("%d sales"):format(count), right = ns.Money(total) })
end

local function ServiceRow(service)
	local isOn = ns.IsServiceOn(service.key)
	return {
		texture = service.icon,
		name = service.name,
		sub = OfferText(service),
		right = isOn and ON_COLOR .. "On|r" or OFF_COLOR .. "Off|r",
		selected = chosen == service.key and not shopPage,
		onClick = function()
			chosen, shopPage, shopArg = service.key, nil, nil
			ns.ShowServices()
		end,
	}
end

local function LeftPage(services)
	local entries = { { title = "Services" } }
	local offers = {}
	for _, service in ipairs(services) do
		offers[service.key] = true
	end
	local today = ns.ServiceGoldOn(date("%Y-%m-%d"), offers)
	if today > 0 then
		Add(entries, { text = ("Earned today: %s"):format(ns.Money(today)), faded = true })
	end
	Add(entries, { heading = "What you offer" })
	for _, service in ipairs(services) do
		Add(entries, ServiceRow(service))
	end
	if #services > 0 then
		Add(entries, LimitRow(nil))
		ns.AddYourShop(entries, shopPage)
	end
	if #services == 0 then
		Add(entries, { text = "Nothing to sell on this character: no portals, no conjured water or food, and no recipes of a craft.", faded = true })
	end
	local recent = {}
	for _, request in ipairs(ns.RecentRequests()) do
		if offers[request.service] then
			table.insert(recent, request)
		end
	end
	if #recent > 0 then
		Add(entries, { heading = "Asked for lately" })
		for index = 1, math.min(MAX_RECENT, #recent) do
			Add(entries, ns.RequestEntry(recent[index]))
		end
	end
	return entries
end

-- Customers at a time: for every service together (key nil), or for one, never above that.
-- With one at a time overall, each service is one at a time too, and its own row is locked.
function LimitRow(key)
	local all, own = ns.ServiceLimit(nil), ns.ServiceLimit(key)
	local isLocked = key and all == 1
	local value = key and own or all
	local text = value and tostring(value) or "No limit"
	local sub = not key and "For all your services together: while this many are in your group, nobody else is invited"
		or isLocked and "One at a time for all your services: change that on the Services tab"
		or all and ("Up to %d, the limit for all your services"):format(all)
		or "Only while fewer customers than this are in your group"
	return {
		texture = "Interface\\Icons\\INV_Misc_GroupNeedMore", -- a group, waiting for more
		name = key and "Customers at a time for this" or "Customers at a time",
		sub = sub,
		right = text,
		dim = isLocked or nil,
		onClick = function()
			if isLocked then
				return
			end
			local question = key and ("Customers at a time for this service%s.\nEmpty: no limit of its own."):format(all and (", up to " .. all) or "")
				or "Customers at a time, for all your services together.\nEmpty: no limit."
			ns.AskServiceText(question, value and tostring(value) or "", function(typed)
				typed = strtrim(typed or "")
				if typed ~= "" and not tonumber(typed) then
					return false
				end
				local count = tonumber(typed)
				if key and count and all and count > all then
					count = all
				end
				ns.SetServiceLimit(key, count)
			end)
		end,
	}
end

-- Who this craft invites: its own switch, or the one for every service until it is set.
local INVITES = {
	{ kind = "whisper", name = "Invite people who whisper you", own = "Whispers for something you can make: invited at once",
		all = { [true] = "As for every service: on", [false] = "As for every service: off" } },
	{ kind = "chat", name = "Invite people asking in chat right away", own = "Trade, General, say and yell, anywhere in town: invited at once",
		all = { [true] = "As for every service: only people near you. Click for Trade too", [false] = "As for every service: off. Click to turn it on, Trade too" } },
}

local function InviteRow(service, invite)
	local isOn, isOwn = ns.CraftInvite(service.key, invite.kind)
	local sub = isOwn and invite.own or invite.all[isOn]
	if invite.kind == "chat" and not (ns.Shop and ns.Shop.db and ns.Shop.db.profile.readChannels) then
		sub = "Watch Trade, General, say and yell is off (Finding customers): only whispers are heard"
	end
	return {
		icon = "common-icon-checkmark", gray = not isOn, -- as the switches for every service
		name = invite.name,
		sub = sub,
		right = not isOwn and OFF_COLOR .. "As for all|r" or isOn and ON_COLOR .. "On|r" or OFF_COLOR .. "Off|r",
		onClick = function() -- set here: on first, then on and off for this craft alone
			ns.SetCraftInvite(service.key, invite.kind, not (isOwn and isOn))
		end,
		onEnter = function(row)
			GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
			GameTooltip:SetText(invite.name)
			GameTooltip:AddLine(invite.own .. ", for " .. service.name .. " alone. Off: they wait in the shop window for your click.", 1, 1, 1, true)
			GameTooltip:AddLine("Unasked invites can get you reported. Click to turn it " .. ((isOwn and isOn) and "off." or "on."), 0.6, 0.8, 1, true)
			GameTooltip:Show()
		end,
	}
end

-- A craft's shop: who it invites, what you ask when you use your own materials.
function CraftShop(entries, service)
	Add(entries, { heading = "Who is invited for " .. service.name:lower() })
	for _, invite in ipairs(INVITES) do
		Add(entries, InviteRow(service, invite))
	end
	local markup = ns.ServiceMarkup(service.key)
	Add(entries, { heading = "Selling " .. service.name:lower() })
	Add(entries, {
		texture = "Interface\\Icons\\INV_Misc_Coin_02",
		name = "Price with your materials",
		sub = ("What they cost (auction or vendor, the lower), and %d%% on top"):format(markup),
		right = ("+%d%%"):format(markup),
		onClick = function()
			ns.AskServiceText(("%s with your own materials: what they cost (auction or vendor, the lower), and how much on top, in percent.\nEmpty: 20."):format(service.name),
				tostring(markup), function(typed)
					typed = strtrim((typed or ""):gsub("%%", ""))
					if typed ~= "" and not tonumber(typed) then
						return false
					end
					ns.SetServiceMarkup(service.key, typed ~= "" and tonumber(typed) or nil)
				end)
		end,
		onEnter = function(row)
			GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
			GameTooltip:SetText("Price with your materials")
			GameTooltip:AddLine("Shown beside each customer in the shop window, for when they ask you to supply the materials. Prices come from your Auctionator scans, or Goldwright's market values.", 1, 1, 1, true)
			GameTooltip:AddLine("Click to change it", 0.6, 0.8, 1, true)
			GameTooltip:Show()
		end,
	})
end

local function ServicePage(service)
	local isOn = ns.IsServiceOn(service.key)
	local entries = { { title = service.name }, { text = OfferText(service), faded = true } }
	if service.key == "portals" then
		local runes, isFree, warn = ns.PortalRunes()
		local here = ns.ServiceHere()
		Add(entries, {
			texture = 134419, -- Rune of Portals
			name = isFree and "Your portals cost no rune" or runes == 1 and "1 Rune of Portals" or ("%d Runes of Portals"):format(runes),
			sub = isFree and "Journal saw a portal leave your runes alone" or runes == 0 and "Nobody is invited for a portal until you have one"
				or runes < warn and "Running low" or "One for each portal",
			right = not isFree and runes < warn and "|cffa01010Low|r" or nil,
		})
		if here then
			Add(entries, { text = ("You are in %s: nobody is offered a portal to it here."):format(here.name), faded = true })
		end
	end
	local isShop = service.key == "portals" or service.key == "supplies"
	if isShop and ns.PortalShopRunning() then
		Add(entries, { text = "PortalShop is still turned on. Journal sells portals and supplies itself now: turn PortalShop off in the AddOns list, or both would invite and count the same people.", faded = true })
	end
	Add(entries, {
		texture = "Interface\\GossipFrame\\VendorGossipIcon", -- the game's own merchant sign
		name = "Shop window",
		sub = "Who asked, and a button for what they want. Open shop or Close shop there.",
		right = isOn and ON_COLOR .. "Open|r" or OFF_COLOR .. "Closed|r",
		onClick = function()
			ns.ToggleServicePane(service.key)
		end,
	})
	if service.key ~= "supplies" then -- nobody is invited for water: no limit to set
		Add(entries, LimitRow(service.key))
	end
	if service.key == "portals" then
		ns.AddPortalShop(entries)
	elseif service.key == "supplies" then
		local hasPortals = false
		for _, other in ipairs(ns.MyServices()) do
			hasPortals = hasPortals or other.key == "portals"
		end
		ns.AddSupplyShop(entries, hasPortals)
	else
		CraftShop(entries, service)
	end
	local wanted, done = {}, {}
	for _, item in ipairs(Demand(service.key)) do
		table.insert(item.canDo and done or wanted, item)
	end
	if #done > 0 then -- what you can sell them first; what you lack below
		Add(entries, { heading = ("Asked for, and yours (%d)"):format(#done) })
		for index = 1, math.min(MAX_DEMAND, #done) do
			Add(entries, DemandEntry(done[index]))
		end
	end
	if #wanted > 0 then
		Add(entries, { heading = ("Asked for, not yet yours (%d)"):format(#wanted) })
		for index = 1, math.min(MAX_DEMAND, #wanted) do
			Add(entries, DemandEntry(wanted[index]))
		end
	end
	AddEarned(entries, service.key)
	return entries
end

-- Without a service of your own: everything people ask for, so you can see what is wanted.
-- (With services, the lists show only what this character can do.)
local function DemandPage()
	local entries = { { title = "Asked for in chat" } }
	local all = Demand(nil)
	if #all == 0 then
		Add(entries, { text = "Nobody has asked for a portal, water or a craft since Journal began listening.", faded = true })
	else
		Add(entries, { text = "Everything people ask for. This character sells none of it: what you learn to make shows up here as yours.", faded = true })
	end
	for index = 1, math.min(MAX_DEMAND * 2, #all) do
		Add(entries, DemandEntry(all[index], true))
	end
	return entries
end

function ns.ShowServices()
	local services = ns.MyServices()
	local isKnown = false
	for _, service in ipairs(services) do
		isKnown = isKnown or service.key == chosen
	end
	if not isKnown then
		chosen = services[1] and services[1].key
	end
	flows[1]:Fill(LeftPage(services), "services")
	local page
	for _, service in ipairs(services) do
		if service.key == chosen then
			if shopPage and ns.Shop and ns.Shop.db then -- the shop's pages open from any service
				page = ns.ShopPageEntries(shopPage, shopArg)
			else
				page = ServicePage(service)
			end
		end
	end
	flows[2]:Fill(page or DemandPage(), ("service %s %s %s"):format(tostring(chosen), tostring(shopPage), tostring(shopArg)))
end

-- A service's own page on the right.
function ns.OpenService(key)
	chosen, shopPage, shopArg = key, nil, nil
	ns.ShowServices()
end

-- A page of the shop (ShopPages.lua) on the right, or the service again (key nil).
function ns.OpenShopPage(key, arg)
	shopPage, shopArg = key, arg
	ns.ShowServices()
end

function ns.RefreshServices()
	if flows and flows[1].scroll:IsVisible() then
		ns.ShowServices()
	end
	if ns.UpdateServicePane then
		ns.UpdateServicePane()
	end
end

function ns.CreateServices(body)
	local panel = CreateFrame("Frame", nil, body)
	panel:SetAllPoints()
	flows = { ns.CreateFlow(panel), ns.CreateFlow(panel) }
	panel.flows = flows
	function panel.Layout()
		flows[1]:Place("left", 1, 1)
		flows[2]:Place("right", 1, 1)
	end
	return panel
end
