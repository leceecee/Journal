-- Walking paths on the walking map (navmesh) of WoW Forever: where you can walk, round buildings, rocks,
-- cliffs and water, up stairs and ramps. The map is forever-db's ForeverDB_Nav (github.com/foreverfraddons/
-- forever-db, GPL-3.0), built from the game's own world files with Recast; Journal carries its own copy in
-- three load-on-demand addons (tools/fetch_nav.py): Journal_Nav_EasternKingdoms, Journal_Nav_Kalimdor and
-- Journal_Nav_Instances, each loaded the first time a path is wanted there. This reader follows forever-db's
-- reference reader (tools/navmesh/NavMesh_reference.lua, EyeKneed's, "copy it freely"): its tile format,
-- A* and string pulling, with the hand-made links (tower stairs, bridge ends) its README describes.
-- Searches run a few milliseconds a frame, so a long one never stalls the game; lengths are kept.
local _, ns = ...

local Nav = {}
ns.Nav = Nav

local ADDONS = { [0] = "Journal_Nav_EasternKingdoms", [1] = "Journal_Nav_Kalimdor" } -- any other map: Journal_Nav_Instances
local BUDGET = 4 -- milliseconds a frame for searching
local MAX_TILES = 60 -- tiles kept unpacked (about 0.4 MB each), the least used go first
local MAX_NODES = 40000 -- polygons looked at before a search gives up
local COST = { [1] = 1, [2] = 3, [3] = 1 } -- per yard: ground, deep water (swimming), road
local LINK_SNAP = 4 -- yards between a link's end and the floor it joins
local KEY = 2 -- yards: spots this close count as the same, for the lengths kept

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local DEC = {}
for k = 1, 64 do
	DEC[B64:byte(k)] = k - 1
end
local byte, floor, sqrt, huge, abs, min, max = string.byte, math.floor, math.sqrt, math.huge, math.abs, math.min, math.max

-- The data

local tried = {}
local function Data(inst)
	local d = JournalNav and JournalNav[inst]
	if d then
		return d
	end
	local addon = ADDONS[inst] or "Journal_Nav_Instances"
	if tried[addon] or InCombatLockdown() then -- a big file: never loaded in a fight
		return nil
	end
	tried[addon] = true
	local Load = C_AddOns and C_AddOns.LoadAddOn or LoadAddOn
	if Load then
		pcall(Load, addon)
	end
	return JournalNav and JournalNav[inst]
end

-- Heights: the game says where a creature or object stands on the map, never how high; forever-db's spawn
-- heights do. [inst] = { [cell] = { x, y, z, ... } }, made the first time a map's heights are wanted.
local CELL = 16 -- yards
local NEAR_SPAWN = 4 -- yards from a spawn that take its height
local heightCells = {}
local Pause -- (below: lets the frame go on, in the search under way)
local function HeightCells(inst)
	if heightCells[inst] == nil then
		local list = Data(inst) and JournalNavHeights and JournalNavHeights[inst]
		local cells = false
		if list then
			cells = {}
			for i = 1, #list - 2, 3 do
				if i % 6144 == 1 then
					Pause() -- (in the search under way: the first time, sorting a continent's spawns takes a while)
				end
				local key = floor(list[i] / CELL) * 4096 + floor(list[i + 1] / CELL)
				local cell = cells[key] or {}
				cells[key] = cell
				cell[#cell + 1], cell[#cell + 2], cell[#cell + 3] = list[i], list[i + 1], list[i + 2]
			end
		end
		heightCells[inst] = cells
	end
	return heightCells[inst] or nil
end

-- The height of what stands at a spot (a quest giver, an herb), or nil when nothing known stands there.
function Nav.Height(inst, x, y)
	local cells = HeightCells(inst)
	if not cells then
		return nil
	end
	local best, z = NEAR_SPAWN * NEAR_SPAWN, nil
	local cx, cy = floor(x / CELL), floor(y / CELL)
	for dx = -1, 1 do
		for dy = -1, 1 do
			local cell = cells[(cx + dx) * 4096 + cy + dy]
			for i = 1, cell and #cell or 0, 3 do
				local d = (cell[i] - x) ^ 2 + (cell[i + 1] - y) ^ 2
				if d <= best then
					best, z = d, cell[i + 2]
				end
			end
		end
	end
	return z
end

-- Whether a map has a walking map, loading it if need be.
function Nav.Has(inst)
	return Data(inst) ~= nil
end

-- Whether a map's walking map is known not to be there (no addon, or no such map).
local function Missing(inst)
	local addon = ADDONS[inst] or "Journal_Nav_Instances"
	return tried[addon] and not (JournalNav and JournalNav[inst])
end

local function Num(s, p, n)
	local v, m = 0, 1
	for k = 0, n - 1 do
		v = v + DEC[byte(s, p + k)] * m
		m = m * 64
	end
	return v
end

local function TileKey(tx, ty)
	return tx * 64 + ty
end
-- a polygon's id: tile key * 65536 + polygon (some tiles have more than 4,095 polygons)

-- The search under way runs a few milliseconds a frame: Pause lets the frame go on once its share is
-- spent. Anywhere else (a floor, a height wanted at once; the tests) it does nothing.
local workerCo, frameStart, frameBudget = nil, 0, BUDGET
function Pause()
	if workerCo and coroutine.running() == workerCo and debugprofilestop() - frameStart > frameBudget then
		coroutine.yield()
	end
end

local function Decode(inst, tx, ty)
	local d = Data(inst)
	local s = d and d.tiles[tx .. "_" .. ty]
	if not s then
		return false
	end
	local T = d.tile
	local X1, Y1 = d.o - ty * T, d.o - tx * T
	local nv, np, zb = Num(s, 1, 3), Num(s, 4, 3), Num(s, 7, 3) - 2048
	local iw = nv > 4095 and 3 or 2
	local p = 10
	local vx, vy, vz = {}, {}, {}
	for k = 1, nv do
		if k % 512 == 0 then
			Pause()
		end
		local b1, b2, b3, b4, b5, b6, b7 = byte(s, p, p + 6) -- (as Num: six bits a character, the lowest first)
		vx[k] = X1 - (DEC[b1] + DEC[b2] * 64) / 2
		vy[k] = Y1 - (DEC[b3] + DEC[b4] * 64) / 2
		vz[k] = zb + (DEC[b5] + DEC[b6] * 64 + DEC[b7] * 4096) / 2
		p = p + 7
	end
	local pa, ps, pn, pi = {}, {}, {}, {}
	local cx, cy, cz = {}, {}, {}
	local edge, ne, bucket = {}, {}, {}
	local BS = T / 16
	local nPi = 0 -- (#pi)
	for k = 1, np do
		if k % 64 == 0 then
			Pause()
		end
		local h = DEC[byte(s, p)]
		p = p + 1
		local area, n = h % 4, floor(h / 4) + 3
		pa[k], ps[k], pn[k] = area, nPi + 1, n
		local sx, sy, sz = 0, 0, 0
		local x0, x1, y0, y1 = huge, -huge, huge, -huge
		for _ = 1, n do
			local b1, b2, b3 = byte(s, p, p + iw - 1)
			local v = DEC[b1] + DEC[b2] * 64 + (b3 and DEC[b3] * 4096 or 0) + 1
			p = p + iw
			nPi = nPi + 1
			pi[nPi] = v
			local x, y = vx[v], vy[v]
			sx, sy, sz = sx + x, sy + y, sz + vz[v]
			if x < x0 then x0 = x end
			if x > x1 then x1 = x end
			if y < y0 then y0 = y end
			if y > y1 then y1 = y end
		end
		cx[k], cy[k], cz[k] = sx / n, sy / n, sz / n
		for j = 1, n do -- neighbours inside the tile: the same edge
			local slot = ps[k] + j - 1
			local a, b = pi[slot], pi[ps[k] + (j % n)]
			local ek = a < b and a * 65536 + b or b * 65536 + a
			local o = edge[ek]
			if o then
				ne[slot] = floor(o / 8)
				ne[ps[floor(o / 8)] + (o % 8)] = k
				edge[ek] = nil
			else
				ne[slot] = 0
				edge[ek] = k * 8 + (j - 1)
			end
		end
		for r = max(0, floor((X1 - x1) / BS)), min(15, floor((X1 - x0) / BS)) do -- 16 x 16 buckets a tile
			for q = max(0, floor((Y1 - y1) / BS)), min(15, floor((Y1 - y0) / BS)) do
				local bk = r * 16 + q
				local list = bucket[bk]
				if not list then
					list = {}
					bucket[bk] = list
				end
				list[#list + 1] = k
			end
		end
	end
	return { inst = inst, tx = tx, ty = ty, X1 = X1, Y1 = Y1, T = T, vx = vx, vy = vy, vz = vz, pa = pa, ps = ps, pn = pn,
		pi = pi, cx = cx, cy = cy, cz = cz, ne = ne, bucket = bucket, np = np, cross = {}, links = {} }
end

local tiles, used, nUsed, clock = {}, {}, 0, 0
local function Tile(inst, tx, ty)
	tiles[inst] = tiles[inst] or {}
	local list, k = tiles[inst], TileKey(tx, ty)
	local v = list[k]
	if v == nil then
		v = Decode(inst, tx, ty)
		list[k] = v
		if v then
			nUsed = nUsed + 1
			if nUsed > MAX_TILES then
				local oi, ok, ot
				for i2, l2 in pairs(tiles) do
					for k2, u in pairs(l2) do
						if u and used[u] and (not ot or used[u] < ot) then
							oi, ok, ot = i2, k2, used[u]
						end
					end
				end
				if ok then
					used[tiles[oi][ok]] = nil
					tiles[oi][ok] = nil
					nUsed = nUsed - 1
				end
			end
		end
	end
	if v then
		clock = clock + 1
		used[v] = clock
	end
	return v or nil
end

local function TileOf(inst, x, y)
	local d = Data(inst)
	if d then
		return floor((d.o - y) / d.tile), floor((d.o - x) / d.tile)
	end
end

local function Inside(t, k, x, y)
	local n, s0 = t.pn[k], t.ps[k]
	local pos, neg = false, false
	for j = 0, n - 1 do
		local a, b = t.pi[s0 + j], t.pi[s0 + ((j + 1) % n)]
		local c = (t.vx[b] - t.vx[a]) * (y - t.vy[a]) - (t.vy[b] - t.vy[a]) * (x - t.vx[a])
		if c > 0.01 then
			pos = true
		elseif c < -0.01 then
			neg = true
		end
		if pos and neg then
			return false
		end
	end
	return true
end

local function EdgeDistance(t, k, x, y)
	if Inside(t, k, x, y) then
		return 0
	end
	local n, s0 = t.pn[k], t.ps[k]
	local best = huge
	for j = 0, n - 1 do
		local a, b = t.pi[s0 + j], t.pi[s0 + ((j + 1) % n)]
		local ax, ay, dx, dy = t.vx[a], t.vy[a], t.vx[b] - t.vx[a], t.vy[b] - t.vy[a]
		local l2 = dx * dx + dy * dy
		local u = l2 > 0 and max(0, min(1, ((x - ax) * dx + (y - ay) * dy) / l2)) or 0
		best = min(best, sqrt((ax + u * dx - x) ^ 2 + (ay + u * dy - y) ^ 2))
	end
	return best
end

-- The polygon under a spot: on the floor nearest z when given, else the lowest; else the nearest within 40 yards.
local function Locate(inst, x, y, z)
	local tx, ty = TileOf(inst, x, y)
	local t = tx and Tile(inst, tx, ty)
	if not t then
		return nil
	end
	local BS = t.T / 16
	local r, q = floor((t.X1 - x) / BS), floor((t.Y1 - y) / BS)
	local best, bz
	for _, k in ipairs(t.bucket[r * 16 + q] or {}) do
		if Inside(t, k, x, y) then
			local dz = z and abs(t.cz[k] - z) or t.cz[k]
			if not best or dz < bz then
				best, bz = k, dz
			end
		end
	end
	if not best then
		local bd = 40 * 40
		for dr = -1, 1 do
			for dq = -1, 1 do
				if r + dr >= 0 and r + dr < 16 and q + dq >= 0 and q + dq < 16 then
					for _, k in ipairs(t.bucket[(r + dr) * 16 + (q + dq)] or {}) do
						local d2 = (t.cx[k] - x) ^ 2 + (t.cy[k] - y) ^ 2
						if d2 < bd then
							best, bd = k, d2
						end
					end
				end
			end
		end
	end
	if best then
		return TileKey(tx, ty) * 65536 + best, t, best
	end
end

-- Every polygon under a spot (one a floor), the one nearest z if given; else those within 12 yards.
local NEAR_CLIMB = 15 -- yards of height a polygon near a spot off the map may be from it
local function Candidates(inst, x, y, z)
	local tx, ty = TileOf(inst, x, y)
	local t = tx and Tile(inst, tx, ty)
	if not t then
		return nil
	end
	local BS = t.T / 16
	local r, q = floor((t.X1 - x) / BS), floor((t.Y1 - y) / BS)
	local out, best, bz = {}, nil, nil
	for _, k in ipairs(t.bucket[r * 16 + q] or {}) do
		if Inside(t, k, x, y) then
			out[#out + 1] = { TileKey(tx, ty) * 65536 + k, t, k }
			if z and (not bz or abs(t.cz[k] - z) < bz) then
				best, bz = #out, abs(t.cz[k] - z)
			end
		end
	end
	if best and bz <= NEAR_CLIMB then
		return { out[best] }
	elseif out[1] and not best then
		return out
	end
	-- not on the map (a vendor behind a counter, a vein at the foot of a cliff, a lift's top over the ground
	-- far below): what is near on that floor, nearest first; else the floor under it after all
	local near = {}
	for dr = -1, 1 do
		for dq = -1, 1 do
			if r + dr >= 0 and r + dr < 16 and q + dq >= 0 and q + dq < 16 then
				for _, k in ipairs(t.bucket[(r + dr) * 16 + (q + dq)] or {}) do
					local d = EdgeDistance(t, k, x, y)
					local climb = z and abs(t.cz[k] - z) or 0
					if d <= 12 and climb <= NEAR_CLIMB then -- near, and on your floor: not the roof above, nor the ground below
						near[#near + 1] = { TileKey(tx, ty) * 65536 + k, t, k, d + climb / 2 }
					end
				end
			end
		end
	end
	if not near[1] and best then
		return { out[best] }
	elseif not near[1] then
		local id, t2, k2 = Locate(inst, x, y, z)
		return id and { { id, t2, k2 } } or nil
	end
	table.sort(near, function(a, b)
		return a[4] < b[4]
	end)
	local list = {}
	for k = 1, min(8, #near) do
		list[k] = near[k]
	end
	return list
end

-- The hand-made links: by the tile each end lies in. A link is { x, y, z, x, y, z, ... }, walked either way.
local linkEnds = {}
local function LinkEnds(inst)
	if linkEnds[inst] then
		return linkEnds[inst]
	end
	local d, byTile = Data(inst), {}
	for _, link in ipairs(d and d.links or {}) do
		local n = #link / 3
		if n >= 2 then
			local length = 0
			for j = 2, n do
				length = length + sqrt((link[j * 3 - 2] - link[j * 3 - 5]) ^ 2 + (link[j * 3 - 1] - link[j * 3 - 4]) ^ 2)
			end
			for _, at in ipairs({ 1, n }) do
				local x, y, z = link[at * 3 - 2], link[at * 3 - 1], link[at * 3]
				local tx, ty = TileOf(inst, x, y)
				local key = TileKey(tx, ty)
				byTile[key] = byTile[key] or {}
				table.insert(byTile[key], { link = link, at = at, other = at == 1 and n or 1, x = x, y = y, z = z, length = length })
			end
		end
	end
	linkEnds[inst] = byTile
	return byTile
end

-- The links leaving a polygon: { id, tile, polygon, link points in walking order, length }.
local function LinksOf(t, k)
	local cached = t.links[k]
	if cached then
		return cached
	end
	local list = {}
	for _, e in ipairs(LinkEnds(t.inst)[TileKey(t.tx, t.ty)] or {}) do
		if Inside(t, k, e.x, e.y) and abs(t.cz[k] - e.z) <= LINK_SNAP + 2 then
			local link, o = e.link, e.other
			local id, u, k2 = Locate(t.inst, link[o * 3 - 2], link[o * 3 - 1], link[o * 3])
			if id and abs(u.cz[k2] - link[o * 3]) <= LINK_SNAP + 2 then
				local points, step = {}, e.at == 1 and 1 or -1
				for j = e.at, o, step do
					points[#points + 1] = { x = link[j * 3 - 2], y = link[j * 3 - 1] }
				end
				list[#list + 1] = { id, u, k2, points = points, length = e.length }
			end
		end
	end
	t.links[k] = list
	return list
end

-- A tile's edges that may lie on a line along its border: both ends within 1.4 yards of it (the most a
-- match below allows: 0.6 for this tile's edge, 0.8 for the next one's), in the tile's own order. Made once
-- for each line while the tile is unpacked, so a polygon on the border is not matched against every edge.
-- horizontal: the line is x = line; else y = line. A flat list: polygon, then the edge's first corner.
local function EdgesAlong(u, horizontal, line)
	local of
	if horizontal then
		of = u.alongX or {}
		u.alongX = of
	else
		of = u.alongY or {}
		u.alongY = of
	end
	local list = of[line]
	if list then
		return list
	end
	list = {}
	of[line] = list
	local v = horizontal and u.vx or u.vy
	for k2 = 1, u.np do
		local n2, s2 = u.pn[k2], u.ps[k2]
		for j2 = 0, n2 - 1 do
			local a2, b2 = u.pi[s2 + j2], u.pi[s2 + ((j2 + 1) % n2)]
			if abs(v[a2] - line) < 1.4 and abs(v[b2] - line) < 1.4 then
				list[#list + 1] = k2
				list[#list + 1] = j2
			end
		end
	end
	return list
end

-- Neighbours across the tile's edges: edges on the border line, matched with the next tile's.
local function BorderLinks(t, k)
	local c = t.cross[k]
	if c then
		return c
	end
	c = {}
	t.cross[k] = c
	local n, s0, T = t.pn[k], t.ps[k], t.T
	for j = 0, n - 1 do
		local a, b = t.pi[s0 + j], t.pi[s0 + ((j + 1) % n)]
		local ax, ay, bx, by = t.vx[a], t.vy[a], t.vx[b], t.vy[b]
		local side
		if abs(ax - t.X1) < 0.6 and abs(bx - t.X1) < 0.6 then
			side = "n"
		elseif abs(ax - (t.X1 - T)) < 0.6 and abs(bx - (t.X1 - T)) < 0.6 then
			side = "s"
		elseif abs(ay - t.Y1) < 0.6 and abs(by - t.Y1) < 0.6 then
			side = "e"
		elseif abs(ay - (t.Y1 - T)) < 0.6 and abs(by - (t.Y1 - T)) < 0.6 then
			side = "w"
		end
		if side then
			local ntx, nty = t.tx, t.ty
			if side == "n" then
				nty = nty - 1
			elseif side == "s" then
				nty = nty + 1
			elseif side == "e" then
				ntx = ntx - 1
			else
				ntx = ntx + 1
			end
			local u = Tile(t.inst, ntx, nty)
			if u then
				local horizontal = side == "n" or side == "s"
				local lo, hi
				if horizontal then
					lo, hi = min(ay, by), max(ay, by)
				else
					lo, hi = min(ax, bx), max(ax, bx)
				end
				local za = (t.vz[a] + t.vz[b]) / 2
				local line = side == "n" and t.X1 or side == "s" and t.X1 - T or side == "e" and t.Y1 or t.Y1 - T
				local along = EdgesAlong(u, horizontal, line)
				for i = 1, #along, 2 do
					local k2, j2 = along[i], along[i + 1]
					do
						local n2, s2 = u.pn[k2], u.ps[k2]
						local a2, b2 = u.pi[s2 + j2], u.pi[s2 + ((j2 + 1) % n2)]
						local on
						if horizontal then
							on = abs(u.vx[a2] - ax) < 0.8 and abs(u.vx[b2] - ax) < 0.8
						else
							on = abs(u.vy[a2] - ay) < 0.8 and abs(u.vy[b2] - ay) < 0.8
						end
						if on and abs((u.vz[a2] + u.vz[b2]) / 2 - za) < 3 then
							local lo2, hi2
							if horizontal then
								lo2, hi2 = min(u.vy[a2], u.vy[b2]), max(u.vy[a2], u.vy[b2])
							else
								lo2, hi2 = min(u.vx[a2], u.vx[b2]), max(u.vx[a2], u.vx[b2])
							end
							local s, e = max(lo, lo2), min(hi, hi2)
							if e - s > 0.5 then
								if horizontal then
									c[#c + 1] = { TileKey(ntx, nty) * 65536 + k2, ntx, nty, k2, ax, s, ax, e }
								else
									c[#c + 1] = { TileKey(ntx, nty) * 65536 + k2, ntx, nty, k2, s, ay, e, ay }
								end
							end
						end
					end
				end
			end
		end
	end
	return c
end

-- Every neighbour, into the arrays below: the polygon's id, tile and number, and the edge crossed (x1, y1,
-- x2, y2), or the link taken (false: none). They hold the last call's and are used again by the next, so a
-- search makes no table for each polygon it looks at. Returns how many.
local nbId, nbTile, nbPoly, nbX1, nbY1, nbX2, nbY2, nbLink = {}, {}, {}, {}, {}, {}, {}, {}
local function Neighbours(t, k)
	local count = 0
	local base = TileKey(t.tx, t.ty) * 65536
	local n, s0 = t.pn[k], t.ps[k]
	for j = 1, n do
		local o = t.ne[s0 + j - 1]
		if o and o > 0 then
			local a, b = t.pi[s0 + j - 1], t.pi[s0 + (j % n)]
			count = count + 1
			nbId[count], nbTile[count], nbPoly[count], nbLink[count] = base + o, t, o, false
			nbX1[count], nbY1[count], nbX2[count], nbY2[count] = t.vx[a], t.vy[a], t.vx[b], t.vy[b]
		end
	end
	local cross = BorderLinks(t, k)
	for i = 1, #cross do
		local e = cross[i]
		local u = Tile(t.inst, e[2], e[3])
		if u then
			count = count + 1
			nbId[count], nbTile[count], nbPoly[count], nbLink[count] = e[1], u, e[4], false
			nbX1[count], nbY1[count], nbX2[count], nbY2[count] = e[5], e[6], e[7], e[8]
		end
	end
	local links = LinksOf(t, k)
	for i = 1, #links do
		local l = links[i]
		count = count + 1
		nbId[count], nbTile[count], nbPoly[count], nbLink[count] = l[1], l[2], l[3], l
	end
	return count
end

-- The search's queue, lowest first: ids and their estimates side by side, so nothing is made as it grows.
-- Returns the new size.
local function Push(ids, fs, size, id, f)
	size = size + 1
	ids[size], fs[size] = id, f
	local i = size
	while i > 1 do
		local pp = floor(i / 2)
		if fs[pp] <= fs[i] then
			break
		end
		ids[pp], ids[i], fs[pp], fs[i] = ids[i], ids[pp], fs[i], fs[pp]
		i = pp
	end
	return size
end

-- Takes the lowest off: its id, and the new size.
local function Pop(ids, fs, size)
	local top = ids[1]
	local lastId, lastF = ids[size], fs[size]
	ids[size], fs[size] = nil, nil
	size = size - 1
	if size > 0 then
		ids[1], fs[1] = lastId, lastF
		local i = 1
		while true do
			local l, r, m = i * 2, i * 2 + 1, i
			if l <= size and fs[l] < fs[m] then
				m = l
			end
			if r <= size and fs[r] < fs[m] then
				m = r
			end
			if m == i then
				break
			end
			ids[m], ids[i], fs[m], fs[i] = ids[i], ids[m], fs[i], fs[m]
			i = m
		end
	end
	return top, size
end

local function Area(ax, ay, bx, by, cx, cy)
	return (bx - ax) * (cy - ay) - (cx - ax) * (by - ay)
end

-- String pulling through the portals (the simple stupid funnel).
local function Funnel(sx, sy, ex, ey, portals)
	local pts = { { sx, sy } }
	local n = #portals
	local L, R = {}, {}
	for k = 1, n do
		L[k], R[k] = portals[k][1], portals[k][2]
	end
	L[n + 1], R[n + 1] = { ex, ey }, { ex, ey }
	local ax, ay = sx, sy
	local lx, ly, rx, ry = sx, sy, sx, sy
	local li, ri, i, guard = 0, 0, 1, 0
	while i <= n + 1 do
		guard = guard + 1
		if guard > 4 * (n + 2) then
			break
		end
		local nlx, nly, nrx, nry = L[i][1], L[i][2], R[i][1], R[i][2]
		local moved = false
		if Area(ax, ay, rx, ry, nrx, nry) <= 0 then
			if (ax == rx and ay == ry) or Area(ax, ay, lx, ly, nrx, nry) > 0 then
				rx, ry, ri = nrx, nry, i
			else
				pts[#pts + 1] = { lx, ly }
				ax, ay = lx, ly
				rx, ry, ri = ax, ay, li
				i = li + 1
				moved = true
			end
		end
		if not moved and Area(ax, ay, lx, ly, nlx, nly) >= 0 then
			if (ax == lx and ay == ly) or Area(ax, ay, rx, ry, nlx, nly) < 0 then
				lx, ly, li = nlx, nly, i
			else
				pts[#pts + 1] = { rx, ry }
				ax, ay = rx, ry
				lx, ly, li = ax, ay, ri
				i = ri + 1
				moved = true
			end
		end
		if not moved then
			i = i + 1
		end
	end
	pts[#pts + 1] = { ex, ey }
	return pts
end

-- Your floor, followed as you go: where floors lie over each other (a tower, a lift's top and foot, a
-- bridge), the one nearest the floor you were last on; nil while that is not known. The walking map is not
-- loaded for it.
local FOLLOW = 30 -- yards gone, at most, since the floor you were last on
local last -- { inst, x, y, z }
local asked = {} -- the last spot asked and its answer: asked again for the same spot (standing still, or
-- asked twice a frame), it is the same: the floors there are the same, and the one followed is that answer
function Nav.Floor(inst, x, y)
	if not (JournalNav and JournalNav[inst]) then
		return nil
	end
	if asked.inst == inst and asked.x == x and asked.y == y and asked.last == last then
		return asked.z
	end
	local z = Nav.FloorAnew(inst, x, y)
	asked.inst, asked.x, asked.y, asked.z, asked.last = inst, x, y, z, last
	return z
end

function Nav.FloorAnew(inst, x, y)
	local list = Candidates(inst, x, y, nil)
	if not list then
		return nil
	end
	local z
	if #list == 1 then
		z = list[1][2].cz[list[1][3]]
	elseif last and last.inst == inst and (last.x - x) ^ 2 + (last.y - y) ^ 2 <= FOLLOW * FOLLOW then
		local best = math.huge
		for _, c in ipairs(list) do
			local d = abs(c[2].cz[c[3]] - last.z)
			if d < best then
				best, z = d, c[2].cz[c[3]]
			end
		end
	end
	last = z and { inst = inst, x = x, y = y, z = z } or nil
	return z
end

-- What searches have learned, so none is done twice. A search that looked at every polygon it could reach
-- without finding the way has seen all there is on its side (a closed room, a mesa only a lift reaches):
-- [inst][polygon id] = that set, shared by all of its polygons, so a search into it or out of it is known
-- at once to have no way. A search that gave up is given up again from the same polygons to the same
-- spot: it would look at the same polygons in the same order.
local MAX_KEPT = 200000 -- polygons kept in sets, at most; more, and they are learned anew
local reach, reachCount = {}, 0
local gaveUp, gaveUpCount = {}, 0

local function KeepReach(inst, seen)
	local size = 0
	for _ in pairs(seen) do
		size = size + 1
	end
	if reachCount + size > MAX_KEPT then
		reach, reachCount = {}, 0
	end
	local of = reach[inst] or {}
	reach[inst] = of
	local set = {}
	for id in pairs(seen) do
		of[id] = set
	end
	reachCount = reachCount + size
end

-- Whether no way leads from the polygons of one list to those of the other: all of the first lie in sets
-- seen whole, and none of the second in those.
local function Apart(inst, from, to)
	local of = reach[inst]
	if not of then
		return false
	end
	for i = 1, #from do
		if not of[from[i][1]] then
			return false
		end
	end
	for i = 1, #to do
		local set = of[to[i][1]]
		if set then
			for j = 1, #from do
				if of[from[j][1]] == set then
					return false
				end
			end
		end
	end
	return true
end

local function SearchKey(A, Bc, bx, by)
	local ids = {}
	for i = 1, #A do
		ids[#ids + 1] = A[i][1]
	end
	ids[#ids + 1] = ">"
	for i = 1, #Bc do
		ids[#ids + 1] = Bc[i][1]
	end
	ids[#ids + 1] = ("%.17g,%.17g"):format(bx, by)
	return table.concat(ids, " ")
end

-- The cost of a step from polygon k of tile t to the i-th neighbour Neighbours gave: by the link's length,
-- or through the middle of the edge crossed, each half at its own ground's cost.
local function StepCost(t, k, i)
	local link = nbLink[i]
	if link then
		return link.length * COST[1]
	end
	local u, k2 = nbTile[i], nbPoly[i]
	local mx, my = (nbX1[i] + nbX2[i]) / 2, (nbY1[i] + nbY2[i]) / 2
	local d1 = sqrt((mx - t.cx[k]) ^ 2 + (my - t.cy[k]) ^ 2)
	local d2 = sqrt((u.cx[k2] - mx) ^ 2 + (u.cy[k2] - my) ^ 2)
	return d1 * (COST[t.pa[k]] or 1) + d2 * (COST[u.pa[k2]] or 1)
end

-- A walking path from a to b: points { x, y } (without a) and its length in yards; or nil and why:
-- "none" (no way on foot: a closed room, a mesa only a lift reaches), "off" (a spot off the walking map)
-- or "far" (the search gave up). In the search under way it pauses as it goes (Pause).
local function Search(inst, ax, ay, az, bx, by, bz)
	if not Data(inst) then
		return nil, "off"
	end
	az, bz = az or Nav.Height(inst, ax, ay), bz or Nav.Height(inst, bx, by) -- on the floor of what stands there
	local A, Bc = Candidates(inst, ax, ay, az), Candidates(inst, bx, by, bz)
	if not A or not Bc then
		return nil, "off"
	end
	if Apart(inst, A, Bc) or Apart(inst, Bc, A) then
		return nil, "none"
	end
	local memo = SearchKey(A, Bc, bx, by)
	if gaveUp[memo] then
		return nil, "far"
	end
	local goal, startSet = {}, {}
	for _, c in ipairs(Bc) do
		goal[c[1]] = true
	end
	for _, c in ipairs(A) do
		startSet[c[1]] = true
	end
	-- a pocket (a ledge, a closed room) holds few polygons: flood each end a little first, so a way that
	-- cannot be is known at once rather than after looking at everything else
	local function Pocket(list, other)
		local seen, qId, qT, qP, h = {}, {}, {}, {}, 1
		for _, c in ipairs(list) do
			if not seen[c[1]] then
				seen[c[1]] = true
				local n = #qId + 1
				qId[n], qT[n], qP[n] = c[1], c[2], c[3]
			end
		end
		while qId[h] do
			Pause()
			if #qId > 400 then
				return false
			end
			local id, t, k = qId[h], qT[h], qP[h]
			h = h + 1
			if other[id] then
				return false
			end
			for i = 1, Neighbours(t, k) do
				local e = nbId[i]
				if not seen[e] then
					seen[e] = true
					local n = #qId + 1
					qId[n], qT[n], qP[n] = e, nbTile[i], nbPoly[i]
				end
			end
		end
		KeepReach(inst, seen) -- all of its side seen
		return true
	end
	if Pocket(Bc, startSet) or Pocket(A, goal) then
		return nil, "none"
	end
	local g, came, nodeT, nodeP, closed = {}, {}, {}, {}, {}
	local heapIds, heapFs, size = {}, {}, 0
	local function Estimate(t, k)
		return sqrt((t.cx[k] - bx) ^ 2 + (t.cy[k] - by) ^ 2)
	end
	for _, c in ipairs(A) do
		g[c[1]], nodeT[c[1]], nodeP[c[1]] = 0, c[2], c[3] -- (a start is never reached from elsewhere: nothing costs less than 0)
		size = Push(heapIds, heapFs, size, c[1], Estimate(c[2], c[3]))
	end
	local seen, found = 0, nil
	while size > 0 do
		local cur
		cur, size = Pop(heapIds, heapFs, size)
		if not closed[cur] then
			closed[cur] = true
			if goal[cur] then
				found = cur
				break
			end
			seen = seen + 1
			if seen > MAX_NODES then
				if gaveUpCount >= MAX_KEPT / 100 then
					gaveUp, gaveUpCount = {}, 0
				end
				gaveUp[memo], gaveUpCount = true, gaveUpCount + 1
				return nil, "far"
			end
			Pause()
			local t, k = nodeT[cur], nodeP[cur]
			for i = 1, Neighbours(t, k) do
				local id, u, k2 = nbId[i], nbTile[i], nbPoly[i]
				if not closed[id] then
					local ng = g[cur] + StepCost(t, k, i)
					if not g[id] or ng < g[id] then
						g[id], came[id], nodeT[id], nodeP[id] = ng, cur, u, k2
						size = Push(heapIds, heapFs, size, id, ng + Estimate(u, k2))
					end
				end
			end
		end
	end
	if not found then
		KeepReach(inst, closed) -- every polygon on its side looked at
		return nil, "none" -- every way looked at: none leads there
	end
	local chain, id = {}, found
	while came[id] do
		chain[#chain + 1] = id
		id = came[id]
	end
	-- the edge or link each step crossed: the first of the polygon before's neighbours that leads there at
	-- the cost the search kept (the one it took: a later one only replaced it when cheaper)
	local viaLink, viaX1, viaY1, viaX2, viaY2 = {}, {}, {}, {}, {}
	for n = 1, #chain do
		local at = chain[n]
		local prev = came[at]
		local t, k = nodeT[prev], nodeP[prev]
		local pick
		for i = 1, Neighbours(t, k) do
			if nbId[i] == at and g[prev] + StepCost(t, k, i) == g[at] then
				pick = i
				break
			end
		end
		viaLink[at], viaX1[at], viaY1[at], viaX2[at], viaY2[at] = nbLink[pick] or nil, nbX1[pick], nbY1[pick], nbX2[pick], nbY2[pick]
	end
	-- pieces between links, each pulled straight through its portals; a link's own points between them
	local pieces, piece = {}, { sx = ax, sy = ay, portals = {} }
	for k = #chain, 1, -1 do
		local at, prev = chain[k], came[chain[k]]
		local link = viaLink[at]
		if link then
			local points = link.points
			piece.ex, piece.ey, piece.points = points[1].x, points[1].y, points
			pieces[#pieces + 1] = piece
			piece = { sx = points[#points].x, sy = points[#points].y, portals = {} }
		else
			local x1, y1, x2, y2 = viaX1[at], viaY1[at], viaX2[at], viaY2[at]
			local t0, p0 = nodeT[prev], nodeP[prev]
			local t1, p1 = nodeT[at], nodeP[at]
			local dx, dy = t1.cx[p1] - t0.cx[p0], t1.cy[p1] - t0.cy[p0]
			if dx * (y1 - t0.cy[p0]) - dy * (x1 - t0.cx[p0]) <= 0 then
				piece.portals[#piece.portals + 1] = { { x1, y1 }, { x2, y2 } }
			else
				piece.portals[#piece.portals + 1] = { { x2, y2 }, { x1, y1 } }
			end
		end
	end
	piece.ex, piece.ey = bx, by
	pieces[#pieces + 1] = piece
	local out, length, px, py = {}, 0, ax, ay
	local function Add(x, y)
		if x ~= px or y ~= py then
			length = length + sqrt((x - px) ^ 2 + (y - py) ^ 2)
			out[#out + 1] = { x = x, y = y }
			px, py = x, y
		end
	end
	for _, p in ipairs(pieces) do
		local pts = Funnel(p.sx, p.sy, p.ex, p.ey, p.portals)
		for k = 2, #pts do
			Add(pts[k][1], pts[k][2])
		end
		for k = 2, #(p.points or {}) do
			Add(p.points[k].x, p.points[k].y)
		end
	end
	return out, length
end

-- Searches waiting, and the lengths found.

local lengths = {} -- [inst][from][to] = yards (Spot numbers); false: no way on foot; "unknown": a spot off the map, or too far to search
local queue, queued = {}, {} -- searches waiting, first first; [key] = the search
local worker, waiting = nil, {} -- the search under way; [key] = callbacks
local tracer = CreateFrame("Frame")
local onFound = {} -- functions called when lengths are found (Travel orders again)

local FLOOR = 4 -- yards of height: spots within it are on one floor, for the lengths kept
local function Height(z)
	return z and floor(z / FLOOR) or "-"
end

local function Key(inst, ax, ay, az, bx, by, bz)
	return ("%d:%d:%d:%s>%d:%d:%s"):format(inst, floor(ax / KEY), floor(ay / KEY), Height(az), floor(bx / KEY), floor(by / KEY), Height(bz))
end

-- A spot as a number, for the lengths kept: the same for spots the same Key gives, made without a string
-- (Known is asked very often).
local function Spot(x, y, z)
	return ((floor(x / KEY) + 32768) * 65536 + floor(y / KEY) + 32768) * 4096 + (z and floor(z / FLOOR) + 2048 or 4095)
end

local function Length(inst, from, to)
	local of = lengths[inst]
	local row = of and of[from]
	if row then
		return row[to]
	end
end

local function SetLength(inst, from, to, value)
	local of = lengths[inst] or {}
	lengths[inst] = of
	local row = of[from] or {}
	of[from] = row
	row[to] = value
end

-- The walking length between two places of one map, if looked for already: yards, false (no way on foot),
-- "unknown" (a spot off the walking map, or too far to search), or nil (not looked for).
-- The way back is as long: either way's answer will do, a sure one (a length, or no way) first. A search
-- that gave up from one end is tried from the other: from a mesa, every way is soon looked at.
function Nav.Known(inst, ax, ay, az, bx, by, bz)
	local a, b = Spot(ax, ay, az), Spot(bx, by, bz)
	local there, back = Length(inst, a, b), Length(inst, b, a)
	if there ~= nil and there ~= "unknown" then
		return there
	elseif back ~= nil and back ~= "unknown" then
		return back
	elseif there == "unknown" and back == "unknown" then
		return "unknown"
	end
	return nil
end

-- One share of each frame for all of Journal's work done a little each frame (searches on the walking
-- map, the route's rows of times, ordering the route): they take turns within it, so their shares never
-- add up in one frame. Share(wanted): the milliseconds one may have now; Spent(ms): what it took.
-- Standing, the share is SHARE; moving, a part of the frame (MOVING of it, at the frame rate the game
-- shows), so the frames stay even as the world goes by: never more than SHARE, nor less than a millisecond.
local SHARE = 4 -- milliseconds a frame, for all of them together
local MOVING = 0.15 -- of a frame's time, moving
local LEAST = 0.5 -- milliseconds one may always have, so none waits for ever
local shareAt, shareUsed, shareAll = nil, 0, SHARE
function Nav.Share(wanted)
	local now = GetTime and GetTime() or 0 -- (the same all through one frame)
	if now ~= shareAt then
		shareAt, shareUsed, shareAll = now, 0, SHARE
		local fps = IsPlayerMoving and IsPlayerMoving() and GetFramerate and GetFramerate()
		if fps and fps > 0 then
			shareAll = math.max(1, math.min(SHARE, 1000 / fps * MOVING))
		end
	end
	return math.max(LEAST, math.min(wanted, shareAll - shareUsed))
end
function Nav.Spent(ms)
	shareUsed = shareUsed + ms
end

-- Whether a map's walking map is there, without loading it: false if it is known to be missing.
function Nav.MayHave(inst)
	return not Missing(inst)
end

local function Work()
	while queue[1] or worker do
		if not worker then
			local job = table.remove(queue, 1)
			queued[job.key] = nil
			worker = { job = job, co = coroutine.create(function()
				return Search(job.inst, job.ax, job.ay, job.az, job.bx, job.by, job.bz)
			end) }
		end
		workerCo = worker.co
		local ok, points, length = coroutine.resume(worker.co)
		workerCo = nil
		if not ok then -- a fault: kept to be seen (/dump), and on as if not found
			Nav.lastError, points, length = points, nil, nil
		end
		if coroutine.status(worker.co) == "dead" then
			local job = worker.job
			worker = nil
			local a, b = Spot(job.ax, job.ay, job.az), Spot(job.bx, job.by, job.bz)
			if points then
				SetLength(job.inst, a, b, length)
			elseif length == "none" then
				SetLength(job.inst, a, b, false) -- no way on foot
			else
				SetLength(job.inst, a, b, "unknown") -- (length: why, when no points)
			end
			local backKey = Key(job.inst, job.bx, job.by, job.bz, job.ax, job.ay, job.az)
			if length == "far" and Length(job.inst, b, a) == nil and not queued[backKey] then -- from the other end
				local back = { key = backKey, inst = job.inst, ax = job.bx, ay = job.by, az = job.bz, bx = job.ax, by = job.ay, bz = job.az }
				queued[backKey] = back
				table.insert(queue, 1, back)
			elseif not points and length ~= "far" then
				if Length(job.inst, b, a) == nil then -- no way, or off the map: both ways
					SetLength(job.inst, b, a, Length(job.inst, a, b))
				end
			end
			for _, callback in ipairs(waiting[job.key] or {}) do
				callback(points, length)
			end
			waiting[job.key] = nil
			for _, f in ipairs(onFound) do
				f(job.inst, a, b)
			end
		end
		if debugprofilestop() - frameStart > frameBudget then
			return
		end
	end
	tracer:SetScript("OnUpdate", nil)
end
local function Run()
	frameStart, frameBudget = debugprofilestop(), Nav.Share(BUDGET)
	Work()
	Nav.Spent(debugprofilestop() - frameStart)
end

-- Asks for a path: callback(points, length) once found (points nil: no way). first: before the others
-- (the path arrow). Lengths alone are kept; points are only for the callback.
function Nav.Want(inst, ax, ay, az, bx, by, bz, callback, first)
	if Missing(inst) then
		if callback then
			callback(nil, nil)
		end
		return
	end
	local key = Key(inst, ax, ay, az, bx, by, bz)
	if callback then
		waiting[key] = waiting[key] or {}
		table.insert(waiting[key], callback)
	elseif Length(inst, Spot(ax, ay, az), Spot(bx, by, bz)) ~= nil or queued[key] or (worker and worker.job.key == key) then
		return
	end
	if queued[key] then
		if first then -- moved up
			for index, job in ipairs(queue) do
				if job.key == key then
					table.remove(queue, index)
					table.insert(queue, 1, job)
					break
				end
			end
		end
	elseif not (worker and worker.job.key == key) then
		local job = { key = key, inst = inst, ax = ax, ay = ay, az = az, bx = bx, by = by, bz = bz }
		queued[key] = job
		table.insert(queue, first and 1 or #queue + 1, job)
	end
	tracer:SetScript("OnUpdate", Run)
end

-- Drops what waits (the route changed): searches not begun are forgotten, unless someone waits for them.
function Nav.Clear()
	for index = #queue, 1, -1 do
		local job = queue[index]
		if not waiting[job.key] then
			table.remove(queue, index)
			queued[job.key] = nil
		end
	end
end

-- A spot as the lengths kept know it: two spots of one number share their lengths.
Nav.SpotNumber = Spot

-- f(inst, from, to) once a search is done: the spot numbers of its ends.
function Nav.OnFound(f)
	table.insert(onFound, f)
end

Nav.Search, Nav.Run = Search, Run -- the tests search at once
