-- Ported from PortalShop (Features/Chat.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

local L = ns.L
local Chat = ns.addon:NewModule("Chat", "AceEvent-3.0")
ns.Chat = Chat

local Customers, Parser = ns.Customers, ns.Parser

local AD_CONTEXT = 900
local BUSY_REPEAT = 1
local INVITE_WAIT = 2

local function reply(customer, template, window)
  ns.Messages:Reply(customer, template, window)
end

local function log(where, sender, message, result)
  ns.Log.Add(where, sender, message, result)
end

function Chat.OutcomeText(outcome, customer)
  return outcome .. (customer.dest and (" " .. customer.dest) or "")
end

local function offeredCities(parsed, customer)
  local pickup = customer and customer.pickup
  local wanted = {}
  for _, key in ipairs(parsed.list) do
    local open = pickup and ns.Pickup:Reaches(customer, key) or (not pickup and ns.Pickup:Sells(key))
    if open then wanted[#wanted + 1] = key end
  end
  return wanted
end

local function stillUnclear(customer)
  if not customer.reasked then
    customer.reasked = true
    reply(customer, "which", 10)
  elseif not customer.unclear then
    customer.unclear = true
    ns.Notify(string.format(L["%s: city unclear. Click the city in the row."], customer.name), "warn", 20)
    ns.PlayAlert()
  end
  return "unclear"
end

local function resolve(customer, parsed, wanted)
  if #wanted == 1 or (#wanted > 1 and parsed.correction) then
    customer.dest = wanted[#wanted]
    customer.asked, customer.unclear = nil, nil
    return "set"
  end
  if #wanted > 1 then
    customer.dest = nil
    customer.asked = true
    reply(customer, "which", 10)
    return "asked"
  end
  if parsed.dest then
    reply(customer, "unknown", 30)
    return "refused"
  end
  if customer.asked and not customer.dest then return stillUnclear(customer) end
  return "none"
end

local function confirm(customer, before)
  if not Customers:HasPaid(customer) then
    reply(customer, "confirm", 1)
  elseif before == nil and (ns.Messages:IsOn("thanks") or ns.Portals:IsOpen(customer.dest)) then
    ns.Group:Thank(customer)
  else
    reply(customer, "confirmPaid", 1)
  end
end

function Chat.FromElsewhere(parsed)
  return ns.Pickup:Place(parsed) ~= nil and not ns.Pickup:Ready()
end

local function greeting(customer, held)
  if held and ns.Pickup:OnTrip() then return customer.dest and "away" or "awayAsk" end
  if customer.pickup then return customer.dest and "pickupQuote" or "pickupAsk" end
  if customer.dest then return held and "quoteHeld" or "quote" end
  return held and "askHeld" or "ask"
end

function Chat.Welcome(customer, outcome)
  if not ns.Portals:CanPort() then
    reply(customer, "noRunes", 60)
    Customers:Drop(customer)
    return
  end
  if ns.Group:MustPayFirst(customer) then
    ns.Group:AskPayFirst(customer)
    return
  end
  local template = greeting(customer, Customers:Held(customer))
  if customer.dest then
    reply(customer, template, 30)
  elseif outcome == "none" then
    customer.asked = true
    reply(customer, template, 30)
  end
  ns.Group:Invite(customer)
end

local function wantsPortal(parsed, customer, wanted)
  if customer ~= nil and customer.asked == true then return true end
  local advertised = GetTime() - ns.Ads:LastPostedAt() < AD_CONTEXT
  return ns.Intent.Whisper(parsed, customer ~= nil, advertised, #wanted)
end

local function followUp(customer, outcome, before)
  local status = customer.status
  local autoInvite = ns.db.profile.autoInvite
  if autoInvite and ns.Flow.Is(status, "answers") then
    Chat.Welcome(customer, outcome)
    return
  end
  if autoInvite and status == "invited" then ns.Group:Invite(customer) end
  if customer.dest and customer.dest ~= before then confirm(customer, before) end
end

local function supplyOnly(parsed)
  return parsed.supply ~= nil and not parsed.portal and not parsed.invite and parsed.dest == nil
end

local function addOrder(msg, parsed, template)
  if not ns.Supplies:On() then return nil end
  local order = ns.Supplies:Add(msg.sender, "whisper", msg.class, parsed.supply)
  if order then reply(order, template, 10) end
  return order
end

local function supplyWhisper(customer, parsed, msg)
  if not ns.Supplies:On() then
    log("whisper", msg.sender, msg.text, L["ignored: food and water are off"])
    return
  end
  local order = addOrder(msg, parsed, customer and "supplyAdded" or "supplyQuote")
  local result = order and L["food and water order"] or L["ignored: too many food and water orders"]
  log("whisper", msg.sender, msg.text, result)
  ns.Changed()
end

local function portalWhisper(customer, parsed, msg)
  local place, origin = ns.Pickup:Place(parsed)
  local pickup = place ~= nil and ns.Pickup:Ready()
  local wanted = offeredCities(parsed, pickup and { pickup = true, origin = origin } or customer)
  if not wantsPortal(parsed, customer, wanted) then
    log("whisper", msg.sender, msg.text, L["ignored: no request"])
    return
  end
  local fresh = customer == nil
  customer = customer or Customers:Add(msg.sender, "whisper", msg.class)
  if pickup then ns.Pickup:Mark(customer, place, origin) end
  customer.replied = true
  local before = customer.dest
  local outcome
  if Chat.FromElsewhere(parsed) then
    reply(customer, "elsewhere", 30)
    outcome = "refused"
    log("whisper", msg.sender, msg.text, L["refused: starts in another city"])
  else
    outcome = resolve(customer, parsed, wanted)
    log("whisper", msg.sender, msg.text, Chat.OutcomeText(outcome, customer))
  end
  if outcome == "refused" then
    if fresh then Customers:Drop(customer) end
  else
    followUp(customer, outcome, before)
  end
  if parsed.supply then addOrder(msg, parsed, outcome == "refused" and "supplyQuote" or "supplyAdded") end
  ns.Changed()
end

local function summonWhisper(customer, msg)
  log("whisper", msg.sender, msg.text, string.format(L["ignored: %s"], L["summons"]))
  if customer and customer.source ~= "invite" then return end
  ns.Sellers.Seen(msg)
  if customer and customer.paid == 0 and not customer.unit then
    Customers:Drop(customer, L["sells summons, dropped"])
    ns.Changed()
  end
end

function Chat:OnWhisper(msg)
  local parsed = Parser.Parse(msg.text)
  local portals = ns.Portals:Any()
  if not portals and not parsed.supply then return end
  local customer = Customers:Find(msg.key)
  if not customer and msg.class == "MAGE" then
    log("whisper", msg.sender, msg.text, L["ignored: sender is a mage"])
    return
  end
  if not customer and not parsed.portal and not parsed.supply and ns.IsKnownPlayer(msg.guid) then
    log("whisper", msg.sender, msg.text, L["ignored: a friend or guild member, no portal asked for"])
    return
  end
  if parsed.summon then return summonWhisper(customer, msg) end
  if customer then ns.Pickup:Heard(customer) end
  if parsed.supply and (supplyOnly(parsed) or not portals) then
    supplyWhisper(customer, parsed, msg)
  else
    portalWhisper(customer, parsed, msg)
  end
end

function Chat:OnCustomerChat(customer, msg, where)
  local parsed = Parser.Parse(msg.text)
  local wanted = offeredCities(parsed, customer)
  local awaiting = customer.asked == true and not customer.dest
  if #wanted == 0 and not (awaiting and parsed.dest) then return end
  local before = customer.dest
  local outcome = resolve(customer, parsed, wanted)
  log(where, msg.sender, msg.text, Chat.OutcomeText(outcome, customer))
  if customer.dest and customer.dest ~= before then confirm(customer, before) end
  ns.Changed()
end

function Chat:OnGroup(msg)
  local customer = Customers:Find(msg.key)
  if not customer then return end
  ns.Pickup:Heard(customer)
  self:OnCustomerChat(customer, msg, "group")
end

local function answerInvite(sender)
  if not ns.Session:IsOpen() or not ns.Portals:Any() then return end
  local key = ns.Key(sender)
  if ns.Sellers.Has(key) then
    log("invite", sender, "", string.format(L["ignored: %s"], L["seller ad"]))
    return
  end
  if ns.Group:IsBlocked(key) or not ns.Portals:CanPort() then return end
  local customer = Customers:Find(key) or Customers:Add(sender, "invite")
  if customer.unit then return end
  if ns.Group:MustPayFirst(customer) then return ns.Group:AskPayFirst(customer) end
  local held = Customers:Held(customer)
  local template = held and "mineHeld" or "mine"
  if held and ns.Pickup:OnTrip() then template = customer.dest and "away" or "awayAsk" end
  reply(customer, template, 60)
  ns.Group:Invite(customer)
  ns.Changed()
end

function Chat:PARTY_INVITE_REQUEST(_, sender, ...)
  if not ns.Session:IsOpen() or not ns.db.profile.declineInvites or not ns.Portals:Any() then return end
  sender = ns.Text(sender)
  if not sender then return end
  if ns.IsKnownPlayer(select(6, ...)) then return end -- a friend's or guildmate's invite is theirs to answer
  if not Customers:Find(ns.Key(sender)) then return end -- only someone who already asked for a portal
  ns.DeclineInvite()
  C_Timer.After(INVITE_WAIT, function() answerInvite(sender) end)
end

local function systemPattern(global)
  local text = _G[global]
  if type(text) ~= "string" or not string.find(text, "%s", 1, true) then return nil end
  text = string.gsub(text, "([%^%$%(%)%.%[%]%*%+%-%?])", "%%%1")
  return "^" .. string.gsub(text, "%%s", "(.+)") .. "$"
end

local BUSY = systemPattern("ERR_ALREADY_IN_GROUP_S")
local SYSTEM = {
  { pattern = BUSY, outcome = "busy" },
  { pattern = systemPattern("ERR_DECLINE_GROUP_S"), outcome = "declined" },
  { pattern = systemPattern("ERR_BAD_PLAYER_NAME_S"), outcome = "declined" },
}

local function inviteFailed(customer, outcome)
  if outcome == "busy" then
    ns.Group:Busy(customer)
  elseif customer.paid > 0 then
    Customers:SetStatus(customer, "left")
  else
    ns.Leads.Declined(customer.key)
    Customers:Drop(customer, L["declined the invite"])
  end
  ns.Changed()
end

function Chat:CHAT_MSG_SYSTEM(_, message)
  message = ns.Text(message)
  if not message then return end
  for _, rule in ipairs(SYSTEM) do
    local name = rule.pattern and string.match(message, rule.pattern)
    local customer = name and Customers:Find(ns.Key(name))
    if customer and customer.status == "invited" then
      inviteFailed(customer, rule.outcome)
      return
    end
  end
end

local function hideRepeatBusy(_, _, message)
  message = ns.Text(message)
  local name = message and BUSY and string.match(message, BUSY)
  local customer = name and Customers:Find(ns.Key(name))
  return customer ~= nil and customer.busySince ~= nil and GetTime() - customer.busySince > BUSY_REPEAT
end

function Chat:OnEnable()
  self:RegisterEvent("CHAT_MSG_SYSTEM")
  self:RegisterEvent("PARTY_INVITE_REQUEST")
  ns.AddChatFilter("CHAT_MSG_SYSTEM", hideRepeatBusy)
end
