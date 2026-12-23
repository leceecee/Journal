-- The Satchel's own page: everything in your bags and bank, remembered. Bags are read whenever they
-- change; the bank only while it is open, so it shows as it was when you last opened it.
-- JournalCharDB.stock = { bags = { [itemID] = count }, bank = { [itemID] = count }, bankTime,
--   slots = { bags = slots, bank = slots } }, slots being { { id, count, link } or false, ... } in bag order
-- JournalDB.accountBank = { items = { [itemID] = count }, slots, time } (the bank all your characters share)
local _, ns = ...

local flows = {}

local function Stock()
	JournalCharDB = JournalCharDB or {}
	JournalCharDB.stock = JournalCharDB.stock or { bags = {}, bank = {} }
	return JournalCharDB.stock
end

local function AccountBank()
	JournalDB = JournalDB or {}
	JournalDB.accountBank = JournalDB.accountBank or { items = {} }
	return JournalDB.accountBank
end

-- Bag IDs from the game's own list, so a client without one of them simply has fewer.
local function BagIDs(names)
	local ids, index = {}, Enum and Enum.BagIndex or {}
	for _, name in ipairs(names) do
		if index[name] then
			table.insert(ids, index[name])
		end
	end
	return ids
end
local BAGS = { "Backpack", "Bag_1", "Bag_2", "Bag_3", "Bag_4", "ReagentBag" }
local BANK = { "Bank", "BankBag_1", "BankBag_2", "BankBag_3", "BankBag_4", "BankBag_5", "BankBag_6", "BankBag_7",
	"CharacterBankTab_1", "CharacterBankTab_2", "CharacterBankTab_3", "CharacterBankTab_4", "CharacterBankTab_5", "CharacterBankTab_6" }
local ACCOUNT = { "AccountBankTab_1", "AccountBankTab_2", "AccountBankTab_3", "AccountBankTab_4", "AccountBankTab_5" }

-- { [itemID] = count } across some bags, and every slot in order as the bags show them;
-- nil when none of them could be read.
local function Count(ids)
	local items, slots, read = {}, {}, false
	for _, bag in ipairs(ids) do
		local size = C_Container.GetContainerNumSlots(bag) or 0
		read = read or size > 0
		for slot = 1, size do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and info.itemID then
				items[info.itemID] = (items[info.itemID] or 0) + (info.stackCount or 1)
				table.insert(slots, { info.itemID, info.stackCount or 1, info.hyperlink })
			else
				table.insert(slots, false)
			end
		end
	end
	if read then
		return items, slots
	end
end

local bankOpen = false

-- Reads the bags, and the bank while it is open.
function ns.ReadSatchel()
	local stock = Stock()
	stock.slots = stock.slots or {}
	local bags, bagSlots = Count(BagIDs(BAGS))
	if bags then
		stock.bags, stock.slots.bags = bags, bagSlots
	end
	if bankOpen then
		local bank, bankSlots = Count(BagIDs(BANK))
		if bank then
			stock.bank, stock.slots.bank, stock.bankTime = bank, bankSlots, time()
		end
		local account, accountSlots = Count(BagIDs(ACCOUNT))
		if account then
			local shared = AccountBank()
			shared.items, shared.slots, shared.time = account, accountSlots, time()
		end
	end
end

-- { { id, name, bags, bank, account, total, quality, kind, icon } } for the places asked for.
function ns.SatchelItems(places)
	local stock, shared = Stock(), AccountBank()
	local found = {}
	local function Add(items, place)
		for id, count in pairs(items or {}) do
			found[id] = found[id] or { id = id, bags = 0, bank = 0, account = 0, total = 0 }
			found[id][place] = found[id][place] + count
			found[id].total = found[id].total + count
		end
	end
	if places.bags then
		Add(stock.bags, "bags")
	end
	if places.bank then
		Add(stock.bank, "bank")
	end
	if places.account then
		Add(shared.items, "account")
	end
	local list = {}
	for id, item in pairs(found) do
		local _, _, _, _, icon, classID = C_Item.GetItemInfoInstant(id)
		item.name = C_Item.GetItemNameByID(id) or ns.LoreItemName(id)
		item.quality = C_Item.GetItemQualityByID(id) or 1
		item.icon = icon
		item.kind = classID and C_Item.GetItemClassInfo(classID) or "Other"
		if item.name then
			table.insert(list, item)
		elseif C_Item.RequestLoadItemDataByID then -- listed once the game has loaded it: the book is drawn again then (UI.lua)
			C_Item.RequestLoadItemDataByID(id)
		end
	end
	return list
end

local SORTS = {
	{ key = "kind", title = "Kind" },
	{ key = "name", title = "Name" },
	{ key = "count", title = "Most" },
	{ key = "quality", title = "Quality" },
}
-- Right after login the game may not have every item loaded yet (seen once, never reproduced):
-- an item missing a name or a kind sorts last rather than stopping the page.
local function Before(first, second)
	if first == nil or second == nil then
		return first ~= nil and second == nil
	end
	return first < second
end
local ORDERS = {
	kind = function(a, b)
		return Before(a.kind, b.kind) or a.kind == b.kind and Before(a.name, b.name)
	end,
	name = function(a, b)
		return Before(a.name, b.name)
	end,
	count = function(a, b)
		return a.total > b.total or a.total == b.total and Before(a.name, b.name)
	end,
	quality = function(a, b)
		return a.quality > b.quality or a.quality == b.quality and Before(a.name, b.name)
	end,
}
local SHOWS = {
	{ key = "bags", title = "Bags" },
	{ key = "bank", title = "Bank" },
	{ key = "account", title = "Account bank" },
}

local function Choices()
	return ns.ListChoices("satchel", "kind")
end

local function WhereText(item)
	local parts = {}
	if item.bags > 0 then
		table.insert(parts, item.bags .. " in your bags")
	end
	if item.bank > 0 then
		table.insert(parts, item.bank .. " in the bank")
	end
	if item.account > 0 then
		table.insert(parts, item.account .. " in the account bank")
	end
	return table.concat(parts, ", ")
end

function ns.ShowSatchel(search)
	local choices = Choices()
	local hidden = choices.hidden
	local items = ns.SatchelItems({ bags = not hidden.bags, bank = not hidden.bank, account = not hidden.account })
	search = (search or ""):lower()
	if search ~= "" then
		local kept = {}
		for _, item in ipairs(items) do
			if item.name:lower():find(search, 1, true) then
				table.insert(kept, item)
			end
		end
		items = kept
	end
	ns.SortBy(items, choices, ORDERS)

	-- The left page can choose an item, the right page shows it: the choice is kept between visits.
	-- With none chosen, the right page is just your bags; clicking the chosen one again lets it go.
	local chosen
	for _, item in ipairs(items) do
		if item.id == (JournalCharDB and JournalCharDB.satchelItem) then
			chosen = item
		end
	end

	local entries, kind = { { title = "Bags and bank" } }, nil
	for _, item in ipairs(items) do
		if choices.sort == "kind" and item.kind ~= kind then
			kind = item.kind
			table.insert(entries, { heading = kind })
		end
		table.insert(entries, {
			texture = item.icon, itemID = item.id,
			name = item.name,
			sub = WhereText(item),
			right = "x" .. item.total,
			selected = item == chosen,
			onClick = function()
				JournalCharDB.satchelItem = item ~= chosen and item.id or nil
				ns.RefreshBook()
			end,
			onEnter = function(self)
				ns.ItemTooltipOwner(self)
				GameTooltip:SetItemByID(item.id)
				GameTooltip:Show()
			end,
		})
	end
	if #items == 0 then
		table.insert(entries, { text = search ~= "" and "Nothing matches your search." or "Nothing to show.", faded = true })
	end
	flows[1]:Fill(entries, "satchel")

	local stock, shared = Stock(), AccountBank()
	local slots = stock.slots or {}
	local side = {}
	if chosen then
		table.insert(side, { title = chosen.name })
		table.insert(side, { text = ("%d in all: %s"):format(chosen.total, WhereText(chosen)) })
		local price = ns.PriceInfo(chosen.id)
		if price.value > 0 then
			table.insert(side, { text = ("Worth %s each to you, %s for all"):format(ns.MoneyThen(price.value), ns.MoneyThen(price.value * chosen.total)) })
		end
		table.insert(side, { name = "Look it up", sub = "Where it comes from, what it is for", texture = "Interface\\Common\\UI-Searchbox-Icon",
			onClick = function()
				ns.OpenLore("item", chosen.id)
			end })
		table.insert(side, { name = "Show all your bags", sub = "Nothing dimmed", texture = "Interface\\Icons\\INV_Misc_Bag_08",
			onClick = function()
				JournalCharDB.satchelItem = nil
				ns.RefreshBook()
			end })
	else
		table.insert(side, { title = "What you carry" })
	end
	-- Each place as its bags look: every slot in order, the empty ones too. The chosen item's
	-- slots stand out; a search dims what it leaves out.
	local function AddGrid(name, list, missing)
		if not list then
			table.insert(side, { heading = name })
			table.insert(side, { text = missing, faded = true })
			return
		end
		local used, cells = 0, {}
		for _, slot in ipairs(list) do
			if slot then
				used = used + 1
				local itemName = C_Item.GetItemNameByID(slot[1]) or ns.LoreItemName(slot[1]) or ""
				table.insert(cells, {
					itemID = slot[1], count = slot[2], link = slot[3],
					texture = C_Item.GetItemIconByID(slot[1]),
					quality = C_Item.GetItemQualityByID(slot[1]),
					dim = chosen and slot[1] ~= chosen.id or not chosen and search ~= "" and not itemName:lower():find(search, 1, true),
				})
			else
				table.insert(cells, false)
			end
		end
		table.insert(side, { heading = ("%s (%d of %d slots)"):format(name, used, #list), fold = "satchel " .. name })
		table.insert(side, { grid = cells })
	end
	AddGrid("Your bags", slots.bags, "Not seen yet.")
	AddGrid("Your bank", stock.bankTime and slots.bank, "Not opened yet.")
	if shared.time and shared.slots then
		AddGrid("Account bank", shared.slots)
	end
	flows[2]:Fill(side, "satchelside")
end

function ns.CreateSatchel(body)
	local panel = CreateFrame("Frame", nil, body)
	panel:SetAllPoints()
	flows = { ns.CreateFlow(panel), ns.CreateFlow(panel) }
	panel.flows = flows
	flows[1]:SetMenu(function(root)
		ns.MenuSorts(root, Choices(), SORTS, ns.RefreshBook)
		root:CreateDivider()
		ns.MenuShows(root, Choices(), SHOWS, ns.RefreshBook)
	end)
	function panel.Layout()
		flows[1]:Place("left", 1, 1, ns.ui.VIEWS_HEIGHT)
		flows[2]:Place("right", 1, 1)
	end
	return panel
end

local reader = CreateFrame("Frame")
local pending = false
local function ReadSoon()
	if pending then
		return
	end
	pending = true
	C_Timer.After(0.5, function()
		pending = false
		ns.ReadSatchel()
		if ns.CurrentView and ns.CurrentView() == "stock" then
			ns.RefreshBook()
		end
	end)
end
reader:SetScript("OnEvent", function(_, event)
	if not event then
		return
	elseif event == "BANKFRAME_OPENED" then
		bankOpen = true
	elseif event == "BANKFRAME_CLOSED" then
		ns.ReadSatchel() -- the last look, while the bank is still readable
		bankOpen = false
		return
	end
	ReadSoon()
end)
for _, name in ipairs({ "PLAYER_ENTERING_WORLD", "BAG_UPDATE_DELAYED", "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "PLAYERBANKSLOTS_CHANGED" }) do
	pcall(reader.RegisterEvent, reader, name) -- skipped where this client lacks it
end
