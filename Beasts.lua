-- Beast lore for hunters: which beasts can be tamed, what each brings to Beast Training, and what
-- this hunter can already teach a pet.
-- The data is Data/Pets.lua. Which beast brings which ability is Classic data, so Journal also keeps
-- what it sees in the game: a beast tamed here, with the abilities it came with, outranks the database.
-- JournalCharDB.beastTraining = { [ability] = best rank } is read from the Beast Training window.
-- JournalDB.beasts = { [npc ID] = { family = family ID, teaches = { [ability] = rank } } }, seen when tamed.
local _, ns = ...

local TAME_BEAST = 1515

local function IsHunter()
	return select(2, UnitClass("player")) == "HUNTER"
end
ns.IsHunter = IsHunter

-- Data

local families, familyByName = {}, {}
function ns.PetFamily(id)
	if families[id] == nil then
		local text = ns.PET_FAMILIES[id]
		if text then
			local name, icon, diet, skills = strsplit(";", text)
			families[id] = { id = id, name = name, icon = tonumber(icon), diet = tonumber(diet), skills = { strsplit(",", skills) } }
		else
			families[id] = false
		end
	end
	return families[id] or nil
end

-- The family of a name the game gives, such as UnitCreatureFamily's.
function ns.PetFamilyByName(name)
	if not next(familyByName) then
		for id in pairs(ns.PET_FAMILIES) do
			familyByName[ns.PetFamily(id).name] = id
		end
	end
	return name and familyByName[name] and ns.PetFamily(familyByName[name])
end

local skills = {}
-- An ability: { name, isTrainer (the pet trainer teaches it), ranks = { { id, level } }, families = { IDs } }
function ns.PetSkill(name)
	if skills[name] == nil then
		local text = ns.PET_SKILLS[name]
		if text then
			local _, how, list, learners = strsplit(";", text)
			local skill = { name = name, isTrainer = how == "trainer", ranks = {}, families = {} }
			for id, level in list:gmatch("(%d+):(%d+)") do
				table.insert(skill.ranks, { id = tonumber(id), level = tonumber(level) })
			end
			for id in learners:gmatch("%d+") do
				table.insert(skill.families, tonumber(id))
			end
			skill.icon = C_Spell.GetSpellTexture(skill.ranks[1].id)
			skills[name] = skill
		else
			skills[name] = false
		end
	end
	return skills[name] or nil
end

local function Seen()
	JournalDB = JournalDB or {}
	JournalDB.beasts = JournalDB.beasts or {}
	return JournalDB.beasts
end

-- A beast a hunter can tame: { id, family, teaches = { { name, rank } }, isSeen } or nil.
-- isSeen: tamed in this game, so what it brings is certain.
function ns.Beast(npcID)
	local seen = Seen()[npcID]
	local text = ns.BEASTS[npcID]
	if not seen and not text then
		return nil
	end
	local beast = { id = npcID, teaches = {}, isSeen = seen ~= nil }
	if seen then
		beast.family = seen.family
		for name, rank in pairs(seen.teaches) do
			table.insert(beast.teaches, { name = name, rank = rank })
		end
	else
		local family, list = strsplit(";", text)
		beast.family = tonumber(family)
		for name, rank in list:gmatch("([^,:]+):(%d+)") do
			table.insert(beast.teaches, { name = name, rank = tonumber(rank) })
		end
	end
	table.sort(beast.teaches, function(a, b) return a.name < b.name end)
	return beast
end

local function EachBeast(callback)
	for npcID in pairs(ns.BEASTS) do
		callback(npcID)
	end
	for npcID in pairs(Seen()) do
		if not ns.BEASTS[npcID] then
			callback(npcID)
		end
	end
end

-- What you know

local function Taught()
	JournalCharDB = JournalCharDB or {}
	JournalCharDB.beastTraining = JournalCharDB.beastTraining or {}
	return JournalCharDB.beastTraining
end

-- True once Beast Training has been read, so a missing ability is really missing.
function ns.HasReadBeastTraining()
	return next(Taught()) ~= nil
end

-- The best rank of an ability this hunter can teach. Beast Training lists exactly that, so once it
-- has been read it alone says; a pet can know ranks its hunter never learned (a fresh tame, or one
-- since abandoned). Until then the pet out now is the only hint.
function ns.KnownPetRank(name)
	if ns.HasReadBeastTraining() then
		return Taught()[name] or 0
	end
	local out = UnitExists("pet") and UnitName("pet")
	local pet = out and JournalCharDB and JournalCharDB.pets and JournalCharDB.pets[out]
	return pet and pet.spells and pet.spells[name] or 0
end

-- Whether this hunter's ranks are known: Beast Training was read, or no pet was ever tamed, so nothing is known.
local function KnowsRanks()
	if not IsHunter() then
		return false
	end
	return ns.HasReadBeastTraining() or (UnitLevel("player") < 10 and not next(JournalCharDB and JournalCharDB.pets or {}))
end

-- The text of what a beast brings, and whether any of it is new to you.
function ns.BeastTeachText(beast)
	local parts, isNew = {}, false
	local knows = KnowsRanks()
	for _, taught in ipairs(beast.teaches) do
		local fresh = knows and taught.rank > ns.KnownPetRank(taught.name)
		isNew = isNew or fresh
		table.insert(parts, ("%s %d%s"):format(taught.name, taught.rank, fresh and " (new)" or ""))
	end
	return table.concat(parts, ", "), isNew
end

-- Where to find them

local function Creature(npcID)
	return ns.Lore("creature", npcID)
end

-- The beasts to tame on a map: { { beast, creature } }, those that bring something new first, then by level.
function ns.BeastsOnMap(mapID)
	local found = {}
	for _, npcID in ipairs(ns.LoreOnMap("creature", mapID)) do
		local beast = ns.Beast(npcID)
		if beast and ns.PetFamily(beast.family) then
			local _, isNew = ns.BeastTeachText(beast)
			table.insert(found, { beast = beast, creature = Creature(npcID), isNew = isNew })
		end
	end
	table.sort(found, function(a, b)
		if a.isNew ~= b.isNew then
			return a.isNew
		elseif a.creature.low ~= b.creature.low then
			return a.creature.low < b.creature.low
		end
		return a.creature.name < b.creature.name
	end)
	return found
end

-- Which beasts bring each rank: [name][rank] = { npcID }, built once and again after a tame.
local teachIndex
local function Teachers(name, rank)
	if not teachIndex then
		teachIndex = {}
		EachBeast(function(npcID)
			local beast = ns.Beast(npcID)
			for _, taught in ipairs(beast and beast.teaches or {}) do
				local ranks = teachIndex[taught.name] or {}
				teachIndex[taught.name] = ranks
				ranks[taught.rank] = ranks[taught.rank] or {}
				table.insert(ranks[taught.rank], npcID)
			end
		end)
	end
	return teachIndex[name] and teachIndex[name][rank] or {}
end

-- Whether any beast at all brings this ability, placed or not.
local function AnyTeacher(name)
	Teachers(name, 1)
	return teachIndex[name] ~= nil
end

-- The beasts that bring a rank of an ability: { { creature, rank } }, best first: tameable at your
-- level, near you, then the highest level you can tame.
function ns.BeastsTeaching(name, rank)
	local level, here = UnitLevel("player"), C_Map.GetBestMapForUnit("player")
	local continent = ns.ContinentOf(here)
	local found, continents = {}, {}
	for _, npcID in ipairs(Teachers(name, rank)) do
		local creature = Creature(npcID)
		if creature and #creature.places > 0 then
			local map = creature.places[1].map
			if continents[map] == nil then
				continents[map] = ns.ContinentOf(map) or false
			end
			table.insert(found, {
				creature = creature, rank = rank,
				canTame = creature.low <= level,
				isNear = continent ~= nil and continents[map] == continent,
			})
		end
	end
	table.sort(found, function(a, b)
		if a.canTame ~= b.canTame then
			return a.canTame
		elseif a.isNear ~= b.isNear then
			return a.isNear
		elseif a.canTame then
			return a.creature.low > b.creature.low
		end
		return a.creature.low < b.creature.low
	end)
	return found
end

-- The next rank of an ability to look for: the lowest rank above what you know that some beast brings.
function ns.NextBeastRank(name)
	local skill = ns.PetSkill(name)
	for rank = ns.KnownPetRank(name) + 1, skill and #skill.ranks or 0 do
		local beasts = ns.BeastsTeaching(name, rank)
		if #beasts > 0 then
			return rank, beasts
		end
	end
end

-- Pages

local DIET = { "meat", "fish", "cheese", "bread", "fungus", "fruit", "raw meat", "raw fish" }
function ns.DietText(family)
	local foods = {}
	for bit = 1, #DIET do
		if family.diet % 2 ^ bit >= 2 ^ (bit - 1) then
			table.insert(foods, DIET[bit])
		end
	end
	if #foods == 0 then
		return nil
	end
	local last = table.remove(foods)
	return #foods > 0 and ("%s and %s"):format(table.concat(foods, ", "), last) or last
end

local function Levels(creature)
	return creature.low == creature.high and tostring(creature.low) or ("%d-%d"):format(creature.low, creature.high)
end

local function SpellTooltip(spellID)
	return function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetSpellByID(spellID)
		GameTooltip:Show()
	end
end

-- A beast in a list: its family, level and what it brings. Opens its page.
function ns.BeastEntry(beast, creature)
	local family = ns.PetFamily(beast.family)
	local text, isNew = ns.BeastTeachText(beast)
	local row = ns.LoreEntry(creature)
	row.icon, row.texture = nil, family.icon
	row.sub = ("%s, level %s. %s"):format(family.name, Levels(creature), text ~= "" and "Brings " .. text or "Brings no ability")
	row.right = isNew and IsHunter() and "New" or nil
	return row
end

-- The rows of a beast's page: what it is and what taming it teaches.
function ns.TamingEntries(npcID)
	local beast = ns.Beast(npcID)
	local family = beast and ns.PetFamily(beast.family)
	if not family then
		return nil
	end
	local about = { ("A hunter can tame it: a %s."):format(family.name:lower()) }
	local diet = ns.DietText(family)
	if diet then
		table.insert(about, ("It eats %s."):format(diet))
	end
	if #beast.teaches > 0 then
		table.insert(about, beast.isSeen and "What it brings was seen on a tamed one."
			or "What it brings is from Classic records.")
	end
	local entries = { { heading = "Taming" }, { text = table.concat(about, " "), faded = true } }
	local isHunter = KnowsRanks()
	for _, taught in ipairs(beast.teaches) do
		local skill = ns.PetSkill(taught.name)
		local rank = skill and skill.ranks[taught.rank]
		local known = ns.KnownPetRank(taught.name)
		local row = { name = ("%s (Rank %d)"):format(taught.name, taught.rank), texture = skill and skill.icon }
		local parts = { rank and ("Pets learn it at level %d"):format(rank.level) or nil }
		if IsHunter() and known >= taught.rank then
			table.insert(parts, 1, "You know it")
			row.dim = true
		elseif isHunter then
			table.insert(parts, 1, known > 0 and ("New to you: you know rank %d"):format(known) or "New to you")
			row.right = "New"
		end
		row.sub = table.concat(parts, ". ")
		row.onEnter = rank and SpellTooltip(rank.id) or nil
		table.insert(entries, row)
	end
	if #beast.teaches == 0 then
		table.insert(entries, { text = "It brings no ability of its own.", faded = true })
	end
	return entries
end

-- For the Training page: what the pet out could learn from beasts, rank by rank, and where.
-- Returns the pet's name and the rows, or nil without a hunter's pet.
function ns.BeastLessons()
	local petName, family = UnitExists("pet") and UnitName("pet"), nil
	family = petName and ns.PetFamilyByName(UnitCreatureFamily("pet"))
	if not family then
		local record
		petName, record = ns.PetRecord()
		family = record and ns.PetFamilyByName(record.family)
	end
	if not family then
		return nil
	end
	local rows = {}
	for _, name in ipairs(family.skills) do
		local skill = ns.PetSkill(name)
		if skill and not skill.isTrainer then
			local known = ns.KnownPetRank(name)
			local rank, beasts = ns.NextBeastRank(name)
			local row = { texture = skill.icon, name = name }
			local knownText = known > 0 and ("You know rank %d. "):format(known) or ""
			if rank then
				local best = beasts[1].creature
				row.name = ("%s (Rank %d)"):format(name, rank)
				row.sub = ("%sFrom %s, level %s, %s"):format(knownText, best.name, Levels(best), ns.MapName(best.places[1].map))
				row.right = ("Pet level %d"):format(skill.ranks[rank].level)
				row.unknown = true
				row.onClick = function()
					ns.OpenLore("creature", best.id)
				end
				row.onEnter = function(self)
					SpellTooltip(skill.ranks[rank].id)(self)
					GameTooltip:AddLine(" ")
					GameTooltip:AddLine(("Beasts that bring rank %d:"):format(rank))
					for index = 1, math.min(#beasts, 6) do
						local creature = beasts[index].creature
						GameTooltip:AddDoubleLine(creature.name, ("level %s, %s"):format(Levels(creature), ns.MapName(creature.places[1].map)), 1, 1, 1, 0.7, 0.7, 0.7)
					end
					if #beasts > 6 then
						GameTooltip:AddLine(("and %d more"):format(#beasts - 6), 0.7, 0.7, 0.7)
					end
					GameTooltip:Show()
				end
			elseif known >= #skill.ranks then
				row.sub, row.dim = "You know every rank.", true
			elseif known > 0 then
				row.sub = knownText .. "No beast is known to bring a higher rank."
			else
				row.sub = AnyTeacher(name) and "Beasts bring it, but none has a known place."
					or "No record of which beasts bring it."
				row.unknown = true
			end
			table.insert(rows, row)
		end
	end
	table.sort(rows, function(a, b)
		if (a.dim or false) ~= (b.dim or false) then
			return not a.dim
		end
		return a.name < b.name
	end)
	return petName, family, rows
end

-- Reading the game

-- Beast Training is the trainer window with the hunter's own list: every ability whose name is a pet's.
local function ReadBeastTraining()
	local count = GetNumTrainerServices and GetNumTrainerServices() or 0
	if count == 0 then
		return
	end
	-- A class, profession or pet trainer lists few or none of the tame abilities: those are not read.
	-- An ability Forever added after Pets.lua was built is skipped, not a reason to read nothing.
	local found, matched, hasTameSkill = {}, 0, false
	for index = 1, count do
		local name, _, _, _, rankText = GetTrainerServiceInfo(index)
		local skill = name and ns.PET_SKILLS[name] and ns.PetSkill(name)
		if skill then
			matched = matched + 1
			hasTameSkill = hasTameSkill or not skill.isTrainer
			local rank = tonumber(rankText and rankText:match("(%d+)")) or 1
			found[name] = math.max(found[name] or 0, rank)
		end
	end
	if not hasTameSkill or matched < count / 2 then
		return
	end
	local taught = Taught()
	for name, rank in pairs(found) do
		taught[name] = math.max(taught[name] or 0, rank)
	end
end

-- Only what the window lists is read: its filters are the hunter's. Ranks it hides as used are the
-- pet's, and the pet's spellbook has those.
local function ReadAllRanks()
	if not GetNumTrainerServices then
		return
	end
	pcall(ReadBeastTraining)
	if ns.CurrentView and ns.CurrentView() == "training" then
		ns.RefreshBook()
	end
end

ns.ReadBeastTraining = ReadAllRanks

-- A tame: the beast in your target when Tame Beast is cast, and the pet that comes of it.
local taming -- { npcID, time }
local function NpcID(unit)
	local guid = UnitGUID(unit)
	local kind, _, _, _, _, id = strsplit("-", guid or "")
	return (kind == "Creature") and tonumber(id) or nil
end

local function RecordTame()
	if not (taming and GetTime() - taming.time < 60 and UnitExists("pet")) then
		return
	end
	-- Only the beast that was tamed: Call Pet after a broken tame brings back an old pet.
	local kind, _, _, _, _, id = strsplit("-", UnitGUID("pet") or "")
	if kind ~= "Pet" or tonumber(id) ~= taming.npcID then
		return
	end
	local family = ns.PetFamilyByName(UnitCreatureFamily("pet"))
	if not (family and ns.ReadPet()) then
		return
	end
	local _, pet = ns.PetRecord()
	local teaches = {}
	for name, rank in pairs(pet.spells) do
		local skill = ns.PetSkill(name)
		if skill and not skill.isTrainer then
			teaches[name] = rank
		end
	end
	Seen()[taming.npcID] = { family = family.id, teaches = teaches }
	taming, teachIndex = nil, nil
end

local reader = CreateFrame("Frame")
reader:SetScript("OnEvent", function(self, event, unit, _, spellID)
	if event == "PLAYER_LOGIN" then
		if not IsHunter() then
			return
		end
		for _, name in ipairs({ "TRAINER_SHOW", "TRAINER_UPDATE" }) do
			pcall(self.RegisterEvent, self, name)
		end
		for _, name in ipairs({ "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_INTERRUPTED",
			"UNIT_SPELLCAST_FAILED", "UNIT_PET" }) do
			pcall(self.RegisterUnitEvent, self, name, "player")
		end
	elseif event == "TRAINER_SHOW" or event == "TRAINER_UPDATE" then
		ReadAllRanks()
	elseif event == "UNIT_PET" then
		if unit == "player" and taming then
			C_Timer.After(1, RecordTame)
		end
	elseif event == "UNIT_SPELLCAST_INTERRUPTED" or event == "UNIT_SPELLCAST_FAILED" then
		if unit == "player" and spellID == TAME_BEAST then
			taming = nil
		end
	elseif unit == "player" and (spellID == TAME_BEAST or C_Spell.GetSpellName(spellID) == C_Spell.GetSpellName(TAME_BEAST)) then
		local npcID = NpcID("target")
		taming = npcID and { npcID = npcID, time = GetTime() } or nil
	end
end)
reader:RegisterEvent("PLAYER_LOGIN")
