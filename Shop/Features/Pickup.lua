-- Ported from PortalShop (Features/Pickup.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

local L = ns.L
local Pickup = ns.addon:NewModule("Pickup", "AceEvent-3.0")
ns.Pickup = Pickup

Pickup.SPELL = 434752

local ATTEMPT_WINDOW = 1.5
local ERROR_WAIT = 0.3
local NOTICE_SECONDS = 12
local REST_WHISPER_GAP = 60
local TRIP_KEEP = 1800
local LEAVE_WAIT = 60
local FOLLOW_WINDOW = 30
local CAST_MAX = 30
local REST_PATTERN = "%f[%a]rest"

local trip, attempt
local lastHome

local function save()
  ns.db.char.trip = trip and { home = trip.home, at = trip.at, to = trip.to, left = trip.left } or nil
end

local function restore()
  local saved = ns.db.char.trip
  if type(saved) ~= "table" or type(saved.at) ~= "number" or time() - saved.at > TRIP_KEEP then
    ns.db.char.trip = nil
    return
  end
  trip = {
    home = saved.home, at = saved.at, to = saved.to, left = saved.left, since = GetTime() - (time() - saved.at),
  }
end

local function cityName(key)
  local portal = ns.PortalByKey(key)
  return portal and portal.name or nil
end

function Pickup:On()
  return ns.db.profile.pickUp == true
end

function Pickup:Scrolls()
  return ns.ItemCount(ns.LIMINAL_SCROLL)
end

function Pickup:Ready()
  return self:On() and self:Scrolls() > 0 and ns.Portals:Any()
end

function Pickup:OnTrip()
  return trip ~= nil
end

function Pickup:Trip()
  return trip
end

function Pickup:Home()
  if trip then return trip.home end
  return ns.Portals:Here() or lastHome
end

function Pickup:HomeName()
  return cityName(self:Home())
end

function Pickup:Place(parsed)
  local town = ns.TownByKey(parsed.town)
  if town then return town.name, nil end
  local origin = parsed.origin
  if origin and origin ~= ns.Portals:Here() then return cityName(origin), origin end
  return nil, nil
end

function Pickup:Reaches(customer, key)
  return ns.Portals:Known(key) ~= nil and key ~= customer.origin
end

function Pickup:Sells(key)
  if trip then return ns.Portals:Known(key) ~= nil and key ~= trip.home end
  return ns.Portals:Get(key) ~= nil
end

function Pickup:Menu(customer)
  if customer.pickup then return ns.Portals:Reach(customer.origin) end
  if trip then return ns.Portals:Reach(trip.home) end
  return ns.Portals:Offered()
end

function Pickup:Mark(customer, place, origin)
  customer.pickup = true
  customer.zone = place or customer.zone
  customer.origin = origin
end

function Pickup:HomeTeleport()
  local home = self:Home()
  if not home then return nil end
  for _, portal in ipairs(ns.PORTALS) do
    if portal.key == home and portal.teleport and ns.SpellKnown(portal.teleport) then return portal end
  end
  return nil
end

function Pickup:CanTeleport()
  return ns.ItemCount(ns.TELEPORT_RUNE) > 0 or ns.db.profile.runesFree == true
end

function Pickup:GoingHome()
  if not trip or ns.Customers:Dealing() or ns.Customers:Away() then return false end
  for _, customer in ipairs(ns.Customers:All()) do
    if customer.pickup and customer.status == "invited" and not customer.demo then return false end
  end
  return true
end

local function finish(here)
  ns.Log.Add("pickup", L["you"], "", string.format(L["back in %s"], cityName(here) or here))
  trip = nil
  save()
  ns.Changed()
end

local function target()
  return attempt and ns.Customers:Find(attempt.key)
end

local function start(customer, home)
  if not trip then
    local started = { home = home, at = time(), since = GetTime() }
    trip = started
    C_Timer.After(LEAVE_WAIT, function()
      if trip ~= started or trip.left then return end
      trip = nil
      save()
      ns.Log.Add("pickup", L["you"], "", L["the scroll did not take you away, trip over"])
      ns.Changed()
    end)
  end
  trip.to = customer and customer.name or trip.to
  save()
  if customer then customer.fetched = true end
  ns.Log.Add("pickup", customer and customer.name or L["you"], customer and customer.zone or "",
    L["scroll used, on the way"])
  ns.Changed()
end

function Pickup:OnPlace()
  local here = ns.Portals:Here()
  if not trip and attempt and GetTime() - attempt.at < FOLLOW_WINDOW and here ~= lastHome then
    local customer = target()
    attempt = nil
    start(customer, lastHome)
  end
  if here then lastHome = here end
  if not trip then return end
  if here ~= trip.home and not trip.left then
    trip.left = true
    save()
  end
  if not trip.left or not here then return end
  if here == trip.home or not trip.home then finish(here) end
end

function Pickup:OnOpenChanged(_, open)
  if open or not trip then return end
  trip = nil
  save()
end

function Pickup:Heard(customer)
  if not customer.restAsked or not customer.pickup or customer.status ~= "joined" then return end
  customer.restAsked = nil
  ns.Log.Add("pickup", customer.name, "", L["answered, try the scroll again"])
  ns.Notify(string.format(L["%s answered. Press your key to pick them up."], customer.name), "info", NOTICE_SECONDS)
  ns.PlayAlert()
  ns.Changed()
end

function Pickup:Attempt(customer)
  if attempt and attempt.cast and GetTime() - attempt.at < CAST_MAX then return end
  attempt = { key = customer.key, at = GetTime() }
end

local function attempted()
  return attempt ~= nil and (attempt.cast ~= nil or GetTime() - attempt.at <= ATTEMPT_WINDOW)
end

local function failed(message)
  local customer = target()
  attempt = nil
  local text = ns.Text(message) or ""
  if not ns.IsResting() then
    ns.Notify(L["Rest in an inn or a city first, then use the scroll."], "bad", NOTICE_SECONDS)
    return
  end
  if not customer then return end
  if not string.find(string.lower(text), REST_PATTERN) then
    ns.Log.Add("pickup", customer.name, text, L["scroll failed"])
    ns.Notify(string.format(L["The scroll failed: %s"], text ~= "" and text or L["no reason given"]), "warn",
      NOTICE_SECONDS)
    return
  end
  customer.restAsked = (customer.restAsked or 0) + 1
  ns.Messages:Reply(customer, "pickupRest", REST_WHISPER_GAP)
  ns.Log.Add("pickup", customer.name, text, L["not resting yet, asked to go into the inn"])
  ns.Notify(string.format(L["%s is not in the inn yet. They are asked to go in."], customer.name), "warn",
    NOTICE_SECONDS)
  ns.Changed()
end

local function mine(unit)
  return not ns.IsSecret(unit) and unit == "player"
end

local function scroll(spell)
  return not ns.IsSecret(spell) and spell == Pickup.SPELL
end

local function ours(cast)
  cast = ns.Text(cast)
  return attempt ~= nil and (attempt.cast == nil or cast == nil or cast == attempt.cast)
end

function Pickup:UNIT_SPELLCAST_START(_, unit, cast, spell)
  if not mine(unit) or not attempt or attempt.cast then return end
  if not scroll(spell) and GetTime() - attempt.at > ATTEMPT_WINDOW then return end
  attempt.cast = ns.Text(cast) or true
  local customer = target()
  if customer then ns.Messages:Reply(customer, "pickupComing", REST_WHISPER_GAP) end
end

function Pickup:UNIT_SPELLCAST_SUCCEEDED(_, unit, cast, spell)
  if not mine(unit) then return end
  local follows = attempt ~= nil and attempt.cast ~= nil and ours(cast)
  if not scroll(spell) and not follows then return end
  local customer = follows and target() or nil
  attempt = nil
  start(customer, ns.Portals:Here() or lastHome)
end

function Pickup:UNIT_SPELLCAST_FAILED(_, unit, cast, spell)
  if not mine(unit) or not attempted() or not ours(cast) then return end
  if not scroll(spell) and not attempt.cast then return end
  local pending = attempt
  C_Timer.After(ERROR_WAIT, function()
    if attempt == pending then failed(pending.message) end
  end)
end

function Pickup:UNIT_SPELLCAST_INTERRUPTED(_, unit, cast)
  if not mine(unit) or not attempt or not attempt.cast or not ours(cast) then return end
  attempt = nil
  ns.Notify(L["The scroll was interrupted. Stand still while it works."], "warn", NOTICE_SECONDS)
end

function Pickup:UI_ERROR_MESSAGE(_, _, message)
  if not attempted() then return end
  if attempt.cast then
    attempt.message = message
    return
  end
  failed(message)
end

function Pickup:OnEnable()
  restore()
  self:RegisterEvent("UNIT_SPELLCAST_START")
  self:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
  self:RegisterEvent("UNIT_SPELLCAST_FAILED")
  self:RegisterEvent("UNIT_SPELLCAST_INTERRUPTED")
  self:RegisterEvent("UI_ERROR_MESSAGE")
  self:RegisterEvent("PLAYER_UPDATE_RESTING", ns.Changed)
  self:RegisterMessage(ns.PORTALS_CHANGED, "OnPlace")
  self:RegisterMessage(ns.OPEN_CHANGED, "OnOpenChanged")
end
