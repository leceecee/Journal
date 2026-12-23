-- Ported from PortalShop (Features/Messages.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

local L = ns.L
local Messages = ns.addon:NewModule("Messages", "AceTimer-3.0")
ns.Messages = Messages

local DEFAULT_WINDOW = 15
local WHISPER_GAP = 1.2

local WHISPERS = {
  quote = {
    L["Sure! {city} is {price}. Inviting you - trade me and I open it."],
    L["{city} for {price}, invite is on the way. Trade me and it opens."],
  },
  ask = {
    L["Sure! Portals are {price}. Inviting you - where to? {cities}"],
    L["Portals are {price}, invite is on the way. Where to? {cities}"],
  },
  quoteHeld = { L["{city} is {price}. A portal is open right now, I'll invite you once it closes."] },
  askHeld = { L["Portals are {price}. A portal is open right now, I'll invite you once it closes. Where to? {cities}"] },
  mineHeld = {
    L["I'll invite you instead, so I can port everyone. A portal is open right now, you're next once it closes. It's {price}."],
  },
  askPaid = { L["Got your {paid}, thanks! Where to? {cities}"] },
  unknown = { L["Sorry, I can't do that one. I have: {cities}"] },
  offer = { L["Hi! I can open a portal from {where} to {city} for {price}. Whisper me 'inv' and I'll invite you."] },
  offerAny = { L["Hi! Mage in {where} - portals to {cities} for {price}. Whisper me the city and I'll invite you."] },
  which = { L["Which one - {options}?"] },
  confirm = { L["{city} it is! Trade me {price} and I open it."] },
  confirmPaid = { L["{city} it is."] },
  mine = { L["I'll invite you instead, so I can port everyone. It's {price}."] },
  elsewhere = { L["I'm in {where} and can only port from here: {cities}"] },
  short = { L["Got {paid}, the portal is {price} - {missing} more please."] },
  busy = { L["You're in a group. Leave it and I'll invite you again."] },
  busyAsk = { L["You're in a group. Leave it and whisper me, I'll invite you right away."] },
  thanks = {
    L["Thanks! Your portal to {city} opens in a moment."],
    L["Thanks! {city} is coming right up."],
  },
  thanksOpen = { L["Thanks! {city} is open, just click it."] },
  open = {
    L["Portal to {city} is open. Safe travels!"],
    L["{city} is open - have a good trip!"],
  },
  noRunes = { L["Sorry, I'm out of runes right now."] },
  payFirst = { L["It's {price}. Please trade me first, then I'll invite you."] },
  wrongCity = { L["You're in {zone} and I'm in {where}, so I can't port you from here. Please leave the group."] },
  pickup = {
    L["You're in {zone}, so I'll come to you. Go into the inn and stay there. With the pickup it's {price}, trade me once I'm there."],
  },
  pickupOffer = {
    L["Hi! I can pick you up in {zone} and port you to {city} for {price}. Whisper me 'inv', then wait in the inn."],
  },
  pickupOfferAny = {
    L["Hi! I can pick you up in {zone} and port you to {cities} for {price}. Whisper me the city, then wait in the inn."],
  },
  pickupQuote = {
    L["Sure! I'll pick you up in {zone}: {city} for {price}. Inviting you - wait in the inn and trade me once I'm there."],
  },
  pickupAsk = {
    L["Sure! I'll pick you up in {zone}, it's {price}. Inviting you - where to? {cities} Wait in the inn."],
  },
  pickupComing = { L["On my way to you now. Stay in the inn!"] },
  away = { L["I'm picking someone up right now. {city} is {price}, I'll invite you once I'm back in {home}."] },
  awayAsk = {
    L["I'm picking someone up right now. Portals are {price}, I'll invite you once I'm back in {home}. Where to? {cities}"],
  },
  pickupRest = {
    L["I can't reach you yet, the scroll needs you resting. Go into the inn in {zone} and tell me when you're in."],
  },
  supplyQuote = {
    L["Sure! {goods} is {supplyTotal}. Trade me and it goes right in."],
    L["{goods} for {supplyTotal}, just trade me and I put it in."],
  },
  supplyAdded = { L["I add {goods} for {supplyTotal} too. It goes into the same trade."] },
  supplyOffer = { L["Hi! I have {goods} for {supplyTotal}. Trade me and it goes right in."] },
  supplyThanks = { L["Thanks! Enjoy your {goods}."] },
}

local OPTIONAL = {
  quote = true, mine = true, confirm = true, confirmPaid = true, thanks = true, thanksOpen = true, open = true,
  short = true, supplyAdded = true, supplyThanks = true, wrongCity = true, pickup = true,
  pickupComing = true,
}

local ADS_ONE = {
  L["WTS Portal from {where} to {city} - {price}. Whisper me \"inv\" for an instant invite."],
  L["WTS Mage portal from {where} to {city} for {price}. /w me \"inv\", the invite is instant."],
  L["WTS Portal {where} > {city}, {price}. Whisper me \"inv\" and I'll invite you right away."],
}

local ADS_MANY = {
  L["WTS Portals from {where} to {cities} - {price} each. Whisper me the city for an instant invite."],
  L["WTS Mage portals from {where} to {cities}, {price} each. /w me the city, the invite is instant."],
  L["WTS Portals out of {where}: {cities}, {price} each. Whisper me the city and I'll invite you right away."],
}

local GOODS = {
  water = { L["a stack of water"], L["%d stacks of water"] },
  food = { L["a stack of food"], L["%d stacks of food"] },
}

local AD_SUPPLIES = L["Also selling {supplies}, {supplyPrice} a stack."]
local AD_PICKUP = L["Somewhere else? I pick you up from any inn for {pickupPrice}."]
local AD_LIMIT = 255

local ADS_SUPPLIES_ONLY = {
  L["WTS {supplies}, {supplyPrice} a stack. Whisper me and trade me, lower levels too."],
  L["WTS Conjured {supplies}, {supplyPrice} per stack of 20. /w me and trade me."],
}

local repliedAt = {}
local outbox = {}
local pumping = false

local function supplies()
  local water, food = ns.Stock.Offer("water"), ns.Stock.Offer("food")
  if water and food and water.level == food.level then
    return string.format(L["level %d food and water"], water.level)
  end
  if water and food then return string.format(L["level %d food and level %d water"], food.level, water.level) end
  if water then return string.format(L["level %d water"], water.level) end
  if food then return string.format(L["level %d food"], food.level) end
  return L["food and water"]
end

local function goodsPart(order, kind, stacks)
  local entry, best = ns.Conjure.Promise(order, kind)
  if not entry then return stacks == 1 and GOODS[kind][1] or string.format(GOODS[kind][2], stacks) end
  local name = ns.Stock.Short(entry)
  local level = string.format(best and L["level %d, best I can make"] or L["level %d"], entry.level)
  if stacks == 1 then return string.format(L["a stack of %s (%s)"], name, level) end
  return string.format(L["%d stacks of %s (%s)"], stacks, name, level)
end

local function goodsText(order)
  local parts = {}
  for _, kind in ipairs(ns.Conjured.KINDS) do
    local stacks = order[kind]
    if stacks and stacks > 0 then parts[#parts + 1] = goodsPart(order, kind, stacks) end
  end
  return table.concat(parts, L[" and "])
end

local function addSupply(out, customer)
  local own = customer.water or customer.food
  local order = (not own and ns.Supplies:Find(customer.key)) or customer
  local each = ns.db.profile.supplyPrice
  out.goods = goodsText(order)
  out.supplyPrice = ns.Money.Text(each)
  out.supplies = supplies()
  out.supplyTotal = ns.Money.Text(ns.Supplies:Stacks(order) * each)
  return out
end

local function values(customer)
  local price = ns.Customers:Price(customer)
  local portal = customer.dest and ns.PortalByKey(customer.dest)
  local reach = ns.Pickup:Menu(customer)
  return addSupply({
    price = ns.Money.Text(price),
    city = portal and portal.name or "",
    cities = ns.Portals:Cities(reach),
    options = ns.Portals:Choices(reach),
    where = ns.Portals:Where(),
    home = ns.Pickup:HomeName() or ns.Portals:Where(),
    zone = customer.zone or "",
    paid = ns.Money.Text(customer.paid),
    missing = ns.Money.Text(price - customer.paid),
  }, customer)
end

local function custom()
  return ns.db.profile.whisperText
end

function Messages:Default(key)
  return WHISPERS[key] and table.concat(WHISPERS[key], "\n")
end

function Messages:Text(key)
  return custom()[key] or self:Default(key)
end

function Messages:IsCustom(key)
  return custom()[key] ~= nil
end

function Messages:SetText(key, text)
  if not WHISPERS[key] then return end
  text = table.concat(ns.Templates.Lines(text), "\n")
  custom()[key] = (text ~= "" and text ~= self:Default(key)) and text or nil
end

function Messages:Fills(key)
  local names, seen = {}, {}
  for name in string.gmatch(self:Default(key) or "", "{%w+}") do
    if not seen[name] then
      seen[name] = true
      names[#names + 1] = name
    end
  end
  return names
end

function Messages:Preview(key)
  local price = ns.db.profile.price
  local first = ns.Portals:First()
  local sample = {
    dest = first and first.key,
    paid = key == "short" and math.floor(price / 2) or price,
    zone = L["another zone"],
    water = 2,
    pickup = string.find(key, "^pickup") ~= nil,
  }
  local lines = {}
  for i, line in ipairs(ns.Templates.Lines(self:Text(key))) do
    lines[i] = ns.Templates.ChatLine(line, values(sample))
  end
  return lines
end

local function silenced()
  return ns.db.profile.whisperOff
end

function Messages:CanTurnOff(key)
  return OPTIONAL[key] == true
end

function Messages:IsOn(key)
  return not OPTIONAL[key] or not silenced()[key]
end

function Messages:Turn(key, on)
  if OPTIONAL[key] then silenced()[key] = not on or nil end
end

function Messages:Pump()
  if not ns.Session:IsOpen() then outbox = {} end
  local item = outbox[1]
  if not item then
    pumping = false
    return
  end
  local wait = item.due - GetTime()
  if wait > 0 then
    self:ScheduleTimer("Pump", wait)
    return
  end
  table.remove(outbox, 1)
  ns.SendWhisper(item.text, item.to)
  self:ScheduleTimer("Pump", WHISPER_GAP)
end

function Messages:Quiet()
  return ns.db.profile.quiet == true
end

function Messages:Whisper(to, text)
  if not ns.Session:IsOpen() or self:Quiet() then return end
  outbox[#outbox + 1] = { to = to, text = text, due = GetTime() + ns.db.profile.replyDelay }
  if pumping then return end
  pumping = true
  self:Pump()
end

function Messages:Reply(customer, template, window)
  if not ns.Session:IsOpen() or self:Quiet() or not self:IsOn(template) then return end
  local id = customer.key .. ":" .. template
  local now = GetTime()
  if repliedAt[id] and now - repliedAt[id] < (window or DEFAULT_WINDOW) then return end
  repliedAt[id] = now
  local line = ns.Templates.Pick(self:Text(template))
  if line then self:Whisper(customer.name, ns.Templates.ChatLine(line, values(customer))) end
end

local function withPickup(template, filled)
  local longer = template .. " " .. AD_PICKUP
  if #ns.Templates.Fill(longer, filled) <= AD_LIMIT then return longer end
  return template
end

function Messages:Ad(index)
  local profile = ns.db.profile
  local first = ns.Portals:First()
  local filled = {
    price = ns.Money.Text(profile.price),
    city = first and first.name or "",
    cities = ns.Portals:Cities(),
    where = ns.Portals:Where(),
    supplyPrice = ns.Money.Text(profile.supplyPrice),
    supplies = supplies(),
    pickupPrice = ns.Money.Text(profile.pickupPrice),
  }
  local template = profile.adText
  if ns.Templates.IsBlank(template) then
    local count = ns.Portals:Count()
    local lines = count == 0 and ADS_SUPPLIES_ONLY or count == 1 and ADS_ONE or ADS_MANY
    template = lines[index % #lines + 1]
    if count > 0 and profile.supplies and profile.adSupplies then template = template .. " " .. AD_SUPPLIES end
    if count > 0 and profile.adPickup and ns.Pickup:Ready() then template = withPickup(template, filled) end
  end
  return ns.Templates.ChatLine(template, filled)
end
