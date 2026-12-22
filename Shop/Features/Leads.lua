-- Ported from PortalShop (Features/Leads.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

local L = ns.L
local Leads = {}
ns.Leads = Leads

local Customers, Parser, Intent = ns.Customers, ns.Parser, ns.Intent

local OFFER_GAP = 1800
local DECLINE_QUIET = 1800

local offeredAt, declinedAt = {}, {}

function Leads.Declined(key)
  declinedAt[key] = GetTime()
end

local function declinedRecently(key)
  local at = declinedAt[key]
  if at and GetTime() - at < DECLINE_QUIET then return true end
  declinedAt[key] = nil
  return false
end

local function reply(customer, template, window)
  ns.Messages:Reply(customer, template, window)
end

local function log(sender, message, result)
  ns.Log.Add("chat", sender, message, result)
end

local function isMage(msg)
  return msg.class == "MAGE"
end

local function reachable(parsed, place)
  if place then return ns.Portals:Known(parsed.dest) ~= nil and parsed.dest ~= parsed.origin end
  return ns.Pickup:Sells(parsed.dest)
end

local function skipReason(parsed, msg, place)
  if isMage(msg) then return L["ignored: sender is a mage"] end
  if declinedRecently(msg.key) then return L["ignored: declined your invite"] end
  if place and not ns.Pickup:Ready() then return string.format(L["ignored: starts in %s"], place) end
  if parsed.dest and not reachable(parsed, place) then return L["ignored: city not offered"] end
  return nil
end

local function offerTemplate(customer)
  if customer.pickup then return customer.dest and "pickupOffer" or "pickupOfferAny" end
  return customer.dest and "offer" or "offerAny"
end

local function approach(customer, key, nearby)
  local profile = ns.db.profile
  local now = GetTime()
  if profile.inviteChat and nearby and ns.Portals:CanPort() then
    ns.Chat.Welcome(customer, customer.dest and "set" or "none")
    return L["invited"]
  end
  if ns.Portals:Paused() or ns.Pickup:OnTrip() then
    customer.offerWaits, customer.nearby = true, nearby
    if ns.Pickup:OnTrip() then return L["listed, offer waits: you are on a pickup"] end
    return L["listed, offer waits: a portal is open"]
  end
  local due = not offeredAt[key] or now - offeredAt[key] > OFFER_GAP
  if profile.autoOffer and not profile.quiet and ns.Portals:CanPort() and due then
    offeredAt[key] = now
    customer.offered = true
    reply(customer, offerTemplate(customer), OFFER_GAP)
    ns.Sync:Claim(key, customer.pickup)
    return L["offer sent"]
  end
  return L["listed"]
end

local function take(request)
  local key, sender, message = request.key, request.sender, request.message
  if not ns.Session:IsOpen() or Customers:Find(key) then return end
  local claimer = ns.Sync:ClaimedBy(key)
  if claimer then
    log(sender, message, string.format(L["ignored: %s has them"], claimer))
    return
  end
  local customer = Customers:Add(sender, "channel", request.class)
  if request.place then ns.Pickup:Mark(customer, request.place, request.origin) end
  customer.dest = request.dest or customer.dest
  if request.supply and ns.Supplies:On() then ns.Supplies:Add(sender, "channel", request.class, request.supply) end
  log(sender, message, ns.Chat.OutcomeText(approach(customer, key, request.nearby), customer))
  ns.Changed()
end

local function later(fn, request)
  local delay = ns.Sync:Jitter()
  if delay == 0 then
    fn(request)
  else
    C_Timer.After(delay, function() fn(request) end)
  end
end

local function inStock(order)
  for _, kind in ipairs(ns.Conjured.KINDS) do
    if order[kind] and ns.Stock.Count(ns.Conjure.Promise(order, kind)) > 0 then return true end
  end
  return false
end

local function offerSupply(order, key)
  local profile = ns.db.profile
  if not inStock(order) then return L["listed, none in your bags"] end
  local id, now = ns.Sync.SupplyKey(key), GetTime()
  local offers = profile.autoOffer and not profile.quiet
  if not offers or (offeredAt[id] and now - offeredAt[id] <= OFFER_GAP) then
    return L["listed"]
  end
  offeredAt[id] = now
  order.offered = true
  reply(order, "supplyOffer", OFFER_GAP)
  ns.Sync:Claim(id)
  return L["offer sent"]
end

local function takeSupply(request)
  local key, sender, message = request.key, request.sender, request.message
  if not ns.Session:IsOpen() or not ns.Supplies:On() or ns.Supplies:Find(key) then return end
  local claimer = ns.Sync:ClaimedBy(ns.Sync.SupplyKey(key))
  if claimer then
    log(sender, message, string.format(L["ignored: %s has them"], claimer))
    return
  end
  local order = ns.Supplies:Add(sender, "channel", request.class, request.supply)
  if not order then return end
  log(sender, message, offerSupply(order, key))
  ns.Changed()
end

local function supplyRequest(parsed, msg)
  if isMage(msg) then
    log(msg.sender, msg.text, L["ignored: sender is a mage"])
  elseif not ns.Supplies:On() then
    log(msg.sender, msg.text, L["ignored: food and water are off"])
  elseif not ns.Supplies:Find(msg.key) then
    later(takeSupply, {
      message = msg.text, sender = msg.sender, key = msg.key, supply = parsed.supply, class = msg.class,
    })
  end
end

local function portalRequest(parsed, msg)
  local place, origin = ns.Pickup:Place(parsed)
  local skip = skipReason(parsed, msg, place)
  if skip then
    log(msg.sender, msg.text, skip)
    return
  end
  later(take, {
    message = msg.text, sender = msg.sender, key = msg.key, dest = parsed.dest, class = msg.class,
    nearby = msg.nearby or (parsed.origin ~= nil and not place), supply = parsed.supply, place = place,
    origin = origin,
  })
end

function Leads:SendWaiting()
  if not ns.Session:IsOpen() or ns.Portals:Paused() or ns.Pickup:OnTrip() then return end
  for _, customer in ipairs(Customers:All()) do
    if customer.offerWaits and customer.status == "lead" and not customer.demo then
      customer.offerWaits = nil
      if customer.pickup and not ns.Pickup:Ready() then
        Customers:Drop(customer, L["no scroll left, dropped"])
      else
        log(customer.name, "", ns.Chat.OutcomeText(approach(customer, customer.key, customer.nearby), customer))
      end
      ns.Changed()
    end
  end
end

function Leads:OnPublic(msg)
  local portals = ns.Portals:Any()
  local known = portals and Customers:Find(msg.key)
  if known then
    if known.status ~= "lead" then ns.Chat:OnCustomerChat(known, msg, "chat") end
    return
  end
  if not ns.db.profile.readChannels then return end
  local parsed = Parser.Parse(msg.text)
  local kind, reason = Intent.Portal(parsed, ns.Sellers.Names())
  if kind == Intent.SELL then ns.Sellers.Seen(msg) end
  if portals and kind == Intent.BUY then
    portalRequest(parsed, msg)
  elseif Intent.Supply(parsed) == Intent.SUPPLY then
    supplyRequest(parsed, msg)
  elseif portals and parsed.portal then
    log(msg.sender, msg.text, string.format(L["ignored: %s"], reason))
  end
end
