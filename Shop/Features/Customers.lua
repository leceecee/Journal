-- Ported from PortalShop (Features/Customers.lua) into Journal's shop. The logic is PortalShop's.
local _, journal = ...
local ns = journal.Shop

local Customers = {}
ns.Customers = Customers

local DEAL_WAIT = 60

local queue = {}
local byKey = {}

function Customers:All()
  return queue
end

function Customers:Find(key)
  return byKey[key]
end

function Customers:Add(name, source, class)
  local key = ns.Key(name)
  local customer = byKey[key]
  if customer then return customer end
  customer = { name = name, key = key, status = "lead", paid = 0, source = source, since = GetTime(), class = class }
  local only = ns.Portals:Only()
  if only then customer.dest = only.key end
  byKey[key] = customer
  queue[#queue + 1] = customer
  return customer
end

function Customers:Drop(customer, why)
  if why and not customer.demo and byKey[customer.key] == customer then ns.Log.Add("group", customer.name, "", why) end
  byKey[customer.key] = nil
  for i = #queue, 1, -1 do
    if queue[i] == customer then table.remove(queue, i) end
  end
end

function Customers:Remove(customer)
  self:Drop(customer)
  ns.Changed()
end

function Customers:SetStatus(customer, status)
  local text = status ~= customer.status and not customer.demo and ns.Flow.LogText(status)
  if text then ns.Log.Add("group", customer.name, "", text) end
  customer.status = status
  customer.since = GetTime()
end

function Customers:Price(customer)
  local profile = ns.db.profile
  return customer.pickup and profile.pickupPrice or profile.price
end

function Customers:HasPaid(customer)
  return customer.paid >= self:Price(customer)
end

function Customers:Owed(customer)
  return self:Price(customer) - customer.paid
end

function Customers:Tip(customer)
  return math.max(0, customer.paid - self:Price(customer))
end

function Customers:Held(customer)
  return (ns.Portals:Paused() or ns.Pickup:OnTrip()) and not self:HasPaid(customer)
end

function Customers:CycleDest(customer)
  local list = ns.Pickup:Menu(customer)
  if #list == 0 then return end
  local index = 0
  for i, portal in ipairs(list) do
    if portal.key == customer.dest then index = i end
  end
  customer.dest = list[index % #list + 1].key
  customer.asked, customer.unclear = nil, nil
  ns.Changed()
end

function Customers:Visible()
  if not ns.Demo:Active() then return queue end
  local list = {}
  for _, customer in ipairs(queue) do
    if customer.demo then list[#list + 1] = customer end
  end
  return list
end

function Customers:WithStatus(status, dest)
  local list = {}
  for _, customer in ipairs(self:Visible()) do
    if customer.status == status and (dest == nil or customer.dest == dest) then list[#list + 1] = customer end
  end
  return list
end

function Customers:Away()
  for _, customer in ipairs(self:WithStatus("joined")) do
    if customer.pickup and customer.unit and ns.IsGone(customer.unit) then return customer end
  end
  return nil
end

local function dealing(customer, now)
  local status = customer.status
  if customer.demo or not customer.unit or ns.IsGone(customer.unit) then return false end
  return status == "paid" or (status == "joined" and (customer.pickup or now - customer.since < DEAL_WAIT))
end

function Customers:Dealing()
  local now = GetTime()
  for _, customer in ipairs(queue) do
    if dealing(customer, now) then return customer end
  end
  return nil
end

function Customers:Next()
  local first
  for _, customer in ipairs(self:WithStatus("paid")) do
    if customer.dest and ns.Portals:Get(customer.dest) then
      if not first or customer.since < first.since then first = customer end
    end
  end
  if not first then return nil, 0 end
  return ns.Portals:Get(first.dest), #self:WithStatus("paid", first.dest)
end

function Customers:Waiting()
  local waiting, paid = {}, {}
  for _, customer in ipairs(self:Visible()) do
    if customer.dest and customer.status ~= "ported" then
      waiting[customer.dest] = (waiting[customer.dest] or 0) + 1
      if customer.status == "paid" then paid[customer.dest] = true end
    end
  end
  return waiting, paid
end
