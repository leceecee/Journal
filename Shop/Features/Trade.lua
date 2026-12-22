-- Ported from PortalShop (Features/Trade.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

local L = ns.L
local Trade = ns.addon:NewModule("Trade", "AceEvent-3.0", "AceTimer-3.0")
ns.Trade = Trade

local Customers = ns.Customers

local KEEP_AFTER_CLOSE = 2
local MONEY_SETTLE = 0.5

local current

local function settlePayment(customer, wasPaid)
  if not Customers:HasPaid(customer) then
    ns.Messages:Reply(customer, "short", 5)
    return
  end
  if ns.db.profile.paidSound and not wasPaid then ns.PlayCoins() end
  if not customer.dest then
    customer.asked = true
    ns.Messages:Reply(customer, "askPaid", 30)
  end
end

local function credit(name, amount)
  if not name or amount <= 0 then return end
  local key = ns.Key(name)
  local customer = Customers:Find(key)
  if not customer then
    if not ns.Portals:Any() or not ns.Group:Has(key) then return end
    customer = Customers:Add(name, "trade")
  end
  local wasPaid = Customers:HasPaid(customer)
  customer.paid = customer.paid + amount
  ns.Log.Add("trade", customer.name, "", string.format(L["paid %s"], ns.Money.Text(amount)))
  ns.Session:Earn(amount)
  settlePayment(customer, wasPaid)
  ns.Group:UpdateRoster()
  local paid = Customers:HasPaid(customer)
  if not customer.unit and paid then ns.Group:Invite(customer) end
  if not wasPaid and customer.dest and paid then ns.Group:Thank(customer) end
end

local function readGoods()
  local goods = { water = 0, food = 0, items = {} }
  for slot = 1, ns.TRADE_SLOTS do
    local item, count = ns.TradeItem(slot)
    local kind = ns.Conjured.KindOf(item)
    if kind then
      goods[kind] = goods[kind] + count
      goods.items[kind] = item
    end
  end
  return goods
end

function Trade:Read()
  if not current or current.closed then return end
  local offered, given = ns.TradeMoney()
  current.offered = offered or current.offered
  current.given = given or current.given
  if not current.frozen then current.goods = readGoods() end
  ns.Changed()
end

function Trade:TRADE_ACCEPT_UPDATE(_, mine)
  if not current or current.closed then return end
  current.frozen = false
  self:Read()
  current.frozen = ns.Number(mine) == 1
end

function Trade:Current()
  if not current or current.closed then return nil end
  return current
end

function Trade.Items(goods)
  return goods and (goods.water + goods.food) or 0
end

function Trade.Value(goods)
  return ns.Conjured.Value(Trade.Items(goods), ns.db.profile.supplyPrice)
end

function Trade:TRADE_SHOW()
  local name = ns.UnitFullName("NPC")
  if not name and TradeFrameRecipientNameText then name = ns.Text(TradeFrameRecipientNameText:GetText()) end
  current = { name = name, offered = 0, given = 0, before = GetMoney(), level = ns.UnitLevel("NPC") }
  self:Read()
  ns.Changed()
end

function Trade:Close()
  local trade = current
  if not trade or trade.closed then return end
  trade.closed = true
  self:ScheduleTimer(function()
    if current == trade then
      current = nil
      ns.Changed()
    end
  end, KEEP_AFTER_CLOSE)
  ns.Changed()
end

local function saysTradeComplete(...)
  for i = 1, select("#", ...) do
    local value = select(i, ...)
    if not ns.IsSecret(value) and value == ERR_TRADE_COMPLETE then return true end
  end
  return false
end

local function settle(trade, amount)
  local goods = trade.goods
  if trade.name and ns.Supplies:On() and Trade.Items(goods) > 0 then
    local value = Trade.Value(goods)
    local customer = Customers:Find(ns.Key(trade.name))
    local forGoods = customer and math.max(0, math.min(amount, value)) or math.max(0, amount)
    ns.Supplies:Sold(trade.name, goods, forGoods, value, customer ~= nil)
    amount = amount - forGoods
    if customer and amount <= 0 and not Customers:HasPaid(customer) then ns.Messages:Reply(customer, "short", 5) end
  end
  credit(trade.name, amount)
end

function Trade:UI_INFO_MESSAGE(_, ...)
  local trade = current
  if not trade or trade.done or not saysTradeComplete(...) then return end
  trade.done = true
  if trade.offered > 0 then
    settle(trade, trade.offered)
    return
  end
  self:ScheduleTimer(function()
    settle(trade, GetMoney() - trade.before + trade.given)
  end, MONEY_SETTLE)
end

local function goodsLine(trade, customer)
  local parts = {}
  for _, kind in ipairs(ns.Conjured.KINDS) do
    local entry = ns.Conjured.ByItem(trade.goods.items[kind])
    if entry then parts[#parts + 1] = string.format(L["%d %s"], trade.goods[kind], ns.Stock.Short(entry)) end
  end
  local portal = customer and ns.Portals:Get(customer.dest)
  if portal then parts[#parts + 1] = portal.name end
  local who = trade.level and string.format(L["%s (%d)"], trade.name, trade.level) or trade.name
  return string.format(L["%s gets %s and offers %s"], who, table.concat(parts, " + "), ns.Money.Text(trade.offered))
end

local function owedFor(trade, customer)
  local value = Trade.Value(trade.goods)
  if customer then return ns.Customers:Owed(customer) + value end
  if value > 0 then return value end
  local order = ns.Supplies:Find(ns.Key(trade.name))
  if order then return ns.Supplies:Stacks(order) * ns.db.profile.supplyPrice end
  return ns.db.profile.price
end

local function tooHigh(trade)
  if not trade.level then return nil end
  for _, kind in ipairs(ns.Conjured.KINDS) do
    local entry = ns.Conjured.ByItem(trade.goods.items[kind])
    if entry and entry.level > trade.level then return entry end
  end
  return nil
end

local function payLine(trade)
  local customer = Customers:Find(ns.Key(trade.name))
  local owed = owedFor(trade, customer)
  local offer = string.format(L["%s offers %s"], trade.name, ns.Money.Text(trade.offered))
  if Trade.Items(trade.goods) > 0 then offer = goodsLine(trade, customer) end
  if trade.offered >= owed then return string.format(L["%s - enough, accept."], offer), "good" end
  return string.format(L["%s - %s short."], offer, ns.Money.Text(owed - trade.offered)), "bad"
end

function Trade:Line()
  local trade = current
  if not trade or trade.closed or not trade.name then return nil end
  local text, tone = payLine(trade)
  local high = tooHigh(trade)
  if not high then return text, tone end
  local warning = string.format(L["%s needs level %d."], ns.Stock.Short(high), high.level)
  return text .. " " .. warning, tone == "good" and "warn" or tone
end

function Trade:OnEnable()
  self:RegisterEvent("TRADE_SHOW")
  self:RegisterEvent("TRADE_MONEY_CHANGED", "Read")
  self:RegisterEvent("TRADE_ACCEPT_UPDATE")
  self:RegisterEvent("TRADE_PLAYER_ITEM_CHANGED", "Read")
  self:RegisterEvent("TRADE_TARGET_ITEM_CHANGED", "Read")
  self:RegisterEvent("TRADE_CLOSED", "Close")
  self:RegisterEvent("TRADE_REQUEST_CANCEL", "Close")
  self:RegisterEvent("UI_INFO_MESSAGE")
end
