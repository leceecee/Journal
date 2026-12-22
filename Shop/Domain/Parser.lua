-- Ported from PortalShop (Domain/Parser.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

local Parser = {}
ns.Parser = Parser

local function set(list)
  local out = {}
  for i = 1, #list do out[list[i]] = true end
  return out
end

local PORTAL = set({ "port", "ports", "portal", "portals", "porting", "teleport", "tele", "tp" })
local BUY_STRONG = set({ "wtb", "lf", "need", "looking", "buying" })
local BUY_WEAK = set({ "any", "anyone", "anybody", "someone", "can", "could", "pls", "plz", "please", "pay", "paying",
  "tip", "tipping", "want", "get" })
local SELL_HARD = set({ "wts", "selling", "sell", "sells", "offering", "service", "services", "customers" })
local SELL_SOFT = set({ "available", "cheap", "free", "pst", "whisper", "w", "pm", "taxi", "open", "bank", "standing",
  "tips" })
local SUMMON = set({ "summon", "summons", "summoning", "summoner", "summoners" })
local COIN = set({ "s", "g", "silver", "gold" })
local INVITE = set({ "inv", "invite", "invites" })
local AFFIRM = set({ "yes", "y", "ye", "yea", "yeah", "yep", "yup", "ok", "okay", "k", "sure", "pls", "plz", "please" })
local POLITE = set({ "pls", "plz", "please" })
local LEAD_IN = set({ "to", "2" })
local ORIGIN = set({ "from", "in", "at" })
local NEGATE = set({ "not", "dont", "except", "without" })
local BRIDGE = set({ "to", "2", "want", "need", "going", "the", "for" })
local CORRECT = set({ "instead", "actually", "sorry", "nvm", "rather", "change", "changed", "wait", "meant" })
local NO_GUESS = set({ "under", "storm", "silver", "thunder" })
local WATER = set({ "water", "waters", "watter", "wather", "watr", "wtr", "drink", "drinks" })
local FOOD = set({ "food", "foods", "bread", "breads", "muffin", "muffins", "cinnamon", "sourdough", "pumpernickel",
  "rye" })
local WATER_NAME = { crystal = 55, sparkling = 45, mineral = 35, spring = 25, purified = 15 }
local FOOD_NAME = { cinnamon = 55, sourdough = 35, pumpernickel = 25, rye = 15 }
local ROLL = set({ "roll", "rolls" })
local SWEET_ROLL = 45
local NOT_SUPPLY = set({ "breathing", "breath", "walking", "walk", "elemental", "elementals", "ele", "elixir", "potion",
  "pot", "totem", "shield", "flask", "essence", "globe" })
local THANKS = set({ "ty", "thx", "thanks", "thank" })
local LFG = set({ "tank", "heal", "heals", "healer", "healers", "dps", "lfm", "lfg", "group", "grp", "raid", "guild" })
local LEVEL_WORD = set({ "lvl", "lv", "level", "l" })
local TOP = set({ "top", "best", "highest", "max" })
local STACK_WORD = set({ "stack", "stacks", "stax" })
local RANK_LEVEL = { [15] = true, [25] = true, [35] = true, [45] = true, [55] = true }
local JOINED = {
  { " thunder bluff ", " thunderbluff " },
  { " thunder to bluff ", " thunderbluff " },
  { " under city ", " undercity " },
  { " storm wind ", " stormwind " },
  { " iron forge ", " ironforge " },
  { " silver moon ", " silvermoon " },
}

local ALIAS, WEAK = {}, {}
for _, portal in ipairs(ns.PORTALS) do
  for _, word in ipairs(portal.words) do ALIAS[word] = portal.key end
  for _, word in ipairs(portal.weak or {}) do WEAK[word] = portal.key end
end

local TOWN, TOWN_WEAK = {}, {}
for _, town in ipairs(ns.TOWNS) do
  for _, word in ipairs(town.words) do TOWN[word] = town.key end
  for _, word in ipairs(town.weak or {}) do TOWN_WEAK[word] = town.key end
end

local FULL = {}
for _, portal in ipairs(ns.PORTALS) do
  if portal.words[1] then FULL[#FULL + 1] = { word = portal.words[1], key = portal.key } end
end

local function distance(a, b)
  local previous = {}
  for j = 0, #b do previous[j] = j end
  for i = 1, #a do
    local current = { [0] = i }
    local letter = string.byte(a, i)
    for j = 1, #b do
      local cost = letter == string.byte(b, j) and 0 or 1
      current[j] = math.min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
    end
    previous = current
  end
  return previous[#b]
end

local function guess(word)
  local length = #word
  if length < 5 or NO_GUESS[word] then return nil end
  local found
  for _, full in ipairs(FULL) do
    local target = full.word
    local allowed = #target >= 10 and 2 or 1
    local hit = (length < #target and string.sub(target, 1, length) == word)
      or (math.abs(length - #target) <= allowed and distance(word, target) <= allowed)
    if hit then
      if found and found ~= full.key then return nil end
      found = full.key
    end
  end
  return found
end

local function tokens(message)
  local text = string.lower(message)
  text = string.gsub(text, "'", "")
  text = string.gsub(text, "[%-=]*>+", " to ")
  text = string.gsub(text, "\226\128[\147\148]", " to ")
  text = string.gsub(text, "%s*%-+%s*", " to ")
  text = string.gsub(text, "|c%x%x%x%x%x%x%x%x", "")
  text = string.gsub(text, "|r", "")
  text = string.gsub(text, "|h.-|h%[(.-)%]|h", " %1 ")
  text = " " .. string.gsub(text, "[^%w]+", " ") .. " "
  for _, pair in ipairs(JOINED) do text = string.gsub(text, pair[1], pair[2]) end
  for _, pair in ipairs(ns.TOWN_JOINED) do text = string.gsub(text, pair[1], pair[2]) end
  local words = {}
  for word in string.gmatch(text, "%S+") do words[#words + 1] = word end
  return words, text
end

local function kindOf(word)
  if WATER[word] then return "water" end
  if FOOD[word] then return "food" end
  return nil
end

local function stacksOf(count)
  if count <= ns.TRADE_SLOTS then return count end
  return math.min(ns.TRADE_SLOTS, math.ceil(count / ns.Conjured.STACK))
end

local function levelWord(word, after)
  local level = tonumber(string.match(word, "^(%d+)lv?l?$") or string.match(word, "^lv?l?(%d+)$"))
  if level then return level, 0 end
  if LEVEL_WORD[word] and tonumber(after) then return tonumber(after), 1 end
  if TOP[word] then return ns.Conjured.MAX_LEVEL, 0 end
  return nil
end

local function named(word, after)
  if WATER_NAME[word] and WATER[after] then return "water", WATER_NAME[word], 1 end
  if word == "sweet" and ROLL[after] then return "food", SWEET_ROLL, 1 end
  if FOOD_NAME[word] then return "food", FOOD_NAME[word], 0 end
  return nil
end

local function townAt(words, i)
  local word = words[i]
  if TOWN[word] then return TOWN[word] end
  local weak = TOWN_WEAK[word]
  if weak and (ORIGIN[words[i - 1]] or LEAD_IN[words[i + 1]]) then return weak end
  return nil
end

local function startsKind(words, at)
  return kindOf(words[at]) ~= nil or named(words[at], words[at + 1]) ~= nil
end

local function classify(words, i)
  local word, after = words[i], words[i + 1]
  local namedKind, namedLevel, namedSkip = named(word, after)
  if namedKind then return "kind", namedKind, namedSkip, namedLevel end
  local kind = kindOf(word)
  if kind then return "kind", kind, 0 end
  local level, skip = levelWord(word, after)
  if level then return "level", level, skip end
  local count = tonumber(string.match(word, "^x(%d+)$") or string.match(word, "^(%d+)x$")
    or string.match(word, "^(%d+)stacks?$"))
  if count then return "amount", math.min(count, ns.TRADE_SLOTS), 0 end
  count = tonumber(word)
  if count and RANK_LEVEL[count] and kindOf(after) then return "level", count, 0 end
  if count and STACK_WORD[after] then return "amount", math.min(count, ns.TRADE_SLOTS), 1 end
  if count and RANK_LEVEL[count] and kindOf(words[i - 1]) then return "level", count, 0 end
  if count and count <= ns.Conjured.MAX_LEVEL and LEVEL_WORD[after] and not tonumber(words[i + 2]) then
    return "level", count, 1
  end
  if count then return "amount", stacksOf(count), 0 end
  if STACK_WORD[word] then return "amount", 1, 0 end
  return nil
end

local function wanted(words, supply, counted)
  local thanks, buying = false, counted
  for _, word in ipairs(words) do
    if NOT_SUPPLY[word] then return false end
    if THANKS[word] then thanks = true end
    if BUY_STRONG[word] or BUY_WEAK[word] then buying = true end
    if LFG[word] then supply.lfg = true end
  end
  return not thanks or buying
end

local function noteKind(supply, state, kind, at, level)
  supply[kind] = state.pending or supply[kind] or 1
  supply.found, state.pending, state.lastAt, state.lastKind = true, nil, at, kind
  if level then
    supply.levels = supply.levels or {}
    supply.levels[kind] = level
  end
end

local function readSupply(words)
  local supply, state = {}, { counted = false }
  local i = 1
  while i <= #words do
    local what, value, skip, level = classify(words, i)
    skip = skip or 0
    if what == "kind" then
      noteKind(supply, state, value, i + skip, level)
    elseif what == "level" then
      supply.level = value
      if state.lastAt == i - 1 then state.lastAt = i + skip end
    elseif what == "amount" then
      state.counted = true
      if state.lastAt == i - 1 and not startsKind(words, i + 1 + skip) then
        supply[state.lastKind] = value
      else
        state.pending = value
      end
    end
    i = i + 1 + skip
  end
  if not supply.found or not wanted(words, supply, state.counted) then return nil end
  supply.found = nil
  return supply
end

function Parser.Parse(message)
  local words, text = tokens(message)
  local result = { words = #words, tokens = words, dests = 0, list = {}, supply = readSupply(words) }
  local seen, cities = {}, {}
  local townIndex, townKey
  for i, word in ipairs(words) do
    if PORTAL[word] then result.portal = true end
    if BUY_STRONG[word] then result.buyStrong = true end
    if BUY_WEAK[word] then result.buyWeak = true end
    if SELL_HARD[word] then result.sellHard = true end
    if SELL_SOFT[word] then result.sellSoft = true end
    if INVITE[word] then result.invite = true end
    if SUMMON[word] then result.summon = true end
    if AFFIRM[word] then result.affirm = true end
    if word == "mage" then result.mage = true end
    if string.find(word, "^%d+[sg]$") or (tonumber(word) and COIN[words[i + 1]]) then result.price = true end
    local key = ALIAS[word]
    if not key and WEAK[word] then
      local before, after = words[i - 1], words[i + 1]
      if #words == 1 or LEAD_IN[before] or PORTAL[before] or POLITE[after] then key = WEAK[word] end
    end
    local town = townAt(words, i)
    if town then
      townIndex, townKey = townIndex or i, townKey or town
    else
      cities[i] = key or guess(word)
    end
    if CORRECT[word] then result.correction = true end
  end
  for i = 1, #words do
    if cities[i] then
      local before, earlier = words[i - 1], words[i - 2]
      if NEGATE[before] or (BRIDGE[before] and NEGATE[earlier]) or (before == "of" and earlier == "instead") then
        seen[cities[i]] = true
        cities[i] = nil
      end
    end
  end
  for i = 1, #words do
    local key = cities[i]
    if key then
      local onward = cities[i + 2]
      if ORIGIN[words[i - 1]] or (LEAD_IN[words[i + 1]] and onward and onward ~= key) then
        result.origin = key
        if onward and onward ~= key then result.portal = true end
      end
    end
  end
  local destAt
  for i = 1, #words do
    local key = cities[i]
    if key and key ~= result.origin and not seen[key] then
      seen[key] = true
      result.dests = result.dests + 1
      destAt = destAt or i
      result.dest = result.dest or key
      result.list[#result.list + 1] = key
    end
  end
  if townIndex and (ORIGIN[words[townIndex - 1]] or not destAt or townIndex < destAt) then
    result.town = townKey
    if LEAD_IN[words[townIndex + 1]] and cities[townIndex + 2] then result.portal = true end
  end
  if string.find(text, " i can ", 1, true) or string.find(text, " can port you ", 1, true) then
    result.sellSoft = true
    result.buyWeak = nil
  end
  return result
end

local KEYWORDS = { PORTAL, BUY_STRONG, BUY_WEAK, SELL_HARD, SELL_SOFT, INVITE, SUMMON, AFFIRM, ALIAS, WEAK, TOWN,
  TOWN_WEAK, WATER, FOOD, LFG }

function Parser.IsKeyword(word)
  for _, words in ipairs(KEYWORDS) do
    if words[word] then return true end
  end
  return false
end

function Parser.Words(text)
  return (tokens(text))
end
