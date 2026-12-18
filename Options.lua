-- WheelCycle options: /wc, or Options > AddOns > WheelCycle

local ADDON, ns = ...
local _G = _G

local selected = 1
local window, content, ui, loading
local SPELL_ROWS = 8

local function Set() return ns.db and ns.db.sets[selected] end

--------------------------------------------------
-- Widgets (same look as BlizzFade)
--------------------------------------------------
local function Label(parent, text, x, y, template)
	local fs = parent:CreateFontString(nil, "ARTWORK", template or "GameFontHighlight")
	fs:SetPoint("TOPLEFT", x, y)
	fs:SetJustifyH("LEFT")
	fs:SetText(text)
	return fs
end

local function Button(parent, text, w, x, y, onClick)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(w, 22)
	b:SetPoint("TOPLEFT", x, y)
	b:SetText(text)
	b:SetScript("OnClick", onClick)
	return b
end

local function Check(parent, text, x, y, get, set)
	local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
	cb:SetPoint("TOPLEFT", x, y)
	local fs = cb.Text or cb.text
	if not fs then
		fs = cb:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
		fs:SetPoint("LEFT", cb, "RIGHT", 2, 0)
	end
	fs:SetText(text)
	cb:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
	function cb:Refresh() self:SetChecked(get() and true or false) end
	return cb
end

local function Slider(parent, text, x, y, minV, maxV, step, fmt, get, set, stacked)
	local row = CreateFrame("Frame", nil, parent)
	row:SetSize(330, stacked and 44 or 30)
	row:SetPoint("TOPLEFT", x, y)
	Label(row, text, 0, -8)
	local s = CreateFrame("Frame", nil, row, "MinimalSliderWithSteppersTemplate")
	if stacked then
		s:SetPoint("TOPLEFT", 0, -22)
		s:SetWidth(170)
	else
		s:SetPoint("TOPLEFT", 120, -2)
		s:SetWidth(190)
	end
	local formatters = {
		[MinimalSliderWithSteppersMixin.Label.Right] = CreateMinimalSliderFormatter(MinimalSliderWithSteppersMixin.Label.Right, fmt),
	}
	s:RegisterCallback(MinimalSliderWithSteppersMixin.Event.OnValueChanged, function(_, value)
		if not loading then set(value) end
	end, row)
	function row:Refresh()
		loading = true
		s:Init(get(), minV, maxV, math.floor((maxV - minV) / step + 0.5), formatters)
		loading = false
	end
	return row
end

local function EditBox(parent, w, x, y)
	local e = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
	e:SetSize(w, 20)
	e:SetPoint("TOPLEFT", x + 6, y)
	e:SetAutoFocus(false)
	e:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	return e
end

--------------------------------------------------
-- Key capture: click, then press a key, scroll the wheel over it, or press a
-- gamepad button (with modifiers). Right-click clears.
--------------------------------------------------
local MODIFIER_KEYS = { LSHIFT = 1, RSHIFT = 1, LCTRL = 1, RCTRL = 1, LALT = 1, RALT = 1, LMETA = 1, RMETA = 1 }
local MOUSE = { MiddleButton = "BUTTON3", Button4 = "BUTTON4", Button5 = "BUTTON5" }

local function WithModifiers(key)
	local mods = ""
	if IsAltKeyDown() then mods = mods .. "ALT-" end
	if IsControlKeyDown() then mods = mods .. "CTRL-" end
	if IsShiftKeyDown() then mods = mods .. "SHIFT-" end
	return mods .. key
end

local capturing

local function KeyButton(parent, x, y, field)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(190, 22)
	b:SetPoint("TOPLEFT", x, y)
	b:RegisterForClicks("LeftButtonUp", "RightButtonUp", "MiddleButtonUp", "Button4Up", "Button5Up")

	local function Stop()
		capturing = nil
		b:EnableKeyboard(false)
		b:EnableMouseWheel(false)
		if b.EnableGamePadButton then b:EnableGamePadButton(false) end
		ns.RefreshOptions()
	end

	local function Take(key)
		local set = Set()
		if not set then Stop() return end
		local other = ns.KeysTaken(key, nil, set)
		if other then
			ns.Print(key .. " is already used by " .. other.name .. ".")
		else
			set[field] = key
			ns.Changed()
		end
		Stop()
	end

	b:SetScript("OnClick", function(self, mouse)
		if capturing == self then
			if MOUSE[mouse] then Take(WithModifiers(MOUSE[mouse])) else Stop() end
			return
		end
		if mouse == "RightButton" then
			local set = Set()
			if set then set[field] = nil; ns.Changed() end
			return
		end
		if InCombatLockdown() then ns.Print("can't change keys in combat.") return end
		capturing = self
		self:SetText("|cff00ff00Press a key...|r")
		self:EnableKeyboard(true)
		self:EnableMouseWheel(true)
		if self.EnableGamePadButton then self:EnableGamePadButton(true) end
	end)
	b:SetScript("OnKeyDown", function(self, key)
		if capturing ~= self then self:SetPropagateKeyboardInput(true) return end
		self:SetPropagateKeyboardInput(false)
		if key == "ESCAPE" then Stop() return end
		if MODIFIER_KEYS[key] then return end
		Take(WithModifiers(key))
	end)
	b:SetScript("OnMouseWheel", function(self, delta)
		if capturing ~= self then return end
		Take(WithModifiers(delta > 0 and "MOUSEWHEELUP" or "MOUSEWHEELDOWN"))
	end)
	b:SetScript("OnGamePadButtonDown", function(self, key)
		if capturing ~= self then return end
		Take(WithModifiers(key))
	end)
	b:SetScript("OnHide", function(self) if capturing == self then Stop() end end)
	b:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine("Click, then press a key, scroll the mouse wheel over this button, or press a controller button. Hold Shift/Ctrl/Alt for a combo.", 1, 1, 1, true)
		GameTooltip:AddLine("Right-click to clear.", 0.7, 0.7, 0.7, true)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function() GameTooltip:Hide() end)
	function b:Refresh()
		if capturing == self then return end
		local set = Set()
		local key = set and set[field]
		self:SetText(key and key ~= "" and key or "|cff888888Not bound|r")
	end
	return b
end

--------------------------------------------------
-- Spell from the cursor (drag from the spellbook)
--------------------------------------------------
local function CursorSpell()
	local kind, a, b, spellID = GetCursorInfo()
	if kind ~= "spell" then return end
	local name = spellID and ns.SpellName(spellID)
	if not name and GetSpellBookItemName then
		local ok, n = pcall(GetSpellBookItemName, a, b)
		if ok then name = n end
	end
	return name
end

local function DropSpell()
	local set = Set()
	local name = CursorSpell()
	if not (set and name) then return end
	ClearCursor()
	ns.AddSpell(set, name)
end

--------------------------------------------------
-- Window
--------------------------------------------------
local function Build()
	local ok, f = pcall(CreateFrame, "Frame", "WheelCycleOptions", UIParent, "BasicFrameTemplateWithInset")
	if not ok then
		f = CreateFrame("Frame", "WheelCycleOptions", UIParent, "BackdropTemplate")
		f:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
		                edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", edgeSize = 24,
		                insets = { left = 6, right = 6, top = 6, bottom = 6 } })
		local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
		close:SetPoint("TOPRIGHT", -2, -2)
	end
	f:SetSize(660, 590)
	f:SetPoint("CENTER")
	f:SetFrameStrata("DIALOG")
	f:SetToplevel(true)
	f:SetMovable(true)
	f:EnableMouse(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", f.StopMovingOrSizing)
	f:SetClampedToScreen(true)
	-- Escape closes (not through UISpecialFrames - see BlizzFade's note on taint)
	f:EnableKeyboard(true)
	f:SetScript("OnKeyDown", function(self, key)
		if key == "ESCAPE" and not capturing then
			if not InCombatLockdown() then self:SetPropagateKeyboardInput(false) end
			self:Hide()
		elseif not InCombatLockdown() then
			self:SetPropagateKeyboardInput(true)
		end
	end)
	f:Hide()
	local title = f.TitleText or f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	if not f.TitleText then title:SetPoint("TOP", 0, -12) end
	title:SetText("WheelCycle")

	content = CreateFrame("Frame", nil, f)
	content:SetAllPoints(f)
	ui = {}

	------------------------------------------------ left: sets
	Label(content, "Sets on this character", 16, -34, "GameFontNormal")
	ui.setButtons = {}
	for i = 1, 12 do
		local b = CreateFrame("Button", nil, content)
		b:SetSize(170, 20)
		b:SetPoint("TOPLEFT", 14, -52 - (i - 1) * 20)
		local hl = b:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints()
		hl:SetColorTexture(1, 1, 1, 0.12)
		b.sel = b:CreateTexture(nil, "BACKGROUND")
		b.sel:SetAllPoints()
		b.sel:SetColorTexture(1, 0.82, 0, 0.22)
		b.text = b:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
		b.text:SetPoint("LEFT", 8, 0)
		b.text:SetPoint("RIGHT", -4, 0)
		b.text:SetJustifyH("LEFT")
		b:SetScript("OnClick", function(self) selected = self.index; ns.RefreshOptions() end)
		ui.setButtons[i] = b
	end
	ui.none = Label(content, "|cff888888No sets yet.|r", 22, -56)
	Button(content, "New Set", 170, 14, -300, function()
		local _, i = ns.NewSet()
		if i then selected = i end
		ns.RefreshOptions()
	end)
	ui.delete = Button(content, "Delete Set", 170, 14, -326, function()
		if Set() then ns.DeleteSet(selected); selected = math.max(1, selected - 1); ns.RefreshOptions() end
	end)

	------------------------------------------------ left bottom: global settings
	Label(content, "All sets", 16, -366, "GameFontNormal")
	ui.lock = Check(content, "Lock bars", 12, -382,
		function() return ns.db.locked end,
		function(v) ns.db.locked = v; ns.RelayoutDisplays() end)
	ui.gamepad = Check(content, "Hide bars in controller mode", 12, -408,
		function() return ns.db.hideOnGamepad end,
		function(v) ns.db.hideOnGamepad = v; ns.RelayoutDisplays() end)
	ui.popup = Check(content, "Pop-up name on switch", 12, -434,
		function() return ns.db.indicator end,
		function(v) ns.db.indicator = v end)
	ui.gcd = Check(content, "Wait for global cooldown", 12, -460,
		function() return ns.db.gcdWait end,
		function(v) ns.db.gcdWait = v; ns.Changed() end)
	ui.gcdTime = Slider(content, "In-combat wait", 16, -488, 0.5, 2, 0.1,
		function(v) return ("%.1fs"):format(v) end,
		function() return ns.db.gcdTime end,
		function(v) ns.db.gcdTime = math.floor(v * 10 + 0.5) / 10; ns.Changed() end, true)
	ui.fade = Button(content, "Fading (BlizzFade)...", 170, 14, -542, function()
		local bf = _G.BlizzFade
		if bf and bf.Open then
			if window and window:IsShown() then window:Hide() end
			bf.Open("wheelcycle")
		end
	end)

	------------------------------------------------ right: the selected set
	local panel = CreateFrame("Frame", nil, content)
	panel:SetPoint("TOPLEFT", 200, -30)
	panel:SetPoint("BOTTOMRIGHT", -12, 12)
	ui.panel = panel

	Label(panel, "Name", 16, -8)
	ui.name = EditBox(panel, 200, 120, -4)
	ui.name:SetScript("OnEnterPressed", function(self)
		local set, text = Set(), strtrim(self:GetText())
		if set and text ~= "" and (not ns.FindSet(text) or ns.FindSet(text) == set) then
			set.name = text
			ns.Changed()
		end
		self:ClearFocus()
	end)
	ui.name:SetScript("OnEditFocusLost", function() ns.RefreshOptions() end)

	Label(panel, "Scroll up (next)", 16, -38)
	ui.up = KeyButton(panel, 120, -34, "up")
	Label(panel, "Scroll down (back)", 16, -64)
	ui.down = KeyButton(panel, 120, -60, "down")

	Label(panel, "Spells", 16, -96, "GameFontNormal")
	ui.stanceNote = Label(panel, "", 70, -97, "GameFontDisableSmall")
	ui.rows = {}
	for r = 1, SPELL_ROWS do
		local row = CreateFrame("Frame", nil, panel)
		row:SetSize(420, 24)
		row:SetPoint("TOPLEFT", 12, -112 - (r - 1) * 26)
		row.icon = row:CreateTexture(nil, "ARTWORK")
		row.icon:SetSize(22, 22)
		row.icon:SetPoint("LEFT", 4, 0)
		row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
		row.text = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
		row.text:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
		row.text:SetWidth(240)
		row.text:SetJustifyH("LEFT")
		local function Move(delta)
			local set = Set()
			local j, k = row.index, row.index + delta
			if not set or not set.spells[k] then return end
			set.spells[j], set.spells[k] = set.spells[k], set.spells[j]
			ns.Changed()
		end
		row.upB = Button(row, "Up", 40, 290, -1, function() Move(-1) end)
		row.downB = Button(row, "Down", 50, 332, -1, function() Move(1) end)
		row.del = Button(row, "X", 26, 384, -1, function()
			local set = Set()
			if set then table.remove(set.spells, row.index); ns.Changed() end
		end)
		ui.rows[r] = row
	end
	ui.more = Label(panel, "", 16, -112 - SPELL_ROWS * 26, "GameFontDisableSmall")

	local addY = -112 - SPELL_ROWS * 26 - 18
	ui.add = EditBox(panel, 190, 12, addY)
	ui.add:SetScript("OnEnterPressed", function(self)
		local set = Set()
		if set then
			local name, found = ns.AddSpell(set, self:GetText())
			if name and not found then ns.Print("|cffff6666couldn't find|r " .. name .. " - added anyway, check the spelling.") end
		end
		self:SetText("")
		self:ClearFocus()
	end)
	ui.add:SetScript("OnReceiveDrag", DropSpell)
	ui.add:HookScript("OnMouseDown", function() if CursorSpell() then DropSpell() end end)
	ui.addHint = ui.add:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	ui.addHint:SetPoint("LEFT", 2, 0)
	ui.addHint:SetText("Type a spell, or drag one here")
	ui.add:SetScript("OnTextChanged", function(self) ui.addHint:SetShown(self:GetText() == "" and not self:HasFocus()) end)
	ui.add:SetScript("OnEditFocusGained", function() ui.addHint:Hide() end)
	ui.add:SetScript("OnEditFocusLost", function(self) ui.addHint:SetShown(self:GetText() == "") end)
	Button(panel, "Add", 50, 216, addY + 1, function() ui.add:GetScript("OnEnterPressed")(ui.add) end)
	ui.stances = Button(panel, "Fill from Stance Bar", 150, 272, addY + 1, function()
		local set = Set()
		if set and ns.FillFromStances(set) == 0 then ns.Print("this character has nothing on the stance bar.") end
	end)

	local dispY = addY - 34
	Label(panel, "Bar", 16, dispY, "GameFontNormal")
	ui.display = Check(panel, "Show bar", 12, dispY - 16,
		function() return Set() and Set().display end,
		function(v) local s = Set(); if s then s.display = v; ns.RelayoutDisplays() end end)
	ui.vertical = Check(panel, "Vertical", 130, dispY - 16,
		function() return Set() and Set().vertical end,
		function(v) local s = Set(); if s then s.vertical = v; ns.RelayoutDisplays() end end)
	Button(panel, "Reset Position", 120, 260, dispY - 18, function()
		local s = Set(); if s then s.pos = nil; ns.RelayoutDisplays() end
	end)
	ui.exclusive = Check(panel, "Only one can be active (follow it, or none)", 12, dispY - 80,
		function() return Set() and Set().exclusive end,
		function(v) local s = Set(); if s then s.exclusive = v; ns.Changed() end end)
	ui.exclusive:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine("For stances, aspects, auras: the bar follows whichever one is active, or shows none.", 1, 1, 1, true)
		GameTooltip:AddLine("Untick for a set of ordinary spells, where nothing stays \"active\".", 0.7, 0.7, 0.7, true)
		GameTooltip:Show()
	end)
	ui.exclusive:SetScript("OnLeave", function() GameTooltip:Hide() end)
	ui.scale = Slider(panel, "Scale", 16, dispY - 46, 0.5, 2, 0.05,
		function(v) return ("%d%%"):format(v * 100 + 0.5) end,
		function() return Set() and Set().scale or 1 end,
		function(v) local s = Set(); if s then s.scale = math.floor(v * 100 + 0.5) / 100; ns.RelayoutDisplays() end end)
	window = f
end

-- Build/refresh errors go to chat (script errors are usually hidden), and a window that
-- failed half way is never reused.
local reported = {}
local function Report(err)
	err = tostring(err)
	if reported[err] then return end
	reported[err] = true
	ns.Print("|cffff6666options error:|r " .. err)
end

local function SafeBuild()
	if window then return true end
	local ok, err = pcall(Build)
	if not ok then
		Report(err)
		if content then content:Hide() end
		content, ui = nil, nil
		return false
	end
	return true
end

--------------------------------------------------
-- Refresh
--------------------------------------------------
local Refresh
function ns.RefreshOptions()
	if not (window and content and content:IsVisible()) then return end
	local ok, err = pcall(Refresh)
	if not ok then Report(err) end
end

function Refresh()
	local sets = ns.db.sets
	if selected > #sets then selected = math.max(1, #sets) end
	local set = Set()

	for i, b in ipairs(ui.setButtons) do
		local s = sets[i]
		b.index = i
		b:SetShown(s ~= nil)
		if s then
			b.text:SetText(s.name .. "  |cffaaaaaa(" .. #s.spells .. ")|r")
			b.sel:SetShown(i == selected)
		end
	end
	ui.none:SetShown(#sets == 0)
	ui.delete:SetEnabled(set ~= nil)
	ui.panel:SetShown(set ~= nil)
	for _, k in ipairs({ "lock", "gamepad", "popup", "gcd", "gcdTime" }) do ui[k]:Refresh() end
	-- only show the fading button when BlizzFade is installed
	ui.fade:SetShown(ns.blizzFade == true)
	if not set then return end

	if not ui.name:HasFocus() then ui.name:SetText(set.name) end
	ui.up:Refresh()
	ui.down:Refresh()

	local allStances = #set.spells > 0
	for _, spell in ipairs(set.spells) do if not ns.StanceIndex(spell) then allStances = false break end end
	if allStances and set.exclusive then
		ui.stanceNote:SetText("|cff66ff66tracked in combat|r (stance-bar spells)")
	elseif set.exclusive and #set.spells > 0 then
		ui.stanceNote:SetText("tracked out of combat; timed wait in combat")
	else
		ui.stanceNote:SetText("")
	end

	for r, row in ipairs(ui.rows) do
		local spell = set.spells[r]
		row.index = r
		row:SetShown(spell ~= nil)
		if spell then
			row.icon:SetTexture(ns.SpellTexture(spell) or 134400)
			local known = ns.SpellName(spell)
			row.text:SetText(r .. ".  " .. spell .. (known and "" or "  |cffff6666(not found)|r"))
			row.upB:SetEnabled(r > 1)
			row.downB:SetEnabled(r < #set.spells)
		end
	end
	local extra = #set.spells - SPELL_ROWS
	ui.more:SetText(extra > 0 and ("+" .. extra .. " more (use /wc list)") or "")
	ui.stances:SetEnabled((GetNumShapeshiftForms and GetNumShapeshiftForms() or 0) > 0)
	for _, k in ipairs({ "display", "vertical", "scale", "exclusive" }) do ui[k]:Refresh() end
end

--------------------------------------------------
-- Opening: /wc window, or Options > AddOns > WheelCycle
--------------------------------------------------
function ns.OpenOptions()
	if not SafeBuild() then return end
	if window:IsShown() then window:Hide() return end
	content:SetParent(window)
	content:ClearAllPoints()
	content:SetAllPoints(window)
	content:Show()
	window:Show()
	ns.RefreshOptions()
end

function ns.RegisterOptionsPanel()
	if not (Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory) then return end
	local canvas = CreateFrame("Frame")
	canvas.name = "WheelCycle"
	canvas:SetScript("OnShow", function(self)
		if not SafeBuild() then return end
		if window:IsShown() then window:Hide() end
		content:SetParent(self)
		content:ClearAllPoints()
		content:SetPoint("TOPLEFT", self, "TOPLEFT", -8, 8)
		content:SetPoint("BOTTOMRIGHT", self, "BOTTOMRIGHT", 0, 0)
		content:Show()
		ns.RefreshOptions()
	end)
	canvas:SetScript("OnHide", function()
		if content and content:GetParent() == canvas then
			content:SetParent(window)
			content:ClearAllPoints()
			content:SetAllPoints(window)
		end
	end)
	local ok, category = pcall(Settings.RegisterCanvasLayoutCategory, canvas, "WheelCycle")
	if ok and category then pcall(Settings.RegisterAddOnCategory, category) end
end

function WheelCycle_OnAddonCompartmentClick() ns.OpenOptions() end
