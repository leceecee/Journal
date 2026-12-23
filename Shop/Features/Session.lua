-- Ported from PortalShop (Features/Session.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

local L = ns.L
local Session = ns.addon:NewModule("Session", "AceTimer-3.0")
ns.Session = Session

local TRACK_EVERY = 2
local RATE_AFTER = 60
local OPEN_NOTICE_SECONDS = 6
local HOUR = 3600

local open = false
local openTick
local session = { gold = 0, seconds = 0 }

local function trackOpen()
  if not open or ns.Demo:Active() then
    openTick = nil
    return
  end
  local now, stamp = GetTime(), time()
  local day = ns.Database.Today(true)
  if openTick then day.open = (day.open or 0) + math.max(0, now - openTick) end
  day.first = day.first or stamp
  day.last = stamp
  openTick = now
end

function Session:OnEnable()
  self:ScheduleRepeatingTimer(trackOpen, TRACK_EVERY)
end

function Session:IsOpen()
  return open
end

function Session:OpenFor()
  if not open or not session.openedAt then return nil end
  return GetTime() - session.openedAt
end

function Session:CanOpen()
  if ns.Portals:Any() then return true end
  local conjures = #ns.Stock.Known() > 0
  if conjures and ns.Supplies:On() then return true end
  if conjures then return false, L["You know no portal spell yet. Turn on Sell food and water to sell food and water."] end
  return false, L["You know no portal spell on this character."]
end

function Session:SetOpen(wanted)
  local can, why = self:CanOpen()
  if wanted and not can then
    ns.Notify(why, "bad")
    return
  end
  trackOpen()
  local now = GetTime()
  if wanted and not session.openedAt then
    session.openedAt = now
  elseif not wanted and session.openedAt then
    session.seconds = session.seconds + (now - session.openedAt)
    session.openedAt = nil
  end
  open = wanted == true
  trackOpen()
  ns.addon:SendMessage(ns.OPEN_CHANGED, open)
  ns.Notify(open and L["Shop is open. Requests are answered now."] or L["Shop is closed."], "info",
    OPEN_NOTICE_SECONDS)
end

function Session:Earn(amount)
  local day = ns.Database.Today(true)
  ns.db.global.stats.total = ns.db.global.stats.total + amount
  day.gold = day.gold + amount
  session.gold = session.gold + amount
end

function Session:RecordSale(customer)
  local stats, day = ns.db.global.stats, ns.Database.Today(true)
  local tip = ns.Customers:Tip(customer)
  stats.count = stats.count + 1
  stats.tips = stats.tips + tip
  day.count = day.count + 1
  day.tips = (day.tips or 0) + tip
  day.sales = day.sales or {}
  day.sales[#day.sales + 1] = {
    at = time(), city = customer.dest, gold = customer.paid, tip = tip, pickup = customer.pickup,
  }
  if customer.pickup then
    stats.pickups = (stats.pickups or 0) + 1
    day.pickups = (day.pickups or 0) + 1
  end
  if customer.dest then stats.cities[customer.dest] = (stats.cities[customer.dest] or 0) + 1 end
end

function Session:RecordSupply(gold, value, goods)
  local stats, day = ns.db.global.stats, ns.Database.Today(true)
  local tip = math.max(0, gold - value)
  stats.tips = stats.tips + tip
  day.tips = (day.tips or 0) + tip
  day.sales = day.sales or {}
  day.sales[#day.sales + 1] = {
    at = time(), kind = "supply", gold = gold, tip = tip, water = goods.water, food = goods.food,
    item = goods.items.water or goods.items.food,
  }
  self:Earn(gold)
end

function Session:PerHour()
  local seconds = session.seconds + (session.openedAt and (GetTime() - session.openedAt) or 0)
  if seconds < RATE_AFTER then return nil end
  return session.gold / seconds * HOUR
end
