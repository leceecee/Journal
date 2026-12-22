-- Ported from PortalShop (Features/Freeload.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

local L = ns.L
local Freeload = ns.addon:NewModule("Freeload", "AceEvent-3.0", "AceTimer-3.0")
ns.Freeload = Freeload

local WATCH_SECONDS = 90
local LEAVE_SECONDS = 60
local CHECK_EVERY = 0.25
local PORTAL_REACH = 10
local NOTICE_SECONDS = 60

local watched = {}
local ticker

local function inCity(unit, portal)
  local _, name = ns.CityOf(unit)
  return name ~= nil and string.lower(name) == string.lower(portal.name)
end

-- Leaving near the portal is not proof (a hearthstone or their own teleport looks the same):
-- you are told, and you decide whether to block them.
local function catch(watch)
  local customer, portal = watch.customer, watch.portal
  ns.Log.Add("portal", customer.name, portal.name, L["may have taken the portal without paying"])
  local text = L["%s may have taken your portal to %s without paying. Click here to block them."]
  ns.Notify(string.format(text, customer.name, portal.name), "warn", NOTICE_SECONDS, function()
    ns.Group:Block(customer.name, ns.Reports.UNPAID, portal.key, true)
    ns.Notify(string.format(L["%s is blocked."], customer.name), "info")
  end)
end

local function standsAtPortal(watch, unit)
  local spot, here = watch.spot, ns.Position(unit)
  if not spot or not here then return ns.IsClose(unit) end
  if spot.map ~= here.map then return false end
  local dx, dy = spot.x - here.x, spot.y - here.y
  return dx * dx + dy * dy <= PORTAL_REACH * PORTAL_REACH
end

local function track(watch, now)
  local unit = watch.customer.unit
  if not ns.IsOnline(unit) then
    watch.atPortal, watch.jumped = false, false
  elseif ns.CanSee(unit) then
    watch.atPortal = standsAtPortal(watch, unit) and not ns.IsCasting(unit)
  elseif ns.IsGone(unit) then
    if watch.atPortal then
      watch.jumped = true
      watch.ends = math.max(watch.ends, now + LEAVE_SECONDS)
    end
    watch.atPortal = false
  end
end

local function settled(watch, now)
  local customer = watch.customer
  if ns.Customers:HasPaid(customer) then return true end
  if not customer.unit then
    if watch.jumped then catch(watch) end
    return true
  end
  if now > watch.ends or ns.Customers:Find(customer.key) ~= customer then return true end
  if inCity(customer.unit, watch.portal) then
    catch(watch)
    return true
  end
  track(watch, now)
  return false
end

function Freeload:Stop()
  if ticker then self:CancelTimer(ticker) end
  ticker = nil
end

function Freeload:Check()
  local now = GetTime()
  for key, watch in pairs(watched) do
    if settled(watch, now) then watched[key] = nil end
  end
  if not next(watched) then self:Stop() end
end

local function watchable(customer, portal)
  if not customer.unit or customer.demo or ns.Customers:HasPaid(customer) then return false end
  return not inCity(customer.unit, portal)
end

local function sold(portal)
  for _, customer in ipairs(ns.Customers:All()) do
    if customer.unit and customer.dest == portal.key and ns.Customers:HasPaid(customer) then return true end
  end
  return false
end

function Freeload:OnPortalOpened(_, key)
  local portal = ns.PortalByKey(key)
  if not portal or ns.Demo:Active() or not sold(portal) then return end
  local ends = GetTime() + WATCH_SECONDS
  local spot = ns.Position("player")
  for _, customer in ipairs(ns.Customers:All()) do
    local old = watched[customer.key]
    if watchable(customer, portal) and not (old and old.jumped) then
      watched[customer.key] = { customer = customer, portal = portal, ends = ends, spot = spot }
    end
  end
  if next(watched) and not ticker then ticker = self:ScheduleRepeatingTimer("Check", CHECK_EVERY) end
end

function Freeload:OnEnable()
  self:RegisterMessage(ns.PORTAL_OPENED, "OnPortalOpened")
end
