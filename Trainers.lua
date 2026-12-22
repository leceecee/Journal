-- What trainers teach, as the game shows it. The data has no Horde trainer for some of Forever's
-- own recipes, and no skill they need: a trainer's window names both. Read only: the window's
-- filters are left as you set them, so only what it shows is written down.
-- JournalDB.trainers = { [npc ID] = { name, sides = { Horde = true, ... }, map, x, y, teaches = { [recipe spell ID] = skill needed },
--   costs = { [recipe spell ID] = copper, as the window asked it }, reaction = your standing with them then } }
-- The window asks less from Honored on (10% off, as Training.lua counts it): the full price is worked back from it.
local _, ns = ...

local HONORED, DISCOUNT = 6, 0.9

local function Trainers()
	JournalDB = JournalDB or {}
	JournalDB.trainers = JournalDB.trainers or {}
	return JournalDB.trainers
end

local byName -- [skill name] = { [recipe name] = { recipe, ... } }
-- Two recipes of one craft can share a name: the skill the window asks for tells them apart, and
-- when it does not, none is written down rather than the wrong one.
local function RecipeNamed(skillName, name, skillRank)
	if not byName then
		byName = {}
		for id in pairs(ns.RECIPES) do
			local recipe = ns.Lore("recipe", id)
			local craft = recipe and ns.CRAFTS[recipe.skill]
			local spell = recipe and C_Spell.GetSpellName(recipe.id)
			if craft and spell then
				byName[craft] = byName[craft] or {}
				byName[craft][spell] = byName[craft][spell] or {}
				table.insert(byName[craft][spell], recipe)
			end
		end
	end
	local found = byName[skillName] and byName[skillName][name]
	if not found or #found == 1 then
		return found and found[1]
	end
	local match
	for _, recipe in ipairs(found) do
		if recipe.learn == skillRank then
			if match then
				return nil
			end
			match = recipe
		end
	end
	return match
end

local function Read()
	local guid = UnitGUID("npc")
	local npcID = guid and tonumber((select(6, strsplit("-", guid))))
	if not npcID or not GetNumTrainerServices then
		return
	end
	local teaches, costs, found = {}, {}, 0
	for index = 1, GetNumTrainerServices() do
		local name, _, category = GetTrainerServiceInfo(index)
		local skillName, skillRank = GetTrainerServiceSkillReq(index)
		local recipe = category ~= "header" and name and skillName and RecipeNamed(skillName, name, skillRank)
		if recipe then
			teaches[recipe.id] = skillRank or 0
			costs[recipe.id] = GetTrainerServiceCost and GetTrainerServiceCost(index) or nil
			found = found + 1
		end
	end
	if found == 0 then -- a class trainer, or nothing of a craft shown
		return
	end
	local trainer = Trainers()[npcID] or {}
	-- Every side that has seen them teach: a neutral trainer (Booty Bay, Gadgetzan) serves both.
	trainer.name, trainer.teaches = UnitName("npc"), trainer.teaches or {}
	trainer.sides = trainer.sides or (trainer.side and { [trainer.side] = true }) or {}
	trainer.sides[UnitFactionGroup("player")], trainer.side = true, nil
	local reaction = UnitReaction and UnitReaction("npc", "player")
	if reaction ~= trainer.reaction then
		trainer.costs = {} -- asked at another standing: those prices are not comparable
	end
	trainer.costs, trainer.reaction = trainer.costs or {}, reaction
	for id, rank in pairs(teaches) do
		trainer.teaches[id] = rank
		trainer.costs[id] = costs[id] or trainer.costs[id]
	end
	local mapID = C_Map.GetBestMapForUnit("player")
	local spot = mapID and C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(mapID, "player")
	if spot then -- where you stand: next to them
		trainer.map, trainer.x, trainer.y = mapID, spot.x, spot.y
	end
	Trainers()[npcID] = trainer
	ns.ForgetRecipeWays()
end

-- A trainer's full price for a recipe, in copper, from what the window asked; nil when not seen,
-- or seen without knowing your standing then.
local function FullCost(trainer, recipeID)
	local asked = trainer and trainer.reaction and trainer.costs and trainer.costs[recipeID]
	if not asked then
		return nil
	end
	return trainer.reaction >= HONORED and math.floor(asked / DISCOUNT + 0.5) or asked
end

function ns.SeenTrainerCost(npcID, recipeID)
	return FullCost(JournalDB and JournalDB.trainers and JournalDB.trainers[npcID], recipeID)
end

-- The trainers seen teaching a recipe: { { npcID, entry, rank, cost } }. entry is the creature's lore,
-- or its name and the place it was seen for one the data does not know.
function ns.SeenTrainers(recipe)
	local found = {}
	for npcID, trainer in pairs(JournalDB and JournalDB.trainers or {}) do
		local rank = trainer.teaches and trainer.teaches[recipe.id]
		local mine = UnitFactionGroup("player")
		local sides = trainer.sides or (trainer.side and { [trainer.side] = true })
		if rank and (not sides or sides[mine]) then -- one who teaches your side
			local entry = ns.Lore("creature", npcID)
				or { name = trainer.name, places = trainer.map and { { map = trainer.map, x = trainer.x, y = trainer.y } } or {} }
			table.insert(found, { npcID = npcID, entry = entry, rank = rank, cost = FullCost(trainer, recipe.id) })
		end
	end
	return found
end

local reader = CreateFrame("Frame")
reader:RegisterEvent("TRAINER_SHOW")
reader:RegisterEvent("TRAINER_UPDATE")
reader:SetScript("OnEvent", Read)

-- Who trains each profession: every trainer the recipes name, and those whose window you saw.
-- { [skill line] = { [npc ID] = true } }. The data part is read once.
local fromData
local function TrainerIndex()
	if not fromData then
		fromData = {}
		for id in pairs(ns.RECIPES) do
			local recipe = ns.Lore("recipe", id)
			for _, trainer in ipairs(recipe and recipe.trainers or {}) do
				fromData[recipe.skill] = fromData[recipe.skill] or {}
				fromData[recipe.skill][trainer[1]] = true
			end
		end
	end
	local index = {}
	for skill, npcs in pairs(fromData) do
		index[skill] = {}
		for npcID in pairs(npcs) do
			index[skill][npcID] = true
		end
	end
	for npcID, trainer in pairs(Trainers()) do
		for recipeID in pairs(trainer.teaches or {}) do
			local recipe = ns.Lore("recipe", recipeID)
			if recipe then
				index[recipe.skill] = index[recipe.skill] or {}
				index[recipe.skill][npcID] = true
			end
		end
	end
	return index
end

-- The npc IDs that train a profession.
function ns.CraftTrainers(skill)
	local found = {}
	for npcID in pairs(TrainerIndex()[skill] or {}) do
		table.insert(found, npcID)
	end
	table.sort(found)
	return found
end

-- The profession a creature trains ("First Aid"), or nil.
local trains
function ns.TrainerCraft(npcID)
	if not trains then
		trains = {}
		for skill, npcs in pairs(TrainerIndex()) do
			for id in pairs(npcs) do
				trains[id] = ns.CRAFTS[skill]
			end
		end
	end
	return trains[npcID]
end
