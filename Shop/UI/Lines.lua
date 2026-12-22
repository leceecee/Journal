-- Ported from PortalShop (UI/MainWindow.lua): what each customer, order and the shop's state say.
-- The words and rules are PortalShop's; Journal's window draws them (ServicePane.lua).
local _, journal = ...
local ns = journal.Shop

local L = ns.L
local Customers = ns.Customers

local Lines = {}
ns.Lines = Lines

local MINUTE, HOUR = 60, 3600
local STACKS = { water = L["%dx water"], food = L["%dx food"] }
local ITEMS = { water = L["%d water"], food = L["%d food"] }

-- Tones, the game's own colours: gold for money, the quest colours for the rest.
Lines.TONE = {
	text = { 1, 1, 1 },
	soft = { 0.85, 0.85, 0.85 },
	dim = { 0.6, 0.6, 0.6 },
	accent = { 1, 0.82, 0 },
	gold = { 1, 0.9, 0.5 },
	bad = { 1, 0.35, 0.3 },
	good = { 0.35, 0.9, 0.35 },
	info = { 0.85, 0.85, 0.85 },
	warn = { 1, 0.82, 0 },
}

local function coins(copper)
	return journal.Money(math.floor((copper or 0) / 100) * 100) -- to the silver, as PortalShop showed it; Journal's coins
end
Lines.Coins = coins

local function place(customer)
	return customer.zone or L["another zone"]
end

local STATUS = {
	lead = function(customer)
		if customer.offerWaits then
			return L["Offer waits"], "dim"
		end
		if customer.pickup and customer.offered then
			return string.format(L["Offer sent, in %s"], place(customer)), "dim"
		end
		if customer.pickup then
			return string.format(L["Asked in %s"], place(customer)), "dim"
		end
		if customer.offered then
			return L["Offer sent"], "dim"
		end
		return L["Asked in chat"], "dim"
	end,
	queued = function(customer)
		if Customers:Held(customer) and ns.Pickup:OnTrip() then
			return L["Invite after the pickup"], "soft"
		end
		if Customers:Held(customer) then
			return L["Invite after the portal"], "soft"
		end
		return L["Waiting for a slot"], "soft"
	end,
	invited = function(customer)
		if customer.pickup then
			return string.format(L["Invited, in %s"], place(customer)), "accent"
		end
		return L["Invited"], "accent"
	end,
	payfirst = function()
		return L["Reported, pays first"], "bad"
	end,
	busy = function()
		return L["In another group"], "dim"
	end,
	left = function()
		return L["Paid, left the group"], "gold"
	end,
	unpaid = function()
		return L["Left without paying"], "bad"
	end,
	ported = function()
		return L["Portal open"], "accent"
	end,
	paid = function(customer)
		if not customer.dest then
			return L["Paid, needs a city"], "gold"
		end
		local tip = Customers:Tip(customer)
		if tip > 0 then
			return string.format(L["Paid +%s tip"], coins(tip)), "text"
		end
		return L["Paid"], "text"
	end,
	joined = function(customer)
		if customer.pickup and customer.unit and ns.IsGone(customer.unit) then
			if customer.restAsked then
				return L["Asked to go into the inn"], "gold"
			end
			return string.format(L["In %s"], place(customer)), "accent"
		end
		local owed = coins(Customers:Owed(customer))
		if customer.paid > 0 then
			return string.format(L["%s short"], owed), "bad"
		end
		return string.format(L["Owes %s"], owed), "soft"
	end,
}

-- text, tone
function Lines.Status(customer)
	if customer.unclear and not customer.dest then
		return L["City unclear"], "gold"
	end
	local status = STATUS[customer.status]
	if status then
		return status(customer)
	end
	return customer.status, "dim"
end

-- How much of the price is paid, 0 to 1.
function Lines.PaidShare(customer)
	if ns.Flow.Is(customer.status, "settled") then
		return 1
	end
	local paid = customer.paid or 0
	if paid <= 0 then
		return 0
	end
	return paid / (paid + Customers:Owed(customer))
end

function Lines.OrderText(order)
	local parts = {}
	for _, kind in ipairs(ns.Conjured.KINDS) do
		local entry = order[kind] and ns.Conjure.Promise(order, kind)
		if entry then
			parts[#parts + 1] = string.format(L["%dx %s"], order[kind], ns.Stock.Short(entry))
		elseif order[kind] then
			parts[#parts + 1] = string.format(STACKS[kind], order[kind])
		end
	end
	return table.concat(parts, ", ")
end

function Lines.OrderIcon(order)
	for _, kind in ipairs(ns.Conjured.KINDS) do
		if order[kind] then
			local entry = ns.Conjure.Promise(order, kind) or ns.Stock.Wanted(kind, ns.Conjure.LevelOf(order, kind))
			return entry and ns.Stock.Icon(entry)
		end
	end
end

-- "2 waiting, 28 runes, 40 water, 20 food"
function Lines.Caption(waiting)
	local parts = { string.format(L["%d waiting"], waiting) }
	if ns.Portals:Any() and not ns.db.profile.runesFree then
		local runes = ns.RuneCount()
		if runes > 0 or not ns.Portals:RunesFree() then
			local text = string.format(L["%d runes"], runes)
			parts[#parts + 1] = runes < ns.db.profile.runeWarn and ("|cffff5a4c%s|r"):format(text) or text
		end
	end
	if ns.Supplies:On() then
		for _, kind in ipairs(ns.Conjured.KINDS) do
			local _, count = ns.Stock.Top(kind)
			local text = string.format(ITEMS[kind], count)
			parts[#parts + 1] = count > 0 and text or ("|cffff5a4c%s|r"):format(text)
		end
	end
	return table.concat(parts, ", ")
end

-- The line above the customers: the trade under way, or the shop's latest notice.
-- text, tone, action (a click on it), or nil
function Lines.Notice()
	local text, tone = ns.Trade:Line()
	if text then
		return text, tone
	end
	local current = ns.CurrentNotice()
	if current then
		return current.text, current.tone, current.action
	end
end

function Lines.OpenText()
	local seconds = ns.Session:OpenFor()
	if not seconds then
		return L["Open"]
	end
	if seconds < HOUR then
		return string.format(L["Open for %d min"], math.floor(seconds / MINUTE))
	end
	return string.format(L["Open for %d h %d min"], math.floor(seconds / HOUR), math.floor(seconds % HOUR / MINUTE))
end

function Lines.TripText()
	local trip = ns.Pickup:Trip()
	local minutes = math.floor((GetTime() - (trip.since or GetTime())) / MINUTE)
	if trip.to then
		return string.format(L["Picking up %s, %d min"], ns.Templates.FirstName(trip.to), minutes)
	end
	return string.format(L["On a pickup, %d min"], minutes)
end

-- The state of the shop for its header: text, tone.
function Lines.State()
	local open = ns.Session:IsOpen()
	if open and ns.Pickup:OnTrip() then
		return Lines.TripText(), "gold"
	elseif open then
		return Lines.OpenText(), "good"
	end
	return L["Closed"], "dim"
end

-- Adverts: short text, longer text, tone.
function Lines.AdState()
	local wait = ns.Ads:ReadyIn()
	local open = ns.Session:IsOpen()
	if wait > 0 then
		return string.format(L["Ad in %ds"], wait), string.format(L["Next ad in %ds"], wait), "dim"
	end
	if open and ns.Portals:Paused() then
		return L["Ads paused"], L["Ads wait until the portal closes"], "dim"
	end
	if open and ns.Pickup:OnTrip() then
		return L["Ads paused"], L["Ads wait until you are back"], "dim"
	end
	if ns.Ads:AutoArmed() then
		return L["Ad on next key"], L["Ad goes out on your next key press"], "accent"
	end
	if ns.db.profile.autoAd and not open then
		return L["Ads wait"], L["Ads start when the shop is open"], "dim"
	end
	return L["Ready to post"], L["Ready to advertise"], "soft"
end

-- Any channel chosen for adverts: without one, Journal shows nothing about them.
function Lines.AdsChosen()
	for _, channel in ipairs(ns.Ads:Channels()) do
		if channel.on then
			return true
		end
	end
	return ns.db.profile.adYell == true
end
