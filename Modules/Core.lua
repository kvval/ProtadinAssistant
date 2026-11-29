local ADDON, ns = ...

ns.modules = {}

ns.defaults = {
	locked = true, -- /protadin unlock (or the options) to move the frames
	minimap = { hide = false }, -- LibDBIcon keeps its position here too
	buffs = {
		point = { "TOPRIGHT", "TOPRIGHT", -30, -230 }, -- right side, under the minimap
		enabled = true,
		iconSize = 32,
		scale = 1,
		chat = true,
		blessingOn = true, auraOn = true, rfOn = true, trackingOn = true, foodOn = true, bagOn = true, campOn = true,
		-- blessing / aura / tracking: chosen names, filled on first login
	},
	timeline = {
		point = { "CENTER", "CENTER", 0, -200 },
		enabled = true,
		onlyInCombat = false,  -- new installs see the timeline; the welcome message points to this option
		width = 320,
		iconSize = 28,
		scale = 1,
		horizon = 10,
		sealDuration = 30,
		seal = true,
		showNext = true,       -- "press this": best ready spell at "now"
		highlightSoon = true,  -- enlarge spells ready within one GCD
		priority = {},         -- spell names, most important first
		-- "from your play": wins[A][B] = times A was cast while B was also ready
		learn = { wins = {}, choices = 0 },
		autoAdapt = true,      -- apply the learned priority by itself after fights
		spells = {}, -- [spellName] = true/false; missing entry -> ns.defaultTimelineSpells
		learnedSeals = {}, -- seal names discovered at runtime (any locale)
	},
}

-- Rotation spells enabled on the timeline by default; filled from spell IDs at login (Data.lua)
ns.defaultTimelineSpells = {}

---------------------------------------------------------------------------
-- Utils
---------------------------------------------------------------------------
function ns.Print(...)
	print("|cfff58cbaProtadin|r:", ...)
end

-- Midnight-engine "secret values": unreadable in combat on some clients
ns.IsSecret = _G.issecretvalue or function() return false end

function ns.GetSpellInfo(spell)
	if not spell then return end
	if C_Spell and C_Spell.GetSpellInfo then
		local info = C_Spell.GetSpellInfo(spell)
		if info then return info.name, info.iconID, info.spellID end
		return
	end
	local name, _, icon, _, _, _, id = GetSpellInfo(spell)
	return name, icon, id
end

-- a clickable chat link for a spell (by ID or name); plain name if none
function ns.SpellLink(spell)
	if not spell then return "?" end
	local f = (C_Spell and C_Spell.GetSpellLink) or GetSpellLink
	if f then
		local ok, link = pcall(f, spell)
		if ok and type(link) == "string" and not ns.IsSecret(link) then return link end
	end
	return (ns.GetSpellInfo(spell)) or tostring(spell)
end

-- returns table { startTime, duration, isEnabled, isOnGCD } or nil
function ns.GetCooldown(spellID)
	if C_Spell and C_Spell.GetSpellCooldown then
		return C_Spell.GetSpellCooldown(spellID)
	end
	local s, d, e = GetSpellCooldown(spellID)
	if s then return { startTime = s, duration = d, isEnabled = (e == 1 or e == true) } end
end

-- duration object for secret-safe display (Midnight API), or nil
function ns.GetCooldownDuration(spellID)
	if C_Spell and C_Spell.GetSpellCooldownDuration then
		return C_Spell.GetSpellCooldownDuration(spellID)
	end
end

-- can the spell be cast right now (target type, health threshold, mana)?
-- unknown / secret -> assume yes
function ns.IsUsable(spellID)
	local f = (C_Spell and C_Spell.IsSpellUsable) or IsUsableSpell
	if f then
		-- the client answers two things: "usable" and "not enough mana"
		local ok, usable, noMana = pcall(f, spellID)
		if ok then
			if noMana ~= nil and not ns.IsSecret(noMana) and noMana then return false end
			if usable ~= nil and not ns.IsSecret(usable) and not usable then return false end
		end
	end
	return ns.HasManaFor(spellID)
end

-- mana cost of a spell, asked once per spell (the answer is a new table every
-- time); false = no mana cost / unknown. Cleared when the spellbook changes.
local MANA = (Enum and Enum.PowerType and Enum.PowerType.Mana) or 0
local manaCost = {}
local hasRange = {}
function ns.ClearSpellCache() wipe(manaCost); wipe(hasRange) end

local function ManaCost(spellID)
	local c = manaCost[spellID]
	if c ~= nil then return c end
	c = false
	local getCost = (C_Spell and C_Spell.GetSpellPowerCost) or GetSpellPowerCost
	local ok, costs = false, nil
	if getCost then ok, costs = pcall(getCost, spellID) end
	if ok and type(costs) == "table" then
		for _, x in ipairs(costs) do
			local ptype, cost = x.type, x.cost
			if ptype ~= nil and cost ~= nil and not ns.IsSecret(ptype) and not ns.IsSecret(cost)
				and ptype == MANA and cost > 0 then
				c = cost
			end
		end
		manaCost[spellID] = c -- secret / failed answers are asked again next time
	end
	return c
end

-- do we have the mana for it right now? (unknown / secret -> yes)
function ns.HasManaFor(spellID)
	local cost = ManaCost(spellID)
	if not cost then return true end
	local okP, power = pcall(UnitPower, "player", MANA)
	if okP and power ~= nil and not ns.IsSecret(power) and power < cost then return false end
	return true
end

-- does the spell have a range at all (needs a target)? Consecration / Holy Shield don't.
function ns.HasRange(spellID)
	local r = hasRange[spellID]
	if r == nil then r = ns.HasRangeRaw(spellID); hasRange[spellID] = r end
	return r
end

function ns.HasRangeRaw(spellID)
	if C_Spell and C_Spell.SpellHasRange then
		local ok, r = pcall(C_Spell.SpellHasRange, spellID)
		if ok and r ~= nil and not ns.IsSecret(r) then return r and true or false end
	end
	if C_Spell and C_Spell.GetSpellInfo then
		local info = C_Spell.GetSpellInfo(spellID)
		local maxR = info and info.maxRange
		if maxR ~= nil and not ns.IsSecret(maxR) then return maxR > 0 end
	end
	if SpellHasRange then
		local ok, r = pcall(SpellHasRange, (ns.GetSpellInfo(spellID)))
		if ok and r ~= nil and not ns.IsSecret(r) then return r and true or false end
	end
	return false
end

-- is the current target valid and in range for the spell?
-- The client answers nil for a targeted spell when the target doesn't fit it
-- (Exorcism on a beast, Holy Strike on a friend), so nil there means "no".
-- No target / spell without range / secret answer -> true
function ns.InRange(spellID)
	if not UnitExists("target") then return true end
	local ok, r
	if C_Spell and C_Spell.IsSpellInRange then
		ok, r = pcall(C_Spell.IsSpellInRange, spellID, "target")
	elseif IsSpellInRange then
		ok, r = pcall(IsSpellInRange, (ns.GetSpellInfo(spellID)), "target")
	end
	if not ok or ns.IsSecret(r) then return true end
	if r == nil then return not ns.HasRange(spellID) end
	return r == true or r == 1
end

-- raw answers for /protadin debug
function ns.DescribeUsable(spellID)
	local function raw(f, ...)
		if not f then return "n/a" end
		local ok, a, b = pcall(f, ...)
		if not ok then return "error" end
		local function show(v)
			if ns.IsSecret(v) then return "SECRET" end
			return tostring(v)
		end
		return show(a) .. "/" .. show(b)
	end
	local usable = raw((C_Spell and C_Spell.IsSpellUsable) or IsUsableSpell, spellID)
	local range = C_Spell and C_Spell.IsSpellInRange and raw(C_Spell.IsSpellInRange, spellID, "target")
		or raw(IsSpellInRange, (ns.GetSpellInfo(spellID)), "target")
	return ("usable=%s range=%s hasRange=%s inRange=%s"):format(usable, range,
		tostring(ns.HasRange(spellID)), tostring(ns.InRange(spellID)))
end

function ns.GetBaseCooldown(spellID)
	if GetSpellBaseCooldown then
		local ms = GetSpellBaseCooldown(spellID)
		if ms and not ns.IsSecret(ms) then return ms end
	end
end

function ns.FormatTime(sec)
	if sec >= 3600 then return ns.L["%dh"]:format(math.ceil(sec / 3600)) end
	if sec >= 60 then return ns.L["%dm"]:format(math.ceil(sec / 60)) end
	if sec >= 1.5 then return ("%d"):format(math.ceil(sec)) end
	return ("%.1f"):format(sec)
end

-- Spellbook scan: list of { name, spellID, icon, isPassive }, one entry per name (highest rank wins)
function ns.ScanSpellbook()
	local byName, list = {}, {}
	local function add(name, id, icon, passive)
		if not name or not id then return end
		local e = byName[name]
		if not e then
			e = { name = name, baseID = id } -- the spellbook lists rank 1 first
			byName[name] = e
			list[#list + 1] = e
		end
		e.spellID, e.icon, e.isPassive = id, icon, passive
	end

	if C_SpellBook and C_SpellBook.GetNumSpellBookSkillLines then
		local bank = Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player or 0
		for line = 1, C_SpellBook.GetNumSpellBookSkillLines() do
			local li = C_SpellBook.GetSpellBookSkillLineInfo(line)
			if li then
				for slot = li.itemIndexOffset + 1, li.itemIndexOffset + li.numSpellBookItems do
					local it = C_SpellBook.GetSpellBookItemInfo(slot, bank)
					if it and it.itemType == Enum.SpellBookItemType.Spell then
						add(it.name, it.spellID or it.actionID, it.iconID, it.isPassive)
					end
				end
			end
		end
	elseif GetNumSpellTabs then
		for tab = 1, GetNumSpellTabs() do
			local _, _, offset, num = GetSpellTabInfo(tab)
			for slot = offset + 1, offset + num do
				local kind, id = GetSpellBookItemInfo(slot, BOOKTYPE_SPELL or "spell")
				if kind == "SPELL" then
					local name = GetSpellBookItemName(slot, BOOKTYPE_SPELL or "spell")
					add(name, id, GetSpellTexture(id), IsPassiveSpell and IsPassiveSpell(id))
				end
			end
		end
	end
	ns.spellbook = byName
	return list
end

function ns.IsKnownName(name)
	return ns.spellbook and ns.spellbook[name] ~= nil
end

-- In instances / encounters the Midnight engine forbids addons from reading
-- auras at all: the query functions raise an error. Check before asking.
function ns.AurasRestricted()
	return (C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret()) and true or false
end

-- Calls fn(aura) for every helpful aura on the player. aura fields may be secret.
-- Returns false if auras can't be read right now (restricted), true otherwise.
function ns.ForEachPlayerAura(fn)
	if ns.AurasRestricted() then return false end
	if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
		local get = C_UnitAuras.GetAuraDataByIndex
		for i = 1, 40 do
			local ok, a = pcall(get, "player", i, "HELPFUL")
			if not ok then return false end -- restricted after all
			if not a then break end
			if fn(a) then break end
		end
	else
		for i = 1, 40 do
			local name, icon, _, _, duration, expirationTime, source, _, _, spellId = UnitAura("player", i, "HELPFUL")
			if not name then break end
			if fn({ name = name, icon = icon, duration = duration, expirationTime = expirationTime,
				sourceUnit = source, spellId = spellId }) then break end
		end
	end
	return true
end

-- Does a UNIT_AURA update concern us? In combat auras change many times a
-- second, and every full look at the buffs costs a new table per buff.
-- isRelevant(aura) - an added aura we care about; isTracked(id) - an aura
-- instance we are watching. Anything unclear (full update, secret values,
-- errors) counts as "yes".
local function TouchesIDs(ids, isTracked)
	if not ids then return false end
	for _, id in ipairs(ids) do
		if ns.IsSecret(id) or isTracked(id) then return true end
	end
	return false
end

function ns.AuraUpdateTouches(info, isRelevant, isTracked)
	if type(info) ~= "table" then return true end
	local ok, yes = pcall(function()
		if info.isFullUpdate then return true end
		if info.addedAuras then
			for _, a in ipairs(info.addedAuras) do
				if ns.IsSecret(a.name) or isRelevant(a) then return true end
			end
		end
		return TouchesIDs(info.removedAuraInstanceIDs, isTracked)
			or TouchesIDs(info.updatedAuraInstanceIDs, isTracked)
	end)
	return not ok or yes
end

-- true = aura still there, false = gone, nil = can't tell right now
function ns.AuraExists(instanceID)
	if not instanceID then return false end
	if not (C_UnitAuras and C_UnitAuras.GetAuraDataByAuraInstanceID) then return nil end
	if ns.AurasRestricted() then return nil end
	local ok, a = pcall(C_UnitAuras.GetAuraDataByAuraInstanceID, "player", instanceID)
	if not ok then return nil end
	return a ~= nil
end

-- aura instance ids removed in a UNIT_AURA update (readable even when aura
-- contents are not); returns a set or nil
function ns.RemovedAuraIDs(updateInfo)
	if type(updateInfo) ~= "table" then return nil end
	local ok, set = pcall(function()
		local ids = updateInfo.removedAuraInstanceIDs
		if not ids then return nil end
		local s
		for _, id in ipairs(ids) do
			if not ns.IsSecret(id) then
				s = s or {}
				s[id] = true
			end
		end
		return s
	end)
	return ok and set or nil
end

function ns.AuraFromPlayer(a)
	local src = a.sourceUnit
	if src ~= nil and not ns.IsSecret(src) and src == "player" then return true end
	local f = a.isFromPlayerOrPlayerPet
	if f ~= nil and not ns.IsSecret(f) then return f end
	return false
end

-- Minimap tracking types that come from spells: list of { name, icon, active }.
-- Built once and kept until tracking or the spellbook changes (the buff
-- scan asks for it on every aura change).
local trackingCache
function ns.InvalidateTracking() trackingCache = nil end

function ns.GetTrackingList()
	if trackingCache then return trackingCache end
	local list = {}
	if C_Minimap and C_Minimap.GetNumTrackingTypes then
		for i = 1, C_Minimap.GetNumTrackingTypes() do
			local name, icon, active, ttype
			local info = C_Minimap.GetTrackingInfo(i)
			if type(info) == "table" then
				name, icon, active, ttype = info.name, info.texture, info.active, info.type
			else
				name, icon, active, ttype = C_Minimap.GetTrackingInfo(i)
			end
			if name and ttype == "spell" then
				list[#list + 1] = { name = name, icon = icon, active = active and true or false }
			end
		end
	end
	if #list == 0 and ns.spellbook then
		-- vanilla-style fallback: tracking spells from the spellbook, active one by texture
		local activeTex = GetTrackingTexture and GetTrackingTexture()
		for name, s in pairs(ns.spellbook) do
			if ns.IsTrackingName(name) then
				list[#list + 1] = { name = name, icon = s.icon, active = activeTex ~= nil and activeTex == s.icon }
			end
		end
		table.sort(list, function(a, b) return a.name < b.name end)
	end
	trackingCache = list
	return list
end

---------------------------------------------------------------------------
-- Combat-safe execution (secure frames can't be changed in combat)
---------------------------------------------------------------------------
local pending = {}
function ns.RunOutOfCombat(key, fn)
	if InCombatLockdown() then
		pending[key] = fn
	else
		fn()
	end
end

---------------------------------------------------------------------------
-- Movable containers
---------------------------------------------------------------------------
function ns.MakeMovable(frame, db, label)
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)

	local mover = CreateFrame("Frame", nil, frame, "BackdropTemplate")
	mover:SetPoint("TOPLEFT", -4, 4)
	mover:SetPoint("BOTTOMRIGHT", 4, -4)
	mover:SetFrameLevel(frame:GetFrameLevel() + 20)
	mover:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
	mover:SetBackdropColor(0.96, 0.55, 0.73, 0.25)
	mover:SetBackdropBorderColor(0.96, 0.55, 0.73, 0.9)
	mover:EnableMouse(true)
	mover:RegisterForDrag("LeftButton")
	local txt = mover:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	txt:SetPoint("BOTTOM", mover, "TOP", 0, 2)
	txt:SetText(label)
	mover:SetScript("OnDragStart", function()
		if not InCombatLockdown() then frame:StartMoving() end
	end)
	mover:SetScript("OnDragStop", function()
		frame:StopMovingOrSizing()
		ns.SnapToGrid(frame, db)
	end)
	mover:Hide()
	frame.mover = mover
end

function ns.ApplyPosition(frame, db)
	frame:ClearAllPoints()
	local p = db.point
	frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
	frame:SetScale(db.scale or 1)
end

function ns.ResetPositions()
	if InCombatLockdown() then ns.Print(ns.L["Can't do that in combat."]) return end
	ns.db.buffs.point = { unpack(ns.defaults.buffs.point) }
	ns.db.timeline.point = { unpack(ns.defaults.timeline.point) }
	for _, m in ipairs(ns.modules) do if m.ApplySettings then m:ApplySettings() end end
	ns.Print(ns.L["Positions reset."])
end

function ns.SetLocked(locked)
	if InCombatLockdown() then ns.Print(ns.L["Can't do that in combat."]) return end
	ns.db.locked = locked
	for _, m in ipairs(ns.modules) do
		if m.OnLockChanged then m:OnLockChanged() end
	end
	ns.UpdateGrid()
end

---------------------------------------------------------------------------
-- Alignment grid: 8 px steps measured from the screen centre; the centre
-- lines are "sticky" (within 10 px a frame snaps exactly onto them)
---------------------------------------------------------------------------
local GRID, STICKY = 8, 10

local function round(v, step) return math.floor(v / step + 0.5) * step end

-- re-anchor a dragged frame by its centre, snapped to the grid
function ns.SnapToGrid(frame, db)
	local cx, cy = frame:GetCenter()
	local ux, uy = UIParent:GetCenter()
	if not (cx and ux) then
		local p, _, rp, x, y = frame:GetPoint()
		db.point = { p, rp, x, y }
		return
	end
	-- work in UIParent units (the grid is drawn there)
	local s = frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
	local dx, dy = cx * s - ux, cy * s - uy
	dx = math.abs(dx) <= STICKY and 0 or round(dx, GRID)
	dy = math.abs(dy) <= STICKY and 0 or round(dy, GRID)
	-- SetPoint offsets are in the frame's own (scaled) units
	local fs = frame:GetScale()
	db.point = { "CENTER", "CENTER", dx / fs, dy / fs }
	frame:ClearAllPoints()
	frame:SetPoint("CENTER", UIParent, "CENTER", dx / fs, dy / fs)
end

local grid
local function BuildGrid()
	grid = CreateFrame("Frame", "ProtadinGrid", UIParent)
	grid:SetAllPoints(UIParent)
	grid:SetFrameStrata("BACKGROUND")
	grid.lines = {}
	local function line(vertical, offset, alpha, r, g, b, width)
		local t = grid:CreateTexture(nil, "BACKGROUND")
		t:SetColorTexture(r, g, b, alpha)
		if vertical then
			t:SetWidth(width)
			t:SetPoint("TOP", grid, "TOP", offset, 0)
			t:SetPoint("BOTTOM", grid, "BOTTOM", offset, 0)
		else
			t:SetHeight(width)
			t:SetPoint("LEFT", grid, "LEFT", 0, offset)
			t:SetPoint("RIGHT", grid, "RIGHT", 0, offset)
		end
		grid.lines[#grid.lines + 1] = t
	end
	local w, h = UIParent:GetWidth() / 2, UIParent:GetHeight() / 2
	for x = GRID, w, GRID do
		local a = (x % (GRID * 4) == 0) and 0.12 or 0.05
		line(true, x, a, 1, 1, 1, 1); line(true, -x, a, 1, 1, 1, 1)
	end
	for y = GRID, h, GRID do
		local a = (y % (GRID * 4) == 0) and 0.12 or 0.05
		line(false, y, a, 1, 1, 1, 1); line(false, -y, a, 1, 1, 1, 1)
	end
	line(true, 0, 0.7, 0.96, 0.55, 0.73, 2)
	line(false, 0, 0.7, 0.96, 0.55, 0.73, 2)
end

-- the grid is shown while frames are unlocked
function ns.UpdateGrid()
	if not ns.db then return end
	if ns.db.locked then
		if grid then grid:Hide() end
		return
	end
	if not grid then BuildGrid() end
	grid:Show()
end

---------------------------------------------------------------------------
-- SavedVariables & init
---------------------------------------------------------------------------
local function MergeDefaults(dst, src)
	for k, v in pairs(src) do
		if type(v) == "table" then
			if type(dst[k]) ~= "table" then
				dst[k] = {}
				MergeDefaults(dst[k], v)
			elseif #v == 0 then
				MergeDefaults(dst[k], v) -- don't merge into arrays (positions)
			end
		elseif dst[k] == nil then
			dst[k] = v
		end
	end
end
ns.MergeDefaults = MergeDefaults

---------------------------------------------------------------------------
-- Stored by spell ID, used by name
---------------------------------------------------------------------------
-- In memory the addon works with spell names (in the client's language).
-- On disk everything spell-related is keyed by spell ID (rank 1), so learned
-- data survives a client language change or a renamed spell. Converted at
-- login (IDs -> names) and at logout (names -> IDs).
local STORE_VERSION = 2
local idOfName = {} -- name -> ID pairs seen this session

local function NameOf(key)
	if type(key) ~= "number" then return key end -- "__seal" and old name keys pass through
	local n = ns.GetSpellInfo(key)
	if n then idOfName[n] = idOfName[n] or key end
	return n
end

local function IdOf(key)
	if type(key) ~= "string" or key:sub(1, 2) == "__" then return key end
	if idOfName[key] then return idOfName[key] end
	local s = ns.spellbook and ns.spellbook[key]
	if s then return s.baseID or s.spellID end
	local _, _, id = ns.GetSpellInfo(key)
	return id or key -- unknown: keep the name rather than lose it
end

local function MapKeys(t, f)
	if type(t) ~= "table" then return t end
	local out = {}
	for k, v in pairs(t) do
		local nk = f(k)
		if nk ~= nil then out[nk] = v end
	end
	return out
end

local function MapList(t, f)
	if type(t) ~= "table" then return t end
	local out = {}
	for _, v in ipairs(t) do
		local nv = f(v)
		if nv ~= nil then out[#out + 1] = nv end
	end
	return out
end

local function Convert(db, f)
	local tl, b = db.timeline, db.buffs
	if tl then
		tl.priority = MapList(tl.priority, f)
		tl.spells = MapKeys(tl.spells, f)
		tl.learned = MapKeys(tl.learned, f)
		local learn = tl.learn
		if learn then
			learn.wins = MapKeys(learn.wins, f)
			for k, row in pairs(learn.wins or {}) do learn.wins[k] = MapKeys(row, f) end
			learn.avail = MapKeys(learn.avail, f)
			learn.seals = MapKeys(learn.seals, f)
		end
		for k, set in pairs(tl.seen or {}) do tl.seen[k] = MapKeys(set, f) end
	end
	if b then
		if b.blessing ~= nil then b.blessing = f(b.blessing) end
		if b.aura ~= nil then b.aura = f(b.aura) end
		if b.tracking ~= nil then b.tracking = f(b.tracking) end
	end
end

-- login: IDs on disk -> names in memory (old name-keyed data needs nothing)
function ns.LoadStored(db)
	if (db.storeVersion or 1) >= STORE_VERSION then Convert(db, NameOf) end
	ns.storeLoaded = true
end

-- logout: names in memory -> IDs on disk
function ns.SaveStored(db)
	if not ns.storeLoaded then return end -- not a paladin: the data was never converted
	Convert(db, IdOf)
	db.storeVersion = STORE_VERSION
	ns.storeLoaded = false
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("ADDON_LOADED")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("PLAYER_LOGOUT")
ev:RegisterEvent("PLAYER_REGEN_ENABLED")
ev:SetScript("OnEvent", function(_, event, arg1)
	if event == "ADDON_LOADED" and arg1 == ADDON then
		ns.firstRun = (ProtadinAssistantDB == nil)
		ProtadinAssistantDB = ProtadinAssistantDB or {}
		MergeDefaults(ProtadinAssistantDB, ns.defaults)
		ns.db = ProtadinAssistantDB
	elseif event == "PLAYER_LOGIN" then
		local _, class = UnitClass("player")
		if class ~= "PALADIN" then return end
		ns.enabled = true
		ns.version = (C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(ADDON, "Version"))
			or (GetAddOnMetadata and GetAddOnMetadata(ADDON, "Version"))
		ns.ScanSpellbook()
		ns.LoadStored(ns.db)
		ns.BuildNames()
		for _, m in ipairs(ns.modules) do m:Enable() end
		ns.UpdateGrid()
		if ns.firstRun and not ns.db.welcomed then
			ns.db.welcomed = true
			-- after the login chat spam has scrolled by
			C_Timer.After(6, function()
				ns.Print(ns.L["Protadin Assistant loaded. Right-click the minimap button or type /protadin for options."])
				ns.Print(ns.L["The cooldown timeline is always shown for now. In the options you can show it only during combat."])
			end)
		end
	elseif event == "PLAYER_LOGOUT" then
		ns.SaveStored(ns.db)
	elseif event == "PLAYER_REGEN_ENABLED" then
		for key, fn in pairs(pending) do
			pending[key] = nil
			fn()
		end
	end
end)

---------------------------------------------------------------------------
-- Clickable [Options] in chat (native "addon" hyperlinks)
---------------------------------------------------------------------------
function ns.OptionsLink()
	return "|cff71d5ff|Haddon:ProtadinAssistant:options|h[" .. ns.L["Options"] .. "]|h|r"
end

local function OnLink(link)
	if type(link) == "string" and not ns.IsSecret(link) and link:find("addon:ProtadinAssistant:options", 1, true) then
		ns.OpenOptions()
	end
end
if EventRegistry and EventRegistry.RegisterCallback then
	EventRegistry:RegisterCallback("SetItemRef", function(_, link) OnLink(link) end)
elseif hooksecurefunc and SetItemRef then
	hooksecurefunc("SetItemRef", function(link) OnLink(link) end)
end

---------------------------------------------------------------------------
-- Copyable output window (/protadin debug, /protadin auras)
---------------------------------------------------------------------------
local copyFrame

local function CopyWindow()
	if copyFrame then return copyFrame end
	local f = CreateFrame("Frame", "ProtadinCopyFrame", UIParent, "BackdropTemplate")
	f:SetSize(560, 360)
	f:SetPoint("CENTER")
	f:SetFrameStrata("DIALOG")
	f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
		edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
	f:SetBackdropColor(0, 0, 0, 0.92)
	f:EnableMouse(true)
	f:SetMovable(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", f.StopMovingOrSizing)
	if UISpecialFrames then tinsert(UISpecialFrames, "ProtadinCopyFrame") end -- Esc closes it

	local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	title:SetPoint("TOPLEFT", 12, -10)
	title:SetText(ns.L["Ctrl+A, Ctrl+C to copy"])

	local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", 0, 0)

	local ok, scroll = pcall(CreateFrame, "ScrollFrame", nil, f, "ScrollFrameTemplate")
	if not ok then scroll = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate") end
	scroll:SetPoint("TOPLEFT", 12, -30)
	scroll:SetPoint("BOTTOMRIGHT", -30, 12)
	local edit = CreateFrame("EditBox", nil, scroll)
	edit:SetMultiLine(true)
	edit:SetAutoFocus(false)
	edit:SetFontObject(ChatFontNormal)
	edit:SetWidth(510)
	edit:SetScript("OnEscapePressed", function() f:Hide() end)
	scroll:SetScrollChild(edit)
	f.edit = edit
	copyFrame = f
	return f
end

-- run fn, collect what it prints into a copyable window instead of the chat
function ns.CaptureToWindow(fn)
	local lines, realPrint = {}, ns.Print
	ns.Print = function(...)
		local t = {}
		for i = 1, select("#", ...) do t[i] = tostring((select(i, ...))) end
		local line = table.concat(t, " "):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h(.-)|h", "%1")
		lines[#lines + 1] = line
	end
	local ok, err = pcall(fn)
	ns.Print = realPrint
	if not ok then lines[#lines + 1] = "error: " .. tostring(err) end
	local f = CopyWindow()
	f.edit:SetText(table.concat(lines, "\n"))
	f:Show()
	f.edit:SetFocus()
	f.edit:HighlightText()
end

---------------------------------------------------------------------------
-- /protadin mem: how fast the addon makes garbage (for checking performance)
---------------------------------------------------------------------------
function ns.MemoryKB()
	local GetMem = (C_AddOns and C_AddOns.GetAddOnMemoryUsage) or GetAddOnMemoryUsage
	if not (UpdateAddOnMemoryUsage and GetMem) then return nil end
	UpdateAddOnMemoryUsage()
	return GetMem(ADDON)
end

-- While measuring, the main functions are wrapped: the Lua heap is read
-- before and after each call, so each one's own garbage (including the
-- tables the client hands back to it) is counted. Totals include calls made
-- from inside (Scan inside OnEvent).
local PROFILED = {
	timeline = { "Update", "OnEvent", "ScanSeal", "OnCast", "QueryRemaining" },
	buffs = { "OnEvent", "Scan", "UpdateTimers", "AdoptActive" },
}

local function StartProfile()
	local stats, saved = {}, {}
	for modName, fns in pairs(PROFILED) do
		local m = ns[modName]
		if m then
			for _, fn in ipairs(fns) do
				local orig = rawget(m, fn)
				if type(orig) == "function" then
					saved[#saved + 1] = { m, fn, orig }
					m[fn] = function(self, ev, ...)
						local label = modName .. "." .. fn
						if fn == "OnEvent" and type(ev) == "string" then label = label .. " " .. ev end
						local before = collectgarbage("count")
						local r1, r2, r3 = orig(self, ev, ...)
						local d = collectgarbage("count") - before
						local st = stats[label]
						if not st then st = { kb = 0, n = 0 }; stats[label] = st end
						st.n = st.n + 1
						if d > 0 then st.kb = st.kb + d end
						return r1, r2, r3
					end
				end
			end
		end
	end
	return function()
		for _, x in ipairs(saved) do x[1][x[2]] = x[3] end
		return stats
	end
end

function ns.MeasureMemory()
	local a = ns.MemoryKB()
	if not a then ns.Print("memory: n/a") return end
	if ns.measuring then return end
	ns.measuring = true
	ns.Print(("memory: %.0f KB, measuring for 10 s..."):format(a))
	local stop = StartProfile()
	C_Timer.After(10, function()
		ns.measuring = nil
		local stats = stop()
		local b = ns.MemoryKB()
		if b < a then ns.Print("memory: a garbage collection ran, try again") return end
		ns.Print(("memory: %.0f KB, +%.1f KB/s"):format(b, (b - a) / 10))
		local list = {}
		for label, st in pairs(stats) do list[#list + 1] = { label = label, kb = st.kb, n = st.n } end
		table.sort(list, function(x, y) return x.kb > y.kb end)
		for i = 1, math.min(8, #list) do
			local x = list[i]
			ns.Print(("  %s: %.1f KB/s, %d calls"):format(x.label, x.kb / 10, x.n))
		end
	end)
end

---------------------------------------------------------------------------
-- /protadin help
---------------------------------------------------------------------------
local HELP = {
	{ "", "open the options" },
	{ "lock", "lock the frames" },
	{ "unlock", "unlock the frames to move them" },
	{ "reset", "put the frames back to their default places" },
	{ "forget", "forget the learned priority" },
	{ "debug", "debug info for bug reports" },
	{ "help", "this list" },
}

function ns.PrintHelp()
	local L = ns.L
	ns.Print(L["commands (/protadin or /pda):"])
	for _, h in ipairs(HELP) do
		local cmd = h[1] == "" and "/protadin" or ("/protadin " .. h[1])
		print(("  |cffffd200%s|r - %s"):format(cmd, L[h[2]]))
	end
end

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
SLASH_PROTADIN1 = "/protadin"
SLASH_PROTADIN2 = "/pda"
SlashCmdList.PROTADIN = function(msg)
	local L = ns.L
	if not ns.enabled then ns.Print(L["Protadin Assistant works only on paladins."]) return end
	local cmd = (msg or ""):match("^(%S*)"):lower()
	if cmd == "lock" then
		ns.SetLocked(true); ns.Print(L["Frames locked."])
	elseif cmd == "unlock" then
		ns.SetLocked(false); ns.Print(L["Frames unlocked: drag them, then /protadin lock."])
	elseif cmd == "reset" then
		ns.ResetPositions()
	elseif cmd == "forget" then
		-- same as the Forget button: clear the learned priority, learning starts over
		ns.timeline:ForgetLearned()
		ns.Print(L["Learned priority cleared."])
		if ns.RefreshOptions then ns.RefreshOptions() end
	elseif cmd == "mem" then
		ns.MeasureMemory()
	elseif cmd == "debug" or cmd == "auras" then -- "auras" is the old name, kept working
		ns.CaptureToWindow(function()
			ns.Print("Protadin Assistant " .. tostring(ns.version or "?") .. ", client " .. tostring((GetBuildInfo and select(1, GetBuildInfo())) or "?"))
			for _, m in ipairs(ns.modules) do if m.Debug then m:Debug() end end
			ns.Print(("memory: %.0f KB"):format(ns.MemoryKB() or -1))
			-- every buff on the player with its spell ID
			ns.Print(L["buffs on you:"])
			local readable = ns.ForEachPlayerAura(function(a)
				if ns.IsSecret(a.name) then ns.Print("  " .. L["(hidden in combat)"]) return true end
				local id = not ns.IsSecret(a.spellId) and a.spellId or "?"
				local icon = not ns.IsSecret(a.icon) and a.icon or "?"
				ns.Print(("  %s  (spell %s, icon %s)"):format(a.name, tostring(id), tostring(icon)))
			end)
			if not readable then ns.Print("  " .. L["(hidden in combat)"]) end
		end)
	elseif cmd == "" or cmd == "options" or cmd == "config" then
		ns.OpenOptions()
	else -- "help" and anything unknown
		ns.PrintHelp()
	end
end
