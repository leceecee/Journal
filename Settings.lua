-- The settings page in the game's options (Options > AddOns > Journal), the text size the
-- pages are written in, and how see-through the windows are.
local _, ns = ...

-- Item tooltips in the book: the items you wear for comparing always come out on the tooltip's left,
-- between it and what you point at. The game puts them on whichever side has room, which flips from
-- page to page; for the book's own tooltips they are moved over when there is room on the left.
-- Ctrl-click on an item tries it on in the game's dressing room, as everywhere in the game. Gives
-- true when it did. link: the item's own link, with its suffix, when there is one.
function ns.PreviewItem(itemID, link)
	if not IsModifiedClick("DRESSUP") or not (itemID or link) then
		return false
	end
	link = link or select(2, C_Item.GetItemInfo(itemID)) or ("item:" .. itemID)
	DressUpItemLink(link)
	return true
end

local tipOwner -- what the last item tooltip of the book belongs to

function ns.ItemTooltipOwner(owner)
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	tipOwner = owner
end

local function CompareOnLeft()
	local one, two = ShoppingTooltip1, ShoppingTooltip2
	if not (tipOwner and GameTooltip:IsShown() and GameTooltip:GetOwner() == tipOwner and one and one:IsShown()) then
		return
	end
	local left, oneLeft = GameTooltip:GetLeft(), one:GetLeft()
	if not left or not oneLeft or oneLeft < left then -- not there yet, or already on the left
		return
	end
	local scale = GameTooltip:GetEffectiveScale()
	local need = one:GetWidth() * one:GetEffectiveScale() + (two and two:IsShown() and two:GetWidth() * two:GetEffectiveScale() or 0)
	if left * scale < need then -- no room on the left: leave them where the game put them
		return
	end
	local top = one:GetTop() and GameTooltip:GetTop() and (one:GetTop() - GameTooltip:GetTop()) * one:GetEffectiveScale() / scale or 0
	one:ClearAllPoints()
	one:SetPoint("TOPRIGHT", GameTooltip, "TOPLEFT", 0, top)
	if two and two:IsShown() then
		two:ClearAllPoints()
		two:SetPoint("TOPRIGHT", one, "TOPLEFT")
	end
end
if TooltipComparisonManager and TooltipComparisonManager.AnchorShoppingTooltips then
	hooksecurefunc(TooltipComparisonManager, "AnchorShoppingTooltips", CompareOnLeft)
end
if GameTooltip_ShowCompareItem then
	hooksecurefunc("GameTooltip_ShowCompareItem", CompareOnLeft)
end

local DEFAULTS = {
	scale = 100, -- the whole book, in percent
	textSize = 100, -- the text in the book, in percent
	opacity = 100, -- the windows while you stand still
	fadeMoving = true, -- fade the windows while you move, unless the mouse is on them
	movingOpacity = 45,
	keepPosition = true, -- open the book where it was left
	escapeCloses = true,
	minimapButton = true, -- a button on the edge of the minimap
	worldMapPursuits = true, -- your pursuits and marks on the game's world map
	questTracker = false, -- Journal's own tracker in place of the game's objective tracker
	routeManual = false, -- the tracker's route goes in the order you give, not the quickest Journal finds
	routeHearth = true, -- the route may use your Hearthstone or Astral Recall
	routeTeleports = true, -- the route may use teleports and portals you can cast or carry
	routeNearby = true, -- a nearby quest you track from the tracker joins your route
	nearbyAroundLevel = false, -- "Pick-ups nearby" lists only quests around your level, not every one you can take
	pathArrow = false, -- an arrow on the screen that walks you along the way, round buildings and up stairs
	journalOpensQuests = true, -- a quest the game would open (the tracker, the map) opens in the book
	journalOpensItems = true, -- an item linked in chat opens in the book, when it has its page
	keyOpensJournal = true, -- the quest log key (L) opens the book
	questTags = true, -- elite, group, dungeon on quest rows
	compareGear = true, -- reward gear against what you wear
	recordDeaths = true,
	shareParty = true, -- Journals in your party show each other's quests
	partyCanDo = false, -- a view of the quests your party can pick up: to try out
	paceBreak = 15, -- minutes away that start a new sitting
	scrollRows = 1, -- rows the mouse wheel moves a notch
}
ns.SETTING_DEFAULTS = DEFAULTS

-- The value of a setting, before and after the saved settings are loaded.
function ns.Setting(key)
	local saved = JournalDB and JournalDB.settings
	local value = saved and saved[key]
	if value == nil then
		return DEFAULTS[key]
	end
	return value
end

-- Text: the book has its own copies of the game's fonts, so their size changes nowhere else.

local fonts = {} -- [game font name] = { font, size }

local function SizeFont(info)
	local path, _, flags = info.font:GetFont()
	info.font:SetFont(path, info.size * ns.Setting("textSize") / 100, flags or "")
end

-- The name of the book's copy of a game font, for CreateFontString and SetFontObject.
function ns.Font(name)
	local own = "Journal" .. name
	if not fonts[name] then
		local font = CreateFont(own)
		font:CopyFontObject(_G[name])
		fonts[name] = { font = font, size = select(2, _G[name]:GetFont()) }
		SizeFont(fonts[name])
	end
	return own
end

local function ResizeText()
	for _, info in pairs(fonts) do
		SizeFont(info)
	end
	if ns.RelayoutBook then
		ns.RelayoutBook() -- rows are measured from their text
	end
end

-- See-through windows. The book fades while you move, like the game's own map.

local WINDOWS = { "JournalFrame", "JournalMapFrame" }
local FADE_SPEED = 4 -- of the full range, a second

local fader = CreateFrame("Frame")
local function TargetAlpha(window)
	local still = ns.Setting("opacity") / 100
	if ns.Setting("fadeMoving") and IsPlayerMoving() and not window:IsMouseOver() then
		return math.min(still, ns.Setting("movingOpacity") / 100)
	end
	return still
end

fader:SetScript("OnUpdate", function(_, elapsed)
	for _, name in ipairs(WINDOWS) do
		local window = _G[name]
		if window and window:IsShown() then
			local alpha, target = window:GetAlpha(), TargetAlpha(window)
			if math.abs(alpha - target) > 0.005 then
				local step = FADE_SPEED * elapsed
				window:SetAlpha(alpha < target and math.min(target, alpha + step) or math.max(target, alpha - step))
			end
		end
	end
end)

local function UpdateEscape()
	for index = #UISpecialFrames, 1, -1 do
		if UISpecialFrames[index] == "JournalFrame" then
			table.remove(UISpecialFrames, index)
		end
	end
	-- While the map window is open it closes first; the book joins again when it closes.
	if ns.Setting("escapeCloses") and not (JournalMapFrame and JournalMapFrame:IsShown()) then
		table.insert(UISpecialFrames, "JournalFrame")
	end
end
ns.UpdateEscape = UpdateEscape

-- What a change does at once.
local ON_CHANGE = {
	scale = function()
		if ns.FitBook then
			ns.FitBook()
		end
	end,
	textSize = ResizeText,
	escapeCloses = UpdateEscape,
	keyOpensJournal = function()
		if ns.UpdateQuestLogKey then
			ns.UpdateQuestLogKey()
		end
	end,
	partyCanDo = function()
		if ns.RefreshBook then
			ns.RefreshBook()
		end
	end,
	shareParty = function(value)
		if ns.PartySettingChanged then
			ns.PartySettingChanged(value)
		end
	end,
	minimapButton = function()
		if ns.UpdateMinimapButton then
			ns.UpdateMinimapButton()
		end
	end,
	worldMapPursuits = function()
		if ns.RefreshWorldMap then
			ns.RefreshWorldMap()
		end
	end,
	keepPosition = function(value)
		if not value and JournalCharDB then
			JournalCharDB.bookPosition = nil
		end
	end,
	questTracker = function(value)
		if ns.ApplyTracker then
			ns.ApplyTracker(value)
		end
	end,
	pathArrow = function()
		if ns.ApplyPathArrow then
			ns.ApplyPathArrow()
		end
	end,
	nearbyAroundLevel = function()
		if ns.DrawTracker and ns.Setting("questTracker") then
			ns.DrawTracker()
		end
	end,
	routeManual = function()
		if ns.RedrawRoute then
			ns.RedrawRoute()
		end
	end,
	routeHearth = function()
		if ns.RedrawRoute then
			ns.RedrawRoute()
		end
	end,
	routeTeleports = function()
		if ns.RedrawRoute then
			ns.RedrawRoute()
		end
	end,
	questTags = function()
		if ns.RefreshBook then
			ns.RefreshBook()
		end
	end,
	compareGear = function()
		if ns.RefreshBook then
			ns.RefreshBook()
		end
	end,
}

-- The page in the game's options

local category

local function AddSetting(key, name, varType)
	local setting = Settings.RegisterAddOnSetting(category, "Journal_" .. key, key, JournalDB.settings, varType, name, DEFAULTS[key])
	setting:SetValueChangedCallback(function(_, value)
		if ON_CHANGE[key] then
			ON_CHANGE[key](value)
		end
	end)
	return setting
end

local function Percent(value)
	return ("%d%%"):format(value)
end

local function AddSlider(key, name, low, high, step, tooltip, format)
	local options = Settings.CreateSliderOptions(low, high, step)
	options:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right, format or Percent)
	return Settings.CreateSlider(category, AddSetting(key, name, Settings.VarType.Number), options, tooltip)
end

local function AddCheckbox(key, name, tooltip)
	return Settings.CreateCheckbox(category, AddSetting(key, name, Settings.VarType.Boolean), tooltip)
end

local function CreatePage()
	local layout
	category, layout = Settings.RegisterVerticalLayoutCategory("Journal")
	local function Header(text)
		layout:AddInitializer(CreateSettingsListSectionHeaderInitializer(text))
	end

	Header("The book")
	AddSlider("scale", "Book size", 70, 130, 5, "The size of the whole book. It never grows past your screen.")
	AddSlider("textSize", "Text size", 50, 150, 5, "The size of the writing in the book. The game's own text stays as it is.")
	AddSlider("scrollRows", "Scroll speed", 1, 10, 1, "How far one turn of the mouse wheel moves a page, in rows.", function(value)
		return value == 1 and "1 row" or ("%d rows"):format(value)
	end)
	AddCheckbox("keepPosition", "Open where it was left", "The book opens where you last moved it, instead of in the middle of the screen.")
	AddCheckbox("escapeCloses", "Escape closes the book", "Pressing Escape closes the book, like the game's own windows.")

	Header("See-through")
	AddSlider("opacity", "Opacity", 40, 100, 5, "How solid the book and the map window are while you stand still.")
	local fade = AddCheckbox("fadeMoving", "Fade while moving", "The book and the map window fade while you move, and come back when the mouse is on them.")
	local moving = AddSlider("movingOpacity", "Opacity while moving", 10, 100, 5, "How solid the windows are while you move.")
	moving:SetParentInitializer(fade, function()
		return ns.Setting("fadeMoving")
	end)

	Header("With the game")
	AddCheckbox("keyOpensJournal", "Quest log key opens Journal", "The key you open the game's quest log with (L) opens the book instead. Your key bindings stay as they are: the game's own quest log is a row on Today.")
	AddCheckbox("journalOpensQuests", "Journal opens quests", "Clicking a quest on the objective tracker, or anywhere the game would open its own quest page, opens it in the book instead. In a fight the game's page opens as usual.")
	AddCheckbox("journalOpensItems", "Journal opens items", "Clicking an item linked in chat opens its page in the book. An item Journal does not know opens the game's small window, as before. Shift- and Ctrl-click stay the game's, and so does any click in a fight.")
	local tracker = AddCheckbox("questTracker", "Journal's quest tracker", "Journal's own tracker takes the place of the game's objective tracker: the quests you track, with their objectives and quest items, the quests you track to pick up, and the creatures, nodes and places you track. Folded under it, the nearest quests you can take in your zone. Off, the game's tracker shows as before.")
	local function UnderTracker(initializer)
		initializer:SetParentInitializer(tracker, function()
			return ns.Setting("questTracker")
		end)
	end
	UnderTracker(AddCheckbox("routeManual", "Order the route yourself", "Off, Journal puts the stops of your route in the quickest order it finds, and orders them again as you go: what a quest asks for comes before its hand-in, and an item you track before the quest that needs it. On, the route goes in the order you shift-click the marks; drag a line in the tracker onto another to move it there."))
	UnderTracker(AddCheckbox("routeHearth", "Route uses your Hearthstone", "The route may take your Hearthstone, or Astral Recall, when it is ready and saves time. Off, it is kept for you to use."))
	UnderTracker(AddCheckbox("routeTeleports", "Route uses teleports", "The route may take a mage teleport you know (with a Rune of Teleportation in your bags), Teleport: Moonglade, or an engineer's teleporter you carry, when it saves time. Portals and passages in the world are always used."))
	UnderTracker(AddCheckbox("pathArrow", "Path arrow", "An arrow on the screen that walks you along the way to where the gold arrow points: round buildings, rocks and water, up stairs and through gates, turning as you turn, with the yards and time left. The gold arrow and the minimap stay as they are. Drag it to move it. Inside dungeons the game gives no position, so it hides there."))
	UnderTracker(AddCheckbox("nearbyAroundLevel", "Pick-ups nearby: around my level", "On, \"Pick-ups nearby\" lists only the quests the game colours green, yellow or orange for you: not grey ones far below your level, nor red ones far above it. Off, every quest you can take there and then."))
	UnderTracker(AddCheckbox("routeNearby", "Tracked nearby quests join the route", "Clicking the mark of a nearby quest in the tracker tracks it to pick up and puts it in your route. Off, it is only tracked: shift-click its mark to put it in the route."))
	AddCheckbox("worldMapPursuits", "Pursuits on the world map", "The game's world map shows where your pursued quests are picked up, with the quests of pursued chains, dungeons and zones, a pursued dungeon's entrance and your marks.")
	AddCheckbox("minimapButton", "Minimap button", "A button on the edge of the minimap: click to open or close the book, right-click for these settings. Drag it to move it.")

	Header("Pages")
	AddCheckbox("questTags", "Mark elite and group quests", "Elite, group, dungeon, raid and PvP quests say so in every list and on their page.")
	AddCheckbox("compareGear", "Compare reward gear", "Quest rewards you can wear are compared with what you wear: an arrow when better in every stat, red when you cannot use them.")
	AddSlider("paceBreak", "New sitting after a break of", 5, 60, 5, "Experience an hour is reckoned over one sitting. Being away this long starts a new one.", function(value)
		return ("%d min"):format(value)
	end)

	Header("Party")
	local share = AddCheckbox("shareParty", "Share with my party", "When others in your party use Journal too, your Journals show each other's quests: a small mark on a quest someone else is on, and how far along they are when you point at it. Nothing shows in chat. In a raid only your own group of five is shown, though the raid's Journals hear your quest log.")
	local canDo = AddCheckbox("partyCanDo", "What my party can do", "The quest lists get one more view: the quests someone else in your party can pick up now, as their Journal sees it.")
	canDo:SetParentInitializer(share, function()
		return ns.Setting("shareParty")
	end)

	Header("Records")
	AddCheckbox("recordDeaths", "Record deaths", "Each death is written down with the killing blow, for the Deaths page and the diary.")

	layout:AddInitializer(CreateSettingsButtonInitializer("", "Centre the book", function()
		if JournalCharDB then
			JournalCharDB.bookPosition = nil
		end
		if JournalFrame then
			JournalFrame:ClearAllPoints()
			JournalFrame:SetPoint("CENTER")
		end
	end, "Moves the book to the middle of the screen.", true))

	Header(("Journal %s. Problems and ideas: %s"):format(ns.Version(), ns.ISSUES))

	Settings.RegisterAddOnCategory(category)
end

ns.ISSUES = "github.com/leceecee/Journal/issues"
ns.RELEASES = "github.com/leceecee/Journal/releases"

function ns.Version()
	local read = C_AddOns and C_AddOns.GetAddOnMetadata or GetAddOnMetadata
	return read and read("Journal", "Version") or ""
end

function ns.OpenSettings()
	Settings.OpenToCategory(category:GetID())
end

-- On every login and reload, a line in chat: the version, a newer one if another Journal has told of
-- it (Version.lua), and how the book is opened. The first time Journal runs, a little more: the quest
-- log key and quest clicks lead to the book unless the settings say otherwise.
local welcome = CreateFrame("Frame")
welcome:RegisterEvent("PLAYER_ENTERING_WORLD")
function ns.Greeting()
	local key = GetBindingKey("TOGGLEQUESTLOG")
	local opens = ns.Setting("keyOpensJournal") and key and ("%s or /journal"):format(GetBindingText(key)) or "/journal"
	local newer = ns.NewerVersion and ns.NewerVersion()
	local version = ns.Version()
	if newer then
		version = ("%s (%s is out: CurseForge or %s)"):format(version, newer, ns.RELEASES)
	end
	if JournalDB.welcomed then
		ns.Print(("Version %s. %s opens the book; /journal help lists the commands."):format(version, opens))
		return
	end
	JournalDB.welcomed = true
	if ns.Setting("keyOpensJournal") and key then
		ns.Print(("%s is ready: %s opens the book, and the game's quest log is a row on its Today page."):format(version, GetBindingText(key)))
	else
		ns.Print(("%s is ready: /journal opens the book."):format(version))
	end
	if ns.Setting("journalOpensQuests") then
		ns.Print("Clicking a quest anywhere opens it in the book. Both can be turned off in the settings; /journal help lists the commands.")
	else
		ns.Print("/journal help lists the commands.")
	end
end

welcome:SetScript("OnEvent", function(self, _, isLogin, isReload)
	self:UnregisterEvent("PLAYER_ENTERING_WORLD")
	if isLogin or isReload then
		ns.Greeting()
	end
end)

local loader = CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:SetScript("OnEvent", function(self, _, name)
	if name ~= "Journal" then
		return
	end
	self:UnregisterEvent("ADDON_LOADED")
	JournalDB = JournalDB or {}
	JournalDB.settings = JournalDB.settings or {}
	for questID in pairs(JournalDB.questRep or {}) do -- what the game really gave, over the data
		ns.ApplySeenReputation(questID)
	end
	CreatePage()
	ResizeText()
	UpdateEscape()
end)
