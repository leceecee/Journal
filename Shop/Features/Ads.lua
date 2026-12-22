-- Ported from PortalShop (Features/Ads.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

local L = ns.L
local Ads = ns.addon:NewModule("Ads", "AceEvent-3.0")
ns.Ads = Ads

Ads.GAP_MIN = 30
Ads.GAP_DEFAULT = 60
Ads.lastPostedAt = -1000

local RETRY = 10

local posted = 0
local triedAt = -1000

function Ads:LastPostedAt()
  return self.lastPostedAt
end

function Ads:Text()
  return ns.Messages:Ad(posted)
end

function Ads:Gap()
  return math.max(self.GAP_MIN, tonumber(ns.db.profile.adEvery) or self.GAP_DEFAULT)
end

function Ads:ReadyIn()
  return math.max(0, math.ceil(self:Gap() - (GetTime() - self.lastPostedAt)))
end

function Ads:AutoArmed()
  return ns.Session:IsOpen() and ns.db.profile.autoAd == true and self:ReadyIn() == 0 and not ns.Portals:Paused()
    and not ns.Pickup:OnTrip()
end

local function channelKey(name)
  return string.lower(ns.Templates.ChannelBase(name))
end

local function usualChoice(key)
  local profile = ns.db.profile
  if string.find(key, "service", 1, true) then return profile.adServices == true end
  if string.find(key, "^trade") then return profile.adTrade == true end
  if string.find(key, "^general") then return profile.adGeneral == true end
  return false
end

function Ads:ChannelOn(name)
  local key = channelKey(name)
  local chosen = ns.db.profile.adChannels[key]
  if chosen == nil then return usualChoice(key) end
  return chosen == true
end

function Ads:SetChannel(name, on)
  ns.db.profile.adChannels[channelKey(name)] = on == true
end

function Ads:Channels()
  local list = { GetChannelList() }
  local channels = {}
  for i = 1, #list, 3 do
    local id, name, disabled = ns.Number(list[i]), ns.Text(list[i + 1]), list[i + 2]
    if id and name and not ns.Sync:Owns(name) then
      channels[#channels + 1] = {
        id = id,
        name = name,
        on = self:ChannelOn(name),
        here = disabled ~= true and ns.InChannel(id),
      }
    end
  end
  return channels
end

local function post(text)
  local sent = 0
  for _, channel in ipairs(Ads:Channels()) do
    if channel.on and channel.here and ns.SendChannel(text, channel.id) then sent = sent + 1 end
  end
  if ns.db.profile.adYell and ns.Yell(text) then sent = sent + 1 end
  return sent
end

local function refuse(quiet, text, tone)
  if not quiet then ns.Notify(text, tone) end
  return false
end

function Ads:Advertise(quiet)
  if self:ReadyIn() > 0 then return false end
  if ns.Portals:Paused() then return refuse(quiet, L["A portal is open. Ads wait until it closes."], "warn") end
  if ns.Pickup:OnTrip() then return refuse(quiet, L["You are on a pickup. Ads wait until you are back."], "warn") end
  local can, why = ns.Session:CanOpen()
  if not can then return refuse(quiet, why, "bad") end
  if post(self:Text()) == 0 then
    return refuse(quiet, L["No channel to advertise in. Trade is only joined inside a city."], "bad")
  end
  self.lastPostedAt = GetTime()
  posted = posted + 1
  if not ns.Session:IsOpen() then ns.Session:SetOpen(true) end
  ns.Changed()
  return true
end

function Ads:OnInput()
  if not self:AutoArmed() then return end
  local now = GetTime()
  if now - triedAt < RETRY then return end
  triedAt = now
  self:Advertise(true)
end

function Ads:OnEnable()
  self:RegisterMessage(ns.INPUT, "OnInput")
end
