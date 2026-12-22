-- Ported from PortalShop (Features/Sellers.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

local Sellers = {}
ns.Sellers = Sellers

local KEEP_SECONDS = 900
local NAME_MIN = 3
local MAX_SELLERS = 50

local seen = {}

local function forget(now)
  local count = 0
  for key, seller in pairs(seen) do
    if now - seller.at > KEEP_SECONDS then seen[key] = nil else count = count + 1 end
  end
  return count
end

function Sellers.Seen(msg)
  if msg.key == ns.playerKey then return end
  local now = GetTime()
  if not seen[msg.key] and forget(now) >= MAX_SELLERS then return end
  seen[msg.key] = { name = msg.sender, at = now }
end

function Sellers.Has(key)
  local seller = seen[key]
  return seller ~= nil and GetTime() - seller.at <= KEEP_SECONDS
end

function Sellers.Names()
  local names, now = {}, GetTime()
  for _, seller in pairs(seen) do
    if now - seller.at <= KEEP_SECONDS then
      for _, part in ipairs(ns.Parser.Words(seller.name)) do
        if #part >= NAME_MIN and not ns.Parser.IsKeyword(part) then names[part] = seller.name end
      end
    end
  end
  return names
end

function Sellers.Clear()
  seen = {}
end
