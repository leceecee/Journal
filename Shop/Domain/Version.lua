-- Ported from PortalShop (Domain/Version.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

local Version = {}
ns.Version = Version

local PART = 1000

local function parts(text)
  if type(text) ~= "string" then return nil end
  local major, minor, patch = string.match(text, "^v?(%d+)%.(%d+)%.?(%d*)")
  if not major then return nil end
  return tonumber(major), tonumber(minor), tonumber(patch) or 0
end

function Version.Parse(text)
  local major, minor, patch = parts(text)
  if not major then return nil end
  return (major * PART + minor) * PART + patch
end

function Version.Label(text)
  local major, minor, patch = parts(text)
  if not major then return nil end
  return string.format("%d.%d.%d", major, minor, patch)
end

function Version.Newer(theirs, mine)
  local a, b = Version.Parse(theirs), Version.Parse(mine)
  return a ~= nil and b ~= nil and a > b
end
