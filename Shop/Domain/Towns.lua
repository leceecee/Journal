-- Ported from PortalShop (Domain/Towns.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

ns.TOWNS = {
  { key = "razorhill", name = "Razor Hill", words = { "razorhill" } },
  { key = "crossroads", name = "The Crossroads", words = { "crossroads", "crossroad", "xroads", "xroad" } },
  { key = "taurajo", name = "Camp Taurajo", words = { "taurajo" } },
  { key = "ratchet", name = "Ratchet", words = {}, weak = { "ratchet" } },
  { key = "bloodhoof", name = "Bloodhoof Village", words = { "bloodhoof" } },
  { key = "sunrock", name = "Sun Rock Retreat", words = { "sunrock" } },
  { key = "splintertree", name = "Splintertree Post", words = { "splintertree" }, weak = { "splinter" } },
  { key = "zoramgar", name = "Zoram'gar Outpost", words = { "zoramgar" } },
  { key = "freewind", name = "Freewind Post", words = { "freewind" } },
  { key = "shadowprey", name = "Shadowprey Village", words = { "shadowprey" } },
  { key = "mojache", name = "Camp Mojache", words = { "mojache" } },
  { key = "brackenwall", name = "Brackenwall Village", words = { "brackenwall" } },
  { key = "valormok", name = "Valormok", words = { "valormok" } },
  { key = "bloodvenom", name = "Bloodvenom Post", words = { "bloodvenom" } },
  { key = "gadgetzan", name = "Gadgetzan", words = { "gadgetzan", "gadgetzen" }, weak = { "gadget" } },
  { key = "everlook", name = "Everlook", words = { "everlook" } },
  { key = "cenarionhold", name = "Cenarion Hold", words = { "cenarionhold" } },
  { key = "dolanaar", name = "Dolanaar", words = { "dolanaar" } },
  { key = "auberdine", name = "Auberdine", words = { "auberdine" } },
  { key = "astranaar", name = "Astranaar", words = { "astranaar" } },
  { key = "nijel", name = "Nijel's Point", words = { "nijels", "nijel" } },
  { key = "feathermoon", name = "Feathermoon Stronghold", words = { "feathermoon" } },
  { key = "brill", name = "Brill", words = {}, weak = { "brill" } },
  { key = "sepulcher", name = "The Sepulcher", words = { "sepulcher", "sepulchre" } },
  { key = "tarrenmill", name = "Tarren Mill", words = { "tarrenmill" }, weak = { "tm", "tarren" } },
  { key = "hammerfall", name = "Hammerfall", words = { "hammerfall" } },
  { key = "kargath", name = "Kargath", words = { "kargath" } },
  { key = "gromgol", name = "Grom'gol Base Camp", words = { "gromgol" } },
  { key = "bootybay", name = "Booty Bay", words = { "bootybay" }, weak = { "bb", "booty" } },
  { key = "revantusk", name = "Revantusk Village", words = { "revantusk" } },
  { key = "goldshire", name = "Goldshire", words = { "goldshire" } },
  { key = "lakeshire", name = "Lakeshire", words = { "lakeshire" } },
  { key = "darkshire", name = "Darkshire", words = { "darkshire" } },
  { key = "kharanos", name = "Kharanos", words = { "kharanos" } },
  { key = "thelsamar", name = "Thelsamar", words = { "thelsamar" } },
  { key = "menethil", name = "Menethil Harbor", words = { "menethil" } },
  { key = "southshore", name = "Southshore", words = { "southshore" } },
  { key = "aeriepeak", name = "Aerie Peak", words = { "aeriepeak" } },
}

ns.TOWN_JOINED = {
  { " razor hill ", " razorhill " },
  { " cross roads ", " crossroads " },
  { " x to roads ", " xroads " },
  { " x roads ", " xroads " },
  { " sun rock ", " sunrock " },
  { " cenarion hold ", " cenarionhold " },
  { " tarren mill ", " tarrenmill " },
  { " grom gol ", " gromgol " },
  { " booty bay ", " bootybay " },
  { " aerie peak ", " aeriepeak " },
}

local byKey = {}
for _, town in ipairs(ns.TOWNS) do byKey[town.key] = town end

function ns.TownByKey(key)
  return key and byKey[key] or nil
end
