-- What your pets know: the spellbook of a hunter's pet or a warlock's demon, read whenever one is
-- out and kept per character, so Training can say which skills are already learned.
-- JournalCharDB.pets = { [pet name] = { family, level, time, spells = { [spell name] = rank } } }
local _, ns = ...

local function Records()
	JournalCharDB = JournalCharDB or {}
	JournalCharDB.pets = JournalCharDB.pets or {}
	return JournalCharDB.pets
end

local function Bank()
	return Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Pet
end

-- Reads the pet that is out now. Returns true when it was read.
function ns.ReadPet()
	local book, bank = C_SpellBook, Bank()
	local name = UnitExists("pet") and UnitName("pet")
	if not (book and bank and book.HasPetSpells and book.GetSpellBookItemName and name) then
		return false
	end
	local count = book.HasPetSpells()
	if not count or count == 0 then
		return false
	end
	local spells = {}
	for index = 1, count do
		local spell, sub = book.GetSpellBookItemName(index, bank)
		if spell then
			spells[spell] = math.max(spells[spell] or 0, tonumber(sub and sub:match("(%d+)")) or 1)
		end
	end
	Records()[name] = { family = UnitCreatureFamily("pet"), level = UnitLevel("pet"), time = time(), spells = spells }
	return true
end

-- The pet whose spellbook speaks for you: the one out now, else the last one read of that family
-- (any family when none is given). Returns its name and record, or nil.
function ns.PetRecord(family)
	local records = Records()
	local out = UnitExists("pet") and UnitName("pet")
	if out and records[out] and (not family or records[out].family == family) then
		return out, records[out]
	end
	local bestName, best
	for name, record in pairs(records) do
		if (not family or record.family == family) and (not best or (record.time or 0) > (best.time or 0)) then
			bestName, best = name, record
		end
	end
	return bestName, best
end

local reader = CreateFrame("Frame")
local pending = false
local function ReadSoon()
	if pending then
		return
	end
	pending = true
	C_Timer.After(1, function()
		pending = false
		if ns.ReadPet() and ns.CurrentView and ns.CurrentView() == "training" then
			ns.RefreshBook()
		end
	end)
end
reader:SetScript("OnEvent", function(self, event, unit)
	if event == "PLAYER_ENTERING_WORLD" then
		local _, class = UnitClass("player")
		if class ~= "HUNTER" and class ~= "WARLOCK" then -- the classes with pets
			self:UnregisterAllEvents()
			return
		end
		self.isPetClass = true
		for _, name in ipairs({ "UNIT_PET", "PET_BAR_UPDATE", "SPELLS_CHANGED" }) do
			pcall(self.RegisterEvent, self, name) -- skipped where this client lacks it
		end
	elseif not self.isPetClass or event == "UNIT_PET" and unit ~= "player" then
		return
	end
	ReadSoon()
end)
reader:RegisterEvent("PLAYER_ENTERING_WORLD")
