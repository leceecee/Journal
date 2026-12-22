-- Ported from PortalShop (Domain/Intent.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

local L = ns.L
local Intent = {}
ns.Intent = Intent

Intent.BUY = "buy"
Intent.SUPPLY = "supply"
Intent.SELL = "sell"
Intent.GROUP = "group"
Intent.ASKS = "asks"
Intent.OTHER = "other"

local SHORT = 3
local SHORT_CITY = 4
local SUPPLY_WORDS = 10
local SHORT_SUPPLY = 5
local ASKER_REACH = 2
local NAME_MIN = 3

local function set(list)
  local out = {}
  for i = 1, #list do out[list[i]] = true end
  return out
end

local ASKER = set({ "any", "anyone", "anybody", "any1", "someone", "who", "whos" })
local SELLING = set({ "selling", "sell", "sells" })
local GROUP_WORDS = set({ "lfm", "tank", "heal", "heals", "healer", "healers", "dps", "recruiting" })

local function signals(parsed)
  if parsed.signals then return parsed.signals end
  local found, askerAt = {}, nil
  for i, word in ipairs(parsed.tokens or {}) do
    if ASKER[word] then askerAt = i end
    if SELLING[word] and askerAt and i - askerAt <= ASKER_REACH then found.asksSeller = true end
    if GROUP_WORDS[word] or string.find(word, "^lf%d+m$") then found.group = true end
  end
  parsed.signals = found
  return found
end

local function asksSeller(p) return signals(p).asksSeller == true end
local function sells(p) return p.sellHard and not asksSeller(p) end
local function buys(p) return p.buyStrong or asksSeller(p) end

local PORTAL = {
  { Intent.OTHER, L["no portal word"], function(p) return not p.portal end },
  { Intent.SELL, L["seller ad"], sells },
  { Intent.GROUP, L["group search"], function(p) return signals(p).group end },
  { Intent.OTHER, L["no city named"], function(p) return not (p.dest or p.town or p.mage or p.words <= SHORT) end },
  { Intent.SELL, L["seller ad"], function(p) return p.dests > 1 and (p.price or p.sellSoft) end },
  { Intent.BUY, L["buy words"], buys },
  { Intent.SELL, L["seller ad"], function(p) return p.sellSoft end },
  { Intent.OTHER, L["several cities"], function(p) return p.dests > 1 end },
  { Intent.BUY, L["asks for it"], function(p) return p.buyWeak end },
  { Intent.BUY, L["short with a city"], function(p) return p.dest ~= nil and p.words <= SHORT_CITY end },
}

local SUPPLY = {
  { Intent.OTHER, L["no food or water"], function(p) return not p.supply end },
  { Intent.GROUP, L["group search"], function(p) return p.supply.lfg end },
  { Intent.SELL, L["seller ad"], sells },
  { Intent.OTHER, L["too long"], function(p) return p.words > SUPPLY_WORDS end },
  { Intent.SUPPLY, L["buy words"], buys },
  { Intent.SELL, L["seller ad"], function(p) return p.sellSoft end },
  { Intent.SUPPLY, L["asks for it"], function(p) return p.buyWeak and (p.mage or p.words <= SHORT_SUPPLY) end },
}

local function run(rules, parsed)
  for _, rule in ipairs(rules) do
    if rule[3](parsed) then return rule[1], rule[2] end
  end
  return Intent.OTHER, L["no buy words"]
end

local function named(parsed, sellers)
  if not sellers then return nil end
  for _, word in ipairs(parsed.tokens or {}) do
    if #word >= NAME_MIN and sellers[word] then return sellers[word] end
  end
  return nil
end

function Intent.Portal(parsed, sellers)
  local kind, reason = run(PORTAL, parsed)
  if kind ~= Intent.BUY then return kind, reason end
  local seller = named(parsed, sellers)
  if seller then return Intent.ASKS, string.format(L["asks %s"], seller) end
  return kind, reason
end

function Intent.Supply(parsed)
  return run(SUPPLY, parsed)
end

function Intent.Whisper(parsed, known, advertised, offered)
  if not known and sells(parsed) then return false end
  if parsed.portal or (offered or 0) > 0 then return true end
  local short = parsed.words <= SHORT
  if parsed.dest and short then return true end
  if known and (parsed.invite or parsed.dest or (parsed.affirm and short)) then return true end
  if advertised and (parsed.dest or (parsed.invite and short)) then return true end
  return false
end
