-- Ported from PortalShop (Domain/Conjured.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

local Conjured = {}
ns.Conjured = Conjured

Conjured.STACK = 20
Conjured.MAX_LEVEL = 60
Conjured.KINDS = { "water", "food" }

Conjured.RANKS = {
  water = {
    { spell = 5504, item = 5350, level = 1, name = "Conjured Water" },
    { spell = 5505, item = 2288, level = 5, name = "Conjured Fresh Water" },
    { spell = 5506, item = 2136, level = 15, name = "Conjured Purified Water" },
    { spell = 6127, item = 3772, level = 25, name = "Conjured Spring Water" },
    { spell = 10138, item = 8077, level = 35, name = "Conjured Mineral Water" },
    { spell = 10139, item = 8078, level = 45, name = "Conjured Sparkling Water" },
    { spell = 10140, item = 8079, level = 55, name = "Conjured Crystal Water" },
  },
  food = {
    { spell = 587, item = 5349, level = 1, name = "Conjured Muffin" },
    { spell = 597, item = 1113, level = 5, name = "Conjured Bread" },
    { spell = 990, item = 1114, level = 15, name = "Conjured Rye" },
    { spell = 6129, item = 1487, level = 25, name = "Conjured Pumpernickel" },
    { spell = 10144, item = 8075, level = 35, name = "Conjured Sourdough" },
    { spell = 10145, item = 8076, level = 45, name = "Conjured Sweet Roll" },
    { spell = 28612, item = 22895, level = 55, name = "Conjured Cinnamon Roll" },
  },
}

local byItem = {}
for kind, ranks in pairs(Conjured.RANKS) do
  for rank, entry in ipairs(ranks) do
    entry.kind, entry.rank = kind, rank
    byItem[entry.item] = entry
  end
end

function Conjured.ByItem(item)
  return item and byItem[item] or nil
end

function Conjured.KindOf(item)
  local entry = Conjured.ByItem(item)
  if not entry then return nil end
  return entry.kind, entry.rank
end

function Conjured.Best(kind, level, usable)
  local ranks = Conjured.RANKS[kind]
  if not ranks then return nil end
  level = level or Conjured.MAX_LEVEL
  for rank = #ranks, 1, -1 do
    local entry = ranks[rank]
    if entry.level <= level and (not usable or usable(entry)) then return entry end
  end
  return nil
end

function Conjured.Items(stacks)
  return (stacks or 0) * Conjured.STACK
end

function Conjured.Value(items, price)
  return math.floor((items or 0) * (price or 0) / Conjured.STACK + 0.5)
end
