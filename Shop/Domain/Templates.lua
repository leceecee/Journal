-- Ported from PortalShop (Domain/Templates.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

local Templates = {}
ns.Templates = Templates

local CHAT_LIMIT = 255
local CONTINUATION_MIN, CONTINUATION_MAX = 128, 191

function Templates.Fill(template, values)
  return (string.gsub(template, "{(%w+)}", function(name) return values[name] end))
end

local function continues(text, at)
  local byte = string.byte(text, at)
  return byte ~= nil and byte >= CONTINUATION_MIN and byte <= CONTINUATION_MAX
end

function Templates.Cut(text, limit)
  if #text <= limit then return text end
  local stop = limit
  while stop > 0 and continues(text, stop + 1) do stop = stop - 1 end
  return string.sub(text, 1, stop)
end

function Templates.ChatLine(template, values)
  return Templates.Cut(Templates.Fill(template, values), CHAT_LIMIT)
end

function Templates.FirstName(name)
  return string.match(name or "", "^(%S+)") or name or ""
end

function Templates.ChannelBase(name)
  return string.match(name, "^(.-)%s+%-%s+") or name
end

function Templates.List(names, last)
  if #names < 2 then return names[1] or "" end
  local copy = {}
  for i = 1, #names - 1 do copy[i] = names[i] end
  return table.concat(copy, ", ") .. last .. names[#names]
end

function Templates.IsBlank(text)
  return string.gsub(text or "", "%s+", "") == ""
end

function Templates.Lines(text)
  local lines = {}
  for line in string.gmatch(text or "", "[^\n]+") do
    line = string.match(line, "^%s*(.-)%s*$")
    if line ~= "" then lines[#lines + 1] = line end
  end
  return lines
end

function Templates.Pick(text)
  local lines = Templates.Lines(text)
  if #lines < 2 then return lines[1] end
  return lines[math.random(#lines)]
end
