-- The small Services windows, one per service, in the game's own style like the rest of Journal.
-- Each opens by itself while its service is on and closes when it is turned off.
--   Portals: the shop (Shop/, PortalShop's selling carried over): one button that casts what is
--     due next (with its key), a button per portal (the one asked for glows), the customers with
--     who is in the group, who left and what each has paid, the day's takings and the advert.
--   Water and food: a button per conjure still owed, and the orders.
--   A craft: who asked for it, a click to invite them, and a click to cast what they asked for.
local _, ns = ...

local WIDTH = 380
local INNER = WIDTH - 24
local HEADER = 84 -- below the portrait: state, waiting, today
local CAST_HEIGHT = 50
local CELL, CELL_GAP, CELLS_PER_LINE = 30, 4, 9
local ROW_HEIGHT, MAX_ROWS = 24, 8
local LEAD_ROWS = 6
local FOOTER = 40
local GAP = 8
local SHOWN_FOR = 3600 -- an invited customer of a craft stays listed this long
local LEAD_FOR = 300 -- someone who asked in trade, for you to invite
local RESEND = 10
local TICK = 1
local NAME_WIDTH = 130
local CASCADE = 34 -- a window never placed before opens this far from the last
local UNKNOWN_ICON = "Interface\\Icons\\INV_Misc_QuestionMark" -- what they asked for is not known yet, as in PortalShop
local SNAP = 40 -- dropped this close to a spot beside or below another window, it sticks there
local SNAP_GAP_X, SNAP_GAP_Y = 6, 10 -- room for the portrait, which reaches over the frame's corner

local windows = {} -- [service key] = window
local listed = {} -- the order windows were made, for placing new ones

local function Shop()
	local shop = ns.Shop
	return shop and shop.started and shop.db and shop or nil
end

local function Paint(fontString, tone)
	local tones = ns.Shop.Lines.TONE
	local color = tones[tone] or tones.soft
	fontString:SetTextColor(color[1], color[2], color[3])
end

local function ClassColor(class)
	return class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
end

local function PaintName(fontString, class)
	local color = ClassColor(class)
	if color then
		fontString:SetTextColor(color.r, color.g, color.b)
	else
		fontString:SetTextColor(1, 0.82, 0)
	end
end

local function SimpleTooltip(widget, title, text)
	widget:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(title)
		GameTooltip:AddLine(text, 1, 1, 1, true)
		GameTooltip:Show()
	end)
	widget:SetScript("OnLeave", GameTooltip_Hide)
end

local function ServiceOf(key)
	for _, service in ipairs(ns.MyServices()) do
		if service.key == key then
			return service
		end
	end
end

-- Crafts -----------------------------------------------------------------------------------------

-- The spell that serves a request: the enchant itself.
local function SpellFor(request)
	if request.recipe and request.skill == 333 then
		return request.recipe.id
	end
end

local function RequestIcon(request, spellID)
	if spellID then
		return C_Spell.GetSpellTexture(spellID)
	end
	local recipe = request.recipe
	if recipe and recipe.item then
		return C_Item.GetItemIconByID(recipe.item)
	end
	return recipe and recipe.id and C_Spell.GetSpellTexture(recipe.id)
end

local function CraftCustomers(key)
	local list = {}
	for name, customer in pairs(ns.ServiceCustomers()) do
		if GetTime() - customer.at < (customer.isLead and LEAD_FOR or SHOWN_FOR) and customer.request.service == key then
			table.insert(list, { name = name, request = customer.request, at = customer.at, isLead = customer.isLead, isWaiting = customer.isWaiting })
		end
	end
	table.sort(list, function(a, b)
		return a.at < b.at
	end)
	return list
end

-- Rows -------------------------------------------------------------------------------------------

local function ReportLines(key)
	local shop = ns.Shop
	local list = shop.Reports.Of(key)
	if #list == 0 then
		return nil
	end
	local lines = {}
	for index = 1, math.min(#list, 3) do
		local report = list[index]
		local portal = report.city and shop.PortalByKey(report.city)
		local reason = report.reason ~= shop.Reports.UNPAID and "did not pay"
			or portal and ("took a portal to %s without paying"):format(portal.name) or "took a portal without paying"
		lines[index] = ("%s, %s: %s"):format(report.mage, ns.Date("%d %b", report.at), reason)
	end
	return table.concat(lines, "\n")
end

local function RowTooltip(row)
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	if row.customer then
		GameTooltip:SetText(row.customer.name)
		GameTooltip:AddLine(row.status:GetText(), 1, 1, 1, true)
		GameTooltip:AddLine("Click to invite them and, unless whispers are off, send the price.", 0.6, 0.8, 1, true)
		GameTooltip:AddLine("The icon changes the city. The cross takes them off the list. Shift-click it to block them for good.", 0.6, 0.8, 1, true)
		local reports = ReportLines(row.customer.key)
		if reports then
			GameTooltip:AddLine("Reported by other mages:", 1, 0.35, 0.3)
			GameTooltip:AddLine(reports, 1, 1, 1, true)
		end
	elseif row.order then
		GameTooltip:SetText(row.order.name)
		GameTooltip:AddLine(row.status:GetText(), 1, 1, 1, true)
		GameTooltip:AddLine("Click to target them for the trade. Right-click whispers them the price again.", 0.6, 0.8, 1, true)
		if ns.Shop.Customers:Find(row.order.key) then
			GameTooltip:AddLine("They asked for a portal too: they are in the portals' shop window as well.", 1, 0.9, 0.5, true)
		end
	end
	GameTooltip:Show()
end

-- Water and food rows are secure: a click targets the buyer, which only the game's own buttons may do.
local function CreateRow(pane, isSecure)
	local row = CreateFrame("Button", nil, pane, isSecure and "SecureActionButtonTemplate" or nil)
	row:SetSize(INNER, ROW_HEIGHT)
	if isSecure then
		row:RegisterForClicks("AnyUp", "AnyDown")
	else
		row:RegisterForClicks("LeftButtonUp")
	end
	row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
	row.dest = CreateFrame("Button", nil, row)
	row.dest:SetSize(ROW_HEIGHT - 4, ROW_HEIGHT - 4)
	row.dest:SetPoint("LEFT", 2, 0)
	row.dest.icon = row.dest:CreateTexture(nil, "ARTWORK")
	row.dest.icon:SetAllPoints()
	row.dest:SetScript("OnClick", function()
		if row.customer then
			ns.Shop.Customers:CycleDest(row.customer)
		end
	end)
	SimpleTooltip(row.dest, "City", "Click to change the city for this customer.")
	row.name = row:CreateFontString(nil, "ARTWORK", ns.Font("GameFontNormal"))
	row.name:SetPoint("LEFT", row.dest, "RIGHT", 6, 0)
	row.name:SetWidth(NAME_WIDTH)
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)
	row.badge = row:CreateTexture(nil, "ARTWORK")
	row.badge:SetSize(14, 14)
	row.remove = CreateFrame("Button", nil, row)
	row.remove:SetSize(16, 16)
	row.remove:SetPoint("RIGHT", -2, 0)
	row.remove:SetNormalTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Up")
	row.remove:SetHighlightTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Highlight", "ADD")
	row.remove:SetPushedTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Down")
	row.remove:SetScript("OnClick", function()
		local shop = ns.Shop
		local customer = row.customer or row.order
		if not customer then
			return
		elseif IsShiftKeyDown() then
			shop.Group:Block(customer.name)
		elseif row.order then
			shop.Supplies:Remove(row.order)
		else
			shop.Customers:Remove(customer)
		end
	end)
	SimpleTooltip(row.remove, "Remove", "Takes them off the list. Shift-click blocks them for good.")
	row.status = row:CreateFontString(nil, "ARTWORK", ns.Font("GameFontHighlightSmall"))
	row.status:SetPoint("RIGHT", row.remove, "LEFT", -4, 0)
	row.status:SetPoint("LEFT", row.name, "RIGHT", 4, 0)
	row.status:SetJustifyH("RIGHT")
	row.status:SetWordWrap(false)
	row.pay = row:CreateTexture(nil, "ARTWORK")
	row.pay:SetPoint("BOTTOMLEFT", 0, 0)
	row.pay:SetHeight(2)
	row:HookScript("OnClick", function(_, button, isDown)
		local shop = ns.Shop
		if isDown then
			return
		elseif row.customer then
			shop.Group:Engage(row.customer)
		elseif row.order and button == "RightButton" then
			shop.Messages:Reply(row.order, row.order.source == "channel" and "supplyOffer" or "supplyQuote", RESEND)
		end
	end)
	row:SetScript("OnEnter", RowTooltip)
	row:SetScript("OnLeave", GameTooltip_Hide)
	row:Hide()
	return row
end

local function ShowCustomer(row, customer)
	local shop = ns.Shop
	local portal = shop.Portals:Get(customer.dest)
	local text, tone = shop.Lines.Status(customer)
	row.dest.icon:SetTexture(portal and shop.SpellIcon(portal.spell) or UNKNOWN_ICON)
	row.dest.icon:Show()
	local flag = shop.Reports.Count(customer.key) > 0 and "|cffff5a4c! |r" or ""
	row.name:SetText(flag .. customer.name)
	PaintName(row.name, customer.class)
	row.name:SetAlpha(customer.status == "lead" and 0.7 or 1)
	row.status:SetText(text)
	Paint(row.status, tone)
	local share = math.max(0, math.min(1, shop.Lines.PaidShare(customer)))
	row.pay:SetShown(share > 0)
	if share > 0 then
		row.pay:SetWidth(math.max(1, INNER * share))
		local color = ClassColor(customer.class) or { r = 1, g = 0.9, b = 0.5 }
		row.pay:SetColorTexture(color.r, color.g, color.b, 0.8)
	end
	local order = shop.Supplies:Find(customer.key)
	local icon = order and shop.Lines.OrderIcon(order)
	row.badge:SetShown(icon ~= nil)
	if icon then
		row.badge:SetTexture(icon)
		row.badge:ClearAllPoints()
		row.badge:SetPoint("LEFT", row.name, "LEFT", math.min(row.name:GetStringWidth() or 0, NAME_WIDTH) + 4, 0)
	end
end

local function ShowOrder(row, order)
	local shop = ns.Shop
	row.dest.icon:SetTexture(shop.Lines.OrderIcon(order) or UNKNOWN_ICON)
	row.dest.icon:Show()
	row.name:SetText(order.name)
	PaintName(row.name, order.class)
	row.name:SetAlpha(order.source == "channel" and not order.offered and 0.7 or 1)
	row.status:SetText(shop.Lines.OrderText(order))
	Paint(row.status, "soft")
	row.pay:Hide()
	row.badge:Hide()
end

local function CreateLeadRow(pane)
	local row = CreateFrame("Button", nil, pane, "SecureActionButtonTemplate")
	row:RegisterForClicks("AnyUp", "AnyDown")
	row:SetSize(INNER, 28)
	row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(24, 24)
	row.icon:SetPoint("LEFT", 2, 0)
	row.name = row:CreateFontString(nil, "ARTWORK", ns.Font("GameFontNormal"))
	row.name:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 6, 1)
	row.remove = CreateFrame("Button", nil, row) -- as on a portal customer's row
	row.remove:SetSize(16, 16)
	row.remove:SetPoint("RIGHT", -2, 0)
	row.remove:SetNormalTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Up")
	row.remove:SetHighlightTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Highlight", "ADD")
	row.remove:SetPushedTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Down")
	row.remove:SetScript("OnClick", function()
		if row.customerName then
			ns.ForgetCustomer(row.customerName, IsShiftKeyDown())
		end
	end)
	SimpleTooltip(row.remove, "Remove", "Takes them off the list. Shift-click blocks them for good.")
	row.price = row:CreateFontString(nil, "ARTWORK", ns.Font("GameFontHighlightSmall"))
	row.price:SetPoint("TOPRIGHT", -22, -2) -- with your own materials, left of the cross
	row.name:SetPoint("RIGHT", row.price, "LEFT", -6, 0)
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)
	row.sub = row:CreateFontString(nil, "ARTWORK", ns.Font("GameFontHighlightSmall"))
	row.sub:SetPoint("BOTTOMLEFT", row.icon, "BOTTOMRIGHT", 6, -1)
	row.sub:SetPoint("RIGHT", row.remove, "LEFT", -4, 0)
	row.sub:SetJustifyH("LEFT")
	row.sub:SetWordWrap(false)
	row:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(self.name:GetText())
		GameTooltip:AddLine(self.sub:GetText(), 1, 1, 1, true)
		local mats = self.mats
		if mats and #mats.lines > 0 then
			GameTooltip:AddLine(" ")
			GameTooltip:AddLine("Materials, in your bags", 1, 0.82, 0)
			for _, line in ipairs(mats.lines) do
				local isShort = line.have < line.need
				local r, g, b = isShort and 1 or 0.6, isShort and 0.4 or 1, isShort and 0.35 or 0.6
				local name = ns.LoreItemName(line.id) -- nil only while the game loads it: the next look has it
				if name then
					GameTooltip:AddDoubleLine(("%d/%d %s"):format(math.min(line.have, line.need), line.need, name),
						line.cost and ns.Money(line.cost) or "no price", r, g, b, 1, 1, 1)
				end
			end
			if mats.cost then
				GameTooltip:AddDoubleLine(("With your materials (+%d%%)"):format(mats.markup), ns.Money(mats.cost), 1, 0.82, 0, 1, 1, 1)
			end
			local ids, fromVendor = {}, {}
			for _, line in ipairs(mats.lines) do
				table.insert(ids, line.id)
				local item, auction = ns.LoreItem(line.id), ns.PriceInfo(line.id).price
				fromVendor[line.id] = item and item.price and ns.CanBuyFromVendor(line.id) and (not auction or item.price <= auction) or nil
			end
			local source = ns.PriceSourceText(ids, fromVendor)
			GameTooltip:AddLine(source and ("Prices: " .. source) or "No auction prices yet: Auctionator fills them as you scan.", 0.6, 0.6, 0.6, true)
		end
		if self.lead then
			GameTooltip:AddLine("Click to invite. They asked far off, in trade, or your switches leave the invite to you.", 0.6, 0.8, 1, true)
		elseif self.spellName then
			GameTooltip:AddLine(("Click to cast %s"):format(self.spellName), 0.6, 0.8, 1, true)
		end
		GameTooltip:Show()
	end)
	row:SetScript("OnLeave", GameTooltip_Hide)
	row:HookScript("OnClick", function(self, _, isDown)
		if self.lead and not isDown then -- no spell on a listed row: the click invites
			ns.InviteLead(self.lead)
		end
	end)
	row:Hide()
	return row
end

-- Buttons for spells: a portal each, or a conjure still owed --------------------------------------

local function CreateCell(pane, name)
	local cell = CreateFrame("Button", name, pane, "SecureActionButtonTemplate")
	cell:SetSize(CELL, CELL)
	cell:RegisterForClicks("AnyUp", "AnyDown")
	cell.icon = cell:CreateTexture(nil, "ARTWORK")
	cell.icon:SetAllPoints()
	cell:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
	cell:SetPushedTexture("Interface\\Buttons\\UI-Quickslot-Depress")
	cell.due = cell:CreateTexture(nil, "OVERLAY")
	cell.due:SetTexture("Interface\\Buttons\\CheckButtonHilight")
	cell.due:SetBlendMode("ADD")
	cell.due:SetAllPoints()
	cell.due:Hide()
	cell.count = cell:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
	cell.count:SetPoint("BOTTOMRIGHT", -1, 1)
	cell:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(self.title or "")
		GameTooltip:AddLine(self.hint or "", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	cell:SetScript("OnLeave", GameTooltip_Hide)
	return cell
end

local function PlaceCell(pane, cell, index, top)
	local line = math.floor((index - 1) / CELLS_PER_LINE)
	local column = (index - 1) % CELLS_PER_LINE
	cell:ClearAllPoints()
	cell:SetPoint("TOPLEFT", pane, "TOPLEFT", 12 + column * (CELL + CELL_GAP), -(top + line * (CELL + CELL_GAP)))
end

-- The cast button (the Portals window's) ------------------------------------------------------------

local function CreateCast(pane)
	local button = CreateFrame("Button", ns.Shop.CastButton.NAME, pane, "SecureActionButtonTemplate")
	button:SetSize(INNER, CAST_HEIGHT)
	button:SetPoint("TOPLEFT", 12, -HEADER)
	button:RegisterForClicks("AnyUp", "AnyDown")
	button.back = button:CreateTexture(nil, "BACKGROUND")
	button.back:SetAllPoints()
	button.back:SetColorTexture(0, 0, 0, 0.25)
	button:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
	button.icon = button:CreateTexture(nil, "ARTWORK")
	button.icon:SetSize(40, 40)
	button.icon:SetPoint("LEFT", 5, 0)
	button.border = button:CreateTexture(nil, "OVERLAY")
	button.border:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
	button.border:SetBlendMode("ADD")
	button.border:SetSize(72, 72)
	button.border:SetPoint("CENTER", button.icon)
	button.title = button:CreateFontString(nil, "ARTWORK", ns.Font("GameFontNormalLarge"))
	button.title:SetPoint("TOPLEFT", 53, -8)
	button.title:SetJustifyH("LEFT")
	button.title:SetWordWrap(false)
	button.sub = button:CreateFontString(nil, "ARTWORK", ns.Font("GameFontHighlightSmall"))
	button.sub:SetPoint("BOTTOMLEFT", 53, 8)
	button.sub:SetJustifyH("LEFT")
	button.sub:SetWordWrap(false)
	button.key = button:CreateFontString(nil, "ARTWORK", "NumberFontNormalLarge")
	button.key:SetPoint("RIGHT", -8, 0)
	button:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(self.title:GetText() or "")
		GameTooltip:AddLine(self.sub:GetText() or "", 1, 1, 1, true)
		local key = ns.Shop.db.profile.castKey
		GameTooltip:AddLine(key ~= "" and ("Click, or press %s while this window is open."):format(key)
			or "Click. A key for it can be set on the Portals page.", 0.6, 0.8, 1, true)
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", GameTooltip_Hide)
	ns.Shop.CastButton:Attach(pane, button)
	return button
end

local function RefreshCast(cast)
	local shop = ns.Shop
	local look = shop.CastButton:Look()
	local key = shop.db.profile.castKey
	cast.key:SetText(key)
	local room = INNER - 56 - (key ~= "" and (cast.key:GetStringWidth() + 16) or 8)
	cast.title:SetWidth(room)
	cast.sub:SetWidth(room)
	cast.icon:SetTexture(look.icon)
	cast.icon:SetShown(look.icon ~= nil)
	cast.icon:SetDesaturated(not look.isLive)
	cast.icon:SetAlpha(look.isLive and 1 or 0.5)
	cast.border:SetShown(look.isLive == true)
	cast.title:SetText(look.title)
	if look.isLive then
		cast.title:SetTextColor(1, 0.82, 0)
	else
		cast.title:SetTextColor(0.6, 0.6, 0.6)
	end
	cast.sub:SetText(look.sub or "")
	shop.CastButton:Refresh()
end

local function CreateFooter(window)
	local footer = CreateFrame("Frame", nil, window.pane)
	footer:SetPoint("BOTTOMLEFT", 10, 8)
	footer:SetPoint("BOTTOMRIGHT", -10, 8)
	footer:SetHeight(24)
	local book = CreateFrame("Button", nil, footer, "UIPanelButtonTemplate")
	book:SetSize(110, 22)
	book:SetPoint("RIGHT")
	-- The shop's own switch: open for whoever asks, or closed. The window stays either way.
	book:SetScript("OnClick", function()
		local isOn = ns.IsServiceOn(window.key)
		ns.SetServiceOn(window.key, not isOn)
		if not isOn and not ns.IsServiceOn(window.key) and ns.PortalShopRunning() then
			ns.Print("PortalShop is still turned on: turn it off in the AddOns list, or both would invite the same people.")
		end
	end)
	footer.book = book
	book:SetText(window.key and ns.IsServiceOn(window.key) and "Close shop" or "Open shop")
	footer.post = CreateFrame("Button", nil, footer, "UIPanelButtonTemplate")
	footer.post:SetSize(80, 22)
	footer.post:SetPoint("LEFT")
	footer.post:SetText("Post ad") -- "Post advert" does not fit the button
	footer.post:SetScript("OnClick", function()
		ns.Shop.Ads:Advertise() -- the game only lets a click or a key post to a channel
	end)
	SimpleTooltip(footer.post, "Advertise", "Posts your advert once to the channels chosen on the Adverts page.")
	footer.ad = footer:CreateFontString(nil, "ARTWORK", ns.Font("GameFontHighlightSmall"))
	footer.ad:SetPoint("LEFT", footer.post, "RIGHT", 6, 0)
	footer.ad:Hide()
	footer.post:Hide()
	window.footer = footer
end

-- One window ---------------------------------------------------------------------------------------

local Window = {}
Window.__index = Window

-- The advert belongs to the shop: in the Portals window, or with water and food when there are no portals.
function Window:HasAdvert()
	return self.kind == "portals" or (self.kind == "supplies" and not (windows.portals and windows.portals.pane:IsShown()))
end

-- Secure buttons: out of combat only (the shop's Secure.Run waits for the fight to end).
function Window:RebuildCells()
	local shop = Shop()
	if not shop or self.kind == "craft" then
		return
	end
	local shown = {}
	if self.kind == "portals" then
		local offered = shop.Portals:Offered()
		for index, portal in ipairs(offered) do
			local cell = self.cells[index] or CreateCell(self.pane, "JournalShopPortal" .. index)
			self.cells[index] = cell
			cell.key, cell.title = portal.key, portal.spellName
			cell.hint = "Opens this portal now, paid or not. The one asked for next glows."
			cell.icon:SetTexture(shop.SpellIcon(portal.spell))
			cell:SetAttribute("type", "spell")
			cell:SetAttribute("spell", portal.spellName)
			cell:Show()
			table.insert(shown, cell)
		end
		for index = #offered + 1, #self.cells do
			self.cells[index]:Hide()
		end
	else
		local needs = shop.Conjure.Needs()
		for index, need in ipairs(needs) do
			local cell = self.cells[index] or CreateCell(self.pane, "JournalShopConjure" .. index)
			self.cells[index] = cell
			cell.need = need
			cell.hint = "Click conjures it. New stacks go right into an open trade."
			cell.icon:SetTexture(shop.Stock.Icon(need.entry))
			cell:SetAttribute("type", "spell")
			cell:SetAttribute("spell", need.entry.spell)
			cell:Show()
			table.insert(shown, cell)
		end
		for index = #needs + 1, #self.cells do
			self.cells[index].need = nil
			self.cells[index]:Hide()
		end
		self.needsKey = shop.Conjure.Key(needs)
	end
	local top = HEADER + (self.cast and CAST_HEIGHT + GAP or 0)
	for index, cell in ipairs(shown) do
		PlaceCell(self.pane, cell, index, top)
	end
	local lines = math.ceil(#shown / CELLS_PER_LINE)
	self.stripHeight = lines > 0 and lines * (CELL + CELL_GAP) - CELL_GAP + GAP or 0
end

function Window:RefreshCells()
	local shop = ns.Shop
	if self.kind == "supplies" then
		if shop.Conjure.Key(shop.Conjure.Needs()) ~= self.needsKey then
			shop.Secure.Run("journalCells", function()
				self:RebuildCells()
			end)
		end
		for _, cell in ipairs(self.cells) do
			local need = cell.need
			if need and cell:IsShown() then
				cell.title = ("%s for %s"):format(shop.Stock.Name(need.entry), table.concat(need.names, ", "))
				local stacks = math.ceil(need.missing / shop.Conjured.STACK)
				cell.count:SetText(stacks > 0 and stacks or "")
				cell.count:SetTextColor(1, 0.9, 0.5)
			end
		end
		return
	end
	local waiting, paid = shop.Customers:Waiting()
	local due = shop.Customers:Next()
	for _, cell in ipairs(self.cells) do
		if cell:IsShown() then
			local count = waiting[cell.key] or 0
			cell.count:SetText(count > 0 and count or "")
			if paid[cell.key] then
				cell.count:SetTextColor(1, 0.9, 0.5)
			else
				cell.count:SetTextColor(1, 1, 1)
			end
			cell.due:SetShown(due ~= nil and due.key == cell.key)
		end
	end
end

function Window:SetHeight(height)
	local pane = self.pane
	if math.abs(pane:GetHeight() - height) > 0.5 then
		ns.Shop.Secure.Run("journalHeight" .. self.key, function()
			pane:SetHeight(height)
		end)
	end
end

-- Customers listed: someone new opens the window again when it was closed while the service is on.
function Window:Count()
	local shop = Shop()
	if not shop then
		return 0
	elseif self.kind == "portals" then
		return #shop.Customers:Visible()
	elseif self.kind == "supplies" then
		return #shop.Supplies:Visible()
	end
	return #CraftCustomers(self.key)
end

function Window:Watch()
	local count = self:Count()
	local isNew = count > (self.count or count)
	self.count = count
	if isNew and ns.IsServiceOn(self.key) then
		if not self.pane:IsShown() then
			ns.ShowServicePane(self.key, true)
		end
	end
end

-- On, but as many customers as it takes at a time are in your group: it waits, and says so.
function Window:ShowRoom()
	if self.kind == "supplies" or not ns.IsServiceOn(self.key) or not ns.ServiceHasRoom then
		return
	end
	local hasRoom, count, limit = ns.ServiceHasRoom(self.key)
	if not hasRoom then
		self.pane.state:SetText(("Waiting: %d of %d customer%s in your group"):format(count, limit, limit == 1 and "" or "s"))
		Paint(self.pane.state, "warn")
	end
end

-- While rehearsing (/journal rehearse), the window says so: "Invited" there means only printed.
function Window:ShowRehearsal()
	if ns.rehearsal then
		self.pane.state:SetText("Rehearsal: nothing is sent")
		Paint(self.pane.state, "warn")
	end
end

function Window:Empty(text, y)
	local pane = self.pane
	pane.empty:SetText(text)
	pane.empty:ClearAllPoints()
	pane.empty:SetPoint("TOPLEFT", 16, -(y + 4))
	pane.empty:Show()
	return y + pane.empty:GetStringHeight() + 10
end

-- A craft: who asked for it, to invite, and to cast for once they are in the group.
function Window:RefreshCraft()
	local pane, isOn = self.pane, ns.IsServiceOn(self.key)
	pane.state:SetText(isOn and "Inviting who asks" or "Off")
	Paint(pane.state, isOn and "good" or "dim")
	self:ShowRoom()
	self:ShowRehearsal()
	local list = CraftCustomers(self.key)
	pane.caption:SetText(#list == 1 and "1 asked" or ("%d asked"):format(#list))
	local gold = ns.ServiceGoldOn(date("%Y-%m-%d"), { [self.key] = true })
	pane.today:SetText(gold > 0 and ("Today %s"):format(ns.Money(gold)) or "")
	pane.empty:Hide()
	if InCombatLockdown() then -- secure rows: they wait for the fight to end
		return
	end
	local y = HEADER
	for index, row in ipairs(self.leadRows) do
		local customer = list[index]
		if customer then
			local spellID = not customer.isLead and SpellFor(customer.request)
			local spellName = spellID and C_Spell.GetSpellName(spellID)
			row:SetAttribute("type", spellName and "spell" or nil)
			row:SetAttribute("spell", spellName)
			local inGroup = UnitInParty(customer.name) or UnitInRaid(customer.name)
			row.icon:SetTexture(RequestIcon(customer.request, spellID) or UNKNOWN_ICON)
			row.name:SetText(customer.name)
			-- At a glance: can it be made from your bags, and what to ask with your own materials.
			local mats = customer.request.recipe and ns.CraftMats(customer.request.recipe, customer.request.service)
			row.mats = mats
			local matsText = ""
			if mats and #mats.lines > 0 then
				matsText = mats.short == 0 and ", you have the materials" or (", short %d of %d materials"):format(mats.short, #mats.lines)
			end
			row.price:SetText(mats and mats.cost and ("Your materials %s"):format(ns.Money(mats.cost)) or "")
			row.sub:SetText(("%s, %s%s"):format(customer.request.name, customer.isWaiting and "waiting for room: click to invite"
				or customer.isLead and "asked: click to invite"
				or inGroup and "in your group" or "invited", matsText))
			row.spellName, row.lead, row.customerName = spellName, customer.isLead and customer.name or nil, customer.name
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", 12, -y)
			row:Show()
			y = y + 30
		else
			row:SetAttribute("type", nil)
			row:Hide()
		end
	end
	if #list == 0 then
		y = self:Empty(isOn and "Nobody asked yet. Whoever asks for something you make shows here."
			or "Turn it on in the Services tab, and whoever asks for it shows here.", y)
	end
	self:SetHeight(y + 8 + FOOTER)
end

function Window:Refresh()
	local shop = Shop()
	local pane = self.pane
	if not (pane:IsShown() and shop) then
		return
	end
	self:Watch()
	if self.kind == "craft" then
		return self:RefreshCraft()
	end
	local isOn = ns.IsServiceOn(self.key)
	local queue = self.kind == "portals" and shop.Customers:Visible() or {}
	local orders = self.kind == "supplies" and shop.Supplies:Visible() or {}
	if self.kind == "portals" then
		local stateText, stateTone = shop.Lines.State()
		pane.state:SetText(isOn and stateText or "Off")
		Paint(pane.state, isOn and stateTone or "dim")
		pane.caption:SetText(shop.Lines.Caption(#queue))
		local day = shop.Database.Today()
		local rate = shop.Session:PerHour()
		local count = day.count or 0
		pane.today:SetText(("Today %s%s%s"):format(shop.Lines.Coins(day.gold),
			count > 0 and (count == 1 and " from 1 portal" or (" from %d portals"):format(count)) or "",
			rate and (", %s an hour"):format(shop.Lines.Coins(rate)) or ""))
		RefreshCast(self.cast)
	else
		pane.state:SetText(isOn and "Selling food and water" or "Off")
		Paint(pane.state, isOn and "good" or "dim")
		pane.caption:SetText(#orders == 1 and "1 order" or ("%d orders"):format(#orders))
		pane.today:SetText("")
	end
	self:ShowRoom()
	self:ShowRehearsal()
	self:RefreshCells()
	if self.kind == "supplies" and InCombatLockdown() then -- secure rows: they wait for the fight to end
		return
	end
	local y = HEADER + (self.cast and CAST_HEIGHT + GAP or 0) + self.stripHeight
	local notice = self.notice
	local text, tone, action = shop.Lines.Notice()
	if text and self:HasAdvert() then -- the shop's news, once
		notice.action = action
		notice.text:SetText(text)
		Paint(notice.text, tone)
		notice:ClearAllPoints()
		notice:SetPoint("TOPLEFT", 12, -y)
		notice:SetHeight(notice.text:GetStringHeight() + 6)
		notice:Show()
		y = y + notice:GetHeight() + 4
	else
		notice:Hide()
	end
	local total = #queue + #orders
	for index = 1, MAX_ROWS do
		local row = self.rows[index]
		local customer, order = queue[index], orders[index - #queue]
		row.customer, row.order = customer, not customer and order or nil
		if customer then
			ShowCustomer(row, customer)
		elseif row.order then
			ShowOrder(row, row.order)
		end
		if self.kind == "supplies" then -- left-click targets them for the trade
			local name = row.order and row.order.name
			row:SetAttribute("type1", name and "macro" or nil)
			row:SetAttribute("macrotext1", name and ("/targetexact " .. name) or nil)
		end
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", 12, -(y + (index - 1) * ROW_HEIGHT))
		row:SetShown(customer ~= nil or row.order ~= nil)
	end
	local shown = math.min(total, MAX_ROWS)
	y = y + shown * ROW_HEIGHT
	if shown == 0 then
		local what = self.kind == "portals" and "a portal" or "water or food"
		y = self:Empty(isOn and ("Nobody is waiting. Whoever asks for %s shows here."):format(what)
			or "Turn it on in the Services tab, and whoever asks shows here.", y)
	elseif total > MAX_ROWS then
		pane.empty:SetText(("+%d more waiting"):format(total - MAX_ROWS))
		pane.empty:ClearAllPoints()
		pane.empty:SetPoint("TOPLEFT", 16, -(y + 2))
		pane.empty:Show()
		y = y + 18
	else
		pane.empty:Hide()
	end
	local footer = self.footer
	local chosen = self:HasAdvert() and shop.Lines.AdsChosen()
	footer.ad:SetShown(chosen)
	footer.post:SetShown(chosen and ns.IsServiceOn(self.key)) -- an advert for a shop that is open
	if chosen then
		local short, long, adTone = shop.Lines.AdState()
		footer.ad:SetText(short)
		footer.ad.long = long
		Paint(footer.ad, adTone)
	end
	self:SetHeight(y + 8 + FOOTER)
end

-- Does other follow this window, through any windows stuck between them?
local function Follows(other, window)
	local key, steps = other.anchorKey, 0
	while key and steps < 20 do
		if key == window.key then
			return true
		end
		key, steps = windows[key] and windows[key].anchorKey, steps + 1
	end
	return false
end

local SIDES = {
	below = { "TOPLEFT", "BOTTOMLEFT", 0, -SNAP_GAP_Y },
	right = { "TOPLEFT", "TOPRIGHT", SNAP_GAP_X, 0 },
	left = { "TOPRIGHT", "TOPLEFT", -SNAP_GAP_X, 0 },
}

-- Where it goes: stuck to another window when it was left so, else by its top left corner, so it
-- grows and folds downward from where it was put. A window stuck below another moves down as that
-- one grows, and moves along when it is dragged.
function Window:Place()
	local saved = JournalCharDB.servicePanes and JournalCharDB.servicePanes[self.key]
	local pane, other = self.pane, saved and saved.anchor and windows[saved.anchor]
	local side = saved and SIDES[saved.side]
	pane:ClearAllPoints()
	if other and side and not Follows(other, self) then
		self.anchorKey = saved.anchor
		pane:SetPoint(side[1], other.pane, side[2], side[3], side[4])
	elseif saved and saved.left then
		self.anchorKey = nil
		pane:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", saved.left, saved.top)
	elseif saved and saved[1] then -- saved by its centre before
		pane:SetPoint("CENTER", UIParent, "BOTTOMLEFT", saved[1], saved[2])
	else
		pane:SetPoint("CENTER", UIParent, "CENTER", (#listed - 1) * CASCADE, -(#listed - 1) * CASCADE)
	end
end

-- Dropped near a spot beside or below another open window: it sticks there.
function Window:Snap()
	local pane = self.pane
	local left, top, width = pane:GetLeft(), pane:GetTop(), pane:GetWidth()
	if not left then
		return nil
	end
	local best, bestDistance
	for key, other in pairs(windows) do
		local o = other.pane
		if other ~= self and o:IsShown() and o:GetLeft() and not Follows(other, self) then
			local spots = {
				below = { o:GetLeft(), o:GetBottom() - SNAP_GAP_Y },
				right = { o:GetRight() + SNAP_GAP_X, o:GetTop() },
				left = { o:GetLeft() - SNAP_GAP_X - width, o:GetTop() },
			}
			for side, spot in pairs(spots) do
				local distance = math.abs(spot[1] - left) + math.abs(spot[2] - top)
				if distance < SNAP and (not bestDistance or distance < bestDistance) then
					best, bestDistance = { anchor = key, side = side }, distance
				end
			end
		end
	end
	return best
end

function Window:SavePosition(isDropped)
	local pane = self.pane
	local left, top = pane:GetLeft(), pane:GetTop()
	if not left or InCombatLockdown() then
		return
	end
	JournalCharDB.servicePanes = JournalCharDB.servicePanes or {}
	local spot = isDropped and self:Snap() or {}
	if not isDropped and self.anchorKey then
		return -- still stuck where it was
	end
	spot.left, spot.top = math.floor(left), math.floor(top)
	JournalCharDB.servicePanes[self.key] = spot
	self:Place()
end

local function NewWindow(service)
	local key = service.key
	local kind = (key == "portals" or key == "supplies") and key or "craft"
	local window = setmetatable({ key = key, kind = kind, cells = {}, rows = {}, leadRows = {}, stripHeight = 0 }, Window)
	local pane = ns.ui.MakeWindow("JournalServicePane" .. key:gsub("%W", ""), service.name, WIDTH, 300)
	window.pane = pane
	pane:SetClampedToScreen(true) -- a place saved on a wider screen never leaves it half off
	if service.icon then
		pane:SetPortraitToAsset(service.icon)
		-- Spell icons carry a dark rim of their own: trimmed, the icon fills the portrait's ring.
		local container = rawget(pane, "PortraitContainer")
		local portrait = container and rawget(container, "portrait") or rawget(pane, "portrait")
		if portrait and portrait.SetTexCoord then
			portrait:SetTexture(service.icon)
			portrait:SetTexCoord(0.1, 0.9, 0.1, 0.9)
		end
	end
	-- Where it was left; the first time, a little apart from the others so none hides another.
	JournalCharDB.servicePanes = JournalCharDB.servicePanes or {}
	JournalCharDB.serviceMinimised = nil -- windows could be minimised for a while: no longer
	if not JournalCharDB.servicePanes[key] and kind == "portals" then
		JournalCharDB.servicePanes[key] = JournalCharDB.servicePane -- the one window's place, before
	end
	table.insert(listed, window)
	windows[key] = window
	window:Place()
	for _, other in pairs(windows) do -- those stuck to this one, placed before it was made
		local saved = JournalCharDB.servicePanes[other.key]
		if other ~= window and saved and saved.anchor == key then
			other:Place()
		end
	end
	pane:SetScript("OnDragStart", function()
		if not InCombatLockdown() then
			pane:StartMoving()
		end
	end)
	pane:SetScript("OnDragStop", function()
		pane:StopMovingOrSizing()
		pane:SetUserPlaced(false) -- Journal keeps its place, not the game's layout file
		window:SavePosition(true)
	end)
	pane.state = pane:CreateFontString(nil, "ARTWORK", ns.Font("GameFontNormal"))
	pane.state:SetPoint("TOPLEFT", 62, -30) -- clear of the portrait
	pane.state:SetPoint("RIGHT", -14, 0)
	pane.state:SetJustifyH("LEFT")
	pane.caption = pane:CreateFontString(nil, "ARTWORK", ns.Font("GameFontHighlightSmall"))
	pane.caption:SetPoint("TOPLEFT", pane.state, "BOTTOMLEFT", 0, -3)
	pane.caption:SetPoint("RIGHT", -14, 0)
	pane.caption:SetJustifyH("LEFT")
	pane.today = pane:CreateFontString(nil, "ARTWORK", ns.Font("GameFontNormalSmall"))
	pane.today:SetPoint("TOPLEFT", pane.caption, "BOTTOMLEFT", 0, -3)
	pane.empty = pane:CreateFontString(nil, "ARTWORK", ns.Font("GameFontDisableSmall"))
	pane.empty:SetWidth(INNER - 8)
	pane.empty:SetJustifyH("LEFT")
	local notice = CreateFrame("Button", nil, pane)
	notice:SetWidth(INNER)
	notice.text = notice:CreateFontString(nil, "ARTWORK", ns.Font("GameFontHighlightSmall"))
	notice.text:SetPoint("TOPLEFT", 2, -3)
	notice.text:SetWidth(INNER - 4)
	notice.text:SetJustifyH("LEFT")
	notice:SetScript("OnClick", function(self)
		local action = self.action
		if action then
			ns.Shop.Notify(nil)
			action()
		end
	end)
	notice:Hide()
	window.notice = notice
	if kind == "portals" then
		window.cast = CreateCast(pane)
	end
	if kind == "craft" then
		for index = 1, LEAD_ROWS do
			window.leadRows[index] = CreateLeadRow(pane)
		end
	else
		for index = 1, MAX_ROWS do
			window.rows[index] = CreateRow(pane, kind == "supplies")
		end
	end
	CreateFooter(window)
	window.count = window:Count()
	window:RebuildCells()
	pane:HookScript("OnShow", function()
		local saved = JournalCharDB.servicePanes[key]
		if not (saved and saved.left) then
			window:SavePosition()
		end
		if kind == "portals" then
			ns.Shop.CastButton:ApplyKey()
		end
		window:Refresh()
	end)
	pane:HookScript("OnHide", function()
		if kind == "portals" then
			ns.Shop.CastButton:ApplyKey() -- the key is free again
		end
	end)
	local elapsed = 0
	pane:SetScript("OnUpdate", function(_, delta)
		elapsed = elapsed + delta
		if elapsed >= TICK then
			elapsed = 0
			window:Refresh()
		end
	end)
	pane:RegisterEvent("PLAYER_REGEN_ENABLED")
	pane:RegisterEvent("GROUP_ROSTER_UPDATE")
	pane:SetScript("OnEvent", function()
		window:Refresh()
	end)
	windows[key] = window
	return window
end

local function RefreshAll()
	for _, window in pairs(windows) do
		if window.pane:IsShown() then
			window:Refresh()
		else
			window:Watch() -- closed while on: someone new opens it again
		end
	end
end
ns.UpdateServicePane = RefreshAll

-- The shop tells the windows when anything changed, as it told PortalShop's.
local listener = ns.Shop.addon:NewModule("JournalServicePane", "AceEvent-3.0")
function listener:OnEnable()
	self:RegisterMessage(ns.Shop.CHANGED, RefreshAll)
	self:RegisterMessage(ns.Shop.PORTALS_CHANGED, function()
		ns.Shop.Secure.Run("journalCells", function()
			for _, window in pairs(windows) do
				window:RebuildCells()
				window:Refresh()
			end
		end)
	end)
end

-- Shows or hides the window of a service this character has. Its buttons are protected, so it
-- opens and closes out of combat, waiting for the fight to end when needed.
function ns.ShowServicePane(key, isShown)
	local service = Shop() and ServiceOf(key)
	if not service then
		return
	end
	ns.Shop.Secure.Run("journalPane" .. key, function()
		local window = windows[key] or (isShown and NewWindow(service))
		if window then
			window.pane:SetShown(isShown)
		end
	end)
end

-- key: the service; without one, the first that is on, or else the first there is.
function ns.ToggleServicePane(key)
	if InCombatLockdown() then
		return
	end
	if not key then
		local services = ns.MyServices()
		for _, service in ipairs(services) do
			key = key or (ns.IsServiceOn(service.key) and service.key or nil)
		end
		key = key or (services[1] and services[1].key)
	end
	local window = key and windows[key]
	ns.ShowServicePane(key, not (window and window.pane:IsShown()))
end

-- Every service that is on has its window open: as it is turned on, and at login.
-- Every window's button: "Close shop" while its service is on, else "Open shop".
function ns.UpdateServicePaneButtons()
	for key, window in pairs(windows) do
		if window.footer and window.footer.book then
			window.footer.book:SetText(ns.IsServiceOn(key) and "Close shop" or "Open shop")
		end
	end
end

function ns.OpenServicePanes()
	for _, service in ipairs(ns.MyServices()) do
		if ns.IsServiceOn(service.key) then
			ns.ShowServicePane(service.key, true)
		end
	end
end

local login = CreateFrame("Frame")
login:RegisterEvent("PLAYER_ENTERING_WORLD")
login:SetScript("OnEvent", function(self) -- the shop started at login, just before
	self:UnregisterAllEvents()
	ns.OpenServicePanes()
end)

function ns.ServicePane(key)
	return windows[key] and windows[key].pane
end

-- A window's Open shop or Close shop button (for the tests).
function ns.ServicePaneBookButton(key)
	return windows[key] and windows[key].footer and windows[key].footer.book
end

-- The customers a window lists, "name: status" (for the tests). Without a key, the Portals window.
function ns.ServicePaneLines(key)
	local lines = {}
	local window = windows[key or "portals"]
	for _, row in ipairs(window and window.rows or {}) do
		if row:IsShown() then
			table.insert(lines, ("%s: %s"):format(row.name:GetText(), row.status:GetText()))
		end
	end
	return lines
end
