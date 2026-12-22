-- Ported from PortalShop (Features/Stock.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

local L = ns.L
local Stock = {}
ns.Stock = Stock

local function held(entry)
  return ns.ItemCount(entry.item) > 0
end

local function known(entry)
  return ns.SpellKnown(entry.spell)
end

function Stock.Count(entry)
  return entry and ns.ItemCount(entry.item) or 0
end

function Stock.Name(entry)
  return ns.ItemName(entry.item) or entry.name
end

function Stock.Short(entry)
  local name, prefix = Stock.Name(entry), L["Conjured "]
  if string.sub(name, 1, #prefix) == prefix then return string.sub(name, #prefix + 1) end
  return name
end

function Stock.Icon(entry)
  return ns.ItemIcon(entry.item) or ns.SpellIcon(entry.spell)
end

function Stock.Best(kind, level)
  return ns.Conjured.Best(kind, level, held)
end

function Stock.Offer(kind, level)
  return ns.Conjured.Best(kind, level, function(entry) return known(entry) or held(entry) end)
end

function Stock.Wanted(kind, level)
  return ns.Conjured.Best(kind, level, known) or ns.Conjured.Best(kind, level)
end

function Stock.Top(kind)
  local entry = Stock.Best(kind)
  return entry, Stock.Count(entry)
end

function Stock.Known()
  local list = {}
  for _, kind in ipairs(ns.Conjured.KINDS) do
    for _, entry in ipairs(ns.Conjured.RANKS[kind]) do
      if known(entry) or held(entry) then list[#list + 1] = entry end
    end
  end
  return list
end
