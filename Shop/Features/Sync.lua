-- Ported from PortalShop (Features/Sync.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

local L = ns.L
local Version = ns.Version

local Sync = ns.addon:NewModule("Sync", "AceEvent-3.0", "AceTimer-3.0", "AceComm-3.0", "AceSerializer-3.0")
ns.Sync = Sync

local PREFIX = "PortalShop"
local PROTOCOL = 1
local SESSION = string.format("%08x", math.random(0, 0x7fffffff))
local CLAIM_TTL = 120
local CLAIM_RESEND = 30
local CLAIM_LIMIT = 10
local CLAIM_WINDOW = 60
local KEY_MAX = 64
local PEER_TTL = 600
local HEARTBEAT = 300
local HELLO_GAP = 10
local JOIN_DELAY = 2
local SETTLE_DELAY = 15
local JITTER = 1.5
local SUPPLY_PREFIX = "supply:"
local CATCH_UP_GAP = 3600
local REPORT_LIMIT = 5
local REPORT_WINDOW = 60
local CHANNEL_NAME_ARG = 4
local CHANNEL_BASE_ARG = 9
local JOIN_NOTICES = { YOU_JOINED = true, YOU_CHANGED = true }
local ROUTINE_NOTICES = { YOU_JOINED = true, YOU_CHANGED = true, YOU_LEFT = true }
local HIDDEN_EVENTS = {
  "CHAT_MSG_CHANNEL", "CHAT_MSG_CHANNEL_NOTICE", "CHAT_MSG_CHANNEL_NOTICE_USER",
  "CHAT_MSG_CHANNEL_JOIN", "CHAT_MSG_CHANNEL_LEAVE",
}

local claims = {}
local sentClaims = {}
local claimCounts = {}
local peers = {}
local answered = {}
local wanted = false
local heartbeat
local greeted = false
local helloAt = -HELLO_GAP
local helloCity
local announced = true -- Journal is not updated from CurseForge: no notices of newer PortalShops
local caughtUp = {}
local reportCounts = {}

local function active()
  return ns.db.profile.sync == true
end

local PICKUP_CLAIM = "*pickup"

local function city()
  return ns.Portals:Here()
end

function Sync:Owns(channel)
  if type(channel) ~= "string" then return false end
  local name = string.gsub(string.lower(channel), "^%d+%.%s*", "")
  return name == string.lower(ns.SYNC_CHANNEL)
end

function Sync:FromOwnChannel(...)
  return self:Owns(ns.Text((select(CHANNEL_BASE_ARG, ...)))) or self:Owns(ns.Text((select(CHANNEL_NAME_ARG, ...))))
end

local function send(distribution, target, priority, kind, ...)
  if ns.Rehearse(("word to other mages (%s)"):format(tostring(kind))) then return end
  Sync:SendCommMessage(PREFIX, Sync:Serialize(kind, PROTOCOL, SESSION, ...), distribution, target, priority)
end

local function channelId()
  return wanted and ns.ChannelId(ns.SYNC_CHANNEL) or nil
end

local function hello(distribution, target, open, priority)
  send(distribution, target, priority or "NORMAL", "hello", ns.AddonVersion(), city(), open == true)
end

local function helloChannel(open)
  local id = channelId()
  if not id then return end
  if open == nil then open = ns.Session:IsOpen() end
  greeted, helloAt, helloCity = true, GetTime(), city()
  hello("CHANNEL", id, open, open and "NORMAL" or "ALERT")
end

local function sweep()
  local now = GetTime()
  for key, claim in pairs(claims) do
    if now - claim.at > CLAIM_TTL then claims[key] = nil end
  end
  for key, at in pairs(sentClaims) do
    if now - at > CLAIM_TTL then sentClaims[key] = nil end
  end
  for key, count in pairs(claimCounts) do
    if now - count.since > CLAIM_WINDOW then claimCounts[key] = nil end
  end
  for key, peer in pairs(peers) do
    if now - peer.at > PEER_TTL then peers[key] = nil end
  end
end

local function beat()
  sweep()
  helloChannel()
end

local function join()
  if wanted then return end
  wanted = true
  if not channelId() and not ns.JoinHiddenChannel(ns.SYNC_CHANNEL) then
    wanted = false
    return
  end
  Sync:ScheduleTimer(helloChannel, JOIN_DELAY)
  heartbeat = Sync:ScheduleRepeatingTimer(beat, HEARTBEAT)
end

local function leave()
  if wanted then helloChannel(false) end
  wanted, greeted = false, false
  if heartbeat then Sync:CancelTimer(heartbeat) end
  heartbeat = nil
  wipe(peers)
  if ns.ChannelId(ns.SYNC_CHANNEL) then ns.LeaveChannel(ns.SYNC_CHANNEL) end
end

function Sync:Apply()
  if active() and ns.Session:IsOpen() then join() else leave() end
end

local function noteVersion(theirs)
  local mine = ns.AddonVersion()
  if announced or not Version.Newer(theirs, mine) then return end
  announced = true
  local text = L["PortalShop %s is out, you have %s. Get it from CurseForge."]
  ns.Print(string.format(text, Version.Label(theirs), Version.Label(mine)))
end

local function openHere(peer, where)
  return peer ~= nil and peer.open and where ~= nil and peer.city == where
end

local function answerGreeting(sender, key, version)
  if answered[key] or not Version.Newer(ns.AddonVersion(), version) then return end
  answered[key] = true
  hello("WHISPER", sender, ns.Session:IsOpen())
end

local function catchUp(sender, key)
  if not ns.Reports.Sharing() then return end
  local now = GetTime()
  if caughtUp[key] and now - caughtUp[key] < CATCH_UP_GAP then return end
  local list = ns.Reports.Shared()
  if #list == 0 then return end
  caughtUp[key] = now
  send("WHISPER", sender, "BULK", "reports", list)
end

local function onHello(sender, key, distribution, version, where, open)
  noteVersion(version)
  catchUp(sender, key)
  if distribution ~= "CHANNEL" then
    answerGreeting(sender, key, version)
    return
  end
  if type(where) ~= "string" then where = nil end
  local fresh = open == true and where == city() and not openHere(peers[key], where)
  peers[key] = { name = sender, city = where, open = open == true, at = GetTime() }
  if fresh and GetTime() - helloAt > HELLO_GAP then helloChannel() end
end

local function withinLimit(key)
  local now = GetTime()
  local count = claimCounts[key]
  if not count or now - count.since > CLAIM_WINDOW then
    count = { since = now, claims = 0 }
    claimCounts[key] = count
  end
  count.claims = count.claims + 1
  return count.claims <= CLAIM_LIMIT
end

local function dropTakenLead(customerKey)
  local customer = ns.Customers:Find(customerKey)
  if not customer or customer.offered or customer.paid > 0 then return end
  if customer.source == "channel" and customer.status == "lead" then
    ns.Customers:Drop(customer, L["another PortalShop mage has them"])
    ns.Changed()
  end
end

local function dropTakenOrder(customerKey)
  local key = string.match(customerKey, "^" .. SUPPLY_PREFIX .. "(.+)$")
  local order = key and ns.Supplies:Find(key)
  if order and order.source == "channel" and not order.offered then ns.Supplies:Remove(order) end
end

local function onClaim(sender, key, customerKey, where)
  if type(customerKey) ~= "string" or #customerKey > KEY_MAX then return end
  local peer = peers[key]
  local anywhere = where == PICKUP_CLAIM and peer ~= nil and peer.open
  if not anywhere and (where ~= city() or not openHere(peer, where)) then return end
  if not withinLimit(key) then return end
  peer.at = GetTime()
  claims[customerKey] = { name = sender, at = GetTime() }
  dropTakenLead(customerKey)
  dropTakenOrder(customerKey)
end

local function reportsAllowed(key)
  if not ns.Reports.Sharing() then return false end
  local now = GetTime()
  local count = reportCounts[key]
  if not count or now - count.since > REPORT_WINDOW then
    count = { since = now, messages = 0 }
    reportCounts[key] = count
  end
  count.messages = count.messages + 1
  return count.messages <= REPORT_LIMIT
end

local function onReports(sender, key, kind, list)
  if not reportsAllowed(key) then return end
  if kind == "reports" then
    ns.Reports:Receive(key, sender, list)
  else
    ns.Reports:Withdraw(key, list)
  end
end

function Sync:OnCommReceived(_, text, distribution, sender)
  sender = ns.Text(sender)
  if not sender or type(text) ~= "string" then return end
  local ok, kind, protocol, session, a, b, c = self:Deserialize(text)
  if not ok or type(protocol) ~= "number" or type(session) ~= "string" or session == SESSION then return end
  if distribution == "CHANNEL" and not wanted then return end
  local key = ns.Key(sender)
  if key == ns.playerKey then return end
  if kind == "hello" then
    onHello(sender, key, distribution, a, b, c)
  elseif kind == "claim" and protocol == PROTOCOL then
    onClaim(sender, key, a, b)
  elseif kind == "reports" or kind == "unreport" then
    onReports(sender, key, kind, a)
  end
end

local function broadcast(kind, list)
  if not ns.Reports.Sharing() then return false end
  local sent, id = false, channelId()
  if id then
    send("CHANNEL", id, "BULK", kind, list)
    sent = true
  end
  if ns.InGuild() then
    send("GUILD", nil, "BULK", kind, list)
    sent = true
  end
  return sent
end

function Sync:SendReports(list)
  return broadcast("reports", list)
end

function Sync:WithdrawReports(keys)
  return broadcast("unreport", keys)
end

function Sync.SupplyKey(customerKey)
  return SUPPLY_PREFIX .. customerKey
end

function Sync:ClaimedBy(customerKey)
  local claim = claims[customerKey]
  if not claim or not wanted then return nil end
  if GetTime() - claim.at > CLAIM_TTL then
    claims[customerKey] = nil
    return nil
  end
  return claim.name
end

function Sync:Claim(customerKey, pickup)
  local id, here = channelId(), pickup and PICKUP_CLAIM or city()
  if not id or not here then return end
  local now = GetTime()
  if sentClaims[customerKey] and now - sentClaims[customerKey] < CLAIM_RESEND then return end
  sentClaims[customerKey] = now
  send("CHANNEL", id, "ALERT", "claim", customerKey, here)
end

function Sync:PeersHere()
  local here = city()
  if not here or not wanted then return 0 end
  local now, count = GetTime(), 0
  for _, peer in pairs(peers) do
    if now - peer.at <= PEER_TTL and openHere(peer, here) then count = count + 1 end
  end
  return count
end

function Sync:Jitter()
  if self:PeersHere() == 0 then return 0 end
  return math.random() * JITTER
end

function Sync:OnPortalsChanged()
  if greeted and city() ~= helloCity then helloChannel() end
end

function Sync:CHAT_MSG_CHANNEL_NOTICE(_, ...)
  if wanted and JOIN_NOTICES[(...)] and self:FromOwnChannel(...) then ns.HideChannel(ns.SYNC_CHANNEL) end
end

function Sync:Settle()
  self:Apply()
  if active() and ns.InGuild() then hello("GUILD", nil, ns.Session:IsOpen()) end
end

local function hideOwnChannel(_, event, ...)
  if event == "CHAT_MSG_CHANNEL_NOTICE" and not ROUTINE_NOTICES[(...)] then return false end
  return Sync:FromOwnChannel(...)
end

function Sync:OnEnable()
  self:RegisterComm(PREFIX)
  self:RegisterEvent("CHAT_MSG_CHANNEL_NOTICE")
  self:RegisterMessage(ns.OPEN_CHANGED, "Apply")
  self:RegisterMessage(ns.PORTALS_CHANGED, "OnPortalsChanged")
  for _, event in ipairs(HIDDEN_EVENTS) do ns.AddChatFilter(event, hideOwnChannel) end
  self:ScheduleTimer("Settle", SETTLE_DELAY)
end
