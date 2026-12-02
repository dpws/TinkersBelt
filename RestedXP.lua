local _, ns = ...
local Loc = ns.L or setmetatable({}, { __index = function(_, k) return k end })

-- RestedXP guides in your game's language: quest, NPC and mob names from the game itself (by ID, so they match
-- this client), plus the guide's common action words. RestedXP is not changed: its text is rewritten as shown.

-- replace every whole-word occurrence of each pair's English text (longest first, so "Turn in X" beats "X")
-- pairs = { { en, loc }, ... } sorted longest first; whole word = no ASCII letter/digit right before or after
function ns.RxpReplace(text, pairs)
	for _, p in ipairs(pairs) do
		local en, loc, from = p[1], p[2], 1
		while true do
			local i, j = text:find(en, from, true)
			if not i then break end
			local before, after = text:sub(i - 1, i - 1), text:sub(j + 1, j + 1)
			-- right after a colour code (|cffRRGGBB), an icon (|t), a link (|h) or a colour end (|r): a word start
			local code = (i > 10 and text:sub(i - 10, i - 1):find("^|c%x%x%x%x%x%x%x%x$"))
				or (i > 2 and text:sub(i - 2, i - 2) == "|" and before:find("[trh]"))
			if (i == 1 or code or not before:find("%w")) and not after:find("%w") then
				text = text:sub(1, i - 1) .. loc .. text:sub(j + 1)
				from = i + #loc
			else
				from = j + 1
			end
		end
	end
	return text
end

-- map { en = loc } -> pairs sorted longest English first
function ns.RxpPairs(map)
	local pairs_ = {}
	for en, loc in pairs(map) do pairs_[#pairs_ + 1] = { en, loc } end
	table.sort(pairs_, function(a, b) return #a[1] > #b[1] end)
	return pairs_
end

-- every run of 1-5 words in text (colour codes, icons and links removed, punctuation trimmed): the candidates
-- looked up in the place-name table
function ns.RxpSpans(text)
	text = text:gsub("|T.-|t", " "):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h", ""):gsub("|h", "")
	local words, spans = {}, {}
	for w in text:gmatch("%S+") do words[#words + 1] = (w:gsub("^[%(%[\"]+", ""):gsub("[%.,:;!%?%)%]\"]+$", "")) end
	for i = 1, #words do
		local span = words[i]
		for j = i, math.min(i + 4, #words) do
			if j > i then span = span .. " " .. words[j] end
			if span ~= "" then spans[#spans + 1] = span end
		end
	end
	return spans
end

-- the name itself, then its singular forms ("Basilisks", "Remedies", "Medicine Men", "Wolves")
function ns.RxpSingulars(name)
	local out, seen = {}, {}
	local function add(v) if v ~= "" and not seen[v] then seen[v] = true; out[#out + 1] = v end end
	add(name)
	add((name:gsub("ies$", "y")))
	add((name:gsub("ves$", "f")))
	add((name:gsub("([sxz])es$", "%1"))) add((name:gsub("ches$", "ch"))) add((name:gsub("shes$", "sh")))
	add((name:gsub("Men$", "Man"))) add((name:gsub("men$", "man")))
	add((name:gsub("s$", "")))
	return out
end

if not CreateFrame then return end -- offline test stops here

local R = { pending = 0, quests = 0, npcs = 0, status = "not started", waiting = {} }
ns.Rxp = R
local rxp, qdb
local map, list = {}, {}
local done = {} -- quest/npc ids already translated: "q123" / "n456"

-- the guides' action words (English -> this addon's language); read at hook time, after the language is set
local function Words()
	return { ["Talk to"] = Loc["Talk to"], ["Accept"] = Loc["Accept"], ["Turn in"] = Loc["Turn in"], ["Kill"] = Loc["Kill"],
		["Loot"] = Loc["Loot"], ["Buy"] = Loc["Buy"], ["Complete"] = Loc["Complete"], ["Fly to"] = Loc["Fly to"],
		["Set your Hearthstone to"] = Loc["Set your Hearthstone to"],
		["Travel to"] = Loc["Travel to"] }
end

-- the guides' most common phrases (counted over all guides), translated as whole pieces
local function Phrases()
	return {
		["Train your class spells"] = Loc["Train your class spells"],
		["Loot them for their"] = Loc["Loot them for their"],
		["Loot him for his"] = Loc["Loot him for his"],
		["Loot her for her"] = Loc["Loot her for her"],
		["Loot it for the"] = Loc["Loot it for the"],
		["Loot them for"] = Loc["Loot them for"],
		["from him"] = Loc["from him"],
		["from her"] = Loc["from her"],
		["if they're up"] = Loc["if they're up"],
		["Be careful as"] = Loc["Be careful as"],
		["Die and respawn at the"] = Loc["Die and respawn at the"],
		["on the ground"] = Loc["on the ground"],
		["Travel toward"] = Loc["Travel toward"],
		["Grind to"] = Loc["Grind to"],
		["Hearth to"] = Loc["Hearth to"],
		["Return to"] = Loc["Return to"],
		["Click the"] = Loc["Click the"],
		["Use the"] = Loc["Use the"],
		["Open the"] = Loc["Open the"],
		["Throw away the"] = Loc["Throw away the"],
		["Vendor Trash"] = Loc["Vendor Trash"],
		["flight path"] = Loc["flight path"],
		["Head to"] = Loc["Head to"],
		["Hold onto any"] = Loc["Hold onto any"],
		["you find"] = Loc["you find"],
		["Trade or sell duplicates"] = Loc["Trade or sell duplicates"],
	}
end

local function Secret(v) return issecretvalue and issecretvalue(v) end
local function Add(en, loc)
	if type(en) ~= "string" or type(loc) ~= "string" or Secret(loc) or en == "" or loc == "" or en == loc then return end
	if map[en] ~= loc then map[en] = loc; R.dirty = true end
end

local function QuestTitle(id)
	local t = C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(id)
	if (not t or t == "") and C_QuestLog.RequestLoadQuestByID then C_QuestLog.RequestLoadQuestByID(id) end
	return t ~= "" and t or nil
end
local npcDB -- LibQuestieDB.Npc (Questie's database): Get = translated name, GetRaw = English
-- an NPC's name in your language: the game's, else Questie's translation (the game only knows NPCs it has sent)
local function NpcName(id)
	local n = rxp.GetNpcName and rxp.GetNpcName(id)
	if n then return n end
	if npcDB then
		local loc, en = npcDB.Get(id, "name"), npcDB.GetRaw(id, "name")
		if type(loc) == "string" and loc ~= en then return loc end
	end
end
local zones -- English place name -> name in your language (all zones and subzones)
local function BuildZones()
	local l10n = QuestieLoader and QuestieLoader.ImportModule and QuestieLoader:ImportModule("l10n")
	local lookup = l10n and l10n.zoneLookup
	if type(lookup) ~= "table" or not (C_Map and C_Map.GetAreaInfo) then return end
	zones = {}
	for _, areas in pairs(lookup) do
		if type(areas) == "table" then
			for areaId, en in pairs(areas) do
				local loc = type(en) == "string" and C_Map.GetAreaInfo(areaId)
				if loc and loc ~= "" and loc ~= en then zones[en] = loc end
			end
		end
	end
end
local function EnglishName(id) return npcDB and npcDB.GetRaw(id, "name") end

-- English name of the quest from the guide's own line ("Accept Goblin Sponsorship")
local function GuideQuestName(text)
	if type(text) ~= "string" then return nil end
	text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("^[%s>]+", ""):gsub("%s+$", "")
	for _, w in ipairs({ "Accept", "Turn in", "Complete" }) do
		local rest = text:match("^" .. w .. " (.+)$")
		if rest then return rest end
	end
end

-- one NPC by ID: English name from Questie, local name from the game; returns false while the game is still loading it
local function Npc(id, fallbackEn)
	if done["n" .. id] then return true end
	local loc = NpcName(id)
	if not loc then return false end
	local en = EnglishName(id)
	if type(en) ~= "string" or en == loc then en = fallbackEn end
	Add(en, loc)
	done["n" .. id] = true
	R.npcs = R.npcs + 1
	return true
end

-- English name -> { ids } for one of Questie's tables (NPCs, items), built once in the background
local english, englishItems
local function BuildIndex(db, finished)
	local ids, i, index = db.GetAllIds(), 1, {}
	C_Timer.NewTicker(0.05, function(self)
		local stop = math.min(i + 2999, #ids)
		for k = i, stop do
			local id = ids[k]
			local name = db.GetRaw(id, "name")
			if type(name) == "string" then
				local bucket = index[name]
				if bucket then bucket[#bucket + 1] = id else index[name] = { id } end
			end
		end
		i = stop + 1
		if i > #ids then self:Cancel(); finished(index) end
	end)
end

-- any NPC the guide names: innkeepers, flight masters, vendors... (not only quest NPCs).
-- false while the game is still loading the name
local function NpcByName(name)
	if type(name) ~= "string" or name == "" or map[name] or done["N" .. name] then return true end
	if not english then return false end -- index still building: next pass
	local ids
	for _, cand in ipairs(ns.RxpSingulars(name)) do ids = ids or english[cand] end -- "Basilisks" -> "Basilisk"
	if not ids or not ids[1] then done["N" .. name] = true; return true end -- not an NPC (quest name, tip...)
	for _, nid in ipairs(ids) do
		local loc = NpcName(nid)
		if loc then
			Add(name, loc)
			done["N" .. name] = true
			R.waiting[name] = nil
			R.npcs = R.npcs + 1
			return true
		end
	end
	R.waiting[name] = ids[1]
	return false
end

local itemDB -- LibQuestieDB.Item
-- an item's name in your language: the game's (asked for when missing), else Questie's translation
local function ItemName(id)
	local n = C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
	if n and n ~= "" then return n end
	if C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
	if itemDB then
		local loc, en = itemDB.Get(id, "name"), itemDB.GetRaw(id, "name")
		if type(loc) == "string" and loc ~= en then return loc end
	end
end
local function ItemById(id, en)
	local loc = ItemName(id)
	if not loc then R.waiting[en or ("item " .. id)] = id; return false end
	Add(en, loc)
	if itemDB then Add(itemDB.GetRaw(id, "name"), loc) end
	return true
end
-- an item by its English name; the guide often writes plurals ("[Greater Healing Potions]")
local function ItemByName(name)
	if type(name) ~= "string" or name == "" or map[name] or done["I" .. name] then return true end
	if not englishItems then return false end
	for _, cand in ipairs(ns.RxpSingulars(name)) do
		local ids = englishItems[cand]
		if ids and ids[1] then
			if not ItemById(ids[1], name) then return false end
			done["I" .. name] = true
			R.waiting[name] = nil
			return true
		end
	end
	done["I" .. name] = true -- not an item Questie knows
	return true
end

-- objects (chests, crates...): only Questie knows their translated names
local objectDB, englishObjects
local function ObjectByName(name, en)
	if map[name] then return end
	for _, id in ipairs(englishObjects[en] or {}) do
		local loc = objectDB.Get(id, "name")
		if type(loc) == "string" and loc ~= en then Add(name, loc); return end
	end
end

-- a run of words that could be a name: starts with a capital, every word capitalised except of/the/and
local SMALL = { of = true, the = true, ["and"] = true }
local function Capital(span)
	if not span:find("^%u") then return false end
	for w in span:gmatch("%S+") do
		if not (w:find("^%u") or SMALL[w]) then return false end
	end
	return true
end

-- every quest in one step, and the NPCs that give, take or are killed for them; names of NPCs, items and places
local function Step(step)
	local ok = not ((npcDB and not english) or (itemDB and not englishItems)) -- indexes still building: again later
	local targets = {}
	for _, e in ipairs(step.elements or {}) do
		for _, n in ipairs(e.targets or {}) do targets[#targets + 1] = n end
	end
	for _, e in ipairs(step.elements or {}) do
		-- items with an ID in the line (.collect / .buy / .destroy): the bracketed English name is that item
		if type(e.id) == "number" and (e.tag == "collect" or e.tag == "buy" or e.tag == "destroy") then
			local bracket
			for _, t in ipairs({ e.text, e.rawtext }) do
				if type(t) == "string" then bracket = bracket or t:match("%[([^%]]+)%]") end
			end
			ok = ItemById(e.id, bracket) and ok
		end
		for _, field in ipairs({ "targets", "mobs", "unitlist" }) do
			for _, n in ipairs(npcDB and type(e[field]) == "table" and e[field] or {}) do
				if type(n) == "string" then ok = NpcByName(n) and ok end
			end
		end
		for _, t in ipairs({ e.text, e.rawtext, step.text }) do
			if type(t) == "string" then
				if npcDB then
					for n in t:gmatch("|c%x%x%x%x%x%x%x%x([^|]+)|r") do ok = NpcByName(n) and ok end
					for n in t:gmatch("|cRXP_%u+_([^|]+)|r") do ok = NpcByName(n) and ok end
				end
				for n in t:gmatch("%[([^%]]+)%]") do ok = ItemByName(n) and ok end
				for _, span in ipairs(ns.RxpSpans(t)) do
					if zones and zones[span] then Add(span, zones[span]) end
					if Capital(span) then
						for _, cand in ipairs(ns.RxpSingulars(span)) do
							if english and english[cand] then ok = NpcByName(span) and ok; break end
							if englishItems and englishItems[cand] then ok = ItemByName(span) and ok; break end
							if englishObjects and englishObjects[cand] then ObjectByName(span, cand); break end
						end
					end
				end
			end
		end
	end
	for _, e in ipairs(step.elements or {}) do
		local id = e.questId
		if type(id) == "number" and (e.tag == "accept" or e.tag == "turnin" or e.tag == "complete") then
			if not done["q" .. id] then
				local loc = QuestTitle(id)
				if loc then
					local quest = qdb and qdb.GetQuest and qdb.GetQuest(id)
					if quest and quest.name ~= loc then Add(quest.name, loc) end
					Add(GuideQuestName(e.text), loc)
					done["q" .. id] = true
					R.quests = R.quests + 1
				else
					ok = false
				end
			end
			local quest = qdb and qdb.GetQuest and qdb.GetQuest(id)
			if quest then
				local npcs = (e.tag == "accept" and quest.Starts and quest.Starts.NPC)
					or (e.tag == "turnin" and quest.Finisher and quest.Finisher.NPC) or nil
				-- the step's one .target name is that NPC's English name when Questie's is already translated
				local only = (npcs and #npcs == 1 and #targets == 1) and targets[1] or nil
				for _, nid in ipairs(npcs or {}) do ok = Npc(nid, only) and ok end
				for _, o in ipairs(quest.ObjectiveData or {}) do
					if o.Type == "monster" and o.Id then ok = Npc(o.Id) and ok end
				end
			end
		end
	end
	return ok
end

-- the whole guide, a few steps per tick (hundreds of lookups); names the game is still loading are retried
-- names the game hasn't sent yet are asked again every few seconds (it answers a request after a moment;
-- RestedXP itself asks at most every 1.5s), for about a minute
local scan
local function Scan(steps, round)
	steps = steps or (rxp.currentGuide and rxp.currentGuide.steps)
	if not steps then return end
	round = round or 1
	if scan then scan:Cancel() end
	if round == 1 then wipe(R.waiting) end
	local i, pending = 1, {}
	scan = C_Timer.NewTicker(0.1, function(self)
		local n = 0
		while i <= #steps and n < 15 do
			local okStep, ok = pcall(Step, steps[i])
			if okStep and not ok then pending[#pending + 1] = steps[i] end
			i, n = i + 1, n + 1
		end
		if i <= #steps then return end
		self:Cancel(); scan = nil
		R.pending = #pending
		if R.dirty then
			list, R.dirty = ns.RxpPairs(map), false
			-- redraw with the new names (the current step box only redraws when its revision changes)
			local state = rxp.v2 and rxp.v2.state
			if state then state.activeStepRenderRevision = (state.activeStepRenderRevision or 0) + 1 end
			rxp.updateStepText = true
		end
		if #pending > 0 and round < 30 then C_Timer.After(2, function() Scan(pending, round + 1) end) end
	end)
end

local function Hook()
	local ace = LibStub and LibStub("AceAddon-3.0", true)
	rxp = ace and ace:GetAddon("RXPGuides", true)
	if not rxp or type(rxp.ReplaceNpcIds) ~= "function" then R.status = "RestedXP not found"; return end
	qdb = QuestieLoader and QuestieLoader.ImportModule and QuestieLoader:ImportModule("QuestieDB")
	local db = LibQuestieDB and LibQuestieDB.Npc
	if db and type(db.GetRaw) == "function" and type(db.Get) == "function" and type(db.GetAllIds) == "function" then
		npcDB = db
		BuildIndex(db, function(index) english = index end)
	end
	local odb = LibQuestieDB and LibQuestieDB.Object
	if odb and type(odb.GetRaw) == "function" and type(odb.Get) == "function" and type(odb.GetAllIds) == "function" then
		objectDB = odb
		BuildIndex(odb, function(index) englishObjects = index end)
	end
	local idb = LibQuestieDB and LibQuestieDB.Item
	if idb and type(idb.GetRaw) == "function" and type(idb.Get) == "function" and type(idb.GetAllIds) == "function" then
		itemDB = idb
		BuildIndex(idb, function(index) englishItems = index end)
	end
	pcall(BuildZones)
	-- RestedXP's own translation of a word wins (same wording as the rest of its window)
	local rl = LibStub("AceLocale-3.0", true)
	rl = rl and rl:GetLocale("RXPGuides", true)
	for en, loc in pairs(Words()) do
		local own = rl and ((type(rawget(rl, "words")) == "table" and rl.words[en]) or rawget(rl, en) or rawget(rl, en .. " "))
		Add(en, type(own) == "string" and own:gsub("%s+$", "") or loc)
	end
	for en, loc in pairs(Phrases()) do Add(en, loc) end
	list = ns.RxpPairs(map)
	local original = rxp.ReplaceNpcIds
	rxp.ReplaceNpcIds = function(text, ...)
		local out = original(text, ...)
		if type(out) == "string" and ns.On("rxp") and GetLocale() ~= "enUS" and GetLocale() ~= "enGB" then
			local ok, t = pcall(ns.RxpReplace, out, list)
			if ok then return t end
		end
		return out
	end
	if type(rxp.LoadGuide) == "function" then hooksecurefunc(rxp, "LoadGuide", function() C_Timer.After(1, Scan) end) end
	R.status = "on" .. (qdb and "" or " (no Questie: NPC names stay English)")
	C_Timer.After(2, Scan)
	-- an NPC you meet is in the game's memory from then on: try the waiting names again
	local ev = CreateFrame("Frame")
	ev:RegisterEvent("UPDATE_MOUSEOVER_UNIT")
	ev:RegisterEvent("PLAYER_TARGET_CHANGED")
	ev:SetScript("OnEvent", function() if not scan and next(R.waiting) then Scan() end end)
end

table.insert(ns.loginHooks, function()
	C_Timer.After(3, function() -- after RestedXP has set itself up
		local ok, err = pcall(Hook)
		if not ok then R.status = "error: " .. tostring(err) end
	end)
end)

ns.slashCommands = ns.slashCommands or {}
ns.slashCommands.rxp = function()
	print(("Tinker's Belt RestedXP: %s, on=%s, quests %d, NPCs %d, names %d, steps waiting %d, NPC index %s"):format(R.status,
		tostring(ns.On("rxp")), R.quests, R.npcs, #list, R.pending, (english and englishItems) and "ready" or (npcDB and "building" or "no Questie")))
	local w = {}
	for name, id in pairs(R.waiting) do w[#w + 1] = ("%s (%s)"):format(name, tostring(id)) end
	if #w > 0 then print("  waiting for the game: " .. table.concat(w, ", ")) end
end
