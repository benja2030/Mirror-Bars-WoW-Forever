-- Mirror Bars
-- Read-only copies of Blizzard's action bars. The copies show icons, cooldowns,
-- keybinds, counts, range/usable colors and tooltips, but can't be clicked.
-- They are plain (non-secure) frames, so they can be moved, faded or shown
-- at any time, even in combat.

local ADDON_NAME, ns = ...

local issecret = issecretvalue or function() return false end
ns.issecret = issecret

-- Addon logo (Media\Logo.tga, 256x256) and small icon (Media\Icon.tga, 64x64)
ns.LOGO = "Interface\\AddOns\\" .. ADDON_NAME .. "\\Media\\Logo"
ns.ICON = "Interface\\AddOns\\" .. ADDON_NAME .. "\\Media\\Icon"

ns.BARS = {
	{ prefix = "ActionButton",              label = "Action Bar 1" },
	{ prefix = "MultiBarBottomLeftButton",  label = "Action Bar 2" },
	{ prefix = "MultiBarBottomRightButton", label = "Action Bar 3" },
	{ prefix = "MultiBarRightButton",       label = "Action Bar 4" },
	{ prefix = "MultiBarLeftButton",        label = "Action Bar 5" },
	{ prefix = "MultiBar5Button",           label = "Action Bar 6" },
	{ prefix = "MultiBar6Button",           label = "Action Bar 7" },
	{ prefix = "MultiBar7Button",           label = "Action Bar 8" },
}
local BUTTONS_PER_BAR = 12
local SYNC_INTERVAL = 0.1       -- cheap checks (shown, conditions, glow)
local FULL_SYNC_INTERVAL = 2    -- full copy of every button, as a safety net
local SLOW_SYNC_EVERY = 5       -- heavier safety nets every 5 full syncs (10 s)
local FADE_TIME = 0.2            -- default fade duration, in seconds

local DEFAULTS = {
	enabled = true,
	scale = 0.8,
	bars = {},          -- bars[i] == false means "don't mirror bar i"
	showWhen = {},      -- empty means "always"
	hideWhen = {},
	alphaShown = 100,
	alphaHidden = 0,
	fade = true,
	fadeTime = FADE_TIME, -- seconds for a full fade (0.1 to 2)
	tooltips = true,
	hotkeys = true,
	macroNames = true,
	counts = true,
	procGlow = true,
	barArt = true,      -- copy the bars' art (Action Bar 1's "Bar Art")
	clickable = false,  -- click the copies to use the abilities
	dragDrop = false,   -- drag spells onto / off the copies (changes the originals)
	alignX = false,     -- keep the copies centered on the originals horizontally
	alignY = false,     -- ... and vertically (on top of them)
	minimap = { hide = false, minimapPos = 220 },
	-- Original (Blizzard) bars: faded when a condition applies. They are only
	-- made transparent, never hidden, so keybinds keep working and the copies
	-- keep following them.
	origHideWhen = {},  -- empty means "never touch the originals"
	origAlphaHidden = 0,
	origHover = true,   -- show them while the mouse is over them
	-- point, relPoint, x, y: saved once the copies are moved
	-- window: saved position of the options window
}

local db
local mirrors = {}

-- Copies with something to update. Instead of looking at all 96 copies every
-- frame, changes put the copy in this queue and only those get updated.
local queue, queued = {}, {}
local spareQueue = {}
local function Queue(m)
	if not queued[m] then
		queued[m] = true
		queue[#queue + 1] = m
	end
end
local function MarkAll(m)
	m.dirty = true
	Queue(m)
end

-- Copies whose pressed state is followed frame by frame (only while pressed)
local watchPressed = {}

-- Optional measuring (/mbars cpu): time and count per part of the addon
local prof
local now = debugprofilestop
local function Measure(name, start)
	local entry = prof[name]
	if not entry then
		entry = { time = 0, count = 0 }
		prof[name] = entry
	end
	entry.count = entry.count + 1
	if start then
		entry.time = entry.time + (now() - start)
	end
end
local needsLayout = true
-- True a moment after entering the world, once Blizzard (and Edit Mode)
-- have placed the bars. The default position is only saved after that.
local barsSettled = false
local unlocked = false
local currentAlpha = 1

-- Once a clickable (secure) button exists inside the copies, the game
-- protects the copies too: in combat they can still fade, but can't be
-- shown, hidden, moved or resized. Those changes wait until combat ends.
local hasClickers = false
local function CombatLocked()
	return hasClickers and InCombatLockdown()
end

---------------------------------------------------------------------------
-- Visibility conditions (same set as UI Visibility)
---------------------------------------------------------------------------

local root -- defined below

-- Area covered by the copies, as offsets from the root's center in the
-- root's own units (set by Layout). The root itself is a single point, so
-- it can't be used for "mouse over" or for keeping the copies on screen.
local copyBounds

local function IsMouseOverCopies()
	if not copyBounds or not root:IsShown() then return false end
	local cx, cy = root:GetCenter()
	if not cx then return false end
	local s = root:GetEffectiveScale()
	local mx, my = GetCursorPosition()
	mx, my = mx / s, my / s
	local b = copyBounds
	return mx >= cx + b.left and mx <= cx + b.right
		and my >= cy + b.bottom and my <= cy + b.top
end

local function IsMoving()
	local speed = GetUnitSpeed("player")
	if issecret(speed) then return false end
	return (speed or 0) > 0
end

ns.CONDITIONS = {
	{ key = "hover",     label = "Mouse over it",             test = IsMouseOverCopies },
	{ key = "combat",    label = "In combat",                 test = function() return InCombatLockdown() or UnitAffectingCombat("player") end },
	{ key = "nocombat",  label = "Out of combat",             test = function() return not (InCombatLockdown() or UnitAffectingCombat("player")) end },
	{ key = "target",    label = "I have a target",           test = function() return UnitExists("target") end },
	{ key = "enemy",     label = "My target is an enemy",     test = function() return UnitExists("target") and UnitCanAttack("player", "target") end },
	{ key = "group",     label = "In a group",                test = function() return IsInGroup() end },
	{ key = "instance",  label = "In an instance",            test = function() return (IsInInstance()) end },
	{ key = "resting",   label = "Resting (inn or city)",     test = function() return IsResting() end },
	{ key = "mounted",   label = "Mounted",                   test = function() return IsMounted() end },
	{ key = "flying",    label = "Flying",                    test = function() return IsFlying() end },
	{ key = "swimming",  label = "Swimming",                  test = function() return IsSwimming() end },
	{ key = "moving",    label = "Moving",                    test = IsMoving },
	{ key = "still",     label = "Standing still",            test = function() return not IsMoving() end },
	{ key = "cursor",    label = "Dragging a spell or item",  test = function() return GetCursorInfo() ~= nil end },
}

local function HasAny(set)
	for _, value in pairs(set) do
		if value then return true end
	end
	return false
end

local function AnyTrue(set, conditions)
	for _, c in ipairs(conditions or ns.CONDITIONS) do
		if set[c.key] then
			local ok, result = pcall(c.test)
			if ok and result then return true end
		end
	end
	return false
end

local function TargetAlpha()
	if unlocked then return 1 end
	local shown = not HasAny(db.showWhen) or AnyTrue(db.showWhen)
	if HasAny(db.hideWhen) and AnyTrue(db.hideWhen) then
		shown = false
	end
	return (shown and db.alphaShown or db.alphaHidden) / 100
end

-- Conditions for fading the original bars: two of their own, then the
-- shared ones ("Mouse over it" is left out: it means the copies there, and
-- the originals have their own "show on mouse over" option)
ns.ORIGINAL_CONDITIONS = {
	{ key = "always", label = "Always", test = function() return true end },
	{ key = "copies", label = "The copies are visible",
		test = function() return root:IsShown() and currentAlpha > 0.05 end },
}
for _, c in ipairs(ns.CONDITIONS) do
	if c.key ~= "hover" then
		ns.ORIGINAL_CONDITIONS[#ns.ORIGINAL_CONDITIONS + 1] = c
	end
end

---------------------------------------------------------------------------
-- Root frame (holds every mirror, keeps the original arrangement)
---------------------------------------------------------------------------

root = CreateFrame("Frame", "MirrorBarsFrame", UIParent)
root:SetMovable(true)
-- Not clamped by the game: the root is a single point that can be far from
-- the copies. ClampRoot keeps the copies themselves on screen instead.
root:SetSize(1, 1)
ns.root = root

-- The root is a single point. Each copy is placed around it at the same
-- offset its original has from the center of the screen (times the scale),
-- so nothing depends on how wide the bars are or which slots are shown.

-- Area used to drag the copies while unlocked
local dragArea = CreateFrame("Frame", nil, root)
dragArea:SetFrameLevel(root:GetFrameLevel() + 50)
dragArea:Hide()

-- Copy of the bars' art (Action Bar 1's background, end caps, page
-- number...), drawn behind the copies
local artHolder = CreateFrame("Frame", nil, root)
artHolder:SetAllPoints(root)
artHolder:SetFrameLevel(root:GetFrameLevel())

dragArea.bg = dragArea:CreateTexture(nil, "BACKGROUND")
dragArea.bg:SetAllPoints()
dragArea.bg:SetColorTexture(0, 0.6, 1, 0.25)

dragArea.label = dragArea:CreateFontString(nil, "OVERLAY", "GameFontNormal")
dragArea.label:SetPoint("BOTTOM", dragArea, "TOP", 0, 4)
dragArea.label:SetText("Mirror Bars: drag to move")

-- Moves the root so the area covered by the copies stays on screen.
-- Returns the root's new center in its own units, or nil if unknown.
local function ClampRoot()
	local cx, cy = root:GetCenter()
	if not cx then return nil end
	local b = copyBounds
	if b then
		local k = root:GetScale()
		local w, h = UIParent:GetWidth() / k, UIParent:GetHeight() / k
		local function Shift(low, high, size)
			if high - low >= size or low < 0 then return -low end
			if high > size then return size - high end
			return 0
		end
		local dx = Shift(cx + b.left, cx + b.right, w)
		local dy = Shift(cy + b.bottom, cy + b.top, h)
		if dx ~= 0 or dy ~= 0 then
			cx, cy = cx + dx, cy + dy
			root:ClearAllPoints()
			root:SetPoint("CENTER", UIParent, "BOTTOMLEFT", cx, cy)
		end
	end
	return cx, cy
end

-- Saved position: the root's center, in UIParent units (doesn't change with scale)
local function SavePosition()
	local cx, cy = ClampRoot()
	if not cx then return end
	local k = root:GetScale()
	db.cx, db.cy = cx * k, cy * k
	root:ClearAllPoints()
	root:SetPoint("CENTER", UIParent, "BOTTOMLEFT", cx, cy)
end

dragArea:SetScript("OnDragStart", function()
	root:StartMoving()
end)

dragArea:SetScript("OnDragStop", function()
	root:StopMovingOrSizing()
	root:SetUserPlaced(false)
	SavePosition()
	-- Aligned axes snap back to the originals
	if db.alignX or db.alignY then needsLayout = true end
end)

---------------------------------------------------------------------------
-- Helpers to find the parts of a Blizzard button
---------------------------------------------------------------------------

local function Part(src, key, suffix)
	return src[key] or (src:GetName() and _G[src:GetName() .. suffix])
end

local function NoSecrets(...)
	for i = 1, select("#", ...) do
		if issecret((select(i, ...))) then return false end
	end
	return true
end

---------------------------------------------------------------------------
-- Cooldowns
-- Addon code can't pass secret numbers to SetCooldown, so when Blizzard
-- updates the original we ask the API for a duration object instead, which
-- addons are allowed to use. Plain numbers are still copied directly.
-- The look of the cooldown (edge, swipe, bling, colors, textures) is
-- copied from the original too, so the animation matches.
---------------------------------------------------------------------------

local AB = C_ActionBar or {}

local function CopyFromDuration(cd, getter, action)
	if not action or not getter or not cd.SetCooldownFromDurationObject then
		return false
	end
	local ok, duration = pcall(getter, action)
	if ok and duration then
		return (pcall(cd.SetCooldownFromDurationObject, cd, duration))
	end
	return false
end

local TIMER_METHODS = {
	"SetCooldown",
	"SetCooldownUNIX",
	"SetCooldownDuration",
	"SetCooldownFromDurationObject",
}

-- Setters that change how the cooldown looks, with their getters if any
local LOOK_METHODS = {
	{ "SetDrawSwipe", "GetDrawSwipe" },
	{ "SetDrawEdge", "GetDrawEdge" },
	{ "SetDrawBling", "GetDrawBling" },
	{ "SetReverse", "GetReverse" },
	{ "SetUseCircularEdge", "GetUseCircularEdge" },
	{ "SetEdgeScale", "GetEdgeScale" },
	{ "SetSwipeColor" },
	{ "SetSwipeTexture" },
	{ "SetEdgeTexture" },
	{ "SetBlingTexture" },
	{ "SetHideCountdownNumbers" },
	{ "SetCountdownAbbrevThreshold" },
	{ "SetMinimumCountdownDuration" },
	{ "SetTexCoordRange" },
}

-- from: Blizzard cooldown, to: our cooldown, getAction: returns the action slot,
-- durationGetter: C_ActionBar function returning a duration object
local function MirrorCooldown(from, to, getAction, durationGetter)
	if not from then return end

	for _, method in ipairs(TIMER_METHODS) do
		if from[method] then
			hooksecurefunc(from, method, function(_, ...)
				local start = prof and now()
				if not CopyFromDuration(to, durationGetter, getAction()) then
					if NoSecrets(...) and to[method] then
						pcall(to[method], to, ...)
					end
				end
				if prof then Measure("cooldowns", start) end
			end)
		end
	end

	if from.Clear then
		hooksecurefunc(from, "Clear", function() to:Clear() end)
	end

	for _, pair in ipairs(LOOK_METHODS) do
		local setter, getter = pair[1], pair[2]
		if from[setter] and to[setter] then
			hooksecurefunc(from, setter, function(_, ...)
				if NoSecrets(...) then
					pcall(to[setter], to, ...)
				end
			end)
			if getter and from[getter] then
				pcall(function() to[setter](to, from[getter](from)) end)
			end
		end
	end

	-- Copy whatever cooldown is already running
	if not CopyFromDuration(to, durationGetter, getAction()) then
		local start, duration = from:GetCooldownTimes()
		if start and duration and NoSecrets(start, duration) and duration > 0 then
			to:SetCooldown(start / 1000, duration / 1000)
		end
	end
end

---------------------------------------------------------------------------
-- Mirror buttons
-- Every texture, mask and text of the original button gets a clone on the
-- copy, with the same art, layer, anchors, font and colors. Each tick the
-- clones copy what changed (icon, shown state, colors, text).
---------------------------------------------------------------------------

local function OnEnter(self)
	-- Invisible copies don't react to the mouse (no glow, no tooltip)
	if currentAlpha <= 0.05 and not unlocked then return end
	-- Hover glow, like the original button
	local m = self.mirror
	if m then
		m.hovered = true
		if m.highlightClone then m.highlightClone:Show() end
	end
	if not db.tooltips then return end
	local action = self.src.action
	if action and HasAction(action) then
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetAction(action)
		GameTooltip:Show()
	end
end

local function OnLeave(self)
	local m = self and self.mirror
	if m then
		m.hovered = false
		if m.highlightClone then m.highlightClone:Hide() end
	end
	GameTooltip:Hide()
end

-- Regions to clone: the button's own, plus the text container some clients use
local function CollectRegions(src)
	local list = {}
	local function add(frame, onTop)
		if not frame or not frame.GetRegions then return end
		for _, region in ipairs({ frame:GetRegions() }) do
			list[#list + 1] = { src = region, onTop = onTop }
		end
	end
	add(src, false)
	add(src.TextOverlayContainer, true)
	return list
end

local function CloneRegion(p, m)
	local r = p.src
	local kind = r:GetObjectType()
	p.kind = kind
	if kind == "Texture" then
		local layer, sublevel = r:GetDrawLayer()
		if m.src.GetHighlightTexture and r == m.src:GetHighlightTexture() then
			-- The hover glow: drawn on top and shown by our own hover code,
			-- because the game only shows the HIGHLIGHT layer for the frame
			-- under the mouse (the click button may be on top of the copy)
			p.highlight = true
			p.owner = m
			layer, sublevel = "OVERLAY", 7
		elseif m.src.GetPushedTexture and r == m.src:GetPushedTexture() then
			-- The pressed glow: the game draws it from the button state, so
			-- we show it ourselves when the original (or the copy) is pressed
			p.pushed = true
			p.owner = m
		end
		p.clone = (p.onTop and m.overlay or m):CreateTexture(nil, layer, nil, sublevel)
		if p.highlight then
			m.highlightClone = p.clone
		end
	elseif kind == "MaskTexture" then
		p.clone = m:CreateMaskTexture()
		local atlas = r.GetAtlas and r:GetAtlas()
		if atlas then
			p.clone:SetAtlas(atlas, false)
		elseif r:GetTexture() then
			p.clone:SetTexture(r:GetTexture(), "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
		end
	elseif kind == "FontString" then
		-- Texts always go above the cooldown swipe, like on the original
		p.clone = m.overlay:CreateFontString(nil, (r:GetDrawLayer()))
		p.clone:SetWordWrap(false)
		if r == Part(m.src, "HotKey", "HotKey") then
			p.role = "hotkeys"
		elseif r == Part(m.src, "Name", "Name") then
			p.role = "macroNames"
		elseif r == Part(m.src, "Count", "Count") then
			p.role = "counts"
		end
	end
	return p.clone ~= nil
end

local function IsPressed(m)
	return m.pressing or m.srcPressed
end

local function SyncTexture(p)
	local r, c = p.src, p.clone
	-- Hover and pressed glows keep their art ready even while hidden
	if not r:IsShown() and not p.highlight and not p.pushed then
		c:Hide()
		return
	end
	local atlas = r:GetAtlas()
	if atlas then
		if issecret(atlas) or p.atlas ~= atlas then
			p.atlas, p.tex = atlas, nil
			c:SetAtlas(atlas, false)
		end
	else
		local tex = r:GetTexture()
		if issecret(tex) or p.tex ~= tex or p.atlas then
			p.tex, p.atlas = tex, nil
			c:SetTexture(tex)
		end
		c:SetTexCoord(r:GetTexCoord())
	end
	c:SetVertexColor(r:GetVertexColor())
	c:SetAlpha(r:GetAlpha())
	c:SetDesaturated(r:IsDesaturated())
	c:SetBlendMode(r:GetBlendMode())
	if p.highlight then
		c:SetShown(p.owner.hovered and true or false)
	elseif p.pushed then
		c:SetShown(IsPressed(p.owner) and true or false)
	else
		c:Show()
	end
end

local function SyncText(p)
	local r, c = p.src, p.clone
	if not r:IsShown() or (p.role and not db[p.role]) then
		c:Hide()
		return
	end
	c:SetText(r:GetText() or "")
	c:SetTextColor(r:GetTextColor())
	c:SetAlpha(r:GetAlpha())
	c:Show()
end

-- Proc glow ("spell activation alert")
local function SyncAlert(m)
	local a = m.src.SpellActivationAlert
	local active = db.procGlow and a and a:IsShown() and a:GetAlpha() > 0
	if active and not m.alertOn then
		if m.alert == nil then
			local ok, frame = pcall(CreateFrame, "Frame", nil, m, "ActionButtonSpellAlertTemplate")
			m.alert = ok and frame or false
		end
		if m.alert then
			m.alert:SetSize(m:GetWidth() * 1.4, m:GetHeight() * 1.4)
			m.alert:SetPoint("CENTER")
			m.alert:Show()
			if m.alert.ProcStartAnim then m.alert.ProcStartAnim:Play() end
			if m.alert.ProcLoop then m.alert.ProcLoop:Play() end
		end
		m.alertOn = true
	elseif not active and m.alertOn then
		if m.alert then
			if m.alert.ProcStartAnim then m.alert.ProcStartAnim:Stop() end
			if m.alert.ProcLoop then m.alert.ProcLoop:Stop() end
			m.alert:Hide()
		end
		m.alertOn = false
	end
end

local function GetAction(m)
	return function() return m.src.action end
end

-- Charge cooldowns (the thin edge while a charge recharges) are created
-- by Blizzard only when first needed, so we watch for them.
local function SyncChargeCooldown(m)
	if m.chargeCooldown or not m.src.chargeCooldown then return end
	m.chargeCooldown = CreateFrame("Cooldown", nil, m, "CooldownFrameTemplate")
	m.chargeCooldown:SetAllPoints(m.cooldown)
	m.chargeCooldown:SetFrameLevel(m.cooldown:GetFrameLevel())
	MirrorCooldown(m.src.chargeCooldown, m.chargeCooldown, GetAction(m), AB.GetActionChargeDuration)
end

local function IsBarEnabled(m)
	return db.bars[m.bar] ~= false
end

-- The bar a button belongs to: the Edit Mode frame of that bar (it holds
-- the buttons and the bar's art), or else the button's parent. The
-- buttons may sit in containers inside it, which don't hold the art.
-- nil when the button has no bar of its own.
local function GetBarFrame(src)
	local parent = src:GetParent()
	local f = parent
	for _ = 1, 6 do
		if not f or f == UIParent then break end
		if f.system ~= nil or f.Selection then return f end
		f = f:GetParent()
	end
	if parent and parent ~= UIParent then return parent end
	return nil
end

---------------------------------------------------------------------------
-- Bar art: textures and texts of the bars that aren't part of a button
-- (Action Bar 1's background, end caps and page number when "Bar Art" is
-- shown), copied behind the copies at the same place and size.
---------------------------------------------------------------------------

local artClones = {}     -- original region -> clone
local artTexts = {}      -- original font string -> clone, for quick updates

local function ArtRect(region)
	local ok, left, bottom, width, height = pcall(region.GetRect, region)
	if not ok or not left or issecret(left) or issecret(width)
		or width <= 0 or height <= 0 then
		return nil
	end
	local s = region:GetEffectiveScale()
	return left * s, bottom * s, width * s, height * s, s
end

-- Opacity of a region inside its bar, without the bar's own opacity
-- (we fade the bar itself when the originals are hidden)
local function ArtAlpha(region, bar)
	local a = region:GetAlpha()
	local f = region:GetParent()
	for _ = 1, 8 do
		if not f or f == bar then break end
		a = a * f:GetAlpha()
		f = f:GetParent()
	end
	return a
end

-- Visible textures and texts of a bar, skipping buttons (action buttons,
-- page arrows), cooldowns, status bars and the Edit Mode highlight
local function CollectArt(frame, bar, list, depth)
	local regions = { frame:GetRegions() }
	for i = 1, #regions do
		local r = regions[i]
		if (r:IsObjectType("Texture") or r:IsObjectType("FontString")) and r:IsVisible() then
			list[#list + 1] = r
		end
	end
	if depth <= 0 then return end
	local children = { frame:GetChildren() }
	for i = 1, #children do
		local child = children[i]
		if child:GetObjectType() == "Frame" and child ~= bar.Selection and child:IsVisible() then
			CollectArt(child, bar, list, depth - 1)
		end
	end
end

-- Copies how an art region looks (texture or text) onto its clone
local function CopyArtLook(src, c, bar, isText, s, uiScale)
	local layer, sublevel = src:GetDrawLayer()
	if layer then c:SetDrawLayer(layer, sublevel) end
	if isText then
		local font, size, flags = src:GetFont()
		if font then c:SetFont(font, size * s / uiScale, flags) end
		c:SetText(src:GetText() or "")
		c:SetTextColor(src:GetTextColor())
		c:SetJustifyH(src:GetJustifyH())
		c:SetJustifyV(src:GetJustifyV())
	else
		local atlas = src.GetAtlas and src:GetAtlas()
		if atlas and not issecret(atlas) then
			c:SetAtlas(atlas, false)
		else
			c:SetTexture(src:GetTexture())
		end
		c:SetTexCoord(src:GetTexCoord())
		c:SetBlendMode(src:GetBlendMode())
		c:SetDesaturated(src:IsDesaturated())
		c:SetVertexColor(src:GetVertexColor())
		if src.GetRotation then c:SetRotation(src:GetRotation()) end
		if src.GetHorizTile then
			c:SetHorizTile(src:GetHorizTile())
			c:SetVertTile(src:GetVertTile())
		end
	end
	c:SetAlpha(ArtAlpha(src, bar))
end

local function SyncArtRegion(src, bar, uiScale, sx, sy, extend)
	local left, bottom, width, height, s = ArtRect(src)
	if not left then return false end
	local isText = src:IsObjectType("FontString")
	local c = artClones[src]
	if not c then
		c = isText and artHolder:CreateFontString(nil, "ARTWORK")
			or artHolder:CreateTexture(nil, "ARTWORK")
		artClones[src] = c
		if isText then artTexts[src] = c end
	end
	pcall(CopyArtLook, src, c, bar, isText, s, uiScale)
	c:SetSize(width / uiScale, height / uiScale)
	c:ClearAllPoints()
	c:SetPoint("CENTER", root, "CENTER",
		(left + width / 2 - sx) / uiScale, (bottom + height / 2 - sy) / uiScale)
	c:Show()
	if extend then extend({ x = left, y = bottom, w = width, h = height }) end
	return true
end

-- Copies the art of every copied bar. extend (optional) widens the area
-- the copies cover, from Layout.
local function SyncArt(extend)
	local used = {}
	if db.barArt and root:IsShown() then
		local uiScale = UIParent:GetEffectiveScale()
		local sx, sy = UIParent:GetCenter()
		sx, sy = sx * uiScale, sy * uiScale
		local bars = {}
		for _, m in ipairs(mirrors) do
			if IsBarEnabled(m) and m.src:IsVisible() then
				local bar = GetBarFrame(m.src)
				if bar and not bars[bar] then
					bars[bar] = true
					local list = {}
					CollectArt(bar, bar, list, 3)
					for _, region in ipairs(list) do
						if SyncArtRegion(region, bar, uiScale, sx, sy, extend) then
							used[region] = true
						end
					end
				end
			end
		end
	end
	for region, c in pairs(artClones) do
		if not used[region] then c:Hide() end
	end
end

-- Texts like the page number change often: just their text, every tick
local function SyncArtTexts()
	for src, c in pairs(artTexts) do
		if c:IsShown() then
			local text = src:GetText()
			if not issecret(text) and text ~= c:GetText() then c:SetText(text or "") end
		end
	end
end

---------------------------------------------------------------------------
-- Drag and drop: changes the same action slot, so the original changes too
---------------------------------------------------------------------------

local function DragStart(self)
	if InCombatLockdown() or not db.dragDrop or unlocked then return end
	local action = self.src.action
	if not action then return end
	-- Same rule as Blizzard: with "Lock Action Bars" on, hold Shift to pick up
	if not GetCVarBool("lockActionBars") or IsModifiedClick("PICKUPACTION") then
		PickupAction(action)
	end
end

local function ReceiveDrag(self)
	if InCombatLockdown() or not db.dragDrop or unlocked then return end
	local action = self.src.action
	if action and GetCursorInfo() then
		PlaceAction(action)
	end
end

---------------------------------------------------------------------------
-- Click to use: a secure button on top of each copy
---------------------------------------------------------------------------

local function CreateClicker(m)
	if m.clicker or InCombatLockdown() then return m.clicker end
	local c = CreateFrame("Button", nil, m, "SecureActionButtonTemplate")
	c.src = m.src
	c.mirror = m
	c:SetAllPoints(m)
	c:SetFrameLevel(m.overlay:GetFrameLevel() + 1)
	c:SetAttribute("type", "action")
	-- Bar 1 changes page with stances, forms and vehicles; the pager below
	-- keeps its slot up to date, also in combat. Other bars have fixed slots.
	c:SetAttribute("action", m.src.action or m.src:GetAttribute("action") or m.index)
	-- Like the original with the mouse: the ability goes off when the button
	-- is released over the copy, and moving away before releasing cancels it.
	-- Without useOnKeyDown = false the template would follow Blizzard's
	-- "cast on key down" setting and fire on press.
	c:SetAttribute("useOnKeyDown", false)
	c:RegisterForClicks("AnyUp", "AnyDown")
	c:RegisterForDrag("LeftButton")
	c:SetScript("OnEnter", OnEnter)
	c:SetScript("OnLeave", OnLeave)
	c:SetScript("OnDragStart", DragStart)
	c:SetScript("OnReceiveDrag", ReceiveDrag)
	-- Pressed look while the mouse button is held
	-- Pressed glow, like the original: on while held over the copy,
	-- off when the mouse leaves, back on if it comes back still held
	local function SetPressing(value)
		m.pressing = value
		if value then watchPressed[m] = true end
		if m.pushedClone then
			m.pushedClone:SetShown((m.pressing or m.srcPressed) and true or false)
		end
	end
	c:HookScript("OnMouseDown", function()
		m.mouseHeld = true
		SetPressing(true)
	end)
	c:HookScript("OnMouseUp", function()
		m.mouseHeld = false
		SetPressing(false)
	end)
	c:HookScript("OnLeave", function()
		SetPressing(false)
	end)
	c:HookScript("OnEnter", function()
		if m.mouseHeld and IsMouseButtonDown() then
			SetPressing(true)
		end
	end)
	c:HookScript("OnHide", function()
		m.mouseHeld = false
		SetPressing(false)
	end)
	c:Hide()
	m.clicker = c
	hasClickers = true
	return c
end

-- Page of the main bar, the same rules Blizzard uses:
-- vehicles, possess, override and temporary bars first, then bar paging
-- (Shift + mouse wheel / page arrows), then stances and forms.
local PAGE_CONDITIONS = "[vehicleui] 12; [possessbar] 12; [overridebar] 14; [shapeshift] 13; "
	.. "[bonusbar:5] 11; [bar:2] 2; [bar:3] 3; [bar:4] 4; [bar:5] 5; [bar:6] 6; "
	.. "[bonusbar:1] 7; [bonusbar:2] 8; [bonusbar:3] 9; [bonusbar:4] 10; 1"

local pager

local function SetupPaging()
	if pager or InCombatLockdown() then return end
	pager = CreateFrame("Frame", "MirrorBarsPager", UIParent, "SecureHandlerStateTemplate")
	for _, m in ipairs(mirrors) do
		if m.bar == 1 and m.clicker then
			pager:SetFrameRef("button" .. m.index, m.clicker)
		end
	end
	pager:SetAttribute("_onstate-page", [[
		local page = tonumber(newstate) or 1
		for i = 1, 12 do
			local button = self:GetFrameRef("button" .. i)
			if button then
				button:SetAttribute("action", (page - 1) * 12 + i)
			end
		end
	]])
	RegisterStateDriver(pager, "page", PAGE_CONDITIONS)
end

local TEXTURE_METHODS = {
	"SetTexture", "SetAtlas", "SetVertexColor", "SetAlpha", "SetDesaturated",
	"SetDesaturation", "SetBlendMode", "SetTexCoord", "Show", "Hide", "SetShown",
}
local TEXT_METHODS = {
	"SetText", "SetFormattedText", "SetTextColor", "SetVertexColor", "SetAlpha",
	"Show", "Hide", "SetShown",
}
local BUTTON_METHODS = {
	"SetChecked", "SetButtonState", "LockHighlight", "UnlockHighlight",
}

local function CreateMirror(src, barIndex, index)
	local m = CreateFrame("Frame", nil, root)
	m.src = src
	m.mirror = m
	m.action = src.action
	m.bar = barIndex
	m.index = index

	m.cooldown = CreateFrame("Cooldown", nil, m, "CooldownFrameTemplate")
	m.cooldown:SetAllPoints()

	m.overlay = CreateFrame("Frame", nil, m)
	m.overlay:SetAllPoints()
	m.overlay:SetFrameLevel(m.cooldown:GetFrameLevel() + 2)

	-- Clone every region
	m.regions = {}
	m.cloneOf = {}
	for _, p in ipairs(CollectRegions(src)) do
		if CloneRegion(p, m) then
			m.regions[#m.regions + 1] = p
			m.cloneOf[p.src] = p.clone
		end
	end

	local pushed = src.GetPushedTexture and src:GetPushedTexture()
	m.pushedClone = pushed and m.cloneOf[pushed]

	-- Apply the same masks (rounded icon corners, etc.)
	for _, p in ipairs(m.regions) do
		if p.kind == "Texture" and p.src.GetNumMaskTextures then
			for i = 1, p.src:GetNumMaskTextures() do
				local mask = m.cloneOf[p.src:GetMaskTexture(i)]
				if mask then
					p.clone:AddMaskTexture(mask)
				end
			end
		end
	end

	-- Hover for tooltips and highlight, but let clicks go through to the world
	if m.SetMouseClickEnabled then
		m:SetMouseClickEnabled(false)
		m:SetMouseMotionEnabled(true)
	else
		m:EnableMouse(true)
	end
	m:SetScript("OnEnter", OnEnter)
	m:SetScript("OnLeave", OnLeave)

	-- Drag and drop without "click to use"
	m:RegisterForDrag("LeftButton")
	m:SetScript("OnDragStart", DragStart)
	m:SetScript("OnReceiveDrag", ReceiveDrag)
	m:SetScript("OnMouseUp", ReceiveDrag)

	m.srcCooldown = Part(src, "cooldown", "Cooldown")
	MirrorCooldown(m.srcCooldown, m.cooldown, GetAction(m), AB.GetActionCooldownDuration)

	-- Update the copy only when Blizzard changes something on the original.
	-- A change on one part (say, the hotkey color) copies only that part.
	local function MarkDirty()
		MarkAll(m)
		if prof then Measure("hook: button") end
	end
	local function Watch(object, methods, fn)
		for _, method in ipairs(methods) do
			if object[method] then
				hooksecurefunc(object, method, fn)
			end
		end
	end
	for _, p in ipairs(m.regions) do
		local function MarkPart()
			p.dirty = true
			m.partDirty = true
			Queue(m)
			if prof then Measure("hook: part") end
		end
		if p.kind == "Texture" then
			Watch(p.src, TEXTURE_METHODS, MarkPart)
		elseif p.kind == "FontString" then
			Watch(p.src, TEXT_METHODS, MarkPart)
		end
	end
	Watch(src, BUTTON_METHODS, MarkDirty)
	-- The game changes the pressed state on its own for these
	src:HookScript("OnMouseDown", MarkDirty)
	src:HookScript("OnMouseUp", MarkDirty)
	src:HookScript("OnEnter", MarkDirty)
	src:HookScript("OnLeave", MarkDirty)

	MarkAll(m)
	m.wasShown = src:IsVisible() and IsBarEnabled(m)
	mirrors[#mirrors + 1] = m
	return m
end

-- Cheap checks, every tick: is the original shown, glow, charge cooldown
local function CheckMirror(m, invisible)
	-- The slot the copy shows, read by other addons (Glowing Bars):
	-- the main bar's slot changes with stances and paging
	local action = m.src.action
	if m.action ~= action then
		m.action = action
	end
	local shown = m.src:IsVisible() and IsBarEnabled(m)
	if shown ~= m.wasShown then
		m.wasShown = shown
		needsLayout = true
		MarkAll(m)
	end
	if not CombatLocked() and m:IsShown() ~= shown then
		m:SetShown(shown)
	end
	-- Not while the copies are invisible: caught up on the next tick
	-- once they show
	if m:IsShown() and not invisible then
		-- Cheap tests first: most buttons have nothing to do here
		if not m.chargeCooldown and m.src.chargeCooldown then
			pcall(SyncChargeCooldown, m)
		end
		local a = m.src.SpellActivationAlert
		if m.alertOn or (a and a:IsShown()) then
			pcall(SyncAlert, m)
		end
	end
end

-- Copy the look of the original (only when something changed)
local function SyncLook(m)
	local all = m.dirty
	m.dirty, m.partDirty = false, false
	if not m:IsShown() then
		-- Copy everything once it shows again
		m.dirty = all or m.dirty
		return
	end
	if all then
		-- Pressed (keybind or click held): followed frame by frame until released
		local pressed = m.src:GetButtonState() == "PUSHED"
		m.srcPressed = pressed
		if pressed then watchPressed[m] = true end
	end
	for _, p in ipairs(m.regions) do
		if all or p.dirty then
			p.dirty = false
			if p.kind == "Texture" then
				pcall(SyncTexture, p)
			elseif p.kind == "FontString" then
				pcall(SyncText, p)
			end
			if prof then Measure("parts copied") end
		end
	end
	if m.pushedClone then
		m.pushedClone:SetShown(IsPressed(m) and true or false)
	end
end

-- Copy the anchors of a region from the original to its clone.
-- k converts the original's units into the copy's units.
local function CopyAnchors(from, to, m, k)
	to:ClearAllPoints()
	local ok, count = pcall(from.GetNumPoints, from)
	if not ok or not count or count == 0 then
		to:SetAllPoints(m)
		return
	end
	local src = m.src
	for i = 1, count do
		local okPoint, point, relTo, relPoint, x, y = pcall(from.GetPoint, from, i)
		if not okPoint or issecret(x) or issecret(y) then
			to:ClearAllPoints()
			to:SetAllPoints(m)
			return
		end
		local target = m
		if relTo and relTo ~= src and relTo ~= src.TextOverlayContainer then
			target = m.cloneOf[relTo] or (relTo == m.srcCooldown and m.cooldown) or m
		end
		to:SetPoint(point, target, relPoint, (x or 0) * k, (y or 0) * k)
	end
end

local function PlaceRegions(m, k)
	for _, p in ipairs(m.regions) do
		local r, c = p.src, p.clone
		pcall(CopyAnchors, r, c, m, k)
		local okSize, w, h = pcall(r.GetSize, r)
		local single = (r:GetNumPoints() or 0) <= 1
		if p.kind == "FontString" then
			local font, size, flags = r:GetFont()
			if font then
				c:SetFont(font, size * k, flags or "")
			end
			c:SetJustifyH(r:GetJustifyH())
			c:SetJustifyV(r:GetJustifyV())
			c:SetShadowColor(r:GetShadowColor())
			local sx, sy = r:GetShadowOffset()
			c:SetShadowOffset((sx or 0) * k, (sy or 0) * k)
			-- Fixed-width texts (hotkey, macro name) keep their width so they
			-- cut the same way. The item count grows with its text.
			if single and okSize and p.role ~= "counts" and w and not issecret(w) and w > 0 then
				c:SetSize(w * k, h * k)
			end
		elseif single and okSize and w and not issecret(w) and w > 0 then
			c:SetSize(w * k, h * k)
		end
	end
	if m.srcCooldown then
		pcall(CopyAnchors, m.srcCooldown, m.cooldown, m, k)
	end
end

---------------------------------------------------------------------------
-- Layout: copy the arrangement of the originals
---------------------------------------------------------------------------

local function Layout()
	if not db or CombatLocked() then return end -- retried after combat
	needsLayout = false
	local uiScale = UIParent:GetEffectiveScale()
	local minX, minY, maxX, maxY

	-- Screen rect of a frame, in pixels
	local function PixelRect(frame)
		local ok, left, bottom, width, height = pcall(frame.GetRect, frame)
		if not ok or not left or issecret(left) or issecret(width) then return nil end
		local s = frame:GetEffectiveScale()
		return { x = left * s, y = bottom * s, w = width * s, h = height * s }
	end

	local function Extend(r)
		minX = math.min(minX or r.x, r.x)
		minY = math.min(minY or r.y, r.y)
		maxX = math.max(maxX or r.x + r.w, r.x + r.w)
		maxY = math.max(maxY or r.y + r.h, r.y + r.h)
	end

	-- Measure whole bars, empty slots included, so the size of the copies
	-- doesn't change when an ability is placed in a hidden empty slot.
	local measuredBars = {}

	for _, m in ipairs(mirrors) do
		m.rect = nil
		if m.src:IsVisible() and IsBarEnabled(m) then
			-- If the original can't be measured right now, use the last
			-- good measurement instead of hiding the copy
			local r = PixelRect(m.src) or m.lastRect
			if r then
				m.rect = r
				m.lastRect = r
				Extend(r)
			end
			local bar = GetBarFrame(m.src)
			if bar and not measuredBars[bar] then
				measuredBars[bar] = true
				local barRect = bar:IsVisible() and PixelRect(bar)
				if barRect and barRect.w > 0 and barRect.h > 0 then
					Extend(barRect)
				end
			end
		end
	end

	if not minX or not db.enabled then
		ns.hiddenReason = not db.enabled and "turned off in the options"
			or "no original buttons could be measured (bars hidden or not loaded)"
		root:Hide()
		return
	end
	ns.hiddenReason = nil
	root:Show()

	local k = db.scale
	root:SetScale(k)

	-- Center of the screen in pixels: the reference for every copy
	local sx, sy = UIParent:GetCenter()
	sx, sy = sx * uiScale, sy * uiScale

	for _, m in ipairs(mirrors) do
		local r = m.rect
		m:ClearAllPoints()
		if r then
			m:SetSize(r.w / uiScale, r.h / uiScale)
			m:SetPoint("CENTER", root, "CENTER", (r.x + r.w / 2 - sx) / uiScale, (r.y + r.h / 2 - sy) / uiScale)
			PlaceRegions(m, m.src:GetEffectiveScale() / uiScale)
		end
	end

	-- Bar art, behind the copies (it widens the area they cover)
	SyncArt(Extend)

	-- Drag area covers all the bars
	copyBounds = {
		left = (minX - sx) / uiScale, bottom = (minY - sy) / uiScale,
		right = (maxX - sx) / uiScale, top = (maxY - sy) / uiScale,
	}
	dragArea:ClearAllPoints()
	dragArea:SetPoint("BOTTOMLEFT", root, "CENTER", copyBounds.left, copyBounds.bottom)
	dragArea:SetPoint("TOPRIGHT", root, "CENTER", copyBounds.right, copyBounds.top)

	root:ClearAllPoints()
	-- Root position (in pixels) that puts the center of the copies on the
	-- center of the originals, for each axis
	local centerX, centerY = (minX + maxX) / 2, (minY + maxY) / 2
	local alignedX = (centerX - (centerX - sx) * k) / uiScale
	local alignedY = (centerY - (centerY - sy) * k) / uiScale

	local saved = db.cx and db.cy
	local cx, cy
	if saved then
		cx, cy = db.cx, db.cy
	else
		-- Default: centered just below the originals (all in pixels first)
		local ry = (minY - 10) - (maxY - sy) * k
		cx, cy = alignedX, ry / uiScale
		-- Save it once Blizzard has finished placing its bars, so it doesn't
		-- change later when the width of the bars changes (for example, an
		-- item placed in an empty slot). Saving it at login could use the
		-- bars' positions from before Edit Mode moved them.
		if barsSettled then
			db.cx, db.cy = cx, cy
		end
	end

	-- Aligned axes follow the originals and ignore the saved position
	if db.alignX then cx = alignedX end
	if db.alignY then cy = alignedY end
	root:SetPoint("CENTER", UIParent, "BOTTOMLEFT", cx / k, cy / k)

	-- Keep the copies on screen (a new size or resolution can push them off).
	-- Only shown that way: the saved position stays as the user left it.
	ClampRoot()
end

local function RequestLayout()
	needsLayout = true
end

---------------------------------------------------------------------------
-- Mouse and fading
---------------------------------------------------------------------------

local mouseState, clickState

-- Copies: hover for tooltips, clicks only for drag and drop
-- hiddenForFight: called right before combat, the copies will be hidden
-- during the fight, so they get no mouse at all until it ends
local function UpdateMouse(hiddenForFight)
	if CombatLocked() then return end
	local visible = (not unlocked) and currentAlpha > 0.05 and not hiddenForFight
	local motion = visible -- hover glow and tooltips
	local click = visible and db.dragDrop and not db.clickable
	local state = (motion and 1 or 0) + (click and 2 or 0)
	if state == mouseState then return end
	mouseState = state
	for _, m in ipairs(mirrors) do
		if m.SetMouseClickEnabled then
			m:SetMouseMotionEnabled(motion)
			m:SetMouseClickEnabled(click)
		else
			m:EnableMouse(motion or click)
		end
	end
end

-- Any ticked condition other than combat can change during a fight, in
-- "Show when" (it may start to apply) or "Hide when" (it may stop applying)
local function HasChangingConditions()
	for _, set in ipairs({ db.showWhen, db.hideWhen }) do
		for key, value in pairs(set) do
			if value and key ~= "combat" and key ~= "nocombat" then return true end
		end
	end
	return false
end

-- Clickable buttons: turned on or off only out of combat.
-- forFight: called right before combat starts, decides for the whole fight.
local function ApplyClicks(forFight)
	if InCombatLockdown() then return end

	-- Right before combat: will the copies be visible during the fight?
	-- Visible now (with combat counted) or able to appear later = yes.
	local hiddenForFight = false
	if forFight then
		hiddenForFight = not (TargetAlpha() > 0.05 or HasChangingConditions())
	end

	local on = db.clickable and not unlocked
	if on then
		if forFight then
			on = not hiddenForFight
		else
			on = currentAlpha > 0.05
		end
	end
	if on == clickState and not forFight then return end
	clickState = on
	for _, m in ipairs(mirrors) do
		if on then
			CreateClicker(m)
		end
		if m.clicker then
			m.clicker:SetShown(on)
		end
	end
	if on then
		SetupPaging()
	end
	mouseState = nil
	UpdateMouse(hiddenForFight)
end

-- Seconds for a full fade (0 to 100%), from the options
local function FadeTime()
	local t = tonumber(db.fadeTime) or FADE_TIME
	return math.max(0.05, t)
end

local function UpdateAlpha(elapsed, target)
	if not db.fade or elapsed == nil then
		currentAlpha = target
	elseif currentAlpha < target then
		currentAlpha = math.min(target, currentAlpha + elapsed / FadeTime())
	elseif currentAlpha > target then
		currentAlpha = math.max(target, currentAlpha - elapsed / FadeTime())
	end
	if root:GetAlpha() ~= currentAlpha then
		root:SetAlpha(currentAlpha)
	end
	UpdateMouse()
end

---------------------------------------------------------------------------
-- Original bars: faded (never hidden) when a "Hide originals when"
-- condition applies. Only opacity changes, which the game allows at any
-- time, even in combat, and keybinds keep working. Hiding them for real
-- would also hide the copies, since the copies follow the originals.
---------------------------------------------------------------------------

local origFrames = {}    -- bar frames (or loose buttons) we fade
local origTouched = {}   -- frames whose opacity we changed at some point
local origAlpha = 1      -- current opacity of the originals
local origTarget = 1
local origManaged = false
local settingOrigAlpha = false

-- Blizzard or other addons may set the bars' opacity back; while we manage
-- them, put ours back right away
local function OnOriginalSetAlpha(frame, value)
	if settingOrigAlpha or not origManaged or not origFrames[frame] then return end
	if issecret(value) or math.abs(value - origAlpha) > 0.001 then
		settingOrigAlpha = true
		frame:SetAlpha(origAlpha)
		settingOrigAlpha = false
	end
end

local function ApplyOriginalAlpha()
	settingOrigAlpha = true
	for frame in pairs(origFrames) do
		if not origTouched[frame] then
			origTouched[frame] = true
			hooksecurefunc(frame, "SetAlpha", OnOriginalSetAlpha)
		end
		frame:SetAlpha(origAlpha)
	end
	settingOrigAlpha = false
end

-- Which frames to fade: the bar of each mirrored button, or the button
-- itself when it has no bar of its own. Bars not mirrored are left alone.
local function CollectOriginals()
	local list = {}
	for _, m in ipairs(mirrors) do
		if IsBarEnabled(m) then
			list[GetBarFrame(m.src) or m.src] = true
		end
	end
	-- Frames no longer managed get their opacity back
	settingOrigAlpha = true
	for frame in pairs(origFrames) do
		if not list[frame] and origTouched[frame] then frame:SetAlpha(1) end
	end
	settingOrigAlpha = false
	origFrames = list
end

-- Worked out from the frame's rectangle: the bars may have their mouse
-- turned off, and the game's own mouse-over checks fail in Forever
local function IsCursorOver(frame)
	if not frame:IsVisible() then return false end
	local ok, left, bottom, width, height = pcall(frame.GetRect, frame)
	if not ok or not left or issecret(left) or issecret(bottom)
		or issecret(width) or issecret(height) then
		return false
	end
	local s = frame:GetEffectiveScale()
	local x, y = GetCursorPosition()
	x, y = x / s, y / s
	return x >= left and x <= left + width and y >= bottom and y <= bottom + height
end

local function IsMouseOverOriginals()
	for frame in pairs(origFrames) do
		if IsCursorOver(frame) then return true end
	end
	return false
end

local function OriginalsTarget()
	if not HasAny(db.origHideWhen) then return 1 end
	-- Edit Mode needs to see the bars
	if EditModeManagerFrame and EditModeManagerFrame:IsShown() then return 1 end
	if not AnyTrue(db.origHideWhen, ns.ORIGINAL_CONDITIONS) then return 1 end
	if db.origHover and IsMouseOverOriginals() then return 1 end
	return db.origAlphaHidden / 100
end

---------------------------------------------------------------------------
-- Glows that ignore their bar's opacity. Glowing Bars' "fade bars" option
-- makes glowing buttons (or their glow frames) ignore the opacity of their
-- bar, so a glow would still show on a bar that is hidden. On the copies
-- that's always undone (they follow our own visibility); on the originals,
-- while we fade them out, and put back when they come back.
---------------------------------------------------------------------------

local glowOwner = {}   -- copy -> true, original button -> "orig"
local blockedIgnore = setmetatable({}, { __mode = "k" })  -- turned off by us
local settingIgnore = false
local origHiding = false

local function IsOwnerHidden(button)
	local owner = glowOwner[button]
	if owner == nil then return false end
	if owner ~= "orig" then return true end
	if not origHiding then return false end
	local bar = GetBarFrame(button)
	return (origFrames[button] or (bar and origFrames[bar])) and true or false
end

-- The copy or original button a frame or texture belongs to, if any
local function FindOwner(region)
	local f = region
	for _ = 1, 6 do
		if not f then return nil end
		if glowOwner[f] ~= nil then return f end
		f = f.GetParent and f:GetParent() or nil
	end
end

-- The game's own function, not the one on the region: the copies have it
-- replaced by a no-op (and hooked), which wouldn't change anything
local function SetIgnore(region, value)
	local mt = getmetatable(region)
	local index = mt and mt.__index
	local fn = type(index) == "table" and index.SetIgnoreParentAlpha or region.SetIgnoreParentAlpha
	settingIgnore = true
	pcall(fn, region, value)
	settingIgnore = false
end

-- Hooked on our buttons and their parts: undo it right away when it's one of
-- our buttons (or part of one) on a hidden bar
local function OnSetIgnoreParentAlpha(region, value)
	if settingIgnore or issecret(value) then return end
	local owner = FindOwner(region)
	if not owner then return end
	if not value then
		blockedIgnore[region] = nil
	elseif IsOwnerHidden(owner) then
		blockedIgnore[region] = true
		SetIgnore(region, false)
	end
end

local showHooked = setmetatable({}, { __mode = "k" })    -- frames with our OnShow hook
local ignoreHooked = setmetatable({}, { __mode = "k" })  -- regions with our SetIgnoreParentAlpha hook
local childCount = setmetatable({}, { __mode = "k" })
-- Glowing Bars is loaded (it loads before us). Without it nothing makes
-- our buttons ignore their bar's opacity, so none of this runs.
local glowWatch = false

local SweepRegion, SweepFrame

-- A glow frame being shown: fix it before it's drawn. Glow frames may be
-- set to ignore the bar's opacity from the start, without a call we'd see.
local function OnPartShown(frame)
	local owner = FindOwner(frame)
	if owner and IsOwnerHidden(owner) then
		SweepRegion(frame, true)
		SweepFrame(frame, true, 1)
	end
end

-- Hooks on the region itself (not on every frame of the game)
local function HookRegion(r)
	if not ignoreHooked[r] then
		ignoreHooked[r] = true
		if type(r.SetIgnoreParentAlpha) == "function" then
			pcall(hooksecurefunc, r, "SetIgnoreParentAlpha", OnSetIgnoreParentAlpha)
		end
	end
	if r.GetChildren and not showHooked[r] and r.HookScript then
		showHooked[r] = true
		pcall(r.HookScript, r, "OnShow", OnPartShown)
	end
end

function SweepRegion(region, hidden)
	HookRegion(region)
	if hidden then
		if not region.IsIgnoringParentAlpha then return end
		local ok, ignoring = pcall(region.IsIgnoringParentAlpha, region)
		if ok and not issecret(ignoring) and ignoring then
			blockedIgnore[region] = true
			SetIgnore(region, false)
		end
	elseif blockedIgnore[region] then
		blockedIgnore[region] = nil
		SetIgnore(region, true)
	end
end

function SweepFrame(frame, hidden, depth)
	local children = { frame:GetChildren() }
	for i = 1, #children do
		SweepRegion(children[i], hidden)
		if depth > 0 then SweepFrame(children[i], hidden, depth - 1) end
	end
	local regions = { frame:GetRegions() }
	for i = 1, #regions do
		SweepRegion(regions[i], hidden)
	end
end

-- Fixes (or restores) a button and everything on it
local function SweepButton(button)
	childCount[button] = button:GetNumChildren()
	local hidden = IsOwnerHidden(button)
	SweepRegion(button, hidden)
	SweepFrame(button, hidden, 2)
end

-- Once a second, on hidden bars only (like UI Visibility): each button is
-- hooked, so this is only a safety net for a button set to ignore its bar
-- without passing through the hook, and it gives new glow frames their
-- hooks. Only the buttons are asked, not their parts.
local function CheckButtonGlows()
	if not glowWatch then return end
	local copiesHidden = currentAlpha < 1 and root:IsShown()
	if not (copiesHidden or origHiding) then return end
	local start = prof and now()
	for i = 1, #mirrors do
		local m = mirrors[i]
		if copiesHidden then
			if m:GetNumChildren() ~= childCount[m] then
				SweepButton(m)
			else
				local v = m:IsIgnoringParentAlpha()
				if not issecret(v) and v then SweepRegion(m, true) end
			end
		end
		local src = m.src
		if origHiding and IsOwnerHidden(src) then
			if src:GetNumChildren() ~= childCount[src] then
				SweepButton(src)
			else
				local v = src:IsIgnoringParentAlpha()
				if not issecret(v) and v then SweepRegion(src, true) end
			end
		end
	end
	if prof then Measure("glows: every second", start) end
end

-- Checks every button again; with onlyIfChanged, only the originals and
-- only when they start or stop being hidden
local function UpdateGlowOpacity(onlyIfChanged)
	if not glowWatch then return end
	local hiding = (origManaged and (origTarget < 1 or origAlpha < 1)) and true or false
	if onlyIfChanged and hiding == origHiding then return end
	origHiding = hiding
	local start = prof and now()
	for _, m in ipairs(mirrors) do
		if not onlyIfChanged then SweepButton(m) end
		SweepButton(m.src)
	end
	if prof then Measure("glows: full sweep", start) end
end

local function UpdateOriginals(elapsed)
	local managed = HasAny(db.origHideWhen)
	if not managed then
		if origManaged then
			-- Turned off: give the bars their opacity back, once
			origManaged = false
			origAlpha, origTarget = 1, 1
			settingOrigAlpha = true
			for frame in pairs(origTouched) do frame:SetAlpha(1) end
			settingOrigAlpha = false
			UpdateGlowOpacity(true)
		end
		return
	end
	origManaged = true
	local before = origAlpha
	if not db.fade or elapsed == nil then
		origAlpha = origTarget
	elseif origAlpha < origTarget then
		origAlpha = math.min(origTarget, origAlpha + elapsed / FadeTime())
	elseif origAlpha > origTarget then
		origAlpha = math.max(origTarget, origAlpha - elapsed / FadeTime())
	end
	if elapsed == nil or origAlpha ~= before then
		ApplyOriginalAlpha()
	end
	UpdateGlowOpacity(true)
end

---------------------------------------------------------------------------
-- Mouse on the original bars: while they're invisible, every part of them
-- that uses the mouse ignores it, so they can't be clicked, show tooltips
-- or take spells by mistake. Keybinds always work.
-- The bars are protected: their mouse can't change in combat. Right before
-- combat starts (the last moment it's allowed) it's decided for the whole
-- fight: clickable if they can show up at any point in it (mouse over, a
-- condition that changes, copies that hide). Only bars sure to stay
-- invisible the whole fight are blocked.
---------------------------------------------------------------------------

local origMouseOff = {}     -- frame -> parts whose mouse we turned off
local origMouseOn = true    -- mouse state applied to the originals
local origFightMouse = nil  -- mouse chosen for the current fight

local function DisableOriginalMouse(frame)
	local list = origMouseOff[frame] or {}
	origMouseOff[frame] = list
	local function walk(f)
		if f.IsMouseEnabled then
			local ok, enabled = pcall(f.IsMouseEnabled, f)
			-- A part whose answer is secret is left as it is
			if ok and not issecret(enabled) and enabled
				and pcall(f.EnableMouse, f, false) then
				list[#list + 1] = f
			end
		end
		if f.GetChildren then
			for _, child in ipairs({ f:GetChildren() }) do walk(child) end
		end
	end
	walk(frame)
end

local function RestoreOriginalMouse(frame)
	local list = origMouseOff[frame]
	if not list then return end
	for _, f in ipairs(list) do pcall(f.EnableMouse, f, true) end
	origMouseOff[frame] = nil
end

-- A condition set answered as if combat had already started
local function AnyTrueForFight(set)
	for _, c in ipairs(ns.CONDITIONS) do
		if set[c.key] then
			if c.key == "combat" then return true end
			if c.key ~= "nocombat" then
				local ok, result = pcall(c.test)
				if ok and result then return true end
			end
		end
	end
	return false
end

-- Will the copies be visible during the whole fight about to start?
local function CopiesShownForFight()
	if unlocked then return true end
	local shown = not HasAny(db.showWhen) or AnyTrueForFight(db.showWhen)
	if HasAny(db.hideWhen) and AnyTrueForFight(db.hideWhen) then shown = false end
	local alpha = (shown and db.alphaShown or db.alphaHidden) / 100
	return root:IsShown() and alpha > 0.05
end

-- Can the originals be visible at some point in the fight about to start?
-- Only bars that are sure to stay invisible the whole fight (hidden by
-- "Always", "In combat", or by copies that stay visible) are blocked.
local function OriginalsMouseForFight()
	if not HasAny(db.origHideWhen) or db.origAlphaHidden > 0 then return true end
	if EditModeManagerFrame and EditModeManagerFrame:IsShown() then return true end
	-- They show on mouse over
	if db.origHover then return true end
	local hidden = false
	for _, c in ipairs(ns.ORIGINAL_CONDITIONS) do
		if db.origHideWhen[c.key] then
			if c.key == "always" or c.key == "combat" then
				hidden = true
			elseif c.key == "copies" then
				-- The copies may hide during the fight, showing the originals
				if HasChangingConditions() then return true end
				if CopiesShownForFight() then hidden = true end
			elseif c.key ~= "nocombat" then
				-- Can change during the fight (target, moving...)
				return true
			end
		end
	end
	return not hidden
end

local function OriginalsMouseWanted()
	if not origManaged then return true end
	if origFightMouse ~= nil then return origFightMouse end
	return origTarget > 0
end

-- recheck: walk the bars again while their mouse is off, for parts the
-- game turned back on or that are new
local function ApplyOriginalMouse(recheck)
	if InCombatLockdown() then return end -- applied when combat ends
	local want = OriginalsMouseWanted()
	-- Frames we no longer fade get their mouse back
	for frame in pairs(origMouseOff) do
		if want or not origFrames[frame] then RestoreOriginalMouse(frame) end
	end
	if not want and (origMouseOn or recheck) then
		for frame in pairs(origFrames) do DisableOriginalMouse(frame) end
	end
	origMouseOn = want
end

-- Right before combat
local function ChooseOriginalMouseForFight()
	origFightMouse = (not origManaged) or OriginalsMouseForFight()
	ApplyOriginalMouse(true)
end

---------------------------------------------------------------------------
-- Public functions for the options window and minimap button
---------------------------------------------------------------------------

function ns.Refresh()
	if not db then return end
	mouseState = nil
	clickState = nil
	needsLayout = true
	for _, m in ipairs(mirrors) do
		MarkAll(m)
	end
	Layout()
	UpdateAlpha(nil, TargetAlpha())
	ApplyClicks(false)
	CollectOriginals()
	origTarget = OriginalsTarget()
	UpdateOriginals(nil)
	UpdateGlowOpacity()
	ApplyOriginalMouse(true)
	if ns.OnRefresh then ns.OnRefresh() end
end

function ns.IsUnlocked()
	return unlocked
end

function ns.SetUnlocked(value)
	if CombatLocked() then
		ns.Print("can't move the copies in combat while \"Click to use\" is on.")
		return
	end
	unlocked = value and true or false
	dragArea:EnableMouse(unlocked)
	if unlocked then
		dragArea:RegisterForDrag("LeftButton")
	else
		dragArea:RegisterForDrag()
	end
	dragArea:SetShown(unlocked)
	ns.Refresh()
end

function ns.ResetPosition()
	db.cx, db.cy = nil, nil
	ns.Refresh()
end

function ns.Print(msg)
	print("|cff33ff99Mirror Bars|r: " .. msg)
end

---------------------------------------------------------------------------
-- Setup and events
---------------------------------------------------------------------------

local function ApplyDefaults(target, defaults)
	for k, v in pairs(defaults) do
		if target[k] == nil then
			if type(v) == "table" then
				target[k] = {}
				ApplyDefaults(target[k], v)
			else
				target[k] = v
			end
		elseif type(v) == "table" and type(target[k]) == "table" then
			ApplyDefaults(target[k], v)
		end
	end
end

-- Glowing Bars (if installed) draws its glows on the copies too. It has a
-- public API for other bar addons; registering each copy with its bar number
-- makes it glow the copies with the same look and per-bar settings.
local function NoOp() end

local function RegisterWithGlowingBars()
	local api = _G.GlowingBars
	if type(api) ~= "table" or type(api.RegisterButton) ~= "function" then
		return
	end
	for _, m in ipairs(mirrors) do
		-- Its "fade bars" option makes glowing buttons ignore their bar's
		-- opacity; on the copies that would show them while Mirror Bars has
		-- them hidden, so the copies keep following our own visibility
		m.SetIgnoreParentAlpha = NoOp
		pcall(api.RegisterButton, m, m.bar)
	end
	ns.glowingBars = true
end

-- Runs as soon as this addon loads (before PLAYER_LOGIN), so other addons
-- that list buttons at login (Glowing Bars) already find the copies
local mirrorsCreated = false
local function CreateMirrors()
	if mirrorsCreated then return end
	mirrorsCreated = true

	MirrorBarsDB = MirrorBarsDB or {}
	db = MirrorBarsDB
	ApplyDefaults(db, DEFAULTS)
	-- Positions from before 0.4.2 used another system
	db.point, db.relPoint, db.x, db.y = nil, nil, nil, nil
	ns.db = db
	ns.DEFAULTS = DEFAULTS

	for barIndex, bar in ipairs(ns.BARS) do
		for i = 1, BUTTONS_PER_BAR do
			local src = _G[bar.prefix .. i]
			if src then
				CreateMirror(src, barIndex, i)
			end
		end
	end

	for _, m in ipairs(mirrors) do
		glowOwner[m] = true
		glowOwner[m.src] = "orig"
	end
	local IsLoaded = C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded
	glowWatch = (IsLoaded and IsLoaded("GlowingBars")) and true or false
	RegisterWithGlowingBars()
end

local function Setup()
	CreateMirrors()

	if EditModeManagerFrame then
		EditModeManagerFrame:HookScript("OnHide", RequestLayout)
	end

	local tickTimer, fullTimer, slowCount, glowTimer = 0, 0, 0, 0
	local checkTurn = false
	local target = 1
	-- Runs on its own frame, never hidden: if it ran on the copies' frame,
	-- it would stop when the copies are hidden and could never bring them back
	local ticker = CreateFrame("Frame")
	ticker:SetScript("OnUpdate", function(_, elapsed)
		-- Fading: only while the opacity is moving
		if currentAlpha ~= target then
			local start = prof and now()
			UpdateAlpha(elapsed, target)
			if prof then Measure("fade", start) end
		end
		if origAlpha ~= origTarget or (origManaged and not HasAny(db.origHideWhen)) then
			UpdateOriginals(elapsed)
		end

		-- Copy changes right away, but only for buttons that changed,
		-- and not while the copies are invisible
		local invisible = currentAlpha == 0 and target == 0
		if not invisible then
			local start = prof and now()
			if #queue > 0 then
				-- Two tables taking turns: no new table every frame
				local list = queue
				queue = spareQueue
				for i = 1, #list do
					local m = list[i]
					queued[m] = nil
					if m.dirty or m.partDirty then
						SyncLook(m)
					end
				end
				wipe(list)
				spareQueue = list
			end
			-- Pressed copies only, until released
			for m in pairs(watchPressed) do
				-- The mouse was released somewhere we weren't told about
				if (m.pressing or m.mouseHeld) and not IsMouseButtonDown() then
					m.pressing, m.mouseHeld = false, false
				end
				local pressed = m.src:GetButtonState() == "PUSHED"
				m.srcPressed = pressed
				if m.pushedClone then
					m.pushedClone:SetShown(IsPressed(m) and true or false)
				end
				if not (pressed or m.pressing or m.mouseHeld) then
					watchPressed[m] = nil
				end
			end
			if prof then Measure("copy changes", start) end
		end

		tickTimer = tickTimer + elapsed
		if tickTimer < SYNC_INTERVAL then return end
		tickTimer = 0
		local start = prof and now()
		target = TargetAlpha()
		origTarget = OriginalsTarget()
		ApplyOriginalMouse()
		if prof then Measure("conditions", start) start = now() end
		-- Copies' checks every other tick (0.2 s): conditions stay at 0.1 s
		checkTurn = not checkTurn
		if checkTurn then
			local invisible = currentAlpha == 0 and target == 0
			for i = 1, #mirrors do
				CheckMirror(mirrors[i], invisible)
			end
			if prof then Measure("checks (shown, glow)", start) end
		end
		if prof then start = now() end
		if needsLayout then
			Layout()
			if prof then Measure("layout", start) end
		end
		if currentAlpha > 0 then SyncArtTexts() end
		glowTimer = glowTimer + SYNC_INTERVAL
		if glowTimer >= 1 then
			glowTimer = 0
			CheckButtonGlows()
		end
		ApplyClicks(false)

		-- Safety net: a full copy every few seconds, in case something
		-- changed without passing through a function we watch
		fullTimer = fullTimer + SYNC_INTERVAL
		if fullTimer >= FULL_SYNC_INTERVAL then
			fullTimer = 0
			for i = 1, #mirrors do
				MarkAll(mirrors[i])
			end
			-- Slower safety nets (every few full syncs): they walk every
			-- part of every button, so they don't run often
			slowCount = slowCount + 1
			if slowCount >= SLOW_SYNC_EVERY then
				slowCount = 0
				local s2 = prof and now()
				-- Original bars' parts the game gave the mouse back to
				if not origMouseOn then ApplyOriginalMouse(true) end
				-- Bar art shown or hidden (Edit Mode's "Hide Bar Art"...)
				SyncArt()
				if prof then Measure("slow safety nets", s2) end
			end
			-- If the copies ended up hidden (for example the originals
			-- couldn't be measured for a moment), try again
			if db.enabled and not root:IsShown() then
				needsLayout = true
			end
		end
	end)

	Layout()
	UpdateAlpha(nil, TargetAlpha())
	CollectOriginals()
	origTarget = OriginalsTarget()
	UpdateOriginals(nil)
	UpdateGlowOpacity()
	ApplyOriginalMouse(true)

	if ns.OnSetup then
		for _, fn in ipairs(ns.OnSetup) do
			fn()
		end
	end
end

local events = CreateFrame("Frame")
local settleTimer = false
events:SetScript("OnEvent", function(_, event, arg1)
	if event == "ADDON_LOADED" then
		if arg1 == ADDON_NAME then
			events:UnregisterEvent("ADDON_LOADED")
			CreateMirrors()
		end
	elseif event == "PLAYER_LOGIN" then
		Setup()
	elseif not db then
		return
	elseif event == "PLAYER_REGEN_DISABLED" then
		-- Last moment before combat lockdown: decide clicks for the fight
		ApplyClicks(true)
		ChooseOriginalMouseForFight()
	elseif event == "PLAYER_REGEN_ENABLED" then
		origFightMouse = nil
		needsLayout = true
		mouseState = nil
		clickState = nil
	else
		-- Give Blizzard a moment to place its bars first
		C_Timer.After(0.5, RequestLayout)
		if event == "PLAYER_ENTERING_WORLD" and not barsSettled and not settleTimer then
			settleTimer = true
			C_Timer.After(2, function()
				barsSettled = true
				RequestLayout()
			end)
		end
	end
end)
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
for _, event in ipairs({
	"PLAYER_ENTERING_WORLD",
	"EDIT_MODE_LAYOUTS_UPDATED",
	"UI_SCALE_CHANGED",
	"DISPLAY_SIZE_CHANGED",
	"PLAYER_REGEN_DISABLED",
	"PLAYER_REGEN_ENABLED",
}) do
	pcall(events.RegisterEvent, events, event)
end

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------

SLASH_MIRRORBARS1 = "/mbars"
SLASH_MIRRORBARS2 = "/mirrorbars"
SlashCmdList.MIRRORBARS = function(msg)
	local cmd, arg = (msg or ""):lower():match("^%s*(%S*)%s*(.-)%s*$")
	if cmd == "unlock" then
		ns.SetUnlocked(true)
		ns.Print("unlocked. Drag the copies, then type /mbars lock.")
	elseif cmd == "lock" then
		ns.SetUnlocked(false)
		ns.Print("locked.")
	elseif cmd == "scale" then
		local value = tonumber(arg)
		if value and value >= 0.3 and value <= 2 then
			db.scale = value
			ns.Refresh()
			ns.Print("scale set to " .. value .. ".")
		else
			ns.Print("use a number between 0.3 and 2, for example /mbars scale 0.8")
		end
	elseif cmd == "reset" then
		db.scale = DEFAULTS.scale
		ns.ResetPosition()
		ns.Print("position and scale reset.")
	elseif cmd == "cpu" then
		if prof then
			ns.Print("already measuring, wait for the result.")
			return
		end
		local seconds = 10
		prof = {}
		local startTime = GetTime()
		ns.Print("measuring for " .. seconds .. " seconds. Play normally.")
		C_Timer.After(seconds, function()
			local elapsed = GetTime() - startTime
			local result = prof
			prof = nil
			local names = {}
			for name in pairs(result) do names[#names + 1] = name end
			table.sort(names, function(a, b) return result[a].time > result[b].time end)
			local total = 0
			ns.Print(string.format("results over %.1f s (ms per second | times per second):", elapsed))
			for _, name in ipairs(names) do
				local e = result[name]
				total = total + e.time
				print(string.format("   %s: %.2f ms/s | %.0f/s", name, e.time / elapsed, e.count / elapsed))
			end
			print(string.format("   total measured: %.2f ms/s (hooks are counted, not timed)", total / elapsed))
		end)
	elseif cmd == "status" then
		local shownCopies, shownOriginals = 0, 0
		for _, m in ipairs(mirrors) do
			if m:IsShown() then shownCopies = shownCopies + 1 end
			if m.src:IsVisible() and IsBarEnabled(m) then shownOriginals = shownOriginals + 1 end
		end
		ns.Print("status:")
		print(string.format("   copies frame: %s, opacity %.2f (target %.2f), scale %.2f",
			root:IsShown() and "shown" or "hidden", currentAlpha, TargetAlpha(), root:GetScale()))
		if ns.hiddenReason then
			print("   hidden because: " .. ns.hiddenReason)
		end
		print(string.format("   copies shown: %d, originals visible: %d", shownCopies, shownOriginals))
		local x, y = root:GetCenter()
		print(string.format("   position: %s", x and string.format("%.0f, %.0f", x, y) or "none"))
		print(string.format("   in combat: %s, unlocked: %s, click to use: %s",
			tostring(InCombatLockdown()), tostring(unlocked), tostring(db.clickable)))
		local active = {}
		for _, c in ipairs(ns.CONDITIONS) do
			if db.showWhen[c.key] or db.hideWhen[c.key] then
				local ok, result = pcall(c.test)
				active[#active + 1] = c.label .. "=" .. tostring(ok and result)
			end
		end
		if #active > 0 then
			print("   conditions: " .. table.concat(active, ", "))
		end
	elseif cmd == "help" then
		ns.Print("/mbars opens the options. Also: unlock | lock | scale <0.3-2> | reset | cpu | status")
	else
		if ns.ToggleOptions then ns.ToggleOptions() end
	end
end

-- Other files register setup callbacks here
ns.OnSetup = ns.OnSetup or {}
