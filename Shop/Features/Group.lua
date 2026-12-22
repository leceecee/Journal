-- Ported from PortalShop (Features/Group.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

local L = ns.L
local Group = ns.addon:NewModule("Group", "AceEvent-3.0", "AceTimer-3.0")
ns.Group = Group

local Customers = ns.Customers

local TICK_EVERY = 2
local INVITE_GAP = 20
local PARTY_SIZE = 5
local RAID_SIZE = 40
local MARK_SETTLE = 3
local NOTICE_SECONDS = 12
local BUSY_TTL = 120
local BUSY_WAIT_TTL = 300
local PORTAL_TTL = 75

local invitedAt = {}
local pendingKicks = {}
local markedAt = -1000

local function reply(customer, template, window)
  ns.Messages:Reply(customer, template, window)
end

local function queueKick(customer)
  pendingKicks[#pendingKicks + 1] = customer.name
end

local function openInvites(except)
  local count = 0
  for _, customer in ipairs(Customers:All()) do
    if customer ~= except and customer.status == "invited" and not customer.demo then count = count + 1 end
  end
  return count
end

local function groupState(customer)
  local grouped = IsInGroup()
  if grouped and not ns.IsLeader() then return "follower" end
  local size = (grouped and GetNumGroupMembers() or 1) + openInvites(customer)
  if IsInRaid() then return size < RAID_SIZE and "open" or "full" end
  return size < PARTY_SIZE and "open" or "partyFull"
end

local function holdInvite(customer)
  local status = customer.status
  if status == "queued" or (status == "busy" and ns.db.profile.retryBusy) then return end
  local why = ns.Pickup:OnTrip() and L["held: you are on a pickup"] or L["held: a portal is open"]
  ns.Log.Add("invite", customer.name, "", why)
  Customers:SetStatus(customer, "queued")
end

-- Said once, not on every pass of the queue.
local lastNotice, lastNoticeAt = nil, 0
local function notifyOnce(text, kind)
  if text == lastNotice and GetTime() - lastNoticeAt < 60 then return end
  lastNotice, lastNoticeAt = text, GetTime()
  ns.Notify(text, kind)
end

local function noRoom(customer, state)
  Customers:SetStatus(customer, "queued")
  if state == "follower" then
    notifyOnce(L["You are not the group leader, so nobody can be invited."], "bad")
  elseif state == "partyFull" and ns.db.profile.autoRaid and IsInGroup() and ns.GroupIsCustomers() then
    ns.MakeRaid()
  elseif state == "partyFull" then
    notifyOnce(L["Group is full. Make room or turn on raids in Options."], "warn")
  else
    notifyOnce(L["Raid is full. Make room to invite more."], "warn")
  end
end

function Group:MustPayFirst(customer)
  if not ns.db.profile.payFirst or customer.unit or customer.demo then return false end
  return ns.Reports.Count(customer.key) > 0 and not Customers:HasPaid(customer)
end

function Group:AskPayFirst(customer)
  Customers:SetStatus(customer, "payfirst")
  reply(customer, "payFirst", 30)
  local count = ns.Reports.Count(customer.key)
  local text = count == 1 and L["%s was reported by another mage. They pay before the invite."]
    or L["%s was reported by %d mages. They pay before the invite."]
  ns.Notify(string.format(text, customer.name, count), "warn", NOTICE_SECONDS)
end

function Group:Invite(customer, manual)
  if not ns.Session:IsOpen() then return false end
  if not manual and ns.ServiceBusy() then
    Customers:SetStatus(customer, "queued") -- invited once you are out of the dungeon or the fight
    return false
  end
  if not manual and self:MustPayFirst(customer) then
    if customer.status ~= "payfirst" then self:AskPayFirst(customer) end
    return false
  end
  if not manual and Customers:Held(customer) then
    holdInvite(customer)
    return false
  end
  if not manual and journal.ServiceHasRoom and not journal.ServiceHasRoom("portals") then
    Customers:SetStatus(customer, "queued") -- as many customers as you take at a time: invited when one leaves
    return false
  end
  local state = groupState(customer)
  if state ~= "open" then
    noRoom(customer, state)
    return false
  end
  local now = GetTime()
  if invitedAt[customer.key] and now - invitedAt[customer.key] < INVITE_GAP then return false end
  invitedAt[customer.key] = now
  Customers:SetStatus(customer, "invited")
  ns.Invite(customer.name)
  ns.Sync:Claim(customer.key, customer.pickup)
  return true
end

function Group:NeedsMark()
  local profile = ns.db.profile
  if not ns.Session:IsOpen() or not profile.markSelf or ns.Demo:Active() or not IsInGroup() then return false end
  if GetTime() - markedAt < MARK_SETTLE then return false end
  if not ns.CanMark() then return false end
  local current, readable = ns.RaidMark("player")
  return readable and current ~= profile.markIcon
end

function Group:MarkSent()
  markedAt = GetTime()
  self:ScheduleTimer(ns.Changed, MARK_SETTLE)
end

function Group:Thank(customer)
  if customer.status == "paid" and ns.Portals:IsOpen(customer.dest) then
    Customers:SetStatus(customer, "ported")
    reply(customer, "thanksOpen", 60)
  else
    reply(customer, "thanks", 60)
  end
  ns.Changed()
end

function Group:Busy(customer)
  if customer.source == "channel" and not customer.replied then
    Customers:Drop(customer, L["already in another group, dropped"])
    return
  end
  Customers:SetStatus(customer, "busy")
  customer.busySince = customer.busySince or GetTime()
  if ns.db.profile.retryBusy then
    reply(customer, "busy", BUSY_TTL)
  else
    invitedAt[customer.key] = nil
    reply(customer, "busyAsk", BUSY_WAIT_TTL)
  end
end

function Group:Engage(customer)
  if customer.unit then return end
  if not ns.Session:IsOpen() then
    ns.Notify(L["Shop is closed. Open it to whisper and invite."], "warn")
    return
  end
  if not ns.Portals:CanPort() then
    ns.Notify(L["No Rune of Portals left."], "bad")
    return
  end
  reply(customer, customer.dest and "quote" or "ask", 30)
  self:Invite(customer, true)
  ns.Changed()
end

function Group:Block(name, reason, city, later)
  local key = ns.Key(name)
  ns.db.global.blocked[key] = name
  ns.Reports.Note(key, reason, city)
  local customer = Customers:Find(key)
  if customer then
    if customer.unit then queueKick(customer) end
    Customers:Drop(customer)
    if not later then self:FlushKicks(true) end
  end
  local order = ns.Supplies:Find(key)
  if order then ns.Supplies:Drop(order) end
  ns.Changed()
end

function Group:Unblock(name)
  local key = ns.Key(name)
  ns.db.global.blocked[key] = nil
  ns.Reports.Forget(key)
end

function Group:IsBlocked(key)
  return ns.db.global.blocked[key] ~= nil
end

local function roster()
  local present = {}
  for _, unit in ipairs(ns.GroupUnits()) do
    local name = ns.UnitFullName(unit)
    if name then present[ns.Key(name)] = unit end
  end
  return present
end

function Group:Has(key)
  return roster()[key] ~= nil
end

function Group:FlushKicks(forced)
  if #pendingKicks == 0 or not (ns.Session:IsOpen() or forced) then return end
  local waiting = pendingKicks
  pendingKicks = {}
  if not ns.IsLeader() then return end
  local present = roster()
  for _, name in ipairs(waiting) do
    if present[ns.Key(name)] then ns.Uninvite(name) end
  end
end

function Group:PendingKicks()
  return #pendingKicks
end

local function complete(customer, kick)
  ns.Session:RecordSale(customer)
  if kick and customer.unit and ns.db.profile.autoKick then queueKick(customer) end
  Customers:Drop(customer, L["done"])
end

local function sameCity(unit, mine, theirs, zone)
  if mine == theirs or ns.CanSee(unit) then return true end
  local here = ns.PortalByKey(ns.Portals:Here())
  return here ~= nil and here.around ~= nil and here.around == zone
end

local function wrongCity(customer)
  if customer.zoneChecked or not customer.unit or customer.paid > 0 or ns.Pickup:OnTrip() then return false end
  local mine = ns.CityOf("player")
  local theirs, name = ns.CityOf(customer.unit)
  if not mine or not theirs then return false end
  customer.zoneChecked = true
  local told = customer.pickup
  if sameCity(customer.unit, mine, theirs, name) then
    if told then
      customer.pickup, customer.zone, customer.origin = nil, nil, nil
      ns.Log.Add("group", customer.name, "", L["in your city after all, no pickup"])
    end
    return false
  end
  customer.zone = customer.zone or name or L["another zone"]
  if told or ns.db.profile.pickUp then
    customer.pickup = true
    if not told then reply(customer, "pickup", 60) end
    local text = string.format(L["%s is in %s. Pick them up first."], customer.name, customer.zone)
    ns.Notify(text, "info", NOTICE_SECONDS)
    return false
  end
  reply(customer, "wrongCity", 60)
  if ns.db.profile.autoKick then queueKick(customer) end
  ns.Notify(string.format(L["%s is in %s, not in your city."], customer.name, customer.zone), "warn", NOTICE_SECONDS)
  Customers:Drop(customer, L["in another zone, removed"])
  return true
end

local function settle(customer, present)
  local status = customer.status
  customer.unit = present[customer.key]
  if customer.unit then
    customer.busySince = nil
    local waiting = not ns.Flow.Is(status, "grouped")
    local paid = Customers:HasPaid(customer)
    if not wrongCity(customer) and (waiting or (status == "joined" and paid)) then
      Customers:SetStatus(customer, paid and "paid" or "joined")
    end
  elseif status == "ported" then
    complete(customer, false)
  elseif status == "joined" or status == "paid" then
    Customers:SetStatus(customer, customer.paid > 0 and "left" or "unpaid")
  end
end

function Group:UpdateRoster()
  if ns.Demo:Active() then return end
  local present = roster()
  local queue = Customers:All()
  for i = #queue, 1, -1 do settle(queue[i], present) end
  ns.Changed()
end

local function pumpQueue()
  if not ns.Session:IsOpen() then return end
  for _, customer in ipairs(Customers:All()) do
    if customer.status == "queued" and not Group:Invite(customer) and customer.status == "queued" then return end
  end
end

local function age(customer, now)
  local status, since = customer.status, now - customer.since
  if status == "busy" then
    local retry = ns.db.profile.retryBusy
    if now - (customer.busySince or customer.since) > (retry and BUSY_TTL or BUSY_WAIT_TTL) then
      Customers:Drop(customer, L["still in another group, dropped"])
      return true
    end
    if retry then Group:Invite(customer) end
  elseif ns.Flow.Expires(status) and since > ns.Flow.Expires(status) then
    Customers:Drop(customer, L["no answer, dropped"])
    return true
  elseif status == "ported" and (since > PORTAL_TTL or (customer.unit and ns.IsGone(customer.unit))) then
    complete(customer, true)
    return true
  elseif status == "joined" then
    return wrongCity(customer)
  end
  return false
end

function Group:Tick()
  local queue = Customers:All()
  if #queue == 0 or ns.Demo:Active() then return end
  local now = GetTime()
  for i = #queue, 1, -1 do
    if age(queue[i], now) then ns.Changed() end
  end
  ns.Leads:SendWaiting()
  pumpQueue()
end

function Group:OnPortalOpened(_, key)
  for _, customer in ipairs(Customers:All()) do
    if customer.status == "paid" and customer.dest == key then
      Customers:SetStatus(customer, "ported")
      reply(customer, "open", 60)
    end
  end
end

function Group:OnOpenChanged(_, open)
  if not open then pendingKicks = {} end
end

function Group:GROUP_ROSTER_UPDATE()
  self:UpdateRoster()
  pumpQueue()
end

function Group:OnEnable()
  self:RegisterEvent("GROUP_ROSTER_UPDATE")
  self:RegisterEvent("RAID_TARGET_UPDATE", ns.Changed)
  self:RegisterMessage(ns.PORTAL_OPENED, "OnPortalOpened")
  self:RegisterMessage(ns.OPEN_CHANGED, "OnOpenChanged")
  self:RegisterMessage(ns.INPUT, function() self:FlushKicks() end)
  self:ScheduleRepeatingTimer("Tick", TICK_EVERY)
end
