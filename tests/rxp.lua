-- Offline test for the RestedXP text rewrite. Run: luajit tests/rxp.lua
local ns = { loginHooks = {} }
assert(loadfile("RestedXP.lua"))("TinkersBelt", ns)

local passed = 0
local function check(name, got, want)
	if got ~= want then print(("FAIL: %s\n  got:  %s\n  want: %s"):format(name, tostring(got), tostring(want))); os.exit(1) end
	passed = passed + 1
end

local pairs_ = ns.RxpPairs({
	["Talk to"] = "Поговорите с", ["Turn in"] = "Сдайте", ["Accept"] = "Возьмите",
	["Goblin Sponsorship"] = "Гоблинская поддержка", ["Wharfmaster Lozgil"] = "Начальник пристани Лозгил",
	["Kor"] = "Кор",
})
local R = function(t) return ns.RxpReplace(t, pairs_) end
check("npc in colour code", R("Talk to |cff00ff25Wharfmaster Lozgil|r"), "Поговорите с |cff00ff25Начальник пристани Лозгил|r")
check("turn in + quest", R("Turn in Goblin Sponsorship"), "Сдайте Гоблинская поддержка")
check("accept + quest", R("Accept Goblin Sponsorship"), "Возьмите Гоблинская поддержка")
check("whole words only", R("Korrak the Bloodrager and Kor"), "Korrak the Bloodrager and Кор")
check("every occurrence", R("Kor, Kor"), "Кор, Кор")
check("already translated text stays", R("Сдать задание [Гоблинская поддержка]"), "Сдать задание [Гоблинская поддержка]")
check("after an icon", R("|Tinterface/chatbubble:20|tTalk to |cff00ff25Kor|r"), "|Tinterface/chatbubble:20|tПоговорите с |cff00ff25Кор|r")
check("after a colour end", R("|cffffffff|rTurn in X"), "|cffffffff|rСдайте X")
check("longest first", ns.RxpPairs({ a = "1", abc = "2" })[1][1], "abc")

local spans = {}
for _, sp in ipairs(ns.RxpSpans("|Tbag:20|tSet your Hearthstone to |cffffffffBooty Bay|r.")) do spans[sp] = true end
check("place name found in a line", spans["Booty Bay"], true)
check("punctuation trimmed", spans["Bay"], true)
check("five words at most", spans["Set your Hearthstone to Booty Bay"], nil)

local function has(list, v) for _, x in ipairs(list) do if x == v then return true end end return false end
check("plural -s", has(ns.RxpSingulars("Stone Maw Basilisks"), "Stone Maw Basilisk"), true)
check("plural -ies", has(ns.RxpSingulars("Jungle Remedies"), "Jungle Remedy"), true)
check("plural Men", has(ns.RxpSingulars("Kurzen Medicine Men"), "Kurzen Medicine Man"), true)
check("plural -ves", has(ns.RxpSingulars("Wolves"), "Wolf"), true)
check("name itself first", ns.RxpSingulars("Glyx")[1], "Glyx")

print("rxp: " .. passed .. " passed")
