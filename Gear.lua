-- A reward item against what you wear: the numbers, stat by stat. No weighing of one stat against
-- another: an item is only marked better when it is at least as good in every stat.
local _, ns = ...

local SLOTS = {
	INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 }, INVTYPE_BODY = { 4 },
	INVTYPE_CHEST = { 5 }, INVTYPE_ROBE = { 5 }, INVTYPE_WAIST = { 6 }, INVTYPE_LEGS = { 7 },
	INVTYPE_FEET = { 8 }, INVTYPE_WRIST = { 9 }, INVTYPE_HAND = { 10 }, INVTYPE_FINGER = { 11, 12 },
	INVTYPE_TRINKET = { 13, 14 }, INVTYPE_CLOAK = { 15 }, INVTYPE_WEAPON = { 16, 17 },
	INVTYPE_SHIELD = { 17 }, INVTYPE_2HWEAPON = { 16 }, INVTYPE_WEAPONMAINHAND = { 16 },
	INVTYPE_WEAPONOFFHAND = { 17 }, INVTYPE_HOLDABLE = { 17 }, INVTYPE_RANGED = { 18 },
	INVTYPE_THROWN = { 18 }, INVTYPE_RANGEDRIGHT = { 18 }, INVTYPE_RELIC = { 18 },
}

local function Stats(link)
	local stats = link and C_Item.GetItemStats and C_Item.GetItemStats(link)
	return stats or {}
end

local function Sum(a, b)
	local total = {}
	for _, stats in ipairs({ a, b }) do
		for key, value in pairs(stats) do
			total[key] = (total[key] or 0) + value
		end
	end
	return total
end

local function IsTwoHanded(link)
	return link and select(9, C_Item.GetItemInfo(link)) == "INVTYPE_2HWEAPON"
end

-- What the item would take off you: { link, stats } per choice of slot. Weapons change
-- more than one slot: a two-hander replaces both hands, and an off-hand item replaces a two-hander.
local function Replaced(equipLoc, slots)
	local main, off = GetInventoryItemLink("player", 16), GetInventoryItemLink("player", 17)
	if equipLoc == "INVTYPE_2HWEAPON" then
		return { { link = main or off, stats = Sum(Stats(main), Stats(off)) } }
	end
	if equipLoc == "INVTYPE_WEAPON" and not (CanDualWield and CanDualWield()) then
		slots = { 16 }
	end
	local choices = {}
	for _, slot in ipairs(slots) do
		local worn = GetInventoryItemLink("player", slot)
		if (slot == 16 or slot == 17) and IsTwoHanded(main) then
			worn = slot == 17 and main or worn -- an off-hand item means putting the two-hander away
		end
		table.insert(choices, { link = worn, stats = Stats(worn) })
	end
	return choices
end

local function StatName(key)
	local name = _G[key]
	return type(name) == "string" and name ~= "" and name or key:gsub("^ITEM_MOD_", ""):gsub("_SHORT$", ""):gsub("_", " "):lower()
end

-- { { name, delta } } for every stat that differs, biggest change first.
local function Differences(new, old)
	local keys, diffs = {}, {}
	for key in pairs(new) do
		keys[key] = true
	end
	for key in pairs(old) do
		keys[key] = true
	end
	for key in pairs(keys) do
		local delta = (new[key] or 0) - (old[key] or 0)
		if math.abs(delta) >= 0.05 then
			table.insert(diffs, { name = StatName(key), delta = delta })
		end
	end
	table.sort(diffs, function(a, b)
		return math.abs(a.delta) > math.abs(b.delta) or math.abs(a.delta) == math.abs(b.delta) and a.name < b.name
	end)
	return diffs
end

-- nil when the item is not worn gear or the game has not sent it yet; else
-- { canUse, against (link or nil for an empty slot), diffs, isBetter }
function ns.CompareGear(itemID)
	if not ns.Setting("compareGear") then
		return nil
	end
	local _, link, _, _, _, _, _, _, equipLoc = C_Item.GetItemInfo(itemID)
	local slots = equipLoc and SLOTS[equipLoc]
	if not link or not slots then
		return nil
	end
	local canUse = not C_PlayerInfo or not C_PlayerInfo.CanUseItem or C_PlayerInfo.CanUseItem(itemID)
	local new, best = Stats(link), nil
	for _, choice in ipairs(Replaced(equipLoc, slots)) do
		local worn = choice.link
		local diffs = Differences(new, choice.stats)
		local total = 0
		for _, diff in ipairs(diffs) do
			total = total + diff.delta
		end
		-- With two slots (rings, trinkets, one-hand weapons), compare with the weaker one.
		if not best or total > best.total then
			best = { against = worn, diffs = diffs, total = total }
		end
	end
	local better, worse = false, false
	for _, diff in ipairs(best.diffs) do
		better, worse = better or diff.delta > 0, worse or diff.delta < 0
	end
	return { canUse = canUse, against = best.against, diffs = best.diffs, isBetter = canUse and better and not worse }
end

-- Lines for a tooltip: "Against your [Belt]:", "+12 Armor", "-2 Stamina".
function ns.GearLines(compare)
	local lines = {}
	if not compare.canUse then
		table.insert(lines, { "You cannot use this.", 1, 0.3, 0.3 })
		return lines
	end
	table.insert(lines, { compare.against and ("Against your %s:"):format(compare.against) or "You wear nothing there.", 0.8, 0.8, 0.8 })
	for _, diff in ipairs(compare.diffs) do
		local amount = diff.delta == math.floor(diff.delta) and ("%+d"):format(diff.delta) or ("%+.1f"):format(diff.delta)
		local isUp = diff.delta > 0
		table.insert(lines, { amount .. " " .. diff.name, isUp and 0.3 or 1, isUp and 1 or 0.3, 0.3 })
	end
	if #compare.diffs == 0 then
		table.insert(lines, { "The same stats as what you wear.", 0.8, 0.8, 0.8 })
	elseif compare.isBetter then
		table.insert(lines, { "At least as good in every stat.", 0.3, 1, 0.3 })
	end
	return lines
end
