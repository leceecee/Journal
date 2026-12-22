-- Ported from PortalShop (Features/Log.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

local L = ns.L
local Log = {}
ns.Log = Log

local LOG_MAX = 300
local LOG_DAYS = 30 -- older lines are forgotten
local LOG_TEXT = 140
local REPEAT_WINDOW = 600
local CLOCK = "%H:%M:%S"

local function repeatOf(list, from, text, result, now)
  for i = #list, 1, -1 do
    local entry = list[i]
    if not entry.stamp or now - entry.stamp > REPEAT_WINDOW then return nil end
    if entry.from == from and entry.text == text and entry.result == result then return entry end
  end
  return nil
end

function Log.Add(where, sender, message, result)
  local list, now = ns.db.global.log, time()
  local text = string.sub(message, 1, LOG_TEXT)
  local same = repeatOf(list, sender, text, result, now)
  if same then
    same.count = (same.count or 1) + 1
    same.last = date(CLOCK)
    return
  end
  list[#list + 1] = { at = date(CLOCK), stamp = now, where = where, from = sender, text = text, result = result }
  while #list > LOG_MAX or (list[1].stamp and now - list[1].stamp > LOG_DAYS * 86400) do table.remove(list, 1) end
  if (where == "chat" or where == "whisper") and journal.NoteShopResult then
    pcall(journal.NoteShopResult, sender, result) -- Journal: the word under "Asked for lately"
  end
end

function Log.Clear()
  wipe(ns.db.global.log)
end

function Log.Entries()
  return ns.db.global.log
end

function Log.Line(entry)
  local line = entry.text == "" and string.format("%s %s %s: %s", entry.at, entry.where, entry.from, entry.result)
    or string.format("%s %s %s: \"%s\" %s", entry.at, entry.where, entry.from, entry.text, entry.result)
  if not entry.count then return line end
  return line .. string.format(L[" (x%d, last %s)"], entry.count, entry.last)
end

function Log.Text(header)
  local lines = { header }
  for _, entry in ipairs(Log.Entries()) do lines[#lines + 1] = Log.Line(entry) end
  return table.concat(lines, "\n")
end
