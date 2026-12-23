-- A heading with room below it to write in your own words.
local _, ns = ...

local HEADER = 32
local MIN_HEIGHT = 90

local function Saved(notes)
	JournalCharDB.noteSizes = JournalCharDB.noteSizes or {}
	JournalCharDB.noteSizes[notes.sizeKey] = JournalCharDB.noteSizes[notes.sizeKey] or {}
	return JournalCharDB.noteSizes[notes.sizeKey]
end

-- How tall the heading is, with its divider: it grows with the text size.
local function Header(notes)
	local textHeight = math.ceil(notes.heading:GetStringHeight())
	return math.max(HEADER, textHeight + 16), textHeight
end

-- How tall the notes are: only the heading when folded, else as dragged, within the page.
local function Height(notes, default, most)
	local saved = Saved(notes)
	if saved.isFolded then
		return (Header(notes))
	end
	return math.max(MIN_HEIGHT, math.min(saved.height or default, math.max(MIN_HEIGHT, most)))
end

-- The divider under the heading, and the writing under that: placed by the heading's text,
-- so again whenever the text changes.
local function PlaceHeader(notes)
	local header, textHeight = Header(notes)
	notes.divider:SetPoint("TOPLEFT", 0, -(textHeight + 4))
	notes.divider:SetPoint("TOPRIGHT", 0, -(textHeight + 4))
	notes.scroll:SetPoint("TOPLEFT", 0, -header)
	notes.hint:SetPoint("TOPLEFT", 2, -header - 2)
	notes.handle:SetHeight(header - 4)
end

local function Resize(notes, width, height)
	notes:SetSize(width, height)
	notes.box:SetWidth(width - 30)
	PlaceHeader(notes)
	local isOpen = not Saved(notes).isFolded
	notes.scroll:SetShown(isOpen)
	notes.hint:SetShown(isOpen and notes.box:GetText() == "")
	notes.fold:SetTexture(isOpen and "Interface\\Buttons\\UI-MinusButton-Up" or "Interface\\Buttons\\UI-PlusButton-Up")
	ns.UpdateScrollBar(notes.scroll, notes.box:GetHeight())
end

-- Shows a text without calling onWrite.
local function Load(notes, title, text)
	notes.heading:SetText(title)
	PlaceHeader(notes)
	if notes.box:GetText() ~= text then
		notes.box:SetText(text)
	end
	notes.hint:SetShown(text == "" and not Saved(notes).isFolded)
end

-- The heading is a handle: drag it up or down to give the notes more or less of the page,
-- or click its button to fold them away. onLayout() places the page again.
local function AddHandle(notes, onLayout)
	local handle = CreateFrame("Button", nil, notes)
	notes.handle = handle
	handle:SetPoint("TOPLEFT")
	handle:SetPoint("TOPRIGHT", -20, 0)
	handle:SetHeight(HEADER - 4)
	handle:RegisterForDrag("LeftButton")
	handle:SetScript("OnDragStart", function()
		local saved = Saved(notes)
		local _, startY = GetCursorPosition()
		local startHeight, scale = notes:GetHeight(), notes:GetEffectiveScale()
		saved.isFolded = nil
		handle:SetScript("OnUpdate", function()
			local _, y = GetCursorPosition()
			saved.height = math.floor(startHeight + (y - startY) / scale)
			onLayout()
		end)
	end)
	handle:SetScript("OnHide", function() -- a drag ends with the page
		handle:SetScript("OnUpdate", nil)
	end)
	handle:SetScript("OnDragStop", function()
		handle:SetScript("OnUpdate", nil)
		onLayout()
		ns.RefreshBook()
	end)
	handle:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText(notes.heading:GetText())
		GameTooltip:AddLine("Drag up or down to give your notes more or less room.", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	handle:SetScript("OnLeave", GameTooltip_Hide)
	local button = CreateFrame("Button", nil, notes)
	button:SetSize(14, 14)
	button:SetPoint("TOPRIGHT", -2, -4)
	notes.fold = button:CreateTexture(nil, "ARTWORK")
	notes.fold:SetAllPoints()
	notes.fold:SetAlpha(0.45) -- as faint as the buttons of the other headings until pointed at
	button:SetScript("OnClick", function()
		local saved = Saved(notes)
		saved.isFolded = not saved.isFolded or nil
		PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
		onLayout()
		ns.RefreshBook()
	end)
	button:SetScript("OnEnter", function(self)
		notes.fold:SetAlpha(1)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText(Saved(notes).isFolded and "Open your notes" or "Fold your notes away")
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", function()
		notes.fold:SetAlpha(0.45)
		GameTooltip:Hide()
	end)
end

-- onWrite(text) is called for every change the player makes. key: where its size is kept.
function ns.CreateNotes(parent, hint, onWrite, key, onLayout)
	local ui = ns.ui
	local notes = CreateFrame("Frame", nil, parent)
	notes.Resize, notes.Load, notes.Height, notes.sizeKey = Resize, Load, Height, key
	notes.heading = ui.AddText(notes, ns.Font("GameFontNormalLarge"))
	notes.heading:SetPoint("TOPLEFT", 0, -2)
	local divider = notes:CreateTexture(nil, "ARTWORK")
	notes.divider = divider
	divider:SetAtlas("spellbook-divider")
	divider:SetPoint("TOPLEFT", 0, -20)
	divider:SetPoint("TOPRIGHT", 0, -20)
	divider:SetHeight(7)
	local scroll = CreateFrame("ScrollFrame", nil, notes, "UIPanelScrollFrameTemplate")
	scroll.scrollBarHideable = 1
	ns.SetWheel(scroll)
	scroll:SetPoint("TOPLEFT", 0, -HEADER)
	scroll:SetPoint("BOTTOMRIGHT", -26, 0)
	local box = CreateFrame("EditBox", nil, scroll)
	box:SetMultiLine(true)
	box:SetAutoFocus(false)
	box:SetFontObject(ns.Font("GameFontNormal"))
	box:SetTextColor(unpack(ui.INK))
	box:SetShadowColor(0, 0, 0, 0)
	box:SetMaxLetters(4000)
	box:SetScript("OnEscapePressed", box.ClearFocus)
	box:SetScript("OnTextChanged", function(self, isTyped)
		notes.hint:SetShown(self:GetText() == "")
		ns.UpdateScrollBar(scroll, self:GetHeight())
		if isTyped then
			onWrite(self:GetText())
		end
	end)
	scroll:SetScrollChild(box)
	scroll:EnableMouse(true) -- a click anywhere on the notes starts writing
	scroll:SetScript("OnMouseDown", function()
		box:SetFocus()
	end)
	notes.hint = ui.AddText(notes, ns.Font("GameFontNormal"), ui.FADED_INK)
	notes.hint:SetPoint("TOPLEFT", 2, -HEADER - 2)
	notes.hint:SetText(hint)
	notes.box, notes.scroll = box, scroll
	AddHandle(notes, onLayout)
	return notes
end
