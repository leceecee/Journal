-- Ported from PortalShop (UI/Secure.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

local Secure = ns.addon:NewModule("Secure", "AceEvent-3.0")
ns.Secure = Secure

local deferred = {}
local order = {}

function Secure.Run(name, action)
  if InCombatLockdown() then
    if not deferred[name] then order[#order + 1] = name end
    deferred[name] = action
    return false
  end
  deferred[name] = nil
  action()
  return true
end

function Secure:PLAYER_REGEN_ENABLED()
  local names = order
  order = {}
  for _, name in ipairs(names) do
    local action = deferred[name]
    deferred[name] = nil
    if action then action() end
  end
  if #names > 0 then ns.Changed() end
end

local function input()
  ns.addon:SendMessage(ns.INPUT)
end

local function listen()
  local listener = CreateFrame("Frame", "PortalShopInput", UIParent)
  listener:SetScript("OnKeyDown", input)
  Secure.Run("input", function()
    listener:SetPropagateKeyboardInput(true)
    listener:EnableKeyboard(true)
  end)
  WorldFrame:HookScript("OnMouseDown", input)
end

function Secure:OnEnable()
  self:RegisterEvent("PLAYER_REGEN_ENABLED")
  listen()
end
