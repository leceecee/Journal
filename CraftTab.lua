-- The Professions tab: the recipes of a profession on the left page, with where to learn the
-- missing ones. The open recipe is on the right page with its map, or else the materials that
-- the tracked recipes still need.
local _, ns = ...

local ROW = 34
local MAX_ROWS = 300
local MAX_NEXT = 5 -- where to go next, for a gathering profession
local MAX_ZONES = 12
local TOO_HIGH = 1000 -- sorts what you cannot learn yet after the rest
local MAP_PART = 0.36 -- of the page height

local GATHER = { key = "gather", title = "Gathering" } -- the nodes of Herbalism, Mining, Fishing and Skinning
local GATHER_WORDS = { [182] = "Herbs", [186] = "Veins", [356] = "Waters and pools", [393] = "Skins" }
local INGREDIENTS = { key = "ingredients", title = "Ingredients" } -- Cooking: where what your recipes need comes from
local FILTERS = {
	{ key = "missing", title = "Missing" },
	{ key = "known", title = "Known" },
	{ key = "tracked", title = "Tracked" },
	{ key = "all", title = "All recipes" },
}
local SORTS = {
	{ key = "fit", title = "Best fit" },
	{ key = "skill", title = "By skill" },
	{ key = "name", title = "By name" },
	{ key = "ease", title = "Easiest to get" },
	{ key = "profit", title = "Most profit" },
	{ key = "reverse", title = "Reverse order" },
}

local panel
local skill -- the open profession
local filter, place, sort, isReversed, search = "missing", "any", "fit", false, ""
local placeMap -- a map chosen on another page
local open
local Show
local isLoaded -- the choices kept from last time are read once

-- The profession and the menus are kept for this character between sessions. A place picked on
-- another page ("map") is only a passing link, so it is not kept.
local function Keep()
	JournalCharDB = JournalCharDB or {}
	JournalCharDB.crafts = { skill = skill, filter = filter, place = place ~= "map" and place or "any", sort = sort, isReversed = isReversed }
end

local function LoadKept()
	isLoaded = true
	local kept = JournalCharDB and JournalCharDB.crafts
	if kept then
		skill = skill or kept.skill
		filter, sort, isReversed = kept.filter or filter, kept.sort or sort, kept.isReversed or false
		if skill and ns.IsGathering(skill) then -- a gatherer opens on what to gather
			filter = "gather"
		end
		if place ~= "map" then
			place = kept.place or place
		end
	end
end

-- The list

-- The maps a recipe may be found on, or nil for anywhere.
local function WantedMaps()
	if place == "here" then
		return { C_Map.GetBestMapForUnit("player") }
	elseif place == "map" then
		return { placeMap }
	elseif place == "quests" then
		local maps = {}
		for _, travel in ipairs(ns.Travels()) do
			table.insert(maps, ns.MapByName(travel.name) or nil)
		end
		return maps
	end
end

local function WayThere(recipe, maps)
	if not maps then
		return ns.BestWay(recipe)
	end
	for _, mapID in ipairs(maps) do
		local way = ns.BestWay(recipe, mapID)
		if way then
			return way, mapID
		end
	end
end

-- Selling or, for an enchanter, disenchanting: whichever is worth more.
local function Profit(recipe)
	local cost, worth = ns.RecipeMoney(recipe)
	local dust = recipe.item and ns.DisenchantValue(recipe.item)
	worth = dust and math.max(worth or 0, dust * recipe.count) or worth
	return cost and worth and worth - cost or nil
end

local function IsWanted(recipe)
	if filter == "tracked" then
		return ns.IsPlanned(recipe)
	end
	return filter == "all" or ns.KnowsRecipe(recipe) == (filter == "known")
end

local KEYS = {
	fit = function(found) -- the highest you can learn now, down to the easy ones, then what is too high
		local level, learn = ns.SkillLevel(skill), found.recipe.learn
		if found.way.kind == "unknown" then
			return math.huge
		end
		return learn <= level and level - learn or TOO_HIGH + learn
	end,
	skill = function(found)
		return found.way.kind == "unknown" and math.huge or found.recipe.learn -- those last
	end,
	name = function(found)
		return found.recipe.name
	end,
	ease = function(found)
		return found.way.ease
	end,
	profit = function(found)
		return -(Profit(found.recipe) or -math.huge)
	end,
}

local function FindRecipes()
	local list, maps = {}, WantedMaps()
	for _, recipe in ipairs(ns.CraftRecipes(skill)) do
		if IsWanted(recipe) then
			local way, mapID = WayThere(recipe, maps)
			if way and (search == "" or ns.Matches(search, recipe.name, ns.WayText(way, mapID))) then
				local found = { recipe = recipe, way = way, mapID = mapID }
				found.key = KEYS[sort](found)
				table.insert(list, found)
			end
		end
	end
	table.sort(list, function(a, b)
		if a.key ~= b.key then
			if isReversed then
				a, b = b, a
			end
			return a.key < b.key
		elseif a.recipe.learn ~= b.recipe.learn then
			return a.recipe.learn < b.recipe.learn
		end
		return a.recipe.id < b.recipe.id
	end)
	return list
end

local function Select(recipe)
	open = recipe
	PlaySound(SOUNDKIT.IG_ABILITY_PAGE_TURN)
	Show()
end

local function Row(found, level)
	local recipe = found.recipe
	local isKnown, profit = ns.KnowsRecipe(recipe), sort == "profit" and Profit(recipe)
	local right = profit and (profit < 0 and "-" or "") .. ns.Money(math.abs(profit)) or (recipe.isLearnUnsure and "?" or tostring(math.max(1, recipe.learn)))
	if sort == "profit" and not profit and not recipe.item then -- enchants: say what they cost instead
		local cost = ns.RecipeMoney(recipe)
		right = cost and ("costs " .. ns.Money(cost)) or right
	end
	local row = ns.LoreEntry(recipe, right)
	local color = isKnown and ns.ColorText(recipe, ns.SkillLevel(recipe.skill))
	row.sub = isKnown and (color and color:match("^[^:]+") or "You know this") or ns.WayText(found.way, found.mapID)
	if not isKnown and recipe.learn > level and not recipe.isLearnUnsure then
		row.sub = row.sub and row.sub ~= "" and ("Needs %d. %s"):format(recipe.learn, row.sub) or ("Needs %d"):format(recipe.learn)
		row.dim = true
	end
	row.selected = recipe == open
	row.onClick = function()
		Select(recipe)
	end
	return row
end

-- Gathering: the nodes on the places chosen, best for your skill first. A click shows where they are.
-- A search belongs to the profession it was typed for (or to finding a trainer, before any).
local function ClearSearch()
	search = ""
	if panel and panel.find:GetText() ~= "" then
		panel.find:SetText("")
	end
end

local function ShowGatherList()
	local maps = WantedMaps()
	local rows, hasPools = {}, false
	for _, node in ipairs(ns.GatherList(skill, maps, search)) do
		if #rows >= MAX_ROWS then
			break
		end
		if node.isPool and not hasPools then -- after the waters: the schools in them
			hasPools = true
			table.insert(rows, { heading = "Pools and schools" })
		end
		local row = ns.GatherRow(skill, node, maps)
		row.selected = node.entry == open
		row.onClick = function()
			Select(node.entry)
		end
		table.insert(rows, row)
	end
	if #rows == 0 and search ~= "" then
		table.insert(rows, {
			icon = "communities-icon-searchmagnifyingglass",
			name = ("Nothing to gather matches \"%s\""):format(search),
			sub = "Click to clear the search",
			onClick = function()
				ClearSearch()
				Show()
			end,
		})
	elseif #rows == 0 then
		table.insert(rows, { text = maps and "Nothing to gather there. Try Anywhere." or "Nothing found.", faded = true })
	end
	local level, highest = ns.SkillLevel(skill), 0
	for _, trade in ipairs(ns.MyTrades()) do
		highest = trade.skill == skill and trade.highest or highest
	end
	table.insert(rows, 1, { bar = level, max = math.max(1, highest), label = ("Your skill is %d of %d"):format(level, highest) })
	table.insert(rows, 2, { heading = ("%s: what to gather"):format(ns.CRAFTS[skill]) })
	local zones = not maps and search == "" and ns.GatherZones(skill, MAX_NEXT) or {}
	if #zones > 0 then -- where to go for your skill, before the whole list
		table.insert(rows, 2, { heading = "Where to go next" })
		for index, zone in ipairs(zones) do
			table.insert(rows, 2 + index, ns.GatherZoneRow(zone))
		end
	end
	panel.list:Fill(rows, table.concat({ skill, filter, place, tostring(placeMap), search }, "/"))
end

-- Cooking: the ingredients of the recipes that still raise your skill, and where they come from.
local function ShowIngredientList()
	local maps = WantedMaps()
	local list, teaching = ns.CookIngredients(maps, search)
	local rows = {}
	for index = 1, math.min(MAX_ROWS, #list) do
		rows[index] = ns.CookRow(list[index], maps)
		rows[index].selected = list[index].entry == open
		local entry = list[index].entry
		rows[index].onClick = function() -- its page beside the list, as a node's
			Select(entry)
		end
	end
	if #rows == 0 then
		local text = teaching == 0 and "No recipe you know raises your skill any more: Missing shows the ones to learn."
			or search ~= "" and "No ingredient matches the search."
			or maps and "None of their ingredients is found there. Try Anywhere."
			or "Nothing found."
		table.insert(rows, { text = text, faded = true })
	end
	table.insert(rows, 1, { heading = ("Ingredients for %d %s that still raise your skill"):format(teaching, teaching == 1 and "recipe" or "recipes") })
	panel.list:Fill(rows, table.concat({ skill, filter, place, tostring(placeMap), search }, "/"))
end

local function ShowList()
	if filter == "gather" then
		return ShowGatherList()
	elseif filter == "ingredients" then
		return ShowIngredientList()
	end
	local rows, level = {}, ns.SkillLevel(skill)
	local list = FindRecipes()
	if ns.IsGathering(skill) then -- its few recipes, and the way back to what it gathers
		table.insert(rows, {
			icon = "communities-icon-searchmagnifyingglass",
			name = "What to gather",
			sub = ("%s by your skill, and where to go next"):format(GATHER_WORDS[skill] or "Nodes"),
			onClick = function()
				filter = "gather"
				Keep()
				Show()
			end,
		})
	end
	if not open and list[1] and ns.ui.IsWide() then -- there is a page for it anyway
		open = list[1].recipe
	end
	for index = 1, math.min(MAX_ROWS, #list) do
		table.insert(rows, Row(list[index], level))
	end
	if #list > MAX_ROWS then
		table.insert(rows, { text = ("%d more. Search to find them."):format(#list - MAX_ROWS), faded = true })
	elseif #list == 0 then
		local elsewhere = 0
		if place ~= "any" and filter ~= "tracked" then -- what the place leaves out
			local chosen = place
			place = "any"
			elsewhere = #FindRecipes()
			place = chosen
		end
		if elsewhere > 0 then
			table.insert(rows, {
				icon = "communities-icon-searchmagnifyingglass",
				name = ("%d %s elsewhere"):format(elsewhere, elsewhere == 1 and "recipe" or "recipes"),
				sub = "None here: click to show them from anywhere",
				onClick = function()
					place = "any"
					Keep()
					Show()
				end,
			})
		else
			local text = filter == "tracked" and "The star on a recipe tracks it here and in your journal." or "No recipe fits. Try another place, or All recipes."
			table.insert(rows, { text = text, faded = true })
		end
	end
	-- Recipes no one has recorded where to learn are kept out of the count, and said apart.
	local all, unseen = ns.CraftRecipes(skill), 0
	local missing = ns.MissingRecipes(skill)
	for _, recipe in ipairs(missing) do
		local way = ns.BestWay(recipe)
		if not way or way.kind == "unknown" then
			unseen = unseen + 1
		end
	end
	local learned, total = #all - #missing, #all - unseen
	table.insert(rows, 1, { bar = learned, max = total, label = ("You know %d of %d recipes"):format(learned, total) })
	local at = 2
	if unseen > 0 then -- said under the bar: on it, it would not fit
		table.insert(rows, at, { text = ("Not counted: %d more that no one has recorded where to learn."):format(unseen), faded = true })
		at = at + 1
	end
	table.insert(rows, at, { heading = ("%s (%d)"):format(ns.CRAFTS[skill], #list) })
	panel.list:Fill(rows, table.concat({ skill, filter, place, tostring(placeMap), sort, tostring(isReversed), search }, "/"))
end

-- The page

local function AddShopping(entries)
	local list = ns.ShoppingList()
	table.insert(entries, { title = "Your shopping list" }) -- the page's title, as on every other page
	if #list == 0 then
		table.insert(entries, { text = "Track a recipe with the star on its page. What it needs is collected here.", faded = true })
		return
	end
	table.insert(entries, { heading = "Materials for your tracked recipes" })
	for _, line in ipairs(list) do
		local row = ns.ItemLink(line.id, ("%d / %d"):format(math.min(line.have, line.need), line.need))
		row.sub = ns.GatherText(line)
		row.dim = line.missing <= 0
		table.insert(entries, row)
	end
	table.insert(entries, { heading = "Tracked recipes" })
	for _, recipe in ipairs(ns.TrackedRecipes()) do
		local row = ns.PursuitEntry(recipe)
		row.onClick = function()
			skill = recipe.skill
			Select(recipe)
		end
		table.insert(entries, row)
	end
end

-- The zones that have the most to teach. A click lists what is there.
local function AddZones(entries)
	local zones, quests = skill and ns.RecipeZones(skill) or {}, {}
	for _, travel in ipairs(ns.Travels()) do
		quests[travel.name] = travel.finished + travel.active
	end
	if #zones > 0 then
		table.insert(entries, { heading = "Where the missing ones are" })
	end
	for index = 1, math.min(MAX_ZONES, #zones) do
		local zone = zones[index]
		local count = quests[zone.name]
		table.insert(entries, {
			icon = "Waypoint-MapPin-Tracked", name = zone.name,
			right = zone.count == 1 and "1 recipe" or zone.count .. " recipes",
			sub = count and (count == 1 and "1 of your quests" or count .. " of your quests") or nil,
			selected = place == "map" and placeMap == zone.map,
			onClick = function()
				filter, place, placeMap = "missing", "map", zone.map
				Show()
			end,
		})
	end
end

local function PlacePage(hasMap)
	local ui = ns.ui
	local isWide = ui.IsWide()
	local width, height
	if isWide then
		panel.main:Place("left", 2, 2, ROW)
		width = ui.PlaceColumn(panel.map, "right", 2, 2)
		panel.map:Resize(width, ns.PreviewHeight(width))
		panel.more:Place("right", 1, 2)
		panel.shopping:Place("right", 2, 2, hasMap and ns.PreviewHeight(width) + 8 or 0)
		return
	end
	-- The map heads the right page (under the buttons of an open recipe): the rows scroll under it.
	local top = open and ROW or 0
	width, height = ui.PlaceColumn(panel.map, "right", 1, 1, top)
	local mapHeight = hasMap and math.floor(math.min(ns.PreviewHeight(width), height * MAP_PART)) or 0
	panel.map:Resize(width, mapHeight)
	panel.main:Place("right", 1, 1, top + (hasMap and mapHeight + 8 or 0))
end

local function ShowPage()
	local isWide = ns.ui.IsWide()
	local main, more, spots = {}, {}, {}
	if open then
		main, more, spots = ns.LorePage(open)
	elseif not isWide then
		AddShopping(main)
		AddZones(main)
	else
		main = { { text = "Pick a recipe on the left to see what it needs and where to learn it.", faded = true } }
	end
	PlacePage(#spots > 0)
	local key = open and "recipe" .. open.id or ""
	panel.map:ShowSpots(key, "", spots)
	panel.map:LinkRows(main, ShowPage, spots)
	panel.map:LinkRows(more, ShowPage, spots)
	if not isWide then
		for _, entry in ipairs(more) do
			table.insert(main, entry)
		end
	end
	panel.main:Fill(main, key)
	panel.more.scroll:SetShown(isWide)
	panel.shopping.scroll:SetShown(isWide)
	if isWide then
		panel.more:Fill(more, key)
		local shopping = {}
		AddShopping(shopping)
		AddZones(shopping)
		panel.shopping:Fill(shopping, "shopping")
	end
	panel.close:SetShown(open ~= nil and not isWide)
	panel.pin:SetShown(open ~= nil)
	panel.pin:SetPinned(open ~= nil and ns.IsPlanned(open))
end

function Show()
	if not isLoaded then
		LoadKept()
	end
	local crafts, options = {}, {}
	for _, trade in ipairs(ns.MyTrades()) do -- what makes things, and what gathers
		if #ns.CraftRecipes(trade.skill) > 0 or ns.IsGathering(trade.skill) then
			table.insert(crafts, trade)
		end
	end
	local isMine = false
	for _, craft in ipairs(crafts) do
		table.insert(options, { key = craft.skill, title = craft.name })
		isMine = isMine or craft.skill == skill
	end
	if not skill and crafts[1] then -- your best one
		skill = crafts[1].skill
		for _, craft in ipairs(crafts) do
			if craft.level > ns.SkillLevel(skill) then
				skill = craft.skill
			end
		end
		filter = ns.IsGathering(skill) and "gather" or filter
		ClearSearch()
	elseif skill and not isMine then
		table.insert(options, { key = skill, title = ns.CRAFTS[skill] })
	end
	panel.crafts:Fill(options, skill, function(chosen)
		if chosen.key ~= skill then
			ClearSearch()
		end
		skill, open = chosen.key, nil
		filter = ns.IsGathering(skill) and "gather" or (filter == "gather" and "missing" or filter) -- a gatherer starts on what to gather
		if place == "map" then -- that map was chosen for the other profession
			place, placeMap = "any", nil
		end
		Keep()
		Show()
	end)
	for _, part in ipairs({ panel.filters, panel.places, panel.sorts, panel.list.scroll }) do
		part:SetShown(skill ~= nil)
	end
	panel.empty:SetShown(skill == nil)
	if skill then
		local hasRecipes, filters = #ns.CraftRecipes(skill) > 0, {}
		if not hasRecipes or not ns.IsGathering(skill) then -- what a profession can do: gather, make, or both
			filter = hasRecipes and (filter == "gather" and "missing" or filter) or "gather"
		end
		for _, option in ipairs(ns.IsGathering(skill) and { GATHER } or {}) do
			table.insert(filters, option)
		end
		for _, option in ipairs(hasRecipes and FILTERS or {}) do
			table.insert(filters, option)
		end
		if ns.IsCooking(skill) then
			table.insert(filters, INGREDIENTS)
		elseif filter == "ingredients" then
			filter = "missing"
		end
		panel.sorts:SetShown(filter ~= "gather" and filter ~= "ingredients") -- best for your skill, always
		panel.find.Instructions:SetText(filter == "gather" and "Find what to gather" or filter == "ingredients" and "Find an ingredient" or "Find a recipe or where it is learned")
		panel.filters:Fill(filters, filter, function(chosen)
			filter = chosen.key
			Keep()
			Show()
		end)
		local places = { { key = "any", title = "Anywhere" }, { key = "here", title = "Where I am" }, { key = "quests", title = "Along my quests" } }
		if placeMap then
			table.insert(places, { key = "map", title = ns.MapName(placeMap) })
		end
		panel.places:Fill(places, place, function(chosen)
			place = chosen.key
			Keep()
			Show()
		end)
		panel.sorts:Fill(SORTS, sort, function(chosen)
			if chosen.key == "reverse" then
				isReversed = not isReversed
			else
				sort, isReversed = chosen.key, false
			end
			Keep()
			Show()
		end, isReversed)
		ShowList()
	end
	ShowPage()
end

-- Opens a profession from another page, with what is missing on a map when one is given.
-- wanted: true for its nodes there rather than its recipes, or the name of a view ("ingredients").
function ns.OpenCraft(newSkill, mapID, wanted)
	if not isLoaded then -- what was kept first, so the view asked for here is not undone by it
		LoadKept()
	end
	if newSkill ~= skill then
		ClearSearch()
	end
	skill, open, filter = newSkill, nil, wanted == true and "gather" or wanted or "missing"
	placeMap, place = mapID or placeMap, mapID and "map" or "any"
	ns.OpenTab("professions")
end

-- Called by the book

function ns.ShowCrafts()
	Show()
end

function ns.RefreshCrafts()
	if panel and panel:IsShown() then
		Show()
	end
end

local function Layout()
	local ui = ns.ui
	local count = ui.IsWide() and 2 or 1
	local width = ui.PlaceColumn(panel.crafts, "left", 1, count)
	panel.crafts:SetHeight(20)
	ui.PlaceColumn(panel.controls, "left", 1, count, ui.VIEWS_HEIGHT)
	panel.controls:SetHeight(24)
	local menu = math.floor((width - 12) / 3)
	for _, part in ipairs({ panel.filters, panel.places, panel.sorts }) do
		part:SetSize(menu, 24)
	end
	-- The page's own search: a profession's recipes are too many to look through (the box in the
	-- top right searches the whole game and narrows no page).
	ui.PlaceColumn(panel.find, "left", 1, count, ui.VIEWS_HEIGHT + ROW)
	panel.find:SetHeight(22)
	ui.StyleSearch(panel.find)
	panel.list:Place("left", 1, count, ui.VIEWS_HEIGHT + 2 * ROW)
	-- Above the open recipe: the way back to the shopping list, and the star
	ui.PlaceColumn(panel.buttons, count == 2 and "left" or "right", count, count)
	panel.buttons:SetHeight(24)
end

function ns.CreateCrafts(body)
	local ui = ns.ui
	panel = CreateFrame("Frame", nil, body)
	panel:SetAllPoints()
	panel.Layout = Layout
	panel.crafts, panel.controls = ui.CreateChoices(panel), CreateFrame("Frame", nil, panel)
	panel.filters, panel.places, panel.sorts = ui.CreateMenu(panel), ui.CreateMenu(panel), ui.CreateMenu(panel)
	panel.filters:SetPoint("LEFT", panel.controls)
	panel.places:SetPoint("LEFT", panel.filters, "RIGHT", 6, 0)
	panel.sorts:SetPoint("LEFT", panel.places, "RIGHT", 6, 0)
	panel.find = CreateFrame("EditBox", nil, panel, "SearchBoxTemplate")
	panel.find:SetAutoFocus(false)
	panel.find.Instructions:SetText("Find a recipe or where it is learned")
	panel.find:HookScript("OnTextChanged", function(self)
		local text = strtrim(self:GetText()):lower()
		if text ~= search then
			search = text
			Show()
		end
	end)
	panel.list, panel.main, panel.more, panel.shopping = ns.CreateFlow(panel), ns.CreateFlow(panel), ns.CreateFlow(panel), ns.CreateFlow(panel)
	panel.map = ns.CreatePreview(panel, ShowPage)
	panel.buttons = CreateFrame("Frame", nil, panel)
	panel.close = ui.CreateButton(panel, "< Shopping list", function()
		Select(nil)
	end)
	panel.close:SetSize(130, 22)
	panel.close:SetPoint("LEFT", panel.buttons)
	panel.pin = ui.CreatePinButton(panel, function()
		ns.TogglePlan(open)
		Show()
	end)
	panel.pin:SetPoint("RIGHT", panel.buttons)
	panel.empty = ui.AddText(panel, ns.Font("GameFontNormalLarge"))
	panel.empty:SetPoint("TOPLEFT", 84, -91)
	panel.empty:SetText("You have not learned a profession with recipes yet.")
	return panel
end
