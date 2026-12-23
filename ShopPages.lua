-- The shop's pages in the book: every setting PortalShop had (with its own words), the whispers,
-- adverts, earnings day by day and sale by sale, the log of what was heard, and the block list.
-- They open from the Portals and the Water and food pages of the Services tab.
local _, ns = ...

local ON_COLOR, OFF_COLOR = "|cff1a7a1a", "|cff5a4a3a" -- dark enough for the parchment
local BAD_COLOR = "|cffa01010"
local DAY = 86400
local LOG_ROWS, DAY_ROWS = 60, 60

local function Shop()
	local shop = ns.Shop
	return shop and shop.started and shop.db and shop or nil
end

local function Add(entries, entry)
	table.insert(entries, entry)
end

local function Coins(copper)
	return ns.Money(copper or 0)
end

local function Tooltip(title, ...)
	local lines = { ... }
	return function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(title)
		for _, line in ipairs(lines) do
			if line and line ~= "" then
				GameTooltip:AddLine(line, 1, 1, 1, true)
			end
		end
		GameTooltip:Show()
	end
end

-- The game's own text box, asking for one value. write(text) returns false when the text is refused.
StaticPopupDialogs.JOURNAL_SHOP_TEXT = {
	text = "%s",
	button1 = ACCEPT,
	button2 = CANCEL,
	hasEditBox = true,
	maxLetters = 255,
	editBoxWidth = 320,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
	OnShow = function(self, data)
		local box = self.editBox or self.EditBox
		box:SetText(data.current or "")
		box:HighlightText()
		box:SetFocus()
	end,
	OnAccept = function(self, data)
		local box = self.editBox or self.EditBox
		data.write(box:GetText())
		ns.RefreshServices()
	end,
	EditBoxOnEnterPressed = function(self)
		local popup = self:GetParent()
		StaticPopupDialogs.JOURNAL_SHOP_TEXT.OnAccept(popup, popup.data)
		popup:Hide()
	end,
	EditBoxOnEscapePressed = function(self)
		self:GetParent():Hide()
	end,
}

local function AskText(question, current, write)
	StaticPopup_Show("JOURNAL_SHOP_TEXT", question, nil, { current = current, write = write })
end
ns.AskServiceText = AskText

StaticPopupDialogs.JOURNAL_SHOP_SURE = {
	text = "%s",
	button1 = YES,
	button2 = NO,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
	OnAccept = function(_, data)
		data.action()
		ns.RefreshServices()
	end,
}

local function AskSure(question, action)
	StaticPopup_Show("JOURNAL_SHOP_SURE", question, nil, { action = action })
end

local function Changed()
	ns.Shop.Settings.Changed()
	ns.RefreshServices()
end

-- A PortalShop setting as a row: click switches it.
local function Switch(entries, entry)
	local Settings = ns.Shop.Settings
	local isOn = Settings.IsOn(entry)
	Add(entries, {
		icon = "common-icon-checkmark", gray = not isOn, -- a grey tick is off; the red cross is kept for removing
		name = entry.text,
		sub = entry.hint,
		right = isOn and ON_COLOR .. "On|r" or OFF_COLOR .. "Off|r",
		onClick = function()
			Settings.Turn(entry, not Settings.IsOn(entry))
			ns.RefreshServices()
		end,
		onEnter = Tooltip(entry.text, entry.hint, "Click to turn it " .. (isOn and "off" or "on")),
	})
end

-- The entries of a list with these keys, in the list's order.
local function Only(list, keys)
	local wanted, found = {}, {}
	for _, key in ipairs(keys) do
		wanted[key] = true
	end
	for _, entry in ipairs(list) do
		if wanted[entry.key] then
			table.insert(found, entry)
		end
	end
	return found
end

local function Switches(entries, list, skip)
	for _, entry in ipairs(list) do
		if not (skip and skip[entry.key]) then
			Switch(entries, entry)
		end
	end
end

-- A value typed in: click opens the game's text box.
local function Field(entries, name, value, question, write, hint)
	local isLong = #value > 24 -- a sentence goes under the name, a value on the right
	Add(entries, {
		texture = "Interface\\Icons\\INV_Misc_Note_01", -- a note: something written in
		name = name,
		sub = isLong and value or hint,
		right = not isLong and value or nil,
		onClick = function()
			AskText(question, value:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""), function(text)
				if write(text) == false then
					UIErrorsFrame:AddMessage(("Journal did not understand \"%s\"."):format(text), 1, 0.3, 0.3)
				end
				Changed()
			end)
		end,
		onEnter = Tooltip(name, hint, "Click to change it"),
	})
end

local function MoneyText(copper)
	return ns.Shop.Money.Text(copper)
end

-- Pages ----------------------------------------------------------------------------------------

local PAGES = {}
local DaySub

-- Who is invited and how the group is kept: for every service.
function PAGES.customers(entries)
	local shop = ns.Shop
	local Settings, profile = shop.Settings, shop.db.profile
	Add(entries, { title = "Finding customers" })
	Add(entries, { text = "For every service you offer. They save as you change them.", faded = true })
	Add(entries, { heading = "Who is invited" })
	Switches(entries, Only(Settings.CUSTOMERS, { "readChannels", "inviteChat", "autoInvite" }))
	Add(entries, { heading = "Your group" })
	Switches(entries, Only(Settings.GROUP, { "autoRaid", "paidSound" }))
	if ns.SellsShop() then
		Add(entries, { heading = "Other mages" })
		Switches(entries, Settings.MAGES)
	end
end

-- A key that casts what is due next: a portal, a pickup, a mark.
local function KeyField(entries, name)
	local profile, Settings = ns.Shop.db.profile, ns.Shop.Settings
	Field(entries, name, profile.castKey ~= "" and profile.castKey or "None",
		"Key that casts what is due next while a shop window is open (None for no key):", Settings.SetKey,
		"Casts what is due next: a portal, a pickup, your mark")
end

-- Selling portals: its own rows, on the Portals page.
function ns.AddPortalShop(entries)
	if not Shop() then
		return
	end
	local shop = ns.Shop
	local Settings, profile = shop.Settings, shop.db.profile
	Add(entries, { heading = "Selling portals" })
	Field(entries, "Price", MoneyText(profile.price), "Price of a portal (for example 50s or 1g 20s):", Settings.SetPrice)
	KeyField(entries, "Shop key")
	Field(entries, "Warn at runes", tostring(profile.runeWarn), "Warn when fewer Runes of Portals than this are left:",
		Settings.SetRuneWarn)
	Switches(entries, Only(Settings.CUSTOMERS, { "holdWhileOpen", "declineInvites", "retryBusy" }))
	Switches(entries, Only(Settings.GROUP, { "autoKick", "markSelf" }))
	if profile.markSelf then
		local mark = profile.markIcon
		Add(entries, {
			texture = shop.CastButton.RAID_MARK .. mark,
			name = ("Your mark: %s"):format(Settings.MarkName(mark)),
			sub = "Click for the next one",
			onClick = function()
				Settings.SetMark(mark + 1)
				Changed()
			end,
		})
	end
	Switches(entries, Only(Settings.GROUP, { "pickUp" }))
	if profile.pickUp then
		Field(entries, "Pickup price", MoneyText(profile.pickupPrice), "Price of a pickup from another city:",
			Settings.SetPickupPrice)
	end
	Switches(entries, Settings.RUNES)
end

-- Selling water and food: its own rows, on its page. hasPortals: the key is on the Portals page.
function ns.AddSupplyShop(entries, hasPortals)
	if not Shop() then
		return
	end
	local shop = ns.Shop
	local Settings, profile = shop.Settings, shop.db.profile
	Add(entries, { heading = "Selling food and water" })
	Field(entries, "Price of a stack", MoneyText(profile.supplyPrice), "Price of a stack of food or water:",
		Settings.SetSupplyPrice)
	Switches(entries, Only(Settings.SUPPLIES, { "supplyFill" }))
	if not hasPortals then
		KeyField(entries, "Shop key")
	end
end

local function MessageRow(entries, entry)
	local shop = ns.Shop
	local Messages, Settings = shop.Messages, shop.Settings
	local key = entry.key
	local state = Settings.MessageState(key)
	local text = Messages:Text(key)
	Add(entries, {
		icon = "communities-icon-chat", gray = not Messages:IsOn(key),
		name = entry.text,
		sub = text,
		right = state == "Off" and OFF_COLOR .. "Off|r" or state == "Edited" and "Edited" or nil,
		dim = not Messages:IsOn(key),
		onClick = function()
			if IsShiftKeyDown() then
				if Messages:CanTurnOff(key) then
					Settings.TurnMessage(key, not Messages:IsOn(key))
					ns.RefreshServices()
				end
				return
			end
			AskText(("%s\n%s\nEmpty: the usual words."):format(entry.text, Settings.MessageFills(key)), text, function(typed)
				Settings.SetMessage(key, typed)
			end)
		end,
		onEnter = Tooltip(entry.text, entry.hint, text, Settings.MessageFills(key),
			"Click to write your own words." .. (Messages:CanTurnOff(key) and " Shift-click to turn it " .. (Messages:IsOn(key) and "off." or "on.") or "")),
	})
end

-- Which whisper groups go with what you sell.
local PORTAL_GROUPS = { [1] = true, [2] = true, [3] = true, [4] = true, [5] = true } -- first reply to problems
local PICKUP_GROUP, SUPPLY_GROUP, PAYMENT_GROUP = 6, 7, 3

-- What customers read from you. Only a mage's shop whispers: crafts only invite.
function PAGES.whispers(entries)
	local shop = ns.Shop
	local Settings, profile = shop.Settings, shop.db.profile
	local offers = {}
	for _, service in ipairs(ns.MyServices()) do
		offers[service.key] = true
	end
	Add(entries, { title = "Whispers" })
	Add(entries, { text = "What customers of your portals, food and water read from you. Crafts never whisper: they only invite.", faded = true })
	Add(entries, { heading = "How" })
	Switch(entries, {
		key = "sendWhispers", text = "Send whispers",
		hint = "Off: every whisper stays off, the price and short payments too. Your words below are kept.",
		get = function()
			return not profile.quiet
		end,
		set = function(on)
			profile.quiet = not on
		end,
	})
	Field(entries, "Reply delay", ("%d s"):format(profile.replyDelay), "Seconds to wait before a whisper goes out:",
		Settings.SetReplyDelay)
	Switches(entries, Only(Settings.CUSTOMERS, { "autoOffer" }))
	for index, group in ipairs(Settings.MESSAGES) do
		local isYours = offers.portals and (PORTAL_GROUPS[index] or index == PICKUP_GROUP and profile.pickUp)
			or offers.supplies and (index == SUPPLY_GROUP or index == PAYMENT_GROUP)
		if isYours then
			Add(entries, { heading = group.title })
			for _, entry in ipairs(group) do
				MessageRow(entries, entry)
			end
		end
	end
end

-- Adverts: off until a channel is chosen.
function PAGES.ads(entries)
	local shop = ns.Shop
	local Settings, profile, Ads = shop.Settings, shop.db.profile, shop.Ads
	Add(entries, { title = "Adverts" })
	Add(entries, { text = "An advert goes out only when you press Post advert in the shop window. It goes to the channels turned on here.", faded = true })
	Add(entries, { heading = "Your advert" })
	Field(entries, "Text", Ads:Text(), "Your advert (empty: the usual one, with your portals and price):",
		Settings.SetAdText)
	Field(entries, "Every", ("%d s"):format(Ads:Gap()), ("Seconds between adverts (at least %d):"):format(Ads.GAP_MIN),
		Settings.SetAdEvery)
	Add(entries, { heading = "Channels" })
	local channels = Ads:Channels()
	for _, channel in ipairs(channels) do
		Add(entries, {
			icon = "common-icon-checkmark", gray = not channel.on,
			name = shop.Templates.ChannelBase(channel.name),
			sub = channel.here and ("Channel %d"):format(channel.id) or "Not joined here",
			right = channel.on and ON_COLOR .. "On|r" or OFF_COLOR .. "Off|r",
			onClick = function()
				Ads:SetChannel(channel.name, not channel.on)
				Changed()
			end,
		})
	end
	if #channels == 0 then
		Add(entries, { text = "You are in no chat channel.", faded = true })
	end
	Add(entries, { heading = "How" })
	Switches(entries, Settings.ADS, { adPickup = not profile.pickUp or nil }) -- pickups only when you do them
	Switch(entries, Settings.SUPPLIES[3]) -- food and water in the advert
end

local function DayKeys(days)
	local keys = {}
	for key in pairs(days) do
		table.insert(keys, key)
	end
	table.sort(keys, function(a, b)
		return a > b
	end)
	return keys
end

local function SaleCity(sale)
	if sale.kind == "supply" then
		local parts = {}
		if sale.water then
			table.insert(parts, ("%d water"):format(sale.water))
		end
		if sale.food then
			table.insert(parts, ("%d food"):format(sale.food))
		end
		return #parts > 0 and table.concat(parts, ", ") or "Food and water"
	end
	local portal = sale.city and ns.Shop.PortalByKey(sale.city)
	return portal and portal.name or "A portal"
end

-- "3 portals, 2 water, 50s tips": what a day's takings were made of.
function DaySub(day)
	local portals, supplies = 0, 0
	for _, sale in ipairs(day.sales or {}) do
		if sale.kind == "supply" then
			supplies = supplies + 1
		end
	end
	portals = day.count or 0
	local parts = {}
	if portals > 0 then
		table.insert(parts, portals == 1 and "1 portal" or ("%d portals"):format(portals))
	end
	if supplies > 0 then
		table.insert(parts, supplies == 1 and "1 sale of food or water" or ("%d sales of food or water"):format(supplies))
	end
	if (day.tips or 0) > 0 then
		table.insert(parts, ("%s tips"):format(Coins(day.tips)))
	end
	return #parts > 0 and table.concat(parts, ", ") or "Paid, with no sale recorded"
end

-- Earnings: by month, by day, and the sales of a day.
function PAGES.earnings(entries, chosenDay)
	local shop = ns.Shop
	local stats = shop.Database.Stats()
	local days = stats.days
	if chosenDay then
		local day = days[chosenDay] or {}
		local when = time({ year = tonumber(chosenDay:sub(1, 4)), month = tonumber(chosenDay:sub(6, 7)), day = tonumber(chosenDay:sub(9, 10)), hour = 12 })
		Add(entries, { title = ns.Date("%A %d %B %Y", when) })
		Add(entries, { text = ("%s: %s"):format(Coins(day.gold), DaySub(day)), faded = true })
		local sales = day.sales or {}
		if #sales == 0 then
			Add(entries, { text = "This day only has its total: sale by sale came later.", faded = true })
		end
		for index = #sales, 1, -1 do
			local sale = sales[index]
			local portal = sale.city and shop.PortalByKey(sale.city)
			Add(entries, {
				texture = portal and shop.SpellIcon(portal.spell) or sale.item and C_Item.GetItemIconByID(sale.item),
				name = SaleCity(sale),
				sub = date("%H:%M", sale.at) .. (sale.pickup and ", a pickup" or "") .. ((sale.tip or 0) > 0 and (", %s tip"):format(Coins(sale.tip)) or ""),
				right = Coins(sale.gold),
			})
		end
		return
	end
	Add(entries, { title = "Earnings" })
	Add(entries, { heading = "By service" })
	local any = false
	for _, service in ipairs(ns.MyServices()) do
		local _, total, count = ns.ServiceEarned(service.key)
		if count > 0 then
			any = true
			Add(entries, { texture = service.icon, name = service.name, sub = count == 1 and "1 sale" or ("%d sales"):format(count), right = Coins(total),
				onClick = function()
					ns.OpenService(service.key)
				end })
		end
	end
	if not any then
		Add(entries, { text = "Nothing sold yet.", faded = true })
	end
	if not ns.SellsShop() then -- the rest is the mage's record of portals and water
		return
	end
	Add(entries, { heading = "Portals, food and water" })
	local rate = shop.Session:PerHour()
	local water = 0
	for _, day in pairs(days) do
		water = water + ns.SplitMageDay(day, "supplies")
	end
	Add(entries, { text = ("%s in all: %s from %d portal%s%s%s."):format(Coins(stats.total), Coins(math.max(0, stats.total - water)), stats.count,
		stats.count == 1 and "" or "s",
		water > 0 and (", %s from food and water"):format(Coins(water)) or "",
		(stats.tips or 0) > 0 and (", %s of it tips"):format(Coins(stats.tips)) or ""), faded = true })
	if rate then
		Add(entries, { name = "This sitting", right = ("%s an hour"):format(Coins(rate)) })
	end
	local keys = DayKeys(days)
	if #keys == 0 then
		Add(entries, { text = "Nothing sold yet.", faded = true })
		return
	end
	local months, order = {}, {}
	for _, key in ipairs(keys) do
		local month = key:sub(1, 7)
		if not months[month] then
			months[month] = 0
			table.insert(order, 1, month)
		end
		months[month] = months[month] + (days[key].gold or 0)
	end
	Add(entries, { heading = "By month" })
	local bars = {}
	for _, month in ipairs(order) do
		local when = time({ year = tonumber(month:sub(1, 4)), month = tonumber(month:sub(6, 7)), day = 15, hour = 12 })
		table.insert(bars, { value = months[month], label = date("%B %Y", when) })
	end
	if #bars > 1 then -- one month is a number, not a chart
		Add(entries, { chart = bars })
	end
	for index = #bars, 1, -1 do
		Add(entries, { icon = "Coin-Gold", name = bars[index].label, right = Coins(bars[index].value) })
	end
	Add(entries, { heading = "By day" })
	local shown = 0
	for _, key in ipairs(keys) do
		local day = days[key]
		if shown >= DAY_ROWS then
			break
		elseif (day.gold or 0) > 0 or (day.count or 0) > 0 then -- a day with a record and nothing in it is left out
			shown = shown + 1
			local when = time({ year = tonumber(key:sub(1, 4)), month = tonumber(key:sub(6, 7)), day = tonumber(key:sub(9, 10)), hour = 12 })
			Add(entries, {
				icon = "Coin-Gold",
				name = ns.Date("%A %d %B", when),
				sub = DaySub(day),
				right = Coins(day.gold),
				onClick = function()
					ns.OpenShopPage("earnings", key)
				end,
			})
		end
	end
	Add(entries, { heading = "Start again" })
	Add(entries, {
		icon = "common-icon-redx",
		name = "Clear earnings",
		sub = "Forgets every sale, older ones carried over included",
		onClick = function()
			AskSure("Forget every portal sale and all the earnings? This cannot be undone.", function()
				ns.Shop.Settings.ResetEarnings()
			end)
		end,
	})
end

-- Everyone who asked, for any service, and what came of it; then the mage shop's own log.
function PAGES.requests(entries)
	local shop = ns.Shop
	Add(entries, { title = "Requests heard" })
	local recent = ns.RecentRequests()
	Add(entries, { text = #recent > 0 and ("The last %d requests for something you offer, newest first."):format(#recent) or "Nobody has asked yet.", faded = true })
	for _, request in ipairs(recent) do
		Add(entries, ns.RequestEntry(request))
	end
	local list = ns.SellsShop() and shop.Log.Entries() or {}
	if #recent > 0 or #list > 0 then
		Add(entries, {
			icon = "common-icon-redx", name = "Forget everything heard",
			sub = "Who asked, what they said, and your shop's log. Anything older than a month is forgotten anyway.",
			onClick = function()
				AskSure("Forget every request heard and your shop's log? This cannot be undone.", ns.ForgetRequests)
			end,
		})
	end
	if #list > 0 then
		Add(entries, { heading = "Whispers and trades of your portal shop" })
	end
	for index = #list, math.max(1, #list - LOG_ROWS + 1), -1 do
		local entry = list[index]
		Add(entries, {
			icon = entry.where == "whisper" and "communities-icon-chat" or entry.where == "group" and "groupfinder-icon-friend" or "communities-icon-notification",
			name = entry.from .. (entry.count and (" (x%d)"):format(entry.count) or ""),
			sub = entry.text ~= "" and ("\"%s\" %s"):format(entry.text, entry.result) or entry.result,
			right = entry.stamp and date("%Y-%m-%d", entry.stamp) ~= date("%Y-%m-%d") and ns.Date("%d %b", entry.stamp) or entry.at,
			onEnter = Tooltip(entry.from, shop.Log.Line(entry)),
		})
	end
end

-- Players blocked, by you or reported by other mages.
function PAGES.blocked(entries)
	local shop = ns.Shop
	Add(entries, { title = "Block list" })
	Add(entries, { text = "Never invited or answered, for any of your services. Shift-click the cross beside a customer in a shop window to add one.", faded = true })
	local names = {}
	for key, name in pairs(shop.db.global.blocked) do
		table.insert(names, { key = key, name = name })
	end
	table.sort(names, function(a, b)
		return a.name < b.name
	end)
	if #names == 0 then
		Add(entries, { text = "Nobody is blocked.", faded = true })
	end
	for _, item in ipairs(names) do
		local info = shop.Reports.InfoOf(item.key)
		local portal = info and info.city and shop.PortalByKey(info.city)
		local why = info and info.reason == shop.Reports.UNPAID and (portal and ("took a portal to %s without paying"):format(portal.name) or "took a portal without paying")
			or "blocked by you"
		Add(entries, {
			icon = "common-icon-redx",
			name = item.name,
			sub = why .. (info and info.at and (", %s"):format(ns.Date("%d %B", info.at)) or ""),
			onClick = function()
				AskSure(("Take %s off the block list?"):format(item.name), function()
					shop.Group:Unblock(item.name)
				end)
			end,
			onEnter = Tooltip(item.name, why, "Click to take them off the list."),
		})
	end
	local reported = ns.SellsShop() and shop.Reports.Listed() or {} -- reports come from mages selling portals
	if #reported > 0 then
		Add(entries, { heading = "Reported by other mages" })
		for _, report in ipairs(reported) do
			local latest = report.latest or {}
			Add(entries, {
				icon = "communities-icon-notification",
				name = report.name or report.key,
				sub = ("%d %s%s"):format(report.count, report.count == 1 and "report" or "reports",
					latest.mage and (", last by %s"):format(latest.mage) or ""),
			})
		end
	end
	if #names > 0 then
		Add(entries, { heading = "Start again" })
		Add(entries, {
			icon = "common-icon-redx",
			name = "Clear the block list",
			onClick = function()
				AskSure("Take everyone off the block list?", function()
					ns.Shop.Settings.ClearBlocked()
				end)
			end,
		})
	end
end

local TITLES = {
	customers = { "Finding customers", "Who is invited, and how your group is kept", "groupfinder-icon-friend" },
	whispers = { "Whispers", "What customers of your portals, food and water read", "communities-icon-chat" },
	ads = { "Adverts", "Only when you press Post advert, or Repeat is on", "communities-icon-notification" },
	earnings = { "Earnings", "Every service: by month, by day and sale by sale", "Coin-Gold" },
	requests = { "Requests heard", "Everyone who asked, and what came of it", "communities-icon-searchmagnifyingglass" },
	blocked = { "Block list", "Players never invited, for any service", "common-icon-redx" },
}

-- "Your shop" on the Services page: what is the same for every service.
function ns.AddYourShop(entries, chosenPage)
	if not Shop() then
		return
	end
	local sells = ns.SellsShop() -- only a mage's shop whispers and advertises
	Add(entries, { heading = "Your shop" })
	for _, key in ipairs({ "customers", "whispers", "ads", "earnings", "requests", "blocked" }) do
		if sells or (key ~= "whispers" and key ~= "ads") then
			local title = TITLES[key]
			local count
			if key == "blocked" then
				count = 0
				for _ in pairs(ns.Shop.db.global.blocked) do
					count = count + 1
				end
			end
			Add(entries, {
				icon = title[3],
				name = title[1],
				sub = title[2],
				right = count and count > 0 and tostring(count) or nil,
				selected = chosenPage == key,
				onClick = function()
					ns.OpenShopPage(key)
				end,
			})
		end
	end
end

-- The entries of a shop page. The page is chosen under Your shop on the left, so only a page
-- inside another (a day of Earnings) has a way back.
function ns.ShopPageEntries(key, arg)
	local entries = {}
	if arg then
		Add(entries, {
			icon = "common-icon-backarrow",
			name = "Back to Earnings",
			onClick = function()
				ns.OpenShopPage(key)
			end,
		})
	end
	if not Shop() then
		Add(entries, { text = "The shop starts once you are logged in.", faded = true })
		return entries
	end
	PAGES[key](entries, arg)
	return entries
end

ns.SHOP_PAGES = TITLES -- for the tests
