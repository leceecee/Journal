-- Ported from PortalShop (Domain/Portals.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

-- weak: everyday words ("oh darn", "og") that only name a city after "to", a portal word, or alone.
ns.PORTALS = { -- the six portals Forever has (the game knows no Theramore, Stonard or later cities)
  {
    key = "stormwind", spell = 10059, teleport = 3561, name = "Stormwind", short = "SW",
    around = "Elwynn Forest", words = { "stormwind", "stormwin", "sw" },
  },
  {
    key = "ironforge", spell = 11416, teleport = 3562, name = "Ironforge", short = "IF",
    around = "Dun Morogh", words = { "ironforge", "ironforg" }, weak = { "if", "forge" },
  },
  {
    key = "darnassus", spell = 11419, teleport = 3565, name = "Darnassus", short = "Darn",
    around = "Teldrassil", words = { "darnassus", "darnasus", "darna" }, weak = { "darn" },
  },
  {
    key = "orgrimmar", spell = 11417, teleport = 3567, name = "Orgrimmar", short = "Org",
    around = "Durotar", words = { "orgrimmar", "orgrimar", "ogrimmar", "orgri", "ogri", "ogrim", "org", "ogg" }, weak = { "og" },
  },
  {
    key = "undercity", spell = 11418, teleport = 3563, name = "Undercity", short = "UC",
    around = "Tirisfal Glades", words = { "undercity", "uc" },
  },
  {
    key = "thunderbluff", spell = 11420, teleport = 3566, name = "Thunder Bluff", short = "TB",
    around = "Mulgore", words = { "thunderbluff", "tb" }, weak = { "thunder", "bluff" },
  },
}

local byKey = {}
for _, portal in ipairs(ns.PORTALS) do
  byKey[portal.key] = byKey[portal.key] or portal
end

function ns.PortalByKey(key)
  return key and byKey[key] or nil
end

function ns.PortalBySpell(spell)
  for _, portal in ipairs(ns.PORTALS) do
    if portal.spell == spell then return portal end
  end
  return nil
end
