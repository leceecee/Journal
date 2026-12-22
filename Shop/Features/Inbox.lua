-- Ported from PortalShop (Features/Inbox.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

local Inbox = ns.addon:NewModule("Inbox", "AceEvent-3.0")
ns.Inbox = Inbox

local REPEAT_SECONDS = 3
local REPEAT_KEEP = 200
local ZONE_CHANNEL_ARG = 5
local CHANNEL_NAME_ARG = 7
local GUID_ARG = 10
local GENERAL_CHANNEL = 1

local recent, remembered = {}, 0

local function channelSource(...)
  local id = ns.Number((select(ZONE_CHANNEL_ARG, ...)))
  local name = string.lower(ns.Text((select(CHANNEL_NAME_ARG, ...))) or "")
  if id == GENERAL_CHANNEL or string.find(name, "^general") then return "general" end
  if string.find(name, "^trade") then return "trade" end
  return "channel"
end

local function forget(now)
  for id, at in pairs(recent) do
    if now - at >= REPEAT_SECONDS then recent[id] = nil end
  end
  remembered = 0
  for _ in pairs(recent) do remembered = remembered + 1 end
end

local function repeated(msg)
  local id, now = msg.key .. "\n" .. msg.text, GetTime()
  local last = recent[id]
  if not last then remembered = remembered + 1 end
  recent[id] = now
  if remembered > REPEAT_KEEP then forget(now) end
  return last ~= nil and now - last < REPEAT_SECONDS
end

function Inbox.Read(source, message, sender, ...)
  if not ns.Session:IsOpen() then return nil end
  message, sender = ns.Text(message), ns.Text(sender)
  if not message or not sender then return nil end
  local key = ns.Key(sender)
  if key == ns.playerKey or ns.Group:IsBlocked(key) then return nil end
  local guid = select(GUID_ARG, ...)
  if ns.IsSecret(guid) then guid = nil end
  return { source = source, text = message, sender = sender, key = key, guid = guid, class = ns.ClassOf(guid) }
end

local function public(msg)
  if not msg or repeated(msg) then return end
  local source = msg.source
  msg.nearby = source == "say" or source == "yell" or source == "general" or ns.IsNearby(msg.guid)
  ns.Leads:OnPublic(msg)
end

function Inbox:CHAT_MSG_WHISPER(_, ...)
  local msg = Inbox.Read("whisper", ...)
  if msg then ns.Chat:OnWhisper(msg) end
end

function Inbox:CHAT_MSG_CHANNEL(_, ...)
  if ns.Sync:FromOwnChannel(...) then return end
  public(Inbox.Read(channelSource(select(3, ...)), ...))
end

function Inbox:CHAT_MSG_SAY(_, ...)
  public(Inbox.Read("say", ...))
end

function Inbox:CHAT_MSG_YELL(_, ...)
  public(Inbox.Read("yell", ...))
end

function Inbox:OnGroupChat(_, ...)
  local msg = Inbox.Read("group", ...)
  if msg then ns.Chat:OnGroup(msg) end
end

function Inbox:OnEnable()
  self:RegisterEvent("CHAT_MSG_WHISPER")
  self:RegisterEvent("CHAT_MSG_CHANNEL")
  self:RegisterEvent("CHAT_MSG_SAY")
  self:RegisterEvent("CHAT_MSG_YELL")
  self:RegisterEvent("CHAT_MSG_PARTY", "OnGroupChat")
  self:RegisterEvent("CHAT_MSG_PARTY_LEADER", "OnGroupChat")
  self:RegisterEvent("CHAT_MSG_RAID", "OnGroupChat")
  self:RegisterEvent("CHAT_MSG_RAID_LEADER", "OnGroupChat")
end
