-- Ported from PortalShop (Features/Dispense.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

local L = ns.L
local Dispense = ns.addon:NewModule("Dispense", "AceEvent-3.0", "AceTimer-3.0")
ns.Dispense = Dispense

local START_DELAY = 0.5
local STEP = 0.3
local MAX_STEPS = 12
local NOTICE_SECONDS = 20

local run

local function readSlots()
  local given, free = { water = 0, food = 0 }, nil
  for slot = 1, ns.TRADE_SLOTS do
    local item, count = ns.TradeItem(slot)
    local placed = run.placed[slot]
    if not item and placed then item, count = placed.item, placed.count end
    local kind = ns.Conjured.KindOf(item)
    if kind then given[kind] = given[kind] + count end
    if not item and not free then free = slot end
  end
  return given, free
end

local function stackFor(entry)
  local best
  for _, stack in ipairs(ns.BagStacks(entry.item)) do
    if not stack.locked and not run.used[stack.bag .. ":" .. stack.slot] then
      if not best or stack.count > best.count then best = stack end
    end
  end
  return best
end

local function pick(kind, level, floor)
  local found
  local entry = ns.Conjured.Best(kind, level, function(candidate)
    found = candidate.level >= floor and stackFor(candidate) or nil
    return found ~= nil
  end)
  return entry, found
end

local function place(entry, stack, slot)
  if not ns.PutInTrade(stack.bag, stack.slot, slot, entry.item) then return "busy" end
  run.used[stack.bag .. ":" .. stack.slot] = true
  run.placed[slot] = { item = entry.item, count = stack.count }
  return "placed"
end

local function putOne(order)
  local given, free = readSlots()
  local missing
  for _, kind in ipairs(ns.Conjured.KINDS) do
    if given[kind] < ns.Conjured.Items(order[kind]) then
      if not free then return "full" end
      local level = ns.Conjure.LevelOf(order, kind)
      local entry, stack = pick(kind, level, ns.Supplies.Floor(kind, level))
      if entry then return place(entry, stack, free) end
      missing = missing or kind
    end
  end
  return missing and "missing" or "done", missing
end

local function fits(entry, order)
  local level = ns.Conjure.LevelOf(order, entry.kind)
  return entry.level <= level and entry.level >= ns.Supplies.Floor(entry.kind, level)
end

local function surplus(order)
  local kept = { water = 0, food = 0 }
  for slot = 1, ns.TRADE_SLOTS do
    local item, count = ns.TradeItem(slot)
    local entry = ns.Conjured.ByItem(item)
    if entry then
      if not fits(entry, order) or kept[entry.kind] >= ns.Conjured.Items(order[entry.kind]) then
        return slot
      end
      kept[entry.kind] = kept[entry.kind] + count
    end
  end
  return nil
end

local function warnMissing(trade, order, kind)
  local entry = ns.Stock.Wanted(kind, ns.Conjure.LevelOf(order, kind))
  if not entry or run.warned then return end
  run.warned = true
  local who = trade.level and string.format(L["%s (%d)"], trade.name, trade.level) or trade.name
  local text = L["%s needs %s. Click it at the top of the window to conjure it."]
  ns.Notify(string.format(text, who, ns.Stock.Name(entry)), "warn", NOTICE_SECONDS)
  ns.PlayAlert()
end

local function partner()
  local trade = ns.Trade:Current()
  local order = trade and trade.name and ns.Supplies:Find(ns.Key(trade.name))
  return trade, order
end

function Dispense:Stop()
  if run and run.timer then self:CancelTimer(run.timer) end
  run = nil
end

function Dispense:Next(delay)
  run.timer = self:ScheduleTimer("Step", delay)
end

function Dispense:Step()
  if not run then return end
  run.timer = nil
  local trade, order = partner()
  if not order or run.steps >= MAX_STEPS then return self:Stop() end
  run.steps = run.steps + 1
  if InCombatLockdown() then return self:Next(STEP) end
  local wrong = surplus(order)
  if wrong then
    run.placed[wrong] = nil
    ns.TakeFromTrade(wrong)
    return self:Next(STEP)
  end
  local result, missing = putOne(order)
  if result == "placed" or result == "busy" then return self:Next(STEP) end
  if result == "missing" then
    run.waiting = true
    warnMissing(trade, order, missing)
    return
  end
  self:Stop()
end

function Dispense:Begin(delay)
  self:Stop()
  if not ns.Supplies:On() or not ns.db.profile.supplyFill then return end
  run = { steps = 0, used = {}, placed = {} }
  self:Next(delay)
end

function Dispense:TRADE_SHOW()
  self:Begin(START_DELAY)
end

function Dispense:OrderChanged(order)
  local trade, current = partner()
  if trade and current == order then self:Begin(STEP) end
end

function Dispense:BAG_UPDATE_DELAYED()
  if not run or not run.waiting or run.timer then return end
  run.waiting = false
  self:Next(STEP)
end

function Dispense:OnEnable()
  self:RegisterEvent("TRADE_SHOW")
  self:RegisterEvent("BAG_UPDATE_DELAYED")
  self:RegisterEvent("TRADE_CLOSED", "Stop")
  self:RegisterEvent("TRADE_REQUEST_CANCEL", "Stop")
end
