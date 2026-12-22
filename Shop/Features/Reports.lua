-- Ported from PortalShop (Features/Reports.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

local Reports = ns.addon:NewModule("Reports", "AceTimer-3.0")
ns.Reports = Reports

Reports.MANUAL = "manual"
Reports.UNPAID = "unpaid"

local SHARE_DELAY = 300
local TICK = 30
local BATCH = 50

local function mine()
  return ns.db.global.blockInfo
end

local function sharing()
  return ns.db.profile.sync == true and ns.db.profile.shareReports == true
end

Reports.Sharing = sharing

function Reports.Note(key, reason, city)
  reason = reason or Reports.MANUAL
  mine()[key] = {
    reason = reason, city = city, at = time(), since = GetTime(),
    share = reason == Reports.UNPAID and ns.db.profile.shareReports == true,
  }
end

function Reports.InfoOf(key)
  return mine()[key]
end

local function withdraw(keys)
  for first = 1, #keys, BATCH do
    local part = {}
    for i = first, math.min(#keys, first + BATCH - 1) do part[#part + 1] = keys[i] end
    ns.Sync:WithdrawReports(part)
  end
end

function Reports.Forget(key)
  local info = mine()[key]
  if info and info.sent then withdraw({ key }) end
  mine()[key] = nil
end

function Reports.ForgetAll()
  local sent = {}
  for key, info in pairs(mine()) do
    if info.sent then sent[#sent + 1] = key end
  end
  if #sent > 0 then withdraw(sent) end
  wipe(mine())
end

function Reports.SetShared(key, on)
  if not mine()[key] then
    if not on then return end
    Reports.Note(key, Reports.MANUAL)
  end
  local info = mine()[key]
  if not on and info.sent then withdraw({ key }) end
  info.share, info.sent = on == true, nil
  ns.Changed()
end

local function wire(key, info)
  return {
    key = key, name = ns.db.global.blocked[key] or key, at = info.at, city = info.city,
    reason = info.reason == Reports.UNPAID and "unpaid" or "scam",
  }
end

local function due(info, now)
  if not info.share or info.sent then return false end
  if info.reason ~= Reports.UNPAID or not info.since or info.since > now then return true end
  return now - info.since >= SHARE_DELAY
end

function Reports:Tick()
  if not sharing() then return end
  local now, list, keys = GetTime(), {}, {}
  for key, info in pairs(mine()) do
    if due(info, now) and #list < BATCH then
      list[#list + 1] = wire(key, info)
      keys[#keys + 1] = key
    end
  end
  if #list == 0 or not ns.Sync:SendReports(list) then return end
  for _, key in ipairs(keys) do mine()[key].sent = true end
end

function Reports.Shared()
  local list, now = {}, time()
  for key, info in pairs(mine()) do
    if info.sent and now - info.at <= 30 * 86400 then list[#list + 1] = wire(key, info) end
  end
  table.sort(list, function(a, b) return a.at > b.at end)
  for i = #list, BATCH + 1, -1 do list[i] = nil end
  return list
end

local KEEP_SECONDS = 30 * 86400
local FUTURE_SLACK = 3600
local MAX_REPORTS = 1000
local PER_MAGE = 50
local KEY_MAX = 64
local WIRE = { unpaid = true, scam = true }

Reports.PER_MAGE = PER_MAGE
Reports.KEEP_SECONDS = KEEP_SECONDS

local function others()
  return ns.db.global.reports
end

local function valid(item, now)
  if type(item) ~= "table" or type(item.key) ~= "string" or type(item.name) ~= "string" then return false end
  if #item.key == 0 or #item.key > KEY_MAX or ns.Key(item.name) ~= item.key then return false end
  if string.find(item.name, "|", 1, true) then return false end
  if not WIRE[item.reason] or (item.city ~= nil and not ns.PortalByKey(item.city)) then return false end
  return type(item.at) == "number" and item.at <= now + FUTURE_SLACK and now - item.at <= KEEP_SECONDS
end

local function latest(entry)
  local newest
  for _, report in pairs(entry.by) do
    if not newest or report.at > newest.at then newest = report end
  end
  return newest
end

local function trimMage(mageKey)
  local theirs = {}
  for key, entry in pairs(others()) do
    if entry.by[mageKey] then theirs[#theirs + 1] = { key = key, at = entry.by[mageKey].at } end
  end
  table.sort(theirs, function(a, b) return a.at > b.at end)
  for i = PER_MAGE + 1, #theirs do
    local entry = others()[theirs[i].key]
    entry.by[mageKey] = nil
    if not next(entry.by) then others()[theirs[i].key] = nil end
  end
end

local function trimAll()
  local list = {}
  for key, entry in pairs(others()) do list[#list + 1] = { key = key, at = latest(entry).at } end
  if #list <= MAX_REPORTS then return end
  table.sort(list, function(a, b) return a.at > b.at end)
  for i = MAX_REPORTS + 1, #list do others()[list[i].key] = nil end
end

function Reports:Prune()
  local now = time()
  for key, entry in pairs(others()) do
    for mage, report in pairs(entry.by) do
      if now - report.at > KEEP_SECONDS then entry.by[mage] = nil end
    end
    if not next(entry.by) then others()[key] = nil end
  end
end

local function store(mageKey, mageName, item)
  local entry = others()[item.key] or { name = item.name, by = {} }
  entry.by[mageKey] = { mage = mageName, at = item.at, reason = item.reason, city = item.city }
  others()[item.key] = entry
end

function Reports:Receive(mageKey, mageName, list)
  if type(list) ~= "table" then return 0 end
  local now, added = time(), 0
  for i = 1, math.min(#list, PER_MAGE) do
    local item = list[i]
    if valid(item, now) and item.key ~= mageKey and item.key ~= ns.playerKey then
      store(mageKey, mageName, item)
      added = added + 1
    end
  end
  trimMage(mageKey)
  trimAll()
  if added > 0 then ns.Changed() end
  return added
end

function Reports:Withdraw(mageKey, keys)
  if type(keys) ~= "table" then return end
  for i = 1, math.min(#keys, PER_MAGE) do
    local entry = type(keys[i]) == "string" and others()[keys[i]]
    if entry and entry.by[mageKey] then
      entry.by[mageKey] = nil
      if not next(entry.by) then others()[keys[i]] = nil end
    end
  end
  ns.Changed()
end

function Reports.Of(key)
  local entry = key and others()[key]
  if not entry then return {} end
  local list, now = {}, time()
  for _, report in pairs(entry.by) do
    if now - report.at <= KEEP_SECONDS then list[#list + 1] = report end
  end
  table.sort(list, function(a, b) return a.at > b.at end)
  return list
end

function Reports.Count(key)
  return #Reports.Of(key)
end

function Reports.Listed()
  local list = {}
  for key, entry in pairs(others()) do
    if not ns.db.global.blocked[key] then
      list[#list + 1] = { key = key, name = entry.name, count = #Reports.Of(key), latest = latest(entry) }
    end
  end
  table.sort(list, function(a, b) return a.latest.at > b.latest.at end)
  return list
end

function Reports:OnEnable()
  self:Prune()
  self:ScheduleRepeatingTimer("Tick", TICK)
end
