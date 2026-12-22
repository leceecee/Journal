-- Ported from PortalShop (Domain/Flow.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

local L = ns.L
local Flow = {}
ns.Flow = Flow

Flow.STATES = {
  lead = { expires = 180, answers = true },
  queued = {},
  invited = { expires = 90 },
  busy = { answers = true, log = L["is in another group"] },
  payfirst = { expires = 600, answers = true },
  joined = { grouped = true, log = L["joined"] },
  paid = { grouped = true, settled = true },
  left = { expires = 300, answers = true, settled = true, log = L["left the group"] },
  unpaid = { expires = 300, answers = true, log = L["left without paying"] },
  ported = { grouped = true, settled = true, log = L["portal open"] },
}

function Flow.Is(status, trait)
  local state = Flow.STATES[status]
  return state ~= nil and state[trait] == true
end

function Flow.Expires(status)
  local state = Flow.STATES[status]
  return state and state.expires
end

function Flow.LogText(status)
  local state = Flow.STATES[status]
  return state and state.log
end
