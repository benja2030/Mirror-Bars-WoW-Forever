-- Mirror Bars: options window and Settings > AddOns panel
--
-- Layout: a header with the logo, a sidebar with one entry per page, and
-- the page itself, made of "cards" (framed sections with a title).

local ADDON_NAME, ns = ...

local WINDOW_WIDTH, WINDOW_HEIGHT = 580, 450
local HEADER_HEIGHT = 64          -- below the title bar
local CONTENT_TOP = -(26 + HEADER_HEIGHT + 10)
local SIDEBAR_WIDTH = 140
local CONTENT_LEFT = 14 + SIDEBAR_WIDTH + 12
local CONTENT_WIDTH = WINDOW_WIDTH - CONTENT_LEFT - 16
local CARD_PAD = 14               -- inner padding of a card
local CARD_TOP = -34              -- first row inside a card, below its title
local GAP = 10                    -- space between cards

local window
local widgets = {}     -- widgets with a :Refresh() to reload their value
local summaries = {}   -- things that change text when settings change

local BACKDROP = {
	bgFile = "Interface\\Buttons\\WHITE8X8",
	edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
	tile = false, edgeSize = 12,
	insets = { left = 3, right = 3, top = 3, bottom = 3 },
}

local function RefreshWidgets()
	for _, w in ipairs(widgets) do
		pcall(w.Refresh, w)
	end
end

---------------------------------------------------------------------------
-- Small widget helpers
---------------------------------------------------------------------------

local function Label(parent, text, x, y, font)
	local fs = parent:CreateFontString(nil, "ARTWORK", font or "GameFontHighlight")
	fs:SetPoint("TOPLEFT", x, y)
	fs:SetJustifyH("LEFT")
	fs:SetText(text)
	return fs
end

-- Grey explanation text that wraps inside its parent
local function Note(parent, text, x, y, width)
	local fs = parent:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	fs:SetPoint("TOPLEFT", x, y)
	fs:SetWidth(width)
	fs:SetJustifyH("LEFT")
	fs:SetTextColor(0.65, 0.65, 0.65)
	fs:SetText(text)
	return fs
end

local function AddTooltip(frame, text)
	if not text then return end
	frame:HookScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(text, 1, 1, 1, 1, true)
		GameTooltip:Show()
	end)
	frame:HookScript("OnLeave", function() GameTooltip:Hide() end)
end

local function Checkbox(parent, label, x, y, get, set, tooltip)
	local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
	cb:SetSize(26, 26)
	cb:SetPoint("TOPLEFT", x, y)
	local text = cb.Text or cb.text or cb:CreateFontString(nil, "ARTWORK")
	text:ClearAllPoints()
	text:SetPoint("LEFT", cb, "RIGHT", 2, 1)
	text:SetFontObject("GameFontHighlight")
	text:SetText(label)
	cb:SetScript("OnClick", function(self)
		set(self:GetChecked() and true or false)
		ns.Refresh()
	end)
	cb.Refresh = function(self) self:SetChecked(get() and true or false) end
	AddTooltip(cb, tooltip)
	widgets[#widgets + 1] = cb
	return cb
end

local function Button(parent, text, width, onClick)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(width, 24)
	b:SetText(text)
	b:SetScript("OnClick", onClick)
	return b
end

-- Slider: Blizzard's modern slider with steppers, or a classic one as fallback
local function Slider(parent, label, x, y, width, minValue, maxValue, step, get, set, format)
	Label(parent, label, x, y)

	local ok, s = pcall(CreateFrame, "Frame", nil, parent, "MinimalSliderWithSteppersTemplate")
	if ok and s and s.Init and MinimalSliderWithSteppersMixin then
		-- The value is drawn to the right of the slider, outside its frame:
		-- leave room for it inside the given width
		s:SetSize(width - 50, 20)
		s:SetPoint("TOPLEFT", x, y - 18)
		local formatters = {}
		if CreateMinimalSliderFormatter then
			local right = MinimalSliderWithSteppersMixin.Label.Right
			formatters[right] = CreateMinimalSliderFormatter(right, format)
		end
		s:Init(get(), minValue, maxValue, (maxValue - minValue) / step, formatters)
		s:RegisterCallback(MinimalSliderWithSteppersMixin.Event.OnValueChanged, function(_, value)
			if s.loading then return end
			set(value)
			ns.Refresh()
		end, s)
		s.Refresh = function(self)
			self.loading = true
			self:SetValue(get())
			self.loading = false
		end
	else
		s = CreateFrame("Slider", nil, parent, "BackdropTemplate")
		s:SetOrientation("HORIZONTAL")
		s:SetSize(width - 50, 17)
		s:SetPoint("TOPLEFT", x, y - 20)
		s:SetMinMaxValues(minValue, maxValue)
		s:SetValueStep(step)
		s:SetObeyStepOnDrag(true)
		s:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
		s:SetBackdrop({
			bgFile = "Interface\\Buttons\\UI-SliderBar-Background",
			edgeFile = "Interface\\Buttons\\UI-SliderBar-Border",
			tile = true, tileSize = 8, edgeSize = 8,
			insets = { left = 3, right = 3, top = 6, bottom = 6 },
		})
		local valueText = s:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
		valueText:SetPoint("LEFT", s, "RIGHT", 8, 0)
		s:SetScript("OnValueChanged", function(self, value)
			value = math.floor(value / step + 0.5) * step
			valueText:SetText(format(value))
			if self.loading then return end
			set(value)
			ns.Refresh()
		end)
		s.Refresh = function(self)
			self.loading = true
			self:SetValue(get())
			valueText:SetText(format(get()))
			self.loading = false
		end
	end
	widgets[#widgets + 1] = s
	return s
end

-- A framed section with a title. Controls go inside it, starting at CARD_TOP.
local function Card(page, title, y, height)
	local card = CreateFrame("Frame", nil, page, BackdropTemplateMixin and "BackdropTemplate" or nil)
	card:SetPoint("TOPLEFT", 0, y)
	card:SetPoint("TOPRIGHT", 0, y)
	card:SetHeight(height)
	if card.SetBackdrop then
		card:SetBackdrop(BACKDROP)
		card:SetBackdropColor(0, 0, 0, 0.35)
		card:SetBackdropBorderColor(0.6, 0.6, 0.6, 0.5)
	end
	local fs = card:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	fs:SetPoint("TOPLEFT", CARD_PAD, -12)
	fs:SetText(title)
	-- Thin gold line under the title
	local line = card:CreateTexture(nil, "ARTWORK")
	line:SetColorTexture(1, 0.82, 0, 0.2)
	line:SetHeight(1)
	line:SetPoint("TOPLEFT", CARD_PAD, -28)
	line:SetPoint("TOPRIGHT", -CARD_PAD, -28)
	return card
end

---------------------------------------------------------------------------
-- Condition dropdown (checkboxes + opacity submenu), like UI Visibility
---------------------------------------------------------------------------

local function Summary(set, emptyText, alpha, conditions)
	local first, count = nil, 0
	for _, c in ipairs(conditions) do
		if set[c.key] then
			count = count + 1
			first = first or c.label
		end
	end
	local text = count == 0 and emptyText or (count == 1 and first or (count .. " conditions"))
	return text .. " (" .. alpha .. "%)"
end

local dropdownCount = 0

local function ConditionDropdown(parent, x, y, width, setKey, emptyText, alphaKey, alphaLabel, conditions)
	local db = ns.db
	conditions = conditions or ns.CONDITIONS
	local function Toggle(key)
		db[setKey][key] = (not db[setKey][key]) or nil
		ns.Refresh()
	end
	local function SetAlpha(value)
		db[alphaKey] = value
		ns.Refresh()
	end
	local function Text()
		return Summary(db[setKey], emptyText, db[alphaKey], conditions)
	end

	local dd
	local ok = pcall(function()
		dd = CreateFrame("DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
	end)

	if ok and dd and dd.SetupMenu then
		dd:SetWidth(width)
		dd:SetPoint("TOPLEFT", x, y)
		dd:SetupMenu(function(_, rootDescription)
			for _, c in ipairs(conditions) do
				rootDescription:CreateCheckbox(c.label,
					function() return db[setKey][c.key] and true or false end,
					function() Toggle(c.key) end)
			end
			rootDescription:CreateDivider()
			local sub = rootDescription:CreateButton(alphaLabel .. ": " .. db[alphaKey] .. "%")
			for value = 0, 100, 10 do
				sub:CreateRadio(value .. "%",
					function() return db[alphaKey] == value end,
					function() SetAlpha(value) end)
			end
		end)
		local function Update()
			if dd.OverrideText then
				dd:OverrideText(Text())
			elseif dd.Text then
				dd.Text:SetText(Text())
			end
		end
		summaries[#summaries + 1] = Update
	else
		-- Older clients: classic dropdown
		dropdownCount = dropdownCount + 1
		dd = CreateFrame("Frame", "MirrorBarsDropdown" .. dropdownCount, parent, "UIDropDownMenuTemplate")
		dd:SetPoint("TOPLEFT", x - 16, y + 2)
		UIDropDownMenu_SetWidth(dd, width - 30)
		UIDropDownMenu_Initialize(dd, function(_, level, menuList)
			local info
			if level == 1 then
				for _, c in ipairs(conditions) do
					info = UIDropDownMenu_CreateInfo()
					info.text = c.label
					info.isNotRadio = true
					info.keepShownOnClick = true
					info.checked = db[setKey][c.key] and true or false
					info.func = function() Toggle(c.key) end
					UIDropDownMenu_AddButton(info, level)
				end
				info = UIDropDownMenu_CreateInfo()
				info.text = alphaLabel .. ": " .. db[alphaKey] .. "%"
				info.notCheckable = true
				info.hasArrow = true
				info.menuList = "alpha"
				UIDropDownMenu_AddButton(info, level)
			elseif menuList == "alpha" then
				for value = 0, 100, 10 do
					info = UIDropDownMenu_CreateInfo()
					info.text = value .. "%"
					info.checked = db[alphaKey] == value
					info.func = function()
						SetAlpha(value)
						CloseDropDownMenus()
					end
					UIDropDownMenu_AddButton(info, level)
				end
			end
		end)
		summaries[#summaries + 1] = function() UIDropDownMenu_SetText(dd, Text()) end
	end
	return dd
end

---------------------------------------------------------------------------
-- Pages
-- Each builder gets an empty page frame (CONTENT_WIDTH wide) to fill.
---------------------------------------------------------------------------

local lockButton
local INNER = CONTENT_WIDTH - 2 * CARD_PAD   -- usable width inside a card
local COLUMN2 = CARD_PAD + math.floor(INNER / 2)

local PAGES = {}

PAGES[#PAGES + 1] = { title = "General", build = function(page, db)
	local card = Card(page, "Mirror bars", 0, 226)
	local y = CARD_TOP
	Checkbox(card, "Show mirror bars", CARD_PAD - 4, y,
		function() return db.enabled end,
		function(v) db.enabled = v end)
	Checkbox(card, "Minimap icon", COLUMN2 - 4, y,
		function() return not db.minimap.hide end,
		function(v)
			db.minimap.hide = not v
			if ns.UpdateMinimapIcon then ns.UpdateMinimapIcon() end
		end)
	y = y - 38
	Slider(card, "Size", CARD_PAD, y, INNER, 30, 200, 5,
		function() return math.floor(db.scale * 100 + 0.5) end,
		function(v) db.scale = v / 100 end,
		function(v) return string.format("%d%%", v) end)
	y = y - 50
	Checkbox(card, "Align horizontally", CARD_PAD - 4, y,
		function() return db.alignX end,
		function(v) db.alignX = v end,
		"Keep the copies centered on the original bars from left to right. "
			.. "They follow the originals when those move, and you can only move them up and down.")
	Checkbox(card, "Align vertically", COLUMN2 - 4, y,
		function() return db.alignY end,
		function(v) db.alignY = v end,
		"Keep the copies centered on the original bars from top to bottom, so they sit on top of them. "
			.. "They follow the originals when those move, and you can only move them sideways.\n\n"
			.. "Tip: with both on, use \"Swap with copies\" in Original bars to replace the originals.")
	y = y - 36
	local half = math.floor((INNER - 10) / 2)
	lockButton = Button(card, "Unlock to move", half, function()
		ns.SetUnlocked(not ns.IsUnlocked())
	end)
	lockButton:SetPoint("TOPLEFT", CARD_PAD, y)
	local reset = Button(card, "Reset position", half, function()
		ns.ResetPosition()
	end)
	reset:SetPoint("LEFT", lockButton, "RIGHT", 10, 0)
	y = y - 32
	Note(card, "Unlock, then drag the blue area to move the copies.", CARD_PAD, y, INNER)

	local help = Card(page, "Commands", -226 - GAP, 96)
	Note(help, "|cffffd100/mbars|r  open this window\n"
		.. "|cffffd100/mbars lock|r, |cffffd100unlock|r, |cffffd100reset|r, |cffffd100scale 0.8|r\n"
		.. "|cffffd100/mbars status|r  why the copies aren't visible\n"
		.. "|cffffd100/mbars cpu|r  measure CPU use for 10 seconds",
		CARD_PAD, CARD_TOP, INNER)
end }

PAGES[#PAGES + 1] = { title = "Visibility", build = function(page, db)
	local card = Card(page, "When to show the copies", 0, 254)
	local y = CARD_TOP - 4
	local ddX = CARD_PAD + 90
	Label(card, "Show when", CARD_PAD, y - 6)
	ConditionDropdown(card, ddX, y, INNER - 90, "showWhen", "Always", "alphaShown", "Opacity when shown")
	y = y - 36
	Label(card, "Hide when", CARD_PAD, y - 6)
	ConditionDropdown(card, ddX, y, INNER - 90, "hideWhen", "Never", "alphaHidden", "Opacity when hidden")
	y = y - 38
	Checkbox(card, "Fade in and out smoothly", CARD_PAD - 4, y,
		function() return db.fade end,
		function(v) db.fade = v end,
		"Also used for the original bars.")
	y = y - 32
	-- Fade duration in tenths of a second (0.1 s to 2 s)
	Slider(card, "Fade duration (longer is smoother)", CARD_PAD, y, INNER, 1, 20, 1,
		function() return math.floor((db.fadeTime or 0.2) * 10 + 0.5) end,
		function(v) db.fadeTime = math.floor(v + 0.5) / 10 end,
		function(v) return string.format("%.1f s", v / 10) end)
	y = y - 54
	Note(card, "With nothing ticked in \"Show when\" the copies are always shown. "
		.. "\"Hide when\" wins over \"Show when\". The opacity of each is in the last entry of its list.",
		CARD_PAD, y, INNER)
end }

PAGES[#PAGES + 1] = { title = "Original bars", build = function(page, db)
	local card = Card(page, "Blizzard's action bars", 0, 252)
	local y = CARD_TOP - 4
	local ddX = CARD_PAD + 90
	Label(card, "Hide when", CARD_PAD, y - 6)
	ConditionDropdown(card, ddX, y, INNER - 90, "origHideWhen", "Never", "origAlphaHidden",
		"Opacity when hidden", ns.ORIGINAL_CONDITIONS)
	y = y - 38
	Checkbox(card, "Show them while the mouse is over them", CARD_PAD - 4, y,
		function() return db.origHover end,
		function(v) db.origHover = v end)
	y = y - 36

	Label(card, "Quick set", CARD_PAD, y, "GameFontHighlightSmall")
	y = y - 16
	local presets = {
		{ "Never", nil },
		{ "Always", "always" },
		{ "Swap with copies", "copies" },
	}
	-- Each button as wide as its text plus room for the borders
	local x = CARD_PAD
	for _, preset in ipairs(presets) do
		local b = Button(card, preset[1], 80, function()
			db.origHideWhen = {}
			if preset[2] then db.origHideWhen[preset[2]] = true end
			ns.Refresh()
			RefreshWidgets()
		end)
		local fs = b:GetFontString()
		local textWidth = fs and fs:GetStringWidth() or 0
		if textWidth <= 0 then
			-- Font not measured yet: estimate from the length of the text
			textWidth = #preset[1] * 7
		end
		local width = math.max(80, math.ceil(textWidth) + 32)
		b:SetWidth(width)
		b:SetPoint("TOPLEFT", x, y)
		x = x + width + 8
	end
	y = y - 36
	Note(card, "Only the bars you copy (see Bars) are faded. They are made transparent, "
		.. "not hidden, so your keybinds keep working. While invisible they can't be clicked "
		.. "(in combat, only if they can't show up at all). They come back in Edit Mode.",
		CARD_PAD, y, INNER)
end }

PAGES[#PAGES + 1] = { title = "Bars", build = function(page, db)
	local rows = math.ceil(#ns.BARS / 2)
	local height = -CARD_TOP + rows * 28 + 44
	local card = Card(page, "Bars to copy", 0, height)
	local y = CARD_TOP
	for i, bar in ipairs(ns.BARS) do
		local column = (i - 1) % 2
		local row = math.floor((i - 1) / 2)
		Checkbox(card, bar.label, (column == 0 and CARD_PAD or COLUMN2) - 4, y - row * 28,
			function() return db.bars[i] ~= false end,
			function(v)
				if v then db.bars[i] = nil else db.bars[i] = false end
			end)
	end
	y = y - rows * 28 - 6
	local function SetAll(value)
		for i = 1, #ns.BARS do
			if value then db.bars[i] = nil else db.bars[i] = false end
		end
		ns.Refresh()
		RefreshWidgets()
	end
	local all = Button(card, "All", 90, function() SetAll(true) end)
	all:SetPoint("TOPLEFT", CARD_PAD, y)
	local none = Button(card, "None", 90, function() SetAll(false) end)
	none:SetPoint("LEFT", all, "RIGHT", 6, 0)
end }

PAGES[#PAGES + 1] = { title = "Display", build = function(page, db)
	local card = Card(page, "What the copies show", 0, 130)
	local y = CARD_TOP
	Checkbox(card, "Tooltips", CARD_PAD - 4, y,
		function() return db.tooltips end,
		function(v) db.tooltips = v end,
		"Show the spell tooltip when the mouse is over a copy.")
	Checkbox(card, "Keybinds", COLUMN2 - 4, y,
		function() return db.hotkeys end,
		function(v) db.hotkeys = v end)
	y = y - 28
	Checkbox(card, "Macro names", CARD_PAD - 4, y,
		function() return db.macroNames end,
		function(v) db.macroNames = v end)
	Checkbox(card, "Item counts and charges", COLUMN2 - 4, y,
		function() return db.counts end,
		function(v) db.counts = v end)
	y = y - 28
	Checkbox(card, "Proc glow", CARD_PAD - 4, y,
		function() return db.procGlow end,
		function(v) db.procGlow = v end,
		"Copy the glow shown when a spell procs.")
	Checkbox(card, "Bar art", COLUMN2 - 4, y,
		function() return db.barArt end,
		function(v) db.barArt = v end,
		"Copy the bars' art, like Action Bar 1's background and end caps when Edit Mode's \"Hide Bar Art\" is off.")
end }

PAGES[#PAGES + 1] = { title = "Interaction", build = function(page, db)
	local card = Card(page, "Using the copies", 0, 160)
	local y = CARD_TOP
	Checkbox(card, "Click to use abilities", CARD_PAD - 4, y,
		function() return db.clickable end,
		function(v) db.clickable = v end,
		"Clicking a copy uses the ability, like the original button.\n\n"
			.. "While this is on, the copies can't be moved, resized or rearranged in combat "
			.. "(they can still fade). Changes made in combat apply when it ends.")
	y = y - 28
	Checkbox(card, "Drag and drop to change abilities", CARD_PAD - 4, y,
		function() return db.dragDrop end,
		function(v) db.dragDrop = v end,
		"Drag spells, items or macros onto a copy to place them, or drag them off to remove them. "
			.. "The original bar changes too, since both use the same slot.\n\n"
			.. "Works out of combat. If \"Lock Action Bars\" is on, hold Shift to drag off.")
	y = y - 36
	Note(card, "Invisible copies can't be clicked. With \"Click to use\" on, this is decided "
		.. "when combat starts. Hover an option for details.", CARD_PAD, y, INNER)
end }

---------------------------------------------------------------------------
-- The window
---------------------------------------------------------------------------

local function RefreshSummaries()
	if not window then return end
	for _, fn in ipairs(summaries) do
		pcall(fn)
	end
	if lockButton then
		lockButton:SetText(ns.IsUnlocked() and "Lock" or "Unlock to move")
	end
end
ns.OnRefresh = RefreshSummaries

local function SavePosition(f)
	local point, _, relPoint, x, y = f:GetPoint()
	local page = ns.db.window and ns.db.window.page
	ns.db.window = { point = point, relPoint = relPoint, x = x, y = y, page = page }
end

-- Sidebar entry: gold text and a gold bar on the left when selected
local function NavButton(parent, text)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(SIDEBAR_WIDTH - 8, 26)

	b.selected = b:CreateTexture(nil, "BACKGROUND")
	b.selected:SetAllPoints()
	b.selected:SetColorTexture(1, 0.82, 0, 0.12)
	b.selected:Hide()

	b.accent = b:CreateTexture(nil, "ARTWORK")
	b.accent:SetColorTexture(1, 0.82, 0, 0.9)
	b.accent:SetWidth(3)
	b.accent:SetPoint("TOPLEFT")
	b.accent:SetPoint("BOTTOMLEFT")
	b.accent:Hide()

	local hl = b:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.07)

	b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	b.text:SetPoint("LEFT", 12, 0)
	b.text:SetText(text)

	b.SetSelected = function(self, on)
		self.selected:SetShown(on)
		self.accent:SetShown(on)
		self.text:SetFontObject(on and "GameFontNormal" or "GameFontHighlight")
	end
	return b
end

local function CreateWindow()
	local db = ns.db

	local ok, f = pcall(CreateFrame, "Frame", "MirrorBarsOptions", UIParent, "BasicFrameTemplateWithInset")
	if not ok or not f then
		f = CreateFrame("Frame", "MirrorBarsOptions", UIParent, "BackdropTemplate")
		f:SetBackdrop({
			bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
			edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
			tile = true, tileSize = 32, edgeSize = 32,
			insets = { left = 11, right = 12, top = 12, bottom = 11 },
		})
		local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
		close:SetPoint("TOPRIGHT", -4, -4)
	end

	f:SetSize(WINDOW_WIDTH, WINDOW_HEIGHT)
	f:SetFrameStrata("DIALOG")
	f:SetToplevel(true)
	f:SetMovable(true)
	f:EnableMouse(true)
	f:SetClampedToScreen(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		self:SetUserPlaced(false)
		SavePosition(self)
	end)
	f:Hide()

	if db.window and db.window.point then
		f:SetPoint(db.window.point, UIParent, db.window.relPoint, db.window.x, db.window.y)
	else
		f:SetPoint("CENTER")
	end

	-- Escape closes it
	tinsert(UISpecialFrames, "MirrorBarsOptions")

	local title = f.TitleText or f.title
	if not title then
		title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		title:SetPoint("TOP", 0, -6)
	end
	title:SetText("Mirror Bars")

	-- Header: logo, name and a short description
	local header = CreateFrame("Frame", nil, f)
	header:SetPoint("TOPLEFT", 12, -26)
	header:SetPoint("TOPRIGHT", -12, -26)
	header:SetHeight(HEADER_HEIGHT)

	local headerBg = header:CreateTexture(nil, "BACKGROUND")
	headerBg:SetAllPoints()
	-- Green to red, like the two halves of the logo (plain grey on clients
	-- without color-object gradients)
	headerBg:SetColorTexture(1, 1, 1, 1)
	local gradient = headerBg.SetGradient and CreateColor and pcall(headerBg.SetGradient, headerBg,
		"HORIZONTAL", CreateColor(0.25, 0.4, 0.15, 0.35), CreateColor(0.4, 0.15, 0.1, 0.35))
	if not gradient then
		headerBg:SetColorTexture(0.3, 0.3, 0.3, 0.3)
	end

	local logo = header:CreateTexture(nil, "ARTWORK")
	logo:SetSize(HEADER_HEIGHT - 4, HEADER_HEIGHT - 4)
	logo:SetPoint("LEFT", 6, 0)
	logo:SetTexture(ns.LOGO)

	local name = header:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	name:SetPoint("TOPLEFT", logo, "TOPRIGHT", 10, -10)
	name:SetText("Mirror Bars")

	local tagline = header:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	tagline:SetPoint("TOPLEFT", name, "BOTTOMLEFT", 0, -4)
	tagline:SetTextColor(0.8, 0.8, 0.8)
	tagline:SetText("Copies of your action bars that follow the originals.")

	local version = C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(ADDON_NAME, "Version")
		or (GetAddOnMetadata and GetAddOnMetadata(ADDON_NAME, "Version"))
	if version then
		local v = header:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
		v:SetPoint("TOPRIGHT", -8, -8)
		v:SetText("v" .. version)
	end

	local headerLine = header:CreateTexture(nil, "ARTWORK")
	headerLine:SetColorTexture(1, 0.82, 0, 0.35)
	headerLine:SetHeight(1)
	headerLine:SetPoint("BOTTOMLEFT")
	headerLine:SetPoint("BOTTOMRIGHT")

	-- Sidebar
	local sidebar = CreateFrame("Frame", nil, f, BackdropTemplateMixin and "BackdropTemplate" or nil)
	sidebar:SetPoint("TOPLEFT", 14, CONTENT_TOP)
	sidebar:SetPoint("BOTTOMLEFT", 14, 14)
	sidebar:SetWidth(SIDEBAR_WIDTH)
	if sidebar.SetBackdrop then
		sidebar:SetBackdrop(BACKDROP)
		sidebar:SetBackdropColor(0, 0, 0, 0.35)
		sidebar:SetBackdropBorderColor(0.6, 0.6, 0.6, 0.5)
	end

	-- Pages, built when the window is first opened
	local navButtons, pages = {}, {}
	local function SelectPage(index)
		for i, page in ipairs(pages) do
			page:SetShown(i == index)
			navButtons[i]:SetSelected(i == index)
		end
		db.window = db.window or {}
		db.window.page = index
	end

	for i, info in ipairs(PAGES) do
		local page = CreateFrame("Frame", nil, f)
		page:SetPoint("TOPLEFT", CONTENT_LEFT, CONTENT_TOP)
		page:SetSize(CONTENT_WIDTH, WINDOW_HEIGHT + CONTENT_TOP - 14)
		page:Hide()
		info.build(page, db)
		pages[i] = page

		local b = NavButton(sidebar, info.title)
		b:SetPoint("TOPLEFT", 4, -6 - (i - 1) * 28)
		b:SetScript("OnClick", function() SelectPage(i) end)
		navButtons[i] = b
	end

	local selected = db.window and db.window.page
	SelectPage((selected and pages[selected]) and selected or 1)

	f:SetScript("OnShow", function()
		RefreshWidgets()
		RefreshSummaries()
	end)

	window = f
	return f
end

function ns.ToggleOptions()
	if not ns.db then return end
	local f = window or CreateWindow()
	f:SetShown(not f:IsShown())
end

function ns.OpenOptions()
	if not ns.db then return end
	local f = window or CreateWindow()
	f:Show()
	f:Raise()
end

---------------------------------------------------------------------------
-- Settings > AddOns > Mirror Bars
---------------------------------------------------------------------------

local function RegisterSettingsPanel()
	local panel = CreateFrame("Frame")
	panel.name = "Mirror Bars"

	local logo = panel:CreateTexture(nil, "ARTWORK")
	logo:SetSize(64, 64)
	logo:SetPoint("TOPLEFT", 12, -12)
	logo:SetTexture(ns.LOGO)

	local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", logo, "TOPRIGHT", 10, -12)
	title:SetText("Mirror Bars")

	local text = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	text:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
	text:SetWidth(520)
	text:SetJustifyH("LEFT")
	text:SetText("Copies of your action bars. The options open in their own window, which you can move and keep open while you play.")

	local open = Button(panel, "Open Mirror Bars options", 220, function()
		if SettingsPanel and SettingsPanel:IsShown() then
			HideUIPanel(SettingsPanel)
		elseif InterfaceOptionsFrame and InterfaceOptionsFrame:IsShown() then
			HideUIPanel(InterfaceOptionsFrame)
		end
		ns.OpenOptions()
	end)
	open:SetPoint("TOPLEFT", logo, "BOTTOMLEFT", 4, -16)

	local hint = panel:CreateFontString(nil, "ARTWORK", "GameFontDisable")
	hint:SetPoint("TOPLEFT", open, "BOTTOMLEFT", 0, -10)
	hint:SetText("You can also type /mbars or click the minimap icon.")

	if Settings and Settings.RegisterCanvasLayoutCategory then
		local category = Settings.RegisterCanvasLayoutCategory(panel, "Mirror Bars")
		Settings.RegisterAddOnCategory(category)
		ns.settingsCategory = category
	elseif InterfaceOptions_AddCategory then
		InterfaceOptions_AddCategory(panel)
	end
end

table.insert(ns.OnSetup, RegisterSettingsPanel)

---------------------------------------------------------------------------
-- Addon compartment (the addons button next to the minimap)
---------------------------------------------------------------------------

function MirrorBars_OnAddonCompartmentClick()
	ns.ToggleOptions()
end

function MirrorBars_OnAddonCompartmentEnter(_, menuButtonFrame)
	GameTooltip:SetOwner(menuButtonFrame or UIParent, "ANCHOR_LEFT")
	GameTooltip:SetText("Mirror Bars")
	GameTooltip:AddLine("Click to open the options.", 1, 1, 1)
	GameTooltip:Show()
end

function MirrorBars_OnAddonCompartmentLeave()
	GameTooltip:Hide()
end
