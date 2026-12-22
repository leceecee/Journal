-- Ported from PortalShop (Domain/Stats.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

local Stats = {}
ns.Stats = Stats

local HOUR = 3600
local NOON = 12
local HEADROOM = 1.05
local GRID_LINES = 3
local STEP_FACTORS = { 1, 2, 5 }
local MIN_STEP = 100

function Stats.DateParts(stamp)
  local parts = date("*t", stamp)
  return parts.year, parts.month, parts.day, parts.wday
end

function Stats.Noon(year, month, day)
  return time({ year = year, month = month, day = day, hour = NOON })
end

function Stats.DaysIn(year, month)
  return date("*t", time({ year = year, month = month + 1, day = 0, hour = NOON })).day
end

function Stats.KeyStamp(key)
  local year, month, day = string.match(key, "^(%d+)%-(%d+)%-(%d+)$")
  return Stats.Noon(tonumber(year), tonumber(month), tonumber(day))
end

function Stats.MonthIndex(year, month)
  return year * 12 + month - 1
end

function Stats.MonthOf(index)
  return math.floor(index / 12), index % 12 + 1
end

function Stats.HourFloor(stamp)
  local parts = date("*t", stamp)
  return stamp - parts.min * 60 - parts.sec
end

function Stats.HourCeil(stamp)
  local floor = Stats.HourFloor(stamp)
  if floor == stamp then return stamp end
  return floor + HOUR
end

function Stats.Scale(peak)
  local wanted = math.max(1, peak * HEADROOM) / GRID_LINES
  local step = MIN_STEP
  while true do
    for _, factor in ipairs(STEP_FACTORS) do
      if step * factor >= wanted then
        step = step * factor
        return step, math.max(step, math.ceil(peak * HEADROOM / step) * step)
      end
    end
    step = step * 10
  end
end

function Stats.GoldOf(entry)
  return entry.data and entry.data.gold or 0
end

function Stats.FirstMonth(days, now)
  local earliest
  for key in pairs(days) do
    if not earliest or key < earliest then earliest = key end
  end
  local year, month = Stats.DateParts(now)
  if earliest then
    local y, m = string.match(earliest, "^(%d+)%-(%d+)")
    if y then year, month = tonumber(y), tonumber(m) end
  end
  return Stats.MonthIndex(year, month)
end

function Stats.Month(days, year, month, todayKey)
  local list = {}
  for d = 1, Stats.DaysIn(year, month) do
    local stamp = Stats.Noon(year, month, d)
    local key = ns.Database.DayKey(stamp)
    local _, _, _, wday = Stats.DateParts(stamp)
    list[d] = {
      key = key,
      day = d,
      wday = wday,
      stamp = stamp,
      data = days[key],
      future = key > todayKey,
      today = key == todayKey,
    }
  end
  return list
end

function Stats.Best(list)
  local best
  for _, entry in ipairs(list) do
    local gold = Stats.GoldOf(entry)
    if gold > 0 and (not best or gold > Stats.GoldOf(best)) then best = entry end
  end
  return best
end

function Stats.DefaultPick(list)
  for _, entry in ipairs(list) do
    if entry.today then return entry.key end
  end
  local best = Stats.Best(list)
  return best and best.key or list[1].key
end

function Stats.Find(list, key)
  for _, entry in ipairs(list) do
    if entry.key == key then return entry end
  end
  return list[1]
end

function Stats.MonthTotals(list)
  local totals = { gold = 0, portals = 0, pickups = 0, open = 0, elapsed = 0 }
  for _, entry in ipairs(list) do
    if not entry.future then totals.elapsed = totals.elapsed + 1 end
    local gold = Stats.GoldOf(entry)
    if gold > 0 then
      totals.gold = totals.gold + gold
      totals.portals = totals.portals + (entry.data.count or 0)
      totals.pickups = totals.pickups + (entry.data.pickups or 0)
      totals.open = totals.open + 1
    end
  end
  totals.average = totals.open > 0 and ns.Money.RoundSilver(totals.gold / totals.open) or 0
  return totals
end

function Stats.AverageWithout(list, skipped)
  local gold, days = 0, 0
  for _, entry in ipairs(list) do
    if entry ~= skipped and Stats.GoldOf(entry) > 0 then
      gold = gold + Stats.GoldOf(entry)
      days = days + 1
    end
  end
  return days > 0 and gold / days or nil
end

function Stats.IsSupply(sale)
  return sale.kind == Stats.SUPPLY
end

function Stats.Portals(sales)
  local count = 0
  for _, sale in ipairs(sales) do
    if not Stats.IsSupply(sale) then count = count + 1 end
  end
  return count
end

function Stats.Cities(sales)
  local counts, order = {}, {}
  for _, sale in ipairs(sales) do
    local key = Stats.IsSupply(sale) and Stats.SUPPLY or sale.city or "none"
    if not counts[key] then order[#order + 1] = key end
    counts[key] = (counts[key] or 0) + 1
  end
  table.sort(order, function(a, b)
    if counts[a] ~= counts[b] then return counts[a] > counts[b] end
    return a < b
  end)
  return order, counts
end

function Stats.DayRange(data, live, now)
  local sales = data.sales
  local first = math.min(data.first or sales[1].at, sales[1].at)
  local last = math.max(data.last or sales[#sales].at, sales[#sales].at)
  if live then last = math.max(last, now) end
  local from, to = Stats.HourFloor(first), Stats.HourCeil(last)
  if to - from < HOUR then to = from + HOUR end
  return first, last, from, to
end

function Stats.SalesTotal(sales)
  local total = 0
  for _, sale in ipairs(sales) do total = total + (sale.gold or 0) end
  return total
end

function Stats.AllTime(days)
  local gold, count, best, bestKey = 0, 0, 0, nil
  for key, day in pairs(days) do
    gold = gold + (day.gold or 0)
    count = count + (day.count or 0)
    if (day.gold or 0) > best then best, bestKey = day.gold, key end
  end
  return { gold = gold, count = count, best = best, bestKey = bestKey }
end

Stats.HOUR = HOUR
Stats.SUPPLY = "supply"
