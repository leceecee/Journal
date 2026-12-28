-- The way from one place to another, door to door: walking at your own speed, flying between the
-- flight points this character has, boats, zeppelins, the tram and portals, and from where you
-- stand your Hearthstone and the teleports you can cast (each a setting). Flight times are your own
-- once you have flown a trip, else those gathered in WoW Forever (Data/Travel.lua). The tracker's
-- route orders its stops with it: by itself, or in the order you give.
local _, ns = ...

local Travel = {}
ns.Travel = Travel

local ARRIVED = 30 -- yards from a stop, a flight master or a dock that count as being there
local KEEP = 30 -- seconds a new order must save before the arrow leaves the stop it is on
local MOVES = 20 -- passes of the order's improvement, at most
local LANDED = 200 -- yards from the flight point it was taken to: a flight timed to the end
local MAX_ROWS = 400 -- stops whose times to the others are kept; more, and they are worked out again

-- Places: { c = continent, x, y } in world yards, with { m, mx, my } on a map (percent) when known.

local function World(place)
	if place.c then
		return place.c, place.x, place.y
	end
	if place.map and C_Map.GetWorldPosFromMapPos and CreateVector2D then
		local continent, at = C_Map.GetWorldPosFromMapPos(place.map, CreateVector2D(place.x, place.y))
		if continent and at then
			return continent, at.x, at.y
		end
	end
end

-- A map place, for the arrow: { map, x, y } from 0 to 1.
local function MapPlace(place)
	if place.map then
		return place
	elseif place.m then
		return { map = place.m, x = place.mx / 100, y = place.my / 100 }
	end
end
Travel.MapPlace = MapPlace

local function Yards(a, b)
	if a.c ~= b.c then
		return nil
	end
	return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

-- Walking: the length of the way on the walking map (Nav.lua) once it is found, and until then as the crow
-- flies, which no way on foot is shorter than; so an order planned on it is checked by finding the ways it
-- takes, and planned again with them. Returns yards (nil: another continent) and whether the way is found.
local NEAR = 15 -- yards: so near, a straight line it is
local navVersion = 0 -- goes up as ways are found that times kept may use
-- The places whose walks the times kept use (hubs, and every place a way is worked out to): by the walking
-- map's spot numbers. A walk found between two of them makes those times old; one from where you stand
-- does not.
local relevant = {}
local function Relevant(spot)
	relevant[ns.Nav.SpotNumber(spot.x, spot.y, spot.z)] = true
end
local CLIMB = 6 -- yards of height between two spots that need a way found, however near: a lift's top and foot
local function Walk(a, b)
	local straight = Yards(a, b)
	local isLevel = not (a.z and b.z) or math.abs(a.z - b.z) < CLIMB
	if not straight or (straight <= NEAR and isLevel) or not ns.Nav.MayHave(a.c) then
		return straight, true, true
	end
	local known = ns.Nav.Known(a.c, a.x, a.y, a.z, b.x, b.y, b.z)
	if type(known) == "number" then
		return math.max(known, straight), true, true
	elseif known == false then -- no way on foot (a lift's top, an island): another way, or none
		return nil, true, true
	elseif known == "unknown" then -- a spot off the walking map, or too far to search: as the crow flies
		return straight, true, false -- (the search from the other end may yet tell)
	end
	return straight, false, false
end

-- Asks the walking map for the walking legs of ways not found yet. first: the arrow's own way. here: where
-- you stand, when the way starts there: as you walk, a way from that very spot is of no use a moment later
-- (the path arrow's own search goes from where you are), so only the legs on from there are asked for.
local function Find(way, first, here)
	local isMoving = here and IsPlayerMoving()
	for _, leg in ipairs(way and way.way or {}) do
		if leg.kind == "walk" and leg.from and not (isMoving and leg.from == here) then
			local _, isFound = Walk(leg.from, leg.to)
			if not isFound then
				ns.Nav.Want(leg.from.c, leg.from.x, leg.from.y, leg.from.z, leg.to.x, leg.to.y, leg.to.z, nil, first)
			end
		end
	end
end

-- A place in world yards, or nil when the game cannot place it (an instance).
local function Spot(place, name)
	local continent, x, y = World(place)
	if continent then
		return { c = continent, x = x, y = y, z = place.z, place = MapPlace(place), name = name }
	end
end
Travel.Spot = Spot

-- A value the game gives, or nil while it keeps it secret (in combat it may: one may not even be compared).
local function Readable(value)
	if value ~= nil and issecretvalue and issecretvalue(value) then
		return nil
	end
	return value
end
ns.Readable = Readable

function Travel.Here()
	local map = Readable(C_Map.GetBestMapForUnit("player"))
	local position = map and C_Map.GetPlayerMapPosition(map, "player")
	if not position then
		return nil
	end
	local x, y = Readable(position.x), Readable(position.y)
	if not x and position.GetXY then
		local gx, gy = position:GetXY()
		x, y = Readable(gx), Readable(gy)
	end
	if not (x and y) then
		return nil -- (secret: where you are is not known for now)
	end
	local spot = Spot({ map = map, x = x, y = y })
	local _, _, z, inst = UnitPosition("player")
	z, inst = Readable(z), Readable(inst)
	if spot and z and z ~= 0 and inst == spot.c then
		spot.z = z -- your height: the floor you are on, for the walking map
	elseif spot then
		spot.z = ns.Nav.Floor(spot.c, spot.x, spot.y) -- WoW Forever gives no height (0): your floor, followed as you go
	end
	return spot
end

-- Yards a second on foot or mounted, as the game says now; never less than walking. While the game keeps
-- it secret (in combat), as it last said.
local lastRun = 7
local function Speed()
	local _, run = GetUnitSpeed("player")
	run = Readable(run)
	if run then
		lastRun = run
	end
	return math.max(lastRun, 2.5)
end
Travel.Speed = Speed

local function Side()
	return UnitFactionGroup("player") == "Horde" and "H" or "A"
end

local function Account()
	JournalDB = JournalDB or {}
	JournalDB.flightTimes = JournalDB.flightTimes or {} -- ["from>to"] = seconds, timed on your own flights
	return JournalDB.flightTimes
end

local function Character()
	JournalCharDB = JournalCharDB or {}
	return JournalCharDB
end

-- Flight points

local nodeByName -- [name the flight map gives] = node
local function NodeByName(name)
	if not nodeByName then
		nodeByName = {}
		for id, node in pairs(ns.TRAVEL_NODES) do
			nodeByName[node[1]] = id
		end
	end
	return name and nodeByName[name]
end

-- Where to stand for a flight point: its flight master, as the book places them.
local masterAt
local function MasterAt(point)
	if not masterAt then
		masterAt = {}
		local points = Character().flights and Character().flights.points or {}
		for mapID, services in pairs(ns.SERVICES) do
			for _, service in ipairs(services) do
				local kind, name, x, y = unpack(service, 1, 4)
				local served = kind == "flight" and (points[name] or ns.FLIGHT_POINTS[name])
				if served and not masterAt[served] then
					masterAt[served] = { map = mapID, x = x / 100, y = y / 100, giver = name }
				end
			end
		end
	end
	return masterAt[point]
end

-- The flight points this character can fly from and to.
local function KnownNodes()
	local flights = Character().flights
	local known, side, list = flights and flights.known or {}, Side(), {}
	for id, node in pairs(ns.TRAVEL_NODES) do
		local name, nodeSide, place = node[1], node[2], node[3]
		if known[name] and (nodeSide == "" or nodeSide == side) then
			local master = MasterAt(name)
			local spot = master and Spot(master, master.giver) or Spot(place, name)
			if spot then
				spot.node, spot.point = id, name
				table.insert(list, spot)
			end
		end
	end
	table.sort(list, function(a, b)
		return a.node < b.node
	end)
	return list
end

local function FlightSeconds(from, to)
	local trip = from .. ">" .. to
	return Account()[trip] or ns.FLIGHT_TIMES[trip]
end

-- Timing your own flights: from leaving the ground to landing, by the flight points the game named.
local flight -- { from, to, start }
local function CurrentPoint()
	for index = 1, NumTaxiNodes and NumTaxiNodes() or 0 do
		if TaxiNodeGetType(index) == "CURRENT" then
			return TaxiNodeName(index)
		end
	end
end

if TakeTaxiNode then
	hooksecurefunc("TakeTaxiNode", function(index)
		local from, to = NodeByName(CurrentPoint()), NodeByName(TaxiNodeName(index))
		flight = from and to and { from = from, to = to } or nil
	end)
end

-- Bound to: where your Hearthstone takes you. The game names it but does not place it, so Journal
-- remembers where you stood when you were bound there, or where a Hearthstone last brought you.

local function Bind()
	local bind, name = Character().bind, GetBindLocation and GetBindLocation()
	return bind and name and bind.name == name and bind or nil
end

local function RememberBind()
	local here, name = Travel.Here(), GetBindLocation and GetBindLocation()
	if here and name then
		-- as Data/Travel.lua gives places: world yards, and the map in percent
		Character().bind = { name = name, c = here.c, x = here.x, y = here.y, m = here.place.map, mx = here.place.x * 100, my = here.place.y * 100 }
	end
end

local BIND_SPELLS = { [8690] = true, [556] = true } -- the Hearthstone, Astral Recall

-- Cooldowns. In combat the game keeps them secret: one may not even be compared. When the game tells, the
-- time it ends is kept ([key] = GetTime() when ready; 0: ready), and while it is secret that is used. One
-- never seen (secret since you logged in) counts as not ready: no way is planned on a teleport that may
-- not be there. A global cooldown (1.5 seconds or less, isSpell) does not count.
local readyAt = {}
local function IsSecret(value)
	return issecretvalue ~= nil and issecretvalue(value)
end
local function CooldownLeft(key, start, duration, isSpell)
	if IsSecret(start) or IsSecret(duration) then
		local at = readyAt[key]
		return at and math.max(0, at - GetTime()) or nil
	end
	if not start or start == 0 or (isSpell and (duration or 0) <= 1.5) then
		readyAt[key] = 0
		return 0
	end
	readyAt[key] = start + (duration or 0)
	return math.max(0, readyAt[key] - GetTime())
end

local function SpellReady(spellID)
	local start, duration
	if C_Spell and C_Spell.GetSpellCooldown then
		local info = C_Spell.GetSpellCooldown(spellID)
		start, duration = info and info.startTime, info and info.duration
	elseif GetSpellCooldown then
		start, duration = GetSpellCooldown(spellID)
	end
	return CooldownLeft("s" .. spellID, start, duration, true) == 0
end

-- Seconds till an item is ready (0: ready), or nil while the game keeps it secret and it was never seen.
function Travel.ItemCooldownLeft(itemID)
	local start, duration
	if C_Container and C_Container.GetItemCooldown then
		start, duration = C_Container.GetItemCooldown(itemID)
	end
	return CooldownLeft("i" .. itemID, start, duration, false)
end

local function ItemReady(itemID)
	return Travel.ItemCooldownLeft(itemID) == 0
end

-- The teleports open to you now, as legs from where you stand: { to, seconds, name, spell, item }.
-- Where a teleport lands and what it is called never change: kept, by the place it lands (the data's own
-- table, or the bind Journal remembers) and the spell. Each list is new; the spots in it are shared, never changed.
local landingOf = setmetatable({}, { __mode = "k" })
local spellNames = {}
local function Landing(to)
	local spot = landingOf[to]
	if spot == nil then
		spot = Spot(to) or false
		landingOf[to] = spot
		if spot then
			Relevant(spot) -- (the route's ways may start there)
		end
	end
	return spot or nil
end
local function SpellName(spellID)
	local name = spellNames[spellID]
	if not name then
		local info = C_Spell.GetSpellInfo and C_Spell.GetSpellInfo(spellID)
		name = info and info.name
		spellNames[spellID] = name
	end
	return name
end

local function Teleports()
	local list = {}
	for _, teleport in ipairs(ns.TELEPORTS) do
		local isBind = teleport.to == nil
		local isAllowed = ns.Setting(isBind and "routeHearth" or "routeTeleports")
		local to = isBind and Bind() or teleport.to
		local isOpen
		if teleport.item then
			isOpen = C_Item.GetItemCount(teleport.item) > 0 and (not teleport.equip or (C_Item.IsEquippedItem and C_Item.IsEquippedItem(teleport.item))) and ItemReady(teleport.item)
		else
			isOpen = IsPlayerSpell(teleport.spell) and SpellReady(teleport.spell) and (not teleport.reagent or C_Item.GetItemCount(teleport.reagent) > 0)
		end
		local spot = isAllowed and isOpen and to and Landing(to)
		if spot then
			local name = teleport.item and C_Item.GetItemNameByID(teleport.item) or SpellName(teleport.spell)
			table.insert(list, { to = spot, seconds = teleport.cast, name = name, spell = teleport.spell, item = teleport.item })
		end
	end
	return list
end

-- The network: hubs (flight points you have, docks, portals) and the legs between them that are not
-- walking. Built again when the flight points you have change.

local network, networkKey

local function SameSpot(a, b)
	return a.c == b.c and math.abs(a.x - b.x) < 1 and math.abs(a.y - b.y) < 1 and math.abs((a.z or 0) - (b.z or 0)) < 3
end

-- Whether the flight points you have are those the network was built for: by their ids, in a list used
-- again, so asking (each way worked out asks) makes nothing.
local builtIds, builtSide, idList = {}, nil, {}
local function SameNodes()
	local flights = Character().flights
	local known, side, count = flights and flights.known or {}, Side(), 0
	for id, node in pairs(ns.TRAVEL_NODES) do
		if known[node[1]] and (node[2] == "" or node[2] == side) then
			count = count + 1
			idList[count] = id
		end
	end
	for index = #idList, count + 1, -1 do
		idList[index] = nil
	end
	table.sort(idList)
	if side ~= builtSide or #builtIds ~= count then
		return false
	end
	for index = 1, count do
		if builtIds[index] ~= idList[index] then
			return false
		end
	end
	return true
end

local function Network()
	if network and SameNodes() then
		return network
	end
	builtSide = Side()
	builtIds = {}
	for index, id in ipairs(idList) do
		builtIds[index] = id
	end
	local known = KnownNodes()
	local ids = {}
	for _, node in ipairs(known) do
		table.insert(ids, node.node)
	end
	local key = Side() .. ":" .. table.concat(ids, ",")
	if network and networkKey == key then
		return network
	end
	local hubs, legs = {}, {} -- legs[from] = { { to, seconds, kind, name } }
	local function Hub(spot)
		for index, hub in ipairs(hubs) do
			if SameSpot(hub, spot) then
				return index
			end
		end
		Relevant(spot)
		table.insert(hubs, spot)
		legs[#hubs] = {}
		return #hubs
	end
	local byNode = {}
	for _, node in ipairs(known) do
		byNode[node.node] = Hub(node)
	end
	for from, a in pairs(byNode) do
		for to, b in pairs(byNode) do
			local seconds = from ~= to and FlightSeconds(from, to)
			if seconds then
				table.insert(legs[a], { to = b, seconds = seconds, kind = "fly", name = hubs[b].point })
			end
		end
	end
	local side = Side()
	for _, crossing in ipairs(ns.CROSSINGS) do
		local kind, crossingSide, from, to, seconds, wait = unpack(crossing, 1, 6)
		local a, b = (crossingSide == "" or crossingSide == side) and Spot(from), Spot(to)
		if a and b then
			local name = crossing.name or (b.place and ns.MapName(b.place.map)) or nil -- a landing on no map the game has: unnamed
			a.name, b.name = a.name or name, b.name or name
			table.insert(legs[Hub(a)], { to = Hub(b), seconds = seconds + wait, kind = kind, name = name })
		end
	end
	network, networkKey = { hubs = hubs, legs = legs, walks = {}, unfound = {} }, key
	return network
end

function Travel.Forget()
	network, networkKey, masterAt = nil, nil, nil
end

-- The quickest way from a place to each of the targets: seconds to each, and the way to each as
-- legs { kind, from, to, name }. withTeleports: a Hearthstone or teleport may start the way.
-- The search runs over the hubs (and teleport landings) only; each target is then reached on foot from
-- wherever is quickest: from the start, or from a hub. So many targets cost little more than a few.
-- Work too long for one frame (planning a long route, the times between its places) is done in
-- coroutines, a few milliseconds a frame: Pause lets the frame go on once this one has had its share.
-- Called anywhere else (the tests, a quick answer wanted at once), it does nothing.
local Clock = debugprofilestop or function() return 0 end
local sliced, sliceStart, sliceBudget = {}, 0, 0 -- [coroutine] = true
local function Pause()
	local co = coroutine.running()
	if co and sliced[co] and Clock() - sliceStart > sliceBudget then
		coroutine.yield()
	end
end
-- Runs a sliced coroutine for its share of this frame. Returns true once it is done; a fault is shown.
local function Slice(co, budget)
	sliced[co], sliceStart, sliceBudget = true, Clock(), ns.Nav.Share(budget)
	local ok, fault = coroutine.resume(co)
	ns.Nav.Spent(Clock() - sliceStart)
	if coroutine.status(co) ~= "dead" then
		return false
	end
	sliced[co] = nil
	if not ok then
		geterrorhandler()(fault)
	end
	return true
end

local WALK = { kind = "walk" } -- how a node is reached on foot (only read)
local function Ways(from, targets, withTeleports)
	local net = Network()
	local hubs, legs = net.hubs, net.legs
	local count = #hubs
	local nodes = {} -- hubs, then teleport landings
	for index = 1, count do
		nodes[index] = hubs[index]
	end
	local first = {} -- [node] = teleport leg from the start
	if withTeleports then
		for _, teleport in ipairs(Teleports()) do
			table.insert(nodes, teleport.to)
			first[#nodes] = teleport
		end
	end
	local speed = Speed()
	local total = #nodes
	-- Walking between hubs, and from hubs to places: kept with the network once the way is found.
	if net.version ~= navVersion then
		net.version, net.unfound, net.unfoundTo = navVersion, {}, {}
	end
	local walks, unfound = net.walks, net.unfound
	net.to = net.to or {}
	local function Between(u, v)
		if u > count or v > count then
			return (Walk(nodes[u], nodes[v]))
		end
		local key = u * 4096 + v
		if walks[key] ~= nil then
			return walks[key] or nil -- false: no way on foot
		elseif unfound[key] then
			return unfound[key]
		end
		local yards, _, isSure = Walk(nodes[u], nodes[v])
		if isSure then
			walks[key] = yards or false
		else
			unfound[key] = yards
		end
		return yards
	end
	-- kept by the place (its key made once, not for each hub) and then the hub
	local function ToTarget(u, target, to, unfoundTo)
		if u > count then
			return (Walk(nodes[u], target))
		elseif nodes[u].c ~= target.c then
			return nil
		end
		local known = to[u]
		if known ~= nil then
			return known or nil
		elseif unfoundTo[u] then
			return unfoundTo[u]
		end
		local yards, _, isSure = Walk(nodes[u], target)
		if isSure then
			to[u] = yards or false
		else
			unfoundTo[u] = yards
		end
		return yards
	end
	local best, before, how, done = {}, {}, {}, {}
	-- From the start: walking to every hub on this continent, and the teleports.
	for index = 1, total do
		local yards = Walk(from, nodes[index])
		best[index] = yards and yards / speed or math.huge
		how[index] = yards and WALK or nil
		if first[index] and first[index].seconds < best[index] then
			best[index] = first[index].seconds
			how[index] = { kind = "teleport", name = first[index].name, spell = first[index].spell, item = first[index].item }
		end
	end
	for _ = 1, total do
		Pause()
		local u, low = nil, math.huge
		for index = 1, total do
			if not done[index] and best[index] < low then
				u, low = index, best[index]
			end
		end
		if not u then
			break
		end
		done[u] = true
		local continent = nodes[u].c
		for v = 1, total do
			if not done[v] and nodes[v].c == continent then -- (no walk joins two continents)
				local yards = Between(u, v)
				local seconds = yards and low + yards / speed
				if seconds and seconds < best[v] then
					best[v], before[v], how[v] = seconds, u, WALK
				end
			end
		end
		for _, leg in ipairs(u <= count and legs[u] or {}) do
			local seconds = low + leg.seconds
			if seconds < best[leg.to] then
				best[leg.to], before[leg.to], how[leg.to] = seconds, u, leg -- (its kind and name)
			end
		end
	end
	local result = {}
	for index, target in ipairs(targets) do
		Pause()
		Relevant(target)
		local key = ("%.0f:%.0f:%.0f"):format(target.x, target.y, target.z or -9999)
		local to, unfoundTo = net.to[key], net.unfoundTo[key]
		if not to then
			to = {}
			net.to[key] = to
		end
		if not unfoundTo then
			unfoundTo = {}
			net.unfoundTo[key] = unfoundTo
		end
		local direct = Walk(from, target)
		local seconds, via = direct and direct / speed or math.huge, nil
		for u = 1, total do
			if best[u] < seconds then
				local yards = ToTarget(u, target, to, unfoundTo)
				if yards and best[u] + yards / speed < seconds then
					seconds, via = best[u] + yards / speed, u
				end
			end
		end
		local way = {}
		if via then
			table.insert(way, { kind = "walk", from = nodes[via], to = target })
			local at = via
			while at and how[at] do
				local step = how[at]
				table.insert(way, 1, { kind = step.kind, from = before[at] and nodes[before[at]] or from, to = nodes[at], name = step.name, spell = step.spell, item = step.item })
				at = before[at]
			end
		elseif direct then
			way[1] = { kind = "walk", from = from, to = target }
		end
		result[index] = { seconds = seconds, way = way }
	end
	return result
end

-- The first thing to do on the way to a place: { place for the arrow, text, kind }. Walking legs that
-- end where you stand are passed.
function Travel.NextStep(target)
	local here = Travel.Here()
	local to = target and Spot(target)
	if not (here and to) then
		return nil
	end
	local way = Ways(here, { to }, true)[1]
	Find(way, true, here)
	if way.seconds == math.huge then
		return nil
	end
	local legs = way.way
	local index = 1
	while legs[index] and legs[index].kind == "walk" and legs[index + 1] and (Yards(here, legs[index].to) or math.huge) <= ARRIVED do
		index = index + 1
	end
	local leg = legs[index]
	if not leg or (leg.kind == "walk" and not legs[index + 1]) then
		return { place = MapPlace(target), kind = "walk", seconds = way.seconds }
	end
	if leg.kind == "walk" then -- to a flight master, a dock or a portal first: the next leg says why
		local after = legs[index + 1]
		return { place = leg.to.place, kind = after.kind, name = after.name, at = leg.to.name, seconds = way.seconds }
	end
	-- Standing at the flight master: the arrow stays on them till you are in the air (landing: where
	-- it goes then), and the flight map shows where to fly.
	if leg.kind == "fly" and leg.from and leg.from.place then
		return { place = leg.from.place, kind = "fly", name = leg.name, at = leg.from.name, seconds = way.seconds, isHere = true, landing = leg.to.place }
	end
	-- Standing where it starts: a crossing, or a teleport from here.
	return { place = leg.to.place or MapPlace(target), kind = leg.kind, name = leg.name, seconds = way.seconds, isHere = true, spell = leg.spell, item = leg.item }
end

-- The whole quickest way from where you stand to a place: { seconds, way = { legs } }.
function Travel.Way(target)
	return Ways(Travel.Here(), { Spot(target) }, true)[1]
end

-- What the step says in the tracker.
function Travel.StepText(step)
	if not step then
		return nil
	end
	local kind, name = step.kind, step.name
	if kind == "fly" then
		if step.isAirborne then
			return ("Flying to %s"):format(name)
		end
		return ("Fly from %s to %s"):format(step.at or "the flight master", name)
	elseif kind == "lift" then
		return name and ("Take the lift: %s"):format(name) or "Take the lift"
	elseif kind == "boat" or kind == "zeppelin" or kind == "tram" then
		return name and name ~= "" and ("Take the %s to %s"):format(kind, name) or ("Take the %s"):format(kind)
	elseif kind == "portal" then
		return name
	elseif kind == "teleport" then
		return ("Use %s"):format(name)
	end
end

-- The route

-- How long from each stop to each other, kept for stops that stay: [key][key] = seconds.
local between, betweenKey, betweenCount = {}, nil, 0 -- [spot key] = { ways = { [spot key] = way }, version }

-- Whoever listens is told when times change: ways found on the walking map (isNew false: the order is
-- improved on them), or times between places worked out in the background (isNew true: planned anew).
-- At most once a second.
local listeners, isTelling, tellNew, navChanged = {}, false, false, false
function Travel.OnChange(f)
	table.insert(listeners, f)
end
local function Tell(isNew)
	tellNew = tellNew or isNew
	if isTelling then
		return
	end
	isTelling = true
	C_Timer.After(1, function()
		local wasNew = tellNew
		isTelling, tellNew = false, false
		if navChanged then -- the times kept are looked at again: rows asked for again are worked out anew
			navChanged, navVersion = false, navVersion + 1
		end
		for _, f in ipairs(listeners) do
			f(wasNew)
		end
	end)
end
-- A way found between places the route goes by: times kept may change, so the route is ordered again.
-- One from where you stood a moment ago, as you walk (the path arrow's own), changes nothing kept: no
-- one is told. Standing still, one from where you stand may change what the tracker says: it is told.
ns.Nav.OnFound(function(_, a, b)
	if relevant[a] and relevant[b] then
		navChanged = true
		Tell(false)
	elseif not IsPlayerMoving() then
		Tell(false)
	end
end)

local FAR = 1e7 -- seconds: a place no way known reaches (a sum of them stays a number)

local function SpotKey(spot)
	return ("%d:%.0f:%.0f:%.0f"):format(spot.c, spot.x, spot.y, spot.z or -9999)
end

-- Planning a long route takes longer than a frame may: it is sliced, and the tracker shows the last
-- order meanwhile.
local PLAN_BUDGET = 4 -- milliseconds a frame
local BACKGROUND_BUDGET = 1.5 -- milliseconds a frame for a plan only bettered as you walk: begun the frame after
local planBudget = PLAN_BUDGET
local planCo, planDone, planResult, planStops = nil, nil, nil, nil
local planFrame = CreateFrame("Frame")
local function Resume()
	local co = planCo
	if not Slice(co, planBudget) then
		return false
	end
	planCo = nil
	planFrame:SetScript("OnUpdate", nil)
	local done, result = planDone, planResult or { planStops, nil } -- a fault (shown): the stops as given
	planDone, planResult, planStops = nil, nil, nil
	done(result[1], result[2])
	return true
end

-- Rows of times worked out in the background: a few milliseconds a frame, so a route of many places
-- never stops the game. Until a row is there, its times are a bound that is surely possible: walking
-- straight there, or going by where you stand.
local ROW_BUDGET = 3 -- milliseconds a frame
local rowQueue, rowQueued = {}, {}
local rowFrame, rowCo = CreateFrame("Frame"), nil
local hadMissing = false
local function WorkRows()
	while rowQueue[1] do
		local job = table.remove(rowQueue, 1)
		rowQueued[job.key] = nil
		local row, version = between[job.key], navVersion
		-- stale (new walks found): worked out anew, the old times used till then
		local ways = (row and row.version == version) and row.ways or {}
		local targets, keys = {}, {}
		for n, key in ipairs(job.keys) do
			if not ways[key] then
				targets[#targets + 1], keys[#keys + 1] = job.spots[n], key
			end
		end
		if targets[1] then
			for n, way in ipairs(Ways(job.spot, targets, false)) do
				ways[keys[n]] = way
			end
		end
		if not between[job.key] then
			betweenCount = betweenCount + 1
		end
		between[job.key] = { ways = ways, version = version }
		Pause()
	end
end
local function FillRows()
	rowCo = rowCo or coroutine.create(WorkRows)
	if not Slice(rowCo, ROW_BUDGET) then
		return
	end
	rowCo = nil
	rowFrame:SetScript("OnUpdate", nil)
	local isNew = hadMissing
	hadMissing = false
	Tell(isNew)
end
local function QueueRow(key, spot, isMissing, spots, keys)
	hadMissing = hadMissing or isMissing
	local job = rowQueued[key]
	if not job then
		job = { key = key, spot = spot }
		rowQueued[key] = job
		rowQueue[#rowQueue + 1] = job
	end
	job.spots, job.keys = spots, keys
	rowFrame:SetScript("OnUpdate", FillRows)
end

-- All rows worked out at once (the tests; nothing in the game waits for it).
function Travel.FillRows()
	while rowQueue[1] or rowCo do
		FillRows()
	end
end

-- spots: every place any stop may be done at. Returns seconds from where you stand to each, seconds[i][j]
-- between them, and the ways themselves; the ways of rows not yet worked out are a walk straight there.
-- The times between the places do not hang on where you stand: once every row is there and up to date,
-- they are kept, and as you walk only the times from you are worked out again. (Kept for these places
-- with these rows: new ways found on the walking map, or other places, and they are made anew.)
local keptTable = {} -- { sig, version, key, seconds, ways }
local function Table(here, spots)
	local key = networkKey
	if betweenKey ~= key or betweenCount > MAX_ROWS then
		between, betweenKey, betweenCount = {}, key, 0
		rowQueue, rowQueued, rowCo = {}, {}, nil
	end
	local keys = {}
	for index, spot in ipairs(spots) do
		keys[index] = SpotKey(spot)
	end
	local start, startWays = {}, Ways(here, spots, true)
	for index, way in ipairs(startWays) do
		start[index] = math.min(way.seconds, FAR)
	end
	local sig = table.concat(keys, ",")
	if key and keptTable.sig == sig and keptTable.version == navVersion and keptTable.key == key then
		return start, keptTable.seconds, startWays, keptTable.ways
	end
	local isWhole = true -- every row there, and up to date
	local back -- by where you stand: from each place to here, then on (without a teleport: one may be used once)
	local seconds, ways = {}, {}
	for i, spot in ipairs(spots) do
		Pause()
		local row = between[keys[i]]
		local isMissing = not row
		seconds[i], ways[i] = {}, {}
		for j = 1, #spots do
			local way = row and row.ways[keys[j]]
			if not way then
				isMissing = true
				if not back then
					back = {}
					for n, w in ipairs(Ways(here, spots, false)) do
						back[n] = math.min(w.seconds, FAR)
					end
				end
				local walk = i == j and 0 or Walk(spot, spots[j])
				local bound = math.min(walk and walk / Speed() or FAR, back[i] + back[j])
				way = { seconds = bound, way = walk and { { kind = "walk", from = spot, to = spots[j] } } or {} }
			end
			seconds[i][j], ways[i][j] = math.min(way.seconds, FAR), way
		end
		if isMissing then
			isWhole = false
			QueueRow(keys[i], spot, true, spots, keys)
		elseif row.version ~= navVersion then
			isWhole = false
			QueueRow(keys[i], spot, false, spots, keys)
		end
	end
	keptTable = isWhole and key and { sig = sig, version = navVersion, key = key, seconds = seconds, ways = ways } or {}
	return start, seconds, startWays, ways
end

-- The stops' places, one list: nodes[n] = { stop, spot, place, exit }; each stop's options = its node
-- numbers. A node with an exit is two places done one straight after the other (an escort: picked up
-- at its giver, done where it leads): it is entered at its spot and left at its exit.
-- spots: every place, each once; nodes[n].enter, .leave: their numbers in it.
local function Nodes(stops)
	local nodes, spots, options, byKey = {}, {}, {}, {}
	local function SpotIndex(spot)
		local key = SpotKey(spot)
		if not byKey[key] then
			spots[#spots + 1] = spot
			byKey[key] = #spots
		end
		return byKey[key]
	end
	for index, stop in ipairs(stops) do
		options[index] = {}
		for _, option in ipairs(stop.options or { { spot = stop.spot, place = stop.place } }) do
			local node = { stop = index, spot = option.spot, place = option.place, exit = option.exit }
			node.enter = SpotIndex(option.spot)
			node.leave = option.exit and SpotIndex(option.exit.spot) or node.enter
			nodes[#nodes + 1] = node
			table.insert(options[index], #nodes)
		end
	end
	return nodes, spots, options
end

-- From the places' times to the nodes': seconds from where you stand to each node done, and from each
-- node left to the next done (a node with an exit counts the way between its two places).
-- Those between nodes are kept with the places' times they come from (Table's, kept as you walk).
local keptTimes = {} -- { seconds, sig, nodeSeconds }
local function NodeTimes(nodes, start, seconds)
	local nodeStart, nodeSeconds, parts = {}, {}, {}
	for a, node in ipairs(nodes) do
		local inner = node.leave ~= node.enter and seconds[node.enter][node.leave] or 0
		node.inner = inner
		nodeStart[a] = math.min(start[node.enter] + inner, FAR)
		parts[a] = node.enter * 65536 + node.leave
	end
	local sig = table.concat(parts, ",")
	if keptTimes.seconds == seconds and keptTimes.sig == sig then
		return nodeStart, keptTimes.nodeSeconds
	end
	for a, from in ipairs(nodes) do
		Pause()
		nodeSeconds[a] = {}
		for b, to in ipairs(nodes) do
			nodeSeconds[a][b] = math.min(seconds[from.leave][to.enter] + to.inner, FAR)
		end
	end
	keptTimes = { seconds = seconds, sig = sig, nodeSeconds = nodeSeconds }
	return nodeStart, nodeSeconds
end

-- The quickest order Journal finds, choosing for each stop which of its places to do it at: each stop
-- put in where, and at the place, it adds least; then each taken out and put back where it adds least,
-- while that saves time. A stop never goes before one it must follow. fixed: { stop, node } kept first.
-- order is a list of { stop, node }.
local SEGMENT = 3 -- stops at most moved together: a pick-up with what it leads to
local function Plan(stops, options, start, seconds, fixed, insertOrder, initial)
	local order = {}
	local byKey = {}
	for index, stop in ipairs(stops) do
		byKey[stop.key] = index
	end
	local before = {} -- [stop] = { stops that must come before it }
	local afterOf = {} -- [stop] = { stops that must come after it }
	for index, stop in ipairs(stops) do
		before[index], afterOf[index] = before[index] or {}, afterOf[index] or {}
		for _, key in ipairs(stop.after or {}) do
			local other = byKey[key]
			if other and other ~= index then
				table.insert(before[index], other)
				afterOf[other] = afterOf[other] or {}
				table.insert(afterOf[other], index)
			end
		end
	end
	local function Leg(a, b) -- seconds from node a (nil: where you stand) to node b (nil: the end)
		if not b then
			return 0
		end
		return a and seconds[a][b] or start[b]
	end
	-- Where a stop may go: after every stop it must follow, before every stop that must follow it.
	local at = {} -- [stop] = its position now (one table, filled again each time)
	local function Bounds(s)
		for index = 1, #stops do
			at[index] = nil
		end
		for position, entry in ipairs(order) do
			at[entry[1]] = position
		end
		local lo, hi = 1, #order + 1
		for _, other in ipairs(before[s]) do
			if at[other] then
				lo = math.max(lo, at[other] + 1)
			end
		end
		for _, other in ipairs(afterOf[s]) do
			if at[other] then
				hi = math.min(hi, at[other])
			end
		end
		if fixed and s ~= fixed[1] then
			lo = math.max(lo, 2)
		end
		return lo, hi
	end
	local function Best(s)
		local lo, hi = Bounds(s)
		local bestPosition, bestNode, bestDelta
		if lo > hi then -- its musts cannot all be kept (a stop fixed first needs another): last
			lo = #order + 1
			hi = lo
		end
		local nodes = (fixed and s == fixed[1]) and { fixed[2] } or options[s]
		for position = lo, hi do
			local prev = order[position - 1] and order[position - 1][2]
			local nextNode = order[position] and order[position][2]
			local base = Leg(prev, nextNode)
			for _, node in ipairs(nodes) do
				local delta = Leg(prev, node) + Leg(node, nextNode) - base
				if not bestDelta or delta < bestDelta then
					bestPosition, bestNode, bestDelta = position, node, delta
				end
			end
		end
		return bestPosition, bestNode, bestDelta
	end
	local placed = {}
	local function Put(s)
		if placed[s] then
			return
		end
		placed[s] = true -- a loop of musts cannot recurse forever
		for _, other in ipairs(before[s]) do
			Put(other)
		end
		Pause()
		local position, node = Best(s)
		table.insert(order, position, { s, node })
	end
	if initial then -- the last order, to improve: the one fixed first, if any, moved to the front
		for _, entry in ipairs(initial) do
			if not (fixed and entry[1] == fixed[1]) then
				order[#order + 1] = { entry[1], entry[2] }
			end
		end
		if fixed then
			table.insert(order, 1, { fixed[1], fixed[2] })
		end
	else
		if fixed then
			placed[fixed[1]] = true
			order[1] = { fixed[1], fixed[2] }
		end
		for _, s in ipairs(insertOrder) do
			Put(s)
		end
	end
	local function Total()
		local total, prev = 0, nil
		for _, entry in ipairs(order) do
			total = total + Leg(prev, entry[2])
			prev = entry[2]
		end
		return total
	end
	-- Moves: a stop taken out and put back where, and at the place, it adds least; or a run of up to
	-- SEGMENT stops in a row moved together, as they are, so a pick-up can go earlier with its goals.
	local function Move(position, length)
		local block = {}
		for _ = 1, length do
			block[#block + 1] = table.remove(order, position)
		end
		local prev = order[position - 1] and order[position - 1][2]
		local nextNode = order[position] and order[position][2]
		local inside = 0
		for i = 2, length do
			inside = inside + Leg(block[i - 1][2], block[i][2])
		end
		local saved = Leg(prev, block[1][2]) + inside + Leg(block[length][2], nextNode) - Leg(prev, nextNode)
		if length == 1 then
			local to, node, added = Best(block[1][1])
			if to and added < saved - 0.5 then
				table.insert(order, to, { block[1][1], node })
				return true
			end
		else
			local lo, hi = 1, #order + 1
			for _, entry in ipairs(block) do
				local a, b = Bounds(entry[1])
				lo, hi = math.max(lo, a), math.min(hi, b)
			end
			local bestTo, bestAdded
			for to = lo, hi do
				if to ~= position then
					local p = order[to - 1] and order[to - 1][2]
					local n = order[to] and order[to][2]
					local added = Leg(p, block[1][2]) + inside + Leg(block[length][2], n) - Leg(p, n)
					if not bestAdded or added < bestAdded then
						bestTo, bestAdded = to, added
					end
				end
			end
			if bestTo and bestAdded < saved - 0.5 then
				for i = length, 1, -1 do
					table.insert(order, bestTo, block[i])
				end
				return true
			end
		end
		for i = length, 1, -1 do
			table.insert(order, position, block[i])
		end
		return false
	end
	for _ = 1, MOVES do
		local better = false
		for length = 1, SEGMENT do
			for position = fixed and 2 or 1, #order - length + 1 do
				Pause()
				better = Move(position, length) or better
			end
		end
		if not better then
			break
		end
	end
	return order, Total()
end

-- Plans from a few beginnings (stops put in as given, the farthest first, the nearest first) and keeps the
-- quickest: one beginning can leave the moves in a corner another does not.
local function BestPlan(stops, options, start, seconds, fixed, initial)
	if initial then
		return Plan(stops, options, start, seconds, fixed, nil, initial)
	end
	local nearest = {}
	for s, list in ipairs(options) do
		nearest[s] = math.huge
		for _, node in ipairs(list) do
			nearest[s] = math.min(nearest[s], start[node])
		end
	end
	local given, far, near = {}, {}, {}
	for s = 1, #stops do
		given[s], far[s], near[s] = s, s, s
	end
	table.sort(far, function(a, b)
		return nearest[a] > nearest[b]
	end)
	table.sort(near, function(a, b)
		return nearest[a] < nearest[b]
	end)
	local bestOrder, bestCost
	for _, insertOrder in ipairs({ given, far, near }) do
		local order, cost = Plan(stops, options, start, seconds, fixed, insertOrder)
		if not bestCost or cost < bestCost - 0.5 then
			bestOrder, bestCost = order, cost
		end
	end
	return bestOrder, bestCost
end

-- In your own order: only where each stop is done is chosen, the quickest way through them all.
local function InYourOrder(options, start, seconds)
	local best, from = {}, {} -- best[position][node] = seconds to there, from[position][node] = the node before
	for position, list in ipairs(options) do
		Pause()
		best[position], from[position] = {}, {}
		for _, node in ipairs(list) do
			if position == 1 then
				best[1][node] = start[node]
			else
				for _, prev in ipairs(options[position - 1]) do
					local total = best[position - 1][prev] + seconds[prev][node]
					if not best[position][node] or total < best[position][node] then
						best[position][node], from[position][node] = total, prev
					end
				end
			end
		end
	end
	local last, cost = nil, nil
	for node, total in pairs(best[#options] or {}) do
		if not cost or total < cost then
			last, cost = node, total
		end
	end
	local order = {}
	for position = #options, 1, -1 do
		order[position] = { position, last }
		last = from[position][last]
	end
	return order, cost or 0
end

-- Orders the route's stops: by itself (auto), or as you put them (manual: in the order given), and chooses
-- where each is done when it can be done in more than one place (any of a creature's areas, any of the
-- towns a giver stands in). current: { key, spot } of the stop the arrow is on, kept first and where it is
-- unless leaving it saves more than KEEP seconds. previous: the stops as last ordered, when only where you
-- stand has changed: that order is improved, not planned anew (quick enough to do as you walk).
-- Returns the stops in order, each with the spot and place chosen, and the seconds it all takes.
-- With done, it is planned a little each frame and done(stops, seconds) called at the end. Returns true
-- if that was at once, false if it is under way; nil if another plan is under way (let finish: done is
-- not called, ask again later).
local function Order(here, stops, isManual, current, previous)
	local nodes, spots, options = Nodes(stops)
	local spotStart, spotSeconds, startWays, ways = Table(here, spots)
	local start, seconds = NodeTimes(nodes, spotStart, spotSeconds)
	local order, cost
	if isManual then
		order, cost = InYourOrder(options, start, seconds)
	else
		local initial
		if previous and #previous == #stops then
			local byKey = {}
			for index, stop in ipairs(stops) do
				byKey[stop.key] = index
			end
			initial = {}
			for _, old in ipairs(previous) do
				local index = byKey[old.key]
				for _, node in ipairs(index and options[index] or {}) do
					if SpotKey(nodes[node].spot) == old.spotKey then
						initial[#initial + 1] = { index, node }
					end
				end
			end
			if #initial ~= #stops then
				initial = nil -- not the same stops: planned anew
			end
		end
		order, cost = BestPlan(stops, options, start, seconds, nil, initial)
		local fixed
		for index, stop in ipairs(stops) do
			if current and stop.key == current.key then
				for _, node in ipairs(options[index]) do
					if SpotKey(nodes[node].spot) == current.spot then
						fixed = { index, node }
					end
				end
			end
		end
		if fixed and not (order[1][1] == fixed[1] and order[1][2] == fixed[2]) then
			local kept, keptCost = BestPlan(stops, options, start, seconds, fixed, initial)
			if keptCost <= cost + KEEP then
				order, cost = kept, keptCost
			end
		end
	end
	local sorted = {}
	for position, entry in ipairs(order) do
		local stop, node = stops[entry[1]], nodes[entry[2]]
		local chosen = {}
		for k, v in pairs(stop) do
			chosen[k] = v
		end
		chosen.spot, chosen.place, chosen.spotKey, chosen.exit = node.spot, node.place, SpotKey(node.spot), node.exit
		sorted[position] = chosen
	end
	-- the ways this order takes, found on the walking map: then it is ordered again on them
	ns.Nav.Clear()
	for position, entry in ipairs(order) do
		local node = nodes[entry[2]]
		local before = order[position - 1] and nodes[order[position - 1][2]]
		Find(before and ways[before.leave][node.enter] or startWays[node.enter], nil, here)
		if node.leave ~= node.enter then
			Find(ways[node.enter][node.leave])
		end
	end
	return sorted, cost < FAR and cost or nil
end

-- isBackground: only where you stand changed (the order bettered as you walk): nothing waits for it, so
-- it begins the frame after and takes a smaller share of each, never adding to the frame that asked.
function Travel.Order(stops, isManual, current, previous, done, isBackground)
	local here = Travel.Here()
	if not (here and stops[1]) then
		if done then
			done(stops, nil)
			return true
		end
		return stops, nil
	end
	if not done then
		return Order(here, stops, isManual, current, previous)
	end
	if planCo and planBudget == BACKGROUND_BUDGET and not isBackground then
		sliced[planCo] = nil
		planCo, planDone, planResult, planStops = nil, nil, nil, nil -- one only bettered as you walked: what you asked for now goes first
		planFrame:SetScript("OnUpdate", nil)
	end
	if planCo then
		return nil
	end
	planCo = coroutine.create(function()
		planResult = { Order(here, stops, isManual, current, previous) }
	end)
	planDone, planStops = done, stops
	planBudget = isBackground and BACKGROUND_BUDGET or PLAN_BUDGET
	if not isBackground and Resume() then
		return true
	end
	planFrame:SetScript("OnUpdate", Resume)
	return false
end

-- A plan under way, not yet done.
function Travel.IsPlanning()
	return planCo ~= nil
end

function Travel.IsHere(place, yards)
	local here, there = Travel.Here(), place and Spot(place)
	local gap = here and there and Yards(here, there)
	return gap ~= nil and gap <= (yards or ARRIVED)
end

-- Events: your own flight times, and where your Hearthstone takes you.

local isHearthing -- a Hearthstone or Astral Recall cast, not yet landed
local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event, unit, _, spellID)
	if event == "PLAYER_CONTROL_LOST" then
		if flight and not flight.start then
			C_Timer.After(0.5, function() -- the game says it is a flight a moment after
				if flight and UnitOnTaxi("player") then
					flight.start = GetTime()
				end
			end)
		end
	elseif event == "PLAYER_CONTROL_GAINED" then
		if flight and flight.start and not UnitOnTaxi("player") then
			local seconds = math.floor(GetTime() - flight.start + 0.5)
			local node, here = ns.TRAVEL_NODES[flight.to], Travel.Here()
			local landed = node and here and Yards(here, node[3])
			if seconds > 5 and landed and landed <= LANDED then -- not a flight cut short
				Account()[flight.from .. ">" .. flight.to] = seconds
				Travel.Forget()
			end
		end
		flight = nil
	elseif event == "HEARTHSTONE_BOUND" then
		RememberBind()
	elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
		if unit == "player" and BIND_SPELLS[spellID] then
			isHearthing = true -- where it brings you: once there, in a moment or after a loading screen
			C_Timer.After(3, function()
				if isHearthing and Travel.Here() then
					isHearthing = nil
					RememberBind()
				end
			end)
		end
	elseif event == "PLAYER_ENTERING_WORLD" then
		if isHearthing then
			C_Timer.After(1, function()
				isHearthing = nil
				RememberBind()
			end)
		end
	elseif event == "TAXIMAP_OPENED" then
		Travel.Forget() -- the flight points you have may have changed
	end
end)
for _, event in ipairs({ "PLAYER_CONTROL_LOST", "PLAYER_CONTROL_GAINED", "HEARTHSTONE_BOUND", "UNIT_SPELLCAST_SUCCEEDED", "TAXIMAP_OPENED", "PLAYER_ENTERING_WORLD" }) do
	events:RegisterEvent(event)
end
