-- WheelCycle: scroll up/down through a per-character list of spells.
-- Each "set" is a secure action button with two key bindings (up/down), a small bar
-- showing the previous / current / next spell, and (for stance-bar spells) a state
-- driver that keeps the selection on your real stance, even in combat.

local ADDON, ns = ...
_G.WheelCycle = ns

local DEFAULT_UP, DEFAULT_DOWN = "SHIFT-MOUSEWHEELUP", "SHIFT-MOUSEWHEELDOWN"
local PREFIX = "|cff66ccffWheelCycle:|r "
local QUESTION = 134400
local GCD_SPELL = 61304

local buttons, states, displays = {}, {}, {}
ns.buttons, ns.displays = buttons, displays
local pending = false

function ns.Print(msg) print(PREFIX .. msg) end

--------------------------------------------------
-- Spell helpers (modern API with older fallbacks)
--------------------------------------------------
function ns.SpellName(spell)
	if not spell then return end
	if C_Spell and C_Spell.GetSpellName then
		local ok, name = pcall(C_Spell.GetSpellName, spell)
		if ok and name then return name end
	end
	if GetSpellInfo then
		local ok, name = pcall(GetSpellInfo, spell)
		if ok and name then return name end
	end
end

function ns.SpellTexture(spell)
	if not spell then return end
	if C_Spell and C_Spell.GetSpellTexture then
		local ok, tex = pcall(C_Spell.GetSpellTexture, spell)
		if ok and tex then return tex end
	end
	if GetSpellTexture then
		local ok, tex = pcall(GetSpellTexture, spell)
		if ok and tex then return tex end
	end
end

local function Cooldown(spell)
	if C_Spell and C_Spell.GetSpellCooldown then
		local ok, info = pcall(C_Spell.GetSpellCooldown, spell)
		if ok and type(info) == "table" then return info.startTime, info.duration end
	end
	if GetSpellCooldown then
		local ok, start, dur = pcall(GetSpellCooldown, spell)
		if ok then return start, dur end
	end
end

-- position on the stance bar (1..n) of a spell, or nil
function ns.StanceIndex(name)
	if not GetNumShapeshiftForms then return end
	for i = 1, GetNumShapeshiftForms() or 0 do
		local _, _, _, spellID = GetShapeshiftFormInfo(i)
		if spellID and ns.SpellName(spellID) == name then return i end
	end
end

function ns.SpellIsActive(name)
	if not name then return false end
	if GetNumShapeshiftForms then
		for i = 1, GetNumShapeshiftForms() or 0 do
			local _, active, _, spellID = GetShapeshiftFormInfo(i)
			if active and spellID and ns.SpellName(spellID) == name then return true end
		end
	end
	if C_UnitAuras and C_UnitAuras.GetAuraDataBySpellName then
		local ok, aura = pcall(C_UnitAuras.GetAuraDataBySpellName, "player", name, "HELPFUL")
		if ok and aura then return true end
	end
	if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
		for i = 1, 40 do
			local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, "player", i, "HELPFUL")
			if not ok or not aura then break end
			local ok2, same = pcall(function() return aura.name == name end)
			if ok2 and same then return true end
		end
	elseif UnitBuff then
		for i = 1, 40 do
			local auraName = UnitBuff("player", i)
			if not auraName then break end
			if auraName == name then return true end
		end
	end
	return false
end

--------------------------------------------------
-- Pop-up indicator (optional; the bar display is the main view now)
--------------------------------------------------
local indicator = CreateFrame("Frame", "WheelCycleIndicator", UIParent)
indicator:SetSize(220, 44)
indicator:SetPoint("CENTER", UIParent, "CENTER", 0, -140)
indicator:SetFrameStrata("HIGH")
indicator:Hide()
indicator.icon = indicator:CreateTexture(nil, "ARTWORK")
indicator.icon:SetSize(36, 36)
indicator.icon:SetPoint("LEFT", 4, 0)
indicator.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
indicator.text = indicator:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
indicator.text:SetPoint("LEFT", indicator.icon, "RIGHT", 8, 0)
indicator.elapsed = 0
indicator:SetScript("OnUpdate", function(self, dt)
	self.elapsed = self.elapsed + dt
	if self.elapsed < 0.8 then self:SetAlpha(1)
	elseif self.elapsed < 1.3 then self:SetAlpha(1 - (self.elapsed - 0.8) / 0.5)
	else self:Hide() end
end)

local function ShowIndicator(spell)
	if not ns.db or not ns.db.indicator or not spell then return end
	indicator.icon:SetTexture(ns.SpellTexture(spell) or QUESTION)
	indicator.text:SetText(spell)
	indicator.elapsed = 0
	indicator:Show()
end

--------------------------------------------------
-- Secure buttons
--------------------------------------------------
local header = CreateFrame("Frame", "WheelCycleHeader", UIParent, "SecureHandlerBaseTemplate")

-- Restricted (secure) code, run on every click. "Up"/"Down" come from the bindings.
--  * wc-wait/wc-lock: after a switch, further presses are ignored until the lock runs out
--    (the global cooldown). Out of combat the addon sets wc-lock from the real GCD.
--  * wc-actual: the spell that is really active (0 = none), for sets the game can track
--    in combat (stance-bar spells). A press that failed doesn't leave the selection a
--    step ahead: the next press starts from what is really active.
local PRE_CLICK = [[
	local n = self:GetAttribute("wc-count") or 0
	if n == 0 then return false end
	if not down then
		if self:GetAttribute("wc-blocked") then return false end
		return "LeftButton"
	end
	local now = GetTime and GetTime()
	local wait = self:GetAttribute("wc-wait") or 0
	if now and wait > 0 and now < (self:GetAttribute("wc-lock") or 0) then
		self:SetAttribute("wc-blocked", true)
		return false
	end
	self:SetAttribute("wc-blocked", nil)
	local i = self:GetAttribute("wc-actual")
	if i == nil then i = self:GetAttribute("wc-index") or 0 end
	if button == "Down" then
		i = i - 1
		if i < 1 then i = n end
	else
		i = i + 1
		if i > n then i = 1 end
	end
	self:SetAttribute("wc-index", i)
	self:SetAttribute("spell", self:GetAttribute("wc-spell-" .. i))
	if now and wait > 0 then self:SetAttribute("wc-lock", now + wait) end
	return "LeftButton"
]]

local ON_STANCE = [[
	local b = self:GetFrameRef("btn")
	local j = tonumber(newstate) or 0
	b:SetAttribute("wc-actual", j)
	b:SetAttribute("wc-index", j)
	b:SetAttribute("spell", j > 0 and b:GetAttribute("wc-spell-" .. j) or nil)
]]

local function GetButton(i)
	local b = buttons[i]
	if b then return b end
	b = CreateFrame("Button", "WheelCycleButton" .. i, UIParent, "SecureActionButtonTemplate")
	b:SetSize(1, 1)
	b:SetPoint("TOPLEFT", UIParent, "TOPLEFT", -10, 10)
	b:EnableMouse(false)
	b:RegisterForClicks("AnyDown", "AnyUp")
	b:SetAttribute("type", "spell")
	header:WrapScript(b, "OnClick", PRE_CLICK)
	b:HookScript("PostClick", function(self, _, down)
		if down ~= false and not self:GetAttribute("wc-blocked") then
			ShowIndicator(self:GetAttribute("spell"))
		end
		-- a press whose cast failed changes no buff, so nothing else would re-sync
		if ns.Resync then ns.Resync() end
	end)
	buttons[i] = b

	local st = CreateFrame("Frame", nil, UIParent, "SecureHandlerStateTemplate")
	st:SetFrameRef("btn", b)
	st:SetAttribute("_onstate-wcstance", ON_STANCE)
	states[i] = st
	return b
end

--------------------------------------------------
-- Bar display: previous / current / next
--------------------------------------------------
local BIG, SMALL, GAP = 40, 30, 4

local function MakeIcon(parent, size)
	local f = CreateFrame("Frame", nil, parent)
	f:SetSize(size, size)
	f.bg = f:CreateTexture(nil, "BACKGROUND")
	f.bg:SetPoint("TOPLEFT", -2, 2)
	f.bg:SetPoint("BOTTOMRIGHT", 2, -2)
	f.bg:SetColorTexture(0, 0, 0, 0.85)
	f.icon = f:CreateTexture(nil, "ARTWORK")
	f.icon:SetAllPoints()
	f.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	local ok, cd = pcall(CreateFrame, "Cooldown", nil, f, "CooldownFrameTemplate")
	if ok and cd then
		cd:SetAllPoints()
		if cd.SetHideCountdownNumbers then cd:SetHideCountdownNumbers(true) end
		if cd.SetDrawEdge then cd:SetDrawEdge(false) end
		f.cd = cd
	end
	return f
end

local function SavePosition(d)
	local set = ns.db.sets[d.index]
	if not set then return end
	local point, _, rel, x, y = d:GetPoint(1)
	set.pos = { point or "CENTER", rel or "CENTER", x or 0, y or 0 }
end

local function GetDisplay(i)
	local d = displays[i]
	if d then return d end
	d = CreateFrame("Frame", "WheelCycleDisplay" .. i, UIParent)
	d.index = i
	d:SetFrameStrata("MEDIUM")
	d:SetMovable(true)
	d:SetClampedToScreen(true)
	d:RegisterForDrag("LeftButton")
	d:SetScript("OnDragStart", function(self) if not ns.db.locked then self:StartMoving() end end)
	d:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); SavePosition(self) end)
	d.cur = MakeIcon(d, BIG)
	d.up = MakeIcon(d, SMALL)
	d.down = MakeIcon(d, SMALL)
	d.mover = d:CreateTexture(nil, "BACKGROUND", nil, -8)
	d.mover:SetPoint("TOPLEFT", -6, 6)
	d.mover:SetPoint("BOTTOMRIGHT", 6, -6)
	d.mover:SetColorTexture(0.2, 0.6, 1, 0.35)
	d.label = d:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	d.label:SetPoint("BOTTOM", d, "TOP", 0, 8)
	d.wait = 0
	d:SetScript("OnUpdate", function(self, dt)
		self.wait = self.wait + dt
		if self.wait < 0.1 then return end
		self.wait = 0
		local b = buttons[self.index]
		if b and (b:GetAttribute("wc-index") or 0) ~= self.shown then ns.UpdateDisplay(self.index) end
	end)
	displays[i] = d
	return d
end

local function Layout(d, set)
	d:SetScale(set.scale or 1)
	d.cur:ClearAllPoints(); d.up:ClearAllPoints(); d.down:ClearAllPoints()
	d.cur:SetPoint("CENTER")
	local long = SMALL + GAP + BIG + GAP + SMALL
	if set.vertical then
		d:SetSize(BIG, long)
		d.up:SetPoint("BOTTOM", d.cur, "TOP", 0, GAP)
		d.down:SetPoint("TOP", d.cur, "BOTTOM", 0, -GAP)
	else
		d:SetSize(long, BIG)
		d.down:SetPoint("RIGHT", d.cur, "LEFT", -GAP, 0)
		d.up:SetPoint("LEFT", d.cur, "RIGHT", GAP, 0)
	end
	d:ClearAllPoints()
	local p = set.pos
	if p then
		d:SetPoint(p[1], UIParent, p[2], p[3], p[4])
	else
		d:SetPoint("CENTER", UIParent, "CENTER", 0, -220 - (d.index - 1) * 60)
	end
	local unlocked = not ns.db.locked
	d.mover:SetShown(unlocked)
	d.label:SetShown(unlocked)
	d.label:SetText(set.name)
	d:EnableMouse(unlocked)
end

local function SetIcon(f, spell)
	f.spell = spell
	f.icon:SetTexture(spell and (ns.SpellTexture(spell) or QUESTION) or QUESTION)
	f.icon:SetDesaturated(not spell)
end

-- Forever's Gamepad UI is on (switching it reloads the UI, so this is read fresh after every switch)
function ns.GamepadUI()
	local style = C_InputInterfaceStyle and C_InputInterfaceStyle.GetCurrentStyle
	if not (style and Enum.InputDeviceInterfaceType) then return false end
	local ok, current = pcall(style)
	return ok and current == Enum.InputDeviceInterfaceType.Gamepad or false
end

function ns.UpdateDisplay(i)
	local db = ns.db
	local set, d = db.sets[i], displays[i]
	local n = set and #set.spells or 0
	-- "Hide bars in controller mode": the bars go, the keys keep cycling
	if not set or not set.display or n == 0 or (db.hideOnGamepad and ns.GamepadUI()) then
		if d then d:Hide() end
		return
	end
	d = GetDisplay(i)
	if not d.laidOut then Layout(d, set); d.laidOut = true end
	local b = buttons[i]
	local idx = b and b:GetAttribute("wc-index") or 0
	if idx > n then idx = 0 end
	local nextI = idx + 1 > n and 1 or idx + 1
	local prevI = idx - 1 < 1 and n or idx - 1
	SetIcon(d.cur, set.spells[idx])
	SetIcon(d.up, set.spells[nextI])
	SetIcon(d.down, set.spells[prevI])
	d.up:SetShown(n > 1)
	d.down:SetShown(n > 2 or (n == 2 and idx == 0))
	d.up:SetAlpha(0.75)
	d.down:SetAlpha(0.75)
	local ok, active = pcall(ns.SpellIsActive, set.spells[idx])
	if ok and active then
		d.cur.bg:SetColorTexture(1, 0.82, 0, 1)
	else
		d.cur.bg:SetColorTexture(0, 0, 0, 0.85)
	end
	d.shown = idx
	d:Show()
	ns.UpdateCooldowns(i)
end

function ns.UpdateCooldowns(only)
	for i, d in pairs(displays) do
		if (not only or only == i) and d:IsShown() then
			for _, f in ipairs({ d.cur, d.up, d.down }) do
				if f.cd and f.spell then
					local start, dur = Cooldown(f.spell)
					if start and dur then pcall(f.cd.SetCooldown, f.cd, start, dur) end
				end
			end
		end
	end
end

function ns.RelayoutDisplays()
	for _, d in pairs(displays) do d.laidOut = nil end
	for i in ipairs(ns.db.sets) do ns.UpdateDisplay(i) end
	for i, d in pairs(displays) do if not ns.db.sets[i] then d:Hide() end end
end

--------------------------------------------------
-- Applying settings to the secure buttons (out of combat only)
--------------------------------------------------
local function SyncActive()
	if InCombatLockdown() or not ns.db then return end
	for i, set in ipairs(ns.db.sets) do
		local b = buttons[i]
		if b then
			local found = 0
			for j, spell in ipairs(set.spells) do
				if ns.SpellIsActive(spell) then found = j break end
			end
			if found > 0 or set.exclusive then
				b:SetAttribute("wc-index", found)
				b:SetAttribute("spell", set.spells[found])
			end
		end
		ns.UpdateDisplay(i)
	end
end

-- out of combat: check again shortly after a press, once the cast has (or hasn't) landed
function ns.Resync()
	C_Timer.After(0.4, SyncActive)
	C_Timer.After(1.8, SyncActive)
end

-- safety net: out of combat, re-check every second
C_Timer.NewTicker(1, function() if ns.db and not InCombatLockdown() then SyncActive() end end)

function ns.Debug()
	for i, set in ipairs(ns.db.sets) do
		local b = buttons[i]
		ns.Print(("%s: selected %s, exclusive %s"):format(set.name, tostring(b and b:GetAttribute("wc-index")), tostring(set.exclusive)))
		for j, spell in ipairs(set.spells) do
			local ok, active = pcall(ns.SpellIsActive, spell)
			print(("   %d. %s - %s"):format(j, spell, ok and (active and "|cff66ff66active|r" or "not active") or ("|cffff6666error: " .. tostring(active) .. "|r")))
		end
	end
end

local function GCDLock()
	if InCombatLockdown() or not ns.db or not ns.db.gcdWait then return end
	local start, dur = Cooldown(GCD_SPELL)
	local ok, finish = pcall(function() return (dur and dur > 0) and (start + dur) or nil end)
	if not ok or not finish then return end
	for _, b in pairs(buttons) do
		if not b:GetAttribute("wc-tracked") then b:SetAttribute("wc-lock", finish) end
	end
end

-- "[stance:2]1;[stance:3]2;0" when every spell in the set is on the stance bar
local function StanceConditional(set)
	if #set.spells == 0 then return end
	local parts = {}
	for j, spell in ipairs(set.spells) do
		local k = ns.StanceIndex(spell)
		if not k then return end
		parts[#parts + 1] = ("[stance:%d]%d"):format(k, j)
	end
	return table.concat(parts, ";") .. ";0"
end

function ns.Apply()
	local db = ns.db
	if not db then return end
	if InCombatLockdown() then
		pending = true
		return
	end
	pending = false
	ClearOverrideBindings(header)
	local wait = db.gcdWait and (db.gcdTime or 1.5) or 0

	for i = 1, math.max(#db.sets, #buttons) do
		local set = db.sets[i]
		local b = GetButton(i)
		local st = states[i]
		local old = b:GetAttribute("wc-count") or 0
		for j = 1, old do b:SetAttribute("wc-spell-" .. j, nil) end
		UnregisterStateDriver(st, "wcstance")
		b:SetAttribute("wc-actual", nil)
		b:SetAttribute("wc-wait", wait)
		b:SetAttribute("wc-tracked", nil)

		if set then
			local n = #set.spells
			for j, spell in ipairs(set.spells) do b:SetAttribute("wc-spell-" .. j, spell) end
			b:SetAttribute("wc-count", n)
			local idx = b:GetAttribute("wc-index") or 0
			if idx > n then idx = 0 end
			b:SetAttribute("wc-index", idx)
			b:SetAttribute("spell", set.spells[idx])
			if n > 0 then
				if set.up and set.up ~= "" then SetOverrideBindingClick(header, false, set.up, b:GetName(), "Up") end
				if set.down and set.down ~= "" then SetOverrideBindingClick(header, false, set.down, b:GetName(), "Down") end
				local cond = set.exclusive and StanceConditional(set)
				if cond then
					RegisterStateDriver(st, "wcstance", cond)
					b:SetAttribute("wc-wait", 0)
					b:SetAttribute("wc-tracked", true)
				end
			end
		else
			b:SetAttribute("wc-count", 0)
			b:SetAttribute("wc-index", 0)
			b:SetAttribute("spell", nil)
		end
	end
	SyncActive()
	ns.RelayoutDisplays()
end

-- every settings change goes through here
function ns.Changed()
	ns.Apply()
	if InCombatLockdown() then ns.Print("saved - the keys and spells update when you leave combat.") end
	if ns.RefreshOptions then ns.RefreshOptions() end
end

--------------------------------------------------
-- Sets
--------------------------------------------------
function ns.FindSet(name)
	if not name then return end
	name = name:lower()
	for i, set in ipairs(ns.db.sets) do
		if set.name:lower() == name then return set, i end
	end
end

-- the set (other than `except`) already using either key, if any
function ns.KeysTaken(up, down, except)
	for _, set in ipairs(ns.db.sets) do
		if set ~= except then
			for _, k in ipairs({ up, down }) do
				if k and k ~= "" and (set.up == k or set.down == k) then return set end
			end
		end
	end
end

function ns.NewSet(name)
	name = name and strtrim(name) or ""
	if name == "" then
		local n = #ns.db.sets + 1
		name = "Set " .. n
		while ns.FindSet(name) do n = n + 1; name = "Set " .. n end
	end
	if ns.FindSet(name) then return nil, name .. " already exists." end
	local set = { name = name, spells = {}, display = true, scale = 1, exclusive = true }
	if not ns.KeysTaken(DEFAULT_UP, DEFAULT_DOWN) then set.up, set.down = DEFAULT_UP, DEFAULT_DOWN end
	table.insert(ns.db.sets, set)
	ns.Changed()
	return set, #ns.db.sets
end

function ns.DeleteSet(i)
	table.remove(ns.db.sets, i)
	ns.Changed()
end

function ns.CleanSpell(text)
	text = text and strtrim(text) or ""
	return text:match("%[(.-)%]") or text
end

-- returns the stored name, and whether the spell was found
function ns.AddSpell(set, spell)
	spell = ns.CleanSpell(spell)
	if spell == "" then return end
	local real = ns.SpellName(spell)
	table.insert(set.spells, real or spell)
	ns.Changed()
	return real or spell, real ~= nil
end

function ns.FillFromStances(set)
	local n = GetNumShapeshiftForms and GetNumShapeshiftForms() or 0
	if n == 0 then return 0 end
	wipe(set.spells)
	for i = 1, n do
		local _, _, _, spellID = GetShapeshiftFormInfo(i)
		local name = spellID and ns.SpellName(spellID)
		if name then table.insert(set.spells, name) end
	end
	ns.Changed()
	return #set.spells
end

function ns.KeysText(set)
	local up = (set.up and set.up ~= "") and set.up or "unbound"
	local down = (set.down and set.down ~= "") and set.down or "unbound"
	return up .. " / " .. down
end

--------------------------------------------------
-- BlizzFade: one "WheelCycle Bars" element covering every set's bar
--------------------------------------------------
local function RegisterWithBlizzFade()
	local bf = _G.BlizzFade
	if not (bf and bf.RegisterElement) then return end
	bf.RegisterElement({
		key = "wheelcycle", cat = "Other Addons", name = "WheelCycle Bars",
		extra = function(list)
			for _, d in pairs(displays) do list[#list + 1] = d end
		end,
	})
	ns.blizzFade = true
end

--------------------------------------------------
-- Slash commands (/wc opens the options; the old text commands still work)
--------------------------------------------------
local HELP = {
	"|cffffd200/wc|r - open the options",
	"|cffffd200/wc list|r - show your sets",
	"|cffffd200/wc new <set>|r, |cffffd200/wc delete <set>|r",
	"|cffffd200/wc add <set> <spell>|r, |cffffd200/wc remove <set> <number or spell>|r",
	"|cffffd200/wc stances <set>|r - fill a set from your stance bar",
	"|cffffd200/wc keys <set> <upKey> <downKey>|r",
}

local function Slash(msg)
	msg = strtrim(msg or "")
	local cmd, rest = msg:match("^(%S+)%s*(.-)$")
	cmd = cmd and cmd:lower() or ""
	if cmd == "" or cmd == "config" or cmd == "options" then
		if ns.OpenOptions then ns.OpenOptions() end
		return
	end
	if cmd == "debug" then ns.Debug() return end
	if cmd == "help" then
		for _, line in ipairs(HELP) do print("  " .. line) end
		return
	end
	if cmd == "list" then
		if #ns.db.sets == 0 then ns.Print("no sets yet - type /wc to make one.") return end
		for _, set in ipairs(ns.db.sets) do
			print(("  |cffffd200%s|r  [%s]"):format(set.name, ns.KeysText(set)))
			for j, spell in ipairs(set.spells) do print(("     %d. %s"):format(j, spell)) end
		end
		return
	end
	local setName, arg = rest:match("^(%S+)%s*(.-)$")
	if not setName then ns.Print("which set? /wc help") return end
	if cmd == "new" then
		local set, err = ns.NewSet(setName)
		ns.Print(set and ("made " .. set.name .. " [" .. ns.KeysText(set) .. "]") or err)
		return
	end
	local set, index = ns.FindSet(setName)
	if not set then ns.Print("no set called " .. setName .. ".") return end
	if cmd == "delete" then
		ns.DeleteSet(index); ns.Print("deleted " .. set.name .. ".")
	elseif cmd == "add" then
		local name, found = ns.AddSpell(set, arg)
		if name then ns.Print(("added %s%s"):format(name, found and "" or " |cffff6666(not found - check spelling)|r")) end
	elseif cmd == "stances" then
		ns.Print(set.name .. " now has " .. ns.FillFromStances(set) .. " spells.")
	elseif cmd == "remove" then
		local num = tonumber(arg)
		if not num then
			local want = ns.CleanSpell(arg):lower()
			for j, spell in ipairs(set.spells) do if spell:lower() == want then num = j break end end
		end
		if num and set.spells[num] then
			ns.Print("removed " .. table.remove(set.spells, num) .. ".")
			ns.Changed()
		end
	elseif cmd == "keys" then
		local up, down = arg:match("^(%S+)%s+(%S+)$")
		if not up then ns.Print("usage: /wc keys " .. set.name .. " <up> <down>") return end
		set.up, set.down = up:upper(), down:upper()
		ns.Changed()
	end
end

SLASH_WHEELCYCLE1 = "/wc"
SLASH_WHEELCYCLE2 = "/wheelcycle"
SlashCmdList.WHEELCYCLE = Slash

--------------------------------------------------
-- Events
--------------------------------------------------
local syncQueued = false
local function QueueSync()
	if syncQueued then return end
	syncQueued = true
	C_Timer.After(0.15, function()
		syncQueued = false
		SyncActive()
	end)
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("UPDATE_SHAPESHIFT_FORM")
events:RegisterEvent("UPDATE_SHAPESHIFT_FORMS")
events:RegisterEvent("SPELL_UPDATE_COOLDOWN")
events:RegisterUnitEvent("UNIT_AURA", "player")
events:SetScript("OnEvent", function(_, event, arg1)
	if event == "ADDON_LOADED" then
		if arg1 ~= ADDON then return end
		WheelCycleDB = WheelCycleDB or {}
		local db = WheelCycleDB
		ns.db = db
		db.sets = db.sets or {}
		if db.indicator == nil then db.indicator = false end
		if db.locked == nil then db.locked = true end
		if db.gcdWait == nil then db.gcdWait = true end
		if db.hideOnGamepad == nil then db.hideOnGamepad = false end
		db.gcdTime = db.gcdTime or 1.5
		for _, set in ipairs(db.sets) do
			if set.display == nil then set.display = true end
			if set.exclusive == nil then set.exclusive = true end
			set.scale = set.scale or 1
		end
		RegisterWithBlizzFade()
		if ns.RegisterOptionsPanel then pcall(ns.RegisterOptionsPanel) end
	elseif event == "PLAYER_LOGIN" then
		ns.Apply()
	elseif event == "PLAYER_REGEN_ENABLED" then
		if pending then ns.Apply() else SyncActive() end
	elseif event == "SPELL_UPDATE_COOLDOWN" then
		GCDLock()
		ns.UpdateCooldowns()
	elseif event == "UPDATE_SHAPESHIFT_FORMS" then
		-- stance bar changed (e.g. a new stance learned): rebuild the stance drivers
		if InCombatLockdown() then pending = true else ns.Apply() end
	else
		QueueSync()
	end
end)
