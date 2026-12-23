-- Ported from PortalShop (Features/Portals.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

local L = ns.L
local Portals = ns.addon:NewModule("Portals", "AceEvent-3.0", "AceTimer-3.0")
ns.Portals = Portals

local PORTAL_OPEN = 60
local RUNE_CHECK_DELAY = 1
local RUNE_NOTICE_SECONDS = 20

local offered, offeredByKey = {}, {}
local known, knownByKey = {}, {}
local here
local runesAtStart
local castAt = {}

local function standingIn(portal)
  local zone = ns.Zone()
  if not zone then return false end
  return string.find(string.lower(zone), string.lower(portal.name), 1, true) ~= nil
end

function Portals:Refresh()
  local list, map, all, allByKey = {}, {}, {}, {}
  here = nil
  for _, portal in ipairs(ns.PORTALS) do
    if standingIn(portal) then here = portal.key end
  end
  for _, portal in ipairs(ns.PORTALS) do
    if not allByKey[portal.key] and ns.SpellKnown(portal.spell) then
      portal.spellName = ns.SpellName(portal.spell) or string.format(L["Portal: %s"], portal.name)
      all[#all + 1] = portal
      allByKey[portal.key] = portal
      if portal.key ~= here and journal.IsServiceOn and journal.IsServiceOn("portals") then -- Journal: only while Portals is on
        list[#list + 1] = portal
        map[portal.key] = portal
      end
    end
  end
  offered, offeredByKey, known, knownByKey = list, map, all, allByKey
end

function Portals:Offered()
  return offered
end

function Portals:Count()
  return #offered
end

function Portals:Any()
  return #offered > 0
end

function Portals:Get(key)
  return key and offeredByKey[key] or nil
end

function Portals:First()
  return offered[1]
end

function Portals:Only()
  return #offered == 1 and offered[1] or nil
end

function Portals:Here()
  return here
end

function Portals:Known(key)
  return key and knownByKey[key] or nil
end

function Portals:Reach(from)
  local list = {}
  for _, portal in ipairs(known) do
    if portal.key ~= from then list[#list + 1] = portal end
  end
  return list
end

function Portals:Where()
  return ns.Zone() or L["here"]
end

local function names(portals)
  local list = {}
  for _, portal in ipairs(portals or offered) do list[#list + 1] = portal.name end
  return list
end

function Portals:Cities(portals)
  return table.concat(names(portals), ", ")
end

function Portals:Choices(portals)
  return ns.Templates.List(names(portals), L[" or "])
end

function Portals:IsOpen(dest)
  return dest ~= nil and castAt[dest] ~= nil and GetTime() - castAt[dest] < PORTAL_OPEN
end

function Portals:AnyOpen()
  for dest in pairs(castAt) do
    if self:IsOpen(dest) then return true end
  end
  return false
end

function Portals:Paused()
  return ns.db.profile.holdWhileOpen == true and self:AnyOpen()
end

function Portals:RunesFree()
  if ns.db.profile.runesFree then return true end
  local first = offered[1]
  return first ~= nil and ns.SpellReady(first.spell)
end

function Portals:CanPort()
  return ns.RuneCount() > 0 or self:RunesFree()
end

local function learnRunes(runes)
  local before, profile = runesAtStart, ns.db.profile
  runesAtStart = nil
  if not before then return end
  local free = runes >= before
  if free == profile.runesFree then return end
  profile.runesFree = free
  local text = free and L["That portal cost no rune, so rune warnings are off now."]
    or L["That portal cost a rune, so rune warnings are back on."]
  ns.Notify(text, "info", RUNE_NOTICE_SECONDS)
end

local function warnRunes()
  local runes = ns.RuneCount()
  learnRunes(runes)
  local profile = ns.db.profile
  if not profile.runesFree and runes < profile.runeWarn and not (runes == 0 and Portals:RunesFree()) then
    ns.Notify(runes == 1 and L["Only 1 Rune of Portals left."] or string.format(L["Only %d Runes of Portals left."], runes), "bad", RUNE_NOTICE_SECONDS)
  end
  ns.Changed()
end

function Portals:UNIT_SPELLCAST_START(_, unit, _, spell)
  if ns.IsSecret(unit) or unit ~= "player" or ns.IsSecret(spell) then return end
  if ns.PortalBySpell(spell) then runesAtStart = ns.RuneCount() end
end

function Portals:UNIT_SPELLCAST_SUCCEEDED(_, unit, _, spell)
  if ns.IsSecret(unit) or unit ~= "player" or ns.IsSecret(spell) then return end
  local portal = ns.PortalBySpell(spell)
  if not portal then return end
  castAt[portal.key] = GetTime()
  if ns.db.profile.holdWhileOpen then
    ns.Log.Add("portal", L["you"], portal.name, L["open, new invites wait 60 s"])
  end
  ns.addon:SendMessage(ns.PORTAL_OPENED, portal.key)
  self:ScheduleTimer(warnRunes, RUNE_CHECK_DELAY)
  self:ScheduleTimer(ns.Changed, PORTAL_OPEN + 0.1)
  ns.Changed()
end

function Portals:OnPortalsChanged()
  self:Refresh()
  ns.addon:SendMessage(ns.PORTALS_CHANGED)
  ns.Changed()
end

function Portals:OnEnable()
  self:Refresh()
  self:RegisterEvent("UNIT_SPELLCAST_START")
  self:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
  self:RegisterEvent("SPELLS_CHANGED", "OnPortalsChanged")
  self:RegisterEvent("ZONE_CHANGED_NEW_AREA", "OnPortalsChanged")
  self:RegisterEvent("PLAYER_ENTERING_WORLD", "OnPortalsChanged")
  self:RegisterEvent("BAG_UPDATE_DELAYED", ns.Changed)
end
