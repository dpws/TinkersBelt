local _, ns = ...
local Loc = ns.L or setmetatable({}, { __index = function(_, k) return k end })

-- Mark a player as seen; merges non-nil info. Returns true when new (or back after timing out).
function ns.NearbySeen(list, guid, info, now, timeout)
	local e = list[guid]
	local isNew = not e or now - e.seen > timeout
	e = e or {}
	for k, v in pairs(info) do e[k] = v end
	e.seen = now
	list[guid] = e
	return isNew
end

-- Drop expired entries; return the rest newest first.
function ns.NearbySorted(list, now, timeout)
	local items = {}
	for guid, e in pairs(list) do
		if now - e.seen > timeout then
			list[guid] = nil
		else
			e.guid = guid
			items[#items + 1] = e
		end
	end
	table.sort(items, function(a, b) return a.seen > b.seen end)
	return items
end

if not CreateFrame then return end -- offline test stops here

-- looks like the Nearby Allies list: rounded rows, title with the count, x to close, height follows the rows
local MAX_ROWS = 10
local ROW_H, WIDTH = 22, 250
local T = ns.Theme
local list = {}
local frame, header, rows
local myFaction

local function Settings() return ns.adb.nearby end

-- a level coloured like the game's own (grey = far below you ... red = far above, "??" = skull level)
function ns.LevelText(level)
	if type(level) ~= "number" or level <= 0 then return "|cffff2020??|r" end
	local c = GetCreatureDifficultyColor and GetCreatureDifficultyColor(level)
	if not c then return tostring(level) end
	return ("|cff%02x%02x%02x%d|r"):format(c.r * 255, c.g * 255, c.b * 255, level)
end

local function Alert(guid, e)
	local s = Settings()
	local score = ns.adb.pvp[guid]
	if s.alert == "all" or (s.alert == "killers" and score and score.d > 0) then
		local className = e.class and (LOCALIZED_CLASS_NAMES_MALE[e.class] or e.class) or "?"
		local lvl = (e.level and e.level > 0) and e.level or "??"
		ns.Notify((Loc["Enemy nearby: %s (%s %s)"]):format(e.name or "?", lvl, className))
		ns.PlaySoundKey(s.sound)
	end
end

local function Seen(guid, info)
	if not guid or not Settings().enabled or IsInInstance() then return end
	if ns.NearbySeen(list, guid, info, GetTime(), Settings().timeout) then Alert(guid, list[guid]) end
end

local function SeenUnit(unit)
	if not unit or not UnitExists(unit) or not UnitIsPlayer(unit) then return end
	local faction = UnitFactionGroup(unit)
	if not faction or faction == myFaction or faction == "Neutral" then return end
	Seen(UnitGUID(unit), { name = GetUnitName(unit, true), class = select(2, UnitClass(unit)), level = UnitLevel(unit) })
end


local function Refresh()
	if not frame then return end
	local s = Settings()
	-- players whose nameplates are still on screen stay fresh
	if C_NamePlate and C_NamePlate.GetNamePlates then
		for _, unit in ipairs(ns.NamePlateUnits()) do pcall(SeenUnit, unit) end
	end
	local now = GetTime()
	local items = ns.NearbySorted(list, now, s.timeout)
	header:SetText((Loc["Nearby enemies  |cff8c96a3%d|r"]):format(#items))
	local function Right(e)
		local score = ns.adb.pvp[e.guid]
		return (score and (ns.PvpScoreText(score) .. "  ") or "") .. (Loc["%ds"]):format(now - e.seen)
	end
	-- rows are clickable (target): the game freezes them in combat, so only their timers move then
	if InCombatLockdown() then
		for _, row in ipairs(rows) do
			local e = row:IsShown() and row.guid and list[row.guid]
			if e then row.right:SetText(Right(e)) end
		end
		return
	end
	for i, row in ipairs(rows) do
		local e = items[i]
		row.guid = e and e.guid
		row.entry = e
		if e then
			local color = e.class and RAID_CLASS_COLORS[e.class]
			row.left:SetText(ns.LevelText(e.level) .. " " .. (e.name or "?"))
			if color then row.left:SetTextColor(color.r, color.g, color.b) else row.left:SetTextColor(1, 1, 1) end
			row.right:SetText(Right(e))
			-- by full name: the game won't target a nameplate unit from an addon button
			row:SetAttribute("macrotext1", "/targetexact " .. (e.name or ""))
		end
		row:SetShown(e ~= nil)
	end
	frame:SetHeight(32 + math.max(math.min(#items, MAX_ROWS), 1) * (ROW_H + 2))
	frame:SetShown(s.enabled and ((#items > 0 and not IsInInstance()) or ns.unlocked))
end
ns.RefreshNearby = Refresh

table.insert(ns.loginHooks, function()
	myFaction = UnitFactionGroup("player")
	local s = Settings()
	frame = CreateFrame("Frame", "DpwsNearbyFrame", UIParent)
	frame:SetSize(WIDTH, 60)
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)
	T.Box(frame, { 0.047, 0.054, 0.066, 0.92 }, T.border, 8)
	header = T.Text(frame, "semibold", 12, T.gold)
	header:SetPoint("TOPLEFT", 10, -8)
	local close = CreateFrame("Button", nil, frame)
	close:SetSize(18, 18)
	close:SetPoint("TOPRIGHT", -6, -5)
	local x = T.Text(close, "semibold", 12, T.muted)
	x:SetPoint("CENTER")
	x:SetText("x")
	close:SetScript("OnClick", function()
		if InCombatLockdown() then return end -- holds clickable rows: can't hide in combat
		s.enabled = false
		frame:Hide()
	end)
	rows = {}
	for i = 1, MAX_ROWS do
		local row = CreateFrame("Button", nil, frame, "SecureActionButtonTemplate")
		row:RegisterForClicks("AnyUp")
		row:SetAttribute("useOnKeyDown", false)
		row:SetAttribute("type1", "macro")
		local hl = row:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints()
		hl:SetColorTexture(1, 1, 1, 0.06)
		row:SetScript("OnEnter", function(self)
			if not self.entry then return end
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:AddLine(self.entry.name or "?")
			GameTooltip:AddLine(Loc["Left-click: target"], 1, 1, 1)
			GameTooltip:Show()
		end)
		row:SetScript("OnLeave", GameTooltip_Hide)
		row:SetSize(WIDTH - 16, ROW_H)
		row:SetPoint("TOPLEFT", 8, -28 - (i - 1) * (ROW_H + 2))
		T.Rounded(row, T.row, 4, "BACKGROUND", 0)
		row.left = T.Text(row, "medium", 12)
		row.left:SetPoint("LEFT", 6, 0)
		row.left:SetWidth(WIDTH - 110)
		row.left:SetWordWrap(false)
		row.left:SetJustifyH("LEFT")
		row.right = T.Text(row, "regular", 11, T.muted)
		row.right:SetPoint("RIGHT", -6, 0)
		row:Hide()
		rows[i] = row
	end
	if s.pos then
		frame:SetPoint(s.pos.point, UIParent, s.pos.relPoint, s.pos.x, s.pos.y)
	else
		frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 20, -200)
	end
	ns.RegisterPanel(frame, "Nearby Enemies", function(self)
		local point, _, relPoint, x, y = self:GetPoint()
		s.pos = { point = point, relPoint = relPoint, x = x, y = y }
	end)

	local ev = CreateFrame("Frame")
	ev:RegisterEvent("NAME_PLATE_UNIT_ADDED")
	ev:RegisterEvent("PLAYER_TARGET_CHANGED")
	ev:RegisterEvent("UPDATE_MOUSEOVER_UNIT")
	-- no combat log: registering for it is a forbidden action on Forever
	ev:SetScript("OnEvent", function(_, event, arg1)
		-- pcall: unit info can be hidden from addons (secret values) and must not raise errors
		if event == "NAME_PLATE_UNIT_ADDED" then pcall(SeenUnit, arg1)
		elseif event == "PLAYER_TARGET_CHANGED" then pcall(SeenUnit, "target")
		elseif event == "UPDATE_MOUSEOVER_UNIT" then pcall(SeenUnit, "mouseover")
		end
	end)
	C_Timer.NewTicker(1, Refresh)
	Refresh()
end)
