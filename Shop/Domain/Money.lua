-- Ported from PortalShop (Domain/Money.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

local Money = {}
ns.Money = Money

local COPPER_PER_SILVER = 100
local COPPER_PER_GOLD = 10000
local UNIT_VALUE = { g = COPPER_PER_GOLD, s = COPPER_PER_SILVER, c = 1 }

function Money.Split(copper)
  copper = math.max(0, math.floor(copper or 0))
  local gold = math.floor(copper / COPPER_PER_GOLD)
  local silver = math.floor(copper % COPPER_PER_GOLD / COPPER_PER_SILVER)
  return gold, silver, copper % COPPER_PER_SILVER
end

function Money.Format(copper, gold, silver, rest)
  local g, s, c = Money.Split(copper)
  local parts = {}
  if g > 0 then parts[#parts + 1] = g .. gold end
  if s > 0 then parts[#parts + 1] = s .. silver end
  if c > 0 or #parts == 0 then parts[#parts + 1] = c .. rest end
  return table.concat(parts, " ")
end

function Money.Text(copper)
  return Money.Format(copper, "g", "s", "c")
end

function Money.Parse(text)
  if type(text) ~= "string" then return nil end
  local total, found = 0, false
  for amount, unit in string.gmatch(string.lower(text), "(%d+)%s*([gsc]?)") do
    total = total + tonumber(amount) * (UNIT_VALUE[unit] or COPPER_PER_SILVER)
    found = true
  end
  if not found then return nil end
  return total
end

function Money.RoundSilver(copper)
  return math.floor(copper / COPPER_PER_SILVER + 0.5) * COPPER_PER_SILVER
end

function Money.FloorSilver(copper)
  return math.floor(copper / COPPER_PER_SILVER) * COPPER_PER_SILVER
end
